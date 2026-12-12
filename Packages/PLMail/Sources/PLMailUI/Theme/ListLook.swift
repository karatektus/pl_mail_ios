import JMAPKit
import SwiftUI

/// How the message list draws its rows: Settings → Reading and writing →
/// Message list on the web (pl_mail#1128), read from `Preferences.messageList`.
///
/// **What the phone honours, and what it cannot.** `layout` arranges the web's
/// columns and has no meaning in a one-column row; `sender: latest` and
/// `replied` need facts the stored row does not carry yet, and
/// `accountCorner` is the account dot the design keeps off the row. Those keys
/// are kept and written back untouched; everything else is drawn.
public struct ListLook: Equatable, Sendable {
    /// `none`, `inline` (after the subject, on its line), `one` or `two`.
    public var preview = "one"
    /// `hidden`, `icon` or `chips`; the row has no file names, so chips draw
    /// as the icon.
    public var attachments = "icon"
    /// `inline`, `line`, `dots` or `hidden`.
    public var labels = "line"
    /// `smart` or `full`.
    public var date = "smart"
    public var messageCount = true
    /// `hover` (only a set star shows — a touch screen has no hover) or
    /// `always`.
    public var star = "always"
    public var avatars = true
    public var unreadEmphasis: UnreadEmphasis = .standard
    public var tabUnreadCount = true

    public init() {}

    /// From a server older than pl_mail#1128: the theme's three list fields.
    public init(theme: ResolvedTheme) {
        preview = ["none", "one", "two"][min(2, max(0, theme.previewLines))]
        avatars = theme.showsAvatars
        unreadEmphasis = theme.unreadEmphasis
    }

    /// From `Preferences.messageList`; a missing or unknown value keeps the
    /// default, so a partial object draws.
    public init(_ object: [String: JSONValue]) {
        self.init()
        func text(_ key: String) -> String? { object[key]?.stringValue }
        func flag(_ key: String) -> Bool? {
            if case .bool(let value) = object[key] { return value }
            return nil
        }
        preview = text("preview") ?? preview
        attachments = text("attachments") ?? attachments
        labels = text("labels") ?? labels
        date = text("date") ?? date
        star = text("star") ?? star
        messageCount = flag("messageCount") ?? messageCount
        avatars = flag("avatars") ?? avatars
        tabUnreadCount = flag("tabUnreadCount") ?? tabUnreadCount
        unreadEmphasis = UnreadEmphasis.from(wire: text("unreadEmphasis"))
    }

    /// Lines of preview under the subject; 0 for none and for inline.
    public var previewLines: Int {
        switch preview {
        case "two": 2
        case "one": 1
        default: 0
        }
    }

    public var previewInline: Bool { preview == "inline" }
}

extension EnvironmentValues {
    /// Nil until the server's list look is known; the row then reads the
    /// theme's older fields.
    @Entry public var listLook: ListLook?
}
