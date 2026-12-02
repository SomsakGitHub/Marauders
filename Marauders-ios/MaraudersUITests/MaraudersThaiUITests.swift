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
            "UITEST_LONG_CAPTION", "UITEST_SHOW_CAPTION", "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXXXL",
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
