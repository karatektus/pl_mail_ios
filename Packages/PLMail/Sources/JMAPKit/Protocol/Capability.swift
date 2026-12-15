/// A JMAP capability URN, as it appears in a Session object's `capabilities`
/// and in the `using` array of every request.
///
/// The distinction that matters: the server *advertises* more capabilities than
/// it accepts in `using`, and the two sets are not related. A URN the server
/// does not list in its own `Capability::SUPPORTED` fails the **whole request**
/// with `unknownCapability` — not the one call that wanted it — so a single
/// wrong entry here takes the app off the air rather than degrading a feature.
/// Hence ``supportedInUsing``, and the precondition in `RequestBuilder.add`.
///
/// **`urn:plmail:params:jmap:sync` is deliberately absent, and adding it would
/// be a regression.** The server does list it in `Capability::SUPPORTED`, so
/// declaring it would not be refused *today* — but it buys nothing and costs
/// something. It has no methods: `SessionBuilder` publishes backfill progress
/// under that URN in each account's `accountCapabilities` and nowhere else, and
/// `using` gates method dispatch only, so a client reads exactly the same
/// Session whether it declares the URN or not. Against a plMail predating the
/// commit that put SYNC in `SUPPORTED`, meanwhile, one entry in `using` refuses
/// **every** call in the batch with `unknownCapability` — the whole app, for a
/// capability nothing calls. A URN is worth declaring when a method needs it;
/// this one never will.
public enum Capability: String, Codable, CaseIterable, Sendable {
    case core = "urn:ietf:params:jmap:core"
    case mail = "urn:ietf:params:jmap:mail"
    case submission = "urn:ietf:params:jmap:submission"
    case push = "urn:plmail:params:jmap:push"
    /// APNs, which is a different thing to `push`.
    ///
    /// `push` is Web Push and carries a VAPID key; Web Push cannot reach a
    /// native iOS app, so registering an APNs device token needs its own
    /// advertisement in the Session.
    ///
    /// **Session-only, like `push`.** It was previously spelled
    /// `urn:de:plmail:params:jmap:apns` *and* listed in ``supportedInUsing``,
    /// which matched nothing on the server: `PushSubscription/set` is a Core
    /// method, so declaring this would have refused every request the moment
    /// entitlements stopped gating push. The registration method declares
    /// ``core`` and this URN exists only to be looked for in the Session.
    case apns = "urn:plmail:params:jmap:apns"
    /// plMail's calendar extension.
    ///
    /// The server dropped its vendor `urn:plmail:params:jmap:calendars`
    /// (pl_mail#879) and publishes calendars only under the IETF draft's URN,
    /// in the draft's shape: `calendarIds`, one `recurrenceRule`,
    /// `baseEventId`, and `plmail.org:isRecurring` as a vendor property.
    /// ``CalendarEvent`` decodes those names into plMail's own Swift names.
    case calendars = "urn:ietf:params:jmap:calendars"
    /// plMail's appearance extension — `Appearance/get` and `Appearance/set`.
    ///
    /// **Declarable**, unlike ``push`` and ``apns``: it is in the server's own
    /// `Capability::SUPPORTED`, so the two methods must name it in `using` or
    /// they are not dispatched at all. Getting that backwards is the expensive
    /// mistake in either direction — omitting it fails the two calls, and
    /// inventing a near-miss URN (`urn:ietf:…` rather than `urn:plmail:…`)
    /// fails **every** call batched with them.
    ///
    /// Absent from a Session is an ordinary, supported instance: a self-hosted
    /// server without the extension has no theme to serve and the client falls
    /// back to its local default rather than reporting an error.
    case appearance = "urn:plmail:params:jmap:appearance"

    // plMail's other extensions, each in the server's `Capability::SUPPORTED`
    // (src/Jmap/Protocol/Capability.php), so each may be declared.

    /// `Task/*`, `TaskList/*` — draft-ietf-jmap-tasks.
    case tasks = "urn:ietf:params:jmap:tasks"
    /// RFC 9610 `AddressBook/*`, `ContactCard/*`.
    case ietfContacts = "urn:ietf:params:jmap:contacts"
    /// plMail's `Contact/*`: autocomplete, duplicates, merge.
    case contacts = "urn:plmail:params:jmap:contacts"
    case templates = "urn:plmail:params:jmap:templates"
    case inboxTabs = "urn:plmail:params:jmap:inboxtabs"
    case unifiedInboxes = "urn:plmail:params:jmap:unifiedinboxes"
    case notifications = "urn:plmail:params:jmap:notifications"
    case preferences = "urn:plmail:params:jmap:preferences"
    /// `MailRule/*`: the person's own filters (pl_mail#1121).
    case rules = "urn:plmail:params:jmap:rules"
    /// `UserSettings/*`: the settings tree for the settings screens (pl_mail#1030).
    case userSettings = "urn:ietf:params:jmap:usersettings"
    case integrations = "urn:plmail:params:jmap:integrations"
    case ai = "urn:plmail:params:jmap:ai"
    case sharedMailbox = "urn:plmail:params:jmap:shared-mailbox"
    /// End-to-end encryption: the keyring, contacts' keys (pl_mail#28).
    case keys = "urn:plmail:params:jmap:keys"
    /// `TrustedImageSender/*`: whose remote images load (pl_mail#934).
    case remoteImages = "urn:plmail:params:jmap:remoteimages"
    /// Gmail's emoji reactions (#18, pl_mail#1151): `reaction`, `reactionTo`,
    /// `reactions` and `canReact` on `Email/get`, and `Email/react`.
    case reactions = "urn:plmail:params:jmap:reactions"

    /// The capabilities a request may declare. Advertised ≠ usable.
    public static let supportedInUsing: Set<Capability> = [
        .core, .mail, .submission, .calendars, .appearance, .tasks, .ietfContacts, .contacts,
        .templates, .inboxTabs, .unifiedInboxes, .notifications, .preferences, .integrations, .ai,
        .sharedMailbox, .keys, .remoteImages, .rules, .userSettings, .reactions,
    ]

    public var isSupportedInUsing: Bool {
        Self.supportedInUsing.contains(self)
    }
}
