import CoreGraphics
import CryptoKit
import Foundation
import Security

/// Tasks from another agent on the owner's computer, see Tools/Agent. Off until
/// the owner pastes that computer's code. An agent can't start a call, share the
/// screen or answer a question Skydive asks its owner, unless the owner turns that
/// on. A call it starts also shares the screen, always without the microphone. It
/// answers only what Skydive asks while it works on that agent's own task.
enum AgentChoice {
    static let key = "flight.agents"
    static let startsKey = "flight.agents.start"
    static let answersKey = "flight.agents.answer"
    static func on(in store: UserDefaults = .standard) -> Bool { store.bool(forKey: key) }
    static func starts(in store: UserDefaults = .standard) -> Bool { on(in: store) && store.bool(forKey: startsKey) }
    static func answers(in store: UserDefaults = .standard) -> Bool { on(in: store) && store.bool(forKey: answersKey) }
}

/// The button in iOS's sharing panel, for a call that an agent starts.
enum SharePanelButton {
    static func find(_ items: [(label: String, x: Double, y: Double)]) -> CGPoint? {
        items.last { $0.label.localizedCaseInsensitiveContains("share entire screen") || $0.label.localizedCaseInsensitiveContains("start sharing") }
            .map { CGPoint(x: $0.x, y: $0.y) }
    }
}

/// What `dive-agent pair` copies: `dive1.`, the SHA-256 of its certificate and a
/// token, then `@`, its names or addresses, `:` and the port.
struct AgentCode: Equatable, Sendable {
    let pin: Data, token: Data
    let hosts: [String]
    let port: UInt16

    init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count < 1024, text.hasPrefix("dive1.") else { return nil }
        let parts = text.dropFirst(6).split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, let secret = Self.decode(parts[0]), secret.count == 64,
              let colon = parts[1].lastIndex(of: ":"), let port = UInt16(parts[1][parts[1].index(after: colon)...]), port > 0 else { return nil }
        let hosts = parts[1][..<colon].split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard (1...6).contains(hosts.count), hosts.allSatisfy({ host in
            !host.isEmpty && host.count <= 253 && host.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".-_:".unicodeScalars.contains($0)) }
        }) else { return nil }
        pin = secret.prefix(32); token = secret.suffix(32)
        self.hosts = hosts; self.port = port
    }
    private static func decode(_ text: Substring) -> Data? {
        let plain = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        return Data(base64Encoded: plain + String(repeating: "=", count: (4 - plain.count % 4) % 4))
    }
    var shown: String {
        Data(token).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    func fits(certificate: Data) -> Bool { Data(SHA256.hash(data: certificate)) == pin }
}

enum AgentVault {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Mobile Dive") + ".agents",
         kSecAttrAccount as String: "code"]
    }
    static func read() -> AgentCode? {
        var item: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return nil }
        return AgentCode(text)
    }
    static func save(_ text: String) -> Bool {
        guard AgentCode(text) != nil else { return false }
        let fields: [String: Any] = [kSecValueData as String: Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8),
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(fields) { $1 } as CFDictionary, nil) }
        return status == errSecSuccess
    }
    static func clear() { SecItemDelete(query as CFDictionary) }
}

/// One task, from its words to the answer that ends it. Skydive never says that
/// a turn is over, so it is asked to mark the last answer, and silence ends the
/// turn when it forgets.
struct AgentTurn {
    enum Event: Equatable { case said(String), waiting(String), done(String) }
    static let longest = 3200
    let id: UInt64
    private let began: Double
    private var busy: Double, heard = 0.0
    private var pending: String?, last: String?
    private var asking = false, over = false
    /// Messages that joined this task since it began.
    private(set) var added = 0

    init(id: UInt64, at time: Double) { self.id = id; began = time; busy = time }

    /// `decides`: the owner lets this agent answer for them.
    static func words(_ task: String, decides: Bool = false) -> String? {
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !task.isEmpty, task.utf8.count <= longest else { return nil }
        return task + "\n\n(Written by a coding agent that works for me and can't see the screen. When everything is finished, answer once with \"Done:\" and what you did and see. If you can't finish, answer with \"Stuck:\" and why.\(decides ? " I let this agent decide for me during its tasks. When a step needs my yes, ask for a confirmation. The agent answers it, and its answer counts as mine." : ""))"
    }
    static func more(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= longest else { return nil }
        return text + "\n\n(Added by the coding agent to what you are doing for it. End with \"Done:\" or \"Stuck:\" as before.)"
    }
    /// The task changed, so an answer from before no longer ends it.
    mutating func joined(at time: Double) -> [Event] {
        guard !over else { return [] }
        added += 1; busy = max(busy, time)
        let before = pending
        pending = nil; last = nil
        return before.map { [.said($0)] } ?? []
    }
    /// Not before Skydive has heard everything.
    mutating func waits(at time: Double) { busy = max(busy, time) }
    mutating func said(_ text: String, at time: Double) -> [Event] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !over, !text.isEmpty, text != pending, pending != nil || text != last else { return [] }
        // An answer grows while it is written. Another one replaces it.
        var events = [Event]()
        if let before = pending, !text.hasPrefix(before) { last = before; events = [.said(before)] }
        pending = text; heard = time
        return events
    }
    mutating func asked(_ question: String?, at time: Double) -> [Event] {
        guard !over else { return [] }
        asking = question != nil; busy = max(busy, time)
        return question.map { [.waiting($0)] } ?? []
    }
    mutating func tick(at time: Double, busyAt: Double) -> [Event] {
        guard !over else { return [] }
        busy = max(busy, busyAt)
        if let text = pending {
            guard time - heard >= 0.6 else { return [] }
            pending = nil; last = text
            return [.said(text)]
        }
        func end(_ reason: String) -> [Event] { over = true; return [.done(reason)] }
        if time - began > 900 { return end("timeout") }
        guard !asking else { return [] }
        let quiet = time - max(busy, heard)
        guard let last else { return quiet >= 60 ? end("silent") : [] }
        // Steps after an answer mean that it wasn't the last one.
        let final = busy - heard < 0.4
        if final, Self.marked(last) { return quiet >= 1 ? end("end") : [] }
        if final, last.hasSuffix("?") { return quiet >= 3 ? end("end") : [] }
        return quiet >= (final ? 15 : 25) ? end("end") : []
    }
    static func marked(_ text: String) -> Bool {
        text.split(separator: "\n").contains { line in
            let line = line.drop { !$0.isLetter }.lowercased()
            return line.hasPrefix("done:") || line.hasPrefix("stuck:")
        }
    }
}

/// What the owner asks Skydive to pass on. Skydive begins such an answer with
/// "To agent:", and it can grow while it is written, like any other.
struct AgentNotes {
    private var pending: String?, last: String?
    private var heard = 0.0

    static func text(_ answer: String) -> String? {
        for mark in ["to agent:", "to the agent:"] {
            guard let found = answer.range(of: mark, options: .caseInsensitive),
                  // Only where a line begins, not in the middle of a sentence.
                  !answer[..<found.lowerBound].reversed().prefix(while: { $0 != "\n" }).contains(where: \.isLetter) else { continue }
            return answer[found.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: "*_ ").union(.whitespacesAndNewlines))
        }
        return nil
    }
    /// The end of a task, which Skydive sometimes addresses to the agent as well.
    mutating func ending(_ answer: String) -> String? {
        guard let text = Self.text(answer), AgentTurn.marked(text) else { return nil }
        pending = nil
        return text
    }
    /// True when the answer was for the agent and not about its task.
    mutating func take(_ answer: String, at time: Double) -> Bool {
        guard let text = Self.text(answer) else { return false }
        if !text.isEmpty, text != pending, text != last || time - heard > 10 { pending = text; heard = time }
        return true
    }
    mutating func tick(at time: Double) -> String? {
        guard let text = pending, time - heard >= 0.6 else { return nil }
        pending = nil; last = text
        return text
    }
}
