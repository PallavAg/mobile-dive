import Foundation
import Network

/// The connection to Tools/Dive during one call, and before it while the app is
/// open and agents may start calls. This phone connects out, to a certificate it
/// knows. Nothing here is logged.
@MainActor final class AgentLink {
    /// Gives a task to the AI that is on the call. False when it can't take one.
    var onTask: ((String) -> Bool)?
    var onStop: (() -> Void)?
    /// Starts a call. Returns why it can't.
    var onStart: (() -> String?)?
    var onHangup: (() -> Void)?
    /// The agent's answer to a question from `asked`.
    var onAnswer: ((UUID, Bool) -> Void)?
    private var question: UUID?
    /// When Skydive asked the agent in writing instead, which it does where it finds
    /// no confirmation of its own.
    private var wroteAt: Double?
    /// An agent is there to answer, and the owner lets it.
    var decides: Bool { turn != nil && connection != nil && welcome && AgentChoice.answers() }
    /// How long the call stays open for another task.
    var patience = 600.0
    private var live = false
    let code: AgentCode
    private var work: Task<Void, Never>?
    private var connection: NWConnection?
    private var welcome = false
    private var turn: AgentTurn? { didSet { if turn == nil, oldValue != nil { endedAt = now } } }
    private var endedAt: Double?
    /// A task runs, or ended so recently that Skydive may still be adding to its answer.
    var works: Bool { turn != nil || endedAt.map { now - $0 < 3 } ?? false }
    private var usedAt = 0.0
    /// For Skydive, which can't always take a message at once.
    private var unsaid = [String](), blockedAt = 0.0
    private var notes = AgentNotes()
    /// For the computer, while the connection is away.
    private var unsent = [String]()
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    init(_ code: AgentCode) { self.code = code }

    func start() {
        guard work == nil else { return }
        work = Task { [weak self] in
            var tries = 0
            while !Task.isCancelled {
                guard let self else { return }
                for host in code.hosts where !Task.isCancelled {
                    if await talk(to: host) { tries = 0 }
                }
                tries += 1
                do { try await Task.sleep(for: .seconds(min(15, 2 * tries))) } catch { return }
            }
        }
    }
    func close() {
        // The owner said it, so it goes out even if the call ends right after.
        if let note = notes.tick(at: .infinity) { unsent.append(note) }
        flush()
        if let turn { send(["type": "done", "id": turn.id, "reason": "lost", "text": "The call on the iPhone ended."]) }
        turn = nil; unsaid = []
        work?.cancel(); work = nil
        let last = connection
        connection = nil
        // Sends what is queued, then ends.
        last?.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in last?.cancel() })
    }
    /// Keeps the call open for the next task, for ten minutes after the last one.
    var holds: Bool { turn != nil || usedAt > 0 && now - usedAt < patience }

    /// The call is up, and can take tasks.
    func joined() {
        live = true; usedAt = now
        send(["type": "call", "on": true])
    }
    func failed(_ why: String) { send(["type": "failed", "text": why]) }

    // MARK: What happens on the call
    func said(_ text: String) {
        if turn != nil, let end = notes.ending(text) { unask(); return report(turn?.said(end, at: now)) }
        guard !notes.take(text, at: now) else { turn?.waits(at: now); return }
        unask()
        report(turn?.said(text, at: now))
    }
    /// Skydive went on, so its written question is no longer open.
    private func unask() {
        guard wroteAt != nil else { return }
        wroteAt = nil; question = nil
        report(turn?.asked(nil, at: now))
    }
    private func write(_ yes: Bool) {
        unask()
        if unsaid.isEmpty { blockedAt = now }
        unsaid.append(AgentTurn.answer(yes))
    }
    func asked(_ words: String?, id: UUID? = nil) {
        question = id; wroteAt = nil
        report(turn?.asked(words, at: now))
    }
    func tick(busyAt: Double) {
        if let note = notes.tick(at: now) {
            if decides, note.hasSuffix("?") {
                question = UUID(); wroteAt = now
                report(turn?.asked(note, at: now))
            } else { unsent = (unsent + [note]).suffix(20); flush() }
        }
        if let asked = wroteAt {
            // No answer is a no, as with a confirmation.
            if busyAt > asked + 1.5 { unask() } else if now - asked > 90 { write(false) }
        }
        if let next = unsaid.first {
            if onTask?(next) == true {
                unsaid.removeFirst(); blockedAt = now
            } else if now - blockedAt > 120 {
                return end("refused", "Skydive couldn't take the task for two minutes.")
            }
            turn?.waits(at: now)
        }
        report(turn?.tick(at: now, busyAt: busyAt))
    }
    private func flush() {
        guard connection != nil, welcome else { return }
        for note in unsent { send(["type": "note", "text": note]) }
        unsent = []
    }
    private func end(_ reason: String, _ text: String) {
        guard let turn else { return }
        send(["type": "done", "id": turn.id, "reason": reason, "text": text, "added": turn.added])
        self.turn = nil; unsaid = []; usedAt = now
    }
    private func report(_ events: [AgentTurn.Event]?) {
        guard let events, let id = turn?.id else { return }
        for event in events {
            switch event {
            case .said(let text): send(["type": "said", "id": id, "text": text])
            case .waiting(let text):
                var message: [String: Any] = ["type": "waiting", "id": id, "text": text]
                if decides, let question { message["ask"] = question.uuidString }
                send(message)
            case .done(let reason):
                let text = reason == "silent" ? "Skydive gave no answer." : reason == "timeout" ? "Skydive worked on this for 15 minutes. It may still be going on." : ""
                end(reason, text)
            }
        }
    }

    // MARK: Connection
    private func handle(_ message: [String: Any]) {
        let id = (message["id"] as? NSNumber)?.uint64Value ?? 0
        switch message["type"] as? String {
        case "task":
            guard live, turn == nil, let words = AgentTurn.words(message["text"] as? String ?? "", decides: AgentChoice.answers()) else {
                return send(["type": "done", "id": id, "reason": "refused", "text": "Mobile Dive can't take this task."])
            }
            turn = AgentTurn(id: id, at: now); wroteAt = nil
            unsaid = [words]; blockedAt = now
        case "start":
            guard !live else { return send(["type": "call", "on": true]) }
            if let why = AgentChoice.starts() ? onStart?() : "Agents may not start calls. The owner can allow it in Settings > Agents." { failed(why) }
        case "hangup": onHangup?()
        case "more":
            guard turn?.id == id, unsaid.count < 20, let words = AgentTurn.more(message["text"] as? String ?? "") else { return }
            if unsaid.isEmpty { blockedAt = now }
            unsaid.append(words)
            report(turn?.joined(at: now))
        case "answer":
            guard decides, turn?.id == id, let asked = question, message["ask"] as? String == asked.uuidString, let yes = message["yes"] as? Bool else { return }
            if wroteAt != nil { return write(yes) }
            question = nil
            onAnswer?(asked, yes)
        case "stop":
            guard turn?.id == id else { return }
            turn = nil; unsaid = []; usedAt = now
            onStop?()
        default: break
        }
    }
    private func send(_ message: [String: Any]) {
        guard let connection, let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        connection.send(content: data + Data([10]), completion: .idempotent)
    }

    /// True when it was connected for a while. Returns when the connection ends.
    private func talk(to host: String) async -> Bool {
        let link = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: code.port)!, using: parameters())
        let (states, signal) = AsyncStream<Bool>.makeStream()
        link.stateUpdateHandler = { state in
            switch state {
            case .ready: signal.yield(true)
            case .failed, .cancelled: signal.finish()
            default: break
            }
        }
        link.start(queue: .main)
        let limit = Task {
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            link.cancel()
        }
        defer { limit.cancel(); link.cancel(); if connection === link { connection = nil } }
        return await withTaskCancellationHandler {
            for await _ in states { break }
            guard link.state == .ready, !Task.isCancelled else { return false }
            limit.cancel()
            connection = link; welcome = false
            send(["type": "hello", "token": code.shown, "call": live, "starts": AgentChoice.starts()])
            let beat = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(10)) } catch { return }
                    self?.send(["type": "beat"])
                }
            }
            defer { beat.cancel() }
            var rest = Data()
            while connection === link, let chunk = await Self.read(link) {
                rest.append(chunk)
                while let end = rest.firstIndex(of: 10) {
                    let line = rest[rest.startIndex..<end]
                    rest = Data(rest[rest.index(after: end)...])
                    guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return welcome }
                    if message["type"] as? String == "welcome" {
                        welcome = true
                        flush()
                    } else if welcome { handle(message) }
                }
                guard rest.count <= 65536 else { break }
            }
            // The other side can't hear the rest of this answer.
            if turn != nil, connection === link { turn = nil; unsaid = []; usedAt = now; onStop?() }
            return welcome
        } onCancel: {
            // What close() has just sent goes out first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { link.cancel() }
        }
    }
    nonisolated private static func read(_ link: NWConnection) async -> Data? {
        await withCheckedContinuation { reply in
            link.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                reply.resume(returning: data?.isEmpty == false ? data : nil)
            }
        }
    }
    private func parameters() -> NWParameters {
        let tls = NWProtocolTLS.Options(), tcp = NWProtocolTCP.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        // The certificate is the computer's own, so only its fingerprint counts.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { [code] _, trust, done in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            done(chain?.first.map { code.fits(certificate: SecCertificateCopyData($0) as Data) } ?? false)
        }, .main)
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 20
        return NWParameters(tls: tls, tcp: tcp)
    }
}
