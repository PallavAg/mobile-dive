import Foundation

/// What a call is doing right now, for the Dynamic Island. A step of the model
/// on this phone takes seconds, and without this it looks as if nothing happens.
struct CallStage: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case loading, listening, hearing, thinking, tap, type, scroll, open, wait, asking, done, stopped

        /// The name of a step, as the models call it. An answer has no stage of its own.
        init?(step name: String) {
            switch name {
            case "tap", "press_and_hold": self = .tap
            case "type_text": self = .type
            case "scroll", "drag": self = .scroll
            case "open_app", "press": self = .open
            case "wait": self = .wait
            default: return nil
            }
        }
        /// Short enough for beside the camera.
        var word: String {
            switch self {
            case .loading: "Loading"
            case .listening: "Listening"
            case .hearing: "Hearing"
            case .thinking: "Thinking"
            case .tap: "Tapping"
            case .type: "Typing"
            case .scroll: "Scrolling"
            case .open: "Opening"
            case .wait: "Waiting"
            case .asking: "Your OK?"
            case .done: "Done"
            case .stopped: "Stopped"
            }
        }
        var symbol: String {
            switch self {
            case .loading, .wait: "hourglass"
            case .listening, .hearing: "waveform"
            case .thinking: "ellipsis"
            case .tap: "hand.tap.fill"
            case .type: "keyboard.fill"
            case .scroll: "arrow.up.and.down"
            case .open: "arrow.up.forward"
            case .asking: "questionmark"
            case .done: "checkmark"
            case .stopped: "xmark"
            }
        }
        var ended: Bool { self == .done || self == .stopped }
    }
    var kind = Kind.listening
    /// What its owner asked for, and what it did, asks or answered last.
    var request = "", detail = ""
    /// Which step this is. 0 for what needs no model.
    var step = 0
    /// When the request began and how long it took.
    var began: Date?
    var took: Double?
    /// From when to when this stage usually lasts. iOS fills the ring by itself.
    var from: Date?, until: Date?

    mutating func begin(_ words: String, at now: Date) {
        self = CallStage(kind: .thinking, request: Self.short(words), began: now)
    }
    /// `lasts`: about how many seconds.
    mutating func turn(_ next: Kind, _ words: String? = nil, lasts: Double? = nil, at now: Date) {
        kind = next
        if let words { detail = Self.short(words) }
        from = lasts == nil ? nil : now
        until = lasts.map { now.addingTimeInterval(max(0.5, $0)) }
        if next.ended {
            took = began.map { now.timeIntervalSince($0) }
            began = nil
        }
    }
    /// All of it has to fit into 4 KB, and nobody reads more.
    private static func short(_ words: String) -> String {
        let line = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > 140 ? line.prefix(139) + "…" : line
    }
}
