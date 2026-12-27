import CoreAI
import CoreAILanguageModels
import CoreAIShared
import CoreGraphics
import Foundation
import Tokenizers

/// A screen model that runs on this phone's Neural Engine: one half reads the
/// picture, the other picks the next step. One request at a time.
public actor Mind {
    /// What the model files hold. Its picture has to begin at one exact place,
    /// because the positions after it are built into the model.
    enum Shape {
        static let width = 576, height = 1280, rows = 40, columns = 18
        static let pictureAt = 1169, opening = 1152, length = 4096
        static let pad: Int32 = 248_056, newline: Int32 = 198, called: Int32 = 248_059
        static let ends: Set<Int32> = [248_044, 248_046]
    }
    public struct Answer: Sendable {
        public var text: String
        /// Tokens in and out, and seconds until the picture was read, until the first word and in all.
        public var asked = 0, words = 0
        /// How often the model ran for them.
        public var runs = 0
        public var look = 0.0, first = 0.0, all = 0.0
    }
    public struct Trouble: LocalizedError {
        let words: String
        public var errorDescription: String? { words }
    }
    /// Loading ended, and at which part. iOS often gives no reason of its own.
    public struct Stuck: LocalizedError, CustomStringConvertible {
        public let place: String, cause: Error
        /// Which of the two halves it was.
        public var part: Int? { ["eye": 0, "first picture": 0, "mind": 1, "first word": 1][place] }
        public var description: String { "\(place): \(String(reflecting: cause)) · \((cause as NSError).domain) \((cause as NSError).code) \((cause as NSError).userInfo)" }
        public var errorDescription: String? { "iOS couldn’t open the AI (\(place))." }
    }
    private static func at<T>(_ place: String, _ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let error where error is CancellationError || error is Stuck { throw error } catch { throw Stuck(place: place, cause: error) }
    }
    /// Where the two halves are inside the model's folder.
    public static func parts(_ folder: URL) -> [URL] {
        [folder.appending(path: "eye.aimodel"), folder.appending(path: "mind/sico4b_pic.aimodel")]
    }

    private let eye: AIModel, engine: StaticShapeEngine, words: any Tokenizer
    private let system: [Int32]
    private var last: Task<Void, Never>?
    /// What the model sees when it is asked about words alone.
    private var blank: NDArray?
    /// The last picture and what the model saw on it.
    private var seen: (image: CGImage, features: NDArray)?
    private var looking: (image: CGImage, halt: Halt)?
    private var guesses: Guesses

    // MARK: Getting ready

    private static let options = SpecializationOptions(preferredComputeUnitKind: .neuralEngine)
    /// The halves iOS has to make ready: gone, or made for another chip than the Neural Engine.
    public static func lacks(_ folder: URL, build: String) -> [Int] {
        let astray = astray(build)
        return parts(folder).enumerated().filter { astray.contains($0.offset) || (try? AIModelCache.default.model(for: $0.element, options: options)) == nil }.map(\.offset)
    }
    private static func astray(_ build: String) -> Set<Int> {
        // The half that reads the picture has one function, called main.
        Set(Placement.packages(build: build).flatMap(Placement.missing).map { $0.hasPrefix("main") ? 0 : 1 })
    }
    /// iOS turns the files into code for this chip once. It takes minutes, and iOS keeps
    /// the result until its next update. Its compiler can fail for a moment, so it is asked again.
    public static func prepare(_ folder: URL, half: Int, build: String, note: @Sendable (String) -> Void) async throws {
        for attempt in 1... {
            try Task.checkCancellation()
            guard lacks(folder, build: build).contains(half) else { return }
            if attempt > 1 || astray(build).contains(half) {
                note("part \(half + 1) isn’t made for the Neural Engine, try \(attempt)")
                forget(folder, only: half)
                guard attempt < 4 else { throw Astray() }
                try await Task.sleep(for: .seconds(attempt * 5))
            }
            _ = try await AIModel.specialize(contentsOf: parts(folder)[half], options: options, cache: .default, cachePolicy: .persistent)
        }
    }
    /// iOS made it ready for another chip each time.
    public struct Astray: LocalizedError { public var errorDescription: String? { "iOS couldn’t prepare the AI for the Neural Engine. Restart this iPhone, then try again." } }

    /// The name iOS gives this phone's chip, like h18p.
    public static var chip: String { AIModel.deviceArchitectureName }
    /// Deletes what iOS made from the files, or from one half of them.
    public static func forget(_ folder: URL, only half: Int? = nil) {
        for (index, part) in parts(folder).enumerated() where half == nil || index == half { try? AIModelCache.default.deleteEntries(for: part) }
    }
    /// After an update of the app, what iOS made can be out of date. It is still
    /// there but never opens, until it is deleted and made again.
    public static func mend(_ folder: URL, half: Int, build: String, note: @Sendable (String) -> Void) async throws {
        forget(folder, only: half)
        try await prepare(folder, half: half, build: build, note: note)
    }

    /// Loads both halves and reads the instructions once, so no request has to.
    public init(_ folder: URL, instructions: String) async throws {
        let parts = Self.parts(folder)
        words = try await Self.at("words") { try await AutoTokenizer.from(modelFolder: folder.appending(path: "mind/tokenizer")) }
        // The picture's place is fixed, so shorter instructions get empty lines.
        let head = words.encode(text: "<|im_start|>system\n" + instructions, addSpecialTokens: false).map(Int32.init)
        let tail = words.encode(text: "<|im_end|>\n<|im_start|>user\n<|vision_start|>", addSpecialTokens: false).map(Int32.init)
        let room = Shape.pictureAt - head.count - tail.count
        guard room >= 0 else { throw Trouble(words: "The instructions are \(-room) tokens too long.") }
        system = head + Array(repeating: Shape.newline, count: room) + tail
        eye = try await Self.at("eye") { try await AIModel(contentsOf: parts[0], options: Self.options) }
        StaticShapeEngine.opening = Shape.opening
        guard let engine = try await Self.at("mind", { try await EngineFactory.createEngine(bundle: LanguageModelBundle(at: folder.appending(path: "mind"))) }) as? StaticShapeEngine else {
            throw Trouble(words: "The model files don’t fit this version.")
        }
        self.engine = engine
        guesses = Guesses(words)
        let blank = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage()
        if let blank {
            self.blank = try await Self.at("first picture") { try await features(blank) }
            _ = try await Self.at("first word") { try await weigh("Wait.", start: "", step: "Now", among: ["Yes", "No"], halt: Halt()) }
        }
    }

    // MARK: Asking

    /// `request` is what follows the picture. `start` is put in the model's mouth.
    /// Cancelling ends it after the block of tokens it is working on.
    public func ask(_ picture: CGImage, _ request: String, start: String, limit: Int) async throws -> Answer {
        if let looking, looking.image !== picture { looking.halt.pull() }
        let halt = Halt(), task = line(picture, request, start: start, limit: limit, halt: halt)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { halt.pull() }
    }
    /// Reads a picture before anything is asked about it. That is half of the
    /// time of a step, and the owner is still talking.
    public func look(_ picture: CGImage) {
        if let looking, looking.image !== picture { looking.halt.pull() }
        let halt = Halt()
        looking = (picture, halt)
        _ = line(picture, "", start: "", limit: 0, halt: halt)
    }
    /// Nobody will ask about it.
    public func lookAway() { looking?.halt.pull(); looking = nil }
    private func line(_ picture: CGImage, _ request: String, start: String, limit: Int, halt: Halt) -> Task<Answer, Error> {
        inLine(halt) { try await self.run(picture, request, start: start, limit: limit, halt: halt) }
    }
    private func inLine<T: Sendable>(_ halt: Halt, _ work: @escaping @Sendable () async throws -> T) -> Task<T, Error> {
        let before = last
        let task = Task {
            await before?.value
            guard !halt.on else { throw CancellationError() }
            return try await work()
        }
        last = Task { _ = await task.result }
        return task
    }

    // MARK: Choosing from a list

    public struct Choice: Sendable {
        /// How likely each one is, from 0 to 1.
        public var odds: [Double]
        /// How likely each kind of step was.
        public var kinds = [Double]()
        public var asked = 0, runs = 0, all = 0.0
    }
    /// Which of `among` the model would write after `start`, if it could write nothing else. `step` comes before them. It gets no picture, only
    /// `request`, so this takes a few runs where a step from a picture takes twenty. A picture it has read stays read.
    /// `kinds` are other words that could stand where `step` does.
    public func choose(_ request: String, start: String, step: String, kinds: [String], among: [String]) async throws -> Choice {
        looking?.halt.pull()
        let halt = Halt(), task = inLine(halt) { try await self.weigh(request, start: start, step: step, kinds: kinds, among: among, halt: halt) }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { halt.pull() }
    }
    private func weigh(_ request: String, start: String, step: String, kinds: [String] = [], among: [String], halt: Halt) async throws -> Choice {
        let clock = ContinuousClock(), begun = clock.now
        guard let blank else { throw Trouble(words: "The AI isn’t ready.") }
        let tokens = prompt(request, start: start + step), spot = prompt(request, start: start).count, names = among.map { words.encode(text: Marks.broken($0), addSpecialTokens: false).map(Int32.init) }
        guard spot < tokens.count, tokens.count + (names.map(\.count).max() ?? 0) < Shape.length else { throw Trouble(words: "The list is too long: \(tokens.count) tokens.") }
        StaticShapeEngine.halted = { halt.on }
        if !engine.hasOpening { try await engine.reset(to: 0) }
        let (odds, first, runs) = try await engine.odds(picture: blank, rows: Shape.rows, columns: Shape.columns, placeholder: Shape.pad, tokens: tokens, spot: spot,
                                                         kinds: kinds.compactMap { words.encode(text: $0, addSpecialTokens: false).first.map(Int32.init) }, among: names)
        return Choice(odds: odds, kinds: first, asked: tokens.count, runs: runs, all: (clock.now - begun) / .seconds(1))
    }
    private func prompt(_ request: String, start: String) -> [Int32] {
        let plain = Marks.broken(request)
        return system + Array(repeating: Shape.pad, count: Shape.rows * Shape.columns)
            + words.encode(text: "<|vision_end|>" + plain + "<|im_end|>\n<|im_start|>assistant\n<think>\n" + start, addSpecialTokens: false).map(Int32.init)
    }

    private func run(_ picture: CGImage, _ request: String, start: String = "", limit: Int, halt: Halt) async throws -> Answer {
        let clock = ContinuousClock(), begun = clock.now
        func spent() -> Double { (clock.now - begun) / .seconds(1) }
        let tokens = prompt(request, start: start)
        guard tokens.count + limit < Shape.length else { throw Trouble(words: "The request is too long: \(tokens.count) tokens.") }
        let same = seen?.image === picture
        if !same { seen = nil; seen = (picture, try await features(picture)) }
        guard let seen else { throw CancellationError() }
        var answer = Answer(text: "", asked: tokens.count)
        answer.look = spent()
        guard !halt.on else { throw CancellationError() }
        StaticShapeEngine.halted = { halt.on }
        if !engine.hasOpening { try await engine.reset(to: 0) }
        guesses.hear(Array(tokens[(Shape.pictureAt + Shape.rows * Shape.columns)...]))
        var out = [Int32]()
        answer.runs = try await engine.write(picture: seen.features, same: same, rows: Shape.rows, columns: Shape.columns, placeholder: Shape.pad, tokens: tokens, limit: limit,
                                             guess: { guesses.next($0) }) { next in
            if out.isEmpty { answer.first = spent() }
            if Shape.ends.contains(next) { return false }
            out.append(next)
            // The step is complete here. What could follow is only the end mark.
            return next != Shape.called
        }
        guesses.learn(out)
        answer.words = out.count
        answer.text = words.decode(tokens: out.map(Int.init), skipSpecialTokens: false)
        answer.all = spent()
        return answer
    }

    private func features(_ picture: CGImage) async throws -> NDArray {
        guard let look = try eye.loadFunction(named: "main"), case .ndArray(let input) = look.descriptor.inputDescriptor(of: "pixel_values"),
              case .ndArray(let output) = look.descriptor.outputDescriptor(of: "image_features") else { throw Trouble(words: "The picture reader doesn’t fit this version.") }
        guard let pixels = Self.pixels(picture) else { throw Trouble(words: "The picture couldn’t be read.") }
        var x = NDArray(descriptor: input)
        fillNDArray(&x, as: Float16.self, with: pixels)
        var y = NDArray(descriptor: output)
        var views = InferenceFunction.MutableViews()
        views.insert(&y, for: "image_features")
        _ = try await look.run(inputs: ["pixel_values": x], outputViews: consume views)
        return y
    }

    /// The whole screen, stretched to what the model was built for: red, green
    /// and blue one after the other, from 0 to 1.
    static func pixels(_ image: CGImage) -> [Float16]? {
        let count = Shape.width * Shape.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Shape.width, height: Shape.height, bitsPerComponent: 8, bytesPerRow: Shape.width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: Shape.width, height: Shape.height))
        guard let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let shade = (0...255).map { Float16($0) / 255 }
        return [Float16](unsafeUninitializedCapacity: 3 * count) { buffer, filled in
            shade.withUnsafeBufferPointer { shade in
                for i in 0..<count {
                    buffer[i] = shade[Int(bytes[4 * i])]
                    buffer[count + i] = shade[Int(bytes[4 * i + 1])]
                    buffer[2 * count + i] = shade[Int(bytes[4 * i + 2])]
                }
            }
            filled = 3 * count
        }
    }

    /// For checks: the numbers a request turns into, without the picture's own.
    func tokens(_ request: String, start: String) -> [Int32] {
        system + words.encode(text: "<|vision_end|>" + request + "<|im_end|>\n<|im_start|>assistant\n<think>\n" + start, addSpecialTokens: false).map(Int32.init)
    }
}

/// What the model probably writes next. Every step has the same frame, and its
/// sentence often repeats the request or the step before. The model checks a
/// guess for free, so a wrong one costs nothing and changes nothing.
struct Guesses {
    private let frame: [[Int32]]
    private var asked = [Int32](), past = [[Int32]]()
    init(_ words: any Tokenizer) {
        func click(_ kind: String) -> String { ".</summary>\n<tool_call>{\"action_type\":\"\(kind)\",\"coordinate\":[" }
        frame = [click("click"), "<summary>Tap the", "0]}</tool_call>", ".</summary>\n<tool_call>{\"action_type\":\"input_text\",\"text\":\"", ".</summary>\n<tool_call>{\"action_type\":\"open_app\",\"app_name\":\"",
                 ".</summary>\n<tool_call>{\"action_type\":\"scroll\",\"direction\":\"down\"}</tool_call>", ".</summary>\n<tool_call>{\"action_type\":\"status\",\"goal_status\":\"complete\"}</tool_call>",
                 ".</summary>\n<tool_call>{\"action_type\":\"answer\",\"text\":\"", ".\"}</tool_call>"].map { words.encode(text: $0, addSpecialTokens: false).map(Int32.init) }
    }
    mutating func hear(_ request: [Int32]) { asked = request }
    mutating func learn(_ answer: [Int32]) {
        guard answer.count > 4 else { return }
        past.append(answer)
        if past.count > 6 { past.removeFirst() }
    }
    /// Follows the longest piece of text that ends the same way.
    func next(_ out: [Int32]) -> [Int32] {
        var best = (length: 0, tokens: [Int32]())
        for text in past.reversed() + frame + [asked] {
            for end in text.indices.reversed() where text[end] == out.last && end + 1 < text.count {
                var length = 1
                while length < 6, length < out.count, length <= end, text[end - length] == out[out.count - 1 - length] { length += 1 }
                if length > best.length { best = (length, Array(text[(end + 1)...].prefix(14))) }
            }
        }
        return best.tokens
    }
}

/// Set from any thread, read between blocks of tokens.
final class Halt: @unchecked Sendable {
    private let lock = NSLock()
    private var pulled = false
    var on: Bool { lock.withLock { pulled } }
    func pull() { lock.withLock { pulled = true } }
}
