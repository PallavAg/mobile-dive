// Compiled beside RemoteCall for host tests. The socket is never started.
@MainActor final class UIApplication {
    static let shared = UIApplication()
    var isProtectedDataAvailable = true
}

extension RemoteCall {
    static func check() async throws {
        let call = RemoteCall()
        let media = PhoneCapture()
        let context = CGContext(data: nil, width: 300, height: 600, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 150, height: 600))
        media.latestFrame = context.makeImage()
        media.lastFrameAt = call.now
        call.capture = media
        call.socket = NWConnection(host: "127.0.0.1", port: 47951, using: .tcp)
        call.ping = call.now
        call.expiry = call.now + 600
        call.clear = { true }
        call.valid = { true }
        call.foregroundMatches = { true }
        var count = 0
        call.perform = { step in
            precondition(call.canIssue(step))
            count += 1
            return true
        }
        let denied = await call.execute(Message(op: "screen"))
        precondition(denied["ok"] as? Bool == false)
        call.onAsk = { ask in call.answer(ask.id, true); return true }
        call.handle(Message(code: "123456"))
        await call.work?.value
        precondition(call.approved)
        func tap() async -> Message {
            media.lastFrameAt = call.now
            let screen = await call.execute(Message(op: "screen"))
            return Message(op: "tap", frame: screen["frame"] as! String, x: 0.3, y: 0.5)
        }
        let first = await tap()
        _ = await call.execute(first)
        _ = await call.execute(first)
        precondition(count == 1)
        let stale = await tap()
        call.changeView(2, after: call.now)
        _ = await call.execute(stale)
        let changed = await tap()
        context.fill(CGRect(x: 150, y: 0, width: 100, height: 600))
        media.latestFrame = context.makeImage()
        _ = await call.execute(changed)
        call.onAsk = { ask in call.answer(ask.id, false); return true }
        _ = await call.execute(await tap())
        call.onAsk = { ask in call.answer(ask.id, true); call.fence(); return true }
        _ = await call.execute(await tap())
        precondition(count == 1)
        UIApplication.shared.isProtectedDataAvailable = false
        precondition(!call.alive && call.picture == nil)
        UIApplication.shared.isProtectedDataAvailable = true
        call.ping = call.now - 6
        precondition(!call.alive)
        call.ping = call.now
        call.expiry = call.now - 1
        precondition(!call.alive)
        call.expiry = call.now + 10
        call.handle(Message(op: "screen", seq: 1))
        await call.work?.value
        call.handle(Message(op: "screen", seq: 1))
        precondition(!call.alive)
        print("RemoteCall offline checks passed")
    }
}
try await RemoteCall.check()
