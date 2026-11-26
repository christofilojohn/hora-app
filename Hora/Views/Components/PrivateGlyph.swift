import SwiftUI

/// Small lock shown next to a private session's or card's name inside the app.
struct PrivateGlyph: View {
    var color: Color = .secondary

    var body: some View {
        Image(systemName: "lock.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .accessibilityLabel("Private")
    }
}

/// The namespace the home card and the Focus screen share for the zoom transition.
enum FocusTransition {
    static let sourceID = "activeSession"
}

private struct FocusTransitionKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var focusTransition: Namespace.ID? {
        get { self[FocusTransitionKey.self] }
        set { self[FocusTransitionKey.self] = newValue }
    }
}
