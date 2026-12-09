import Foundation

// The free plan: 10 photos in all, not per day. Pixlo Pro removes the limit. The count is kept on this
// device and only goes up; it counts photos that reached the photo library, so a failed save is free.
@MainActor @Observable
final class FreePhotos {
    static let limit = 10
    private static let key = "freePhotosTaken"

    private let defaults: UserDefaults

    /// Photos saved so far on the free plan's count.
    private(set) var taken: Int

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        taken = defaults.integer(forKey: Self.key)
    }

    /// Free photos still left, from 10 down to 0.
    var remaining: Int { max(Self.limit - taken, 0) }

    /// Whether all 10 free photos have been taken.
    var isUsedUp: Bool { remaining == 0 }

    /// Counts a photo that was just saved.
    func recordSaved() {
        taken += 1
        defaults.set(taken, forKey: Self.key)
    }
}
