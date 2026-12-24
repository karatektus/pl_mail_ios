public import Foundation
import Observation
import Synchronization

/// How the app writes a time of day: as the language does, or in the 12 or 24
/// hours the person chose in Settings (#36).
///
/// One value for the process rather than something handed down the view tree,
/// because half of what writes a time is no view: an undo toast, a formatter.
/// It is observable all the same, so a view that writes a time while drawing
/// is drawn again when the choice changes.
///
/// The hours are put into the **locale** rather than into a pattern, so each
/// language still says where its "PM" goes and how a date joins a time.
public final class AppClock: Observable, Sendable {
    public static let shared = AppClock()

    /// Where the choice is kept, so it holds before the first answer.
    static let storageKey = "plmail.general.clock"

    private let registrar = ObservationRegistrar()
    private let stored: Mutex<String?>

    init(choice: String? = UserDefaults.standard.string(forKey: AppClock.storageKey)) {
        stored = Mutex(choice)
    }

    /// `12`, `24`, or nil to follow the language.
    public var choice: String? {
        registrar.access(self, keyPath: \.choice)
        return stored.withLock { $0 }
    }

    func adopt(_ choice: String?, defaults: UserDefaults = .standard) {
        defaults.set(choice, forKey: Self.storageKey)
        guard stored.withLock({ $0 }) != choice else { return }

        registrar.withMutation(of: self, keyPath: \.choice) {
            stored.withLock { $0 = choice }
        }
    }

    /// The device's locale, counting hours as chosen.
    public var locale: Locale { Self.locale(.autoupdatingCurrent, choice: choice) }

    static func locale(_ base: Locale, choice: String?) -> Locale {
        let cycle: Locale.HourCycle
        switch choice {
        case "12": cycle = .oneToTwelve
        case "24": cycle = .zeroToTwentyThree
        // Nothing chosen, or a choice this version does not know.
        default: return base
        }

        var components = Locale.Components(locale: base)
        components.hourCycle = cycle

        return Locale(components: components)
    }
}

extension Date {
    /// `formatted(date:time:)` on the person's clock. For anything the app
    /// shows; the date line of a quoted mail keeps the language's own form,
    /// because its reader is somebody else.
    public func onClock(
        date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle
    ) -> String {
        onClock(Date.FormatStyle(date: date, time: time))
    }

    /// The same for a style put together field by field.
    public func onClock(_ style: Date.FormatStyle) -> String {
        formatted(style.locale(AppClock.shared.locale))
    }
}
