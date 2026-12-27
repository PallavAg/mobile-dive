import SwiftUI
import UIKit

/// The numbered steps for one failure.
struct FaultSteps: View {
    let fault: FlightFault
    var body: some View {
        if !fault.steps.isEmpty { FlightSteps(steps: fault.steps).accessibilityIdentifier("flight.fault.steps") }
    }
}

/// Opens the report. The code stays visible so it can be read out or searched.
struct FaultDetailsButton: View {
    let fault: FlightFault
    let report: String
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 6) {
                Text("Details")
                Text(fault.label).foregroundStyle(FlightPalette.detail)
            }
        }
        .buttonStyle(FlightTextButton())
        .accessibilityLabel("Details, code \(fault.label)")
        .accessibilityIdentifier("flight.fault.details")
        .sheet(isPresented: $showing) { FaultSheet(fault: fault, report: report) }
    }
}

struct FaultSheet: View {
    let fault: FlightFault
    let report: String
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    var body: some View {
        FlightPage(title: "\(fault.label)", id: "flight.fault.done", close: { dismiss() }) {
            FlightTitle(title: fault.title, words: fault.message)
            FlightSection {
                Link(destination: fault.link) {
                    FlightRow(title: "Read the guide", icon: "book") { RowArrow(value: "\(fault.label)", leaves: true) }
                }
                .buttonStyle(RowButton()).accessibilityIdentifier("flight.fault.guide")
            }
            FlightSection(title: "Report",
                footer: Brain.chosen == .phone
                    ? "Each kind of step it took, settings it changed, setup steps, times, iPhone model and iOS version. Never what you said, what it typed, what was on screen or accounts. Nothing is sent unless you share it."
                    : "Setup steps, counts, sound levels, screen sizes, iPhone model and iOS version. Never names, accounts or what was on screen. Nothing is sent unless you share it.") {
                ScrollView(.horizontal) {
                    Text(verbatim: report).font(.caption.monospaced()).lineSpacing(4).textSelection(.enabled).padding(18)
                        .accessibilityIdentifier("flight.fault.report")
                }
                .scrollIndicators(.hidden)
            }
        } bottom: {
            // Always in view, also on a short screen.
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = report
                    copied = true
                } label: {
                    ViewThatFits(in: .horizontal) {
                        Text(copied ? "Copied" : "Copy report")
                        Text(copied ? "Copied" : "Copy")
                    }
                    .lineLimit(1)
                }
                .buttonStyle(FlightButton())
                .accessibilityLabel(copied ? "Copied" : "Copy report").accessibilityIdentifier("flight.fault.copy")
                ShareLink(item: report) { Text("Share").lineLimit(1) }
                    .buttonStyle(FlightButton(.quiet)).accessibilityIdentifier("flight.fault.share")
            }
            .frame(maxWidth: 480).padding(.horizontal, 20).padding(.vertical, 10)
        }
        .presentationDetents([.large])
    }
}

@MainActor enum AppSettings {
    static func open() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
    static func notifications() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }
}
