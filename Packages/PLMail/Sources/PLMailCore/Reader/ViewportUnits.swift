import Foundation

/// Removes CSS declarations sized by the viewport from a message body.
///
/// The reader's web view is sized to the height its content reports. A mail
/// that sizes something by the viewport (`min-height: 100vh` on a wrapper with
/// a footer under it) measures viewport + footer, the view grows to fit, the
/// viewport grows with it, the content grows again — and the message runs on
/// without end, pushing Reply far below a stretch of empty space. The web
/// fixed this in `_frame_script.js` and Android in `ViewportUnits.kt`; this is
/// the same cut, made before the HTML reaches the web view.
///
/// Only the declarations naming a viewport unit (`vh`, `vw`, `vb`, `vi`,
/// `vmin`, `vmax`, and their `s`/`l`/`d` variants) are dropped; the rest of
/// the style stays. In a mail there is no viewport to be relative to anyway —
/// the reader is a column inside a scrolling thread.
public enum ViewportUnits {
    private static let unit = try? NSRegularExpression(
        pattern: #"[\d.][sld]?v(?:h|w|b|i|min|max)\b"#, options: [.caseInsensitive])

    private static let styleAttribute = try? NSRegularExpression(
        pattern: #"(\sstyle\s*=\s*)(["'])(.*?)\2"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    private static let styleElement = try? NSRegularExpression(
        pattern: #"(<style\b[^>]*>)(.*?)(</style\s*>)"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    private static let declaration = try? NSRegularExpression(
        pattern: #"[^;{}]+:[^;{}]+;?"#)

    /// Literal patterns, so `try?` never yields nil in practice; if one ever
    /// did, the body is left as it came rather than the reader failing.
    public static func drop(_ html: String) -> String {
        guard let unit, let styleAttribute, let styleElement, let declaration,
            matches(unit, in: html)
        else { return html }

        let inline = replace(styleAttribute, in: html) { groups in
            let kept = groups[3].split(separator: ";", omittingEmptySubsequences: false)
                .filter { usesViewport(String($0)) == false }
                .joined(separator: ";")
            return groups[1] + groups[2] + kept + groups[2]
        }

        return replace(styleElement, in: inline) { groups in
            let sheet = replace(declaration, in: groups[2]) { found in
                usesViewport(found[0]) ? "" : found[0]
            }
            return groups[1] + sheet + groups[3]
        }
    }

    private static func usesViewport(_ declaration: String) -> Bool {
        guard let unit, let colon = declaration.firstIndex(of: ":") else { return false }
        return matches(unit, in: String(declaration[declaration.index(after: colon)...]))
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// Replaces every match with what `transform` makes of its groups (group 0
    /// is the whole match; a group that did not take part is "").
    private static func replace(
        _ regex: NSRegularExpression, in text: String, _ transform: ([String]) -> String
    ) -> String {
        let source = text as NSString
        var result = ""
        var cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(
                with: NSRange(location: cursor, length: match.range.location - cursor))
            let groups = (0..<match.numberOfRanges).map { index in
                let range = match.range(at: index)
                return range.location == NSNotFound ? "" : source.substring(with: range)
            }
            result += transform(groups)
            cursor = match.range.location + match.range.length
        }
        result += source.substring(from: cursor)
        return result
    }
}
