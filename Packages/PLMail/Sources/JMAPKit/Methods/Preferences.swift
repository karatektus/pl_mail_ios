import Foundation

/// The rest of Settings (pl_mail#1119): one per-user object, the same values
/// the web reads. Every property is spelled out by the server; a missing one
/// (an older server) decodes to the web's default.
public struct Preferences: Hashable, Sendable, Decodable {
    public var firstName = ""
    public var lastName = ""
    public var jobTitle: String?
    public var phone: String?
    /// IANA; nil follows the server's default.
    public var timeZone: String?
    /// nil follows the server's default.
    public var locale: String?
    /// Seconds; 0 at once, nil never.
    public var markReadAfter: Int? = 0
    public var conversationView = true
    public var newestFirst = false
    public var swipeLeft = "archive"
    public var swipeRight = "read_unread"
    public var deleteNowButtons = false
    public var searchSort = "recent"
    public var accountInboxTabs = false
    public var labelsByAccount = false
    public var foldersInLabels = false
    /// nil: until unpinned.
    public var pinDurationDays: Int?
    public var pinKeepOnMove = true
    public var pinReminderAt = 20
    public var notificationContent = false
    public var protectSubject = true
    public var autocryptHeader = true
    public var attachPublicKey = false
    public var signPlainMail = false
    public var blockPartialEncryption = false
    public var lookUpKeyServers = true
    public var publishLibravatar = false
    /// The sorting card (pl_mail#1124): tabs at all, what files mail into
    /// them (`rules` or `assistant`), and whether that outranks the provider.
    public var inboxTabs = true
    public var tabSorting = "rules"
    public var tabSortingOverridesProvider = false
    /// Settings → Assistant (pl_mail#1126): the person's own switch per
    /// feature key, and what they told the assistant.
    public var assistantFeatures: [String: Bool] = [:]
    public var assistantAboutMe = ""
    public var assistantInstructions = ""
    public var assistantReplyContext = "message"
    /// Nil: the person's own language.
    public var assistantTranslateInto: String?
    /// Reading and writing (pl_mail#1128): the list's look, kept as the
    /// server's object so a key this build does not know survives.
    public var messageList: [String: JSONValue] = [:]
    public var forwardQuoteFolded = true
    /// `optimistic` or `hold`.
    public var sendFeedback = "optimistic"
    /// Whether Reply all stands before Reply where both are offered.
    public var replyAllByDefault = false
    /// How long a send is held so it can be called back; 0 is Off.
    public var undoSendSeconds = 10

    public init() {}

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case firstName, lastName, jobTitle, phone, timeZone, locale, markReadAfter
        case conversationView, newestFirst, swipeLeft, swipeRight, deleteNowButtons, searchSort
        case accountInboxTabs, labelsByAccount, foldersInLabels, pinDurationDays, pinKeepOnMove
        case pinReminderAt, notificationContent, protectSubject, autocryptHeader, attachPublicKey
        case signPlainMail, blockPartialEncryption, lookUpKeyServers, publishLibravatar
        case inboxTabs, tabSorting, tabSortingOverridesProvider
        case assistantFeatures, assistantAboutMe, assistantInstructions, assistantReplyContext
        case assistantTranslateInto, messageList, forwardQuoteFolded, sendFeedback
        case replyAllByDefault, undoSendSeconds
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            (try? c.decodeIfPresent(T.self, forKey: key)) ?? fallback
        }
        let base = Preferences()
        firstName = value(.firstName, base.firstName)
        lastName = value(.lastName, base.lastName)
        jobTitle = try? c.decodeIfPresent(String.self, forKey: .jobTitle)
        phone = try? c.decodeIfPresent(String.self, forKey: .phone)
        timeZone = try? c.decodeIfPresent(String.self, forKey: .timeZone)
        locale = try? c.decodeIfPresent(String.self, forKey: .locale)
        markReadAfter =
            c.contains(.markReadAfter)
            ? (try? c.decodeIfPresent(Int.self, forKey: .markReadAfter)) : 0
        conversationView = value(.conversationView, base.conversationView)
        newestFirst = value(.newestFirst, base.newestFirst)
        swipeLeft = value(.swipeLeft, base.swipeLeft)
        swipeRight = value(.swipeRight, base.swipeRight)
        deleteNowButtons = value(.deleteNowButtons, base.deleteNowButtons)
        searchSort = value(.searchSort, base.searchSort)
        accountInboxTabs = value(.accountInboxTabs, base.accountInboxTabs)
        labelsByAccount = value(.labelsByAccount, base.labelsByAccount)
        foldersInLabels = value(.foldersInLabels, base.foldersInLabels)
        pinDurationDays = try? c.decodeIfPresent(Int.self, forKey: .pinDurationDays)
        pinKeepOnMove = value(.pinKeepOnMove, base.pinKeepOnMove)
        pinReminderAt = value(.pinReminderAt, base.pinReminderAt)
        notificationContent = value(.notificationContent, base.notificationContent)
        protectSubject = value(.protectSubject, base.protectSubject)
        autocryptHeader = value(.autocryptHeader, base.autocryptHeader)
        attachPublicKey = value(.attachPublicKey, base.attachPublicKey)
        signPlainMail = value(.signPlainMail, base.signPlainMail)
        blockPartialEncryption = value(.blockPartialEncryption, base.blockPartialEncryption)
        lookUpKeyServers = value(.lookUpKeyServers, base.lookUpKeyServers)
        publishLibravatar = value(.publishLibravatar, base.publishLibravatar)
        inboxTabs = value(.inboxTabs, base.inboxTabs)
        tabSorting = value(.tabSorting, base.tabSorting)
        tabSortingOverridesProvider = value(
            .tabSortingOverridesProvider, base.tabSortingOverridesProvider)
        assistantFeatures = value(.assistantFeatures, base.assistantFeatures)
        assistantAboutMe = value(.assistantAboutMe, base.assistantAboutMe)
        assistantInstructions = value(.assistantInstructions, base.assistantInstructions)
        assistantReplyContext = value(.assistantReplyContext, base.assistantReplyContext)
        assistantTranslateInto = try? c.decodeIfPresent(
            String.self, forKey: .assistantTranslateInto)
        messageList = value(.messageList, base.messageList)
        forwardQuoteFolded = value(.forwardQuoteFolded, base.forwardQuoteFolded)
        sendFeedback = value(.sendFeedback, base.sendFeedback)
        replyAllByDefault = value(.replyAllByDefault, base.replyAllByDefault)
        undoSendSeconds = value(.undoSendSeconds, base.undoSendSeconds)
    }
}

/// The choices and ranges the server accepts.
public struct PreferencesCapability: Hashable, Sendable, Decodable {
    public var locales: [String]
    public var swipeActions: [String]
    public var searchSorts: [String]
    public var markReadMaxSeconds: Int
    public var pinDurationMaxDays: Int
    public var pinReminderMax: Int
    /// What can sort mail into tabs, and whether the assistant may be chosen.
    public var tabSortings: [String] = ["rules", "assistant"]
    public var tabSortingAssistant = false
    /// The assistant features the installation offers; the others cannot be
    /// switched on.
    public var assistantFeatures: [String] = []
    public var assistantReplyContexts: [String] = ["none", "message", "thread"]
    public var translationLanguages: [String] = []
    public var assistantAboutMeMax = 1200
    public var assistantInstructionsMax = 600
    /// Each list key's choices: strings, or `[true, false]` for a switch.
    public var messageList: [String: [JSONValue]] = [:]
    public var sendFeedbacks: [String] = ["optimistic", "hold"]

    private enum CodingKeys: String, CodingKey {
        case locales, swipeActions, searchSorts, markReadMaxSeconds, pinDurationMaxDays,
            pinReminderMax, tabSortings, tabSortingAssistant, assistantFeatures,
            assistantReplyContexts, translationLanguages, assistantAboutMeMax,
            assistantInstructionsMax, messageList, sendFeedbacks
    }

    public init(
        locales: [String] = ["en", "de"],
        swipeActions: [String] = ["read_unread", "archive", "star", "pin", "trash", "none"],
        searchSorts: [String] = ["recent", "relevance"], markReadMaxSeconds: Int = 300,
        pinDurationMaxDays: Int = 3650,
        pinReminderMax: Int = 999
    ) {
        self.locales = locales
        self.swipeActions = swipeActions
        self.searchSorts = searchSorts
        self.markReadMaxSeconds = markReadMaxSeconds
        self.pinDurationMaxDays = pinDurationMaxDays
        self.pinReminderMax = pinReminderMax
    }

    public init(from decoder: any Decoder) throws {
        let base = PreferencesCapability()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        locales = (try? c.decodeIfPresent([String].self, forKey: .locales)) ?? base.locales
        swipeActions =
            (try? c.decodeIfPresent([String].self, forKey: .swipeActions)) ?? base.swipeActions
        searchSorts =
            (try? c.decodeIfPresent([String].self, forKey: .searchSorts)) ?? base.searchSorts
        markReadMaxSeconds =
            (try? c.decodeIfPresent(Int.self, forKey: .markReadMaxSeconds))
            ?? base.markReadMaxSeconds
        pinDurationMaxDays =
            (try? c.decodeIfPresent(Int.self, forKey: .pinDurationMaxDays))
            ?? base.pinDurationMaxDays
        pinReminderMax =
            (try? c.decodeIfPresent(Int.self, forKey: .pinReminderMax)) ?? base.pinReminderMax
        tabSortings =
            (try? c.decodeIfPresent([String].self, forKey: .tabSortings)) ?? base.tabSortings
        tabSortingAssistant =
            (try? c.decodeIfPresent(Bool.self, forKey: .tabSortingAssistant))
            ?? base.tabSortingAssistant
        assistantFeatures =
            (try? c.decodeIfPresent([String].self, forKey: .assistantFeatures))
            ?? base.assistantFeatures
        assistantReplyContexts =
            (try? c.decodeIfPresent([String].self, forKey: .assistantReplyContexts))
            ?? base.assistantReplyContexts
        translationLanguages =
            (try? c.decodeIfPresent([String].self, forKey: .translationLanguages))
            ?? base.translationLanguages
        assistantAboutMeMax =
            (try? c.decodeIfPresent(Int.self, forKey: .assistantAboutMeMax))
            ?? base.assistantAboutMeMax
        assistantInstructionsMax =
            (try? c.decodeIfPresent(Int.self, forKey: .assistantInstructionsMax))
            ?? base.assistantInstructionsMax
        messageList =
            (try? c.decodeIfPresent([String: [JSONValue]].self, forKey: .messageList))
            ?? base.messageList
        sendFeedbacks =
            (try? c.decodeIfPresent([String].self, forKey: .sendFeedbacks)) ?? base.sendFeedbacks
    }
}

public struct PreferencesGet: JMAPMethod {
    public static let name = "Preferences/get"
    public static let capability = Capability.preferences

    public struct Result: Decodable, Sendable {
        public var list: [Preferences]
    }

    public var arguments = TemplateGet.Arguments()

    public init() {}
}

public struct PreferencesSet: JMAPMethod {
    public static let name = "Preferences/set"
    public static let capability = Capability.preferences

    public struct Arguments: Encodable, Sendable {
        public var update: [String: [String: JSONValue]]
    }

    public struct Refusal: Decodable, Sendable {
        public var type: String
        public var description: String?
    }

    public struct Result: Decodable, Sendable {
        public var notUpdated: [String: Refusal]?
    }

    public var arguments: Arguments

    public init(_ patch: [String: JSONValue]) {
        arguments = Arguments(update: ["singleton": patch])
    }
}
