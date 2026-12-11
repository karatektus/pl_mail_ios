import Foundation
import JMAPKit

/// Sender pictures by their server path. The path changes whenever the
/// picture does, so bytes are kept by path: in memory for this run, on
/// disk in Caches across runs. A path that fails is not asked again this
/// run; the next `Email/get` brings its replacement.
public actor SenderPictures {
    private let client: JMAPClient
    private var memory: [String: Data] = [:]
    private var failed: Set<String> = []
    private var inFlight: [String: Task<Data?, Never>] = [:]
    private let folder: URL

    public init(client: JMAPClient) {
        self.client = client
        folder = URL.cachesDirectory.appending(path: "sender-pictures", directoryHint: .isDirectory)
    }

    public func data(for path: String) async -> Data? {
        if let cached = memory[path] { return cached }
        if failed.contains(path) { return nil }
        if let running = inFlight[path] { return await running.value }

        let file = folder.appending(path: Self.fileName(for: path))
        if let onDisk = try? Data(contentsOf: file) {
            memory[path] = onDisk
            return onDisk
        }

        let client = client
        let task = Task<Data?, Never> { try? await client.data(atPath: path) }
        inFlight[path] = task
        let data = await task.value
        inFlight[path] = nil

        guard let data, data.isEmpty == false else {
            failed.insert(path)
            return nil
        }
        memory[path] = data
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return data
    }

    static func fileName(for path: String) -> String {
        String(path.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
    }
}
