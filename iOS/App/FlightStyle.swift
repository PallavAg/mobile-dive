import SwiftUI

/// Paper and ink. The cloud is the only thing with color of its own.
enum FlightPalette {
    /// The page, a warm off-white.
    static let ground = shade(0xF8F7F4)
    /// Groups and fields, like a sheet of paper on it.
    static let surface = shade(0xFFFFFF)
    /// The quieter buttons and small marks.
    static let soft = shade(0xEDEBE6)
    static let line = shade(0xE8E6E1)
    static let ink = shade(0x151413)
    static let detail = shade(0x6A6762)
    static let good = shade(0x0E7A55)
    static let stop = shade(0xD6301F)

    private static func shade(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

struct FlightButton: ButtonStyle {
    enum Tone { case primary, quiet, stop }
    var tone = Tone.primary
    init(_ tone: Tone = .primary) { self.tone = tone }
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline).multilineTextAlignment(.center)
            .padding(.horizontal, 20).padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 58)
            .foregroundStyle(tone == .quiet ? FlightPalette.ink : tone == .stop ? .white : FlightPalette.ground)
            .background(tone == .quiet ? FlightPalette.soft : tone == .stop ? FlightPalette.stop : FlightPalette.ink, in: Capsule())
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed && !reduced ? 0.98 : 1)
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.8 : 1)
            .animation(reduced ? nil : .smooth(duration: 0.17), value: configuration.isPressed)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }
}

/// The smaller choice beside a main button.
struct FlightTextButton: ButtonStyle {
    var color = FlightPalette.ink
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.medium)).foregroundStyle(color)
            .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// A round control in the corner of a page or beside a main button.
struct FlightIconButton: ButtonStyle {
    var filled = false
    var size: CGFloat = 44
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: size * 0.41, weight: .medium)).foregroundStyle(FlightPalette.ink)
            .frame(width: size, height: size)
            .background(filled ? FlightPalette.soft : .clear, in: Circle()).contentShape(Circle())
            .opacity(configuration.isPressed ? 0.5 : 1)
    }
}

/// Soft tip and an asymmetric, rounded notch. This same silhouette is used at
/// wordmark size and in the voice visualization.
struct FlightPointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0.04, y: 0.33))
        p.addCurve(
            to: CGPoint(x: 0.34, y: 0.035), control1: CGPoint(x: -0.03, y: 0.1),
            control2: CGPoint(x: 0.104, y: -0.045))
        p.addLine(to: CGPoint(x: 0.845, y: 0.24))
        p.addCurve(
            to: CGPoint(x: 0.86, y: 0.62), control1: CGPoint(x: 1.045, y: 0.306),
            control2: CGPoint(x: 1.03, y: 0.563))
        p.addLine(to: CGPoint(x: 0.739, y: 0.653))
        p.addQuadCurve(to: CGPoint(x: 0.645, y: 0.752), control: CGPoint(x: 0.659, y: 0.674))
        p.addLine(to: CGPoint(x: 0.616, y: 0.857))
        p.addCurve(
            to: CGPoint(x: 0.232, y: 0.844), control1: CGPoint(x: 0.561, y: 1.045),
            control2: CGPoint(x: 0.303, y: 1.037))
        p.closeSubpath()
        return p.applying(
            CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: rect.width, y: rect.height))
    }
}

/// Six arcs with softened joins.
private struct CloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        // The lobes reach past the ring they sit on, so stay inside the frame.
        let rect = rect.insetBy(dx: rect.width * 0.035, dy: rect.height * 0.035)
        let turn = CGFloat.pi / 3
        func point(_ angle: CGFloat, _ r: CGFloat) -> CGPoint {
            CGPoint(
                x: rect.midX + rect.width * r * cos(angle),
                y: rect.midY + rect.height * r * sin(angle))
        }
        for n in 0..<6 {
            let a = CGFloat(n) * turn + 0.14
            let start = point(a - turn * 0.45, 0.457)
            if n == 0 { p.move(to: start) }
            p.addCurve(
                to: point(a + turn * 0.45, 0.457),
                control1: point(a - 0.247, 0.555), control2: point(a + 0.247, 0.555))
            p.addQuadCurve(to: point(a + turn * 0.55, 0.457), control: point(a + turn * 0.5, 0.444))
        }
        p.closeSubpath()
        return p
    }
}

/// A slow, slight float for a cloud at rest. It moves the finished drawing, so the glass isn't redrawn.
struct FlightBob: ViewModifier {
    let on: Bool
    @State private var driver = VoiceLight()
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content: Content) -> some View {
        let still = reduced || !on
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { clock in
            let sample = driver.sample(
                time: clock.date.timeIntervalSinceReferenceDate, level: 0, live: false, paused: still, reduced: reduced)
            content.offset(y: reduced ? 0 : 2 * sin(sample.elapsed * 2.25))
        }
    }
}

struct FlightCloud: View {
    var symbol: String? = nil
    var level: Double = 0
    var live = false
    var moving = false
    var paused = false
    @State private var driver = VoiceLight()
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var scene

    var body: some View {
        let still = reduced || paused || scene != .active || !(live || moving)
        TimelineView(.animation(minimumInterval: live ? 1 / 30 : 1 / 18, paused: still)) { clock in
            let sample = driver.sample(
                time: clock.date.timeIntervalSinceReferenceDate, level: level,
                live: live, paused: still, reduced: reduced)
            let wave = still ? 0 : sin(sample.elapsed * 2.25)
            let power = reduced && live ? level : sample.amplitude
            GeometryReader { geo in
                let side = min(geo.size.width, geo.size.height)
                ZStack {
                    CloudShape().fill(sky(wave, power).shadow(.inner(color: .white.opacity(0.55), radius: side * 0.045, y: side * 0.02)))
                    Group {
                        if let symbol {
                            Image(systemName: symbol).font(.system(size: side * 0.36, weight: .semibold)).foregroundStyle(.white)
                        } else {
                            FlightPointer().fill(.white).frame(width: side * 0.38, height: side * 0.38)
                        }
                    }
                }
                .frame(width: side, height: side)
                .scaleEffect(reduced ? 1 : 1 + 0.104 * power + 0.012 * wave)
                .offset(y: wave * side * 0.017)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Microphone level")
        .accessibilityValue("\(Int(level * 100)) percent").accessibilityHidden(!live)
    }

    /// One light, from the upper left. It drifts while something is going on.
    private func sky(_ wave: Double, _ power: Double) -> MeshGradient {
        let drift = Float(wave * 0.07 + power * 0.1)
        func color(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }
        return MeshGradient(
            width: 3, height: 3,
            points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.46 + drift, 0.44 - drift], [1, 0.52 + drift], [0, 1], [0.5 - drift, 1], [1, 1]],
            colors: [
                color(0.55, 0.96, 0.90), color(0.36, 0.89, 0.95), color(0.20, 0.71, 0.99),
                color(0.33, 0.88, 0.93), color(0.16, 0.71, 0.98), color(0.07, 0.50, 0.97),
                color(0.18, 0.72, 0.98), color(0.08, 0.52, 0.97), color(0.05, 0.37, 0.90),
            ])
    }
}
