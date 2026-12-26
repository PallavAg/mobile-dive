import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// The call in the Dynamic Island and on the Lock Screen. Closed, it is only a
/// symbol, because the recording and the way back leave no room for words. Held
/// open, it has the request and the step.
struct CallIsland: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DiveCallAttributes.self) { context in
            CallCard(call: CallSight(context.state, gone: context.isStale))
        } dynamicIsland: { context in
            let call = CallSight(context.state, gone: context.isStale)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { CallMark(call: call).frame(width: 38, height: 38).padding(.leading, 6).padding(.top, 6) }
                DynamicIslandExpandedRegion(.center) { CallTitle(call: call, flat: true).foregroundStyle(.white) }
                DynamicIslandExpandedRegion(.trailing) { CallStop(size: 38).padding(.trailing, 6).padding(.top, 6) }
                DynamicIslandExpandedRegion(.bottom) {
                    CallWords(call: call).foregroundStyle(.white).padding(.horizontal, 10).padding(.top, 2)
                }
            } compactLeading: {
                // iOS cuts off whatever reaches the edge, like the ring.
                CallMark(call: call).frame(width: 22, height: 22).padding(2)
            } compactTrailing: {
                EmptyView()
            } minimal: {
                CallMark(call: call).frame(width: 24, height: 24)
            }
        }
    }
}

private struct CallSight {
    let stage: CallStage?
    let since: Date?
    let word: String
    init(_ state: DiveCallAttributes.ContentState, gone: Bool) {
        since = state.connectedAt
        stage = gone || state.connectedAt == nil ? nil : state.stage
        word = gone ? "Ended" : state.connectedAt == nil ? "Connecting" : state.stage?.kind.word ?? "Live"
    }
}

/// The symbol of the stage. Its ring fills in the time a step usually takes.
private struct CallMark: View {
    let call: CallSight
    var body: some View {
        GeometryReader { space in
            let size = min(space.size.width, space.size.height)
            ZStack {
                if let stage = call.stage {
                    Circle().stroke(lineWidth: size * 0.09).opacity(stage.from == nil ? 0 : 0.25)
                    if let from = stage.from, let until = stage.until {
                        ProgressView(timerInterval: from...until, countsDown: false) {} currentValueLabel: {}
                            .progressViewStyle(.circular)
                    }
                    Image(systemName: stage.kind.symbol)
                        .font(.system(size: size * (stage.from == nil ? 0.62 : 0.42), weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                } else {
                    Image(.skydive).font(.system(size: size * 0.75))
                }
            }
            .frame(width: space.size.width, height: space.size.height)
        }
        .foregroundStyle(tone).tint(tone)
        .accessibilityLabel(call.word)
    }
    private var tone: Color {
        switch call.stage?.kind {
        case .done: Color(red: 0.24, green: 0.8, blue: 0.55)
        case .asking, .stopped: .orange
        default: .primary
        }
    }
}

private struct CallTitle: View {
    let call: CallSight
    /// One line in the island, which is at most 160 points tall.
    var flat = false
    var body: some View {
        let row = flat ? AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 1))
        row {
            Text(call.word).font(.headline).layoutPriority(1)
            more.font(.subheadline).monospacedDigit().opacity(0.65)
        }
        .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
    private var more: Text {
        guard let stage = call.stage else { return call.since.map { Text($0, style: .timer) } ?? Text("Mobile Dive") }
        let step = stage.step > 0 ? "Step \(stage.step)" : ""
        if let began = stage.began { return Text(step.isEmpty ? "" : step + " · ") + Text(began, style: .timer) }
        guard stage.kind.ended, let took = stage.took else { return Text("Mobile Dive") }
        let steps = stage.step > 0 ? "\(stage.step) step\(stage.step == 1 ? "" : "s") · " : ""
        return Text(steps + Duration.seconds(took).formatted(.units(allowed: [.minutes, .seconds], width: .abbreviated, fractionalPart: .hide)))
    }
}

/// What its owner asked for and what it does about it. Hidden while locked.
private struct CallWords: View {
    let call: CallSight
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let stage = call.stage {
                if !stage.request.isEmpty { Text("“\(stage.request)”").font(.subheadline.weight(.semibold)).lineLimit(1) }
                if !stage.detail.isEmpty { Text(stage.detail).font(.subheadline).opacity(0.75).lineLimit(2).fixedSize(horizontal: false, vertical: true) }
                else if stage.request.isEmpty { Text("Say what to do.").font(.subheadline).opacity(0.75) }
            }
        }
        .privacySensitive().frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct CallStop: View {
    var size: CGFloat = 44
    var body: some View {
        Button(intent: DiveControlIntent(.stop)) {
            Image(systemName: "stop.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                .frame(width: size, height: size).background(Color(red: 0.84, green: 0.19, blue: 0.12), in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel("Stop call")
    }
}

private struct CallCard: View {
    let call: CallSight
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                CallMark(call: call).frame(width: 40, height: 40)
                CallTitle(call: call)
                CallStop()
            }
            if call.stage != nil { CallWords(call: call) }
        }
        .padding(16).foregroundStyle(.black).environment(\.colorScheme, .light)
        // Drawn here, because iOS mixes a tint with the wallpaper.
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(red: 0.973, green: 0.969, blue: 0.957))
    }
}
