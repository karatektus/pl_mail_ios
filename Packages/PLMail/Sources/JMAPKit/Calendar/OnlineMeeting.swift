import Foundation

/// The online meeting card's data on an event (`plmail.org:onlineMeeting`,
/// pl_mail#1038): read on the server by the web card's own reader, so the app
/// parses nothing. Absent on an event without a call.
public struct OnlineMeeting: Hashable, Sendable, Codable {
    public struct DialIn: Hashable, Sendable, Codable {
        public var number: String
        /// Dials straight into the call, conference id included.
        public var telUri: String
        public var place: String?

        public init(number: String, telUri: String, place: String? = nil) {
            self.number = number
            self.telUri = telUri
            self.place = place
        }
    }

    public struct Link: Hashable, Sendable, Codable {
        public var label: String
        public var url: String

        public init(label: String, url: String) {
            self.label = label
            self.url = url
        }
    }

    /// `teams`, `zoom`, `meet`, `webex`, `goto`, `jitsi`, `nextcloud`, `other`.
    public var provider: String
    public var joinUrl: String
    public var meetingId: String?
    public var passcode: String?
    public var conferenceId: String?
    public var dialIns: [DialIn]
    public var links: [Link]
    /// What the organiser wrote, without the meeting block.
    public var description: String?

    public init(
        provider: String, joinUrl: String, meetingId: String? = nil, passcode: String? = nil,
        conferenceId: String? = nil, dialIns: [DialIn] = [], links: [Link] = [],
        description: String? = nil
    ) {
        self.provider = provider
        self.joinUrl = joinUrl
        self.meetingId = meetingId
        self.passcode = passcode
        self.conferenceId = conferenceId
        self.dialIns = dialIns
        self.links = links
        self.description = description
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? "other"
        joinUrl = try c.decode(String.self, forKey: .joinUrl)
        meetingId = try c.decodeIfPresent(String.self, forKey: .meetingId)
        passcode = try c.decodeIfPresent(String.self, forKey: .passcode)
        conferenceId = try c.decodeIfPresent(String.self, forKey: .conferenceId)
        dialIns = try c.decodeIfPresent([DialIn].self, forKey: .dialIns) ?? []
        links = try c.decodeIfPresent([Link].self, forKey: .links) ?? []
        description = try c.decodeIfPresent(String.self, forKey: .description)
    }

    /// The service's own name, for the Join button.
    public var serviceName: String? {
        switch provider {
        case "teams": "Microsoft Teams"
        case "zoom": "Zoom"
        case "meet": "Google Meet"
        case "webex": "Webex"
        case "goto": "GoTo Meeting"
        case "jitsi": "Jitsi"
        case "nextcloud": "Nextcloud Talk"
        default: nil
        }
    }
}
