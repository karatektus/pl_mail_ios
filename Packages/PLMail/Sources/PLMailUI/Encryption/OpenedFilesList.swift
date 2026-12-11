#if os(iOS)

import PLMailCore
import SwiftUI

/// The files inside an opened encrypted message. They live in memory; a
/// file is written out only when it is opened, because Quick Look needs a
/// file, and then with complete data protection to a folder removed again
/// when the message leaves the screen and on every launch.
struct OpenedFilesList: View {
    let files: [OpenedMail.Attachment]
    let onPreview: (URL) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(files) { file in
                Button {
                    if let url = OpenedFiles.write(file) { onPreview(url) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.doc")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name)
                                .font(.subheadline)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(
                                ByteCountFormatter.string(
                                    fromByteCount: Int64(file.data.count), countStyle: .file)
                            )
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(
                        theme.palette(for: colorScheme).surface.color,
                        in: .rect(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityHint(Text(.ui("Opens the decrypted file")))
            }
        }
        .onDisappear { OpenedFiles.removeAll() }
    }
}

/// Where opened files are written for Quick Look, and taken away again.
public enum OpenedFiles {
    private static var folder: URL {
        URL.temporaryDirectory.appending(path: "plmail-opened", directoryHint: .isDirectory)
    }

    static func write(_ file: OpenedMail.Attachment) -> URL? {
        let directory = folder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let name =
            file.name.replacingOccurrences(of: "/", with: "_").isEmpty ? "Attachment" : file.name
        let url = directory.appending(path: name.replacingOccurrences(of: "/", with: "_"))
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try file.data.write(to: url, options: [.atomic, .completeFileProtection])
            return url
        } catch {
            return nil
        }
    }

    public static func removeAll() {
        try? FileManager.default.removeItem(at: folder)
    }
}

#endif
