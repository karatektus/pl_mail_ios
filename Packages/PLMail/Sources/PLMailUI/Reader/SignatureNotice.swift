#if os(iOS)

import PLMailCore
import SwiftUI

/// What the server found in the signature of a message that is signed and not
/// encrypted, above its text: in the frame, where no sender can draw it.
struct SignatureNotice: View {
    let signature: MailSignature
    /// The text was inside the signature and did not come out of it.
    let isUnreadable: Bool

    var body: some View {
        NoticeLine(symbol: symbol, tint: tint, title: title) {
            if isUnreadable {
                Text(.ui("This message couldn't be read."))
            }
            if let signer = signature.signer {
                Text(.ui("Signed by \(signer)"))
                    .textSelection(.enabled)
            }
        }
        .accessibilityIdentifier("signature-notice")
    }

    private var symbol: String {
        switch signature.state {
        case .valid: "checkmark.seal.fill"
        case .invalid, .keyChanged: "exclamationmark.triangle.fill"
        case .untrusted, .unknownKey, .pending: "signature"
        }
    }

    private var tint: Color {
        switch signature.state {
        case .valid: .green
        case .invalid, .keyChanged: .orange
        case .untrusted, .unknownKey, .pending: .secondary
        }
    }

    private var title: LocalizedStringResource {
        switch signature.state {
        case .valid: .ui("Signed, and the signature checks out")
        case .untrusted: .ui("Signed. The message is intact, but nothing confirms who signed it.")
        case .invalid:
            .ui("The signature doesn't match. The message was changed or isn't from the sender.")
        case .unknownKey: .ui("Signed with a key plMail doesn't know yet")
        case .keyChanged: .ui("Signed with a different key than the one plMail knows")
        case .pending: .ui("Signed. The signature hasn't been checked yet.")
        }
    }
}

/// Encrypted on its way here, and readable on the server since, because the
/// account keeps decrypted mail. Said, so that a lock never promises more.
struct KeptReadableNotice: View {
    var body: some View {
        NoticeLine(
            symbol: "lock.fill", tint: .secondary,
            title: .ui("Encrypted on arrival · stored readable on this server")
        ) {}
        .accessibilityIdentifier("encryption-notice")
    }
}

/// A symbol, a sentence and what belongs under it.
private struct NoticeLine<Detail: View>: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringResource
    @ViewBuilder let detail: Detail

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.footnote.weight(.medium))
                detail
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
    }
}

#endif
