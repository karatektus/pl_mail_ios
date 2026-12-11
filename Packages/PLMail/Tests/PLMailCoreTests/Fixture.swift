import Foundation

/// A file from Tests/PLMailCoreTests/Fixtures, read beside this source: a
/// resource bundle of the test target's own would shadow PLMailCore's
/// `Bundle.module`, which the localization tests read the catalogues through.
enum Fixture {
    static func data(_ name: String, file: String = #filePath) throws -> Data {
        try Data(
            contentsOf: URL(fileURLWithPath: file).deletingLastPathComponent()
                .appending(path: "Fixtures").appending(path: name))
    }
}
