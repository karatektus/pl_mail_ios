#if os(iOS)

import PLMailCore
import SwiftUI

/// Which conversations stand beside each other in the list on screen, for the
/// reader that has to know what comes next (#36).
///
/// The list fills it in and the shell reads it; the two are columns apart, and
/// the rows are the list's own to build. A function rather than an array: the
/// order is wanted once in a while and changes on every sync.
@MainActor
final class OpenListOrder {
    /// The rows that open in the reader, top to bottom.
    var rows: () -> [ThreadRef] = { [] }

    /// What opens once `ref` has left: the row below, the row above, or nil
    /// for the list — which is also the answer where that side has no row.
    ///
    /// Asked **before** the action runs, while `ref` still has a place.
    func neighbour(of ref: ThreadRef, going advance: AutoAdvance) -> ThreadRef? {
        guard advance != .list else { return nil }

        let rows = rows()
        // By id: the reference carries the subject too, which a reply may have
        // changed since the row was opened.
        return rows.firstIndex { $0.id == ref.id }
            .flatMap { advance.index(from: $0, count: rows.count) }
            .map { rows[$0] }
    }
}

extension EnvironmentValues {
    /// Nil where no list stands beside the reader, as in a window of its own.
    @Entry var openListOrder: OpenListOrder?
    /// Called by the list as it acts on the conversation the reader has open.
    @Entry var leaveConversation: (ThreadRef) -> Void = { _ in }
}

#endif
