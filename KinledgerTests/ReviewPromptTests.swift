import Foundation
import Testing
@testable import Kinledger

/// The rating prompt comes after real use, once per milestone.
struct ReviewPromptTests {
    private func freshDefaults() -> UserDefaults {
        let name = "ReviewPromptTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    @Test func asksAtMilestonesOnly() {
        let defaults = freshDefaults()
        for n in [1, 2, 3, 4, 6, 24, 26] {
            #expect(!ReviewPrompt.claim(entries: n, defaults: defaults))
        }
        #expect(ReviewPrompt.claim(entries: 5, defaults: defaults))
        #expect(ReviewPrompt.claim(entries: 25, defaults: defaults))
    }

    @Test func asksOncePerMilestone() {
        let defaults = freshDefaults()
        #expect(ReviewPrompt.claim(entries: 5, defaults: defaults))
        // an entry deleted and logged again brings the count back to 5
        #expect(!ReviewPrompt.claim(entries: 5, defaults: defaults))
    }
}
