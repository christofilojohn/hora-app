import ActivityKit
import Foundation

/// Live Activity for the one running session. The static part never changes during a
/// session; the content state is the small `FocusActivityState`.
nonisolated struct FocusActivityAttributes: ActivityAttributes {
    typealias ContentState = FocusActivityState

    var sessionID: String
    var hueIndex: Int
    var symbol: String
}
