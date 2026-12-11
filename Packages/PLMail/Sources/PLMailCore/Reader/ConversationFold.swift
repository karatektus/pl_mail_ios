import Foundation

/// What a conversation draws, in order: messages, and folds standing in for
/// runs of older ones (pl_mail#896, pl_mail_android#138, pl_mail_ios#11).
///
/// The rules are the same on web, Android and iOS:
///
/// - A conversation of **5 or more** messages folds; shorter ones do not.
/// - Always shown: the first message, the last two, every unread message and
///   every draft.
/// - Every other message is hidden; each run of **2 or more** hidden messages
///   becomes one fold. A single hidden message is drawn as a row, because
///   folding one message saves nothing.
///
/// **Newest first** (pl_mail#976) turns only the drawing round. What is shown,
/// what is folded and which message is "newest" are decided on the list in
/// conversation order, and then the result is reversed — folds included, so
/// opening one keeps the order. Reversing first would fold a different middle.
public enum ConversationFold {
    public enum Item: Hashable, Sendable {
        /// A message, by its index in conversation order.
        case message(Int)
        /// A run of hidden messages, by index, in drawing order.
        case fold([Int])
    }

    public static let minimumToFold = 5

    /// - Parameters:
    ///   - count: how many messages, oldest first.
    ///   - isKept: whether the message at an index must stay visible on its
    ///     own account (unread, or a draft).
    ///   - opened: folds the user has opened, by their first index in
    ///     conversation order; their messages are drawn as rows.
    ///   - newestFirst: whether the drawing is turned round.
    /// - Returns: what to draw, top to bottom.
    public static func items(
        count: Int,
        isKept: (Int) -> Bool,
        opened: Set<Int> = [],
        newestFirst: Bool = false
    ) -> [Item] {
        var items: [Item] = []

        if count >= minimumToFold {
            var run: [Int] = []

            func flush() {
                if run.count >= 2, opened.contains(run[0]) == false {
                    items.append(.fold(run))
                } else {
                    items.append(contentsOf: run.map(Item.message))
                }
                run = []
            }

            for index in 0..<count {
                let alwaysShown = index == 0 || index >= count - 2 || isKept(index)
                if alwaysShown {
                    flush()
                    items.append(.message(index))
                } else {
                    run.append(index)
                }
            }
            flush()
        } else {
            items = (0..<count).map(Item.message)
        }

        guard newestFirst else { return items }

        return items.reversed().map { item in
            if case .fold(let indices) = item { return .fold(indices.reversed()) }
            return item
        }
    }
}

/// Who is inside a fold, for its card: each sender once, in order of first
/// appearance, with how many messages they wrote.
public struct FoldSenders: Sendable {
    public struct Person: Hashable, Sendable {
        public var name: String?
        public var address: String?
        public var count: Int
        public var displayName: String { name ?? address ?? "?" }
    }

    public private(set) var people: [Person] = []

    public init(_ senders: [(name: String?, address: String?)]) {
        for sender in senders {
            let key = sender.address?.lowercased() ?? sender.name ?? ""
            if let index = people.firstIndex(where: {
                ($0.address?.lowercased() ?? $0.name ?? "") == key
            }) {
                people[index].count += 1
            } else {
                people.append(Person(name: sender.name, address: sender.address, count: 1))
            }
        }
    }

    /// "Ana (3), Ben (2)" — a count only where someone wrote more than once.
    public var summary: String {
        people.map { $0.count > 1 ? "\($0.displayName) (\($0.count))" : $0.displayName }
            .joined(separator: ", ")
    }
}

/// Where the conversation order is kept: a device setting until the web's
/// `reading.newest_first` is published over JMAP.
public enum ConversationOrder {
    public static let storageKey = "plmail.reading.newestFirst"
}
