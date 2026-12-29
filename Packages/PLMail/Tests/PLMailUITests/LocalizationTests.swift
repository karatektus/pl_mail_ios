import Foundation
import Testing

/// The other languages are not translation layers bolted on at the end — the
/// app claims to be in each of them. The failure mode this guards is silent: a
/// key added to `en` and forgotten in another falls through to the English
/// literal at runtime, which looks exactly like a deliberate untranslated term
/// and is spotted by nobody.
///
/// The files are read from source rather than from a bundle so the test names
/// the file a person has to edit, and so it covers both modules from one
/// place.
@Suite("Localisation catalogues")
struct LocalizationTests {
    private static let modules = ["PLMailCore", "PLMailUI"]
    private static let translations = ["de", "fr", "ko", "nl", "ru"]
    private static let languages = ["en"] + translations

    private static func url(module: String, language: String) -> URL {
        URL(filePath: #filePath)
            .deletingLastPathComponent()  // PLMailUITests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // PLMail
            .appending(path: "Sources/\(module)/Resources/\(language).lproj/Localizable.strings")
    }

    private static func strings(module: String, language: String) throws -> [String: String] {
        let data = try Data(contentsOf: url(module: module, language: language))
        let parsed = try PropertyListSerialization.propertyList(
            from: data, options: [], format: nil)

        return try #require(parsed as? [String: String])
    }

    @Test("every English key has a translation, and no more", arguments: modules, translations)
    func noDrift(module: String, language: String) throws {
        let english = try Self.strings(module: module, language: "en")
        let translated = try Self.strings(module: module, language: language)

        let missing = Set(english.keys).subtracting(translated.keys).sorted()
        let extra = Set(translated.keys).subtracting(english.keys).sorted()

        #expect(missing.isEmpty, "\(module): no \(language) for \(missing)")
        #expect(
            extra.isEmpty, "\(module): \(language) for keys no longer in English: \(extra)")
    }

    /// A translation that drops, adds or swaps a placeholder reads another
    /// argument than it was given: a wrong word at best, a crash at worst.
    @Test("a translation takes the arguments English does", arguments: modules, translations)
    func samePlaceholders(module: String, language: String) throws {
        let translated = try Self.strings(module: module, language: language)
        for (key, english) in try Self.strings(module: module, language: "en") {
            #expect(
                Self.placeholders(in: translated[key] ?? "") == Self.placeholders(in: english),
                "\(module)/\(language): \"\(key)\" takes other arguments")
        }
    }

    /// The type of each argument, by its position.
    private static func placeholders(in format: String) -> [Int: String] {
        var found: [Int: String] = [:]
        for (index, match) in format.matches(of: /%(?:(\d+)\$)?(lld|@)/).enumerated() {
            found[match.1.flatMap { Int($0) } ?? index + 1] = String(match.2)
        }
        return found
    }

    /// An empty value is worse than a missing key: the key at least falls
    /// through to English, whereas an empty string renders as a blank button.
    @Test("no translation is blank", arguments: modules)
    func noBlanks(module: String) throws {
        for language in Self.languages {
            for (key, value) in try Self.strings(module: module, language: language) {
                #expect(
                    value.trimmingCharacters(in: .whitespaces).isEmpty == false,
                    "\(module)/\(language): \"\(key)\" is empty")
            }
        }
    }

    /// A duplicated key parses without complaint and the last one wins, so a
    /// second definition of a string someone has already translated silently
    /// replaces it. Counting the assignments against the parsed dictionary is
    /// the only way that shows up.
    @Test("no key is defined twice", arguments: modules)
    func noDuplicates(module: String) throws {
        for language in Self.languages {
            let text = try String(
                contentsOf: Self.url(module: module, language: language), encoding: .utf8)
            let defined = text.split(separator: "\n").filter {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("\"")
            }

            #expect(
                defined.count == (try Self.strings(module: module, language: language)).count,
                "\(module)/\(language): a key is defined more than once")
        }
    }
}
