import AppIntents
import SwiftUI
import WidgetKit

@main struct DiveControls: WidgetBundle {
    var body: some Widget {
        CallButton()
        CallIsland()
    }
}

struct CallButton: ControlWidget {
    struct Provider: ControlValueProvider {
        var previewValue: CallControl { .idle }
        func currentValue() async throws -> CallControl { .read() }
    }

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: CallControl.kind, provider: Provider()) { phase in
            ControlWidgetButton(action: DiveControlIntent(phase.action)) {
                switch phase {
                case .idle: Label("Start a Call", image: .skydive)
                case .starting: Label("Cancel Start", systemImage: "xmark.circle.fill")
                case .live: Label("Stop Call", systemImage: "stop.circle.fill")
                case .stopping: Label("Ending Call…", systemImage: "hourglass")
                }
            }
            .tint(phase == .stopping ? .orange : phase == .live ? .red : .cyan)
        }
        .displayName("Mobile Dive")
        .description("Start or end a Mobile Dive call.")
    }
}
