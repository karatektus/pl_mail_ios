import Foundation

/// A rendered template taken apart for a composer that keeps its signature
/// as text beside the body (see `ComposeModel.appendedSignature`).
public struct TemplateInsertion: Equatable, Sendable {
    /// The body without its signature block, still HTML.
    public var bodyHTML: String
    public var subject: String?
    /// The template's signature as text, when it brought one.
    public var signature: String?
    /// Named by the template (`data-pl-signature-pinned`): a From change
    /// leaves it alone.
    public var isSignaturePinned: Bool
    /// The open recipient markers, in order: what each one reads as until
    /// it is filled.
    public var openMarkers: [OpenMarker]

    public struct OpenMarker: Equatable, Sendable {
        public var variable: String
        public var label: String
    }
}

public enum TemplateMarkup {
    /// Takes `Template/render`'s HTML apart.
    public static func insertion(htmlBody: String, subject: String?) -> TemplateInsertion {
        var body = htmlBody
        var signature: String?
        var pinned = false

        if let block = signatureBlock(in: body) {
            let blockHTML = String(body[block])
            pinned = blockHTML.prefix(200).contains("data-pl-signature-pinned")
            let text = MailHTML.plainText(from: MailHTML.attributedString(fromHTML: blockHTML))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            signature = text.isEmpty ? nil : text
            body.removeSubrange(block)
        }

        return TemplateInsertion(
            bodyHTML: body, subject: subject, signature: signature,
            isSignaturePinned: signature != nil && pinned,
            openMarkers: openMarkers(in: body))
    }

    /// The `<div … data-pl-signature …>…</div>` block, nested divs and all.
    static func signatureBlock(in html: String) -> Range<String.Index>? {
        guard let marker = html.range(of: "data-pl-signature"),
            let open = html[..<marker.lowerBound].range(of: "<div", options: .backwards)
        else { return nil }

        var depth = 0
        var cursor = open.lowerBound
        while cursor < html.endIndex {
            let rest = html[cursor...]
            let nextOpen = rest.range(of: "<div", options: .caseInsensitive)
            guard let nextClose = rest.range(of: "</div>", options: .caseInsensitive) else {
                return nil
            }
            if let nextOpen, nextOpen.lowerBound < nextClose.lowerBound {
                depth += 1
                cursor = nextOpen.upperBound
            } else {
                depth -= 1
                cursor = nextClose.upperBound
                if depth == 0 { return open.lowerBound..<cursor }
            }
        }
        return nil
    }

    private static var marker: Regex<(Substring, Substring, Substring)> {
        /<span data-pl-var="([a-z_.]+)">([^<]*)<\/span>/
    }

    static func openMarkers(in html: String) -> [TemplateInsertion.OpenMarker] {
        html.matches(of: marker).map {
            TemplateInsertion.OpenMarker(
                variable: String($0.output.1), label: decodeEntities(String($0.output.2)))
        }
    }

    private static func decodeEntities(_ text: String) -> String {
        text.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(
                of: "&#39;", with: "'"
            )
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// What a recipient variable says for this address. plMail does not
    /// guess a first name from an address, so without a name those stay
    /// open.
    public static func value(of variable: String, name: String?, email: String) -> String? {
        let name = name?.trimmingCharacters(in: .whitespaces) ?? ""
        switch variable {
        case "recipient.email": return email.isEmpty ? nil : email
        case "recipient.name": return name.isEmpty ? nil : name
        case "recipient.first_name":
            return name.split(separator: " ").first.map(String.init)
        default: return nil
        }
    }

    private static var subjectToken: Regex<(Substring, Substring)> {
        /\{\{(recipient\.[a-z_]+)\}\}/
    }

    /// The recipient variables still in a subject line.
    public static func openVariables(inSubject subject: String) -> [String] {
        subject.matches(of: subjectToken).map { String($0.output.1) }
    }

    public static func fillSubject(_ subject: String, name: String?, email: String) -> String {
        subject.replacing(subjectToken) { match in
            value(of: String(match.output.1), name: name, email: email) ?? String(match.output.0)
        }
    }

    /// What has been written, kept as a template: the signature becomes the
    /// `{{signature}}` variable rather than today's text.
    public static func templateBody(html: String, hasSignature: Bool) -> String {
        hasSignature ? html + "<p>{{signature}}</p>" : html
    }
}
