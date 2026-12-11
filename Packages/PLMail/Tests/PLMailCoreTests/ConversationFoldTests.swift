import Testing

@testable import PLMailCore

@Suite("Folding long conversations")
struct ConversationFoldTests {
    private func items(
        _ count: Int, kept: Set<Int> = [], opened: Set<Int> = [], newestFirst: Bool = false
    ) -> [ConversationFold.Item] {
        ConversationFold.items(
            count: count, isKept: { kept.contains($0) }, opened: opened, newestFirst: newestFirst)
    }

    @Test("four messages never fold")
    func short() {
        #expect(items(4) == [.message(0), .message(1), .message(2), .message(3)])
    }

    @Test("the first and the last two stay; the middle folds")
    func basic() {
        #expect(items(6) == [.message(0), .fold([1, 2, 3]), .message(4), .message(5)])
    }

    @Test("a single hidden message is drawn as a row, not a fold of one")
    func single() {
        // Five messages, an unread one in the middle: 1 and 3 are alone.
        #expect(
            items(5, kept: [2])
                == [.message(0), .message(1), .message(2), .message(3), .message(4)])
    }

    @Test("an unread message keeps its place, with a fold on either side")
    func unreadInTheMiddle() {
        #expect(
            items(9, kept: [4])
                == [
                    .message(0), .fold([1, 2, 3]), .message(4), .fold([5, 6]), .message(7),
                    .message(8),
                ])
    }

    @Test("an opened fold draws its messages as rows")
    func opened() {
        #expect(
            items(6, opened: [1])
                == [.message(0), .message(1), .message(2), .message(3), .message(4), .message(5)])
    }

    @Test("newest first reverses the drawing, the fold's contents too, and folds the same middle")
    func newestFirst() {
        #expect(
            items(6, newestFirst: true)
                == [.message(5), .message(4), .fold([3, 2, 1]), .message(0)])
    }
}

@Suite("Who is in a fold")
struct FoldSendersTests {
    @Test("each sender once, first appearance first, with counts past one")
    func summary() {
        let senders = FoldSenders([
            ("Ana", "ana@x.test"), ("Ben", "ben@x.test"), ("Ana", "ANA@x.test"), (nil, "c@x.test"),
        ])
        #expect(senders.people.map(\.displayName) == ["Ana", "Ben", "c@x.test"])
        #expect(senders.summary == "Ana (2), Ben, c@x.test")
    }
}
