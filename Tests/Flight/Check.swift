import XCTest

@MainActor final class UI: XCTestCase {
    func open(_ args: String...) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = args
        app.launch()
        // Active states intentionally hide Settings. Wait for the relevant
        // view rather than requiring a hidden control in their AX tree.
        if !args.contains("--test-preview") {
            XCTAssertTrue(app.buttons["flight.settings"].firstMatch.waitForExistence(timeout: 12))
        }
        return app
    }
    @discardableResult
    func button(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let element = app.buttons[name].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 6), name)
        if !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable && element.isEnabled, name)
        return element
    }
    /// A row on the page behind Settings → Connection.
    func connection(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        button(app, "flight.settings").tap()
        button(app, "settings.connection").tap()
        return button(app, name)
    }
    func visible(_ app: XCUIApplication, _ text: String, _ why: String = "") {
        XCTAssertTrue(app.staticTexts[text].firstMatch.waitForExistence(timeout: 8), why.isEmpty ? text : why)
    }
    func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        image.name = "flight-" + name
        image.lifetime = .keepAlways
        add(image)
    }
    /// Coming back during a call is for answering. Only Stop ends it.
    func testAnsweringDuringCall() {
        let app = open("--test-paired", "--test-signed-in", "--test-preview", "asking")
        visible(app, "Allow this step?")
        XCTAssertTrue(app.staticTexts["flight.ask"].label.contains("Send “Running ten minutes late” to Sam"))
        button(app, "flight.deny")
        button(app, "flight.stop")
        capture(app, "asking")
        button(app, "flight.allow").tap()
        visible(app, "You said yes.")
        button(app, "flight.stop")
        app.terminate()

        let talk = open("--test-paired", "--test-signed-in", "--test-preview", "question")
        defer { talk.terminate() }
        visible(talk, "flight.said")
        XCTAssertTrue(talk.staticTexts["flight.said"].label.hasSuffix("Which one should I book?"))
        let field = talk.descendants(matching: .any)["flight.reply"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        XCTAssertFalse(talk.buttons["flight.send"].isEnabled)
        capture(talk, "question")
        field.tap()
        field.typeText("The later one")
        button(talk, "flight.send").tap()
        visible(talk, "You wrote: The later one")
        button(talk, "flight.stop").tap()
        button(talk, "flight.start")
    }

    func testPairingRecovery() {
        let app=open("--test-paired","--test-signed-in","--test-repair","--test-missing")
        defer {app.terminate()}
        // The check runs by itself when setup isn't finished.
        visible(app,"Pair this iPhone again")
        button(app,"flight.repair")
        capture(app,"reconnect")
        button(app,"flight.repair").tap()
        visible(app,"You’re all set")
        button(app,"flight.finish")
        XCTAssertFalse(app.buttons["flight.start"].exists)
    }
    /// A failure names itself, says what to do and offers a private report.
    func testFaultExplainsItself() {
        let app=open("--test-paired","--test-signed-in","--test-not-found")
        defer {app.terminate()}
        connection(app,"flight.guide").tap()
        // The guide starts at the AI in use.
        button(app,"flight.connect").tap()
        button(app,"flight.continue").tap()
        button(app,"flight.verify").tap()
        visible(app,"Controls aren’t running")
        XCTAssertTrue(app.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@","Step 1. Check that Developer Mode is on")).firstMatch.waitForExistence(timeout:6))
        let details=button(app,"flight.fault.details")
        XCTAssertTrue(details.label.contains("MD-31"))
        XCTAssertGreaterThanOrEqual(details.frame.height,44)
        capture(app,"fault")
        details.tap()
        let report=app.staticTexts["flight.fault.report"].firstMatch
        XCTAssertTrue(report.waitForExistence(timeout:6))
        XCTAssertTrue(report.label.contains("greeting no-answer port 49152"))
        XCTAssertTrue(app.buttons["flight.fault.guide"].exists || app.links["flight.fault.guide"].exists)
        button(app,"flight.fault.share")
        button(app,"flight.fault.copy").tap()
        XCTAssertTrue(app.buttons["Copied"].firstMatch.waitForExistence(timeout:4))
        capture(app,"report")
        button(app,"flight.fault.done").tap()
        button(app,"flight.verify").tap()
        visible(app,"You’re all set")
        XCTAssertFalse(app.buttons["flight.fault.details"].exists)
    }
    /// Help and privacy are part of the app, not pages of another project.
    func testHelpStaysInTheApp() {
        let app=open("--test-paired","--test-signed-in","--test-preview","waiting")
        visible(app,"One moment")
        visible(app,"No answer from the internet. Still trying.")
        capture(app,"waiting")
        app.terminate()
        let later=open("--test-paired","--test-signed-in")
        defer {later.terminate()}
        button(later,"flight.settings").tap()
        button(later,"settings.guide").tap()
        visible(later,"Local VPN")
        capture(later,"guide")
        button(later,"guide.MD-10").tap()
        visible(later,"Allow Local Network")
        XCTAssertTrue(later.descendants(matching:.any).matching(NSPredicate(format:"label BEGINSWITH %@","Step 1. Tap Open Settings")).firstMatch.waitForExistence(timeout:6))
        capture(later,"guide-topic")
        later.navigationBars.buttons.firstMatch.tap()
        later.navigationBars.buttons.firstMatch.tap()
        button(later,"settings.privacy").tap()
        visible(later,"What leaves this iPhone")
        capture(later,"privacy")
    }
    /// Choosing an AI, connecting it and picking a model come before pairing.
    func testIntroConnectsThenPairs() {
        let app = open("--test-key-works")
        defer { app.terminate() }
        visible(app,"Your iPhone,\nby voice")
        XCTAssertFalse(app.buttons["flight.start"].exists)
        XCTAssertFalse(app.buttons["flight.pair"].exists)
        XCTAssertFalse(app.buttons["flight.back"].exists)
        capture(app,"guest")
        button(app,"flight.help").tap()
        button(app,"flight.done")
        capture(app,"help")
        button(app,"flight.done").tap()
        // OpenRouter explains itself before anything is asked of it.
        button(app,"intro.router").tap()
        XCTAssertEqual(button(app,"flight.connect").label,"Connect OpenRouter")
        button(app,"flight.connect").tap()
        visible(app,"Connect OpenRouter")
        button(app,"router.paste")
        capture(app,"openrouter")
        button(app,"flight.back").tap()
        // Leaving ChatGPT's page connects nothing.
        button(app,"intro.skydive").tap()
        button(app,"flight.connect").tap()
        capture(app,"skydive")
        button(app,"router.signin").tap()
        button(app,"test.closeLogin").tap()
        button(app,"router.other").tap()
        XCTAssertEqual(app.buttons["intro.skydive"].value as? String,"Not connected")
        button(app,"intro.mix").tap()
        button(app,"flight.connect").tap()
        visible(app,"Connect Claude")
        capture(app,"claude")
        button(app,"router.paste").tap()
        visible(app,"Claude is connected")
        capture(app,"connected")
        button(app,"flight.continue").tap()
        visible(app,"Pick your model")
        XCTAssertTrue(app.buttons["model.claude-sonnet-5-6"].isSelected)
        button(app,"model.claude-opus-5-6").tap()
        XCTAssertTrue(app.buttons["model.claude-opus-5-6"].isSelected)
        capture(app,"models")
        button(app,"flight.continue").tap()
        button(app,"flight.pair")
        capture(app,"pair")
        button(app,"flight.back").tap()
        visible(app,"Pick your model")
        XCTAssertTrue(app.buttons["model.claude-opus-5-6"].isSelected)
        button(app,"flight.continue").tap()
        button(app,"flight.pair").tap()
        visible(app,"You’re all set")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label CONTAINS %@","Claude Opus 5.6")).firstMatch.exists)
        capture(app,"done")
        button(app,"flight.finish").tap()
        button(app,"flight.start")
    }
    /// A failed sign-in to another AI leaves a finished setup alone.
    func testDeniedSignInKeepsSetup() {
        let app = open("--test-paired","--test-signed-in","--test-login-denied")
        defer { app.terminate() }
        visible(app,"You’re all set")
        button(app,"flight.finish").tap()
        button(app,"flight.settings").tap()
        button(app,"settings.brain").tap()
        button(app,"ai.router").tap()
        button(app,"router.signin").tap()
        button(app,"test.closeLogin").tap()
        visible(app,"OpenRouter needs attention")
        XCTAssertEqual(button(app,"flight.connect").label,"Connect OpenRouter")
        capture(app,"denied")
        button(app,"flight.dismiss").tap()
        visible(app,"Ready when you are")
        button(app,"flight.start")
    }
    func testRefusedKeyAndRoutedModels() {
        let app = open()
        button(app,"flight.connect").tap()
        button(app,"router.paste").tap()
        visible(app,"router.trouble")
        XCTAssertEqual(app.staticTexts["router.trouble"].label,"Claude didn’t accept that key.")
        capture(app,"refused")
        app.terminate()

        let routed = open("--test-key-works")
        defer { routed.terminate() }
        button(routed,"intro.router").tap()
        button(routed,"flight.connect").tap()
        button(routed,"router.paste").tap()
        visible(routed,"OpenRouter is connected")
        button(routed,"flight.continue").tap()
        XCTAssertTrue(button(routed,"model.openai/gpt-6.1-terra").isSelected)
        capture(routed,"models-routed")
        button(routed,"models.all").tap()
        let find = routed.textFields["models.find"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 6))
        find.tap()
        find.typeText("acme")
        capture(routed,"models-all")
        routed.buttons.matching(NSPredicate(format:"label BEGINSWITH %@","seer")).firstMatch.tap()
        XCTAssertTrue(button(routed,"model.acme/seer").isSelected)
        // Disconnecting starts over.
        button(routed,"flight.back").tap()
        XCTAssertEqual(routed.buttons["intro.router"].value as? String,"Connected")
        XCTAssertEqual(button(routed,"flight.connect").label,"Continue with OpenRouter")
    }
    func testKeyboardChoice() {
        let app = open("--test-paired", "--test-signed-in")
        button(app, "flight.settings").tap()
        button(app, "flight.keyboard").tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Turkish")
        button(app, "Turkish Q (PC)")
        capture(app, "keyboard-search")
        button(app, "Turkish Q (PC)").tap()
        XCTAssertTrue(button(app, "flight.keyboard").label.contains("Turkish Q (PC)"))
        button(app, "flight.keyboard").tap()
        button(app, "On-screen keyboard").tap()
        XCTAssertTrue(button(app, "flight.keyboard").label.contains("On-screen keyboard"))
    }

    /// The choice, what it means and the model behind it have to agree.
    func testChoosingYourAI() {
        let app = open("--test-paired", "--test-signed-in")
        button(app, "flight.settings").tap()
        button(app, "settings.brain").tap()
        // Claude is the one chosen at first.
        button(app, "ai.skydive").tap()
        visible(app, "OpenAI hears you and sees your screen.")
        capture(app, "ai-skydive")
        button(app, "ai.mix").tap()
        visible(app, "Balanced")
        capture(app, "ai-mix")
        app.sliders["ai.tradeoff"].adjust(toNormalizedSliderPosition: 0)
        visible(app, "Fastest")
        app.sliders["ai.tradeoff"].adjust(toNormalizedSliderPosition: 1)
        visible(app, "Most careful")
        app.swipeUp()
        capture(app, "ai-mix-lower")
        button(app, "ai.hands").tap()
        visible(app, "Tested on an iPhone screen")
        capture(app, "ai-models")
        app.navigationBars["Sees and taps"].buttons.firstMatch.tap()
        button(app, "ai.advanced").tap()
        button(app, "ai.model.test").tap()
        let elapsed = 1.2.formatted(.number.precision(.fractionLength(1)))
        visible(app, "Hit the target in \(elapsed) s.")
        capture(app, "ai-advanced")
        // Half a sentence of JSON is left out rather than sent.
        let json = app.descendants(matching: .any)["ai.json"].firstMatch
        for _ in 0..<3 where !json.isHittable { app.swipeUp() }
        json.tap()
        json.typeText("{\"top_p\":")
        visible(app, "Not valid JSON yet, so it’s left out.")
        json.typeText("0.9}")
        XCTAssertTrue(app.staticTexts["Not valid JSON yet, so it’s left out."].waitForNonExistence(timeout: 4))
        app.swipeDown()
        app.swipeUp()
        capture(app, "ai-advanced-lower")
        app.navigationBars["Advanced"].buttons.firstMatch.tap()
        visible(app, "1 changed")
        app.navigationBars["Your AI"].buttons.firstMatch.tap()
        XCTAssertTrue(button(app, "settings.brain").label.contains("Claude"))
        capture(app, "ai-settings")
        // One that isn't connected yet explains itself first.
        button(app, "settings.brain").tap()
        button(app, "ai.router").tap()
        visible(app, "Connect OpenRouter")
        button(app, "router.done").tap()
        // Looking at it changed nothing.
        button(app, "flight.settings").tap()
        XCTAssertTrue(button(app, "settings.brain").label.contains("Claude"))
    }
    func testForegroundTouch() {
        let app = open("--test-paired")
        defer { app.terminate() }
        button(app,"flight.settings").tap()
        capture(app,"settings")
        button(app,"settings.connection").tap()
        button(app,"flight.test").tap()
        button(app,"Test one tap")
        capture(app,"tap")
        button(app,"Test one tap").tap()
        visible(app,"No verified tap","A positive transport response is not an actual tap")
        button(app,"Test one tap").tap()
        visible(app,"Testing")
        button(app,"Cancel").tap()
        visible(app,"Test stopped")
        button(app,"Test one tap").tap()
        visible(app,"Testing")
        app.images["Local touch target"].firstMatch.tap()
        visible(app,"Touch verified","Only the actual event can confirm")
        capture(app,"target")
        app.navigationBars["Test one tap"].buttons.firstMatch.tap()
        // An AI still has to be connected.
        button(app,"flight.connect")
    }
    func testCheckCannotStartSharing() {
        let app = open("--test-paired","--test-signed-in")
        defer { app.terminate() }
        if app.buttons["flight.skip"].exists { button(app,"flight.skip").tap() }
        connection(app,"flight.check").tap()
        visible(app,"Connection works")
        button(app,"flight.start")
        XCTAssertFalse(app.buttons["flight.stop"].exists)
        XCTAssertFalse(app.staticTexts["Share your screen"].exists)
    }
    func testErrorRecoveryAndSharingCancel() {
        let app = open("--test-paired","--test-signed-in","--test-error")
        defer { app.terminate() }
        if app.buttons["flight.skip"].exists { button(app,"flight.skip").tap() }
        if app.buttons["flight.dismiss"].exists {button(app,"flight.dismiss").tap()}
        visible(app,"Ready when you are")
        button(app,"flight.start")
        capture(app,"ready")
        button(app,"flight.start").tap()
        visible(app,"Share your screen")
        capture(app,"sharing")
        let settings = app.buttons["flight.settings"].firstMatch
        XCTAssertTrue(!settings.exists || !settings.isHittable)
        button(app,"flight.stop").tap()
        button(app,"flight.start")
    }
}
