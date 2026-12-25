// Apple's speech recognition in place of a paid service.
import AVFAudio
import CoreMedia
import Foundation
import Speech

/// Streaming speech recognition on this phone: words while the owner talks, and
/// a sentence most of a second after they stop. It takes the microphone of
/// the screen share and never opens one itself. Sound doesn't leave the phone.
final class RouterEars: @unchecked Sendable {
    /// `finished` stays 0 while the owner talks, so Claude is never asked, and
    /// paid, for half a sentence.
    struct Words: Sendable { let text: String; let final: Bool; let finished: Double }

    private enum Writer {
        case speech(SpeechTranscriber), dictation(DictationTranscriber)
        var module: any SpeechModule { switch self { case .speech(let it): it; case .dictation(let it): it } }

        /// iOS may have the file already, for dictation. An app still has to claim
        /// the language before it counts as installed.
        func ready() async -> Bool {
            if await AssetInventory.status(forModules: [module]) == .installed { return true }
            if let locale = (module as? any LocaleDependentSpeechModule)?.selectedLocales.first {
                _ = try? await AssetInventory.reserve(locale: locale)
            }
            return await AssetInventory.status(forModules: [module]) == .installed
        }
        /// The owner's first language that Apple can write down, or English.
        static func pick() async -> Self? {
            for language in Locale.preferredLanguages + ["en-US"] {
                let wanted = Locale(identifier: language)
                if SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) {
                    return .speech(SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [.audioTimeRange]))
                }
                if let locale = await DictationTranscriber.supportedLocale(equivalentTo: wanted) {
                    return .dictation(DictationTranscriber(locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
                                                           reportingOptions: [.volatileResults, .frequentFinalization], attributeOptions: [.audioTimeRange]))
                }
            }
            return nil
        }
    }

    struct Stopped: Error {}
    private let lock = NSLock()
    private var line = EarsLine()
    private var closed = false
    private var analyzer: SpeechAnalyzer?
    private var converter: AnalyzerInputConverter?
    private var reader: Task<Void, Never>?
    private let sound = AsyncStream.makeStream(of: AnalyzerInput.self)
    private let words = AsyncThrowingStream<Words, Error>.makeStream()
    private let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
    private(set) var mayRetry = true

    private static let state = NSLock()
    nonisolated(unsafe) private static var problem: String?
    nonisolated(unsafe) private static var preparing = false
    private static let waiting = "iOS is still downloading the file it needs to understand you."
    /// Why a call can't hear its owner yet, as far as is known.
    static var trouble: String? { state.withLock { problem } }
    private static func note(_ words: String?) { state.withLock { problem = words } }

    /// Apple's language file, downloaded once by iOS. Safe to call at any time.
    static func prepare() async {
        guard state.withLock({ if preparing { return false }; preparing = true; return true }) else { return }
        defer { state.withLock { preparing = false } }
        guard let writer = await Writer.pick() else { note("This iPhone can’t recognize speech on its own."); return }
        if await writer.ready() { note(nil); return }
        note(waiting)
        do {
            try await AssetInventory.assetInstallationRequest(supporting: [writer.module])?.downloadAndInstall()
            note(await writer.ready() ? nil : "iOS didn’t install the file it needs to understand you.")
        } catch { note("iOS couldn’t download the file it needs to understand you. Check your connection and free space.") }
    }

    func open() async throws {
        guard let writer = await Writer.pick() else {
            mayRetry = false
            throw FlightFault.speech("This iPhone can’t recognize speech on its own.")
        }
        guard await writer.ready() else {
            mayRetry = false
            Task.detached { await Self.prepare() }
            throw FlightFault.speech(Self.trouble ?? Self.waiting)
        }
        let analyzer = SpeechAnalyzer(modules: [writer.module], options: .init(priority: .userInitiated, modelRetention: .lingering))
        let converter = try await AnalyzerInputConverter.converter(compatibleWith: [writer.module])
        try await analyzer.prepareToAnalyze(in: await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [writer.module], considering: format))
        try await analyzer.start(inputSequence: sound.stream)
        // The call may have ended while the recognizer was loading.
        guard lock.withLock({
            if closed { return false }
            self.analyzer = analyzer
            self.converter = converter
            return true
        }), !Task.isCancelled else {
            await analyzer.cancelAndFinishNow()
            throw CancellationError()
        }
        reader = Task { [weak self] in
            do {
                switch writer {
                case .speech(let it): for try await part in it.results { self?.wrote(part.text, part.isFinal, part.range, part.resultsFinalizationTime) }
                case .dictation(let it): for try await part in it.results { self?.wrote(part.text, part.isFinal, part.range, part.resultsFinalizationTime) }
                }
                throw Stopped()
            } catch {
                // The recognizer reports its own end as a cancellation, which would look like ours.
                self?.words.continuation.finish(throwing: error is CancellationError ? Stopped() : error)
            }
        }
    }

    /// 16 kHz mono Int16, from the thread that brings the microphone.
    func send(_ data: Data) {
        let count = data.count / 2
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)), let room = buffer.int16ChannelData else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        data.copyBytes(to: UnsafeMutableRawBufferPointer(start: room[0], count: count * 2))
        var peak: Int32 = 0
        for index in 0..<count { peak = max(peak, abs(Int32(room[0][index]))) }
        let until: Double? = lock.withLock {
            guard analyzer != nil, let inputs = try? converter?.convert(buffer, at: nil) else { return nil }
            inputs.forEach { sound.continuation.yield($0) }
            return line.heard(loud: peak > 900, seconds: Double(count) / 16_000)
        }
        if let until { Task { await finish(until) } }
    }
    private func wrote(_ text: AttributedString, _ final: Bool, _ range: CMTimeRange, _ settled: CMTime) {
        let parts = text.runs.map { run in
            EarsLine.Part(text: String(text[run.range].characters), start: run.audioTimeRange?.start.seconds)
        }
        let heard = lock.withLock {
            line.wrote(parts, final: final, start: range.start.seconds, end: range.end.seconds, settled: settled.seconds)
            return line.text
        }
        words.continuation.yield(Words(text: heard, final: false, finished: 0))
    }
    /// The recognizer gets a moment to write down the last words.
    private func finish(_ until: Double) async {
        guard let analyzer = lock.withLock({ analyzer }) else { return }
        let settled = AsyncFlag()
        Task {
            try? await analyzer.finalize(through: CMTime(seconds: until, preferredTimescale: 16_000))
            // Its results still have to be read.
            try? await Task.sleep(for: .milliseconds(60))
            settled.raise()
        }
        for _ in 0..<70 where !settled.up && !lock.withLock({ line.ready }) { try? await Task.sleep(for: .milliseconds(10)) }
        let text = lock.withLock { line.take() }
        if !text.isEmpty { words.continuation.yield(Words(text: text, final: true, finished: 1)) }
    }
    private final class AsyncFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var raised = false
        var up: Bool { lock.withLock { raised } }
        func raise() { lock.withLock { raised = true } }
    }
    /// Nil when it was closed on purpose.
    func next() async throws -> Words? {
        for try await heard in words.stream { return heard }
        return nil
    }
    func close() {
        let analyzer = lock.withLock { defer { self.analyzer = nil; converter = nil; closed = true }; return self.analyzer }
        sound.continuation.finish()
        words.continuation.finish()
        reader?.cancel()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }
}
