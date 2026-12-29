#if !targetEnvironment(macCatalyst)
import ActivityKit
import Foundation

/// The focus session Live Activity (lock screen + Dynamic Island).
struct FocusActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable { case running, paused }

        var phase: Phase
        /// When the countdown reaches zero (device clock), while running.
        var endsAt: Date?
        /// Frozen remaining seconds, while paused.
        var remainingSeconds: Int
        var plannedMinutes: Int
    }

    var sessionId: String
    var title: String
}
#endif
