import Foundation
import MetricKit
import UIKit

/// What the AI on this phone heard, chose and did, line by line, so its owner
/// can copy it all at once. Written straight to a file, so it survives a crash.
/// Only used with that AI. No pictures, no accounts, no pairing data.
enum MindLog {
    private static let queue = DispatchQueue(label: "mind-log")
    private static let file = URL.applicationSupportDirectory.appending(path: "on-this-iphone.log")
    nonisolated(unsafe) private static var handle: FileHandle?
    private static let clock: DateFormatter = {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "MM-dd HH:mm:ss.SSS"
        return clock
    }()
    private static let open = "call started", shut = "call ended", opened = "app opened"
    /// Only what the build `heading` did, once it made a call. What older ones
    /// did filled the whole report.
    static func recent(_ log: String, _ heading: String) -> String {
        let lines = log.split(separator: "\n", omittingEmptySubsequences: false)
        func names(_ line: Substring) -> Bool { line.contains("=== \(open) ·") || line.contains("=== \(opened) ·") }
        let old = lines.lastIndex { names($0) && !$0.contains(heading) }.map { $0 + 1 } ?? 0
        guard lines[old...].contains(where: { $0.contains("=== \(open) ·") && $0.contains(heading) }), let first = lines[old...].firstIndex(where: names),
              let end = lines[..<first].lastIndex(where: { $0.contains("=== \(shut)") }) else { return log }
        return "(Older builds left out: \(end + 1) lines.)\n" + lines[(end + 1)...].joined(separator: "\n")
    }

    static func add(_ words: String) {
        let at = Date()
        queue.async {
            let line = clock.string(from: at) + "  " + words.replacingOccurrences(of: "\n", with: "\n                    ") + "\n"
            if handle == nil {
                try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
                if !FileManager.default.fileExists(atPath: file.path) {
                    FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
                }
                trim()
                handle = try? opening()
                _ = try? handle?.seekToEnd()
            }
            try? handle?.write(contentsOf: Data(line.utf8))
        }
    }
    /// Kept out of every backup, or not written at all. Locked, only a log that
    /// is open already goes on. Also covers one from an older build.
    private static func opening() throws -> FileHandle {
        var place = file, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try place.setResourceValues(values)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: file.path)
        return try FileHandle(forWritingTo: file)
    }
    /// Goes with the AI it is about.
    static func clear() {
        queue.sync {
            try? handle?.close()
            handle = nil
            try? FileManager.default.removeItem(at: file)
        }
    }
    private static func trim() {
        guard let data = try? Data(contentsOf: file), data.count > 600_000 else { return }
        let kept = data.suffix(300_000)
        try? Data(kept[(kept.firstIndex(of: 10).map { $0 + 1 } ?? kept.startIndex)...]).write(to: file, options: [.completeFileProtectionUnlessOpen])
    }
    /// An answer of the model without its frame, so that a whole call fits into one report.
    static func brief(_ answer: String) -> String {
        var text = answer
        for (mark, sign) in ["<think>": "", "</think>": " ", "<summary>": "“", "</summary>": "” ", "<tool_call>": "", "</tool_call>": ""] { text = text.replacingOccurrences(of: mark, with: sign) }
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static func began(_ words: String) { add("=== \(open) · \(words)") }
    static func ended(_ words: String) { add("=== \(shut) · \(words)") }
    /// At launch: a call without an end means iOS or a crash closed the app.
    static func woke() {
        defer { add("=== \(opened) · \(FlightReport.heading(nil)) · \(vitals())") }
        let lines = read().split(separator: "\n")
        guard let last = lines.last(where: { $0.contains("=== ") && !$0.contains(opened) || $0.contains("preparing part") || $0.contains("prepared part") }) else { return }
        if last.contains(open) { ended("NOT CLOSED: the app stopped during a call (crash, out of memory or closed by hand)") }
        else if last.contains("preparing part") { add("=== the app stopped while preparing") }
    }
    static func read() -> String { queue.sync { (try? String(decoding: Data(contentsOf: file), as: UTF8.self)) ?? "" } }
    static var empty: Bool { ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? Int ?? 0) == 0 }

    /// How the phone is doing, on one line.
    static func vitals() -> String {
        let heat = switch ProcessInfo.processInfo.thermalState {
        case .nominal: "cool"
        case .fair: "warm"
        case .serious: "hot"
        case .critical: "too hot"
        @unknown default: "?"
        }
        return String(format: "%.2f GB used, %.2f GB left, %@%@", used(), Double(os_proc_available_memory()) / 1e9, heat, ProcessInfo.processInfo.isLowPowerModeEnabled ? ", low power" : "")
    }
    static func used() -> Double {
        var info = task_vm_info_data_t(), size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let read = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) }
        }
        return read == KERN_SUCCESS ? Double(info.phys_footprint) / 1e9 : 0
    }
}

/// Everything about one phone and its calls in one text to paste.
@MainActor enum MindReport {
    /// About as much as fits in a message to paste.
    static let room = 60_000

    static func text(_ fault: FlightFault? = nil, connection: String = "") -> String {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let disk = try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        let state = UIDevice.current.batteryState, battery = Int((UIDevice.current.batteryLevel * 100).rounded())
        var head = [
            "MOBILE DIVE DEBUG REPORT",
            FlightReport.heading(fault), FlightReport.device,
            "Made: \(Date().formatted(.iso8601))",
            "AI: \(Brain.chosen.title). \(PhoneMind.shared.facts)",
            "Now: \(MindLog.vitals()), battery \(battery)% \(state == .charging || state == .full ? "charging" : "not charging"), \((disk ?? 0) / 1_000_000_000) GB free storage, \(ProcessInfo.processInfo.physicalMemory / 1_000_000_000) GB memory in all",
            "Speech: \(Locale.current.identifier), keyboard \(TypingLayout.current.id), speaks replies \(SpeechChoice.aloud ? "yes" : "no")",
        ]
        if let fault {
            head.append("Failure: \(fault.message)")
            if let trace = fault.trace { head.append("Cause: \(trace)") }
        }
        var parts = [head.joined(separator: "\n")]
        parts.append("LAST CONNECTION\n" + (connection.isEmpty ? link() : connection))
        if let counts = try? String(decoding: Data(contentsOf: .documentsDirectory.appending(path: "flight-live.json")), as: UTF8.self) { parts.append("LAST CALL IN NUMBERS\n" + counts) }
        parts.append("CRASHES iOS REPORTED\n" + (CrashNotes.shared.text.isEmpty ? "None." : CrashNotes.shared.text))
        let top = parts.joined(separator: "\n\n")
        let log = MindLog.recent(MindLog.read(), FlightReport.heading(nil)), left = max(room - top.count, 10_000)
        let short = log.count > left
        return top + "\n\nLOG, OLDEST FIRST" + (short ? " (only the end of it)" : "") + "\n" + (log.isEmpty ? "Nothing yet." : short ? String(log.suffix(left).drop { $0 != "\n" }.dropFirst()) : log)
    }
    /// The setup steps of the last call, also after the app was closed.
    private static func link() -> String {
        struct Row: Decodable { let stage: String, path: String, ms: Int; var note: String? }
        guard let data = try? Data(contentsOf: .documentsDirectory.appending(path: "flight-link.json")), let rows = try? JSONDecoder().decode([Row].self, from: data) else { return "None yet." }
        return rows.map { String(format: "%6.1fs  ", Double($0.ms) / 1000) + $0.stage + " " + $0.path + ($0.note.map { " · " + $0 } ?? "") }.joined(separator: "\n")
    }
}

/// iOS hands over a crash the next time the app opens. Kept as a few lines.
final class CrashNotes: NSObject, MXMetricManagerSubscriber, @unchecked Sendable {
    static let shared = CrashNotes()
    private static let slot = "crash-notes"
    var text: String { UserDefaults.standard.string(forKey: Self.slot) ?? "" }
    func listen() { MXMetricManager.shared.add(self) }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        var lines = [String]()
        for payload in payloads {
            for crash in payload.crashDiagnostics ?? [] {
                lines.append("crash in build \(crash.metaData.applicationBuildVersion) until \(payload.timeStampEnd.formatted(.iso8601)): signal \(crash.signal ?? 0), exception \(crash.exceptionType ?? 0) \(crash.exceptionCode ?? 0). \(crash.terminationReason ?? "") \(crash.exceptionReason?.composedMessage ?? "") \(crash.virtualMemoryRegionInfo ?? "")")
                lines += Self.frames(crash.callStackTree)
            }
            for hang in payload.hangDiagnostics ?? [] { lines.append("hang of \(hang.hangDuration) in build \(hang.metaData.applicationBuildVersion)") }
            for cpu in payload.cpuExceptionDiagnostics ?? [] { lines.append("too much processor time: \(cpu.totalCPUTime) in \(cpu.totalSampledTime)") }
        }
        keep(lines)
    }
    func didReceive(_ payloads: [MXMetricPayload]) {
        keep(payloads.compactMap { payload in
            guard let exits = payload.applicationExitMetrics else { return nil }
            let back = exits.backgroundExitData, front = exits.foregroundExitData
            let counts = [("memory limit", back.cumulativeMemoryResourceLimitExitCount + front.cumulativeMemoryResourceLimitExitCount), ("memory pressure", back.cumulativeMemoryPressureExitCount),
                          ("bad access", back.cumulativeBadAccessExitCount + front.cumulativeBadAccessExitCount), ("abnormal", back.cumulativeAbnormalExitCount + front.cumulativeAbnormalExitCount),
                          ("watchdog", back.cumulativeAppWatchdogExitCount + front.cumulativeAppWatchdogExitCount), ("processor limit", back.cumulativeCPUResourceLimitExitCount),
                          ("task timeout", back.cumulativeBackgroundTaskAssertionTimeoutExitCount)].filter { $0.1 > 0 }
            return counts.isEmpty ? nil : "day until \(payload.timeStampEnd.formatted(.iso8601)): closed for " + counts.map { "\($0.0) ×\($0.1)" }.joined(separator: ", ")
        })
    }
    private func keep(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        let all = (text.split(separator: "\n").map(String.init) + lines).suffix(80)
        UserDefaults.standard.set(all.joined(separator: "\n"), forKey: Self.slot)
    }
    /// The thread that crashed: which binary and where in it.
    private static func frames(_ tree: MXCallStackTree) -> [String] {
        guard let all = (try? JSONSerialization.jsonObject(with: tree.jsonRepresentation())) as? [String: Any], let stacks = all["callStacks"] as? [[String: Any]],
              let stack = stacks.first(where: { $0["threadAttributed"] as? Bool == true }) ?? stacks.first else { return [] }
        var found = [String](), next = (stack["callStackRootFrames"] as? [[String: Any]])?.first
        while let frame = next, found.count < 18 {
            found.append("   \(frame["binaryName"] ?? "?") + \(frame["offsetIntoBinaryTextSegment"] ?? "?")")
            next = (frame["subFrames"] as? [[String: Any]])?.first
        }
        return found
    }
}
