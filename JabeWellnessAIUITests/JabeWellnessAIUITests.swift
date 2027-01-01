//
//  JabeWellnessAIUITests.swift
//  JabeWellnessAIUITests
//
//  Created by Joel Reamosio Abelarde on 5/13/26.
//

import XCTest

final class JabeWellnessAIUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    // xcodebuild resets the app's container between separate -only-testing invocations,
    // so onboarding can reappear even though hasSeenOnboarding was already set in a prior run.
    private func dismissOnboardingIfPresent(_ app: XCUIApplication) {
        let skipButton = app.buttons["Skip"]
        if skipButton.waitForExistence(timeout: 3) {
            skipButton.tap()
        } else {
            let getStarted = app.buttons["Get Started"]
            if getStarted.waitForExistence(timeout: 2) { getStarted.tap() }
        }
    }

    // Since 1.0.6 a chat left open by an earlier run comes back on launch. "+" moves it to History,
    // so a test that counts reply bubbles starts from an empty chat (the chat list only loads the
    // bubbles near the screen, so a long restored chat made those counts unreliable).
    private func startFromAnEmptyChat(_ app: XCUIApplication) {
        let plus = app.buttons["New chat"]
        if plus.waitForExistence(timeout: 30) { plus.tap() }
    }

    @MainActor
    func testChatSendAndNavigateTabs() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)
        startFromAnEmptyChat(app)

        let textView = app.textViews.firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 5), "Chat text editor should exist")
        textView.tap()
        textView.typeText("I'm feeling really anxious about my job interview tomorrow")

        // SF Symbol "arrow.up" gets the default accessibility label "Up"; the "+" button is labelled "New chat"
        // History: this test passed while chat was returning HTTP 401, twice. First it waited on
        // staticTexts["Jabe"] (the nav header, always on screen). Then it accepted any text of 60+
        // characters that lacked three old failure phrases, and the current failure messages
        // (about 71 characters, reworded) matched that. Now the app tags every assistant bubble
        // "chatReply", or "chatReplyFailed" when the text is one of AIService.failureMessages,
        // so nothing here depends on wording. A unit test pins those identifiers to the messages.
        let replies = app.staticTexts.matching(identifier: "chatReply")
        let failures = app.staticTexts.matching(identifier: "chatReplyFailed")

        // Count after sending, so an older saved chat's bubbles are not mistaken for the answer.
        let before = replies.count + failures.count
        app.buttons["Up"].tap()

        let arrived = NSPredicate { _, _ in replies.count + failures.count > before }
        let wait = XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(predicate: arrived, object: nil)], timeout: 40)
        XCTAssertEqual(wait, .completed,
            "No assistant reply appeared within 40 seconds.\n\(app.debugDescription)")

        XCTAssertEqual(failures.count, 0,
            "Chat returned an error message instead of a reply: "
            + "\"\(failures.firstMatch.exists ? failures.firstMatch.label : "?")\". "
            + "On a simulator this usually means the Worker refused the dev bypass secret (HTTP 401) — "
            + "check SecretsStore.swift matches the Worker's DEV_BYPASS_SECRET.")
        XCTAssertGreaterThan(replies.count, 0, "A genuine AI reply should be on screen")

        app.buttons["New chat"].tap()

        app.tabBars.buttons["Insights"].tap()
        app.tabBars.buttons["Exercises"].tap()
        app.tabBars.buttons["Journal"].tap()
        app.tabBars.buttons["Settings"].tap()
        app.tabBars.buttons["Chat"].tap()
    }

    @MainActor
    func testHistoryShowsSavedSessions() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)
        startFromAnEmptyChat(app)

        let textView = app.textViews.firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 5), "Chat text editor should exist")
        textView.tap()
        textView.typeText("Just checking in, feeling okay today")
        app.buttons["Up"].tap()
        XCTAssertTrue(app.staticTexts["Jabe"].firstMatch.waitForExistence(timeout: 20), "AI reply bubble should appear")
        app.buttons["New chat"].tap()

        app.tabBars.buttons["Insights"].tap()
        let historyRow = app.staticTexts["Chat History"].firstMatch
        XCTAssertTrue(historyRow.waitForExistence(timeout: 5), "Chat History row should exist on Insights")
        historyRow.tap()

        let firstCell = app.cells.firstMatch
        XCTAssertTrue(firstCell.waitForExistence(timeout: 5), "History should list the session just saved")
        firstCell.tap()
    }

    // Until 1.0.6 the open chat lived only in memory: closing the app before tapping "+" lost it.
    // This sends a message (checking "+" is disabled while Jabe replies and comes back after), closes
    // the app, then checks the chat is back after relaunch, that "+" empties the chat,
    // and that the emptied chat stays empty after another relaunch. It needs no AI reply, so it
    // passes with or without a working Worker secret.
    @MainActor
    func testOpenChatSurvivesTheAppClosing() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        let text = "Relaunch check \(UUID().uuidString.prefix(8))"
        let textView = app.textViews.firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 30), "Chat text editor should exist")
        textView.tap()
        textView.typeText(text)
        app.buttons["Up"].tap()

        // "+" is disabled while Jabe is replying. Its state and the screenshot are read first, then the
        // replies are counted: if none has arrived yet, both were taken while Jabe was still replying.
        let plus = app.buttons["New chat"]
        let anyReply = app.staticTexts.matching(NSPredicate(format: "identifier IN %@", ["chatReply", "chatReplyFailed"]))
        let plusEnabledWhileReplying = plus.isEnabled
        attach(app, "open-chat-0-plus-while-replying")
        if anyReply.count == 0 {
            XCTAssertFalse(plusEnabledWhileReplying, "\"+\" should be disabled while Jabe is replying")
        } else {
            add(XCTAttachment(string: "The reply arrived before \"+\" could be read; the disabled check was skipped."))
        }
        XCTAssertTrue(anyReply.firstMatch.waitForExistence(timeout: 40), "A reply or an error message should arrive")
        XCTAssertTrue(plus.isEnabled, "\"+\" should come back once the reply or error message arrives")

        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 5), "The sent message should be on screen")
        attach(app, "open-chat-1-sent")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 30),
                      "The open chat should come back after the app closes.\n\(app.debugDescription)")
        // The text is in the accessibility tree while the splash is still fading out; wait until it is
        // really on screen so the screenshot shows the restored chat.
        let onScreen = NSPredicate(format: "isHittable == true")
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: onScreen, object: app.staticTexts[text])], timeout: 10)
        attach(app, "open-chat-2-restored-after-relaunch")

        app.buttons["New chat"].tap()
        XCTAssertFalse(app.staticTexts[text].waitForExistence(timeout: 2), "\"+\" should empty the chat")
        attach(app, "open-chat-3-after-plus")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 30), "Chat text editor should exist")
        XCTAssertFalse(app.staticTexts[text].waitForExistence(timeout: 3),
                       "A chat moved to History by \"+\" must not be restored again")
        attach(app, "open-chat-4-relaunch-after-plus")
    }

    // Reported 2026-12-27: "I'm so angry at work", then "I made pancakes", showed Angry on BOTH bubbles.
    // Each message now shows the mood found in that message, so the second one reads Neutral. The header
    // shows only an emoji, so a "Neutral" label on screen can only be a message's mood tag. It needs no
    // AI reply, so it passes with or without a working Worker secret.
    @MainActor
    func testEachMessageShowsItsOwnMoodTag() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)
        startFromAnEmptyChat(app)

        let textView = app.textViews.firstMatch
        let anyReply = app.staticTexts.matching(NSPredicate(format: "identifier IN %@", ["chatReply", "chatReplyFailed"]))
        for (index, text) in ["I'm so angry at work", "I made pancakes"].enumerated() {
            XCTAssertTrue(textView.waitForExistence(timeout: 30), "Chat text editor should exist")
            textView.tap()
            textView.typeText(text)
            app.buttons["Up"].tap()
            let arrived = NSPredicate { _, _ in anyReply.count > index }
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: arrived, object: nil)], timeout: 40),
                           .completed, "A reply or an error message should arrive after message \(index + 1)")
        }

        XCTAssertTrue(app.staticTexts["I made pancakes"].waitForExistence(timeout: 5))
        attach(app, "mood-tag-each-message")
        // Since tag correction (1.0.6) each tag on the user's own message is a button read as "Mood, <mood>".
        XCTAssertTrue(moodTag(app, "Angry").exists, "The first message should be tagged Angry")
        XCTAssertTrue(moodTag(app, "Neutral").exists,
                      "The second message has no feeling words and should be tagged Neutral, not Angry")
        XCTAssertEqual(moodTags(app, "Angry").count, 1, "Only the first message is Angry")
    }

    // The mood tag on the user's own message is a button (VoiceOver: "Mood, Angry").
    private func moodTags(_ app: XCUIApplication, _ mood: String) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier == 'moodTag' AND label == %@", "Mood, \(mood)"))
    }
    private func moodTag(_ app: XCUIApplication, _ mood: String) -> XCUIElement { moodTags(app, mood).firstMatch }

    // Tag correction (1.0.6): tap the tag on your message, choose Sad, the tag reads Sad. The tap area
    // is at least 44 points tall. It needs no AI reply, so it passes with or without a working Worker secret.
    @MainActor
    func testTappingAMoodTagCorrectsIt() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)
        startFromAnEmptyChat(app)

        let textView = app.textViews.firstMatch
        XCTAssertTrue(textView.waitForExistence(timeout: 30), "Chat text editor should exist")
        textView.tap()
        textView.typeText("I'm so angry at work")
        app.buttons["Up"].tap()
        let anyReply = app.staticTexts.matching(NSPredicate(format: "identifier IN %@", ["chatReply", "chatReplyFailed"]))
        XCTAssertTrue(anyReply.firstMatch.waitForExistence(timeout: 40), "A reply or an error message should arrive")

        let angry = moodTag(app, "Angry")
        XCTAssertTrue(angry.waitForExistence(timeout: 5), "The message should be tagged Angry.\n\(app.debugDescription)")
        XCTAssertGreaterThanOrEqual(angry.frame.height, 44, "The tag's tap area should be at least 44 points tall")
        attach(app, "tag-correction-1-before")
        angry.tap()

        let sad = app.buttons["Sad"].firstMatch
        XCTAssertTrue(sad.waitForExistence(timeout: 5), "The menu should list Sad.\n\(app.debugDescription)")
        attach(app, "tag-correction-2-menu-open")
        sad.tap()

        XCTAssertTrue(moodTag(app, "Sad").waitForExistence(timeout: 5), "The tag should now read Sad")
        XCTAssertFalse(moodTag(app, "Angry").exists, "The Angry tag should be gone")
        attach(app, "tag-correction-3-after")
    }

    // The trial anchor moved from UserDefaults to the Keychain and the purchased flag is now
    // re-derived from StoreKit entitlements. Both feed the Settings row and the paywall, so
    // this guards that a fresh install still lands in a working trial rather than locked out.
    @MainActor
    // Until 2026-08-18 the $3.99 purchase unlocked nothing: no feature consulted
    // entitlement. These pin both directions of the gate.

    // A locked user must be able to REACH the paywall from a premium feature. Before
    // the gate, showPaywall was set only from Settings and its sheet was attached only
    // to Settings, so a tap anywhere else would have flipped a flag and shown nothing.
    func testLockedUserTappingAPremiumFeatureGetsThePaywall() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-jabeForceLocked"]
        app.launch()
        dismissOnboardingIfPresent(app)

        // The splash runs ~3.8s before MainTabView exists; tapping straight away finds no tab bar.
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Insights"].tap()

        let lock = app.buttons["premiumLock"].firstMatch
        XCTAssertTrue(lock.waitForExistence(timeout: 10),
                      "Premium surfaces should be locked when the user is not entitled")

        lock.tap()

        XCTAssertTrue(app.staticTexts["Jabe Premium"].waitForExistence(timeout: 10),
                      "Tapping a locked premium feature should open the paywall from a non-Settings tab")
    }

    // Breathing runs on its fixed timer with the microphone off (the default), and Pause, Resume and End
    // are on screen. No chat message is sent, so this does not use the AI service. The screenshots are
    // attached to the result bundle for the task log.
    func testBreathingRunsOnTheTimerWithoutTheMicrophone() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "The Exercises list should show Paced Breathing")
        row.tap()
        dismissBreathingGuideIfPresent(app)

        let start = app.buttons["breathingStart"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Breathing should open on its setup screen")
        XCTAssertTrue(app.staticTexts["breathingSafety"].exists, "The stop-any-time line should be on screen")
        XCTAssertFalse(app.otherElements["breathingMicIndicator"].exists, "The microphone is off by default")
        attach(app, "1-setup")

        start.tap()
        let circle = app.otherElements["breathingCircle"]
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        let breatheIn = NSPredicate(format: "value BEGINSWITH 'Breathe in'")
        expectation(for: breatheIn, evaluatedWith: circle)
        waitForExpectations(timeout: 8)
        XCTAssertFalse(app.otherElements["breathingMicIndicator"].exists, "No microphone unless chosen")
        attach(app, "2-breathe-in")

        let breatheOut = NSPredicate(format: "value BEGINSWITH 'Breathe out'")
        expectation(for: breatheOut, evaluatedWith: circle)
        waitForExpectations(timeout: 6)
        attach(app, "3-breathe-out")

        app.buttons["breathingPauseResume"].tap()
        XCTAssertTrue(app.buttons["breathingEnd"].exists, "End stays available while paused")
        XCTAssertEqual(circle.value as? String, "Paused")
        attach(app, "4-paused")

        app.buttons["breathingEnd"].tap()
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 5), "End returns to the setup screen")

        // Choosing detection explains the microphone before any system prompt (unless access was already given).
        app.switches["breathingMicToggle"].firstMatch.tap()
        let notNow = app.buttons["breathingMicNotNow"]
        if notNow.waitForExistence(timeout: 5) {
            attach(app, "5-mic-explainer")
            notNow.tap()
        }
    }

    // Choosing breathing activity detection: explanation, then the system prompt, then the timer runs whether
    // or not the simulator has a working microphone. Pause must take the microphone indicator away.
    func testBreathingMicrophoneIsOptionalAndNeverHoldsUpTheTimer() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        dismissBreathingGuideIfPresent(app)
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 10))

        app.buttons["Natural"].tap()
        app.switches["breathingMicToggle"].firstMatch.tap()
        let proceed = app.buttons["breathingMicContinue"]
        if proceed.waitForExistence(timeout: 5) {
            proceed.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        attach(app, "6-setup-natural-mic-chosen")

        app.buttons["breathingStart"].tap()
        let circle = app.otherElements["breathingCircle"]
        expectation(for: NSPredicate(format: "value BEGINSWITH 'Breathe naturally'"), evaluatedWith: circle)
        waitForExpectations(timeout: 8)                                    // the timer never waits for the microphone
        let indicator = app.otherElements["breathingMicIndicator"]
        attach(app, indicator.exists ? "7-running-mic-on" : "7-running-mic-unavailable")

        app.buttons["breathingPauseResume"].tap()
        XCTAssertFalse(indicator.exists, "Pause turns the microphone off")
        app.buttons["breathingEnd"].tap()
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 5))
        attach(app, "8-after-end")
    }

    // The airflow figure under the controls, caught part-way through an in-breath and an out-breath so the
    // path and its arrows are on screen. Run once normally and once with Reduce Motion on (still arrows and the
    // phase label). Pause and End must stay on screen. No chat message is sent.
    func testBreathingAirflowFigureFollowsTheTimer() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        dismissBreathingGuideIfPresent(app)
        let start = app.buttons["breathingStart"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()

        let circle = app.otherElements["breathingCircle"]
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        // The last second of the phase: the path has reached both lungs and is not yet fading.
        XCTAssertTrue(waitForValue(circle, "Breathe in, 1 second left", timeout: 10))
        attach(app, "airflow-in")
        XCTAssertTrue(app.buttons["breathingPauseResume"].isHittable, "Pause stays on screen with the figure")
        XCTAssertTrue(app.buttons["breathingEnd"].isHittable, "End stays on screen with the figure")

        XCTAssertTrue(waitForValue(circle, "Breathe out, 1 second left", timeout: 8))
        attach(app, "airflow-out")

        app.buttons["breathingPauseResume"].tap()
        attach(app, "airflow-paused")
        app.buttons["breathingEnd"].tap()
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 5))
    }

    // The real-breathing video in the figure (Joel, 2026-12-07) at Standard, Slower and Natural, caught mid-breath
    // for the task log's screenshots. Pause and End stay on screen. No chat message is sent.
    func testBreathingFigureShowsTheVideoAtEveryPace() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        dismissBreathingGuideIfPresent(app)
        let circle = app.otherElements["breathingCircle"]

        for (pace, inValue, outValue) in [("Standard", "Breathe in, 2 seconds left", "Breathe out, 2 seconds left"),
                                          ("Slower", "Breathe in, 2 seconds left", "Breathe out, 2 seconds left")] {
            XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 10))
            app.segmentedControls["breathingPace"].buttons[pace].tap()
            app.buttons["breathingStart"].tap()
            XCTAssertTrue(waitForValue(circle, inValue, timeout: 10), "\(pace): breathe in")
            attach(app, "figure-\(pace.lowercased())-in")
            XCTAssertTrue(app.buttons["breathingPauseResume"].isHittable, "Pause stays on screen with the video")
            XCTAssertTrue(waitForValue(circle, outValue, timeout: 8), "\(pace): breathe out")
            attach(app, "figure-\(pace.lowercased())-out")
            app.buttons["breathingEnd"].tap()
        }

        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 10))
        app.segmentedControls["breathingPace"].buttons["Natural"].tap()
        app.buttons["breathingStart"].tap()
        let natural = NSPredicate(format: "value BEGINSWITH 'Breathe naturally'")
        expectation(for: natural, evaluatedWith: circle)
        waitForExpectations(timeout: 8)
        sleep(2)
        attach(app, "figure-natural")
        XCTAssertTrue(app.buttons["breathingEnd"].isHittable, "End stays on screen with the video")
        app.buttons["breathingEnd"].tap()
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 5))
    }

    // The coaches (2026-12-06): nothing preselected, pick Alex, the timer runs with her bar on screen and the
    // Voice switch mutes her without stopping the timer. Then the same with Jabe. No chat message is sent.
    func testBreathingCoachesSpeakOnThePacedTimer() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        dismissBreathingGuideIfPresent(app)
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["breathingPickCoachQuestion"].exists, "The coach choice is on the setup screen")
        XCTAssertFalse(app.switches["breathingVoiceToggle"].exists, "Nothing is preselected")
        attach(app, "coach-1-setup-no-pick")

        app.buttons["breathingPickAlex"].tap()
        let voiceSwitch = app.switches["breathingVoiceToggle"].firstMatch
        XCTAssertTrue(voiceSwitch.waitForExistence(timeout: 5))
        app.swipeUp()
        attach(app, "coach-2-alex-picked")

        app.buttons["breathingStart"].tap()
        let circle = app.otherElements["breathingCircle"]
        XCTAssertTrue(app.otherElements["breathingCoachBar"].waitForExistence(timeout: 5), "Alex's bar shows while running")
        XCTAssertTrue(waitForValue(circle, "Breathe in, 2 seconds left", timeout: 10))
        attach(app, "coach-3-alex-running")

        // The setup card's switch is gone while a session runs; the coach bar has its own with the same id.
        // Look it up again now instead of reusing the setup-card element.
        let runningVoice = app.switches["breathingVoiceToggle"].firstMatch
        XCTAssertTrue(runningVoice.waitForExistence(timeout: 5), "The coach bar's Voice switch is on screen while running")
        // Tap the switch itself (its right end); a tap on the middle of the row lands on the label.
        runningVoice.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(runningVoice.value as? String, "0", "The Voice switch turns the coach off")
        XCTAssertTrue(waitForValue(circle, "Breathe out, 2 seconds left", timeout: 8), "Muting never stops the timer")
        attach(app, "coach-4-alex-muted")
        runningVoice.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()   // back on (remembered)
        XCTAssertEqual(runningVoice.value as? String, "1")

        app.buttons["breathingEnd"].tap()
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 5))
        app.buttons["breathingPickJabe"].tap()
        app.buttons["breathingStart"].tap()
        XCTAssertTrue(waitForValue(circle, "Breathe in, 2 seconds left", timeout: 10))
        attach(app, "coach-5-jabe-running")
        app.buttons["breathingEnd"].tap()

        // With detection on, the coach speaks too (option B, 2026-12-08); the timer runs the same.
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 5))
        app.switches["breathingMicToggle"].firstMatch.tap()
        let proceed = app.buttons["breathingMicContinue"]
        if proceed.waitForExistence(timeout: 3) {
            proceed.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        app.buttons["breathingStart"].tap()
        XCTAssertTrue(waitForValue(circle, "Breathe in, 2 seconds left", timeout: 10))
        // Joel, 2026-12-08: the "Microphone on" bar and the coach bar stack cleanly, also after a scroll.
        let micBar = app.otherElements["breathingMicIndicator"].firstMatch
        let coachBar = app.otherElements["breathingCoachBar"].firstMatch
        XCTAssertTrue(micBar.waitForExistence(timeout: 5))
        XCTAssertTrue(coachBar.exists)
        XCTAssertLessThanOrEqual(micBar.frame.maxY, coachBar.frame.minY, "mic bar \(micBar.frame) over coach bar \(coachBar.frame)")
        attach(app, "coach-6-jabe-mic-on")
        app.swipeUp()
        XCTAssertLessThanOrEqual(micBar.frame.maxY, coachBar.frame.minY, "after a scroll: \(micBar.frame) / \(coachBar.frame)")
        XCTAssertTrue(app.buttons["Turn off the microphone"].firstMatch.isHittable, "Turn off is covered")
        XCTAssertTrue(app.switches["breathingVoiceToggle"].firstMatch.isHittable, "Voice switch is covered")
        attach(app, "coach-7-jabe-mic-on-scrolled")
        // The simulator's microphone hears silence, so once the first "Breathe in" ends the message shows.
        app.swipeDown()
        XCTAssertTrue(waitForValue(circle, "Breathe out, 2 seconds left", timeout: 8))
        attach(app, "coach-8-not-detected")
        app.buttons["breathingEnd"].tap()
    }

    // The "How it works" guide (2026-12-07): it shows on the first open with Joel's video in place of round 3's
    // stick figure, the step words follow the video (Breathe in, then Breathe out), Skip closes it, and the
    // How it works button opens it again only while no session runs. No chat message is sent.
    func testBreathingGuideShowsTheVideoAndCanBeReopened() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        let heading = app.staticTexts["breathingGuideHeading"]
        if !heading.waitForExistence(timeout: 5) {
            app.buttons["breathingHowItWorks"].tap()                       // already seen once: open it by hand
        }
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "The How it works guide should show")
        // The video itself is decorative (hidden from VoiceOver); the screenshots show it.
        let step = app.otherElements["breathingGuideStep"]
        XCTAssertTrue(step.waitForExistence(timeout: 5))
        expectation(for: NSPredicate(format: "label BEGINSWITH 'Breathe in.'"), evaluatedWith: step)
        waitForExpectations(timeout: 8)
        attach(app, "guide-1-breathe-in")
        expectation(for: NSPredicate(format: "label BEGINSWITH 'Breathe out.'"), evaluatedWith: step)
        waitForExpectations(timeout: 8)
        attach(app, "guide-2-breathe-out")

        app.buttons["breathingGuideSkip"].tap()
        let start = app.buttons["breathingStart"]
        XCTAssertTrue(start.waitForExistence(timeout: 5), "Skip returns to the setup screen")
        XCTAssertTrue(app.buttons["breathingHowItWorks"].exists, "How it works is there before Start")
        start.tap()
        let circle = app.otherElements["breathingCircle"]
        XCTAssertTrue(waitForValue(circle, "Breathe in, 1 second left", timeout: 10))
        XCTAssertFalse(app.buttons["breathingHowItWorks"].exists, "How it works is hidden while a session runs")
        attach(app, "guide-3-lungs-in")
        XCTAssertTrue(waitForValue(circle, "Breathe out, 1 second left", timeout: 8))
        attach(app, "guide-4-lungs-out")
        app.buttons["breathingEnd"].tap()
        XCTAssertTrue(app.buttons["breathingHowItWorks"].waitForExistence(timeout: 5), "How it works is back after End")
        app.buttons["breathingHowItWorks"].tap()
        XCTAssertTrue(heading.waitForExistence(timeout: 5), "The guide opens again from the button")
        app.buttons["breathingGuideDone"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
    }

    // The rewards (Joel, 2026-12-08), in light and dark: "How do you feel right now?" on the setup screen; a Slower
    // session run to the end; then the 7-day badge, "How do you feel now?" and the mood change line on the finished
    // screen. The streak is set to 6 days ending yesterday through launch arguments (the argument domain of
    // UserDefaults sits in front of the app's own saved values for this launch only). No chat message is sent.
    func testBreathingRewardsShowTheBadgeAndTheMoodChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        let c = calendar.dateComponents([.year, .month, .day], from: yesterday)
        let lastDay = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)

        for scheme in ["light", "dark"] {
            let app = XCUIApplication()
            app.launchArguments += ["-breathingStreakCurrent", "6", "-breathingStreakLongest", "6",
                                    "-breathingStreakTotalDays", "6", "-breathingStreakLastDay", lastDay,
                                    "-colorSchemePreference", scheme]
            app.launch()
            dismissOnboardingIfPresent(app)

            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
            app.tabBars.buttons["Exercises"].tap()
            let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            row.tap()
            dismissBreathingGuideIfPresent(app)

            XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["How do you feel right now?"].exists, "The before question is on the setup screen")
            XCTAssertFalse(app.staticTexts["breathingMilestoneBadge"].exists, "No badge before a session")
            app.buttons["breathingMoodBeforeAnxious"].tap()
            XCTAssertTrue(app.buttons["breathingMoodBeforeAnxious"].isSelected)
            attach(app, "rewards-\(scheme)-1-setup-mood-before")

            app.segmentedControls["breathingPace"].buttons["Slower"].tap()
            app.buttons["breathingStart"].tap()
            let circle = app.otherElements["breathingCircle"]
            XCTAssertTrue(circle.waitForExistence(timeout: 5))
            XCTAssertFalse(app.staticTexts["How do you feel right now?"].exists, "No mood question while running")
            XCTAssertTrue(waitForValue(circle, "Well done", timeout: 20), "The Slower session runs to the end")

            let badge = app.staticTexts["breathingMilestoneBadge"]
            XCTAssertTrue(badge.waitForExistence(timeout: 5), "The 7-day badge shows on the finished screen")
            XCTAssertTrue(badge.label.contains("7-day badge") && badge.label.contains("7 days of breathing in a row"),
                          badge.label)
            XCTAssertTrue(app.staticTexts["breathingStreak"].label == "🔥 7-day breathing streak")
            XCTAssertTrue(app.staticTexts["How do you feel now?"].exists, "The after question is on the finished screen")
            XCTAssertFalse(app.staticTexts["breathingMoodChange"].exists, "No change line until after is answered")
            attach(app, "rewards-\(scheme)-2-finished-badge")

            app.buttons["breathingMoodAfterNeutral"].tap()
            let change = app.staticTexts["breathingMoodChange"]
            XCTAssertTrue(change.waitForExistence(timeout: 5))
            XCTAssertEqual(change.label, "You feel a little better and calmer than before.")
            attach(app, "rewards-\(scheme)-3-finished-mood-change")
            app.swipeUp()
            attach(app, "rewards-\(scheme)-4-finished-scrolled")
            app.terminate()
        }
    }

    // Option A (Joel, 2026-12-08): with detection on and nobody breathing (the simulator's microphone hears silence), a
    // Slower session runs to the end on its timer but does not count: no "Well done", no badge, no mood question, the
    // streak stays, and the pop-up and the note (BreathingCopy.notCounted, since 2026-12-11) show. The streak is 6
    // days ending yesterday through launch arguments, as in the rewards test. No chat message is sent.
    func testBreathingWithDetectionOnAndNoBreathingDoesNotCount() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let yesterday = calendar.date(byAdding: .day, value: -1, to: Date()) ?? Date()
        let c = calendar.dateComponents([.year, .month, .day], from: yesterday)
        let lastDay = String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        let app = XCUIApplication()
        app.launchArguments += ["-breathingStreakCurrent", "6", "-breathingStreakLongest", "6",
                                "-breathingStreakTotalDays", "6", "-breathingStreakLastDay", lastDay]
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        dismissBreathingGuideIfPresent(app)
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 10))
        app.buttons["breathingMoodBeforeSad"].tap()
        app.segmentedControls["breathingPace"].buttons["Slower"].tap()
        app.switches["breathingMicToggle"].firstMatch.tap()
        let proceed = app.buttons["breathingMicContinue"]
        if proceed.waitForExistence(timeout: 3) {
            proceed.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        // Joel, 2026-12-11 (revision 2): with detection on, the line says where the phone goes.
        let placement = app.descendants(matching: .any)["breathingMicPlacement"]
        XCTAssertTrue(placement.waitForExistence(timeout: 5), "The placement line shows while detection is on")
        XCTAssertTrue(placement.label.contains("20 to 30 cm from your face"), "Got \(placement.label)")
        attach(app, "placement-0-detection-on")
        app.swipeDown()
        app.buttons["breathingStart"].tap()
        // Joel, 2026-12-11: the session that did not count says so in a pop-up first.
        let popUp = app.alerts["Session ended"]
        XCTAssertTrue(popUp.waitForExistence(timeout: 25), "The not-counted pop-up shows")
        let text = "This one didn't count, because we didn't hear you breathe during the activity. Finish a session with breathing and your streak will count."
        XCTAssertTrue(popUp.staticTexts.matching(NSPredicate(format: "label == %@", text)).firstMatch.exists,
                      "The pop-up says Joel's words")             // over 128 characters, so a predicate, not a subscript
        attach(app, "completion-0-not-counted-pop-up")
        popUp.buttons["OK"].tap()
        let circle = app.otherElements["breathingCircle"]
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        XCTAssertTrue(waitForValue(circle, "Session ended", timeout: 20), "Got \(circle.value ?? "nil") instead")
        XCTAssertNotEqual(circle.value as? String, "Well done")
        XCTAssertTrue(app.staticTexts["breathingNotCounted"].exists, "The calm not-counted note shows at the end")
        XCTAssertEqual(app.staticTexts["breathingStreak"].label, "🔥 6-day breathing streak", "Not counted")
        XCTAssertFalse(app.staticTexts["breathingMilestoneBadge"].exists, "No badge")
        XCTAssertFalse(app.staticTexts["How do you feel now?"].exists, "No after question")
        attach(app, "completion-1-not-counted")
        app.swipeUp()
        attach(app, "completion-2-not-counted-scrolled")
    }

    // Joel, 2026-12-21: run the real Paced Breathing exercise in the simulator with breath sounds reaching the microphone.
    // A harness, not a check: it runs only when the runner has JABE_SIM_BREATH set (xcodebuild passes
    // TEST_RUNNER_JABE_SIM_BREATH=coachOff or coachOn), and is skipped in every normal run. It opens Breathing with
    // `-breathDetectLog`, picks Standard (and Alex when coachOn), turns detection on and starts. A script on the Mac
    // watches the app's Documents for the new breath-detect CSV and plays breath sounds through the Mac's speakers into
    // its microphone on the pacer's timing (docs/agent-logs/2026-12-21-paced-breathing-152708-sim-run/). This test only
    // waits for the session to finish; what counted is read from the CSV. No chat message is sent.
    // Since 2026-12-21 (the coach-on fix) also: JABE_SIM_PACE (Standard, Slower or Natural; default Standard),
    // JABE_SIM_COACH (Alex or Jabe; default Alex) and JABE_SIM_COACH_VOLUME (0 to 1, the DEBUG-only -breathCoachVolume).
    func testBreathingSimulatorBreathRun() throws {
        let environment = ProcessInfo.processInfo.environment
        let mode = environment["JABE_SIM_BREATH"] ?? ""
        try XCTSkipUnless(mode == "coachOff" || mode == "coachOn", "Harness only: set TEST_RUNNER_JABE_SIM_BREATH")
        let pace = environment["JABE_SIM_PACE"] ?? "Standard"
        let coach = environment["JABE_SIM_COACH"] ?? "Alex"
        let app = XCUIApplication()
        app.launchArguments += ["-breathDetectLog"]
        if let volume = environment["JABE_SIM_COACH_VOLUME"], Float(volume) != nil {
            app.launchArguments += ["-breathCoachVolume", volume]
        }
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Exercises"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Paced Breathing'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        dismissBreathingGuideIfPresent(app)
        XCTAssertTrue(app.buttons["breathingStart"].waitForExistence(timeout: 10))
        app.segmentedControls["breathingPace"].buttons[pace].tap()
        if mode == "coachOn" { app.buttons["breathingPick\(coach)"].tap() }
        app.switches["breathingMicToggle"].firstMatch.tap()
        let proceed = app.buttons["breathingMicContinue"]
        if proceed.waitForExistence(timeout: 3) {
            proceed.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        app.swipeDown()
        attach(app, "sim-breath-0-setup-\(mode)")
        app.buttons["breathingStart"].tap()
        let circle = app.otherElements["breathingCircle"]
        XCTAssertTrue(circle.waitForExistence(timeout: 5))
        // Standard: 3 s "Get comfortable", 12 s of phases, up to 1 s more for the last breath; Natural: 2 minutes.
        let done = NSPredicate(format: "value == 'Well done' OR value == 'Session ended'")
        let popUp = app.alerts["Session ended"]
        let deadline = Date().addingTimeInterval(pace == "Natural" ? 150 : 30)
        while Date() < deadline, !done.evaluate(with: circle), !popUp.exists { usleep(200_000) }
        attach(app, "sim-breath-1-finished-\(mode)")
        if popUp.exists { popUp.buttons["OK"].tap() }
        XCTAssertTrue(waitForValue(circle, "Well done", timeout: 3) || waitForValue(circle, "Session ended", timeout: 3),
                      "The session finished on its timer: \(circle.value ?? "nil")")
        app.swipeUp()
        attach(app, "sim-breath-2-result-\(mode)")
    }

    /// The guide shows on the first open of Breathing; tests that are about the exercise close it.
    private func dismissBreathingGuideIfPresent(_ app: XCUIApplication) {
        let skip = app.buttons["breathingGuideSkip"]
        if skip.waitForExistence(timeout: 3) { skip.tap() }
    }

    // MARK: Tab content and the tab bar (Joel, 2026-12-08)

    /// Saved-data stand-ins for this launch only: launch arguments sit in front of the app's own saved data (the
    /// argument domain of UserDefaults) and are never written to it. Same JSON shape the app saves.
    private static func longListArguments() -> [String] {
        let now = Date().timeIntervalSinceReferenceDate
        let moods = ["Happy", "Neutral", "Sad", "Anxious", "Angry"]
        let entries: [[String: Any]] = (0..<30).map { i in
            ["id": UUID().uuidString, "date": now - Double(i) * 86_400, "mood": moods[i % 5],
             "reflection": "Test reflection \(i + 1): a short walk after work and a quiet evening."]
        }
        let sessions: [[String: Any]] = (0..<30).map { i in
            let t = now - Double(i) * 86_400
            return ["id": UUID().uuidString, "date": t, "dominantMood": "Neutral", "messages": [
                ["id": UUID().uuidString, "content": "Test message \(i + 1)", "isUser": true, "mood": "Neutral", "timestamp": t],
                ["id": UUID().uuidString, "content": "Test reply \(i + 1)", "isUser": false, "timestamp": t + 5],
            ]]
        }
        func plistData(_ value: Any) -> String {
            let data = (try? JSONSerialization.data(withJSONObject: value)) ?? Data()
            return "<" + data.map { String(format: "%02x", $0) }.joined() + ">"
        }
        return ["-mm_journal", plistData(entries), "-mm_sessions", plistData(sessions)]
    }

    /// On every tab, scrolled to the very bottom, nothing is left behind the tab bar: every text and button of the
    /// list ends above it. (iOS 26 stretches every scroll area under the see-through tab bar, so the scroll area's own
    /// frame always reaches the screen's bottom; what matters is where the content stops.)
    func testEveryTabsScrollingContentStopsAboveTheTabBar() throws {
        continueAfterFailure = true                 // check every tab, not just the first that fails
        let app = XCUIApplication()
        app.launchArguments += Self.longListArguments()
        app.launch()
        dismissOnboardingIfPresent(app)
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        for tab in ["Chat", "Insights", "Exercises", "Journal", "Settings"] {
            tabBar.buttons[tab].tap()
            let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.scrollViews.firstMatch
            XCTAssertTrue(list.waitForExistence(timeout: 5), "\(tab): no scrolling content")
            for _ in 0..<4 { list.swipeUp(velocity: .fast) }
            sleep(1)                                                   // let the scroll settle
            attach(app, "tab-\(tab.lowercased())-bottom")
            let bar = tabBar.frame
            guard let root = try? list.snapshot() else { XCTFail("\(tab): no snapshot"); continue }
            var behind: [String] = []
            var seen = 0
            func visit(_ node: XCUIElementSnapshot) {
                if [.staticText, .button, .textView, .textField, .switch].contains(node.elementType) {
                    seen += 1
                    if node.frame.maxY > bar.minY + 0.5 && node.frame.minY < bar.maxY {
                        behind.append("'\(node.label.prefix(30))' \(node.frame)")
                    }
                }
                node.children.forEach(visit)
            }
            visit(root)
            XCTAssertGreaterThan(seen, 0, "\(tab): nothing found to check")
            XCTAssertTrue(behind.isEmpty, "\(tab): behind the tab bar (\(bar.minY)): \(behind.joined(separator: "; "))")
        }
    }

    private func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if (element.value as? String) == value { return true }
        }
        return false
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    // The mirror image, and the more damaging failure: over-gating would put a blur in
    // front of paying and trialling users alike.
    func testTrialUsersSeeNoLocks() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Insights"].tap()
        XCTAssertFalse(app.buttons["premiumLock"].firstMatch.exists,
                       "A trial user is entitled and must not see a lock on Insights")

        app.tabBars.buttons["Exercises"].tap()
        XCTAssertFalse(app.buttons["premiumLock"].firstMatch.exists,
                       "A trial user is entitled and must not see a lock on Exercises")
    }

    func testTrialStateIsVisibleAndPaywallOpens() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        app.tabBars.buttons["Settings"].tap()

        // Which of the three states shows depends on whether this device already holds a
        // StoreKit entitlement, so assert on whichever one the entitlement check produced
        // rather than pinning the test to one of them.
        let unlocked = app.staticTexts["Premium Unlocked"]
        let tappableRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] 'Free Trial Active' OR label CONTAINS[c] 'Unlock Premium'")
        ).firstMatch

        let unlockedShown = unlocked.waitForExistence(timeout: 5)
        let rowShown      = tappableRow.exists

        XCTAssertTrue(
            unlockedShown || rowShown,
            "Settings should show a premium status row in one of its three states.\n\(app.debugDescription)"
        )
        XCTAssertFalse(
            unlockedShown && rowShown,
            "Settings should show exactly one premium state, not a paid row and an unpaid row at once"
        )

        // A paid-up user has nothing left to buy, so the row is deliberately not tappable.
        guard rowShown else { return }

        tappableRow.tap()

        XCTAssertTrue(
            app.staticTexts["Jabe Premium"].waitForExistence(timeout: 5),
            "Tapping the premium row should open the paywall.\n\(app.debugDescription)"
        )
        XCTAssertTrue(
            app.buttons["Restore Purchase"].waitForExistence(timeout: 5),
            "Paywall should still offer Restore Purchase"
        )

        app.buttons["Close"].firstMatch.tap()
    }

    // The About rows are the only build fingerprint a user can read off an install, so pin them.
    // The 2026-08-19 attempt failed on LabeledContent's accessibility shape: depending on the
    // OS, the value surfaces as its own staticText or folded into one element's label/value.
    // Match either shape rather than one of them.
    @MainActor
    func testAboutShowsCurrentAppNameAndModel() throws {
        let app = XCUIApplication()
        app.launch()
        dismissOnboardingIfPresent(app)

        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30), "Tab bar should appear after the splash")
        app.tabBars.buttons["Settings"].tap()

        func row(_ text: String) -> XCUIElement {
            app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@ OR value == %@ OR label ENDSWITH %@", text, text, ", \(text)")
            ).firstMatch
        }

        let model = row("GPT OSS 120B via Groq")
        for _ in 0..<6 where !model.exists { app.swipeUp() }

        XCTAssertTrue(model.waitForExistence(timeout: 5), "About should name the model.\n\(app.debugDescription)")
        XCTAssertTrue(row("Jabe Wellness").exists, "About's App row should read the current name.\n\(app.debugDescription)")
        XCTAssertFalse(row("Jabe Wellness AI").exists, "About still shows the pre-2026-08-23 name")
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
