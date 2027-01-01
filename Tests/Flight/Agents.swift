import Foundation

@main @MainActor struct AgentChecks {
    static var agent=""
    /// Runs dive beside this process, which plays the phone.
    static func run(_ words:[String],input:[String]?=nil,answers:Int=1,stopAfter:Double?=nil) async throws -> (out:String,code:Int32) {
        let task=Process(),out=Pipe(),feed=Pipe()
        task.executableURL=URL(fileURLWithPath:agent);task.arguments=words
        task.standardOutput=out;task.standardError=out;task.standardInput=feed
        try task.run()
        for line in input ?? [] {
            feed.fileHandleForWriting.write(Data((line+"\n").utf8))
            try await Task.sleep(for:.milliseconds(300))
        }
        if let stopAfter {try await Task.sleep(for:.seconds(stopAfter));task.interrupt()}
        let text=await Task.detached {
            let data=out.fileHandleForReading
            if input != nil {
                // Ends the input once the prompt was answered.
                var all=Data()
                while String(decoding:all,as:UTF8.self).components(separatedBy:"stopReason").count<=answers {let next=data.availableData;if next.isEmpty {break};all+=next}
                try? feed.fileHandleForWriting.close()
                return String(decoding:all,as:UTF8.self)
            }
            return String(decoding:data.readDataToEndOfFile(),as:UTF8.self)
        }.value
        task.waitUntilExit()
        return (text,task.terminationStatus)
    }
    static func read(_ path:String)throws->AgentCode {
        let text=try String(contentsOfFile:path,encoding:.utf8)
        return AgentCode(computer:Computer(code:text)!,secret:AgentCode.secret(in:text)!)!
    }

    static func main() async throws {
        agent=CommandLine.arguments[1]
        let good=try read(CommandLine.arguments[2]),bad=try read(CommandLine.arguments[3])
        var r=try await run(["ask","open Calculator"])
        precondition(r.code==1 && r.out.contains("No call is running"),r.out)
        // Another computer's code: neither its certificate nor its token fits.
        let stranger=AgentLink(bad);stranger.start()
        // The right certificate with a wrong token.
        let computer=Computer(code:try String(contentsOfFile:CommandLine.arguments[2],encoding:.utf8))!
        let thief=AgentLink(AgentCode(computer:computer,secret:good.pin+bad.token)!);thief.start()
        try await Task.sleep(for:.seconds(1))
        r=try await run(["status"])
        precondition(r.out.contains("No call"),"only the paired phone connects: \(r.out)")
        stranger.close();thief.close()

        let link=AgentLink(good)
        var tasks=[String](),stops=0,busy=0.0
        var open=true
        link.onTask={guard open else {return false};tasks.append($0);return true}
        link.onStop={stops+=1}
        link.start();link.joined()
        let clock=Task {while !Task.isCancelled {try? await Task.sleep(for:.milliseconds(100));link.tick(busyAt:busy)}}
        try await Task.sleep(for:.milliseconds(800))
        r=try await run(["status"])
        precondition(r.out.contains("A call is running") && link.holds,r.out)
        var hungUp=0
        link.onHangup={hungUp+=1}
        r=try await run(["hangup"])
        precondition(r.code==0 && hungUp==1,r.out)
        func answer(_ words:[String]) {
            let count=tasks.count
            Task {
                while tasks.count==count {try? await Task.sleep(for:.milliseconds(20))}
                for word in words {busy=ProcessInfo.processInfo.systemUptime;link.said(word);try? await Task.sleep(for:.milliseconds(900))}
            }
        }
        answer(["Opening Calculator","Done: it shows 1,363 – ok"])
        r=try await run(["ask","multiply"])
        precondition(r.code==0 && r.out=="Opening Calculator\nDone: it shows 1,363 – ok\n",r.out)
        precondition(tasks.last?.hasPrefix("multiply\n\n(Written by a coding agent")==true)
        // Skydive is busy for a moment: the task waits. Then it is corrected from
        // a shell, and another agent's task follows in line.
        open=false
        async let first=run(["ask","turn it on"])
        try await Task.sleep(for:.milliseconds(700))
        async let second=run(["ask","and the next"])
        try await Task.sleep(for:.milliseconds(500))
        precondition(!tasks.contains{$0.hasPrefix("turn it on")})
        open=true
        try await Task.sleep(for:.milliseconds(300))
        link.said("Done: it is on")
        r=try await run(["tell","turn it off instead"])
        precondition(r.code==0,r.out)
        try await Task.sleep(for:.milliseconds(300))
        precondition(tasks.last?.hasPrefix("turn it off instead\n\n(Added by the coding agent")==true,tasks.last ?? "")
        answer(["Done: the next too"])
        link.said("Done: it is off")
        let (one,two)=(try await first,try await second)
        precondition(one.code==0 && one.out=="Done: it is on\nDone: it is off\n",one.out)
        precondition(two.code==0 && two.out.hasPrefix("Another task is still running") && two.out.hasSuffix("Done: the next too\n"),two.out)
        r=try await run(["tell","nobody"])
        precondition(r.code==1 && r.out.contains("No task is running"),r.out)
        // From the owner: to one that waits, and kept for the next to look.
        async let waiting=run(["inbox","--wait"])
        try await Task.sleep(for:.milliseconds(500))
        link.said("To agent: rebuild the app")
        let woken=try await waiting
        precondition(woken.code==0 && woken.out=="rebuild the app\n",woken.out)
        link.said("To agent: and run the tests")
        try await Task.sleep(for:.seconds(1))
        r=try await run(["inbox"])
        precondition(r.out=="and run the tests\n",r.out)
        r=try await run(["ask","wait"],stopAfter:1)
        precondition(r.code==130 && stops==1,"interrupting stops the phone \(r) \(stops)")

        answer(["Done: both are open"])
        let prompt=#"{"jsonrpc":"2.0","id":2,"method":"session/prompt","params":{"sessionId":"1","prompt":[{"type":"text","text":"open two apps"}]}}"#
        let hello=[#"{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":1}}"#,#"{"jsonrpc":"2.0","id":1,"method":"session/new","params":{"cwd":"/","mcpServers":[]}}"#]
        r=try await run(["acp"],input:hello+[prompt])
        let lines=r.out.split(separator:"\n").map {try! JSONSerialization.jsonObject(with:Data($0.utf8)) as! [String:Any]}
        precondition(lines.count==4 && lines[2]["method"] as? String=="session/update" && r.out.contains("Done: both are open") && r.out.contains("end_turn"),r.out)
        let cancel=#"{"jsonrpc":"2.0","method":"session/cancel","params":{"sessionId":"1"}}"#
        r=try await run(["acp"],input:hello+[prompt,cancel])
        precondition(r.out.contains(#""stopReason":"cancelled""#) && stops==2,r.out)

        // A second prompt in the same session joins the first, and both end.
        Task {
            let count=tasks.count
            while tasks.count<count+2 {try? await Task.sleep(for:.milliseconds(20))}
            busy=ProcessInfo.processInfo.systemUptime;link.said("Done: both")
        }
        r=try await run(["acp"],input:hello+[prompt,prompt.replacingOccurrences(of:#""id":2"#,with:#""id":3"#)],answers:2)
        precondition(r.out.contains(#""id":2,"jsonrpc""#) && r.out.contains(#""id":3,"jsonrpc""#) && r.out.contains("Done: both"),r.out)

        // Skydive's question goes to the agent only if the owner lets it decide.
        var decided=[Bool]()
        link.onAnswer={_,yes in decided.append(yes);link.asked(nil)}
        UserDefaults.standard.set(true,forKey:AgentChoice.key)
        defer {for key in [AgentChoice.key,AgentChoice.startsKey,AgentChoice.answersKey] {UserDefaults.standard.removeObject(forKey:key)}}
        func question(then last:String?) {
            let count=tasks.count
            Task {
                while tasks.count==count {try? await Task.sleep(for:.milliseconds(20))}
                link.asked("Turn on the VPN?",id:UUID())
                guard let last else {return}
                let before=decided.count
                while decided.count==before {try? await Task.sleep(for:.milliseconds(20))}
                busy=ProcessInfo.processInfo.systemUptime;link.said(last)
            }
        }
        question(then:nil)
        r=try await run(["ask","turn on the VPN"],stopAfter:1.5)
        precondition(r.code==130 && r.out.contains("Waiting for the owner") && !tasks.last!.contains("decide for me"),r.out)
        r=try await run(["answer","yes"])
        precondition(r.code==1 && decided.isEmpty,r.out)
        link.asked(nil)
        UserDefaults.standard.set(true,forKey:AgentChoice.answersKey)
        question(then:"To agent: Done: it is on")
        r=try await run(["ask","turn on the VPN"])
        precondition(r.code==3 && r.out.contains("Skydive asks: Turn on the VPN?") && tasks.last!.contains("decide for me"),r.out)
        r=try await run(["answer","yes"])
        precondition(r.code==0 && r.out=="Done: it is on\n" && decided==[true],r.out)
        // In an app with forms the question is one of those. Elsewhere it ends the turn,
        // and the next prompt decides. It is never a permission request.
        for forms in [true,false] {
            question(then:"Done: left off")
            let first=forms ? hello[0].replacingOccurrences(of:#""protocolVersion":1"#,with:#""protocolVersion":1,"clientCapabilities":{"elicitation":{"form":{}}}"#) : hello[0]
            let next=prompt.replacingOccurrences(of:#""id":2"#,with:#""id":3"#).replacingOccurrences(of:"open two apps",with:"no")
            let acp=Process(),input=Pipe(),output=Pipe()
            acp.executableURL=URL(fileURLWithPath:agent);acp.arguments=["acp"];acp.standardInput=input;acp.standardOutput=output
            try acp.run()
            for line in [first,hello[1],prompt] {input.fileHandleForWriting.write(Data((line+"\n").utf8))}
            let talk=await Task.detached {
                var all="",answered=false
                while all.components(separatedBy:"stopReason").count<(forms ? 2 : 3) {
                    let more=output.fileHandleForReading.availableData
                    if more.isEmpty {break}
                    all+=String(decoding:more,as:UTF8.self)
                    if answered {continue}
                    if forms {
                        guard let ask=all.split(separator:"\n").compactMap({try? JSONSerialization.jsonObject(with:Data($0.utf8)) as? [String:Any]}).first(where:{$0["method"] as? String=="elicitation/create"}) else {continue}
                        let reply=try! JSONSerialization.data(withJSONObject:["jsonrpc":"2.0","id":ask["id"]!,"result":["action":"accept","content":["decision":"no"]]])
                        input.fileHandleForWriting.write(reply+Data([10]))
                    } else if all.contains("stopReason") {
                        input.fileHandleForWriting.write(Data((next+"\n").utf8))
                    } else {continue}
                    answered=true
                }
                try? input.fileHandleForWriting.close()
                return all
            }.value
            acp.waitUntilExit()
            precondition(talk.contains("Skydive asks: Turn on the VPN?") && talk.contains("Done: left off") && !talk.contains("request_permission"),talk)
            precondition(decided==(forms ? [true,false] : [true,false,false]),talk)
        }

        // Skydive may write its question to the agent instead.
        let before=decided.count
        func writes(_ words:String) {
            let count=tasks.count
            Task {
                while tasks.count==count {try? await Task.sleep(for:.milliseconds(20))}
                busy=ProcessInfo.processInfo.systemUptime;link.said(words)
            }
        }
        writes("To agent: May I pay $12?")
        r=try await run(["ask","buy the mug"])
        precondition(r.code==3 && r.out.contains("Skydive asks: May I pay $12?"),r.out)
        answer(["Done: it is paid"])
        r=try await run(["answer","yes"])
        precondition(r.code==0 && r.out=="Done: it is paid\n" && tasks.last!.hasPrefix("Yes, do it.") && decided.count==before,r.out)
        // It went on by itself, so there is nothing left to answer.
        writes("To agent: Shall I?")
        r=try await run(["ask","buy another"])
        precondition(r.code==3,r.out)
        link.said("Done: I left it")
        try await Task.sleep(for:.seconds(2))
        r=try await run(["answer","yes"])
        precondition(r.code==1 && tasks.last!.hasPrefix("buy another"),r.out)
        // Hanging up ends a task that is running.
        Task {try? await Task.sleep(for:.seconds(1));link.said("To agent: I had to go");link.close()}
        r=try await run(["ask","something long"])
        precondition(r.code==1 && r.out.contains("The call on the iPhone ended") && r.out.contains("I had to go"),r.out)
        clock.cancel()

        // Open and not on a call: an agent starts one, if the owner allows that.
        for allowed in [false,true] {
            UserDefaults.standard.set(allowed,forKey:AgentChoice.startsKey)
            let idle=AgentLink(good)
            var starts=0
            idle.onTask={_ in true}
            idle.onStart={
                starts+=1
                if starts==1 {return "Sign in first."}
                Task {
                    idle.joined()
                    try? await Task.sleep(for:.milliseconds(300));idle.tick(busyAt:0)
                    idle.said("Done: ok")
                    for _ in 0..<30 {try? await Task.sleep(for:.milliseconds(100));idle.tick(busyAt:0)}
                }
                return nil
            }
            idle.start()
            try await Task.sleep(for:.milliseconds(600))
            r=try await run(["ask","x"])
            precondition(r.code==1 && r.out.contains(allowed ? "Sign in first.":"No call is running"),r.out)
            if allowed {
                r=try await run(["ask","x"])
                precondition(r.code==0 && r.out.hasSuffix("Done: ok\n"),r.out)
            }
            precondition(starts==(allowed ? 2:0))
            idle.close()
            try await Task.sleep(for:.milliseconds(1200))
        }
        print("Passed agent pairing, tasks, answers, cancelling and hanging up over TLS")
    }
}
