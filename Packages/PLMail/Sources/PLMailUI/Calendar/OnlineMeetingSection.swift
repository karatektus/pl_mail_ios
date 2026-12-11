#if os(iOS)

import JMAPKit
import SwiftUI
import UIKit

/// The Online meeting card (#15, pl_mail#1037): Join, meeting ID and passcode
/// to copy, dial-in numbers that dial straight into the call, the service's
/// help links, the organiser's own text, and the whole invitation behind a
/// disclosure. Everything comes parsed from the server; nothing is read here.
struct OnlineMeetingSection: View {
    let meeting: OnlineMeeting
    let fullText: String?

    @Environment(\.openURL) private var openURL
    @State private var showsFullText = false
    @State private var copied: String?

    var body: some View {
        Section {
            if let url = URL(string: meeting.joinUrl) {
                Button {
                    // Teams, Zoom and Meet take the link over when installed.
                    openURL(url)
                } label: {
                    Label(joinTitle, systemImage: "video.fill")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
            }

            if let id = meeting.meetingId {
                copyRow(.ui("Meeting ID"), value: id)
            }
            if let passcode = meeting.passcode {
                copyRow(.ui("Passcode"), value: passcode)
            }

            ForEach(Array(meeting.dialIns.prefix(4).enumerated()), id: \.offset) { _, dialIn in
                if let url = URL(string: dialIn.telUri) {
                    Button {
                        openURL(url)
                    } label: {
                        LabeledContent {
                            Image(systemName: "phone.fill")
                        } label: {
                            Text(dialIn.number)
                            if let place = dialIn.place {
                                Text(place)
                            }
                        }
                    }
                    .accessibilityLabel(Text(.ui("Dial in, \(dialIn.number)")))
                }
            }
            if let conference = meeting.conferenceId {
                copyRow(.ui("Conference ID"), value: conference)
            }

            ForEach(meeting.links, id: \.url) { link in
                if let url = URL(string: link.url) {
                    Link(link.label, destination: url)
                        .font(.footnote)
                }
            }
        } header: {
            Text(.ui("Online meeting"))
        }

        if let text = meeting.description, text.isEmpty == false {
            Section {
                Text(text)
            } header: {
                Text(.ui("Notes"))
            }
        }

        if let fullText, fullText.isEmpty == false {
            Section {
                DisclosureGroup(isExpanded: $showsFullText) {
                    Text(fullText)
                        .font(.footnote)
                        .textSelection(.enabled)
                } label: {
                    Text(.ui("Full invitation text"))
                }
            }
        }
    }

    private var joinTitle: String {
        if let service = meeting.serviceName {
            return String(localized: LocalizedStringResource.ui("Join with \(service)"))
        }
        return String(localized: LocalizedStringResource.ui("Join meeting"))
    }

    private func copyRow(_ title: LocalizedStringResource, value: String) -> some View {
        LabeledContent {
            Button {
                UIPasteboard.general.string = value
                copied = value
            } label: {
                HStack(spacing: 6) {
                    Text(value)
                        .monospacedDigit()
                    Image(systemName: copied == value ? "checkmark" : "doc.on.doc")
                }
            }
            .accessibilityLabel(Text(.ui("Copy \(value)")))
        } label: {
            Text(title)
        }
    }
}

#endif
