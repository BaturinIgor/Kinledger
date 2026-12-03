import Foundation

/// When to ask for an App Store rating: after the 5th and the 25th entry, each once.
/// By then the person has used the app for real; iOS itself shows the prompt at most 3 times a year.
enum ReviewPrompt {
    static let milestones = [5, 25]
    static let askedKey = "reviewPrompt.askedAt"

    /// Call when the number of entries grows. Remembers the milestone, so it is asked once.
    @MainActor
    static func shouldAsk(entries: Int, defaults: UserDefaults = .standard) -> Bool {
        guard !ScreenshotData.isActive else { return false }
        return claim(entries: entries, defaults: defaults)
    }

    static func claim(entries: Int, defaults: UserDefaults) -> Bool {
        guard milestones.contains(entries) else { return false }
        var asked = defaults.array(forKey: askedKey) as? [Int] ?? []
        guard !asked.contains(entries) else { return false }
        asked.append(entries)
        defaults.set(asked, forKey: askedKey)
        return true
    }
}
