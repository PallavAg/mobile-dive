#!/bin/bash
# Signing in, switching and signing out, with the app's own code.
set -euo pipefail
# Local doubles only. No Keychain, browser, account or network.
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/flight-accounts.XXXXXXXX")
trap 'rm -r "$work"' EXIT
file="$work/Accounts.swift"
cat >"$file" <<'SWIFT'
import Foundation
struct GlideError:Error { var message:String; static func account(_ s:String)->Self {Self(message:s)} }
struct FlightFault { enum Fix {case signIn,none}; var fix=Fix.signIn,name="",message=""
    static func account(_ message:String,at name:String="ChatGPT")->Self {Self(name:name,message:message)} }
@MainActor var keys=[RouterService:String]()
@MainActor var pause:Duration = .zero
enum RouterVault {
    @MainActor static func saved(_ service:RouterService)->Bool {keys[service] != nil}
    @MainActor static func write(_ key:String,for service:RouterService)throws {keys[service]=key}
    @MainActor static func clear(_ service:RouterService)throws {keys[service]=nil}
}
extension RouterService {@MainActor func accepts(_ key:String)async throws->Bool {try await Task.sleep(for:pause);return !key.hasSuffix("bad")}}
enum Outcome {case works,denied,cancelled,cut}
@MainActor final class Account {
    var signedIn=false,next=Outcome.works,asked=[String]()
    func finish()async throws {
        await Task.yield()
        switch next {
        case .works: break
        case .denied: throw GlideError.account("Sign-in wasn’t approved.")
        case .cancelled: throw CancellationError()
        case .cut: throw URLError(.cancelled)
        }
    }
    func routerLogin()async throws {asked.append("router");try await finish();keys[.openRouter]="new"}
    func browserLogin()async throws {asked.append("chatgpt");try await finish();signedIn=true}
    func logout()throws {signedIn=false}
}
@MainActor final class Live {
    enum Phase {case idle,live}
    let account=Account()
    var phase=Phase.idle,signedIn=false,signingIn=false,fault:FlightFault?,lastAnswer:String?,auth:Task<Void,Never>?
    var brain=Brain.mix,links=Set<Brain>(),loginFailed:Brain?
    init(_ brain:Brain,_ saved:[RouterService:String]){keys=saved;self.brain=brain;refreshLinks()}
    func explain(_ problem:FlightFault?){fault=problem}
    func dismissError(){fault=nil;loginFailed=nil}
    func readyEars(){}
SWIFT
sed -n '/^    private func refreshLinks(){/,/^    private func dial()/p' iOS/App/FlightLive.swift | sed '$d' >>"$file"
sed -n '/^    \/\/\/ Signs in on a web page/,/^    \/\/\/ iOS downloads its speech file/p' iOS/App/FlightLive.swift | sed '$d' >>"$file"
sed -n '/^    func signOut(/,/^    private func explain/p' iOS/App/FlightLive.swift | sed '$d' >>"$file"
cat >>"$file" <<'SWIFT'
}
@main enum Accounts {
    static func check(_ ok:Bool,_ what:String){if !ok {fatalError("FAILED: "+what)}}
    @MainActor static func main() async {
        // Whatever goes wrong with another AI, the working one stays in use.
        for outcome in [Outcome.denied,.cancelled,.cut] {
            for other in [Brain.router,.skydive] {
                let live=Live(.mix,[.claude:"c"]);live.account.next=outcome
                live.signIn(other);await live.auth?.value
                check(live.brain == .mix && live.signedIn && !live.signingIn,"\(outcome) leaves Claude in use")
                check(outcome == .denied ? live.fault?.name==other.account && live.loginFailed==other : live.fault==nil,"\(outcome) says so only if it failed")
            }
        }
        let live=Live(.mix,[.claude:"c"])
        live.signIn(.router);await live.auth?.value
        check(live.brain == .router && live.signedIn && live.links==[.mix,.router],"a sign-in switches")
        // OpenRouter turned the saved key down during a call.
        live.fault = .account("Old",at:"OpenRouter");keys[.openRouter]="old"
        live.signIn(.router);await live.auth?.value
        check(keys[.openRouter]=="new" && live.fault==nil,"a refused sign-in can be renewed")
        let count=live.account.asked.count
        live.signIn(.router);await live.auth?.value
        check(live.account.asked.count==count,"a working one isn't asked for again")
        live.signIn(.mix);check(!live.signingIn,"Claude never signs in")
        // Signing out names the AI, whichever is in use.
        live.signOut(.mix)
        check(keys==[.openRouter:"new"] && live.signedIn && live.brain == .router,"only that one goes")
        let paste=Live(.skydive,[:])
        let bad=await paste.connect(key:"sk-or-v1-bad",to:.router),wrong=await paste.connect(key:"sk-ant-api03-a",to:.router)
        check(bad != nil && wrong != nil && keys.isEmpty && paste.brain == .skydive,"a refused key changes nothing")
        // The page closed while the key was still being checked.
        pause = .milliseconds(200)
        let late=Task {await paste.connect(key:"sk-or-v1-good",to:.router)}
        try? await Task.sleep(for:.milliseconds(40));late.cancel();_=await late.value
        check(keys.isEmpty && paste.brain == .skydive,"a key nobody waits for isn't saved")
        pause = .zero
        let good=await paste.connect(key:"sk-or-v1-good",to:.router)
        check(good==nil && keys==[.openRouter:"sk-or-v1-good"] && paste.brain == .router && paste.signedIn,"a good key switches")
        print("Passed signing in, switching, renewing and signing out")
    }
}
SWIFT
swiftc -swift-version 5 -parse-as-library iOS/App/{LaunchName,Channel,TypingLayout,FlightPolicy,PhoneMove,Brain,RouterSetup,RouterModels,ClaudeWire,RouterWire}.swift "$file" -o "$work/accounts"
"$work/accounts"
