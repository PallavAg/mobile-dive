import CoreGraphics
import Foundation
import Vision

/// The words on a picture of the screen, where they are, and which of them
/// belong to a switch. Apple's text recognition reads a whole screen in about
/// 0.2 seconds, so a control named by its owner needs no model at all.
struct ScreenRead: Sendable {
    struct Item: Sendable, Equatable {
        var text: String
        /// From 0 to 1, from the top left corner.
        var box: CGRect
        /// The switch in the same row: whether it is on, and where it is.
        var on: Bool?
        var knob = CGPoint.zero
        var spot: CGPoint { CGPoint(x: min(box.midX, 0.999), y: min(box.midY, 0.999)) }
    }
    var items = [Item]()
    /// The keyboard is open, so a text field is waiting. Its keys aren't items.
    var typing = false

    static func of(_ image: CGImage) async throws -> Self {
        var ask = RecognizeTextRequest()
        ask.recognitionLevel = .accurate
        // It would turn names into words.
        ask.usesLanguageCorrection = false
        ask.minimumTextHeightFraction = 0.006
        // Left to guess, it reads small print as Cyrillic.
        let known = ask.supportedRecognitionLanguages
        let own = Locale.preferredLanguages.map(Locale.Language.init).compactMap { want in known.first { $0.languageCode == want.languageCode && ($0.script == want.script || $0.languageCode != .chinese) } }
        ask.recognitionLanguages = own + (own.contains { $0.languageCode == .english } ? [] : [Locale.Language(identifier: "en-US")])
        let found = try await ask.perform(on: image).compactMap { line -> Item? in
            guard let best = line.topCandidates(1).first, best.confidence > 0.25 else { return nil }
            let box = line.boundingBox.cgRect
            return Item(text: best.string.trimmingCharacters(in: .whitespaces), box: CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height))
        }
        return Self(found, Shades(image))
    }
    init(_ found: [Item], _ shades: Shades?) {
        // Reading order: rows from the top, each from the left.
        // The top line is iOS's own: the time, the battery and the app before.
        items = found.filter { $0.box.midY > 0.052 }.sorted { abs($0.box.midY - $1.box.midY) > 0.012 ? $0.box.midY < $1.box.midY : $0.box.minX < $1.box.minX }
        // Rows of single letters in the lower half are keys.
        let keys = items.filter { $0.box.midY > 0.5 && Self.keyed($0.text) }
        if keys.count(where: { $0.text.count { $0.isLetter } > 3 }) > 1 || keys.count > 14, let top = keys.map(\.box.minY).min() {
            typing = true
            items.removeAll { $0.box.midY > top - 0.004 }
        }
        guard let shades else { return }
        for index in items.indices where items[index].box.minX < 0.6 {
            let row = items[index].box.midY
            guard !items.contains(where: { abs($0.box.midY - row) < 0.012 && $0.box.minX > 0.7 }), let found = shades.flip(at: row) else { continue }
            items[index].on = found.on
            items[index].knob = CGPoint(x: found.x, y: row)
        }
    }
    private static func keyed(_ text: String) -> Bool {
        let parts = text.split(separator: " ")
        return !parts.isEmpty && parts.allSatisfy { $0.count == 1 && $0.first?.isLetter == true }
    }

    /// The one thing with this name, or nil if there is none or more than one.
    func named(_ name: String) -> Item? {
        let want = Self.bare(name)
        guard !want.isEmpty else { return nil }
        let same = items.filter { Self.bare($0.text) == want }
        if same.count == 1 { return same[0] }
        // The title of a page in Settings has the name of its switch.
        let flips = same.filter { $0.on != nil }
        if flips.count == 1 { return flips[0] }
        guard same.isEmpty, want.count >= 4 else { return nil }
        // A wrong letter or a symbol read as one: "Q Search", "Leam more".
        let near = items.filter { item in
            let text = Self.bare(item.text)
            return text.count <= want.count + 3 && (text.hasSuffix(want) || text.hasPrefix(want)) || abs(text.count - want.count) <= 1 && Self.off(text, want) <= (want.count > 7 ? 2 : 1)
        }
        return near.count == 1 ? near[0] : nil
    }
    /// These words are somewhere on it. A narrow field shows only their end.
    func shows(_ words: String) -> Bool {
        let want = Self.bare(words).suffix(14)
        return !want.isEmpty && items.contains { Self.bare($0.text).contains(want) }
    }
    /// False if other words stand where a control with this name should be, as when an alert covers it.
    /// Many controls show a symbol and no words, which says nothing against them.
    static func fits(_ item: ControlNames.Item, on image: CGImage) async -> Bool {
        let wide = CGFloat(image.width), tall = CGFloat(image.height)
        let frame = CGRect(x: item.left * wide, y: item.top * tall, width: item.wide * wide, height: item.tall * tall).insetBy(dx: -12, dy: -12).intersection(CGRect(x: 0, y: 0, width: wide, height: tall)).integral
        guard frame.width > 20, frame.height > 20, let part = image.cropping(to: frame) else { return false }
        var ask = RecognizeTextRequest()
        ask.recognitionLevel = .accurate
        ask.usesLanguageCorrection = false
        guard let lines = try? await ask.perform(on: part).compactMap({ $0.topCandidates(1).first }).filter({ $0.confidence > 0.25 }).map(\.string) else { return true }
        return fits(item.label, lines)
    }
    static func fits(_ name: String, _ lines: [String]) -> Bool {
        let words = lines.map(bare), name = bare(name)
        let seen = words.filter { $0.count > 2 }
        // Two Han characters can be a complete label. If nothing longer was
        // read, a different such label is evidence against the named control.
        func twoHan(_ text: String) -> Bool {
            text.unicodeScalars.count == 2 && text.unicodeScalars.allSatisfy { $0.properties.isUnifiedIdeograph }
        }
        if seen.isEmpty && twoHan(name) {
            return !words.contains { twoHan($0) && $0 != name }
        }
        guard !seen.isEmpty, !name.isEmpty else { return true }
        let all = seen.joined()
        return seen.contains { line in name.contains(line) || (-1...1).contains { off(line, String(name.prefix(line.count + $0))) <= line.count / 4 } } || all.contains(name.prefix(12))
    }
    static func bare(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }
    /// How many letters are different.
    private static func off(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var last = Array(0...b.count)
        for i in a.indices {
            var next = [i + 1]
            for j in b.indices { next.append(min(last[j] + (a[i] == b[j] ? 0 : 1), last[j + 1] + 1, next[j] + 1)) }
            last = next
        }
        return last[b.count]
    }

    /// For a model that can't see: every item with its number and place in percent.
    var list: String {
        items.prefix(110).enumerated().map { at, item in
            "\(at + 1). \(item.text.prefix(90))" + (item.on.map { $0 ? " [switch is on]" : " [switch is off]" } ?? "") + " (\(Int(item.box.midX * 100)), \(Int(item.box.midY * 100)))"
        }.joined(separator: "\n") + (typing ? "\nThe keyboard is open: a text field is active." : "")
    }

    /// The keys of iPhone Calculator, found from the few digits that were read.
    /// They sit on an even grid, so the others follow.
    func keypad() -> ((Character) -> CGPoint?)? {
        let places: [Character: (Int, Int)] = ["7": (0, 1), "8": (1, 1), "9": (2, 1), "4": (0, 2), "5": (1, 2), "6": (2, 2), "1": (0, 3), "2": (1, 3), "3": (2, 3), "0": (1, 4), "%": (2, 0)]
        let seen = items.compactMap { item in item.box.midY > 0.38 && item.text.count == 1 ? places[item.text.first!].map { ($0, item.spot) } : nil }
        guard seen.count >= 3, let x = Self.fit(seen.map { (Double($0.0.0), $0.1.x) }), let y = Self.fit(seen.map { (Double($0.0.1), $0.1.y) }) else { return nil }
        let all = places.merging(["C": (1, 0), "/": (3, 0), "*": (3, 1), "-": (3, 2), "+": (3, 3), ".": (2, 4), "=": (3, 4)]) { a, _ in a }
        return { key in
            guard let (column, row) = all[key] else { return nil }
            let spot = CGPoint(x: x.0 + x.1 * Double(column), y: y.0 + y.1 * Double(row))
            return (0.01...0.99).contains(spot.x) && (0.01...0.99).contains(spot.y) ? spot : nil
        }
    }
    /// A straight line through them, or nil if they aren't on one.
    private static func fit(_ points: [(Double, Double)]) -> (Double, Double)? {
        let n = Double(points.count), x = points.reduce(0) { $0 + $1.0 } / n, y = points.reduce(0) { $0 + $1.1 } / n
        let wide = points.reduce(0) { $0 + ($1.0 - x) * ($1.0 - x) }
        guard wide > 0.4 else { return nil }
        let step = points.reduce(0) { $0 + ($1.0 - x) * ($1.1 - y) } / wide, start = y - step * x
        guard step > 0.05, points.allSatisfy({ abs(start + step * $0.0 - $0.1) < 0.02 }) else { return nil }
        return (start, step)
    }
}

/// A small copy of the picture, to look for switches. iOS draws them all alike:
/// a white knob on a green or grey track near the right edge. Silent Mode is red.
struct Shades: Sendable {
    private let wide = 400, tall: Int
    private let bytes: [UInt8]
    init?(_ image: CGImage) {
        guard image.width > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let tall = image.height * wide / image.width, wide = wide
        var bytes = [UInt8](repeating: 0, count: wide * tall * 4)
        guard bytes.withUnsafeMutableBytes({ raw in
            guard let context = CGContext(data: raw.baseAddress, width: wide, height: tall, bitsPerComponent: 8, bytesPerRow: wide * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: tall))
            return true
        }) else { return nil }
        self.tall = tall
        self.bytes = bytes
    }
    private enum Shade { case green, bright, other(Int) }
    private func shade(_ x: Int, _ y: Int) -> Shade {
        let at = (y * wide + x) * 4, r = Int(bytes[at]), g = Int(bytes[at + 1]), b = Int(bytes[at + 2])
        if g > 150 && g - r > 70 && g - b > 50 || r > 210 && g < 100 && b < 90 { return .green }
        return min(r, g, b) >= 246 ? .bright : .other((r + g + b) / 3)
    }
    func flip(at row: Double) -> (on: Bool, x: Double)? {
        let y = Int(row * Double(tall))
        guard (2..<tall - 2).contains(y) else { return nil }
        let line = (wide * 70 / 100..<wide * 98 / 100).map { shade($0, y) }, from = wide * 70 / 100
        func run(_ start: Int, _ fits: (Shade) -> Bool) -> Int { line[start...].prefix(while: fits).count }
        func green(_ s: Shade) -> Bool { if case .green = s { true } else { false } }
        func bright(_ s: Shade) -> Bool { if case .bright = s { true } else { false } }
        var i = 0
        while i < line.count {
            if green(line[i]) {
                let track = run(i, green), knob = i + track < line.count ? run(i + track, bright) : 0
                // Blurred edges between the two take a pixel or two.
                let slip = knob == 0 ? (1...3).first { i + track + $0 < line.count && bright(line[i + track + $0]) } : nil
                let width = slip.map { run(i + track + $0, bright) } ?? knob
                if track >= 6, width >= 12, width <= 48 { return (true, Double(from + i + (track + width) / 2) / Double(wide)) }
                i += max(track, 1)
            } else if bright(line[i]) {
                let knob = run(i, bright)
                if knob >= 12, knob <= 48, i > 0, i + knob + 2 < line.count, case .other(let edge) = line[i - 1] {
                    // The rest of the track: one even grey, then the card again.
                    let start = i + knob + 2
                    if case .other(let grey) = line[start], edge < 246 {
                        let track = run(start) { if case .other(let next) = $0 { abs(next - grey) <= 6 } else { false } }
                        if track >= 6, track <= 44, start + track < line.count { return (false, Double(from + i + (knob + track) / 2) / Double(wide)) }
                    }
                }
                i += knob
            } else { i += 1 }
        }
        return nil
    }
}
