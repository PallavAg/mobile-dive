import Foundation

enum RouterVault { static func read() -> String? { nil } }

/// What a model asks for, turned into gestures. No model, network or phone.
@main enum MoveChecks {
    static func main() {
        UserDefaults.standard.register(defaults: [TypingLayout.preference: TypingLayout.defaultID])
        func read(_ name: String, _ json: String, _ size: (Double, Double) = (588, 1280)) -> PhoneMove { .read(name, json, size: size) }
        // Pixels of the picture become fractions of the screen, and nothing lands outside it.
        precondition(read("tap", #"{"target":"4","x":294,"y":640}"#) == .tap(0.5, 0.5))
        for bad in [#"{"x":600,"y":10}"#, #"{"x":-1,"y":10}"#, #"{"x":10}"#, "nonsense"] {
            guard case .refused = read("tap", bad) else { preconditionFailure(bad) }
        }
        precondition(read("tap", #"{"x":294,"y":640,"then":[{"target":"5","x":147,"y":320}]}"#) == .taps([CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.25, y: 0.25)]))
        guard case .refused = read("tap", #"{"x":294,"y":640,"then":[{"x":900,"y":320}]}"#) else { preconditionFailure() }
        guard case .refused = read("tap", #"{"x":294,"y":640,"then":[{"x":true,"y":320}]}"#) else { preconditionFailure() }
        precondition(read("press_and_hold", #"{"target":"Mail","x":294,"y":640}"#) == .hold(0.5, 0.5, Gesture.press) && read("press_and_hold", #"{"x":294,"y":640,"seconds":3}"#) == .hold(0.5, 0.5, 3))
        // Two apps side by side on an open iPhone Duo: only a phone that folds is told, and
        // every step is one a model already has. Home, an icon's menu, then two taps.
        precondition(PhoneMove.manual(pixels: true, folds: true).contains("Open in Split View") && !PhoneMove.manual(pixels: true, folds: false).contains("Split View"))
        guard case .gestures(let leave) = read("press", #"{"button":"home"}"#), leave == [.home],
              case .hold = read("press_and_hold", #"{"target":"Mail","x":900,"y":400}"#, (1280, 900)),
              case .tap = read("tap", #"{"target":"Open in Split View","x":560,"y":790}"#, (1280, 900)) else { preconditionFailure() }
        // To see what is further down, the finger moves up.
        guard case .gestures(let down) = read("scroll", #"{"direction":"down","amount":"page"}"#), case .drag(_, let from, _, let to, _) = down[0], from > to else { preconditionFailure() }
        guard case .gestures(let panel) = read("scroll", #"{"direction":"down","amount":"half","x":147}"#),
              case .drag(0.25, _, 0.25, _, _) = panel[0] else { preconditionFailure() }
        for bad in [#"{"direction":"up","x":589}"#, #"{"direction":"down","y":false}"#] {
            guard case .refused = read("scroll", bad) else { preconditionFailure() }
        }
        // Sliders and text handles need exact endpoints. Only picker wheels need extra travel.
        precondition(read("drag", #"{"from_x":147,"from_y":960,"to_x":147,"to_y":320}"#) ==
                     .gestures([.drag(0.25, 0.75, 0.25, 0.25, 0.4)]))
        precondition(read("drag", #"{"from_x":147,"from_y":960,"to_x":147,"to_y":320,"wheel":true}"#) ==
                     .gestures([.drag(0.25, 0.75, 0.25, 0.25 - 0.0115, 0.4)]))
        // Everything a model can ask for is a gesture the phone takes.
        for (name, json) in [("scroll", #"{"direction":"left","amount":"half"}"#), ("press", #"{"button":"back"}"#), ("press", #"{"button":"delete","times":3}"#),
                             ("open_app", #"{"name":"App Store"}"#), ("drag", #"{"from_x":10,"from_y":10,"to_x":500,"to_y":10}"#), ("scroll", #"{"direction":"up","amount":"page","y":1279}"#)] {
            guard case .gestures(let steps) = read(name, json) else { preconditionFailure(name) }
            precondition(steps.allSatisfy(FlightPolicy.supports), "\(name) \(json)")
        }
        // Long and curly text goes in pieces the keyboard has.
        guard case .gestures(let typed) = read("type_text", "{\"text\":\"\u{201C}Caf\u{E9}\u{201D} " + String(repeating: "a", count: 300) + "\",\"submit\":true}") else { preconditionFailure() }
        precondition(typed.count == 9 && typed.last == .enter && typed.allSatisfy(FlightPolicy.supports))
        guard case .refused = read("type_text", #"{"text":"日本"}"#) else { preconditionFailure() }
        let us = TypingLayout.selected(TypingLayout.defaultID)
        let turkishQ = TypingLayout.selected("tr-t-k0-osx-qwerty-var")
        let select = #"{"button":"select_all"}"#
        precondition(PhoneMove.read("press", select, layout: turkishQ) == .gestures([.selectAll]))
        for layout in [TypingLayout.screen, .selected("fr-t-k0-osx"), .preferred(nil, language: "en-US")] {
            guard case .refused = PhoneMove.read("press", select, layout: layout) else { preconditionFailure() }
        }
        for layout in [TypingLayout.screen, turkishQ] {
            let tools = PhoneMove.tools(pixels: false, layout: layout)
            let schema = String(decoding: try! JSONSerialization.data(withJSONObject: tools), as: UTF8.self)
            precondition(schema.contains("select_all") == layout.canSelectAll)
            precondition(!schema.contains("\"submit\""))
        }
        let phrase = "İstanbul, Iğdır, Çeşme, Özgür, ŞÜKRÜ! 50 ₺"
        precondition(PhoneMove.typing(phrase.decomposedStringWithCanonicalMapping, layout: turkishQ) ==
                     [.text(String(phrase.prefix(40))),.text(String(phrase.dropFirst(40)))])
        precondition(PhoneMove.typing("Çay\r\n“İyi”", layout: turkishQ) == [.text("Çay"), .enter, .text("\"İyi\"")])
        precondition(PhoneMove.typing("Café", layout: us) == [.text("Café")])
        precondition(PhoneMove.typing("Çay🧭", layout: turkishQ) == nil)
        precondition(PhoneMove.typing("عربي", layout: .selected("ar-t-k0-osx")) == [.text("عربي")])
        precondition(PhoneMove.typing("Привет", layout: .selected("ru-t-k0-osx")) == [.text("Привет")])
        precondition(PhoneMove.typing("hello", layout: .screen) == nil)
        precondition(!PhoneMove.tools(pixels: false, layout: .screen).contains { $0["name"] as? String == "type_text" })
        precondition(us.refusal("Şükrü ş").contains("US keyboard doesn't have Ş ş."))
        let prefix = String(repeating: "a", count: 40)
        let chunks = PhoneMove.typing(prefix + "ışık", layout: turkishQ)
        precondition(chunks == [.text(prefix), .text("ışık")])
        precondition(chunks!.allSatisfy { FlightPolicy.supports($0, layout: turkishQ) })
        precondition(PhoneMove.typing(String(repeating: "ü", count: 2001), layout: turkishQ) == nil)
        // A model once ended a call because it was done.
        precondition(PhoneMove.farewell("goodbye", heard: "Okay, goodbye."))
        precondition(!PhoneMove.farewell("Open Calculator", heard: "Open Calculator and work out 47 times 36."))
        precondition(!PhoneMove.farewell("", heard: "Goodbye") && !PhoneMove.farewell("end the call", heard: "Open Maps"))
        // Only a whole sentence is done without a model.
        precondition(PhoneMove.instant("Yeah. Open the Camera app, please.") == [.open("camera")] && PhoneMove.instant("Go home.") == [.home])
        for longer in ["Open Calculator and work out 47 times 36.", "Open the last photo in my library", "Go home and rest", "Home", "Open", "Type it into the search field", "Open apple.com and tap Mac"] { precondition(PhoneMove.instant(longer) == nil, longer) }
        // An app named first can open before the sentence ends.
        precondition(PhoneMove.opening("Open Notes and") == "notes" && PhoneMove.opening("In the Maps app, how long") == "maps")
        for early in ["Open Notes", "Open the last photo in my library and", "In a minute remind me", "What's in Maps, and"] { precondition(PhoneMove.opening(early) == nil, early) }
        // OpenRouter's list: only models that see and use tools, and how they count.
        let list = RouterCatalog.read(Data(#"{"data":[{"id":"openai/x","name":"OpenAI: X","architecture":{"input_modalities":["text","image"],"output_modalities":["text"]},"supported_parameters":["tools"],"pricing":{"prompt":"0.000001","completion":"0.000005"},"reasoning":{"mandatory":true,"supported_efforts":["high","low"]}},{"id":"a/blind","architecture":{"input_modalities":["text"],"output_modalities":["text"]},"supported_parameters":["tools"]}]}"#.utf8))
        precondition(list.count == 1 && list[0].name == "X" && list[0].maker == "OpenAI" && list[0].pixels && list[0].reasoning == #"{"effort":"low"}"#)
        precondition(RouterSetup.Preset.allCases.allSatisfy { $0.model.passed != nil } && Set(RouterModel.tested.map(\.id)).count == RouterModel.tested.count)
        // The owner's settings win over ours, and can't break how answers are read.
        var own = RouterSetup(hands: RouterSetup.Preset.fastest.model)
        precondition(own.options(for: own.hands)["service_tier"] as? String == "priority" && own.changes == 0)
        own.tuning.thinking = .high
        own.tuning.json = "{\u{201C}stream\u{201D}: false, \"top_p\": 0.5, \"provider\": {\"sort\": \"price\"}}"
        let sent = own.options(for: own.hands), provider = sent["provider"] as? [String: String]
        precondition((sent["reasoning"] as? [String: String])?["effort"] == "high" && sent["stream"] as? Bool == true && sent["top_p"] as? Double == 0.5)
        precondition(provider?["sort"] == "price" && provider?["data_collection"] == "deny" && own.changes == 2)
        own.tuning.json = "{\"top_p\":"
        precondition(own.options(for: own.hands)["top_p"] == nil && own.changes == 1)
        precondition(try! JSONDecoder().decode(RouterSetup.self, from: JSONEncoder().encode(own)) == own)
        // A name can carry how it runs, and an unlisted one still says who made it.
        precondition(RouterCatalog.find("openai/x:nitro", in: list)?.id == "openai/x:nitro" && RouterCatalog.find("openai/y", in: list) == nil)
        precondition(RouterModel.named("acme/seer").maker == "Acme")
        // The AI on this phone writes its steps in its own words.
        func step(_ action: String, _ say: String = "Tap it.") -> MindStep? { MindStep("Maybe {\"action_type\":\"wait\"}</think>\n\n<summary>\(say)</summary>\n<tool_call>\(action)</tool_call>") }
        let press = step(#"{"action_type":"click","coordinate":[500, 411]}"#)!
        for (action, name) in [(#"{"action_type":"click","coordinate":[500,411]}"#, "tap"), (#"{"action_type":"long_press","coordinate":[1,2]}"#, "hold"), (#"{"action_type":"drag","start_coordinate":[9,9],"end_coordinate":[500,9]}"#, "drag"),
                               (#"{"action_type":"input_text","text":"Hi"}"#, "type"), (#"{"action_type":"open_app","text":"Notes"}"#, "open"), (#"{"action_type":"keyboard_enter"}"#, "enter"), (#"{"action_type":"navigate_back"}"#, "back"),
                               (#"{"action_type":"scroll","direction":"down"}"#, "scroll"), (#"{"action_type":"wait"}"#, "wait"), (#"{"action_type":"answer","text":"27.3"}"#, "answer"), (#"{"action_type":"status","goal_status":"complete"}"#, "status")] {
            let move = step(action)!.move
            if case .refused(let why) = PhoneMove.read(move.name, String(decoding: try! JSONSerialization.data(withJSONObject: move.arguments), as: UTF8.self), size: (1000, 1000)) { preconditionFailure("\(name): \(why)") }
        }
        precondition(MindStep("</think>\n\n<summary>No action") == nil && press.move.name == "tap" && press.say == "Tap it.")
        // Money always needs a yes, sending only when nobody asked for it.
        func asks(_ say: String, _ request: String) -> Bool { step(#"{"action_type":"click","coordinate":[1,1]}"#, say)!.question(for: request) != nil }
        precondition(asks("Tap Buy Now to purchase it.", "Buy the blue shoes") && asks("Tap Delete to remove the photo.", "Open my photos") && !asks("Tap Delete to remove it.", "Delete that photo"))
        precondition(asks("Tap Send.", "What did Maya write?") && !asks("Tap Send.", "Text Sam I'm late") && !asks("Tap the search field.", "Buy milk"))
        var trail = MindTrail()
        trail.begin("Turn it on", opened: "Settings", now: 0)
        precondition(trail.words == "Task:\nTurn it on\n\nHistory:\nStep 1: Opened Settings." && trail.doubts(press) == nil && trail.doubts(nil) != nil)
        trail.did(press, trouble: nil)
        trail.stood(); trail.stood()
        precondition(trail.words.hasSuffix("Step 2: Tap it. (Nothing on the screen changed.)") && trail.doubts(press) != nil)
        precondition(trail.doubts(step(#"{"action_type":"status","goal_status":"complete"}"#)) != nil && trail.doubts(step(#"{"action_type":"answer","text":"18:20"}"#)) == nil)
        // Round in circles: the same as two steps ago.
        trail.did(step(#"{"action_type":"click","coordinate":[9,9]}"#, "Tap K.")!, trouble: nil)
        precondition(trail.doubts(press) == "it did that before" && trail.doubts(step(#"{"action_type":"scroll","direction":"down"}"#)) == nil)
        trail.end("Which one?", now: 1)
        trail.begin("The second one", opened: nil, refers: OwnerWords.refers("The second one"), now: 9)
        precondition(trail.words.contains("Turn it on") && MindTrail.reads("Hang up.") == .hangUp && MindTrail.reads("Never mind") == .stop && MindTrail.reads("Stop the timer") == .request)
        // Only what the owner said is passed on, however long the call gets.
        trail.end("Done.", now: 10)
        trail.begin("And the third one", opened: nil, refers: true, now: 11)
        precondition(trail.words.contains("Earlier I asked: “The second one”") && !trail.words.contains("Turn it on"), trail.words)
        trail.begin("Open Safari and look for cats", opened: nil, refers: OwnerWords.refers("Open Safari and look for cats"), now: 12)
        precondition(trail.words.hasPrefix("Task:\nOpen Safari and look for cats\n"), trail.words)
        // Cut short, and then taken up again.
        trail.begin("Continue.", opened: nil, refers: OwnerWords.refers("Continue."), now: 13)
        precondition(trail.words.contains("Earlier I asked: “Open Safari and look for cats”. Now I say: Continue."), trail.words)
        trail.did(press, trouble: nil)
        trail.goOn("Continue. And then tap C")
        precondition(trail.words.hasSuffix("Continue. And then tap C\n\nHistory:\nStep 1: Tap it."), trail.words)
        trail.begin("tap on AC", opened: nil, now: 14)
        trail.did(press, trouble: nil)
        precondition(trail.single)
        trail.begin("type 89", opened: nil, now: 15)
        trail.did(press, trouble: nil)
        precondition(!trail.single && trail.words.contains("Tap one key per step."))
        // From a call that went on for 45 steps: the same words typed again and
        // again, then waiting for a page that was already there.
        let words = step(#"{"action_type":"input_text","text":"latest MacBook Pro price"}"#, "Search is open.")!, waits = step(#"{"action_type":"wait"}"#, "Wait for results.")!
        trail.begin("Now find the MacBook Pro.", opened: nil, now: 16)
        trail.did(words, trouble: "Keyboard unavailable")
        precondition(!trail.typed(words) && !trail.words.contains("Typed “"))
        let anchored = step(#"{"action_type":"scroll","coordinate":[225,350],"direction":"down"}"#)!.move
        precondition(anchored.arguments["x"] as? Double == 225 && anchored.arguments["y"] as? Double == 350)
        trail.begin("Now find the MacBook Pro.", opened: nil, now: 16)
        trail.did(words, trouble: nil)
        precondition(trail.words.hasSuffix("Search is open. Typed “latest MacBook Pro price”.") && trail.typed(words) && !trail.typed(waits) && MindStep.alreadyVisible.move.name == "wait")
        for _ in 0..<3 { precondition(!trail.stuck); trail.did(words, trouble: nil) }
        precondition(trail.stuck && trail.rescue() == "https://www.google.com/search?q=latest%20MacBook%20Pro%20price" && !trail.stuck && trail.words.hasSuffix("Step 1: Opened Google results for “latest MacBook Pro price”."), trail.words)
        for _ in 0..<3 { precondition(!trail.stuck); trail.did(waits, trouble: nil); trail.stood() }
        precondition(trail.stuck && trail.rescue() == nil)
        // Five taps on one key are no circle.
        trail.begin("type 55555", opened: nil, now: 17)
        for _ in 0..<5 { trail.did(press, trouble: nil) }
        precondition(!trail.stuck)
        for (words, query) in [("Now find the price of the latest MacBook Pro.", "price%20of%20the%20latest%20MacBook%20Pro"), ("How much is the iPhone 18?", "iPhone%2018%20price"), ("Open Safari and look up the weather in Tokyo", "weather%20in%20Tokyo")] {
            precondition(WebPlace.lookup(words, browser: false) == "https://www.google.com/search?q=" + query, words)
        }
        for words in ["Find the price on this page", "Find the contact page", "Check the weather and text it to Sam", "What does it cost?", "Find Maya", "Search for Sam"] { precondition(WebPlace.lookup(words, browser: false) == nil, words) }
        var stage = CallStage()
        stage.begin("Turn on\nDark Mode", at: Date(timeIntervalSince1970: 0))
        stage.turn(.tap, String(repeating: "a", count: 900), lasts: 0, at: Date(timeIntervalSince1970: 1))
        precondition(stage.request == "Turn on Dark Mode" && stage.detail.count == 140 && stage.until! > stage.from!)
        stage.turn(.done, at: Date(timeIntervalSince1970: 9))
        precondition(stage.took == 9 && stage.began == nil && stage.until == nil && CallStage.Kind(step: "reply") == nil)
        // Like those of a real call. Everything on the left ended what was going on.
        for (said, guess, right) in [("....... and find the latest MacBook Pro.", "Go home, open apple.com and find the latest MacBook Pro", 1), ("Scroll.", "Scroll down", 1), ("...", "Open Safari", 1),
                                     ("... 285×36", "285", 0), ("Open calculator.", "Open calculatorcul", 0), ("Open calculator.", "uh open calculator", 0), ("Clear it.", "Clear it", 0)] {
            precondition(OwnerWords.sure(said, guess: guess) == (right == 1 ? guess : said), said)
        }
        for (words, busy) in [("I got.", false), ("This is a little loud.", true), ("the", true), ("No", true), ("Next.", true), ("I think I think a one", true), ("waiting", false), ("to.. because some of the rest of the", false), ("Denver needs", true), ("to..", false), ("Denver needs", false)] {
            precondition(OwnerWords.kind(words, busy: busy) == .scrap, words)
        }
        for words in ["Yeah. Open Safari.", "What is 57+12?", "Open apple.com", "Continue.", "tap on search Google or type URL.", "tap on AC", "type 89", "No, open Safari", "Could you turn on dark mode?", "In Safari, look up the weather", "I want to text Sam", "Bluetooth off", "Dark mode", "I'm cold, turn up the heat.", "to 96×159?", "96 times 159"] {
            precondition(OwnerWords.kind(words, busy: false) == .request, words)
        }
        for (words, meant) in [("you do it", true), ("Just do it now.", true), ("Do it again", true), ("Do the dishes", false), ("Do it in Safari", false), ("I do", false)] { precondition(OwnerWords.insists(words) == meant, words) }
        precondition(OwnerWords.core(". to 96×159?") == "to 96×159?" && OwnerWords.core("Clear it. 96×159?") == "Clear it. 96×159?")
        precondition(OwnerWords.kind("and turn on Bluetooth", busy: true) == .more && OwnerWords.kind("Tap the second one", busy: true) == .request)
        precondition(OwnerWords.core("to. And then tap C.") == "And then tap C." && OwnerWords.core("Open Safari. I got.") == "Open Safari." && OwnerWords.core("This is Maya. Text her hello.") == "This is Maya. Text her hello.")
        precondition(WebPlace.asked("Open Apple. dot com") == "https://apple.com" && WebPlace.asked("Open the last page") == nil)
        for words in ["Open apple d", "in...", "Send Sam a message saying", "Open Notes and"] { precondition(OwnerWords.hangs(words), words) }
        for words in ["Open Safari.", "Turn it on.", "What time is it?", "Zoom in", "Buy the iPhone 18", "Tap on K."] { precondition(!OwnerWords.hangs(words), words) }
        // A page opens without a tap or a key.
        for words in ["Open apple.com", "Go to apple dot com.", "Open Safari and go to apple.com", "Okay, open the website Apple.com in Safari, please."] {
            precondition(PhoneMove.instant(words) == [.page("https://apple.com")], words)
        }
        precondition(PhoneMove.instant("Open Safari") == [.open("safari")] && PhoneMove.instant("Type 89.") == [.text("89")] && PhoneMove.instant("Press enter") == [.enter])
        precondition(WebPlace.address("news.ycombinator.com/item?id=1") == "https://news.ycombinator.com/item?id=1" && Gesture.page("https://apple.com").valid && !Gesture.page("tel:1").valid)
        for (words, query) in [("Search Google for weather in Tokyo", "weather%20in%20Tokyo"), ("Can you look up cats & dogs online?", "cats%20%26%20dogs"), ("Google the tallest building.", "the%20tallest%20building")] {
            precondition(PhoneMove.instant(words) == [.page("https://www.google.com/search?q=" + query)], words)
        }
        for longer in ["Google Maps", "Search for Sam", "Look up the weather and text it to Sam online", "Search Google for cats and open the first result"] { if case .page = PhoneMove.instant(longer)?.first { preconditionFailure(longer) } }
        precondition(WebPlace.name(PhoneMove.opening("Search Google for cats and open the first result")!) == "Google results for “cats”" && PhoneMove.opening("Open apple.com and tap Mac") == "https://apple.com")
        precondition(MindTrail.reads("Tap on the letter A. No, stop.") == .takenBack && MindTrail.reads("Tap Stop.") == .request && MindTrail.reads("No, stop") == .stop)
        for not in ["notes", "node.js", "3.5", "a b.com", "me@apple.com", "javascript:alert(1)", "192.168.1.1", "apple..com"] { precondition(WebPlace.address(not) == nil, not) }
        if case .gestures(let steps) = PhoneMove.read("open_app", #"{"name":"apple.com"}"#) { precondition(steps == [.page("https://apple.com")]) } else { preconditionFailure() }
        // From a call that thought about each of these for up to a minute.
        for (words, way) in [("Calculate 12 times 504.", "12*504=6,048"), ("What is 57+12?", "57+12=69"), ("what's 15% of 80", "15%*80=12"), ("How much is 7 divided by 2 in the calculator?", "7/2=3.5"), ("two plus three times four", "2+3*4=14"), ("What is 10 minus 12.5", "10-12.5=-2.5"), ("1,200 x 3", "1200*3=3,600"), ("What is 12 times 500 for?", "12*504=6,048"), ("to 96×159?", "96*159=15,264"), ("Do 96×159", "96*159=15,264")] {
            guard case .sum(let sum) = Direct.read(words, calculator: false) else { preconditionFailure(words) }
            precondition(sum.keys + "=" + sum.answer == way, "\(words): \(sum)")
            if words.contains("504") { precondition(sum.told == "12 × 504 = 6,048", sum.told) }
        }
        // Names from iOS: symbols, values after a comma, a button in a button, and nothing by chance.
        func control(_ label: String, _ x: Double, _ y: Double, _ wide: Double = 0.1, touched: Bool = true) -> ControlNames.Item { .init(label: label, x: x, y: y, left: x - wide / 2, top: y - wide / 2, wide: wide, tall: wide, touched: touched) }
        var names = ControlNames(ok: true, whole: true, upright: true, items: [control("Share", 0.5, 0.9), control("Auto-Lock, Never", 0.5, 0.5, 0.4), control("Done", 0.2, 0.1, 0.2), control("Done", 0.21, 0.1), control("Edit", 0.1, 0.3), control("Edit", 0.9, 0.3), control("Title", 0.5, 0.1, touched: false)])
        precondition(names.named("share")?.y == 0.9 && names.named("auto lock")?.y == 0.5 && names.named("Done")?.x == 0.21)
        for name in ["edit", "title", "shar", ""] { precondition(names.named(name) == nil, name) }
        names.whole = false
        precondition(names.named("share") == nil)
        // The list the AI on this phone picks from: no page that is open already, no plain text, one button in another, and what a switch is set to.
        var on = control("True Tone", 0.8, 0.4), open = control("Stopwatch", 0.5, 0.95)
        on.on = true
        open.chosen = true
        var back = control("Settings", 0.1, 0.1)
        back.back = true
        names.whole = true
        names.items! += [on, open, control("Skip to main content", 0.5, 0.06)]
        let menu = MindList(names, for: "Turn off True Tone")!
        let called: [String] = menu.rows.map { $0.name }, twins: [Bool] = menu.rows.map { $0.twin }
        precondition(called == ["Share", "Auto-Lock, Never", "Done", "Edit", "True Tone (on)"], "\(called)")
        precondition(twins == [false, false, false, true, false] && menu.among.last == "none of these\"")
        precondition(menu.words("Task:\nX").hasPrefix("Elements on the current screen:\n- Share\n") && menu.words("", again: true).hasPrefix("Elements on the current screen:\n- True Tone (on)\n"))
        precondition(menu.pick([0.1, 0.2, 0.6, 0, 0, 0.1])?.row.item.x == 0.21 && menu.pick([0.1, 0, 0, 0, 0, 0.9]) == nil && menu.pick([1]) == nil)
        // An answer is no reason to flip a switch.
        precondition(MindList(names, for: "Is True Tone on?")?.rows.contains { $0.item.on != nil } == false)
        names.items = (0..<90).map { control($0 == 80 ? "Privacy & Security" : "Row \($0)", 0.5, Double($0) / 100) }
        precondition(MindList(names, for: "Open the privacy page").map { $0.rows.count == MindList.most && $0.rows.last?.name == "Privacy & Security" } == true)
        for (words, asks, wants) in [("Is silent mode on?", true, Bool?.none), ("Hey, tell me the price", true, nil), ("Turn on True Tone.", false, true), ("switch raise to wake off", false, false), ("Turn on True Tone and go home", false, nil), ("Open the storage page", false, nil)] { precondition(MindList.asks(words) == asks && MindList.wants(words) == wants, words) }
        names.items = [back]
        precondition(MindList(names, for: "Open the sounds page")?.rows.first?.name == "Back to Settings" && MindStep.tap(back).say == "Go back to “Settings”.")
        for (label, words, said) in [("Night Shift, 11:00 PM to 7:00 AM", "Go to the night shift page", true), ("Motion", "Reduce motion", true), ("Arcade", "Show me the Arcade games", true), ("Settings", "Open the motion settings", false), ("AirDrop", "Open the storage page", false), ("Add", "Address book", false)] { precondition(MindList.said(label, in: words) == said, label) }
        // "Go to X" is over once X is open, not a page before.
        var way = MindTrail()
        way.begin("Open the display and text size page in Accessibility", opened: nil, now: 0)
        precondition(MindList.several("Open the display and text size page"))
        way.begin("Open the zoom page in Accessibility", opened: "Settings", now: 0)
        way.did(.tap(control("Accessibility", 0.5, 0.5)), trouble: nil)
        precondition(!way.arrived)
        way.did(.tap(control("Zoom, Off", 0.5, 0.4)), trouble: nil)
        precondition(way.arrived)
        way.stood()
        precondition(!way.arrived)
        way.begin("Go back", opened: nil, now: 0)
        way.did(.tap(back), trouble: nil)
        precondition(way.back && way.single)
        way.begin("Turn on Zoom", opened: nil, now: 0)
        way.did(.tap(control("Zoom, Off", 0.5, 0.4)), trouble: nil)
        precondition(!way.arrived)
        let row = menu.rows[0], other = menu.rows[1]
        precondition(MindList.agree((row, 0.6), (row, 0.92)) && !MindList.agree((row, 0.78), (row, 0.68)) && !MindList.agree((row, 0.6), (other, 0.95)) && !MindList.agree((row, 0.6), nil))
        // Its steps read like the ones from a picture. Money still needs a yes.
        let flip = MindStep.tap(on), buy = MindStep.tap(control("Buy, iPhone Duo", 0.5, 0.25))
        precondition(flip.say == "Turn off “True Tone”." && flip.move.name == "tap" && flip.move.arguments["x"] as? Double == 800 && buy.question(for: "Open the Duo page") != nil && MindStep.told("Done.").ends && MindStep.told("Done.").move.arguments["text"] as? String == "Done.")
        // Other words where the control should be: something covers it. A symbol has none.
        for (name, seen, fits) in [("Auto-Lock, Never", ["Auto-Lock", "Never"], true), ("Share", [], true), ("Software Update", ["Allow “Maps” to use", "your location?"], false), ("Learn more, iPhone Duo", ["Leam more"], true), ("Battery", ["Not Now"], false)] { precondition(ScreenRead.fits(name, seen) == fits, name) }
        for (words, way) in [("Clear the calculator.", Direct.keys("CC")), ("Tap on AC", .keys("C")), ("Type 89.", .keys("89")), ("press equals", .keys("=")), ("Tap 5", .keys("5"))] { precondition(Direct.read(words, calculator: true) == way, words) }
        for (words, way) in [("Tap learn more.", Direct.tap("learn more")), ("Tap the Done button please", .tap("done")), ("Click on the letter K", .tap("k")), ("Open Bluetooth settings", .page("Bluetooth", "prefs:root=Bluetooth"))] { precondition(Direct.read(words, calculator: false) == way, words) }
        for (words, name, on) in [("Turn on Dark Mode.", "Dark Mode", true), ("Switch to light mode", "Dark Mode", false), ("Turn Bluetooth off", "Bluetooth", false), ("Enable low power mode", "Low Power Mode", true)] {
            guard case .set(let setting, let to) = Direct.read(words, calculator: false) else { preconditionFailure(words) }
            precondition(setting.name == name && to == on && Gesture.page(setting.address).valid, words)
        }
        precondition(!Gesture.page("prefs:root=PASSCODE").valid)
        for (words, count) in [("Tap the letter A, then the letter B.", 2), ("Open Calculator and calculate 12 times 5", 2), ("Turn on Bluetooth and go home", 2), ("Tap A, B and C", 3)] {
            precondition(Direct.chain(words, calculator: false)?.count == count, "\(words): \(Direct.chain(words, calculator: false) ?? [])")
        }
        precondition(Direct.chain("Tap A, B and C", calculator: false)?.last?.way == .tap("c"))
        for words in ["Open Notes and write call the bank", "Find Sam and tell him I'm late", "Tap learn more", "Scroll down and tell me the price", "Tap search and type cats and dogs videos then open the best one"] { precondition(Direct.chain(words, calculator: false) == nil, words) }
        trail.begin("Tap A, then the letter B", opened: nil, now: 20)
        trail.did(press, trouble: nil)
        precondition(!trail.single)
        trail.did(press, trouble: nil)
        precondition(trail.single)
        precondition(OwnerWords.hangs("Scroll.") && !OwnerWords.hangs("Continue."))
        // These need eyes, or more than one step.
        for words in ["What does this say?", "Tap the second one", "Tap K and then M", "Turn on the lights", "What is 7", "What is the capital of France?", "Open Notes and write 12 plus 5", "Call 555 1234", "What is 5 divided by 0", "Turn it on", "Tap Continue until it is done", "What time is it in Tokyo?"] { precondition(Direct.read(words, calculator: true) == nil, words) }
        precondition(OwnerWords.mend("it's crawled down.") == "Scroll down." && OwnerWords.mend("Scroll down to the end") == "Scroll down to the end" && OwnerWords.mend("It's cold down here") == "It's cold down here")
        precondition(OwnerWords.core("the... Tap the letter A, then the letter B.") == "Tap the letter A, then the letter B.", OwnerWords.core("the... Tap the letter A, then the letter B."))
        precondition(OwnerWords.core("Clear the... calculator.") == "Clear the calculator.", OwnerWords.core("Clear the... calculator."))
        for text in [#"<tool_call>{"arguments":{"action_type":"click","coordinate":[[429,802]]}`"#, #"<tool_call>{"action_type": "click", "coordinate": [429, 802]"#] { precondition(MindStep(text)?.move.arguments["x"] != nil, text) }
        print("Passed model steps, typing, goodbyes and instant commands")
    }
}
