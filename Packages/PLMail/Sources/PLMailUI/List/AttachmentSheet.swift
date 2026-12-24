#if os(iOS)

import PLMailCore
import SwiftUI

/// Which files of a list row to show: those called ``name``, or all of them.
struct RowFiles: Identifiable, Equatable {
    let accountKey: String
    let threadID: String
    /// The one email the row is, in a list with a row per email (#5).
    let emailID: String?
    let name: String?

    var id: String { [accountKey, threadID, emailID ?? "", name ?? ""].joined(separator: "\n") }

    init(row: ListRow, name: String?) {
        accountKey = row.accountKey
        threadID = row.threadID
        emailID = row.email?.emailID
        self.name = name
    }

    /// Its files in a conversation, oldest message first as the row names
    /// them.
    func files(in messages: [MessageSnapshot]) -> [AttachmentSnapshot] {
        messages
            .filter { emailID == nil || $0.emailID == emailID }
            .flatMap(\.attachments)
            .filter { name == nil || $0.name == name }
    }
}

/// A row's attachments, from the bottom of the list: what a tap on one of its
/// chips opens (#43).
///
/// The reader's own grid, so a file is opened and saved here exactly as under
/// its message, without opening the conversation and marking it read.
struct AttachmentSheet: View {
    let files: RowFiles
    let blobs: BlobCache
    let downloadContext: DownloadContext
    let isDeviceOffline: Bool

    @State private var loader: ThreadLoader
    @State private var isLoading = true
    @State private var previewed: URL?
    @Environment(\.dismiss) private var dismiss

    init(files: RowFiles, account: AccountSnapshot, sync: MailSyncService, blobs: BlobCache) {
        self.files = files
        self.blobs = blobs
        isDeviceOffline = sync.isDeviceOffline
        downloadContext = DownloadContext(
            accountID: account.accountID, client: sync.jmapClient,
            credential: sync.serverConnection.credential)
        _loader = State(
            wrappedValue: ThreadLoader(
                threadID: files.threadID, accountKey: files.accountKey,
                accountID: account.accountID, client: sync.jmapClient, store: sync.store))
    }

    private var shown: [AttachmentSnapshot] { files.files(in: loader.messages) }

    var body: some View {
        NavigationStack {
            ScrollView {
                if shown.isEmpty == false {
                    AttachmentsSection(
                        attachments: shown, blobs: blobs, downloadContext: downloadContext,
                        isDeviceOffline: isDeviceOffline, onPreview: { previewed = $0 }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                } else if isLoading {
                    ProgressView().padding(40)
                } else {
                    Text(.ui("The attachments could not be loaded."))
                        .foregroundStyle(.secondary)
                        .padding(24)
                }
            }
            .navigationTitle(Text(.ui("Attachments")))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(.ui("Done")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .quickLookPreview($previewed)
        .task {
            await loader.reload()
            // "All" is all of the conversation's, and the list may have
            // loaded only its newest message. Offline, what the device has is
            // what there is.
            if files.name == nil || shown.isEmpty { await loader.load() }
            isLoading = false
        }
    }
}

#endif
