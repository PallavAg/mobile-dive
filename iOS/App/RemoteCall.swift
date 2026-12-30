#if DEBUG && DIVE_MCP
import Foundation
import Network
import CryptoKit
import UIKit

/// Count local audio callbacks for FlightLive's media watchdog. Never forward PCM.
private final class DiscardAudio: VoiceInput {
    private let lock = NSLock()
    private var count: UInt = 0
    var deliveredFrames: UInt { lock.withLock { count } }
    let droppedFrames: UInt = 0
    func pushPCM(_ pcm: Data) { lock.withLock { count &+= 1 } }
}

private struct RemotePeer: Codable {
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // SecKey exports RSA public keys in PKCS#1 DER form.
    static func keyPin(_ certificate: SecCertificate) -> String? {
        guard let key = SecCertificateCopyKey(certificate),
              let bytes = SecKeyCopyExternalRepresentation(key, nil) else { return nil }
        return "rsa256:" + digest(bytes as Data)
    }

    static func matches(_ certificate: SecCertificate, pin: String) -> Bool {
        if pin.hasPrefix("rsa256:") { return keyPin(certificate) == pin }
        return digest(SecCertificateCopyData(certificate) as Data) == pin
    }

    let host, pin, token: String
    let internet: Bool?

    // Import once from the development container. Caches is excluded from backup.
    static func load() throws -> Self {
        let path = URL.cachesDirectory.appending(path: "phone.json")
        let key: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "MobileDive") + ".mcp",
            kSecAttrAccount as String: "peer"
        ]
        if FileManager.default.fileExists(atPath: path.path) {
            let data = try Data(contentsOf: path)
            try FileManager.default.removeItem(at: path)
            let peer = try JSONDecoder().decode(Self.self, from: data)
            let fields: [String: Any] = [kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
            var status = SecItemUpdate(key as CFDictionary, fields as CFDictionary)
            if status == errSecItemNotFound {
                status = SecItemAdd(key.merging(fields) { _, new in new } as CFDictionary, nil)
            }
            guard status == errSecSuccess else { throw CancellationError() }
            return peer
        }
        var query = key, value: CFTypeRef?
        query[kSecReturnData as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess,
              let data = value as? Data else { throw CancellationError() }
        let saved = try JSONDecoder().decode(Self.self, from: data)
        // Upgrade only from the exact certificate already trusted by this phone.
        let original = URL.cachesDirectory.appending(path: "previous-cert.der")
        guard !saved.pin.hasPrefix("rsa256:"), let der = try? Data(contentsOf: original),
              digest(der) == saved.pin, let cert = SecCertificateCreateWithData(nil, der as CFData),
              let updated = keyPin(cert) else { return saved }
        let peer = Self(host: saved.host, pin: updated, token: saved.token, internet: saved.internet)
        let fields = [kSecValueData as String: try JSONEncoder().encode(peer)]
        guard SecItemUpdate(key as CFDictionary, fields as CFDictionary) == errSecSuccess else {
            throw CancellationError()
        }
        try? FileManager.default.removeItem(at: original)
        return peer
    }

    func connection() throws -> NWConnection {
        guard let address = IPv4Address(host), token.utf8.count == 64 else { throw CancellationError() }
        let bytes = Array(address.rawValue)
        let lan = bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
                (bytes[0] == 192 && bytes[1] == 168)
        guard lan || (internet == true && bytes[0] > 0 && bytes[0] < 224 && bytes[0] != 127 &&
                      !(bytes[0] == 169 && bytes[1] == 254)) else { throw CancellationError() }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { [pin, host] _, trust, complete in
            let value = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(value) as? [SecCertificate],
                  let leaf = chain.first,
                  Self.matches(leaf, pin: pin),
                  SecTrustSetPolicies(value, SecPolicyCreateSSL(true, host as CFString)) == errSecSuccess,
                  SecTrustSetAnchorCertificates(value, [leaf] as CFArray) == errSecSuccess,
                  SecTrustSetAnchorCertificatesOnly(value, true) == errSecSuccess else {
                complete(false); return
            }
            complete(SecTrustEvaluateWithError(value, nil))
        }, .global())
        let parameters = NWParameters(tls: tls)
        if internet != true { parameters.requiredInterfaceType = .wifi }
        return NWConnection(host: .ipv4(address), port: 47951, using: parameters)
    }
}

@MainActor final class RemoteCall: PhoneCall {
    static func migrateIfNeeded() {
        let original = URL.cachesDirectory.appending(path: "previous-cert.der")
        guard selected, FileManager.default.fileExists(atPath: original.path),
              !FileManager.default.fileExists(atPath: URL.cachesDirectory.appending(path: "phone.json").path)
        else { return }
        _ = try? RemotePeer.load()
    }

    static let lifetime: TimeInterval = 3 * 60 * 60
    static let idleLimit: TimeInterval = 30 * 60
    // Dedicated debug builds can be started from the phone without Xcode.
    static var selected: Bool {
#if DIVE_MCP_STANDALONE
        true
#else
        ProcessInfo.processInfo.arguments.contains("-privateMCP")
#endif
    }
    static var sessionDefault: Bool {
#if DIVE_MCP_SESSION
        true
#else
        ProcessInfo.processInfo.arguments.contains("-sessionMCP")
#endif
    }
    let voice: any VoiceInput = DiscardAudio()
    let mayRejoin = false
    let counters = [String: Int]()
    let errors = 0
    private(set) var busyAt = 0.0
    var valid: (() -> Bool)?
    var clear: (() -> Bool)?
    var perform: ((Gesture) async throws -> Bool)?
    var onConnected: (() async throws -> Void)?
    var onAnswer: ((String) -> Void)?
    var onAsk: ((OwnerAsk) async -> Bool)?
    var onAsked: ((OwnerAsk) -> Void)?
    var onStep: ((SessionStep) -> Void)?
    var onFrame: (() -> Void)?
    var onError: ((FlightFault?) -> Void)?
    var onHangup: (() -> Void)?
    var onTrouble: ((String) -> Void)?
    var controls: (() async -> ControlNames?)?
    var foregroundMatches: (() async -> Bool)?

    private weak var capture: PhoneCapture?
    private var socket: NWConnection?
    private var input = Data()
    private var ping = 0.0, expiry = 0.0
    // Selected locally at launch. No network message can change this policy.
    private let sessionConsent: Bool
    init(sessionConsent: Bool? = nil) {
        self.sessionConsent = sessionConsent ?? Self.sessionDefault
    }
    private var approved = false
    private var sequence = 0
    private var work: Task<Void, Never>?
    private var question: UUID?
    private var decision: Bool?
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    var alive: Bool { socket != nil && now < expiry && now - ping < 5 && UIApplication.shared.isProtectedDataAvailable }
    private var ready: Bool { alive && approved && clear?() == true && valid?() == true }

    func arm() {}
    func say(_ text: String) -> Bool { false }
    func answer(_ id: UUID, _ yes: Bool) {
        if id == question, decision == nil { decision = yes }
    }
    func close() {
        approved = false
        socket?.cancel()
        socket = nil
        work?.cancel()
        work = nil
        fence()
        input.removeAll()
    }
    private func end() {
        guard socket != nil else { return }
        close()
        onHangup?()
    }

    func connect(account: GlideAccount, capture: PhoneCapture, earlier: String?) async throws {
        guard let peer = try? RemotePeer.load(),
              let link = try? peer.connection() else { throw CancellationError() }
        self.capture = capture
        try await onConnected?()
        try Task.checkCancellation()
        socket = link
        ping = now
        expiry = now + Self.lifetime
        link.start(queue: .global())
        send(["token": peer.token])
        receive()
        var last = 0.0
        while alive {
            if capture.lastFrameAt > last {
                last = capture.lastFrameAt
                onFrame?()
            }
            try await Task.sleep(for: .milliseconds(150))
        }
        end()
    }

    private func send(_ body: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: body) else { end(); return }
        data.append(10)
        socket?.send(content: data, completion: .contentProcessed { [weak self] error in
            if error != nil { Task { @MainActor in self?.end() } }
        })
    }
    private func receive() {
        socket?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self else { return }
                guard !done, error == nil, let data, self.alive else { self.end(); return }
                self.input.append(data)
                while let index = self.input.firstIndex(of: 10) {
                    let line = self.input.prefix(upTo: index)
                    self.input.removeSubrange(...index)
                    guard line.count <= 4096, let message = try? JSONDecoder().decode(Message.self, from: line)
                    else { self.end(); return }
                    self.handle(message)
                }
                if self.input.count > 4096 { self.end() } else { self.receive() }
            }
        }
    }

    private struct Message: Decodable {
        var code, op, frame, app, text: String?
        var ping: Bool?
        var seq: Int?
        var x, y, u, v: Double?
        var gesture: Gesture? {
            switch op {
            case "tap": if let x, let y { return .tap(x, y) }
            case "swipe": if let x, let y, let u, let v { return .drag(x, y, u, v, 0.35) }
            case "type": if let text { return .text(text) }
            case "open": if let app { return .open(app) }
            default: break
            }
            return nil
        }
    }

    private func handle(_ msg: Message) {
        guard alive else { end(); return }
        if msg.ping == true { ping = now; send(["pong": true]); return }
        guard work == nil else { end(); return }
        if !approved {
            guard let code = msg.code, code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber })
            else { end(); return }
            work = Task {
                let scope = sessionConsent
                    ? "Allow screen sharing, taps, swipes, typing and app launches without further prompts for up to 3 hours? Stop sharing to end."
                    : "Share screen and controls for up to 3 hours? Match the code on your computer."
                guard await consent("MCP \(code) · " + scope) else { end(); return }
                approved = true
                work = nil
                send(["approved": true])
            }
            return
        }
        guard msg.seq == sequence + 1 else { end(); return }
        sequence += 1
        busyAt = now
        work = Task {
            var result = await execute(msg)
            guard alive else { end(); return }
            result["seq"] = sequence
            work = nil
            send(result)
        }
    }

    private func consent(_ text: String) async -> Bool {
        let ask = OwnerAsk(["text": text])
        question = ask.id
        decision = nil
        defer { question = nil; onAsked?(ask) }
        guard await onAsk?(ask) == true else { return false }
        let limit = now + 25
        while alive, now < limit, decision == nil, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
        }
        return alive && decision == true && !Task.isCancelled
    }

    private struct Snapshot {
        let id = UUID().uuidString
        let time: Double
        let image: CGImage
        let outline: [UInt8]
    }
    private var shown: Snapshot?
    private var issuing: Snapshot?
    private var boundary = 0.0
    func changeView(_ revision: UInt64, after time: Double) { fence(); boundary = time }
    private var coveredPID: Int32?
    var awaitingActionConsent: Bool { issuing != nil && question != nil && coveredPID == nil }
    func fence() { shown = nil; issuing = nil; coveredPID = nil }

    // Long-pressing Allow can put SpringBoard in front of the target. Never
    // deliver there. Only resume the same request after the original process
    // returns and a newer capture passes both pixel checks.
    func foregroundChanged(from old: Int32, to next: Int32, notificationHost: Bool) {
        shown = nil
        boundary = now
        guard issuing != nil, old > 0, next > 0, old != next else { fence(); return }
        if let original = coveredPID {
            guard next == original else { fence(); return }
            coveredPID = nil
        } else if notificationHost {
            coveredPID = old
        } else {
            fence()
        }
    }

    private var picture: CGImage? {
        guard ready, let capture, capture.lastFrameAt > boundary,
              let image = capture.latestFrame, ScreenFrame.hasContrast(image) else { return nil }
        return image
    }
    // Bind a named launch to the installed app, never to an icon position.
    // Only a verified SpringBoard source can have a changing wallpaper or
    // widgets. The frame ID, age, dimensions, visibility and PID still apply.
    typealias Launch = (id: String, home: Bool)
    var resolveLaunch: ((String) async -> Launch?)?
    private var launch: Launch?

    func acceptsDestination(_ identifier: String) -> Bool {
        issuing != nil && launch?.id == identifier
    }

    private func matches(_ snapshot: Snapshot, _ gesture: Gesture? = nil) -> Bool {
        guard now - snapshot.time < 30, let image = picture,
              image.width == snapshot.image.width, image.height == snapshot.image.height else { return false }
        if case .open = gesture, launch?.home == true { return true }
        guard !ScreenPatch.differs(snapshot.outline, ScreenPatch.outline(image)) else { return false }
        switch gesture {
        case let .tap(x, y), let .drag(x, y, _, _, _):
            return (ScreenPatch.change(snapshot.image, image, x: x, y: y) ?? 255) < 8
        default: return true
        }
    }

    /// Called again inside FlightLive after name resolution and typing delays.
    func canIssue(_ action: Gesture) -> Bool {
        guard coveredPID == nil, let issuing else { return false }
        return matches(issuing, action)
    }

    private func execute(_ msg: Message) async -> [String: Any] {
        let denied = ["ok": false]
        guard ready, await foregroundMatches?() == true, let image = picture else { return denied }
        if msg.op == "screen" {
            let snapshot = Snapshot(time: now, image: image, outline: ScreenPatch.outline(image))
            guard !snapshot.outline.isEmpty, let photo = ScreenPatch.photo(image) else { return denied }
            shown = snapshot
            return ["ok": true, "frame": snapshot.id, "jpeg": photo.data.base64EncodedString()]
        }
        guard let frame = shown, msg.frame == frame.id else { return denied }
        if msg.op == "controls" {
            guard matches(frame), let names = await controls?(), names.ok, names.upright == (image.height >= image.width),
                  let items = names.items, await foregroundMatches?() == true,
                  shown?.id == frame.id, matches(frame) else { return denied }
            return ["ok": true, "items": items.filter(\.touched).prefix(100).map {
                ["label": String($0.label.prefix(120)), "x": $0.x, "y": $0.y] as [String: Any]
            }]
        }
        shown = nil
        guard let action = msg.gesture, FlightPolicy.supports(action) else { return denied }
        issuing = frame
        defer { issuing = nil; coveredPID = nil; launch = nil }
        if case let .open(name) = action {
            guard let target = await resolveLaunch?(name), !target.id.isEmpty else {
                return ["ok": false, "reason": "app_unavailable"]
            }
            guard issuing != nil, await foregroundMatches?() == true else { return denied }
            launch = target
        }
        guard canIssue(action) else { return ["ok": false, "reason": "screen_changed"] }
        if !sessionConsent {
            let prompt: String
            switch action {
            case let .tap(x, y): prompt = "Tap at \(Int(x*100))%, \(Int(y*100))%?"
            case let .drag(x, y, u, v, _): prompt = "Swipe \(Int(x*100))%, \(Int(y*100))% to \(Int(u*100))%, \(Int(v*100))%?"
            case let .open(app): prompt = "Open \(app)?"
            case let .text(text): prompt = "Type \(text.count) characters into the focused field?"
            default: return denied
            }
            guard await consent("MCP · " + prompt) else { return ["ok": false, "reason": "not_approved"] }
            // Wait for the permission banner to leave. Never accept a new view.
            let limit = now + 3
            while alive, issuing != nil, now < limit {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return denied }
                if canIssue(action), await foregroundMatches?() == true, canIssue(action) { break }
            }
        }
        guard issuing != nil else { return ["ok": false, "reason": "view_invalidated"] }
        guard canIssue(action), await foregroundMatches?() == true, canIssue(action),
              let perform else { return ["ok": false, "reason": "target_changed"] }
        let started = now
        guard (try? await perform(action)) == true else {
            return ["ok": false, "reason": "delivery_unconfirmed"]
        }
        boundary = max(boundary, started)
        return ["ok": true]
    }
}
#endif
