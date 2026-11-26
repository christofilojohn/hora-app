import SwiftUI
import WidgetKit

@main
struct HoraWidgetsBundle: WidgetBundle {
    var body: some Widget {
        FocusLiveActivity()
        TodayWidget()
        JustFiveControl()
        QuickStartControl()
    }
}
