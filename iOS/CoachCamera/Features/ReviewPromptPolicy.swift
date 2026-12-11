import Foundation

// When to ask for an App Store rating: only after a photo that was lined up when the shutter was
// pressed is saved, once there have been at least 5 of those on at least 2 different days, never in the
// first session, and at most once per app version. Apple shows its own rating sheet, which may not
// appear at all; it already allows only three a year, so this is the stricter guard. The counts are
// kept in `UserDefaults`.
struct ReviewPromptPolicy {
    static let linedUpSavesNeeded = 5
    static let daysNeeded = 2

    private enum Key {
        static let linedUpSaves = "reviewLinedUpSaves"
        static let days = "reviewLinedUpDays"
        static let lastDay = "reviewLastLinedUpDay"
        static let firstSession = "reviewFirstSession"
        static let promptedVersion = "reviewPromptedVersion"
    }

    // One for each launch of the app, so the first session can be told from later ones.
    static let currentSession = UUID().uuidString

    private let defaults: UserDefaults
    private let version: String
    private let session: String
    private let calendar: Calendar

    init(defaults: UserDefaults = .standard,
         version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         session: String = ReviewPromptPolicy.currentSession,
         calendar: Calendar = .current) {
        self.defaults = defaults
        self.version = version
        self.session = session
        self.calendar = calendar
    }

    /// Photos saved that were lined up when taken.
    var linedUpSaves: Int { defaults.integer(forKey: Key.linedUpSaves) }

    /// Different days with at least one of those.
    var days: Int { defaults.integer(forKey: Key.days) }

    /// Counts a saved photo that was lined up when the shutter was pressed. The first one marks this
    /// launch as the first session.
    func recordLinedUpSave(at date: Date = .now) {
        if defaults.string(forKey: Key.firstSession) == nil {
            defaults.set(session, forKey: Key.firstSession)
        }
        defaults.set(linedUpSaves + 1, forKey: Key.linedUpSaves)
        let day = calendar.startOfDay(for: date)
        if (defaults.object(forKey: Key.lastDay) as? Date) != day {
            defaults.set(day, forKey: Key.lastDay)
            defaults.set(days + 1, forKey: Key.days)
        }
    }

    /// Whether it's time to ask, right after a lined-up photo is saved.
    var isDue: Bool {
        guard !version.isEmpty, defaults.string(forKey: Key.promptedVersion) != version else { return false }
        guard let first = defaults.string(forKey: Key.firstSession), first != session else { return false }
        return linedUpSaves >= Self.linedUpSavesNeeded && days >= Self.daysNeeded
    }

    /// Notes that this version has asked, so it doesn't again.
    func recordAsked() {
        defaults.set(version, forKey: Key.promptedVersion)
    }
}
