import CoreGraphics
import Foundation

/// Pace pictures, not audio or actions. Exact pixel comparison decides whether
/// anything changed; timing alone must never make a picture look new.
struct ScreenBudget {
    enum Work { case compare, current, retry, none }
    private static let changeInterval = 0.25
    private static let echoes = [0.08, 0.16, 0.3]
    private(set) var capture = 0.0
    /// Set only after a valid render commits. Timestamp equality alone
    /// cannot prove that a capture has the same pixels.
    private(set) var image: CGImage?
    private var comparedAt = -Double.infinity
    private(set) var pushedAt: Double
    private var echo = Self.echoes.count
    var stamp: Date?

    init(startedAt: Double) { pushedAt = startedAt }

    /// Refresh during audible input, then slow down briefly while the
    /// response starts. Don't take the audio lock until a refresh is possible.
    func speechDue(at now: Double, audibleAt: @autoclosure () -> Double) -> Bool {
        let elapsed = now - pushedAt
        guard elapsed >= 0.2 else { return false }
        let audible = audibleAt()
        let age = now - audible
        return audible > 0 && age >= 0 && age <= 1.25 && (age <= 0.3 || elapsed >= 0.5)
    }

    func replayDue(at now: Double) -> Bool {
        (echo < Self.echoes.count && now - pushedAt > Self.echoes[echo]) ||
            HeldPicture.due(at: now, last: pushedAt)
    }

    func work(at now: Double, captured: Double, same: Bool, forced: Bool) -> Work {
        if same && captured == capture {
            return forced || replayDue(at: now) ? .current : .none
        }
        if forced || now - comparedAt >= Self.changeInterval { return .compare }
        return replayDue(at: now) ? .retry : .none
    }

    mutating func compared(_ image: CGImage, captured: Double, at now: Double) {
        self.image = image
        capture = captured
        comparedAt = now
    }

    mutating func pushed(at now: Double, changed: Bool) {
        pushedAt = now
        // Repeated identical capture callbacks must not restart the echo train.
        echo = changed ? 0 : min(Self.echoes.count, echo + 1)
    }
}
