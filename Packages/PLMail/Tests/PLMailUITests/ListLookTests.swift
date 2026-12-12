import JMAPKit
import Testing

@testable import PLMailUI

/// The list look (pl_mail#1128) reaches the row as the server spells it, and a
/// server that has no list look still draws the theme's older three fields.
@Suite("List look")
struct ListLookTests {
    @Test("the server's object, partial or not, sets what the row draws")
    func fromServer() {
        let look = ListLook([
            "preview": .string("inline"), "avatars": .bool(false), "labels": .string("dots"),
            "unreadEmphasis": .string("strong"), "tabUnreadCount": .bool(false),
        ])
        #expect(look.previewInline)
        #expect(look.previewLines == 0, "inline draws on the subject line")
        #expect(look.avatars == false)
        #expect(look.labels == "dots")
        #expect(look.unreadEmphasis == .strong)
        #expect(look.tabUnreadCount == false)
        #expect(look.messageCount, "absent: the default")
        #expect(ListLook(["preview": .string("two")]).previewLines == 2)
    }

    @Test("without one, the theme's preview lines and avatars")
    func fromTheme() {
        var theme = ResolvedTheme()
        theme.previewLines = 0
        theme.showsAvatars = false
        let look = ListLook(theme: theme)
        #expect(look.preview == "none")
        #expect(look.avatars == false)
    }
}
