// The script inserts the real monitoring and retry code into this controlled session.
import Foundation
enum State { case live, background, ready }
struct FakeApp {var applicationState=State.background;var isProtectedDataAvailable=true}
struct Capture {
    var latestFrame:Int?=1;var lastAudioAt=0.0
    var pose:ScreenPose?
    mutating func follow(_ next:ScreenPose){pose=next}
}
final class Report {
    var facts=[String](),marks=[String]()
    func fact(_ name:String,_ value:String){facts.append(value)}
    func mark(_ stage:String,note:String?=nil){marks.append(stage)}
}
@MainActor final class Route {var connected=true,renewals=0;func progress()async->Int{renewals+=1;return 0}}
struct Voice {var talking=false}
@MainActor final class Controls {var renewals=0;func publish(renewal:Bool){renewals+=1}}
enum PairStore {static func read()throws->Data{Data()}}
enum FlightPort {static let usual:UInt16=49152;static func remembered()->UInt16? {58104}}
class Feed {
    var revisions=0, fences=0, busyAt=0.0
    var boundary=0.0
    func fence(){fences+=1}
    func changeView(_ n:UInt64,after:Double){revisions+=1;boundary=after}
}
@MainActor final class FlightDriver {
    static var failOpenRead=false
    var recoverOnReset:Int?
    var touchAvailable=true, checks=0, releases=0
    func refreshTouch()async->Bool {checks+=1;return touchAvailable}
    func releaseReader()async {releases+=1}
    var readFailures=[String:Int]()
    var closed=false,failed=false,resets=0,prepared=0,asked=0
    var pose:ScreenPose?
    @discardableResult func readPose()async->ScreenPose? {asked+=1;return pose}
    let names:Int
    init(names:Int=7){self.names=names}
    func prepare()async{prepared+=1}
    func current(budget:Int=650)async->FlightScene?{failed ? nil:FlightScene(ok:true,pid:42)}
    func reopenContext()async->FlightScene? {
        resets+=1
        if resets==recoverOnReset {failed=false}
        return await current()
    }
    func open(_ data:Data,port:UInt16)async->FlightAttempt {
        failed=Self.failOpenRead
        return .at(.done,.none,port:port)
    }
    func close()async{closed=true}
}
@main @MainActor final class Trial {
    let ticket=UUID(),app=FakeApp()
    var phase=State.live,now=4.0,lastContext=0.0,changed=0.0,pid:Int32=42,revision:UInt64=1
    var capture:Capture?=Capture(),driver:FlightDriver?=FlightDriver(),tunnel:Route?=Route(),session:Feed?=Feed()
    var retiredReads=[String:Int](),link:Report?=Report()
    var lastApp:String?,outside:Int32=0,stranger:Int32?,stuck=false,switches=0
    var monitor:Task<Void,Never>?, pending=false,arriving=0.0,recovery=ControlRecovery(),recoveryCount=0,messages=[SessionNotices.Event]()
    lazy var notices=SessionNotices{self.messages.append($0)}
    var ask:Int?,voice=Voice(),controls=Controls(),level:Float=0,askedAt=0.0,renewedAt=0.0
    /// The clock moves in steps, and says when the call was found forgotten.
    func quiet(from start:Double,to end:Double,_ each:(Double)->Void={_ in})->Double? {
        askedAt=start;renewedAt=start
        for second in stride(from:start,through:end,by:1) {now=second;each(second);if forgotten() {return second-start}}
        return nil
    }
    func audit(_ s:String){precondition(s=="recovering")}
    func tell(_ front:Int32){}
    func advance(_ time:Double){now=time;capture?.lastAudioAt=time}
    static func interruption(recoverAt:Int?) async throws {
        let t=Trial(),old=t.driver!
        old.failed=true
        old.recoverOnReset=recoverAt
        FlightDriver.failOpenRead=true
        defer {t.monitor?.cancel();FlightDriver.failOpenRead=false}
        _=t.recovery.step(at:4,lastValid:0)
        _=t.recovery.step(at:7,lastValid:0)
        t.advance(12)
        t.supervise(t.ticket)
        for _ in 0..<120 where old.resets < (recoverAt ?? 2) {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.driver===old && !old.closed && t.session?.fences==1)
        if recoverAt==nil {
            precondition(t.mediaReady(t.ticket) && !t.ready(t.ticket) && t.session?.revisions==0)
            // Voice stayed live. No new controls until an actual valid read.
            t.advance(14)
            old.failed=false
        }
        for _ in 0..<120 where t.recovery.paused {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.ready(t.ticket) && old.resets==(recoverAt ?? 2))
        precondition(t.session?.revisions==1 && t.session?.boundary==t.now && t.pid==42)
    }
    static func touchOutage() async throws {
        let t=Trial(),old=t.driver!
        t.advance(4)
        t.lastContext=t.now
        t.requestTouchRefresh()
        t.requestTouchRefresh()
        old.touchAvailable=false
        precondition(t.recovery.paused && t.session?.fences==1 && t.mediaReady(t.ticket))
        t.supervise(t.ticket)
        defer {t.monitor?.cancel()}
        for _ in 0..<120 where old.checks<1 {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.recovery.touchFailures==1 && !t.ready(t.ticket))
        precondition(t.session?.revisions==0 && !t.recovery.canCheckTouch(at:5.9))
        old.touchAvailable=true
        t.advance(6)
        for _ in 0..<120 where t.recovery.paused {try await Task.sleep(for:.milliseconds(25))}
        precondition(old.checks==2 && t.ready(t.ticket) && t.session?.revisions==1)
        precondition(t.session?.boundary==6 && t.driver===old && t.recoveryCount==1)
        // A persistent touch failure gets a new paired link even when the
        // old link keeps reporting an otherwise valid foreground app.
        t.requestTouchRefresh()
        old.touchAvailable=false
        for _ in 0..<120 where old.checks<3 {try await Task.sleep(for:.milliseconds(25))}
        for now in [10.0,13,18] {
            t.advance(now)
            try await Task.sleep(for:.milliseconds(500))
        }
        for _ in 0..<120 where t.driver===old || t.recovery.paused {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.driver !== old && old.releases==1 && old.closed)
        precondition(t.session?.fences==2 && t.ready(t.ticket) && t.driver?.checks==1)
    }
    static func main()async throws {
        try await touchOutage()
        print("Passed touch recovery with a healthy reader, no replay, one fence and a fresh foreground check")
        try await interruption(recoverAt:1)
        try await interruption(recoverAt:2)
        try await interruption(recoverAt:nil)
        print("Passed same-app returns before and after a failed replacement, and continued voice during an outage")
        let t=Trial(), old=t.driver!
        old.failed=true
        t.advance(4)
        t.supervise(t.ticket)
        defer {t.monitor?.cancel()}
        for _ in 0..<200 where old.resets<1 {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.mediaReady(t.ticket) && t.ready(t.ticket) && !t.recovery.paused && old.resets==1)
        t.advance(7)
        for _ in 0..<200 where old.resets<2 {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.mediaReady(t.ticket) && t.ready(t.ticket) && old.resets==2)
        precondition(t.recoveryCount==0 && t.session?.fences==0)
        t.advance(12)
        for _ in 0..<200 where t.driver===old || t.recovery.paused || t.driver?.prepared != 1 {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.driver !== old && old.closed && t.driver?.prepared==1 && t.ready(t.ticket) && !t.ready(UUID()))
        precondition(t.recoveryCount==1 && t.session?.fences==1 && t.session?.revisions==1 && t.session?.boundary==12)
        precondition(t.messages.isEmpty && t.driver?.checks==1)
        // An app that opens by itself starts a new view. One the session asked
        // for already did.
        t.adopt(FlightScene(ok:true,pid:50),since:12)
        precondition(t.pid==50 && t.revision==3 && t.session?.revisions==2)
        t.arriving=t.now+1
        t.adopt(FlightScene(ok:true,pid:51),since:12)
        precondition(t.pid==51 && t.revision==3 && t.session?.revisions==2)
        t.adopt(FlightScene(ok:true,pid:51),since:12)
        precondition(t.revision==3)
        // The app Skydive opened is forgotten once the owner opens another.
        // Coming to Mobile Dive to answer isn't that.
        let own=ProcessInfo.processInfo.processIdentifier
        t.arriving=0
        t.lastApp="a.b"
        t.adopt(FlightScene(ok:true,pid:own),since:12)
        t.adopt(FlightScene(ok:true,pid:51),since:12)
        precondition(t.lastApp=="a.b" && t.outside==51)
        t.adopt(FlightScene(ok:true,pid:52),since:12)
        t.adopt(FlightScene(ok:true,pid:own),since:12)
        precondition(t.lastApp==nil && t.outside==52)
        t.pid=52
        // A stale answer that stays after an app was opened is reported once.
        t.stranger=52;t.switches=1
        t.adopt(FlightScene(ok:true,pid:52),since:12)
        t.adopt(FlightScene(ok:true,pid:52),since:12)
        precondition(t.link?.marks==["front-stuck"])
        t.link?.marks=[];t.stranger=nil
        t.driver?.asked=0
        t.pid=42;t.revision=3
        // Other phones are never asked which screen is lit during a call.
        let phone=t.driver!
        let revisions=t.session!.revisions
        precondition(phone.asked==0 && t.link?.marks.isEmpty==true)
        // Opening an iPhone Duo follows the other screen and drops old steps.
        let outer=ScreenPose(id:1,width:1398,height:2034,turn:0,screens:2),inner=ScreenPose(id:2,width:1878,height:2670,turn:1,screens:2)
        t.capture?.pose=outer;phone.pose=outer
        for _ in 0..<200 where phone.asked<2 {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.revision==3 && t.link?.marks.isEmpty==true)
        phone.pose=inner
        for _ in 0..<200 where t.capture?.pose != inner {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.revision==4 && t.session?.revisions==revisions+1 && t.link?.marks==["fold"])
        precondition(t.link?.facts==["2 · using 2 · 1878x2670 turned 1"])
        // No answer keeps the screen known before.
        phone.pose=nil
        let asked=phone.asked
        for _ in 0..<200 where phone.asked<asked+2 {try await Task.sleep(for:.milliseconds(25))}
        precondition(t.capture?.pose==inner && t.revision==4)
        // Nothing asked for two minutes ends a call. Work, a question, an answer
        // being read or the owner's voice keep it, and nothing else limits it.
        t.monitor?.cancel()
        precondition(t.quiet(from:0,to:300)==120)
        precondition(t.quiet(from:0,to:10_800){t.session?.busyAt=($0/100).rounded(.down)*100}==nil)
        // One renewal in the first two minutes, then one a minute for three hours.
        for _ in 0..<200 where t.tunnel!.renewals<181 {try await Task.sleep(for:.milliseconds(5))}
        precondition(t.tunnel!.renewals==181 && t.controls.renewals==181)
        t.session?.busyAt=0
        precondition(t.quiet(from:20_000,to:20_400){t.ask=$0<20_080 ? 1:nil}==199)
        precondition(t.quiet(from:20_000,to:20_400){t.voice.talking=$0<20_080}==199)
        t.level=0.6
        precondition(t.quiet(from:20_000,to:20_400)==130)
        print("Passed the two-minute quiet limit")
        print("Passed 12s of failed lookups with input live, two channel resets, driver replacement, view invalidation, silent recovery, app switches and a fold")
    }
}
