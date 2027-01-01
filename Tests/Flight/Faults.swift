import CoreGraphics
import Foundation

/// Offline checks of the failure catalogue, port choice and connection plan.
/// The driver, route and lookup are local stand-ins.
@MainActor final class RecoveryTunnel {
    var connected=true, shared=false, relayed=false, displaced=false
    static var relay=false
    var followed=[UInt16](), searches=[Bool](), starts=[UInt16](), closed=0
    static var made=[RecoveryTunnel]()
    init(){relayed=Self.relay;shared=relayed;Self.made.append(self)}
    func start(service:UInt16) async throws {starts.append(service)}
    func close() async -> Bool {closed+=1;return true}
    func follow(_ port:UInt16) async {followed.append(port)}
    func search(_ on:Bool) async {searches.append(on)}
    func progress() async -> Int {7}
}
@MainActor final class FlightDriver {
    struct Sweep {var port:UInt16?=nil;var tried=0,milliseconds=0;var answeredForAll=false}
    static var plan:(UInt16,Int)->(FlightStage,FlightCause)={_,_ in (.done,.none)}
    static var sweep=Sweep()
    static var opens=[UInt16](), skipped:[UInt16]?
    var closed=false
    func open(_ data:Data,port:UInt16) async -> FlightAttempt {
        precondition(!closed)
        Self.opens.append(port)
        let result=Self.plan(port,Self.opens.count)
        return .at(result.0,result.1,port:port,ms:5)
    }
    func sweep(skipping ports:[UInt16]) async -> Sweep {Self.skipped=ports;return Self.sweep}
    func close() async {closed=true}
}
@MainActor final class FlightPath {
    enum Kind {case wifi,cellular,offline,other,unknown}
    var kind=Kind.wifi, stages=[String](), facts=[String:String]()
    func mark(_ stage:String,_ mask:Int = -3,note:String?=nil){stages.append(stage)}
    func fact(_ name:String,_ value:String){facts[name]=value}
}

@main @MainActor struct FaultChecks {
    static var count=0
    static func check(_ ok:Bool,_ name:String){precondition(ok,name);count+=1}

    struct Trial {var fault:FlightFault?;var opens:[UInt16];var path:FlightPath;var routes:[RecoveryTunnel];var said:[String]}
    static func connect(adverts:[FlightPort.Advert]=[],denied:Bool=false,kind:FlightPath.Kind = .wifi,sweep:FlightDriver.Sweep=FlightDriver.Sweep(),
                        leave:((FlightPath)->Void)?=nil,allowRecovery:Bool=true,
                        plan:@escaping (UInt16,Int)->(FlightStage,FlightCause)) async -> Trial {
        for key in ["flight.port","flight.port.boot"] {UserDefaults.standard.removeObject(forKey:key)}
        FlightDriver.plan=plan;FlightDriver.opens=[];FlightDriver.skipped=nil;FlightDriver.sweep=sweep;RecoveryTunnel.made=[]
        let path=FlightPath();path.kind=kind
        var said=[String](),renewed=0
        let link=FlightConnector(route:RecoveryTunnel(),driver:FlightDriver(),path:path,host:.init(
            check:{},waitActive:{_ in},say:{said.append($0)},leaveCellular:leave.map{change in {change(path)}},
            renewed:{_,_ in renewed+=1},look:{.init(adverts:adverts,denied:denied)}))
        do {
            try await link.open(Data([1]),allowRecovery:allowRecovery)
            check(FlightPort.remembered()==FlightDriver.opens.last,"a working port is remembered")
            check(renewed==RecoveryTunnel.made.count-1,"the owner of the link learns about a new route")
            return Trial(fault:nil,opens:FlightDriver.opens,path:path,routes:RecoveryTunnel.made,said:said)
        } catch {
            check(FlightPort.remembered()==nil,"a failure is never remembered")
            return Trial(fault:error as? FlightFault,opens:FlightDriver.opens,path:path,routes:RecoveryTunnel.made,said:said)
        }
    }

    static func main() async throws {
        catalogue()
        try guide()
        ports()
        relays()
        computers()
        agents()
        loads()
        try placement()
        await loopback()
        await plan()
        for key in ["flight.port","flight.port.boot"] {UserDefaults.standard.removeObject(forKey:key)}
        print("Passed \(count) failure, port and connection checks.")
    }

    static func catalogue() {
        let all=FlightFault.all
        check(Set(all.map(\.code)).count==all.count,"codes are unique")
        check(Set(all.map(\.title)).count>=all.count-1,"titles tell failures apart")
        for fault in all {
            check((10...79).contains(fault.code),"code range")
            check(!fault.title.isEmpty && fault.title.count<=38,"\(fault.label) title fits: \(fault.title.count)")
            check(!fault.message.isEmpty && fault.message.count<=190,"\(fault.label) message length \(fault.message.count)")
            check(![70,74].contains(fault.code) == !fault.steps.isEmpty,"\(fault.label) says what to do")
            check(fault.steps.allSatisfy{$0.hasSuffix(".") && $0.count<=190},"\(fault.label) steps are sentences")
            check(fault.link.absoluteString.hasSuffix("Troubleshooting.md#md-\(fault.code)"),"guide link")
            check(fault.traced("x").trace=="x" && fault.traced("x")==fault,"a trace never changes identity")
        }
        // Every outcome maps to one explained failure.
        for stage in FlightStage.allCases {
            for cause in FlightCause.allCases where !(stage == .done && cause == .none) {
                let attempt=FlightAttempt.at(stage,cause,port:49152,ms:1)
                check(attempt.opening != .ready,"only a finished link is ready")
                check(all.contains(.opening(FlightFinding(last:attempt))),"\(attempt.line) is explained")
            }
        }
        func fault(_ stage:FlightStage,_ cause:FlightCause,_ edit:(inout FlightFinding)->Void={_ in})->Int {
            var finding=FlightFinding(last:.at(stage,cause));edit(&finding)
            return FlightFault.opening(finding).code
        }
        check(fault(.greeting,.timeout)==31,"silent port, nothing found")
        check(fault(.greeting,.timeout){$0.searched=true;$0.answeredForAll=true}==32,"another VPN answers for every port")
        check(fault(.dial,.refused){$0.cellularOnly=true}==30,"cellular only")
        check(FlightFault.opening({var f=FlightFinding(last:.at(.dial,.refused));f.cellularOnly=true;f.throughRelay=true;return f}()).steps.allSatisfy{!$0.contains("Airplane")},"no Airplane Mode with a relay")
        check(fault(.dial,.refused){$0.localNetworkDenied=true}==10,"lookup blocked")
        check(fault(.dial,.refused){$0.localNetworkDenied=true;$0.searched=true}==31,"a full search needs no lookup")
        check(fault(.dial,.refused){$0.developerMode=false}==40,"Developer Mode explains the rest")
        check(fault(.dial,.refused){$0.developerMode=nil}==31,"unknown is not off")
        // The same code, with the way out that fits this phone.
        func way(_ edit:(inout FlightFinding)->Void)->FlightFault {
            var finding=FlightFinding(last:.at(.dial,.refused));finding.developerMode=true;finding.searched=true;edit(&finding)
            return .opening(finding)
        }
        let ways=[way{_ in},way{$0.restarted=true},way{$0.restarted=true;$0.throughVPN=true},way{$0.restarted=true;$0.throughVPN=true;$0.withoutWiFi=true},
                  way{$0.developerMode=nil},way{$0.searched=false}]
        check(ways.map(\.title)==["Restart to bring back controls","Reset Developer Mode","Turn off your other VPN","Join Wi-Fi and try again","Restart to bring back controls","Restart to bring back controls"],"\(ways.map(\.title))")
        check(ways[4].steps[0].contains("Developer Mode is on") && ways[5].steps[0].contains("Try again"),"the cheap check comes first")
        check(ways.allSatisfy{$0.code==31 && $0.message.count<=190 && $0.steps.allSatisfy{$0.hasSuffix(".") && $0.count<=190}},"every way is short")
        check(fault(.verify,.rejected)==33 && fault(.pairing,.rejected)==33,"pair again")
        check(fault(.verify,.identity)==34 && fault(.verify,.closed)==35,"identity and stall")
        check(fault(.tunnel,.timeout)==36 && fault(.listener,.timeout)==36 && fault(.services,.timeout)==37,"later stages")
    }

    /// The guide has one section per code, and the same first fix.
    static func guide() throws {
        let text=try String(contentsOfFile:"Docs/Troubleshooting.md",encoding:.utf8)
        for fault in FlightFault.all {
            check(text.contains("\n### \(fault.label)\n"),"\(fault.label) has a section")
            check(text.contains("**\(fault.title)**") || [70].contains(fault.code),"\(fault.label) uses the title on screen")
        }
        let sections=text.components(separatedBy:"\n### MD-").dropFirst().compactMap{Int($0.prefix(2))}
        check(Set(sections)==Set(FlightFault.all.map(\.code)) && sections.count==FlightFault.all.count,"no stale sections")
    }

    static func ports() {
        func order(_ adverts:[(UInt16,Bool)],_ remembered:UInt16?=nil)->[UInt16] {
            FlightPort.order(.init(adverts:adverts.map{.init(port:$0.0,local:$0.1)}),remembered:remembered)
        }
        check(order([])==[49152],"usual port without a lookup")
        check(order([(58104,true)])==[58104,49152],"this phone's record first")
        check(order([(55021,false),(58104,true)],50000)==[58104,50000,49152,55021],"another phone's port last")
        check(order([(49152,true),(49152,false)],49152)==[49152],"no repeats")
        check(order([(80,true),(62078,true)],443)==[49152],"never a system port")
        check(order((0..<20).map{(UInt16(50000+$0),false)}).count==7,"a crowded network stays bounded")
        let store=UserDefaults(suiteName:"flight.port.test")!
        store.removePersistentDomain(forName:"flight.port.test")
        check(FlightPort.remembered(store:store,boot:1000)==nil,"nothing saved")
        FlightPort.remember(58104,store:store,boot:1000)
        check(FlightPort.remembered(store:store,boot:1004)==58104,"same boot")
        check(FlightPort.remembered(store:store,boot:5000)==nil && FlightPort.remembered(store:store,boot:0)==nil,"forgotten after a restart")
        check(!FlightPort.missing(store:store,boot:5000) && !FlightPort.missing(store:store,boot:5004),"the first failure and a second try")
        check(FlightPort.missing(store:store,boot:9000) && FlightPort.missing(store:store,boot:9004),"a restart didn't help")
        FlightPort.remember(58104,store:store,boot:1000)
        check(!FlightPort.missing(store:store,boot:9000),"it worked in between")
        store.set(80,forKey:"flight.port")
        check(FlightPort.remembered(store:store,boot:1000)==nil,"a damaged value is ignored")
        store.removePersistentDomain(forName:"flight.port.test")
        check(FlightPort.bootTime()>1_000_000_000,"boot time")
        check(LoopbackProbe.isVPN([100,64,0,2]) && LoopbackProbe.isVPN([10,8,0,2]) && LoopbackProbe.isVPN([192,168,9,2]),"VPN addresses")
        check(!LoopbackProbe.isVPN([192,0,0,6]) && !LoopbackProbe.isVPN([10,7,0,2]) && !LoopbackProbe.isVPN([]),"system and own tunnels")
    }

    static func relays() {
        func parts(_ text:String)->String {RelayRoute(text).map{"\($0.host) \($0.port)"} ?? "none"}
        check(parts(" macbook.local ")=="macbook.local 27042","a name")
        check(parts("192.168.1.20:5000")=="192.168.1.20 5000","an address with a port")
        check(parts("fd7a::1")=="fd7a::1 27042" && parts("[fd7a::1]:5000")=="fd7a::1 5000" && parts("fe80::1%en0")=="fe80::1%en0 27042","IPv6")
        for bad in ["",":5000","host:","host:0","host:70000","host:x","http://host","a b","[fd7a::1","[fd7a::1]5000","host/path"] {
            check(RelayRoute(bad)==nil,"\(bad) is no address")
        }
        let store=UserDefaults(suiteName:"flight.relay.test")!
        store.removePersistentDomain(forName:"flight.relay.test")
        check(!RelayRoute.on(in:store) && RelayRoute.chosen(in:store).isEmpty,"off at first")
        check(!RelayRoute.picked(in:store),"setup asks before the first check")
        store.set(false,forKey:RelayRoute.onKey)
        check(RelayRoute.picked(in:store) && !RelayRoute.on(in:store),"the VPN is a choice too")
        let list=[Computer(typed:"mac.local, 100.64.0.1")!,Computer(typed:"box:5000")!]
        store.set(Computer.data(list),forKey:Computer.key)
        check(RelayRoute.chosen(in:store).map{"\($0.host) \($0.port)"}==["mac.local 27042","100.64.0.1 27042","box 5000"],"every address of one computer, then the next")
        store.removePersistentDomain(forName:"flight.relay.test")
    }
    /// What `dive pair` copies, and how a list of computers grows.
    static func computers() {
        func code(_ json:String)->String {
            "dive2."+Data(json.utf8).base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
        }
        let mac=Computer(code:" "+code(#"{"name":"Ana’s Mac ?>","hosts":["mac.local","100.64.0.1"],"relay":27042,"later":{"a":1}}"#)+"\n")
        check(mac?.shown=="Ana’s Mac ?>" && mac?.hosts==["mac.local","100.64.0.1"] && mac?.relay==27042,"a code, with an entry from a later version")
        check(Computer(code:code(#"{"name":"","hosts":["mac.local"]}"#)).map{$0.shown=="mac.local" && $0.relays.isEmpty}==true,"no name and no relay")
        for bad in ["","mac.local","dive2.","dive2.!!","dive1."+code("{}").dropFirst(6),code("{}"),code(#"{"name":"a","hosts":[],"relay":1}"#),code(#"{"name":"a","hosts":["a b"],"relay":1}"#),
                    code(#"{"name":"a","hosts":["a"],"relay":0}"#),code(#"{"name":"a","hosts":["a"],"relay":70000}"#),code(#"{"name":"a","hosts":["a","b","c","d","e","f","g"],"relay":1}"#)] {
            check(Computer(code:bad)==nil,"\(bad) is no code")
        }
        check(Computer(typed:" a,,b  A\n")?.hosts==["a","b"] && Computer(typed:"[fd7a::1]:5000")?.relay==5000,"typed: spaces, repeats and IPv6")
        for bad in [""," , ","a, http://b","a:1, b:2"] {check(Computer(typed:bad)==nil,"\(bad) isn't one computer")}
        guard let mac else {return}
        let box=Computer(typed:"box")!
        var list=Computer.adding(box,to:Computer.adding(mac,to:[]))
        check(list==[mac,box],"two computers, in order")
        list=Computer.adding(Computer(typed:"MAC.local, mac.example.net")!,to:list)
        check(list.count==2 && list[0].id==mac.id && list[0].name==mac.name && list[0].hosts==["mac.local","100.64.0.1","mac.example.net"],"a typed address adds to what the code said")
        list=Computer.adding(Computer(code:code(#"{"name":"Box","hosts":["box","100.64.0.2"],"relay":5000}"#))!,to:list)
        check(list.count==2 && list[1].id==box.id && list[1].shown=="Box" && list[1].relay==5000 && list[1].hosts.count==2,"a code takes the place of a typed address")
        check(Computer.list(Computer.data(list))==list && Computer.list(Data()).isEmpty,"kept as it is")
        let twice=Computer.adding(Computer(code:code(#"{"name":"Mac","hosts":["x","Y"],"relay":1}"#))!,to:[Computer(typed:"y")!,Computer(typed:"z")!,Computer(typed:"X")!])
        check(twice.map(\.hosts)==[["x","Y"],["z"]],"a code joins what was one computer")
        let more=list+[Computer(typed:"c")!]
        func moved(_ one:Int,_ place:Int?)->[String] {Computer.moving([more[one].id],before:place.map{more[$0].id},in:more).map(\.shown)}
        check(moved(2,0)==["c",mac.shown,"Box"] && moved(0,nil)==["Box","c",mac.shown] && moved(0,2)==["Box",mac.shown,"c"] && moved(1,1).count==3,"dragged to another place")
    }

    /// Tasks from another agent: its computer's code, and where an answer ends.
    static func agents() {
        let secret=Data((0..<64).map{UInt8($0)}),text=secret.base64EncodedString().replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
        func pasted(_ secret:String,_ rest:String=#""relay":27042,"agent":27043"#)->String {
            "dive2."+Data("{\"name\":\"Mac\",\"hosts\":[\"mac.local\",\"100.64.0.1\"],\"secret\":\"\(secret)\",\(rest)}".utf8).base64EncodedString()
        }
        let mac=Computer(code:pasted(text))!,code=AgentCode(computer:mac,secret:AgentCode.secret(in:pasted(text))!)
        check(code?.hosts==["mac.local","100.64.0.1"] && code?.port==27043 && code?.pin==secret.prefix(32) && code?.token==secret.suffix(32),"a code")
        check(code?.shown=="ICEiIyQlJicoKSorLC0uLzAxMjM0NTY3ODk6Ozw9Pj8","the token as the computer reads it")
        check(code?.fits(certificate:Data("other".utf8))==false,"another certificate")
        check(SharePanelButton.find([("Share Entire Screen",0.5,0.6),("Cancel",0.5,0.9)])==CGPoint(x:0.5,y:0.6) && SharePanelButton.find([("Stop Sharing",0.5,0.6)])==nil,"only the button that shares")
        for bad in ["",text,pasted(""),pasted(String(text.dropLast(4)))] {check(AgentCode.secret(in:bad)==nil,"no secret")}
        check(AgentCode(computer:Computer(typed:"mac.local")!,secret:secret)==nil,"a relay takes no tasks")
        // A code turns on only what the page is for where it was pasted.
        let known=Computer.adding(mac,to:[],relaying:false)
        check(known[0].relay==27042 && known[0].relays.isEmpty && known[0].agent==27043,"pasted for agents, the relay waits")
        check(Computer.adding(mac,to:known)[0].relays.count==2,"pasted for the relay, it is used")
        check(Computer.adding(mac,to:Computer.adding(mac,to:[]),relaying:false)[0].relays.count==2,"a relay in use stays in use")
        check(Computer.adding(Computer(typed:"mac.local")!,to:known)[0].agent==27043,"a typed address keeps what the code said about agents")
        check(Computer.list(Data(#"[{"id":"5B2E1F0A-8D1C-4B57-9A53-0C7C2C1D9E11","name":"","hosts":["a"],"relay":1}]"#.utf8)).first?.relays.count==1,"a list from before")
        let store=UserDefaults(suiteName:"flight.agents.test")!,id=UUID()
        store.removePersistentDomain(forName:"flight.agents.test")
        AgentVault.choose(id,in:store)
        for key in [AgentChoice.key,AgentChoice.startsKey,AgentChoice.answersKey] {store.set(true,forKey:key)}
        AgentVault.choose(id,in:store)
        check(AgentChoice.starts(in:store) && AgentChoice.answers(in:store),"the same computer keeps what it may do")
        AgentVault.choose(UUID(),in:store)
        check(AgentChoice.on(in:store) && !AgentChoice.starts(in:store) && !AgentChoice.answers(in:store),"another one has to be allowed again")
        store.removePersistentDomain(forName:"flight.agents.test")
        check(AgentTurn.words("  ")==nil && AgentTurn.words(String(repeating:"x",count:3201))==nil,"no task")
        check(AgentTurn.words(String(repeating:"x",count:3200))!.utf8.count<=4000,"the longest task fits in one message")
        check(AgentTurn.words(String(repeating:"x",count:3200),decides:true)!.utf8.count<=4000,"and with an agent that decides")
        for (words,end) in [("Done: it is on",true),("**Done:** it is on",true),("All set.\nStuck: no Wi-Fi",true),("Done with the first part",false),("I'm not done: wait",false)] {
            check(AgentTurn.marked(words)==end,words)
        }
        // An answer that grows, steps in between, then the marked one.
        var t=AgentTurn(id:1,at:100)
        check(t.tick(at:130,busyAt:0).isEmpty && t.said("Opening",at:130).isEmpty && t.said("Opening Tailmux",at:130.3).isEmpty,"still writing")
        check(t.tick(at:130.5,busyAt:0).isEmpty && t.tick(at:131,busyAt:130.3)==[.said("Opening Tailmux")],"one answer")
        check(t.said("Opening Tailmux",at:131.2).isEmpty && t.tick(at:150,busyAt:149).isEmpty,"steps go on")
        check(t.said("Done: it is on",at:151).isEmpty && t.tick(at:151.7,busyAt:151)==[.said("Done: it is on")],"the last answer")
        check(t.tick(at:151.8,busyAt:151).isEmpty && t.tick(at:152.1,busyAt:151)==[.done("end")] && t.tick(at:200,busyAt:151).isEmpty,"ends once")
        t=AgentTurn(id:1,at:0)
        check(t.said("One",at:1).isEmpty && t.said("Two",at:1.1)==[.said("One")],"another answer")
        check(t.tick(at:2,busyAt:1.1)==[.said("Two")] && t.tick(at:16,busyAt:1.1).isEmpty && t.tick(at:16.2,busyAt:1.1)==[.done("end")],"silence ends an unmarked answer")
        t=AgentTurn(id:1,at:0)
        _=t.said("Which account?",at:1)
        check(t.tick(at:2,busyAt:1)==[.said("Which account?")] && t.tick(at:4.1,busyAt:1)==[.done("end")],"a question for the agent")
        t=AgentTurn(id:1,at:0)
        check(t.asked("Pay?",at:5)==[.waiting("Pay?")] && t.tick(at:80,busyAt:0).isEmpty,"the owner decides, however long")
        check(t.asked(nil,at:81).isEmpty && t.tick(at:140,busyAt:81).isEmpty && t.tick(at:141.1,busyAt:81)==[.done("silent")],"no answer at all")
        t=AgentTurn(id:1,at:0)
        check(t.tick(at:901,busyAt:900)==[.done("timeout")],"never endless")
        // A correction reopens an answer that was about to end the task.
        t=AgentTurn(id:1,at:0)
        _=t.said("Done: it is off",at:1)
        check(t.joined(at:1.2)==[.said("Done: it is off")] && t.added==1 && t.tick(at:10,busyAt:1).isEmpty,"goes on with what was added")
        check(t.said("Done: now it is on",at:11).isEmpty && t.tick(at:11.7,busyAt:11)==[.said("Done: now it is on")] && t.tick(at:12.1,busyAt:11)==[.done("end")],"and ends with the next answer")
        check(AgentTurn.more(" ")==nil && AgentTurn.more(String(repeating:"x",count:3200))!.utf8.count<=4000,"an addition fits")
        for (words,note) in [("To agent: rebuild it","rebuild it"),("**To the agent:** rebuild it","rebuild it"),("OK.\nTo agent: a\nb","a\nb"),("I passed it to agent: fine",nil),("Done: it is on",nil)] as [(String,String?)] {
            check(AgentNotes.text(words)==note,"\(words) is \(note ?? "no note")")
        }
        var n=AgentNotes()
        check(n.ending("To agent: Stuck: please confirm")=="Stuck: please confirm" && n.ending("To agent: rebuild it")==nil,"an end for the agent isn't a note from the owner")
        check(n.take("To agent: re",at:1) && n.take("To agent: rebuild",at:1.3) && n.tick(at:1.5)==nil && n.tick(at:2)=="rebuild","one note once it is written")
        check(n.take("To agent: rebuild",at:2.5) && n.tick(at:4)==nil && !n.take("Done: x",at:5),"not twice")
        check(n.take("To agent: rebuild",at:20) && n.tick(at:21)=="rebuild","the same request later")
    }

    /// The app can close while Apple's code loads the AI. It tries twice, and again after a restart.
    static func loads() {
        let store=UserDefaults(suiteName:"mind.loads.test")!
        store.removePersistentDomain(forName:"mind.loads.test")
        func lost(_ boot:Int)->Int {MindLoads.lost(boot:boot,store:store)}
        check(lost(1000)==0,"nothing lost")
        MindLoads.begin(boot:1000,store:store);MindLoads.end(store:store)
        check(lost(1000)==0,"a load that ended")
        MindLoads.begin(boot:1000,store:store)
        check(lost(1002)==1 && lost(1002)<MindLoads.limit,"one more try")
        MindLoads.begin(boot:1002,store:store)
        check(lost(1000)==MindLoads.limit,"then no more by itself")
        check(lost(5000)==0,"a restart begins again")
        MindLoads.begin(boot:5000,store:store)
        check(lost(5000)==1,"counted anew")
        store.removePersistentDomain(forName:"mind.loads.test")
    }

    /// iOS prepares the AI for another chip without a word when its compiler fails.
    static func placement() throws {
        let package=FileManager.default.temporaryDirectory.appending(path:"placement-\(UUID().uuidString).mpsgraphpackage")
        try FileManager.default.createDirectory(at:package,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:package)}
        func missing(_ graph:String,_ version:[String:Any])throws->[String] {
            try PropertyListSerialization.data(fromPropertyList:["Package Version":["7.1.5":version]],format:.binary,options:0).write(to:package.appending(path:"manifest.plist"))
            try Data(graph.utf8).write(to:package.appending(path:"specialized_model_0.mpsgraph"))
            return Placement.missing(package)
        }
        let used="[\n \"{\\n \\\"entryFunctionName\\\" : \\\"extend_4096_8_A5-x\\\",\\n \\\"a\\\" : {\\\"entryFunctionName\\\" : \\\"\\\"}}\",\n \"{\\n \\\"entryFunctionName\\\" : \\\"prompt_opt_64_2-Nn\\\"}\"\n]"
        let version:[String:Any]=["ANERegionsHash":["h18p":"C3_A1"],"Optimized Resources Used":[used:[String]()]]
        check(try missing("..extend_4096_8_A5-x_0_ANE_region_0_0..prompt_opt_64_2-Nn_1_ANE_region_0_0",version).isEmpty,"all on the Neural Engine")
        check(try missing("..extend_4096_8_A5-x_0_ANE_region_0_0..prompt_opt_64_2-Nn",version)==["prompt_opt_64_2-Nn"],"one function fell back")
        check(try missing("nothing",version).count==2,"both fell back")
        check(try missing("nothing",[:]).isEmpty,"unknown files are left alone")
    }

    static func loopback() async {
        let here=await LoopbackProbe.returns(to:"127.0.0.1")
        check(here,"an address that returns here")
        let bad=await LoopbackProbe.returns(to:"not an address")
        check(!bad,"no address")
    }

    static func plan() async {
        var t=await connect{_,_ in (.done,.none)}
        check(t.fault==nil && t.opens==[49152] && t.routes.count==1,"direct")
        check(t.path.facts["Port"]=="usual" && t.routes[0].searches.isEmpty,"no search when it isn't needed")

        t=await connect(allowRecovery:false){_,_ in (.done,.none)}
        check(t.fault==nil && t.opens==[49152],"background connection to the paired phone")
        t=await connect(allowRecovery:false){_,_ in (.greeting,.timeout)}
        check(t.fault != nil && t.routes[0].searches.isEmpty && FlightDriver.skipped==nil,"no background port sweep")
        t=await connect(allowRecovery:false){_,_ in (.tunnel,.timeout)}
        check(t.fault != nil && t.routes.count==1 && t.opens.count==1,"no background route restart")
        t=await connect(kind:.cellular,leave:{_ in preconditionFailure()},allowRecovery:false){_,_ in (.dial,.refused)}
        check(t.fault == .cellular,"background launch leaves network settings alone")

        // A relay uses the same plan, without the steps it can't help with.
        RecoveryTunnel.relay=true
        t=await connect{_,_ in (.done,.none)}
        check(t.fault==nil && t.path.facts["Route"]=="your relay","connected through a relay")
        t=await connect(kind:.cellular,leave:{_ in preconditionFailure()}){_,_ in (.dial,.refused)}
        check(t.fault == .cellularRelay && t.fault?.title==FlightFault.cellularRelay.title,"never asks for Airplane Mode")
        t=await connect{_,_ in (.dial,.refused)}
        check(t.fault?.title==FlightFault.notFound.title,"a missing service isn't blamed on a VPN")
        RecoveryTunnel.relay=false

        // The report behind this change: 49152 accepts and never answers.
        t=await connect(adverts:[.init(port:58104,local:true)]){port,_ in port==58104 ? (.done,.none):(.greeting,.timeout)}
        check(t.fault==nil && t.opens==[58104] && t.path.facts["Port"]=="moved","the advertised port comes first")
        t=await connect(sweep:.init(port:58104,tried:8953,milliseconds:2900)){port,_ in port==58104 ? (.done,.none):(.greeting,.timeout)}
        check(t.fault==nil && t.opens==[49152,58104],"a silent port is tried once, then the search finds the service")
        check(FlightDriver.skipped==[] && t.routes[0].searches==[true,false] && t.routes[0].followed.last==58104,"search is bounded and followed")
        // The service was slow once. The search greets it again and it answers.
        t=await connect(sweep:.init(port:49152,tried:1)){_,n in n==1 ? (.greeting,.timeout):(.done,.none)}
        check(t.fault==nil && t.opens==[49152,49152],"a briefly silent service is still found")
        t=await connect(adverts:[.init(port:55021,local:false)]){port,_ in port==55021 ? (.dial,.refused):(.done,.none)}
        check(t.opens==[49152],"another phone's port isn't needed")

        t=await connect{_,n in n==1 ? (.dial,.timeout):(.done,.none)}
        check(t.fault==nil && t.opens.count==2,"one quick retry")
        t=await connect{_,_ in (.dial,.refused)}
        check(t.fault?.code==31 && t.fault?.trace?.contains("searched")==true && t.opens==[49152,49152],"nothing found anywhere")
        t=await connect(sweep:.init(tried:49,answeredForAll:true)){_,_ in (.greeting,.closed)}
        check(t.fault?.code==32,"something answers for the address")
        t=await connect(denied:true){_,_ in (.done,.none)}
        check(t.fault==nil,"the usual port needs no Local Network permission")

        // Recognized, then stalled. Two fresh routes, never another port.
        t=await connect{_,n in n<3 ? (.tunnel,.timeout):(.done,.none)}
        check(t.fault==nil && t.opens==[49152,49152,49152] && t.routes.count==3,"a stalled tunnel gets a new route")
        check(t.routes[0].closed==1 && t.routes[1].closed==1 && t.routes[2].starts==[49152],"old routes close first")
        t=await connect{_,_ in (.services,.timeout)}
        check(t.fault?.code==37 && t.opens.count==3,"retries are bounded")
        for (cause,code) in [(FlightCause.rejected,33),(.identity,34)] {
            t=await connect(adverts:[.init(port:55021,local:false)]){_,_ in (.verify,cause)}
            check(t.fault?.code==code && t.opens==[49152],"a definite answer is final")
        }

        t=await connect(kind:.cellular){_,_ in (.dial,.refused)}
        check(t.fault?.code==30 && t.opens==[49152],"cellular without a way to ask")
        t=await connect(kind:.cellular,leave:{$0.kind = .offline}){_,n in n<3 ? (.dial,.refused):(.done,.none)}
        check(t.fault==nil && t.opens.count==3,"works once cellular is off")
        t=await connect(kind:.cellular,leave:{_ in}){_,_ in (.dial,.refused)}
        check(t.fault?.code==30 && FlightDriver.skipped==nil,"never searches on cellular")
    }
}
