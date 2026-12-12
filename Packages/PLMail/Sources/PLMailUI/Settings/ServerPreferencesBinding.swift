#if os(iOS)

public import PLMailCore

import JMAPKit
import SwiftUI

/// Settings kept on the server (pl_mail#1119): what changes here changes on
/// the web and in every other app.
extension ServerPreferences {
    /// A control's binding: reads the current value, writes through the
    /// server and shows the change at once.
    func binding<Value: Equatable>(
        _ path: WritableKeyPath<Preferences, Value>, then: (@MainActor () async -> Void)? = nil
    ) -> Binding<Value> {
        Binding(
            get: { (self.current ?? Preferences())[keyPath: path] },
            set: { value in
                Task {
                    if await self.update({ $0[keyPath: path] = value }) { await then?() }
                }
            })
    }
}

#endif
