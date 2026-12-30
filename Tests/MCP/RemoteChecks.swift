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
        // The notification can temporarily own the foreground. No touch is
        // valid during the overlay or with a capture from before its dismissal.
        call.onAsk = { ask in
            precondition(call.awaitingActionConsent)
            call.foregroundChanged(from: 10, to: 20, notificationHost: true)
            precondition(!call.canIssue(.tap(0.3, 0.5)))
            call.answer(ask.id, true)
            call.foregroundChanged(from: 20, to: 10, notificationHost: false)
            precondition(!call.canIssue(.tap(0.3, 0.5)))
            media.lastFrameAt = call.now + 0.001
            return true
        }
        let overlay = await tap()
        _ = await call.execute(overlay)
        _ = await call.execute(overlay)
        precondition(count == 2)
        for otherApp in [false, true] {
            call.onAsk = { ask in
                call.foregroundChanged(from: 10, to: 20, notificationHost: !otherApp)
                call.foregroundChanged(from: 20, to: otherApp ? 10 : 30, notificationHost: false)
                media.lastFrameAt = call.now + 0.001
                call.answer(ask.id, true)
                return true
            }
            _ = await call.execute(await tap())
            precondition(count == 2)
        }
        call.onAsk = { ask in
            call.foregroundChanged(from: 10, to: 20, notificationHost: true)
            call.foregroundChanged(from: 20, to: 10, notificationHost: false)
            context.fill(CGRect(x: 250, y: 0, width: 30, height: 600))
            media.latestFrame = context.makeImage()
            media.lastFrameAt = call.now + 0.001
            call.answer(ask.id, true)
            return true
        }
        _ = await call.execute(await tap())
        precondition(count == 2)
        // Changing Home pixels are immaterial to a named launch. A different
        // destination, switched foreground, missing app or replay must fail.
        call.resolveLaunch = { name in name == "Calculator" ? ("test.calc", true) : nil }
        let request = Message(op: "open", frame: await tap().frame, app: "Calculator")
        call.perform = { step in
            precondition(call.canIssue(step) && call.acceptsDestination("test.calc"))
            precondition(!call.acceptsDestination("test.other"))
            count += 1
            return true
        }
        call.onAsk = { ask in
            context.fill(CGRect(x: 280, y: 300, width: 16, height: 20))
            media.latestFrame = context.makeImage()
            media.lastFrameAt = call.now
            call.answer(ask.id, true)
            return true
        }
        let opened = await call.execute(request)
        precondition(opened["ok"] as? Bool == true && count == 3)
        _ = await call.execute(request)
        precondition(count == 3)
        let missing = await call.execute(Message(op: "open", frame: await tap().frame, app: "Unknown"))
        precondition(missing["reason"] as? String == "app_unavailable")
        call.onAsk = { ask in
            call.foregroundChanged(from: 20, to: 30, notificationHost: false)
            call.answer(ask.id, true)
            return true
        }
        _ = await call.execute(Message(op: "open", frame: await tap().frame, app: "Calculator"))
        precondition(count == 3 && !call.acceptsDestination("test.calc"))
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
