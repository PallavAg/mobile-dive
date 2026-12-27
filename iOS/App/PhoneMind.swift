import BackgroundTasks
import CoreGraphics
import Foundation
import Observation
import UIKit
#if canImport(DiveMind)
import DiveMind
#endif

/// The model on this phone: whether it is here, made ready, and loaded. It is
/// downloaded once, from the public release named in `MindFiles`.
@MainActor @Observable final class PhoneMind {
    static let shared = PhoneMind()
    enum State: Equatable {
        /// This build or this iPhone can't run it.
        case missing
        case waiting
        /// Bytes so far.
        case downloading(Int64)
        /// Since when, and which of the two halves.
        case preparing(Date, part: Int)
        case ready
        case failed(String)
    }
    private(set) var state = State.missing
    /// The last test: seconds for one step, or what went wrong.
    private(set) var tested: String?
    private(set) var testing = false
    /// Slower and more careful on every step, instead of only when stuck.
    var thinks = UserDefaults.standard.bool(forKey: "mind.thinks") {
        didSet { UserDefaults.standard.set(thinks, forKey: "mind.thinks") }
    }
    var present: Bool { state != .missing }
    /// The files are complete, whether or not iOS prepared them.
    static var here: Bool { FileManager.default.fileExists(atPath: home.appending(path: "mind/metadata.json").path) }
    /// How long it took here last time. Before that, 9 minutes was measured on
    /// an iPhone 17 Pro and 39 on an iPhone 18 Pro.
    static let usual: Double = {
        let took = UserDefaults.standard.double(forKey: "mind.took")
        if took > 60 { return took }
        #if canImport(DiveMind)
        return Mind.chip.hasPrefix("h18") || Mind.chip.hasPrefix("h17") ? 540 : 2400
        #else
        return 540
        #endif
    }()
    static var minutes: Int { max(5, Int((usual / 300).rounded(.up)) * 5) }
    /// iOS doesn't say how far it is, so this is a guess that slows down after
    /// the usual time but never stands still.
    static func reached(_ spent: Double, of usual: Double = usual) -> Double {
        let x = max(0, spent) / usual
        return x < 1 ? x * 0.6 : 1 - 0.4 * exp(-1.5 * (x - 1))
    }
    /// iOS lets it go on while other apps are open.
    fileprivate(set) var held = false

    private static let version = "sico4b-1"
    private static let slot = "mind.prepared"
    /// iOS prepares a model for one place, so it has to stay put.
    private static let home = URL.applicationSupportDirectory.appending(path: "Mind-" + version)
    /// What it was made ready for. A new iOS starts over.
    private static var stamp: String { version + " " + build }
    private static var build: String { FlightReport.system("kern.osversion") }

    private init() {
        #if canImport(DiveMind)
        // It needs about 4 GB for itself.
        guard ProcessInfo.processInfo.physicalMemory > 7_000_000_000 else { return }
        state = Self.here && UserDefaults.standard.string(forKey: Self.slot) == Self.stamp ? .ready : .waiting
        // Behind other apps iOS may end it at any time, which says nothing about the AI.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in MindLoads.end() }
        #endif
    }
    var facts: String {
        let took = UserDefaults.standard.double(forKey: "mind.took")
        let now: String = switch state {
        case .missing: "not in this build"
        case .waiting: Self.here ? "downloaded, not prepared" : "not downloaded"
        case .downloading(let bytes): "downloading, \(bytes * 100 / Int64(MindDownload.bytes))%"
        case .preparing(let since, let part): "preparing part \(part) for \(Int(-since.timeIntervalSinceNow)) s"
        case .ready: "prepared"
        case .failed(let why): "failed: \(why)"
        }
        return "Sico-GUI 4B, \(now)" + (mending.map { ", repairing for \(Int(-$0.timeIntervalSinceNow)) s" } ?? "") + (again.map { ", iOS prepares it again for \(Int(-$0.timeIntervalSinceNow)) s" } ?? "") + (took > 0 ? ", preparing took \(Int(took)) s" : "") + (tested.map { ", test: \($0)" } ?? "") + ", thinks \(thinks ? "always" : "when stuck")"
    }

    // MARK: Getting ready

    /// How far it is, from 0 to 1. The download is taken as a third of it.
    fileprivate var share: Double {
        if let again { return Self.reached(-again.timeIntervalSinceNow) }
        return switch state {
        case .downloading(let bytes): Double(bytes) / Double(MindDownload.bytes) * 0.33
        case .preparing(let since, _): 0.33 + Self.reached(-since.timeIntervalSinceNow) * 0.67
        default: 0
        }
    }
    private var work: Task<Void, Never>?
    func prepare() {
        #if canImport(DiveMind)
        guard work == nil, present else { return }
        if Self.here { state = .preparing(.now, part: 1) } else { state = .downloading(0) }
        work = Task {
            let hold = MindHold()
            hold.begin()
            UIApplication.shared.isIdleTimerDisabled = true
            defer { work = nil; UIApplication.shared.isIdleTimerDisabled = false }
            do {
                MindLog.add("preparing the files · \(FlightReport.heading(nil)) · chip \(Mind.chip) · \(MindLog.vitals())")
                try await fetch()
                let begun = Date()
                state = .preparing(begun, part: 1)
                if jam != nil || MindLoads.lost(boot: FlightPort.bootTime()) >= MindLoads.limit { await loosen() }
                MindLog.add("speech files for \(await PhoneEars.locale().identifier)")
                try await PhoneEars.install()
                let home = Self.home, build = Self.build
                for index in Mind.parts(home).indices {
                    state = .preparing(begun, part: index + 1)
                    let start = Date()
                    MindLog.add("preparing part \(index + 1) · \(MindLog.vitals())")
                    let pulse = Task {
                        while (try? await Task.sleep(for: .seconds(60))) != nil {
                            MindLog.add("still on part \(index + 1), \(Int(-start.timeIntervalSinceNow)) s · app \(MindHold.place), \(self.held ? "with" : "no") background time · \(await Self.made()) · \(MindLog.vitals())")
                        }
                    }
                    defer { pulse.cancel() }
                    try await Task.detached(priority: .userInitiated) { try await Mind.prepare(home, half: index, build: build) { MindLog.add($0) } }.value
                    MindLog.add("prepared part \(index + 1) in \(Int(-start.timeIntervalSinceNow)) s · \(MindLog.vitals())")
                }
                let took = -begun.timeIntervalSinceNow
                if took > 60 { UserDefaults.standard.set(took, forKey: "mind.took") }
                UserDefaults.standard.set(Self.stamp, forKey: Self.slot)
                state = .ready
                // The first load belongs to it. Behind other apps it waits until the owner is back: there,
                // Apple's code closed the app on an iPhone Duo with iOS 27.4, and nothing can catch that.
                if UIApplication.shared.applicationState == .active { await test() } else { MindLog.add("ready behind another app, so it loads when this one opens") }
                hold.end(true)
            } catch where Task.isCancelled {
                hold.end(false)
                MindLog.add("download stopped")
                state = .waiting
            } catch {
                hold.end(false)
                MindLog.add("preparing failed · \(error) · \(MindLog.vitals())")
                state = .failed((error as? FlightFault)?.message ?? Self.plain(error))
            }
        }
        #endif
    }
    #if canImport(DiveMind)
    /// Loads it, and leaves a mark in case the app doesn't live to see the end.
    nonisolated private static func open(_ home: URL) async throws -> Mind {
        if await UIApplication.shared.applicationState == .active { MindLoads.begin(boot: FlightPort.bootTime()) }
        defer { MindLoads.end() }
        return try await Mind(home, instructions: MindWords.manual)
    }
    /// It was prepared but didn't open. If it still doesn't, iOS has to make it again.
    private func loosen() async {
        sleep()
        if loading { _ = await mind?.result; loading = false; mind = nil }
        // The half that reads the picture was made again already, so that isn't it.
        let broken = jam?.part == 1 ? 1 : nil
        jam = nil
        let home = Self.home
        guard MindLoads.lost(boot: FlightPort.bootTime()) < MindLoads.limit else {
            MindLog.add("loading closed the app, so it is prepared again")
            MindLoads.end()
            return Mind.forget(home)
        }
        do {
            _ = try await Task.detached(priority: .userInitiated) { try await Self.open(home) }.value
            MindLog.add("it opens again")
        } catch {
            MindLog.add("still doesn’t open, so it is prepared again · \(error) · \(MindLog.vitals())")
            Mind.forget(home, only: broken)
        }
    }
    #endif
    /// What iOS has written so far. It is the only sign that it is getting on.
    private static func made() async -> String {
        await Task.detached(priority: .utility) {
            var bytes = 0, count = 0
            for folder in [URL.applicationSupportDirectory, .cachesDirectory] {
                let all = FileManager.default.enumerator(at: folder.appending(path: "coreai-cache"), includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
                while let file = all?.nextObject() as? URL {
                    count += 1
                    bytes += (try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0
                }
            }
            let free = (try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()))?[.systemFreeSize] as? Int64 ?? 0
            return String(format: "%d MB made in %d files, %.2f GB free", bytes / 1_000_000, count, Double(free) / 1e9)
        }.value
    }
    private static func plain(_ error: Error) -> String {
        let code = error as NSError
        return code.localizedDescription + " (\(code.domain) \(code.code))"
    }
    /// Downloads what is missing, then moves the whole folder to its place.
    private func fetch() async throws {
        guard !Self.here else { return }
        let half = Self.home.appendingPathExtension("part"), download = try MindDownload(half)
        let before = await download.arrived
        state = .downloading(before)
        // Room for what is still to come, and for what iOS makes from it.
        let free = try URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? 0
        let need = Int64(MindDownload.unpacked) * (Int64(MindDownload.bytes) - before) / Int64(MindDownload.bytes) + 5_000_000_000
        guard free > need else { throw FlightFault.session("Free up \((need - free) / 1_000_000_000 + 1) GB on this iPhone, then try again.") }
        let start = Date()
        MindLog.add("downloading \((Int64(MindDownload.bytes) - before) / 1_000_000) MB")
        let watch = Task {
            while !Task.isCancelled {
                let arrived = await download.arrived
                if !Task.isCancelled { state = .downloading(arrived) }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        defer { watch.cancel() }
        try await download.run()
        try? FileManager.default.removeItem(at: Self.home)
        try FileManager.default.moveItem(at: half, to: Self.home)
        MindLog.add("downloaded in \(Int(-start.timeIntervalSinceNow)) s")
    }
    /// Stops a download. What arrived stays for the next try.
    func stop() { if case .downloading = state { work?.cancel() } }
    /// Gives the storage back.
    func remove() {
        guard work == nil, !testing, !settling, state != .missing, ControlHost.live.phase == .idle else { return }
        sleep()
        #if canImport(DiveMind)
        Mind.forget(Self.home)
        #endif
        try? FileManager.default.removeItem(at: Self.home)
        UserDefaults.standard.removeObject(forKey: Self.slot)
        tested = nil
        jam = nil
        state = .waiting
        MindLog.clear()
        MindLog.add("removed")
    }

    // MARK: Asking

    struct Answer: Sendable { var text = "", note = "" }
    #if canImport(DiveMind)
    private var mind: Task<Mind, Error>?
    #endif
    /// Loaded, so an answer only takes a step.
    private(set) var awake = false
    /// Why iOS didn't open the prepared model, after several tries.
    private var jam: Jam?
    private var jammedAt = Date.distantPast
    /// Since when iOS makes the half that reads the picture again. It takes a
    /// minute or two, and nobody has to ask for it.
    private(set) var mending: Date?
    /// 84 seconds on an iPhone 18 Pro.
    static let mend = 90.0
    /// What was mended before and didn't help isn't mended again by itself.
    private static let mended = "mind.mended"
    private func mend(_ home: URL) async throws {
        #if canImport(DiveMind)
        let start = Date(), hold = UIApplication.shared.beginBackgroundTask(), build = Self.build
        mending = start
        defer { mending = nil; UIApplication.shared.endBackgroundTask(hold) }
        UserDefaults.standard.set(FlightReport.heading(nil) + Self.stamp, forKey: Self.mended)
        MindLog.add("repairing the half that reads the picture · \(MindLog.vitals())")
        do { try await Task.detached(priority: .userInitiated) { try await Mind.mend(home, half: 0, build: build) { MindLog.add($0) } }.value } catch {
            MindLog.add("repairing failed · \(error) · \(MindLog.vitals())")
            throw Jam(cause: "\(error)", part: 0)
        }
        MindLog.add("repaired in \(Int(-start.timeIntervalSinceNow)) s · \(MindLog.vitals())")
        #endif
    }
    /// Since when iOS makes the whole model ready again. It can lose what it
    /// had, needs as long as the first time, and doesn't say so: loading just
    /// takes minutes instead of seconds.
    private(set) var again: Date?
    /// Minutes until then, in fives.
    var left: Int? { again.map { max(1, Int(((Self.usual + $0.timeIntervalSinceNow) / 300).rounded(.up))) * 5 } }
    /// It works on itself, so there is nothing to test or remove.
    var settling: Bool { mending != nil || again != nil }
    private func watch() -> Task<Void, Never> {
        Task {
            var since = Date(), hold: MindHold?, minutes = 1.0
            defer { again = nil; hold?.end(awake); if hold != nil { UIApplication.shared.isIdleTimerDisabled = false } }
            while (try? await Task.sleep(for: .seconds(5))) != nil {
                if mending != nil { since = .now; continue }
                let spent = -since.timeIntervalSinceNow
                if again == nil, spent > 40 {
                    again = since
                    MindLog.add("loading takes long, so iOS prepares it again · \(MindLog.vitals())")
                    UIApplication.shared.isIdleTimerDisabled = true
                    hold = MindHold()
                    hold?.begin()
                }
                if spent > minutes * 60 {
                    minutes += 1
                    MindLog.add("still loading, \(Int(spent)) s · app \(MindHold.place), \(held ? "with" : "no") background time · \(await Self.made()) · \(MindLog.vitals())")
                }
            }
        }
    }
    /// Loads it and reads the instructions, about eight seconds.
    func wake() {
        #if canImport(DiveMind)
        wanted = true
        // It just failed several times in a row.
        if jam != nil, jammedAt.timeIntervalSinceNow > -30 { return }
        guard state == .ready || jam != nil && work == nil, mind == nil else { return }
        let lost = MindLoads.lost(boot: FlightPort.bootTime())
        if lost > 0 { MindLog.add("the app closed while it loaded the AI, \(lost) in a row") }
        guard lost < MindLoads.limit else { return failed(Jam(cause: "loading closed the app", part: nil)) }
        let home = Self.home, start = Date(), fresh = UserDefaults.standard.string(forKey: Self.mended) != FlightReport.heading(nil) + Self.stamp
        loading = true
        MindLog.add("loading · \(MindLog.vitals())")
        let build = Self.build
        mind = Task.detached(priority: .userInitiated) {
            // Loading a model that isn't prepared would take minutes without a word.
            let lacks = Mind.lacks(home, build: build)
            if !lacks.isEmpty { MindLog.add("not ready for the Neural Engine: part \(lacks.map { $0 + 1 })") }
            guard !lacks.contains(1) else { throw Unprepared() }
            var fresh = fresh
            // A repair that was cut short.
            if !lacks.isEmpty { fresh = false; try await self.mend(home) }
            for attempt in 1... {
                do {
                    let mind = try await Self.open(home)
                    MindLog.add(String(format: "loaded in %.1f s · ", -start.timeIntervalSinceNow) + MindLog.vitals())
                    return mind
                } catch {
                    MindLog.add("loading failed, try \(attempt) · \(error) · \(MindLog.vitals())")
                    let part = (error as? Mind.Stuck)?.part
                    if attempt == 2, fresh, part == 0 { try await self.mend(home); continue }
                    guard attempt < 3 else { throw Jam(cause: "\(error)", part: part) }
                    try await Task.sleep(for: .seconds(attempt))
                }
            }
            throw CancellationError()
        }
        let watch = watch()
        Task { [mind] in
            let result = await mind?.result
            watch.cancel()
            guard let result, mind == self.mind else { return }
            loading = false
            switch result {
            case .success:
                jam = nil
                state = .ready
                UserDefaults.standard.removeObject(forKey: Self.mended)
                if wanted { awake = true } else { self.mind = nil }
            case .failure(let error): failed(error)
            }
        }
        #endif
    }
    /// A load that failed isn't kept, so the next one starts from the beginning.
    private func failed(_ error: Error) {
        #if canImport(DiveMind)
        mind = nil
        awake = false
        loading = false
        if error is Unprepared { UserDefaults.standard.removeObject(forKey: Self.slot); state = .waiting }
        if let error = error as? Jam { jam = error; jammedAt = .now; state = .failed("Restart this iPhone first. If it still doesn’t open, set it up again. That can take \(Self.minutes) minutes.") }
        #endif
    }
    /// Prepared, but it didn't open.
    var jammed: Bool { jam != nil }
    /// iOS can't be stopped while it loads. A second one next to it took all the
    /// memory, so a load nobody waits for ends first and is let go then.
    private(set) var loading = false
    private var wanted = false
    func sleep() {
        #if canImport(DiveMind)
        wanted = false
        guard !loading else { return }
        mind = nil
        awake = false
        #endif
    }
    /// It can't be loaded now. A call goes on without it.
    struct Jam: LocalizedError { let cause: String, part: Int?; var errorDescription: String? { "iOS couldn’t open the AI on this iPhone." } }
    struct Unprepared: LocalizedError { var errorDescription: String? { "iOS has to prepare the AI again. Start it under Settings, Your AI." } }

    /// Reads the screen while the owner still talks. Never waits for loading.
    func look(_ picture: CGImage?) {
        #if canImport(DiveMind)
        guard let mind else { return }
        Task { if let picture { try? await mind.value.look(picture) } else { try? await mind.value.lookAway() } }
        #endif
    }
    func ask(_ picture: CGImage, _ words: String, thinking: Bool) async throws -> Answer {
        #if canImport(DiveMind)
        wake()
        guard let mind else { throw jam ?? Unprepared() }
        let start = thinking ? "" : MindTrail.start
        do {
            let answer = try await mind.value.ask(picture, words, start: start, limit: thinking ? 420 : 170)
            return Answer(text: start + answer.text, note: String(format: "picture %.2fs, first word %.2fs, all %.2fs, %d tokens in, %d out in %d runs%@", answer.look, answer.first, answer.all, answer.asked, answer.words, answer.runs, thinking ? ", thinking" : ""))
        } catch {
            if mind == self.mind, error is Unprepared || error is Jam { failed(error) }
            throw error
        }
        #else
        throw Unprepared()
        #endif
    }

    /// The one control on a list that brings the request on, how sure that is, and how likely a tap or the end of the request comes next at all.
    func choose(_ list: MindList, _ trail: String, again: Bool = false) async throws -> (pick: (row: MindList.Row, sure: Double)?, taps: Double, done: Double, note: String) {
        #if canImport(DiveMind)
        guard let mind else { throw jam ?? Unprepared() }
        let choice = try await mind.value.choose(list.words(trail, again: again), start: MindList.start, step: MindList.step, kinds: MindList.kinds, among: list.among)
        let pick = list.pick(choice.odds)
        let kinds = zip(MindList.kinds, choice.kinds).filter { $0.0 == "click" || $0.1 > 0.1 }.map { "\(Int($0.1 * 100))% \($0.0 == "click" ? "a tap" : $0.0)" }.joined(separator: ", ")
        return (pick, choice.kinds.first ?? 0, choice.kinds.dropFirst().prefix(2).reduce(0, +), String(format: "%@ of %d names, %.0f%% sure, \(kinds.replacingOccurrences(of: "%", with: "%%")), %.2fs, %d tokens in, %d runs", pick.map { "“\($0.row.name)”" } ?? "none", list.rows.count, (pick?.sure ?? 0) * 100, choice.all, choice.asked, choice.runs))
        #else
        throw Unprepared()
        #endif
    }

    /// One tap on a drawn keypad, the way a call asks for it.
    func test() async {
        guard state == .ready, !testing, let picture = RouterProbe.keypad().cgImage else { return }
        testing = true
        defer { testing = false }
        do {
            var trail = MindTrail()
            trail.begin("Tap the 6.", opened: nil, now: 0)
            _ = try await ask(picture, trail.words, thinking: false)
            // The second one is as fast as in a call.
            let start = Date(), answer = try await ask(picture, trail.words, thinking: false), spent = -start.timeIntervalSinceNow
            let move = MindStep(answer.text)?.move
            let arguments = move.flatMap { try? JSONSerialization.data(withJSONObject: $0.arguments) }.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let hit = move.map { RouterProbe.right($0.name, arguments) } == true
            tested = hit ? "Works · \(spent.formatted(.number.precision(.fractionLength(1)))) s a step" : "It missed the key"
            MindLog.add("test: \(tested ?? "") · \(answer.text.debugDescription) · \(answer.note) · \(MindLog.vitals())")
        } catch {
            tested = Self.plain(error)
            MindLog.add("test failed: \(error) · \(MindLog.vitals())")
        }
        // Nothing keeps 4 GB while no call runs.
        if ControlHost.live.phase == .idle { sleep() }
    }
}

/// Lets iOS go on preparing while its owner uses other apps, with progress and
/// a Stop button on screen.
@MainActor private final class MindHold {
    private static let identifier = (Bundle.main.bundleIdentifier ?? "") + ".mind.prepare"
    // iOS ends the app if one identifier is registered twice.
    private static var registered: Bool?
    private static weak var current: MindHold?
    private var task: BGContinuedProcessingTask?
    private var ticking: Task<Void, Never>?
    private var done = false, asked = false
    private var watchers = [NSObjectProtocol]()

    func begin() {
        if Self.registered == nil {
            Self.registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.identifier, using: .main) { task in
                MainActor.assumeIsolated {
                    guard let task = task as? BGContinuedProcessingTask, let hold = Self.current, !hold.done else { task.setTaskCompleted(success: false); return }
                    hold.attach(task)
                }
            }
        }
        guard Self.registered == true else { return }
        Self.current = self
        watch()
        submit()
    }
    private func submit() {
        asked = true
        let request = BGContinuedProcessingTaskRequest(identifier: Self.identifier, title: "Getting the AI ready", subtitle: "Download and setup, once")
        request.strategy = .queue
        DispatchQueue.global(qos: .userInitiated).async {
            BGTaskScheduler.shared.submitTaskRequest(request) { error in
                guard let error else { return }
                MindLog.add("no background time: \(error)")
                Task { @MainActor in Self.current?.asked = false }
            }
        }
    }
    private func attach(_ next: BGContinuedProcessingTask) {
        guard task == nil else { next.setTaskCompleted(success: false); return }
        task = next
        asked = false
        PhoneMind.shared.held = true
        MindLog.add("background time granted")
        // Fine steps: iOS takes the time back from a task that stops moving.
        next.progress.totalUnitCount = 1_000_000
        next.expirationHandler = {
            // Without this answer, iOS closes the app.
            next.setTaskCompleted(success: false)
            Task { @MainActor [weak self] in self?.lost(next) }
        }
        ticking = Task {
            while !Task.isCancelled, (try? await Task.sleep(for: .seconds(1))) != nil {
                next.progress.completedUnitCount = min(999_999, max(next.progress.completedUnitCount + 1, Int64(PhoneMind.shared.share * 1_000_000)))
            }
        }
    }
    /// The work goes on while the app is open, and new time can be asked for.
    private func lost(_ old: BGContinuedProcessingTask) {
        guard task === old else { return }
        ticking?.cancel()
        task = nil
        PhoneMind.shared.held = false
        MindLog.add("background time ended at \(old.progress.completedUnitCount / 10_000)% · app \(Self.place) · \(MindLog.vitals())")
        Task { try? await Task.sleep(for: .seconds(3)); again() }
    }
    private func again() {
        guard !done, !asked, task == nil, UIApplication.shared.applicationState == .active else { return }
        submit()
    }
    static var place: String { UIApplication.shared.applicationState == .background ? "behind" : "in front" }
    private func watch() {
        for name in [UIApplication.didBecomeActiveNotification, UIApplication.didEnterBackgroundNotification] {
            watchers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    MindLog.add("app \(Self.place)")
                    self?.again()
                }
            })
        }
    }
    func end(_ ok: Bool) {
        done = true
        ticking?.cancel()
        watchers.forEach(NotificationCenter.default.removeObserver)
        PhoneMind.shared.held = false
        guard let task else { BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.identifier); return }
        task.updateTitle(ok ? "The AI is ready" : "That didn’t work", subtitle: "Open Mobile Dive")
        task.progress.completedUnitCount = task.progress.totalUnitCount
        task.setTaskCompleted(success: ok)
        self.task = nil
    }
}
