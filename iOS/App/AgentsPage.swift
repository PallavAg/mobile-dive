import SwiftUI
import UIKit

/// Lets another agent, such as one that tests an app, give tasks during a call.
struct AgentsPage: View {
    @AppStorage(AgentChoice.key) private var on = false
    @State private var code = AgentVault.read()
    @State private var wrong = false
    var body: some View {
        ChoicePage(title: "Agents") {
            FlightSection(footer: "During a call, agents on your computer can give tasks and read the answers. You still start every call and answer every question here.") {
                Switch(title: "Let agents give tasks", icon: "terminal", on: $on).disabled(code == nil)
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
    private func remove() { AgentVault.clear(); code = nil; on = false; wrong = false }
}
