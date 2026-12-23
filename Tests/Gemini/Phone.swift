import CoreGraphics
import Foundation

final class GlideAccount {}
enum GeminiVault { static func read() -> String? { nil } }
@MainActor final class PhoneCapture {
    var latestFrame: CGImage?
    var lastFrameAt = 0.0
    var pose: (folds: Bool, Void)?
}

/// Changes its screen for each gesture, with a short slide in between.
@MainActor final class FakePhone {
    let capture = PhoneCapture()
    let session: GeminiCall
    var done = [Gesture](), questions = [OwnerAsk](), reply: Bool?, answers = [String](), steps = [SessionStep]()
    var hungUp = 0, connected = false, usable = true, revision: UInt64 = 1, away = false
    var call: Task<Error?, Never>?
    private var slide: Task<Void, Never>?
    nonisolated static let keys: [Fixture.Button] = [Fixture.Button(text: "0", x: 0.8, y: 0.2, size: 90)] + (0..<9).map { n -> Fixture.Button in
        let column = Double(n % 3), row = Double(n / 3)
        return Fixture.Button(text: String(n + 1), x: 0.2 + column * 0.3, y: 0.5 + row * 0.12, size: 60)
    }
    nonisolated static let pages: [String: [Fixture.Button]] = [
        "home": [.init(text: "Calculator", x: 0.25, y: 0.3), .init(text: "Messages", x: 0.7, y: 0.3)],
        "calculator": keys,
        "settings": ["Wi-Fi", "Bluetooth", "Notifications", "Sounds & Haptics", "General", "Accessibility", "Display & Brightness", "Battery"].enumerated().map { .init(text: $1, x: 0.4, y: 0.2 + Double($0) * 0.08) },
        "display": [.init(text: "Light", x: 0.3, y: 0.35), .init(text: "Dark", x: 0.7, y: 0.35), .init(text: "True Tone", x: 0.3, y: 0.55), .init(text: "Text Size", x: 0.3, y: 0.7)],
        "chat": [.init(text: "Alex Example", x: 0.5, y: 0.08), .init(text: "Hi there", x: 0.4, y: 0.4), .init(text: "Send", x: 0.85, y: 0.85), .init(text: "Emoji", x: 0.15, y: 0.85)]
    ]
    /// A tap's effect on the page, for a phone that does more than show it.
    var tapped: ((CGPoint) -> Void)?
    /// Typing's effect on the page, and how light the page is after it.
    var typed: ((Double) -> Void)?, shade = 0.97
    /// Draws an opened app itself. True when it did.
    var onOpen: ((String) -> Bool)?
    init(_ url: URL, models: [String] = GeminiWire.models) {
        session = GeminiCall(models: models) { GeminiWebSocket(url) }
        put("home")
        session.valid = { [weak self] in self?.usable == true }
        session.onConnected = { [weak self] in
            guard let self else { return }
            connected = true
            session.changeView(revision, after: ProcessInfo.processInfo.systemUptime - 1)
            session.arm()
        }
        session.perform = { [weak self] in await self?.act($0) ?? false }
        session.onAnswer = { [weak self] in self?.answers.append($0) }
        session.onStep = { [weak self] in self?.steps.append($0) }
        session.onHangup = { [weak self] in self?.hungUp += 1 }
        session.onAsk = { [weak self] request in
            guard let self else { return false }
            questions.append(request)
            if let reply { Task { try? await Task.sleep(for: .milliseconds(150)); self.session.answer(request.id, reply) } }
            return true
        }
    }
    func put(_ page: String, shift: Double = 0, spinner: Int? = nil) {
        capture.latestFrame = Fixture.screen(Self.pages[page] ?? [], shift: shift, stripes: shift != 0, spinner: spinner)
        capture.lastFrameAt = ProcessInfo.processInfo.systemUptime
    }
    func dial() {
        call = Task { do { try await session.connect(account: GlideAccount(), capture: capture, earlier: nil); return nil } catch { return error } }
    }
    private func act(_ gesture: Gesture) async -> Bool {
        if case .text(let words) = gesture, !words.utf8.allSatisfy({ (32...126).contains($0) }) { return false }
        done.append(gesture)
        if case .text = gesture { typed?(shade) }
        var target: String?
        if case .open(let name) = gesture { target = ["Calculator": "calculator", "Messages": "chat", "Settings": "settings"][name]; if target == nil { return false } }
        if gesture == .home { target = "home" }
        if case let .tap(x, y) = gesture { tapped?(CGPoint(x: x, y: y)) }
        guard let target else { return true }
        // As FlightLive does for a step that switches apps.
        session.fence()
        show(target)
        try? await Task.sleep(for: .milliseconds(60))
        revision += 1
        session.changeView(revision, after: ProcessInfo.processInfo.systemUptime - 0.05)
        return true
    }
    /// A short slide to another page.
    func show(_ page: String) {
        slide = Task {
            for n in 1...8 { put(page, shift: Double(n) * 13); try? await Task.sleep(for: .milliseconds(40)) }
            if onOpen?(page) != true { put(page) }
        }
    }
    func hum(_ seconds: Double) async {
        for n in 0..<Int(seconds * 50) {
            let wave = (0..<960).map { Int16(8000 * sin(2 * .pi * 440 * Double(n * 960 + $0) / 48000)) }
            session.voice.pushPCM(wave.withUnsafeBufferPointer { Data(buffer: $0) })
            try? await Task.sleep(for: .milliseconds(18))
        }
    }
}
