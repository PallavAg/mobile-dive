import SwiftUI
import UIKit

/// Lets another agent, such as one that tests an app, give tasks during a call.
struct AgentsPage: View {
    @AppStorage(AgentChoice.key) private var on = false
    @AppStorage(AgentChoice.startsKey) private var starts = false
    @AppStorage(AgentChoice.answersKey) private var answers = false
    @State private var code = AgentVault.read()
    @State private var wrong = false
    var body: some View {
        ChoicePage(title: "Agents") {
            FlightSection(footer: starts || answers ? "During a call, agents on your computer can give tasks and read the answers."
                : "During a call, agents on your computer can give tasks and read the answers. You still start every call and answer every question here.") {
                Switch(title: "Let agents give tasks", icon: "terminal", on: $on).disabled(code == nil)
            }
            if on, code != nil {
                FlightSection(footer: "An agent can then share your entire screen with \(Brain.chosen.name) without asking you, whenever this iPhone is unlocked. Your microphone stays silent in those calls. Turn it off when you don’t test with it.") {
                    Switch(title: "Let agents start calls", icon: "phone.arrow.up.right", on: $starts).accessibilityIdentifier("agents.start")
                }
                FlightSection(footer: "When \(Brain.chosen.name) asks before a step of an agent’s task, the agent can say yes without you. That can be a VPN change, and also deleting, sending or paying. You can still answer here first.") {
                    Switch(title: "Let agents answer for you", icon: "checkmark.bubble", on: $answers).accessibilityIdentifier("agents.answer")
                }
            }
            FlightSection(title: code == nil ? "Connect your computer" : "Connected computer",
                          footer: wrong ? "That isn’t a code from dive-agent. Copy it again."
                            : "Run “dive-agent pair” on the computer, then paste here. Anyone with the code can give tasks during your calls.") {
                if let code { FlightRow(title: LocalizedStringKey(code.hosts[0]), icon: "desktopcomputer") { EmptyView() } }
                Button(action: paste) { FlightRow(title: code == nil ? "Paste code" : "Paste another code", icon: "doc.on.clipboard") { EmptyView() } }
                    .buttonStyle(RowButton()).accessibilityIdentifier("agents.paste")
                if code != nil {
                    Button(action: remove) { FlightRow(title: "Remove", icon: "trash").foregroundStyle(FlightPalette.stop) }
                        .buttonStyle(RowButton()).accessibilityIdentifier("agents.remove")
                }
            }
        }
    }
    private func paste() {
        guard let text = UIPasteboard.general.string, AgentVault.save(text) else { wrong = true; return }
        // It opens a way in, so it doesn't stay on the clipboard.
        UIPasteboard.general.items = []
        wrong = false; code = AgentVault.read(); on = code != nil
    }
    private func remove() { AgentVault.clear(); code = nil; on = false; starts = false; answers = false; wrong = false }
}
