import Foundation
import Testing

@testable import PLMailCore

@Suite("Template markup")
struct TemplateMarkupTests {
    @Test("an open marker is found with what it reads as")
    func openMarker() {
        // As the local server rendered it, without a recipient.
        let insertion = TemplateMarkup.insertion(
            htmlBody:
                "<p>Hi <span data-pl-var=\"recipient.first_name\">First name</span>,</p><p>just checking in about last week.</p>",
            subject: "Quick follow-up, {{recipient.first_name}}")

        #expect(
            insertion.openMarkers == [.init(variable: "recipient.first_name", label: "First name")])
        #expect(insertion.signature == nil)
        #expect(
            TemplateMarkup.openVariables(inSubject: insertion.subject ?? "") == [
                "recipient.first_name"
            ])
    }

    @Test("the signature block comes out as text, nested divs and all")
    func signatureBlock() {
        let html =
            "<p>Hello</p><div class=\"pl-signature\" data-pl-signature><div>Dana</div><div>Support</div></div><p>after</p>"
        let insertion = TemplateMarkup.insertion(htmlBody: html, subject: nil)

        #expect(insertion.bodyHTML == "<p>Hello</p><p>after</p>")
        #expect(insertion.signature?.contains("Dana") == true)
        #expect(insertion.signature?.contains("Support") == true)
        #expect(insertion.isSignaturePinned == false)
    }

    @Test("a pinned signature says so")
    func pinned() {
        let html =
            "<p>Hi</p><div class=\"pl-signature\" data-pl-signature data-pl-signature-pinned><p>Sales</p></div>"
        #expect(TemplateMarkup.insertion(htmlBody: html, subject: nil).isSignaturePinned)
    }

    @Test("no first name is guessed from an address")
    func values() {
        #expect(
            TemplateMarkup.value(
                of: "recipient.first_name", name: "Dana Whitfield", email: "d@x.org") == "Dana")
        #expect(
            TemplateMarkup.value(of: "recipient.first_name", name: nil, email: "dana@x.org") == nil)
        #expect(
            TemplateMarkup.value(of: "recipient.email", name: nil, email: "dana@x.org")
                == "dana@x.org")
        #expect(
            TemplateMarkup.fillSubject(
                "Hi {{recipient.first_name}} {{recipient.name}}", name: nil, email: "a@b.c")
                == "Hi {{recipient.first_name}} {{recipient.name}}")
        #expect(
            TemplateMarkup.fillSubject(
                "Hi {{recipient.first_name}}", name: "Dana Whitfield", email: "a@b.c")
                == "Hi Dana")
    }

    @Test("a kept template names the signature instead of copying it")
    func templateBody() {
        #expect(
            TemplateMarkup.templateBody(html: "<p>x</p>", hasSignature: true)
                == "<p>x</p><p>{{signature}}</p>")
        #expect(TemplateMarkup.templateBody(html: "<p>x</p>", hasSignature: false) == "<p>x</p>")
    }
}
