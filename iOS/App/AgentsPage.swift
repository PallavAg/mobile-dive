import SwiftUI
import UIKit

/// Lets another agent, such as one that tests an app, give tasks during a call.
struct AgentsPage: View {
    @AppStorage(AgentChoice.key) private var on = false
    @AppStorage(AgentVault.key) private var chosen = ""
    @AppStorage(Computer.key) private var saved = Data()
    @State private var wrong = false
    var body: some View {
        let list = Computer.list(saved).filter { $0.agent != nil }
        ChoicePage(title: "Agents") {
            FlightSection(footer: "During a call, agents on your computer can give tasks and read the answers. You still start every call and answer every question here.") {
                Switch(title: "Let agents give tasks", icon: "checklist", on: $on).disabled(!list.contains { $0.id.uuidString == chosen })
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
