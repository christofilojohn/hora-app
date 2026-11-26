import AppIntents
import SwiftUI
import WidgetKit

/// Control Center / Lock Screen control: start "Just 5 minutes" without opening the app.
struct JustFiveControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "eu.aquark.hora.JustFive") {
            ControlWidgetButton(action: JustFiveIntent()) {
                Label("Just 5 minutes", systemImage: "leaf.fill")
            }
        }
        .displayName("Just 5 minutes")
        .description("Starts a tiny five-minute Hora timer.")
    }
}

/// Configurable control: pick one of your Quick start entries.
struct QuickStartControlConfiguration: ControlConfigurationIntent {
    static var title: LocalizedStringResource { "Quick Start" }

    @Parameter(title: "Quick start")
    var quickStart: QuickStartEntity?

    init() {}
}

struct QuickStartControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: "eu.aquark.hora.QuickStart", intent: QuickStartControlConfiguration.self) { config in
            let entry = config.quickStart?.entry ?? QuickStartList.defaults.entries[2]
            ControlWidgetButton(action: StartQuickStartIntent(entry: entry)) {
                Label(entry.title, systemImage: entry.symbol)
            }
        }
        .displayName("Quick start")
        .description("Starts one of your Quick start timers.")
    }
}
