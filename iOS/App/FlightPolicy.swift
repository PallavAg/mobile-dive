import Foundation

/// Only the foreground PID crosses the native session boundary.
struct FlightScene:Decodable, Sendable {
    let ok:Bool
    var pid:Int32?
    var reason:String?
    var valid:Bool {ok && (pid ?? 0)>0}
}

/// What the app in front calls its controls. Symbols have a name here too, so
/// "tap share" needs no model that looks at the picture.
struct ControlNames:Decodable, Sendable {
    struct Item:Decodable, Sendable, Equatable {
        let label:String
        /// Where to touch it, then its frame. All from 0 to 1.
        let x, y, left, top, wide, tall:Double
        /// A button, link, switch, key or field.
        let touched:Bool
        /// Already open or picked, like the tab in front.
        var chosen:Bool?
        /// Leads to the page before, whose name it has.
        var back:Bool?
        /// Of a switch.
        var on:Bool?
        func holds(_ other:Self)->Bool {(left...left+wide).contains(other.x) && (top...top+tall).contains(other.y)}
    }
    let ok:Bool
    var reason:String?
    /// False if there were too many to read in time.
    var whole:Bool?
    var upright:Bool?
    var items:[Item]?
    /// The one control with this name, or nil if there is none or more than one.
    func named(_ name:String)->Item? {
        func bare(_ text:some StringProtocol)->String {String(text.lowercased().filter{$0.isLetter || $0.isNumber})}
        let want=bare(name)
        guard ok,whole==true,!want.isEmpty,let all=items?.filter(\.touched) else {return nil}
        let exact=all.filter{bare($0.label)==want}
        // "Auto-Lock, Never": the name, then its value.
        let same=exact.isEmpty ? all.filter{bare($0.label.prefix{$0 != ","})==want}:exact
        // A button around a button is one thing. The inner one is meant.
        guard let inner=same.min(by:{$0.wide*$0.tall<$1.wide*$1.tall}),same.count==1 || same.allSatisfy({$0.holds(inner)}) else {return nil}
        return inner
    }
}

/// Wire format and device input capabilities. No content-based rules.
enum FlightPolicy {
    static func steps(for input: Gesture, layout: TypingLayout = .current) -> [Gesture]? {
        if case .text(let text) = input {
            guard !text.isEmpty else { return nil }
            return textSteps(text, layout: layout, allowReturn: false)
        }
        return input.valid ? [input] : nil
    }

    /// Check the full command before delivery. Only type_text uses line breaks as Return.
    static func textSteps(_ text: String, layout: TypingLayout, allowReturn: Bool) -> [Gesture]? {
        let plain = text.precomposedStringWithCanonicalMapping
        guard plain.utf8.count <= (allowReturn ? 4000 : 4096), !LaunchName.reserved(plain) else { return nil }
        var chunk = "", steps = [Gesture]()
        func flush() {
            if !chunk.isEmpty { steps.append(.text(chunk)); chunk = "" }
        }
        for character in plain {
            if character == "\n" {
                guard allowReturn else { return nil }
                flush()
                steps.append(.enter)
            } else {
                if chunk.utf8.count + character.utf8.count > 120 { flush() }
                chunk.append(character)
            }
        }
        flush()
        guard steps.allSatisfy({ FlightPolicy.supports($0, layout: layout) }) else { return nil }
        guard FlightPolicy.oneKeyboard(steps, among: layout.maps) else { return nil }
        return steps
    }

    /// Each piece is typed by itself later, on the keyboard `pick` gives it. All of them
    /// have to get the one the whole text gets, or a piece lands on a keyboard that isn't showing.
    static func oneKeyboard(_ steps: [Gesture], among maps: [TypingLayout]) -> Bool {
        let pieces = steps.compactMap { if case .text(let text) = $0 { text } else { nil } }
        guard maps.count > 1, pieces.count > 1 else { return true }
        guard let whole = TypingLayout.pick(pieces.joined(), among: maps) else { return false }
        return pieces.allSatisfy { TypingLayout.pick($0, among: maps)?.id == whole.id }
    }
    static func supports(_ input:Gesture)->Bool {
        supports(input, layout: .current)
    }
    static func supports(_ input: Gesture, layout: TypingLayout) -> Bool {
        guard input.valid else {return false}
        switch input {
        case .text(let text):return layout.strokes(for: text) != nil
        case .open(let name):return LaunchName.valid(name)
        default:return true
        }
    }
}
