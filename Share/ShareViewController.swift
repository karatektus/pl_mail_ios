import PLMailCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// plMail in the share sheet (#41).
///
/// Copies what was shared into the app group and opens the app, whose composer
/// takes it from there: drafts, addresses, signatures and encryption are all
/// in the app, and a second, smaller composer here would have none of them.
final class ShareViewController: UIViewController {
    private let progress = ShareProgress()

    override func viewDidLoad() {
        super.viewDidLoad()
        let host = UIHostingController(
            rootView: ShareView(progress: progress) { [weak self] in self?.close() })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        Task { await handOver() }
    }

    private func handOver() async {
        let items = extensionContext?.inputItems.compactMap { $0 as? NSExtensionItem } ?? []
        let inbox = ShareInbox.appGroup
        do {
            let collector = ShareCollector(draft: try inbox?.begin())
            for item in items { await collector.take(item) }
            let message = collector.message

            guard let inbox, let draft = collector.draft else {
                // No app group in this build: only text fits into a link.
                if message.text.isEmpty, message.subject.isEmpty {
                    progress.state =
                        collector.hasLeftFilesOut ? .needsAppGroup : .failed
                } else if let link = ShareLink.carrying(message), await open(link) {
                    close()
                } else {
                    progress.state = .failed
                }
                return
            }

            guard message.files.isEmpty == false || message.text.isEmpty == false else {
                inbox.abandon(draft)
                progress.state = .failed
                return
            }
            try inbox.finish(draft)
            if let link = ShareLink.waiting, await open(link) {
                close()
            } else {
                progress.state = .kept
            }
        } catch {
            progress.state = .failed
        }
    }

    /// An extension has no call of its own for opening its app, but the
    /// application is in its responder chain. Where it is not, the share stays
    /// in the inbox and the person is told to open the app.
    private func open(_ url: URL) async -> Bool {
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                return await withCheckedContinuation { continuation in
                    application.open(url, options: [:]) { continuation.resume(returning: $0) }
                }
            }
            responder = current.next
        }
        return false
    }

    private func close() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}

/// Sorts a share's pieces into text and files.
@MainActor
private final class ShareCollector {
    private(set) var draft: ShareInbox.Draft?
    /// Whether there were files and nowhere to put them.
    private(set) var hasLeftFilesOut = false
    private var texts: [SharedText] = []

    init(draft: ShareInbox.Draft?) {
        self.draft = draft
    }

    var message: SharedMessage {
        var message = draft?.message ?? SharedMessage()
        message.subject = texts.map(\.subject).first { $0.isEmpty == false } ?? ""
        message.text = texts.map(\.body).filter { $0.isEmpty == false }.joined(separator: "\n\n")
        draft?.message = message
        return message
    }

    func take(_ item: NSExtensionItem) async {
        var text = SharedText(
            title: item.attributedTitle?.string, text: item.attributedContentText?.string)
        for provider in item.attachments ?? [] {
            await take(provider, into: &text)
        }
        texts.append(text)
    }

    private func take(_ provider: NSItemProvider, into text: inout SharedText) async {
        // A file says so, whatever is in it: a .txt or .html from Files is an
        // attachment, not the body.
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
            case .url(let url)? = await load(provider, as: .fileURL)
        {
            keep(url, type: UTType(filenameExtension: url.pathExtension))
        } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
            case .url(let url)? = await load(provider, as: .url)
        {
            if url.isFileURL {
                keep(url, type: UTType(filenameExtension: url.pathExtension))
            } else {
                text.links.append(url)
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
            let loaded = await load(provider, as: .plainText)
        {
            switch loaded {
            case .text(let passage): text.passages.append(passage)
            case .url(let url): keep(url, type: .plainText)
            case .image: break
            }
        } else {
            await takeFile(provider)
        }
    }

    private func takeFile(_ provider: NSItemProvider) async {
        let type =
            provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            .first { $0.conforms(to: .data) || $0.conforms(to: .package) }
        guard draft != nil else {
            hasLeftFilesOut = true
            return
        }
        if let type, await copy(provider, type: type) { return }
        // A screenshot straight from the editor is an image and no file.
        if case .image(let data)? = await load(provider, as: .image) {
            let name = (provider.suggestedName ?? "Image") + ".png"
            try? draft?.add(data, name: name, type: "image/png")
        } else {
            draft?.message.unreadable.append(
                provider.suggestedName ?? type?.localizedDescription ?? "?")
        }
    }

    /// The system's copy is gone once the callback returns, so it is moved
    /// aside in there.
    private func copy(_ provider: NSItemProvider, type: UTType) async -> Bool {
        let suggested = provider.suggestedName
        let copy: (URL, String)? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else { return continuation.resume(returning: nil) }
                let aside = FileManager.default.temporaryDirectory
                    .appending(path: UUID().uuidString)
                do {
                    try FileManager.default.moveItem(at: url, to: aside)
                } catch {
                    guard (try? FileManager.default.copyItem(at: url, to: aside)) != nil else {
                        return continuation.resume(returning: nil)
                    }
                }
                var name = url.lastPathComponent
                if let suggested, suggested.isEmpty == false {
                    let ending = url.pathExtension
                    name =
                        ending.isEmpty
                            || suggested.lowercased().hasSuffix("." + ending.lowercased())
                        ? suggested : "\(suggested).\(ending)"
                }
                continuation.resume(returning: (aside, name))
            }
        }
        guard let (url, name) = copy else { return false }
        defer { try? FileManager.default.removeItem(at: url) }
        return
            (try? draft?.add(
                copying: url, name: name,
                type: type.preferredMIMEType ?? "application/octet-stream")) != nil
    }

    private func keep(_ url: URL, type: UTType?) {
        guard draft != nil else {
            hasLeftFilesOut = true
            return
        }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try draft?.add(
                copying: url, name: url.lastPathComponent,
                type: type?.preferredMIMEType ?? "application/octet-stream")
        } catch {
            draft?.message.unreadable.append(url.lastPathComponent)
        }
    }

    private enum Loaded: Sendable {
        case url(URL)
        case text(String)
        case image(Data)
    }

    /// One item under one of its types. Apps hand over a value, its bytes or a
    /// file for the same type, so all are understood.
    private func load(_ provider: NSItemProvider, as type: UTType) async -> Loaded? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                let loaded: Loaded? =
                    switch item {
                    case let url as URL: .url(url)
                    case let text as String:
                        type.conforms(to: .url) ? URL(string: text).map(Loaded.url) : .text(text)
                    case let text as NSAttributedString: .text(text.string)
                    case let image as UIImage: image.pngData().map(Loaded.image)
                    case let data as Data where type.conforms(to: .url):
                        URL(dataRepresentation: data, relativeTo: nil).map(Loaded.url)
                    case let data as Data where type.conforms(to: .image):
                        UIImage(data: data)?.pngData().map(Loaded.image)
                    case let data as Data:
                        String(data: data, encoding: .utf8).map(Loaded.text)
                    default: nil
                    }
                continuation.resume(returning: loaded)
            }
        }
    }
}

@MainActor
@Observable
private final class ShareProgress {
    enum State { case working, kept, failed, needsAppGroup }

    var state = State.working
}

private struct ShareView: View {
    let progress: ShareProgress
    let close: () -> Void

    var body: some View {
        switch progress.state {
        case .working:
            ProgressView { Text(.core("Taking over what you share…")) }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .kept:
            message(
                .core("Kept in plMail"), .core("Open plMail to write the message."),
                systemImage: "tray.and.arrow.down")
        case .failed:
            message(
                .core("Couldn't share that"), .core("plMail couldn't read anything in it."),
                systemImage: "exclamationmark.triangle")
        case .needsAppGroup:
            message(
                .core("Couldn't share that"),
                .core(
                    "Files need a build of plMail signed with a paid Apple developer account. Text and links work."
                ), systemImage: "exclamationmark.triangle")
        }
    }

    private func message(
        _ title: LocalizedStringResource, _ detail: LocalizedStringResource, systemImage: String
    ) -> some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
            }
        } description: {
            Text(detail)
        } actions: {
            Button(action: close) { Text(.core("Done")) }
                .buttonStyle(.borderedProminent)
        }
    }
}
