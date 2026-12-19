//
//  MaraudersThaiUITests.swift
//  MaraudersUITests
//

import XCTest

/// The app launched in Thai.
///
/// The other UI tests launch the app in English and find tabs and rows by their English labels. Here a tab is found by
/// its position and everything else by its accessibility identifier, and a text is checked for being Thai, not for
/// its wording, so a better translation breaks nothing.
final class MaraudersThaiUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTheFirstFourTabsAreThai() throws {
        let app = launchInThai()

        let tabs = app.tabBars.buttons
        XCTAssertTrue(tabs.element(boundBy: 0).waitForExistence(timeout: 15), app.debugDescription)
        for index in 0..<4 {
            let label = tabs.element(boundBy: index).label
            XCTAssertTrue(label.hasThaiCharacter, "tab \(index) reads \"\(label)\"")
        }
    }

    @MainActor
    func testSettingsShowsTheAppLanguageRowInThai() throws {
        let app = launchInThai()
        openSettings(app)

        let row = app.buttons["settings.appLanguage"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        let shown = "\(row.label) \(row.value as? String ?? "")"
        // The value is the language's own name; what is left is the row's title.
        XCTAssertTrue(shown.contains("ไทย"), shown)
        XCTAssertTrue(shown.replacingOccurrences(of: "ไทย", with: "").hasThaiCharacter, shown)
        XCTAssertFalse(shown.contains("App language"), shown)
    }

    /// The gate's message is made in a view model, as a `String`: SwiftUI shows such a text as it is, so it is Thai
    /// only because the view model localizes it.
    @MainActor
    func testASignInMessageComposedInAViewModelIsThai() throws {
        let app = launchInThai(extraArguments: [
            "UITEST_STREAMING_FEED", "UITEST_GUEST", "UITEST_LOCATION_DENIED", "UITEST_SHOW_CHOOSE_AUDIO",
        ])
        let chooseAudio = app.buttons["feed.chooseAudio"]
        XCTAssertTrue(chooseAudio.waitForExistence(timeout: 15), app.debugDescription)
        chooseAudio.tap()

        let message = app.staticTexts["signin.locationMessage"]
        XCTAssertTrue(message.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(message.label.hasThaiCharacter, message.label)
        XCTAssertFalse(message.label.contains("Set location access"), message.label)
    }

    @MainActor
    func testThaiHoldsAtTheLargestTextSize() throws {
        let app = launchInThai(extraArguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        openSettings(app)

        let row = app.buttons["settings.appLanguage"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        var swipes = 0
        while !row.isHittable, swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(row.isHittable, app.debugDescription)
        XCTAssertTrue(row.label.hasThaiCharacter, row.label)
    }

    /// The caption and the rail share one row. Thai text is taller than English at the same size, so the largest size
    /// is where a caption would run under the rail; the button that opens it is a localized text too.
    @MainActor
    func testTheCaptionKeepsClearOfTheRailInThaiAtTheLargestTextSize() throws {
        let app = launchInThai(extraArguments: [
            "UITEST_LONG_CAPTION", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let caption = app.staticTexts["feed.caption"]
        let toggle = app.buttons["feed.captionToggle"]
        XCTAssertTrue(caption.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)

        let rail = ["feed.like", "feed.comments", "feed.avatar"].map { app.buttons[$0] }.filter { $0.exists }
        XCTAssertFalse(rail.isEmpty, app.debugDescription)
        let railLeft = rail.map { $0.frame.minX }.min() ?? .greatestFiniteMagnitude
        XCTAssertLessThan(caption.frame.maxX, railLeft, "the caption runs under the rail")

        let closedLabel = toggle.label
        XCTAssertTrue(closedLabel.hasThaiCharacter, closedLabel)
        toggle.tap()
        XCTAssertTrue(waitUntilLabel(of: toggle, isNot: closedLabel), app.debugDescription)
        XCTAssertTrue(toggle.label.hasThaiCharacter, toggle.label)
    }

    /// The note under a translated caption is Thai in a Thai app, and so is its button. Thai text is taller than
    /// English at the same size, so the largest size is where the note would run under the rail. The UI-test viewer
    /// reads English even in this class (its store is fixed to `en-US` and `th-TH`), so the Thai caption is translated.
    @MainActor
    func testTheTranslationNoteIsThaiAndKeepsClearOfTheRailAtTheLargestTextSize() throws {
        let app = launchInThai(extraArguments: [
            "UITEST_FOREIGN_CAPTION", "UITEST_LONG_CAPTION", "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        let note = app.staticTexts["caption.note"]
        let toggle = app.buttons["caption.toggle"]
        XCTAssertTrue(note.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(toggle.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(note.label.hasThaiCharacter, note.label)
        XCTAssertTrue(toggle.label.hasThaiCharacter, toggle.label)

        let rail = ["feed.like", "feed.comments", "feed.avatar"].map { app.buttons[$0] }.filter { $0.exists }
        XCTAssertFalse(rail.isEmpty, app.debugDescription)
        let railLeft = rail.map { $0.frame.minX }.min() ?? .greatestFiniteMagnitude
        XCTAssertLessThan(note.frame.maxX, railLeft, "the note runs under the rail")
        XCTAssertLessThan(toggle.frame.maxX, railLeft, "the note's button runs under the rail")

        let before = toggle.label
        toggle.tap()
        XCTAssertTrue(waitUntilLabel(of: toggle, isNot: before), app.debugDescription)
        XCTAssertTrue(toggle.label.hasThaiCharacter, toggle.label)
    }

    /// The envelope, the inbox's title and the composer's placeholder are Thai. The Profile tab is the third.
    @MainActor
    func testTheChatScreensAreThai() throws {
        let app = launchInThai()
        let profileTab = app.tabBars.buttons.element(boundBy: 2)
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15), app.debugDescription)
        profileTab.tap()

        let envelope = app.buttons["chat.inboxButton"]
        XCTAssertTrue(envelope.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(envelope.label.hasThaiCharacter, envelope.label)
        XCTAssertFalse(envelope.label.contains("Messages"), envelope.label)
        // The Profile screen's own title is Thai too: the inbox's must be a different one.
        let profileTitle = app.navigationBars.firstMatch.identifier
        envelope.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["chat.inbox"].waitForExistence(timeout: 10), app.debugDescription)
        let title = app.navigationBars.firstMatch
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "identifier != %@", profileTitle), object: title)
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 10), .completed, app.debugDescription)
        XCTAssertNotEqual(title.identifier, profileTitle, "the inbox's title is the Profile screen's")
        XCTAssertTrue(title.identifier.hasThaiCharacter, "the inbox's title reads \"\(title.identifier)\"")
        XCTAssertFalse(title.identifier.contains("Messages"), title.identifier)

        let row = app.buttons.matching(identifier: "chat.inbox.row").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        let composer = app.descendants(matching: .any)["chat.composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10), app.debugDescription)
        let placeholder = composer.placeholderValue ?? ""
        XCTAssertTrue(placeholder.hasThaiCharacter, "the composer's placeholder reads \"\(placeholder)\"")
        XCTAssertFalse(placeholder.contains("Write a message"), placeholder)
    }

    /// The voice controls of the chat are Thai: the bubbles of a received voice message with Play and Listen, the
    /// microphone, the recording bar, and the review card in each state of its text (no language yet, a speech pack to
    /// download, a failure) with the buttons of each. A label is checked for Thai script and for the absence of its
    /// English wording, never for a sentence, so a better translation breaks nothing.
    @MainActor
    func testTheVoiceCardIsThai() throws {
        let app = launchInThai(extraArguments: ["UITEST_CHAT_VOICE_SEED", "UITEST_VOICE_PACK_MISSING"])
        toFriendsConversation(app)
        let all = app.descendants(matching: .any)

        // A received voice message.
        let bubbles = all.matching(identifier: "chat.voice.bubble")
        XCTAssertTrue(bubbles.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        let bubble = bubbles.firstMatch
        let play = all.matching(identifier: "chat.voice.play").firstMatch
        assertLabelIsThai(bubble, "the voice bubble", not: "Voice message")
        assertValueIsThai(bubble, "the length of the voice bubble", not: "seconds")
        assertLabelIsThai(play, "Play", not: "Play")
        assertValueIsThai(play, "the length on Play", not: "seconds")
        assertLabelIsThai(all["chat.noText"], "the note of a message with no text", not: "No text")
        assertLabelIsThai(all["chat.listen"], "Listen", not: "Listen")

        // The recording bar.
        let microphone = app.buttons["chat.voice.record"]
        assertLabelIsThai(microphone, "the microphone", not: "Record a voice message")
        microphone.tap()
        let stop = app.buttons["chat.voice.stop"]
        assertLabelIsThai(stop, "Stop", not: "Stop recording")
        assertLabelIsThai(app.buttons["chat.voice.cancel"], "Cancel", not: "Cancel recording")
        assertLabelIsThai(all["chat.voice.timer"], "the time of the recording", not: "Recording")
        stop.tap()

        // The card with no language chosen, with a speech pack to download, and with Thai, which needs none.
        let words = all["chat.voice.text"].firstMatch
        let chip = app.buttons["chat.voice.language"]
        assertLabelIsThai(app.buttons["chat.voice.replay"], "Replay", not: "Replay")
        assertLabelIsThai(chip, "the language chip", not: "Spoken language")
        assertValueIsThai(chip, "the chip before a language is chosen", not: "Not set")
        assertLabelIsThai(words, "the note before a language is chosen", not: "Choose the language")
        assertLabelIsThai(app.buttons["chat.voice.recordAgain"], "Record again", not: "Record again")
        assertLabelIsThai(app.buttons["chat.voice.send"], "Send", not: "Send voice message")
        let noLanguageNote = words.label
        chooseSpokenLanguage("รัสเซีย", in: app)
        assertValueIsThai(chip, "the chip with a language", not: "Russian")
        assertLabelIsThai(app.buttons["chat.voice.download"], "Download", not: "Download")
        XCTAssertTrue(waitUntilLabel(of: words, isNot: noLanguageNote), "the note did not change: \(words.label)")
        assertLabelIsThai(words, "the note of a speech pack", not: "speech pack")
        app.terminate()

        // The card when writing the recording down failed.
        let failing = launchInThai(extraArguments: ["UITEST_VOICE_TRANSCRIBE_FAILS"])
        toFriendsConversation(failing)
        let failingMicrophone = failing.buttons["chat.voice.record"]
        XCTAssertTrue(failingMicrophone.waitForExistence(timeout: 10), failing.debugDescription)
        failingMicrophone.tap()
        let failingStop = failing.buttons["chat.voice.stop"]
        XCTAssertTrue(failingStop.waitForExistence(timeout: 10), failing.debugDescription)
        failingStop.tap()
        chooseSpokenLanguage("ไทย", in: failing)
        let failedWords = failing.descendants(matching: .any)["chat.voice.text"].firstMatch
        assertLabelIsThai(failedWords, "the note of a failure", not: "Couldn't write this down")
        assertLabelIsThai(failing.buttons["chat.voice.tryAgain"], "Try again", not: "Try again")
    }

    /// The screen that replaces the app until location is allowed (`UITEST_LAUNCH_LOCATION_DENIED`) reads Thai: its title
    /// and its button are catalog keys whose Thai was already there.
    @MainActor
    func testTheLocationScreenIsThai() throws {
        let app = launchInThai(extraArguments: ["UITEST_LAUNCH_LOCATION_DENIED"])

        XCTAssertTrue(app.staticTexts["ต้องใช้ตำแหน่ง"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["เปิดการตั้งค่า"].exists, app.debugDescription)
        XCTAssertFalse(app.staticTexts["Location required"].exists, "the title is not translated")
    }

    /// The two controls that carry the sex are Thai and can be reached at the largest text size: the chip on the own
    /// profile (the Profile tab is the third) and the filter button on the Map (the second). Thai text is taller than
    /// English at the same size, and the Map's button shares its row with the sharing capsule, which grows with it.
    @MainActor
    func testTheSexControlsAreThaiAndReachableAtTheLargestTextSize() throws {
        let app = launchInThai(extraArguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])

        let profileTab = app.tabBars.buttons.element(boundBy: 2)
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15), app.debugDescription)
        profileTab.tap()
        let sex = app.buttons["profile.sex"]
        XCTAssertTrue(sex.waitForExistence(timeout: 15), app.debugDescription)
        var swipes = 0
        while !sex.isHittable, swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(sex.isHittable, app.debugDescription)
        assertLabelIsThai(sex, "the sex chip", not: "Sex")
        assertValueIsThai(sex, "the sex chip's choice", not: "Not set")

        let mapTab = app.tabBars.buttons.element(boundBy: 1)
        XCTAssertTrue(mapTab.waitForExistence(timeout: 5), app.debugDescription)
        mapTab.tap()
        let filter = app.buttons["map.sexFilter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(filter.isHittable, app.debugDescription)
        assertLabelIsThai(filter, "the filter button", not: "Filter by sex")
        assertValueIsThai(filter, "the filter's choice", not: "All")

        let look = XCTAttachment(screenshot: app.screenshot())
        look.name = "map-sex-filter-thai-largest-text"
        look.lifetime = .keepAlways
        add(look)
    }

    /// The Feed's two filter buttons read Thai and can be reached at the largest text size, clear of the rail, and so
    /// do the answer of a filter that leaves nothing and its Show all button. The fixture clip is a woman's, so Male
    /// leaves nothing.
    @MainActor
    func testTheFeedFilterControlsAreThaiAndReachableAtTheLargestTextSize() throws {
        let app = launchInThai(extraArguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])

        let sex = app.buttons["feed.sexFilter"]
        let country = app.buttons["feed.countryFilter"]
        XCTAssertTrue(sex.waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(country.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(sex.isHittable, app.debugDescription)
        XCTAssertTrue(country.isHittable, app.debugDescription)
        assertLabelIsThai(sex, "the sex filter button", not: "Filter by sex")
        assertValueIsThai(sex, "the sex filter's choice", not: "All")
        assertLabelIsThai(country, "the country filter button", not: "Filter by country")
        assertValueIsThai(country, "the country filter's choice", not: "All countries")

        // Both are inside the screen, the sex button first and the country button at the far right, above the rail.
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(sex.frame), "\(sex.frame) is not inside \(screen)")
        XCTAssertTrue(screen.contains(country.frame), "\(country.frame) is not inside \(screen)")
        XCTAssertLessThan(sex.frame.maxX, country.frame.minX, "the sex button is not to the left of the country button")
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
        // The rail's capsule starts 16 pt above its Like button.
        XCTAssertLessThan(
            country.frame.maxY, like.frame.minY - 16, "the buttons run into the rail: \(app.debugDescription)")

        sex.tap()
        let male = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "feed.sexFilter.male", "ชาย")
        ).firstMatch
        XCTAssertTrue(male.waitForExistence(timeout: 10), app.debugDescription)
        male.tap()

        assertLabelIsThai(
            app.staticTexts["feed.noMatch"], "the answer of a filter that leaves nothing",
            not: "No posts match this filter")
        let showAll = app.buttons["feed.showAll"]
        assertLabelIsThai(showAll, "Show all", not: "Show all")
        XCTAssertTrue(showAll.isHittable, app.debugDescription)
        XCTAssertEqual(sex.value as? String, "ชาย", app.debugDescription)
        XCTAssertTrue(sex.isHittable, "the sex button is covered by the answer: \(app.debugDescription)")
        XCTAssertTrue(country.isHittable, "the country button is covered by the answer: \(app.debugDescription)")

        let look = XCTAttachment(screenshot: app.screenshot())
        look.name = "feed-filter-thai-largest-text"
        look.lifetime = .keepAlways
        add(look)
    }

    /// A tap on a follow notice opens the follower's profile in a Thai app, and the profile is Thai. A real notice
    /// cannot be delivered to a UI test, so `UITEST_PUSH_TAP=` stands in for the tap. The notice's own words are made
    /// by iOS from the catalog's `push.follow.body`, which a UI test cannot see: `PushAlertTextTests` reads that text.
    @MainActor
    func testATappedFollowNoticeOpensTheProfileInThai() throws {
        let app = launchInThai(extraArguments: ["UITEST_PUSH_TAP=@traveler"])

        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].waitForExistence(timeout: 15), app.debugDescription)
        let handle = app.staticTexts["publicProfile.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(handle.label, "@traveler")

        // The Follow button comes with the loaded profile.
        let follow = app.buttons["publicProfile.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)
        assertLabelIsThai(follow, "the Follow button", not: "Follow")
    }

    // MARK: - Helpers

    @MainActor
    private func launchInThai(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["UITEST", "-AppleLanguages", "(th)", "-AppleLocale", "th_TH"] + extraArguments
        app.launchEnvironment["UITEST"] = "1"
        app.launch()
        return app
    }

    /// A button's label changes after a tap, not at once.
    @MainActor
    private func waitUntilLabel(of element: XCUIElement, isNot label: String, timeout: TimeInterval = 10) -> Bool {
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", label), object: element)
        return XCTWaiter().wait(for: [changed], timeout: timeout) == .completed
    }

    /// The Profile tab (the third), its envelope, and `@friend`'s conversation, which the UI-test chat seeds.
    @MainActor
    private func toFriendsConversation(_ app: XCUIApplication) {
        let profileTab = app.tabBars.buttons.element(boundBy: 2)
        XCTAssertTrue(profileTab.waitForExistence(timeout: 20), app.debugDescription)
        profileTab.tap()
        let envelope = app.buttons["chat.inboxButton"]
        XCTAssertTrue(envelope.waitForExistence(timeout: 15), app.debugDescription)
        envelope.tap()
        let row = app.buttons.matching(identifier: "chat.inbox.row")
            .matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", "@friend", "@friend, ")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["chat.conversation"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Picks the language the sender spoke from the card's chip, by its name in Thai.
    @MainActor
    private func chooseSpokenLanguage(_ name: String, in app: XCUIApplication) {
        let chip = app.buttons["chat.voice.language"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), app.debugDescription)
        chip.tap()
        let item = app.buttons[name].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        item.tap()
    }

    /// The label of `element` is Thai: it has Thai script, and it is not the English `english` it would read without its
    /// translation.
    @MainActor
    private func assertLabelIsThai(
        _ element: XCUIElement, _ name: String, not english: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(name) is not on screen", file: file, line: line)
        let label = element.label
        XCTAssertTrue(label.hasThaiCharacter, "\(name) reads \"\(label)\"", file: file, line: line)
        XCTAssertFalse(label.contains(english), "\(name) still reads \"\(label)\"", file: file, line: line)
    }

    /// The value of `element` is Thai in the same sense: a length or a choice spoken in the viewer's language.
    @MainActor
    private func assertValueIsThai(
        _ element: XCUIElement, _ name: String, not english: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(name) is not on screen", file: file, line: line)
        let value = element.value as? String ?? ""
        XCTAssertTrue(value.hasThaiCharacter, "\(name) reads \"\(value)\"", file: file, line: line)
        XCTAssertFalse(value.contains(english), "\(name) still reads \"\(value)\"", file: file, line: line)
    }

    /// Settings is the fifth tab. A Debug build adds the Log tab, so its tab bar shows four tabs and More, and
    /// Settings is the first row under More.
    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        let fifthTab = app.tabBars.buttons.element(boundBy: 4)
        XCTAssertTrue(fifthTab.waitForExistence(timeout: 15), app.debugDescription)
        fifthTab.tap()
        let root = app.descendants(matching: .any)["settings.root"]
        if !root.waitForExistence(timeout: 2) {
            app.cells.firstMatch.tap()
        }
        XCTAssertTrue(root.waitForExistence(timeout: 5), app.debugDescription)
    }
}

extension String {
    fileprivate var hasThaiCharacter: Bool {
        unicodeScalars.contains { (0x0E00...0x0E7F).contains($0.value) }
    }
}
