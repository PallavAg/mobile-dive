import SwiftUI
import UIKit

/// Lets another agent, such as one that tests an app, give tasks during a call.
struct AgentsPage: View {
    @AppStorage(AgentChoice.key) private var on = false
    @AppStorage(AgentChoice.startsKey) private var starts = false
    @AppStorage(AgentChoice.answersKey) private var answers = false
    @AppStorage(AgentVault.key) private var chosen = ""
    @AppStorage(Computer.key) private var saved = Data()
    @State private var wrong = false
    var body: some View {
        let list = Computer.list(saved).filter { $0.agent != nil }, ready = list.contains { $0.id.uuidString == chosen }
        ChoicePage(title: "Agents") {
            FlightSection(footer: starts || answers ? "During a call, agents on your computer can give tasks and read the answers."
                : "During a call, agents on your computer can give tasks and read the answers. You still start every call and answer every question here.") {
                Switch(title: "Let agents give tasks", icon: "checklist", on: $on).disabled(!ready)
            }
            if on, ready {
                FlightSection(footer: "An agent can then share your entire screen with \(Brain.chosen.name) without asking you, whenever this iPhone is unlocked. Your microphone stays silent in those calls. Turn it off when you don’t test with it.") {
                    Switch(title: "Let agents start calls", icon: "phone.arrow.up.right", on: $starts).accessibilityIdentifier("agents.start")
                }
                FlightSection(footer: "When \(Brain.chosen.name) asks before a step of an agent’s task, the agent can say yes without you. That can be a VPN change, and also deleting, sending or paying. You can still answer first in Mobile Dive, but no notification appears.") {
                    Switch(title: "Let agents answer for you", icon: "checkmark.bubble", on: $answers).accessibilityIdentifier("agents.answer")
                }
            }
            FlightSection(title: list.isEmpty ? "Connect your computer" : "Computers",
                          footer: wrong ? "That isn’t a code for agents. Copy it again with dive pair."
                            : "Run **dive pair** on the computer, then paste here. Anyone with the code can give tasks during your calls.") {
                ForEach(list) { one in
                    NavigationLink { ComputerPage(id: one.id) } label: {
                        FlightRow(title: "\(one.shown)", icon: "desktopcomputer") { RowArrow(value: one.id.uuidString == chosen ? "In use" : nil) }
                    }
                    .buttonStyle(RowButton()).accessibilityIdentifier("agents.computer")
                }
                Button(action: paste) { FlightRow(title: "Paste code", icon: "doc.on.clipboard") }
                    .buttonStyle(RowButton()).accessibilityIdentifier("agents.paste")
            }
        }
    }
    private func paste() {
        guard let text = UIPasteboard.general.string, AgentVault.take(text, forAgents: true) else { wrong = true; return }
        // It opens a way in, so it doesn't stay on the clipboard.
        UIPasteboard.general.items = []
        wrong = false
    }
}
