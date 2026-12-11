import Foundation
import JMAPKit
import SwiftUI

extension ComposeModel {
    /// Whether the server has templates at all.
    public var offersTemplates: Bool { templatesCapability != nil }

    /// The templates the user may insert: their own and their
    /// organisation's, those filed under the account written from first.
    public func loadTemplates() async throws -> [MailTemplate] {
        var builder = RequestBuilder(session: try await client.session())
        let get = builder.add(TemplateGet())
        let response = try await client.send(builder)
        let list = try response.result(of: get).list
        let account = selectedIdentity?.accountID.rawValue ?? accountIDValue
        return list.sorted { a, b in
            let aHere = a.accountId == account
            let bHere = b.accountId == account
            if aHere != bHere { return aHere }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Asks the server to render a template for this message: its account,
    /// the address in From and the first To recipient.
    public func renderTemplate(_ template: MailTemplate) async throws -> TemplateInsertion {
        let first = RecipientParsing.addresses(in: to).first
        let identity = selectedIdentity
        var builder = RequestBuilder(session: try await client.session())
        let render = builder.add(
            TemplateRender(
                id: template.id, accountID: identity?.accountID ?? accountIDOfComposer,
                identityID: identity?.identity.id, recipient: first))
        let response = try await client.send(builder)
        let rendered = try response.result(of: render)
        return TemplateMarkup.insertion(htmlBody: rendered.htmlBody, subject: rendered.subject)
    }

    /// Puts a rendered template in at the caret (or over the selection),
    /// never inside the signature. The subject fills an empty subject line
    /// only; a signature in the template replaces the one the composer
    /// opened with.
    public func insert(_ insertion: TemplateInsertion, at selection: inout AttributedTextSelection)
    {
        var (start, end) = offsets(of: selection)

        // What the user wrote, without the signature the app appended.
        var signature = appendedSignature
        var typed = body
        if let signature, String(typed.characters.suffix(signature.count)) == signature {
            typed.removeSubrange(
                typed.characters.index(typed.endIndex, offsetBy: -signature.count)..<typed.endIndex)
        } else {
            signature = nil
        }
        let typedCount = typed.characters.count
        start = min(start, typedCount)
        end = min(max(end, start), typedCount)

        var inserted = MailHTML.attributedString(fromHTML: insertion.bodyHTML)
        while inserted.characters.last?.isNewline == true {
            inserted.removeSubrange(
                inserted.characters.index(before: inserted.endIndex)..<inserted.endIndex)
        }

        let lower = typed.characters.index(typed.startIndex, offsetBy: start)
        let upper = typed.characters.index(typed.startIndex, offsetBy: end)
        typed.replaceSubrange(lower..<upper, with: inserted)

        if let text = insertion.signature {
            let block = Self.signatureBlock(text)
            signature = block
            appendedSignature = block
            isSignaturePinned = insertion.isSignaturePinned
        }
        if let signature { typed.append(AttributedString(signature)) }
        body = typed

        if subject.trimmingCharacters(in: .whitespaces).isEmpty, let new = insertion.subject,
            new.isEmpty == false
        {
            subject = new
        }
        openMarkers += insertion.openMarkers
        fillOpenMarkers()

        let caret = body.characters.index(
            body.startIndex, offsetBy: start + inserted.characters.count)
        selection = AttributedTextSelection(insertionPoint: caret)
    }

    private func offsets(of selection: AttributedTextSelection) -> (Int, Int) {
        let characters = body.characters
        switch selection.indices(in: body) {
        case .insertionPoint(let index):
            let offset = characters.distance(from: characters.startIndex, to: index)
            return (offset, offset)
        case .ranges(let ranges):
            guard let first = ranges.ranges.first, let last = ranges.ranges.last else {
                return (characters.count, characters.count)
            }
            return (
                characters.distance(from: characters.startIndex, to: first.lowerBound),
                characters.distance(from: characters.startIndex, to: last.upperBound)
            )
        }
    }

    /// Fills open recipient markers once the first To address can answer
    /// them. A marker the user already overwrote is simply gone.
    func fillOpenMarkers() {
        guard let first = RecipientParsing.addresses(in: to).first else { return }

        if TemplateMarkup.openVariables(inSubject: subject).isEmpty == false {
            subject = TemplateMarkup.fillSubject(subject, name: first.name, email: first.email)
        }

        guard openMarkers.isEmpty == false else { return }
        var remaining: [TemplateInsertion.OpenMarker] = []
        var text = body
        for marker in openMarkers {
            guard let range = text.range(of: marker.label) else { continue }
            guard
                let value = TemplateMarkup.value(
                    of: marker.variable, name: first.name, email: first.email)
            else {
                remaining.append(marker)
                continue
            }
            text.replaceSubrange(
                range,
                with: AttributedString(
                    value, attributes: text[range].runs.first?.attributes ?? .init()))
        }
        openMarkers = remaining
        if text != body { body = text }
    }

    /// The open markers still in the message, by what they read as: the
    /// composer asks before sending while any remain, since a message sent
    /// with one reads "Hi First name,".
    public var unfilledTemplateFields: [String] {
        let plain = String(body.characters)
        let inBody = openMarkers.filter { plain.contains($0.label) }.map(\.label)
        return inBody + TemplateMarkup.openVariables(inSubject: subject).map { "{{\($0)}}" }
    }

    /// Keeps what has been written as a template, named after the subject
    /// and filed under the account it is written from.
    public func saveAsTemplate(fallbackName: String) async throws {
        var written = body
        if let appendedSignature,
            String(written.characters.suffix(appendedSignature.count)) == appendedSignature
        {
            written.removeSubrange(
                written.characters.index(
                    written.endIndex, offsetBy: -appendedSignature.count)..<written.endIndex)
        }
        let name = subject.trimmingCharacters(in: .whitespaces)
        let fields = TemplateFields(
            name: name.isEmpty ? fallbackName : name, subject: .some(name.isEmpty ? nil : name),
            htmlBody: TemplateMarkup.templateBody(
                html: MailHTML.html(from: written), hasSignature: appendedSignature != nil),
            accountId: .some((selectedIdentity?.accountID ?? accountIDOfComposer).rawValue))
        var builder = RequestBuilder(session: try await client.session())
        let set = builder.add(TemplateSet(create: ["new": fields]))
        let response = try await client.send(builder)
        if let refusal = try response.result(of: set).refusal {
            throw TemplateRefusal(description: refusal.description ?? refusal.type)
        }
    }
}

public struct TemplateRefusal: Error, LocalizedError {
    public var description: String
    public var errorDescription: String? { description }
}
