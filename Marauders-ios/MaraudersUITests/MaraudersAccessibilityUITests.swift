//
//  MaraudersAccessibilityUITests.swift
//  MaraudersUITests
//

import XCTest

/// Accessibility of the feed at the text sizes people use, and Apple's audit of the main screens.
///
/// The feed's caption and the action rail share one row, so the caption must stay clear of the rail at every text
/// size, and a caption that is cut offers "more". The tests find the caption and the rail by their identifiers and
/// compare frames, so a different wording or a different size breaks nothing.
///
/// The audit tests run `performAccessibilityAudit` for the three kinds that answer the same way every time: an
/// element without a name (`sufficientElementDescription`), without the right role (`trait`), or with a hit area that
/// is too small (`hitRegion`). Contrast, Dynamic Type and clipped text are left out on purpose: in the baseline run 39
/// of the 120 reports were false positives, and controls the system draws fail in them, so a guard on those kinds
/// would be red for no reason. The colours the pass changed are pinned by a unit test (`AvatarPaletteTests`) and the
/// text sizes by the tests above.
final class MaraudersAccessibilityUITests: XCTestCase {
    /// The largest Dynamic Type size: accessibility 5.
    private static let largestText = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - The caption and the rail

    @MainActor
    func testALongCaptionStaysLeftOfTheRail() throws {
        assertTheCaptionIsClearOfTheRail(launch(["UITEST_LONG_CAPTION"]))
    }

    @MainActor
    func testALongCaptionStaysLeftOfTheRailAtTheLargestTextSize() throws {
        assertTheCaptionIsClearOfTheRail(launch(["UITEST_LONG_CAPTION"], textSize: Self.largestText))
    }

    @MainActor
    func testMoreOpensTheWholeCaptionAndLessClosesIt() throws {
        let app = launch(["UITEST_LONG_CAPTION"])
        let feed = app.otherElements["feed.root"]
        let caption = app.staticTexts["feed.caption"]
        let toggle = app.buttons["feed.captionToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(toggle.label, "more")
        let closedHeight = caption.frame.height

        toggle.tap()
        XCTAssertTrue(waitUntilLabel(toggle, is: "less"), app.debugDescription)
        let openHeight = caption.frame.height
        XCTAssertGreaterThan(openHeight, closedHeight, "the whole caption is shown")
        XCTAssertLessThanOrEqual(openHeight, feed.frame.height * 0.45, "the opened block stays in the lower part")

        toggle.tap()
        XCTAssertTrue(waitUntilLabel(toggle, is: "more"), app.debugDescription)
        XCTAssertEqual(caption.frame.height, closedHeight, accuracy: 1)
    }

    /// At the largest text size the whole caption is many screens tall. The opened block stops at 40% of the feed and
    /// scrolls inside, so it never reaches the upper part of the screen, and "less" and the rail stay in reach. (At the
    /// default size the caption fits and does not scroll, which the test above covers.)
    @MainActor
    func testAnOpenedCaptionStaysInTheLowerPartAndScrollsAtTheLargestTextSize() throws {
        let app = launch(["UITEST_LONG_CAPTION"], textSize: Self.largestText)
        let feed = app.otherElements["feed.root"]
        let caption = app.staticTexts["feed.caption"]
        let toggle = app.buttons["feed.captionToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(toggle.label, "more")

        toggle.tap()
        XCTAssertTrue(waitUntilLabel(toggle, is: "less"), app.debugDescription)

        // The block is a scroll view of its own, with the caption inside; the caption's own frame is the whole text's.
        let block = app.scrollViews.containing(.staticText, identifier: "feed.caption").firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 5), "the opened caption does not scroll: \(app.debugDescription)")
        XCTAssertLessThanOrEqual(block.frame.height, feed.frame.height * 0.45, "the opened block grew past its cap")
        XCTAssertGreaterThan(
            block.frame.minY, feed.frame.minY + feed.frame.height * 0.3, "the opened block reaches into the upper part")

        // "less" and the rail are still there to be used.
        XCTAssertTrue(waitUntilHittable(toggle), "less is covered: \(app.debugDescription)")
        XCTAssertTrue(feed.frame.contains(toggle.frame), "less is off the screen: \(toggle.frame)")
        XCTAssertTrue(waitUntilHittable(app.buttons["feed.like"]), "Like is covered: \(app.debugDescription)")

        // A swipe inside the block moves the text; it does not page the feed.
        let before = caption.frame.minY
        block.swipeUp()
        XCTAssertLessThan(caption.frame.minY, before, "the opened caption did not scroll")

        toggle.tap()
        XCTAssertTrue(waitUntilLabel(toggle, is: "more"), app.debugDescription)
    }

    /// A caption that fits has nothing hidden, so it offers nothing to open.
    @MainActor
    func testAShortCaptionHasNoMoreButton() throws {
        let app = launch()
        XCTAssertTrue(app.staticTexts["feed.caption"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["feed.captionToggle"].waitForExistence(timeout: 2), app.debugDescription)
    }

    /// Captions are optional: without one the rail still sits on the right edge, not on the left of an empty row.
    @MainActor
    func testAClipWithoutACaptionKeepsTheRailOnTheRight() throws {
        let app = launch(["UITEST_NO_CAPTION"])
        let feed = app.otherElements["feed.root"]
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.staticTexts["feed.caption"].exists, "this clip has no caption")

        XCTAssertGreaterThan(like.frame.midX, feed.frame.midX, "the rail slid to the left")
        let railRight = railButtons(app).map { $0.frame.maxX }.max() ?? 0
        XCTAssertGreaterThan(railRight, feed.frame.maxX - 40, "the rail is not on the right edge")
    }

    /// The next clip starts with its caption closed, whatever state the last one was left in.
    @MainActor
    func testAnOpenCaptionClosesWhenTheClipChanges() throws {
        let app = launch(["UITEST_STREAMING_FEED", "UITEST_LONG_CAPTION"])
        let toggle = app.buttons["feed.captionToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 20), app.debugDescription)
        toggle.tap()
        XCTAssertTrue(waitUntilLabel(toggle, is: "less"), app.debugDescription)

        // The clips need not play for the pager to move.
        app.otherElements["feed.root"].swipeUp(velocity: .fast)

        XCTAssertTrue(waitUntilLabel(toggle, is: "more"), "the next clip must start with its caption closed")
    }

    /// The caption ignores touches, so a double tap on it still likes the clip, as on the rest of the clip.
    @MainActor
    func testADoubleTapOverACollapsedCaptionStillLikesTheClip() throws {
        let app = launch(["UITEST_LONG_CAPTION"])
        let like = app.buttons["feed.like"]
        let caption = app.staticTexts["feed.caption"]
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(caption.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(like.label, "Like")

        caption.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).doubleTap()

        XCTAssertTrue(waitUntilLabel(like, is: "Unlike"), app.debugDescription)
    }

    // MARK: - The translated caption and its note

    /// A caption translated for the viewer stays clear of the rail, and so does the note under it. The UI-test engine
    /// only puts "Translated: " before the Thai caption, so the label still ends in the caption's last word.
    @MainActor
    func testATranslatedLongCaptionStaysLeftOfTheRail() throws {
        assertATranslatedCaptionAndItsNoteAreClearOfTheRail(launch(["UITEST_FOREIGN_CAPTION", "UITEST_LONG_CAPTION"]))
    }

    @MainActor
    func testATranslatedLongCaptionStaysLeftOfTheRailAtTheLargestTextSize() throws {
        let app = launch(["UITEST_FOREIGN_CAPTION", "UITEST_LONG_CAPTION"], textSize: Self.largestText)
        assertATranslatedCaptionAndItsNoteAreClearOfTheRail(app)
        XCTAssertTrue(
            waitUntilHittable(app.buttons["caption.toggle"]), "Show original is covered: \(app.debugDescription)")
        XCTAssertFalse(railButtons(app).isEmpty, app.debugDescription)
    }

    /// A caption the viewer opened with "more" swaps to the original and back by the note's button, and stays opened.
    @MainActor
    func testAnOpenTranslatedCaptionSwapsToTheOriginalAndStaysOpen() throws {
        let app = launch(["UITEST_FOREIGN_CAPTION", "UITEST_LONG_CAPTION"])
        let caption = app.staticTexts["feed.caption"]
        let more = app.buttons["feed.captionToggle"]
        let swap = app.buttons["caption.toggle"]
        XCTAssertTrue(swap.waitForExistence(timeout: 20), app.debugDescription)
        XCTAssertTrue(more.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(caption.label.hasPrefix("Translated: "), caption.label)

        more.tap()
        XCTAssertTrue(waitUntilLabel(more, is: "less"), app.debugDescription)
        swap.tap()
        XCTAssertTrue(waitUntilLabel(swap, is: "Show translation"), app.debugDescription)
        XCTAssertFalse(caption.label.hasPrefix("Translated: "), caption.label)
        XCTAssertEqual(more.label, "less", "the opened caption closed when it swapped to the original")

        swap.tap()
        XCTAssertTrue(waitUntilLabel(swap, is: "Show original"), app.debugDescription)
        XCTAssertTrue(caption.label.hasPrefix("Translated: "), caption.label)
        XCTAssertEqual(more.label, "less", "the opened caption closed when it swapped back")
    }

    // MARK: - The rail at large text sizes

    /// The rail is icons with a short label, so it stops growing at the largest size that is not an accessibility size
    /// (as the tab bar does); the large-content viewer, a long press, shows each button at full size.
    @MainActor
    func testTheRailStopsGrowingAtTheLargestNonAccessibilitySize() throws {
        let big = launch(textSize: "UICTContentSizeCategoryXXXL")
        XCTAssertTrue(big.buttons["feed.like"].waitForExistence(timeout: 15), big.debugDescription)
        XCTAssertTrue(big.buttons["feed.comments"].waitForExistence(timeout: 15), big.debugDescription)
        let likeAtXXXL = big.buttons["feed.like"].frame.size
        let commentsAtXXXL = big.buttons["feed.comments"].frame.size
        big.terminate()

        let biggest = launch(textSize: Self.largestText)
        XCTAssertTrue(biggest.buttons["feed.like"].waitForExistence(timeout: 15), biggest.debugDescription)
        XCTAssertTrue(biggest.buttons["feed.comments"].waitForExistence(timeout: 15), biggest.debugDescription)
        let like = biggest.buttons["feed.like"].frame.size
        let comments = biggest.buttons["feed.comments"].frame.size
        XCTAssertEqual(like.width, likeAtXXXL.width, accuracy: 1, "Like grew past the cap")
        XCTAssertEqual(like.height, likeAtXXXL.height, accuracy: 1, "Like grew past the cap")
        XCTAssertEqual(comments.width, commentsAtXXXL.width, accuracy: 1, "Comments grew past the cap")
        XCTAssertEqual(comments.height, commentsAtXXXL.height, accuracy: 1, "Comments grew past the cap")
    }

    /// The fixture clip cannot play, so its failure card is up. The card is under the row of caption and rail: at the
    /// largest text size its plate used to be over Like and Comments.
    @MainActor
    func testLikeAndCommentsStayReachableUnderTheFailureCardAtTheLargestTextSize() throws {
        let app = launch(textSize: Self.largestText)
        let playAgain = app.buttons["Play Again"]
        XCTAssertTrue(playAgain.waitForExistence(timeout: 30), app.debugDescription)
        for identifier in ["feed.like", "feed.comments", "feed.avatar"] {
            XCTAssertTrue(
                waitUntilHittable(app.buttons[identifier]), "\(identifier) is covered: \(app.debugDescription)")
        }
        XCTAssertTrue(waitUntilHittable(playAgain), "Play Again is covered: \(app.debugDescription)")

        // Hittable says where the element is; a tap says it answers. Like flips its label when it takes the tap.
        let like = app.buttons["feed.like"]
        XCTAssertEqual(like.label, "Like")
        like.tap()
        XCTAssertTrue(waitUntilLabel(like, is: "Unlike"), "the tap on Like did not reach it: \(app.debugDescription)")
    }

    // MARK: - The clip player at the largest text size

    /// The map's player shows the clip's whole caption, and under it the distance and its buttons: "Play in Feed" sits
    /// under "Open in Google Maps". With a long caption at the largest text size the bar needs more than the screen
    /// has, so it scrolls under the top bar instead of running off the bottom, and the top bar, with Close, stays where
    /// it is. The fixture's own caption is short and its bar fits, so the test asks for the long one.
    @MainActor
    func testEveryButtonOfTheMapsPlayerCanBeReachedAtTheLargestTextSize() throws {
        assertEveryButtonOfTheMapsPlayerIsReachable(flags: ["UITEST_LONG_CAPTION"])
    }

    /// The same with the long caption in Thai, translated for the viewer: the note and its button join the bar, under
    /// the whole caption, which is more than a screen tall at this size. Like the buttons below it, Show original is
    /// reached by scrolling the bar, and it works where it is: it swaps to the original and back.
    @MainActor
    func testAForeignCaptionOnTheMapsPlayerKeepsEveryButtonReachableAtTheLargestTextSize() throws {
        assertEveryButtonOfTheMapsPlayerIsReachable(flags: ["UITEST_LONG_CAPTION", "UITEST_FOREIGN_CAPTION"]) { app in
            let swap = app.buttons["caption.toggle"]
            XCTAssertTrue(swap.waitForExistence(timeout: 15), app.debugDescription)
            let screen = app.windows.firstMatch.frame
            var swipes = 0
            while !screen.contains(swap.frame) && swipes < 5 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(screen.contains(swap.frame), "Show original is off the screen: \(swap.frame) in \(screen)")
            XCTAssertTrue(waitUntilHittable(swap), "Show original is covered: \(app.debugDescription)")
            swap.tap()
            XCTAssertTrue(waitUntilLabel(swap, is: "Show translation"), app.debugDescription)
            swap.tap()
            XCTAssertTrue(waitUntilLabel(swap, is: "Show original"), app.debugDescription)
            return swipes
        }
    }

    /// Opens the map's player with `flags` at the largest text size and reaches its buttons. `beforeScrolling` runs once
    /// Close can be tapped, before the bar is scrolled to Play in Feed; it answers how many swipes it made, and they
    /// count as the bar's scrolling.
    @MainActor
    private func assertEveryButtonOfTheMapsPlayerIsReachable(
        flags: [String], beforeScrolling: (XCUIApplication) -> Int = { _ in 0 }
    ) {
        let app = launch(flags, textSize: Self.largestText)
        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 25), app.debugDescription)
        mapTab.tap()
        let pin = app.buttons["map.clipPin"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 25), app.debugDescription)
        pin.tap()

        let screen = app.windows.firstMatch.frame
        let close = app.buttons["clip.closeVideo"]
        let playInFeed = app.buttons["clip.playInFeed"]
        XCTAssertTrue(close.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(playInFeed.waitForExistence(timeout: 5), app.debugDescription)
        // The player has stopped moving once its Close button can be tapped; the frames below are read after that.
        XCTAssertTrue(waitUntilHittable(close), app.debugDescription)
        let swipesBefore = beforeScrolling(app)

        var swipes = 0
        while !screen.contains(playInFeed.frame) && swipes < 5 {
            app.swipeUp()
            swipes += 1
        }
        // A bar that fits would pass everything below without the scrolling fallback ever being used.
        XCTAssertGreaterThan(
            swipes + swipesBefore, 0, "the bar fits without scrolling, so this test no longer reaches the fallback")
        XCTAssertTrue(
            screen.contains(playInFeed.frame), "Play in Feed runs off the screen: \(playInFeed.frame) in \(screen)")
        XCTAssertTrue(screen.contains(close.frame), "Close went with the bar: \(close.frame) in \(screen)")

        // On screen is not enough: the tap must reach the button, which closes the player and opens the feed.
        playInFeed.tap()
        let playerGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: close)
        XCTAssertEqual(XCTWaiter().wait(for: [playerGone], timeout: 15), .completed, app.debugDescription)
        XCTAssertTrue(app.buttons["feed.like"].waitForExistence(timeout: 20), app.debugDescription)
    }

    // MARK: - The photo viewer at the largest text size

    /// The viewer's own photo post (`UITEST_PHOTO_POST`), opened from the profile grid: Close can be tapped and the
    /// handle is drawn whole on the screen. The own profile gives the handle as a text (no `clip.author` button: that
    /// is another person's post), so it is found by its words.
    @MainActor
    func testThePhotoViewerKeepsItsButtonsReachableAtTheLargestTextSize() throws {
        let app = launch(["UITEST_PHOTO_POST"], textSize: Self.largestText)
        XCTAssertTrue(toPhotoViewer(app), app.debugDescription)
        let close = app.buttons["clip.closeVideo"]
        XCTAssertTrue(waitUntilHittable(close), "Close is covered: \(app.debugDescription)")
        // The profile under the viewer has the same handle; the viewer's is the one that is not covered.
        let handles = app.staticTexts.matching(NSPredicate(format: "label == %@", "@marauders"))
        let author = try XCTUnwrap(handles.allElementsBoundByIndex.first { $0.isHittable }, app.debugDescription)
        let screen = app.windows.firstMatch.frame
        XCTAssertTrue(screen.contains(author.frame), "the handle is cut off: \(author.frame) on \(screen)")
    }

    // MARK: - Apple's audit of the main screens

    // One test per screen, so a failure names the screen that has it.

    @MainActor
    func testTheFeedWithAPhotoPostPassesTheStableAudits() throws {
        let app = launch(["UITEST_PHOTO_POST"])
        XCTAssertTrue(
            app.descendants(matching: .any)["feed.photos"].waitForExistence(timeout: 25), app.debugDescription)
        XCTAssertTrue(toFeed(app), app.debugDescription)
        try audit(app)
    }

    @MainActor
    func testThePhotoViewerPassesTheStableAudits() throws {
        let app = launch(["UITEST_PHOTO_POST"])
        XCTAssertTrue(toPhotoViewer(app), app.debugDescription)
        try audit(app)
    }

    @MainActor
    func testTheFeedPassesTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toFeed(app), app.debugDescription)
        try audit(app)
    }

    /// The feed when a filter leaves nothing: the answer with its Show all button, under the two filter buttons. The
    /// fixture clip is a woman's, so Male leaves nothing.
    @MainActor
    func testTheFeedEmptyAnswerPassesTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toFeed(app), app.debugDescription)
        let filter = app.buttons["feed.sexFilter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10), app.debugDescription)
        filter.tap()
        let male = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "feed.sexFilter.male", "Male")
        ).firstMatch
        XCTAssertTrue(male.waitForExistence(timeout: 10), app.debugDescription)
        male.tap()
        XCTAssertTrue(app.buttons["feed.showAll"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["feed.noMatch"].exists, app.debugDescription)
        try audit(app)
    }

    /// A long caption is cut and offers "more": that button needs a name, a role and a hit area of its own.
    @MainActor
    func testTheFeedWithALongCaptionPassesTheStableAudits() throws {
        let app = launch(["UITEST_LONG_CAPTION"])
        XCTAssertTrue(toFeed(app), app.debugDescription)
        XCTAssertTrue(app.buttons["feed.captionToggle"].waitForExistence(timeout: 10), app.debugDescription)
        try audit(app)
    }

    @MainActor
    func testCommentsPassTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toComments(app), app.debugDescription)
        try audit(app)
    }

    /// The sheet that reports a clip, as it opens: the seven reasons, the note, the switch that also blocks the author.
    @MainActor
    func testReportSheetPassesTheStableAudits() throws {
        let app = launch(["UITEST_SHOW_MORE"])
        XCTAssertTrue(toReportSheet(app), app.debugDescription)
        try audit(app)
    }

    @MainActor
    func testTheMapPassesTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toTab(app, "Map", root: "map.root"), app.debugDescription)
        try audit(app)
    }

    @MainActor
    func testUploadPassesTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toTab(app, "Upload", root: "upload.root"), app.debugDescription)
        try audit(app)
    }

    /// The form holding three photos (`UITEST_PICKED_PHOTOS`): the strip, its photos and their remove buttons.
    @MainActor
    func testUploadWithPhotosPassesTheStableAudits() throws {
        let app = launch(["UITEST_PICKED_PHOTOS"])
        XCTAssertTrue(toTab(app, "Upload", root: "upload.root"), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any)["upload.photos"].waitForExistence(timeout: 15), app.debugDescription)
        try audit(app)
    }

    /// At the largest text size a photo's remove button can still be tapped, and its hit area stays at least 44 pt.
    @MainActor
    func testTheRemoveButtonsStayReachableAtTheLargestTextSize() throws {
        let app = launch(["UITEST_PICKED_PHOTOS"], textSize: Self.largestText)
        XCTAssertTrue(toTab(app, "Upload", root: "upload.root"), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any)["upload.photos"].waitForExistence(timeout: 15), app.debugDescription)
        let remove = app.descendants(matching: .any)["upload.removePhoto.1"].firstMatch
        XCTAssertTrue(waitUntilHittable(remove), "Remove photo 1 is covered: \(app.debugDescription)")
        XCTAssertGreaterThanOrEqual(remove.frame.width, 44, "\(remove.frame)")
        XCTAssertGreaterThanOrEqual(remove.frame.height, 44, "\(remove.frame)")
        try audit(app)
    }

    @MainActor
    func testProfilePassesTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toTab(app, "Profile", root: "profile.root"), app.debugDescription)
        try audit(app)
    }

    @MainActor
    func testSettingsPassesTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toSettings(app), app.debugDescription)
        try audit(app)
    }

    /// Settings › Account › Blocked accounts with one row: the avatar, the handle, the Unblock button and the footer.
    @MainActor
    func testBlockedAccountsPassesTheStableAudits() throws {
        let app = launch(["UITEST_SHOW_MORE"])
        XCTAssertTrue(toBlockedAccounts(app), app.debugDescription)
        try audit(app)
    }

    /// The sheet that deletes the account, as it opens (its first phase: what goes, and the button that confirms).
    @MainActor
    func testDeleteAccountSheetPassesTheStableAudits() throws {
        let app = launch()
        XCTAssertTrue(toDeleteAccountSheet(app), app.debugDescription)
        try audit(app)
    }

    /// A guest who likes a clip meets the sign-in sheet.
    @MainActor
    func testTheSignInSheetPassesTheStableAudits() throws {
        let app = launch(["UITEST_GUEST"])
        XCTAssertTrue(toSignInSheet(app), app.debugDescription)
        try audit(app)
    }

    // MARK: - The Update screen

    /// `UITEST_UPDATE_REQUIRED` makes the force-update gate say that this build is too old (docs/adr/012-force-update.md):
    /// the Update screen takes the app's place, with its title, its text and one button.
    @MainActor
    func testTheUpdateScreenShowsTitleTextAndButtonInPlaceOfTheApp() throws {
        let app = launch(["UITEST_UPDATE_REQUIRED"])

        XCTAssertTrue(app.staticTexts["Update required"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(
            app.staticTexts["This version of Marauders is too old to keep working. Update to continue."].exists,
            app.debugDescription)
        let update = app.buttons["Update"]
        XCTAssertTrue(update.exists, app.debugDescription)
        XCTAssertTrue(update.isHittable, app.debugDescription)
        XCTAssertGreaterThanOrEqual(update.frame.height, 44, "the button is smaller than a tap target")
        XCTAssertFalse(app.otherElements["feed.root"].exists, "the app is behind the screen, not under it")
    }

    /// The content scrolls, so the button stays reachable when the text takes more than the screen. The button is not
    /// tapped: it opens Safari.
    @MainActor
    func testTheUpdateScreenCanBeReachedAtTheLargestTextSize() throws {
        let app = launch(["UITEST_UPDATE_REQUIRED"], textSize: Self.largestText)

        XCTAssertTrue(app.staticTexts["Update required"].waitForExistence(timeout: 15), app.debugDescription)
        let update = app.buttons["Update"]
        XCTAssertTrue(update.exists, app.debugDescription)
        if !update.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(waitUntilHittable(update), "the Update button cannot be reached: \(app.debugDescription)")
    }

    @MainActor
    func testTheUpdateScreenPassesTheStableAudits() throws {
        let app = launch(["UITEST_UPDATE_REQUIRED"])
        XCTAssertTrue(app.staticTexts["Update required"].waitForExistence(timeout: 15), app.debugDescription)

        try audit(app)
    }

    /// A launch that knows nothing starts as the app. When the fresh answer says this build is too old, the window
    /// swaps to the Update screen by itself, with no relaunch. `UITEST_UPDATE_REQUIRED_AFTER_REFRESH` makes that answer
    /// come some seconds after the launch.
    @MainActor
    func testTheWindowSwapsToTheUpdateScreenWhenTheFreshAnswerRaisesTheMinimum() throws {
        let app = launch(["UITEST_UPDATE_REQUIRED_AFTER_REFRESH"])
        XCTAssertTrue(toFeed(app), "the window must start as the app: \(app.debugDescription)")

        XCTAssertTrue(
            app.staticTexts["Update required"].waitForExistence(timeout: 30),
            "the window did not swap to the Update screen: \(app.debugDescription)")
        XCTAssertTrue(app.buttons["Update"].exists, app.debugDescription)
        XCTAssertFalse(app.otherElements["feed.root"].exists, "the app is behind the screen, not under it")
    }

    /// The other way round: a launch that kept "required" starts on the Update screen, and a fresh answer with no gate
    /// opens the app by itself (`UITEST_UPDATE_LIFTED_AFTER_REFRESH`).
    @MainActor
    func testTheWindowOpensTheAppWhenTheFreshAnswerLiftsTheMinimum() throws {
        let app = launch(["UITEST_UPDATE_LIFTED_AFTER_REFRESH"])
        XCTAssertTrue(
            app.staticTexts["Update required"].waitForExistence(timeout: 15),
            "the window must start on the Update screen: \(app.debugDescription)")

        XCTAssertTrue(toFeed(app), "the window did not open the app: \(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["Update required"].exists, "the Update screen is still up")
    }

    /// Under `UITEST` the gate is off unless the flag is passed, so every other UI test sees the app and never the
    /// screen.
    @MainActor
    func testWithoutTheFlagTheUpdateScreenIsNeverShown() throws {
        let app = launch()

        XCTAssertTrue(toFeed(app), app.debugDescription)
        XCTAssertFalse(app.staticTexts["Update required"].exists)
    }

    // MARK: - The location screen

    /// `UITEST_LAUNCH_LOCATION_DENIED` makes the launch gate say that location is not allowed
    /// (docs/adr/023-launch-location-gate.md): the screen that sends the viewer to Settings takes the app's place, with
    /// its title, its text and one button.
    @MainActor
    func testTheLocationScreenShowsTitleTextAndButtonInPlaceOfTheApp() throws {
        let app = launch(["UITEST_LAUNCH_LOCATION_DENIED"])

        XCTAssertTrue(app.staticTexts["Location required"].waitForExistence(timeout: 15), app.debugDescription)
        // The sentence is longer than the 128 characters a string subscript takes, so it is matched by its label.
        let sentence =
            "Marauders uses your location to show the clips people like most near you. Turn on location for Marauders in Settings to continue."
        XCTAssertTrue(
            app.staticTexts.matching(NSPredicate(format: "label == %@", sentence)).firstMatch.exists,
            app.debugDescription)
        let settings = app.buttons["Open Settings"]
        XCTAssertTrue(settings.exists, app.debugDescription)
        XCTAssertTrue(settings.isHittable, app.debugDescription)
        XCTAssertGreaterThanOrEqual(settings.frame.height, 44, "the button is smaller than a tap target")
        XCTAssertFalse(app.otherElements["feed.root"].exists, "the app is behind the screen, not under it")
    }

    /// The content scrolls, so the button stays reachable when the text takes more than the screen. The button is not
    /// tapped: it opens Settings.
    @MainActor
    func testTheLocationScreenCanBeReachedAtTheLargestTextSize() throws {
        let app = launch(["UITEST_LAUNCH_LOCATION_DENIED"], textSize: Self.largestText)

        XCTAssertTrue(app.staticTexts["Location required"].waitForExistence(timeout: 15), app.debugDescription)
        let settings = app.buttons["Open Settings"]
        XCTAssertTrue(settings.exists, app.debugDescription)
        if !settings.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(
            waitUntilHittable(settings), "the Open Settings button cannot be reached: \(app.debugDescription)")
    }

    @MainActor
    func testTheLocationScreenPassesTheStableAudits() throws {
        let app = launch(["UITEST_LAUNCH_LOCATION_DENIED"])
        XCTAssertTrue(app.staticTexts["Location required"].waitForExistence(timeout: 15), app.debugDescription)

        try audit(app)
    }

    // MARK: - Chat

    /// The microphone (which stands where Send does while the field is empty), Send and the reading-language header, which
    /// the app draws, have a name and a frame of at least 44 × 44, and at the largest text size the composer and Send stay
    /// on screen. The envelope is a toolbar item: the navigation bar sizes it, as it does the system's Sign Out beside it,
    /// so it is held to that bar's height and not to 44 points. Its touch area is covered by the hit-region audit of
    /// `testProfilePassesTheStableAudits` and by the phone check.
    @MainActor
    func testTheChatControlsAreAtLeast44PointsAndLabelled() throws {
        let app = launch()
        let envelope = toChatEnvelope(app)
        let signOut = app.buttons["profile.signOut"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(envelope.label, "Messages")
        XCTAssertGreaterThanOrEqual(envelope.frame.width, 44, "envelope is \(envelope.frame.size)")
        XCTAssertGreaterThanOrEqual(
            envelope.frame.height, signOut.frame.height,
            "envelope is \(envelope.frame.size), Sign Out \(signOut.frame.size): \(app.debugDescription)")

        toChatConversation(app)
        let microphone = app.buttons["chat.voice.record"]
        XCTAssertTrue(microphone.waitForExistence(timeout: 10), app.debugDescription)
        assertLabelledAndAtLeast44(microphone, name: "microphone", in: app)
        typeInTheComposer(app)
        let send = app.buttons["chat.send"]
        let reading = app.buttons["chat.readingLanguage"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(reading.waitForExistence(timeout: 10), app.debugDescription)
        assertLabelledAndAtLeast44(send, name: "Send", in: app)
        assertLabelledAndAtLeast44(reading, name: "reading language", in: app)
        XCTAssertEqual(send.label, "Send")
        XCTAssertTrue(reading.label.hasPrefix("Reading in:"), reading.label)
        // VoiceOver hears who wrote each message: the label stays the text, the value is the sender.
        let messages = app.descendants(matching: .any).matching(identifier: "chat.message")
        let mine = messages.matching(NSPredicate(format: "label == %@", "Hi! I'm good, thanks.")).firstMatch
        XCTAssertTrue(mine.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(mine.value as? String, "You")
        let theirs = messages.matching(NSPredicate(format: "value == %@", "@friend")).firstMatch
        XCTAssertTrue(theirs.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertNotEqual(theirs.label, mine.label)
        app.terminate()

        let big = launch(textSize: Self.largestText)
        toChatConversation(big)
        let window = big.windows.firstMatch.frame
        let composer = big.descendants(matching: .any)["chat.composer"].firstMatch
        let bigMicrophone = big.buttons["chat.voice.record"]
        XCTAssertTrue(composer.waitForExistence(timeout: 10), big.debugDescription)
        XCTAssertTrue(bigMicrophone.waitForExistence(timeout: 10), big.debugDescription)
        assertLabelledAndAtLeast44(bigMicrophone, name: "microphone at the largest size", in: big)
        typeInTheComposer(big)
        let bigSend = big.buttons["chat.send"]
        XCTAssertTrue(bigSend.waitForExistence(timeout: 10), big.debugDescription)
        for (name, control) in [("composer", composer), ("Send", bigSend)] {
            XCTAssertTrue(window.contains(control.frame), "\(name) runs off screen at \(control.frame)")
            XCTAssertTrue(waitUntilHittable(control), "\(name) cannot be reached: \(big.debugDescription)")
        }
        assertLabelledAndAtLeast44(bigSend, name: "Send at the largest size", in: big)
        let shot = XCTAttachment(screenshot: big.screenshot())
        shot.name = "chat-largest-text"
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// The review card of a voice message whose language needs a speech pack that this iPhone does not have yet, at the
    /// largest text size. Download is the only way to get text in this state, so the sentence and the button are on
    /// screen at rest, without a scroll: the sentence whole, Download under it and clear of the Record again and Send row.
    /// A limit of 240 points on the text area, button included, used to cut the sentence and put Download below its edge.
    ///
    /// The card is taller here than the room the conversation gives it (826 points against 611 on an iPhone 17), so it
    /// is one column that scrolls inside that room: its frame lies between the navigation bar and the tab bar, and a
    /// swipe up on it brings Record again and Send into the card and above the tab bar. A card that was drawn at its own
    /// height ran under both bars, and Send was under the tab bar or off the screen.
    @MainActor
    func testThePackMissingNoteAndDownloadAreInViewAtTheLargestTextSize() throws {
        let app = launch(["UITEST_CHAT_VOICE_SEED", "UITEST_VOICE_PACK_MISSING"], textSize: Self.largestText)
        let card = toTheReviewCard(app)
        chooseSpokenLanguage("Russian", in: app)

        let note = app.descendants(matching: .any)["chat.voice.text"].firstMatch
        let download = app.buttons["chat.voice.download"]
        let recordAgain = app.buttons["chat.voice.recordAgain"]
        let send = app.buttons["chat.voice.send"]
        XCTAssertTrue(download.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(recordAgain.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(note.label, "To write down Russian, this iPhone needs a speech pack from Apple.")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "chat-voice-pack-missing-largest-text"
        shot.lifetime = .keepAlways
        add(shot)

        // Hittable says the button is drawn where a finger can reach it, not below the edge of a clipped area.
        XCTAssertTrue(
            waitUntilHittable(download), "Download cannot be tapped at rest: \(download.frame): \(app.debugDescription)"
        )
        let window = app.windows.firstMatch.frame
        XCTAssertTrue(window.contains(note.frame), "the note runs off the screen: \(note.frame) in \(window)")
        XCTAssertTrue(window.contains(download.frame), "Download runs off the screen: \(download.frame) in \(window)")
        XCTAssertLessThanOrEqual(
            note.frame.maxY, download.frame.minY, "Download is not under the note: \(download.frame) and \(note.frame)")
        XCTAssertLessThanOrEqual(
            download.frame.maxY, recordAgain.frame.minY,
            "Download is not clear of Record again: \(download.frame) and \(recordAgain.frame)")

        // The tab bar floats over the bottom of the screen and `isHittable` does not see it, so the frames are compared:
        // the card is between the bars, the sentence and Download are inside it, and Download's middle is above the tab bar.
        assertBetweenTheBars(card, "the card", in: app)
        let box = card.frame.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(box.contains(note.frame), "the sentence is not inside the card: \(note.frame) in \(card.frame)")
        XCTAssertTrue(
            box.contains(download.frame), "Download is not inside the card: \(download.frame) in \(card.frame)")
        XCTAssertLessThanOrEqual(
            download.frame.midY, app.tabBars.firstMatch.frame.minY,
            "Download's middle is under the tab bar: \(download.frame), the bar starts at \(app.tabBars.firstMatch.frame.minY)"
        )
        for (name, control) in [("Record again", recordAgain), ("Send", send)] {
            XCTAssertTrue(
                scrollUntilReachable(control, in: card, app),
                "\(name) cannot be reached in three swipes: \(control.frame) in \(card.frame): \(app.debugDescription)")
        }
    }

    /// The review card at the largest text size in three states of its text: before a language is chosen, with the short
    /// transcript of the UI tests, and failed. In each of them the card lies between the navigation bar and the tab bar,
    /// and what the sender needs (Try again, Record again and Send) can be reached. A transcript long enough to make the
    /// card scroll as a whole is `testALongTranscriptMakesTheReviewCardScrollAsAWholeAtTheLargestTextSize`.
    @MainActor
    func testTheReviewCardStaysBetweenTheBarsInEveryStateAtTheLargestTextSize() throws {
        let app = launch(["UITEST_CHAT_VOICE_SEED", "UITEST_VOICE_PACK_MISSING"], textSize: Self.largestText)
        let card = toTheReviewCard(app)
        assertBetweenTheBars(card, "the card before a language is chosen", in: app)
        chooseSpokenLanguage("Thai", in: app)
        let words = app.descendants(matching: .any)["chat.voice.text"].firstMatch
        XCTAssertTrue(waitUntilLabel(words, is: "สวัสดี วันนี้เป็นอย่างไรบ้าง"), app.debugDescription)
        assertBetweenTheBars(card, "the card with a transcript", in: app)
        for (name, id) in [("Record again", "chat.voice.recordAgain"), ("Send", "chat.voice.send")] {
            XCTAssertTrue(
                scrollUntilReachable(app.buttons[id], in: card, app),
                "\(name) cannot be reached with a transcript: \(card.frame): \(app.debugDescription)")
        }
        app.terminate()

        let failing = launch(["UITEST_CHAT_VOICE_SEED", "UITEST_VOICE_TRANSCRIBE_FAILS"], textSize: Self.largestText)
        let failedCard = toTheReviewCard(failing)
        chooseSpokenLanguage("Thai", in: failing)
        XCTAssertTrue(failing.buttons["chat.voice.tryAgain"].waitForExistence(timeout: 10), failing.debugDescription)
        assertBetweenTheBars(failedCard, "the failed card", in: failing)
        let shot = XCTAttachment(screenshot: failing.screenshot())
        shot.name = "chat-voice-failed-largest-text"
        shot.lifetime = .keepAlways
        add(shot)
        let controls = [
            ("Try again", "chat.voice.tryAgain"), ("Record again", "chat.voice.recordAgain"),
            ("Send", "chat.voice.send"),
        ]
        for (name, id) in controls {
            XCTAssertTrue(
                scrollUntilReachable(failing.buttons[id], in: failedCard, failing),
                "\(name) cannot be reached when the text failed: \(failedCard.frame): \(failing.debugDescription)")
        }
    }

    /// R88/R89: at the largest text size a card whose transcript runs to a minute of speech is taller than the room, so
    /// the card scrolls as a whole (a scroll view that carries the card's identifier), stays between the bars, and Send is
    /// reached by scrolling it. Without that scroll the card is squeezed into the room and this test fails.
    @MainActor
    func testALongTranscriptMakesTheReviewCardScrollAsAWholeAtTheLargestTextSize() throws {
        let app = launch(["UITEST_CHAT_VOICE_SEED", "UITEST_VOICE_LONG_TRANSCRIPT"], textSize: Self.largestText)
        let card = toTheReviewCard(app)
        chooseSpokenLanguage("Thai", in: app)
        let words = app.descendants(matching: .any)["chat.voice.text"].firstMatch
        // The text of `UITEST_VOICE_LONG_TRANSCRIPT`: the Thai text twenty times over.
        let long = Array(repeating: "สวัสดี วันนี้เป็นอย่างไรบ้าง", count: 20).joined(separator: " ")
        XCTAssertTrue(waitUntilLabel(words, is: long), "no long transcript: \(app.debugDescription)")
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "chat-voice-long-transcript-largest-text"
        shot.lifetime = .keepAlways
        add(shot)

        XCTAssertEqual(card.elementType, .scrollView, "the card does not scroll as a whole: \(app.debugDescription)")
        assertBetweenTheBars(card, "the card with a long transcript", in: app)
        // A minute of words at this size is taller than three of the other states' swipes reach, so this card is swiped
        // until Send is reachable, at most ten times, and the number it took is reported.
        let send = app.buttons["chat.voice.send"]
        var swipes = 0
        while !isReachable(send, in: card, app), swipes < 10 {
            card.swipeUp()
            swipes += 1
        }
        XCTContext.runActivity(named: "Send was reached after \(swipes) swipe(s)") { _ in }
        XCTAssertTrue(
            isReachable(send, in: card, app),
            "Send cannot be reached in ten swipes: \(send.frame) in \(card.frame): \(app.debugDescription)")
        assertBetweenTheBars(card, "the card after scrolling", in: app)
    }

    /// `control` is inside the card (what is drawn of a column that scrolls is its box), above the top of the tab bar and
    /// hittable: what `scrollUntilReachable` waits for.
    @MainActor
    private func isReachable(_ control: XCUIElement, in card: XCUIElement, _ app: XCUIApplication) -> Bool {
        control.exists && card.frame.insetBy(dx: -1, dy: -1).contains(control.frame)
            && control.frame.maxY <= app.tabBars.firstMatch.frame.minY && control.isHittable
    }

    /// At the default text size nothing about the card changes: it is drawn at its own height, with nothing to scroll,
    /// between the bars, and Send is above the tab bar at rest.
    @MainActor
    func testTheReviewCardIsDrawnWholeAtTheDefaultTextSize() throws {
        let app = launch(["UITEST_CHAT_VOICE_SEED", "UITEST_VOICE_PACK_MISSING"])
        let card = toTheReviewCard(app)
        chooseSpokenLanguage("Russian", in: app)
        let download = app.buttons["chat.voice.download"]
        let send = app.buttons["chat.voice.send"]
        XCTAssertTrue(download.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(send.waitForExistence(timeout: 10), app.debugDescription)
        assertBetweenTheBars(card, "the card", in: app)
        // A card that scrolls is drawn as a scroll view that carries the card's identifier.
        XCTAssertNotEqual(card.elementType, .scrollView, "the card scrolls although it fits: \(app.debugDescription)")
        let box = card.frame.insetBy(dx: -1, dy: -1)
        for (name, control) in [("Download", download), ("Send", send)] {
            XCTAssertTrue(
                box.contains(control.frame), "\(name) is not inside the card: \(control.frame) in \(card.frame)")
            XCTAssertLessThanOrEqual(
                control.frame.maxY, app.tabBars.firstMatch.frame.minY,
                "\(name) is under the tab bar: \(control.frame), the bar starts at \(app.tabBars.firstMatch.frame.minY)"
            )
            XCTAssertTrue(waitUntilHittable(control), "\(name) cannot be tapped at rest: \(app.debugDescription)")
        }
    }

    /// Every control of a voice message has a name and a touch target of at least 44 × 44 points, in the state that shows
    /// it: the microphone of the idle composer, Stop and Cancel while a recording runs, Replay, the language chip, Record
    /// again and Send in the review card, Play on a received voice message and Listen under its translation. At the
    /// largest text size the microphone, Stop and Cancel stay on screen between the navigation bar and the tab bar, the
    /// speech pack's note stays on screen, and each of the card's controls (Replay, the chip, Download, Record again and
    /// Send) can be reached, the card being swiped up at most three times for each one that is not reachable as it is.
    @MainActor
    func testTheVoiceControlsAreAtLeast44PointsAndLabelled() throws {
        let app = launch(["UITEST_CHAT_VOICE_SEED"])
        toChatConversation(app)
        let all = app.descendants(matching: .any)

        // A received voice message: Play on each bubble, Listen under the one with words.
        let plays = all.matching(identifier: "chat.voice.play")
        let listen = all["chat.listen"]
        XCTAssertTrue(plays.element(boundBy: 1).waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(listen.waitForExistence(timeout: 15), app.debugDescription)
        for index in 0..<plays.count {
            assertLabelledAndAtLeast44(plays.element(boundBy: index), name: "Play \(index + 1)", in: app)
        }
        assertLabelledAndAtLeast44(listen, name: "Listen", in: app)

        // The idle composer, then a recording that runs.
        let microphone = app.buttons["chat.voice.record"]
        XCTAssertTrue(microphone.waitForExistence(timeout: 10), app.debugDescription)
        assertLabelledAndAtLeast44(microphone, name: "the microphone", in: app)
        microphone.tap()
        let stop = app.buttons["chat.voice.stop"]
        let cancel = app.buttons["chat.voice.cancel"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), app.debugDescription)
        assertLabelledAndAtLeast44(stop, name: "Stop recording", in: app)
        assertLabelledAndAtLeast44(cancel, name: "Cancel recording", in: app)
        stop.tap()

        // The review card.
        XCTAssertTrue(all["chat.voice.card"].waitForExistence(timeout: 10), app.debugDescription)
        let cardControls = [
            ("Replay", "chat.voice.replay"), ("the language chip", "chat.voice.language"),
            ("Record again", "chat.voice.recordAgain"), ("Send", "chat.voice.send"),
        ]
        for (name, id) in cardControls {
            let control = app.buttons[id]
            XCTAssertTrue(control.waitForExistence(timeout: 10), "\(name) is not in the card: \(app.debugDescription)")
            assertLabelledAndAtLeast44(control, name: name, in: app)
        }
        app.terminate()

        // The largest text size, with a speech pack to download in the card.
        let big = launch(["UITEST_CHAT_VOICE_SEED", "UITEST_VOICE_PACK_MISSING"], textSize: Self.largestText)
        toChatConversation(big)
        let window = big.windows.firstMatch.frame
        let bigMicrophone = big.buttons["chat.voice.record"]
        XCTAssertTrue(bigMicrophone.waitForExistence(timeout: 10), big.debugDescription)
        assertLabelledAndAtLeast44(bigMicrophone, name: "the microphone at the largest size", in: big)
        XCTAssertTrue(window.contains(bigMicrophone.frame), "the microphone runs off screen at \(bigMicrophone.frame)")
        // The tab bar floats over the content and `isHittable` does not see it, so the frames are compared.
        assertBetweenTheBars(bigMicrophone, "the microphone at the largest size", in: big)
        bigMicrophone.tap()
        let bigStop = big.buttons["chat.voice.stop"]
        let bigCancel = big.buttons["chat.voice.cancel"]
        XCTAssertTrue(bigStop.waitForExistence(timeout: 10), big.debugDescription)
        XCTAssertTrue(bigCancel.waitForExistence(timeout: 10), big.debugDescription)
        for (name, control) in [("Stop recording", bigStop), ("Cancel recording", bigCancel)] {
            assertLabelledAndAtLeast44(control, name: "\(name) at the largest size", in: big)
            XCTAssertTrue(window.contains(control.frame), "\(name) runs off screen at \(control.frame)")
            assertBetweenTheBars(control, "\(name) at the largest size", in: big)
        }
        bigStop.tap()
        let card = big.descendants(matching: .any)["chat.voice.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), big.debugDescription)
        chooseSpokenLanguage("Russian", in: big)
        let note = big.descendants(matching: .any)["chat.voice.text"].firstMatch
        XCTAssertTrue(big.buttons["chat.voice.download"].waitForExistence(timeout: 10), big.debugDescription)
        XCTAssertFalse(note.label.isEmpty, "the speech pack's note has no text")
        XCTAssertTrue(window.contains(note.frame), "the note runs off screen at \(note.frame)")
        // Each control is checked as it is, and the card is swiped up (at most three times) only when it is not reachable.
        let bigCardControls = [
            ("Replay", "chat.voice.replay"), ("the language chip", "chat.voice.language"),
            ("Download", "chat.voice.download"), ("Record again", "chat.voice.recordAgain"),
            ("Send", "chat.voice.send"),
        ]
        for (name, id) in bigCardControls {
            let control = big.buttons[id]
            XCTAssertTrue(
                scrollUntilReachable(control, in: card, big),
                "\(name) cannot be reached in three swipes: \(control.frame) in \(card.frame): \(big.debugDescription)")
            assertLabelledAndAtLeast44(control, name: "\(name) at the largest size", in: big)
        }
    }

    // MARK: - Helpers

    @MainActor
    private func launch(_ flags: [String] = [], textSize: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        // English keeps label lookups stable on devices set to another language.
        var arguments = ["UITEST", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + flags
        if let textSize { arguments += ["-UIPreferredContentSizeCategoryName", textSize] }
        app.launchArguments = arguments
        app.launchEnvironment["UITEST"] = "1"
        app.launch()
        return app
    }

    /// The buttons of the feed's rail that are on screen for the fixture clip.
    @MainActor
    private func railButtons(_ app: XCUIApplication) -> [XCUIElement] {
        ["feed.like", "feed.comments", "feed.avatar"].map { app.buttons[$0] }.filter { $0.exists }
    }

    /// `suffix` is the last words of the caption: "The end." for the long English fixture, "จบ" for the long Thai one.
    @MainActor
    private func assertTheCaptionIsClearOfTheRail(
        _ app: XCUIApplication, endsWith suffix: String = "The end.", file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let caption = app.staticTexts["feed.caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 15), app.debugDescription, file: file, line: line)
        XCTAssertTrue(
            app.buttons["feed.like"].waitForExistence(timeout: 15), app.debugDescription, file: file, line: line)
        let railLeft = railButtons(app).map { $0.frame.minX }.min() ?? .greatestFiniteMagnitude
        XCTAssertLessThan(caption.frame.maxX, railLeft, "the caption runs under the rail", file: file, line: line)
        // VoiceOver reads all of the caption, although only the first lines of a long one are drawn.
        XCTAssertTrue(caption.label.hasSuffix(suffix), caption.label, file: file, line: line)
    }

    /// The long Thai caption of the fixture, once translated: the caption, the note's words and its button all end left
    /// of the rail, and "more" is there, since the translated caption is cut too. The note only exists once the
    /// translation has landed, so it is waited for first, and the caption measured after it is the translated one.
    @MainActor
    private func assertATranslatedCaptionAndItsNoteAreClearOfTheRail(
        _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        let note = app.staticTexts["caption.note"]
        let swap = app.buttons["caption.toggle"]
        XCTAssertTrue(note.waitForExistence(timeout: 20), app.debugDescription, file: file, line: line)
        XCTAssertTrue(swap.waitForExistence(timeout: 5), app.debugDescription, file: file, line: line)
        assertTheCaptionIsClearOfTheRail(app, endsWith: "จบ", file: file, line: line)
        XCTAssertTrue(
            app.staticTexts["feed.caption"].label.hasPrefix("Translated: "), app.staticTexts["feed.caption"].label,
            file: file, line: line)

        let railLeft = railButtons(app).map { $0.frame.minX }.min() ?? .greatestFiniteMagnitude
        XCTAssertLessThan(note.frame.maxX, railLeft, "the note runs under the rail", file: file, line: line)
        XCTAssertLessThan(swap.frame.maxX, railLeft, "the note's button runs under the rail", file: file, line: line)
        assertLabelledAndAtLeast44(swap, name: "Show original", in: app, file: file, line: line)
        XCTAssertEqual(app.buttons["feed.captionToggle"].label, "more", file: file, line: line)
    }

    @MainActor
    private func waitUntilLabel(_ element: XCUIElement, is label: String, timeout: TimeInterval = 10) -> Bool {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter().wait(for: [matches], timeout: timeout) == .completed
    }

    @MainActor
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    /// The element lies between the bottom of the navigation bar and the top of the tab bar: the part of the screen that
    /// the conversation owns. The tab bar floats over the content, and `isHittable` does not see it, so the frames are
    /// what is compared.
    @MainActor
    private func assertBetweenTheBars(
        _ element: XCUIElement, _ name: String, in app: XCUIApplication, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let navigationBar = app.navigationBars.firstMatch
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(navigationBar.exists && tabBar.exists, app.debugDescription, file: file, line: line)
        XCTAssertGreaterThanOrEqual(
            element.frame.minY, navigationBar.frame.maxY,
            "\(name) runs under the navigation bar: \(element.frame), the bar ends at \(navigationBar.frame.maxY)",
            file: file, line: line)
        XCTAssertLessThanOrEqual(
            element.frame.maxY, tabBar.frame.minY,
            "\(name) runs under the tab bar: \(element.frame), the bar starts at \(tabBar.frame.minY)", file: file,
            line: line)
    }

    /// Swipes up on `card`, at most three times, until `control` is hittable, inside the card (what is drawn of a column
    /// that scrolls is its box) and above the top of the tab bar. Returns whether it got there.
    @MainActor
    private func scrollUntilReachable(_ control: XCUIElement, in card: XCUIElement, _ app: XCUIApplication) -> Bool {
        for swipes in 0...3 {
            if control.exists {
                let inTheCard = card.frame.insetBy(dx: -1, dy: -1).contains(control.frame)
                if inTheCard, control.frame.maxY <= app.tabBars.firstMatch.frame.minY, control.isHittable {
                    return true
                }
            }
            if swipes < 3 { card.swipeUp() }
        }
        return false
    }

    // MARK: Audit

    /// Apple's audit of what is on screen, for the three stable kinds. Any report fails the test except the one the
    /// closure answers `true` for: Apple Maps' own "Legal" link, which the audit finds too small and the app does not
    /// draw.
    @MainActor
    private func audit(_ app: XCUIApplication) throws {
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .trait, .hitRegion]) { issue in
            issue.element?.label == "Legal"
        }
    }

    // MARK: Navigation

    @MainActor
    private func toFeed(_ app: XCUIApplication) -> Bool {
        app.otherElements["feed.root"].waitForExistence(timeout: 25)
            && app.buttons["feed.like"].waitForExistence(timeout: 10)
    }

    @MainActor
    private func toComments(_ app: XCUIApplication) -> Bool {
        guard toFeed(app) else { return false }
        let button = app.buttons["feed.comments"]
        guard button.waitForExistence(timeout: 10) else { return false }
        button.tap()
        return app.descendants(matching: .any)["comments.root"].waitForExistence(timeout: 15)
    }

    /// The rail's More, then "Report this clip": the report sheet of the fixture clip. The menu item is found by its
    /// identifier, or by its English label where XCUITest does not expose the identifier of a menu item.
    @MainActor
    private func toReportSheet(_ app: XCUIApplication) -> Bool {
        guard toFeed(app) else { return false }
        let more = app.buttons["feed.more"]
        guard more.waitForExistence(timeout: 10) else { return false }
        more.tap()
        let report = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "moderation.report", "Report this clip")
        ).firstMatch
        guard report.waitForExistence(timeout: 10) else { return false }
        report.tap()
        return app.descendants(matching: .any)["report.sheet"].waitForExistence(timeout: 15)
    }

    @MainActor
    private func toTab(_ app: XCUIApplication, _ tab: String, root: String) -> Bool {
        let button = app.tabBars.buttons[tab]
        guard button.waitForExistence(timeout: 25) else { return false }
        button.tap()
        return app.descendants(matching: .any)[root].waitForExistence(timeout: 15)
    }

    /// The Profile tab, then the first post of the grid: the photo post under `UITEST_PHOTO_POST`, in the photo viewer.
    /// At the largest text size the header fills the screen and the grid is built only as it comes into view: swipes
    /// up until the post can be tapped.
    @MainActor
    private func toPhotoViewer(_ app: XCUIApplication) -> Bool {
        guard toTab(app, "Profile", root: "profile.root") else { return false }
        let post = app.buttons.matching(identifier: "profile.clip").firstMatch
        _ = post.waitForExistence(timeout: 10)
        for _ in 0..<5 where !(post.exists && post.isHittable) {
            app.swipeUp()
        }
        guard post.exists, post.isHittable else { return false }
        post.tap()
        return app.descendants(matching: .any)["viewer.photos"].waitForExistence(timeout: 15)
    }

    /// A guest is asked to sign in when they like a clip.
    @MainActor
    private func toSignInSheet(_ app: XCUIApplication) -> Bool {
        guard toFeed(app) else { return false }
        app.buttons["feed.like"].tap()
        return app.buttons["auth.closeSignIn"].waitForExistence(timeout: 15)
    }

    /// Settings is a tab of its own, or under More when the tab bar has no room for it (Debug builds add Log).
    @MainActor
    private func toSettings(_ app: XCUIApplication) -> Bool {
        let direct = app.tabBars.buttons["Settings"]
        if direct.waitForExistence(timeout: 8) {
            direct.tap()
        } else {
            let more = app.tabBars.buttons["More"]
            guard more.waitForExistence(timeout: 10) else { return false }
            more.tap()
            let row = app.cells.staticTexts["Settings"].firstMatch
            if row.waitForExistence(timeout: 8) { row.tap() }
        }
        return app.descendants(matching: .any)["settings.root"].waitForExistence(timeout: 15)
    }

    /// The fixture clip's author is blocked from the rail, then Settings › Account › Blocked accounts opens with that
    /// one row: an audit of an empty list would leave the row and its Unblock button out. Settings builds its rows as
    /// they come into view, and the Account section is its last: swipes up until the row can be tapped.
    @MainActor
    private func toBlockedAccounts(_ app: XCUIApplication) -> Bool {
        guard toFeed(app) else { return false }
        let more = app.buttons["feed.more"]
        guard more.waitForExistence(timeout: 10) else { return false }
        more.tap()
        let block = app.buttons.matching(
            NSPredicate(format: "identifier == %@ OR label == %@", "moderation.block", "Block @traveler")
        ).firstMatch
        guard block.waitForExistence(timeout: 10) else { return false }
        block.tap()
        let confirm = app.alerts.buttons["Block"]
        guard confirm.waitForExistence(timeout: 10) else { return false }
        confirm.tap()
        // The banner says the block went through; the list is read from the Worker's side of it.
        guard app.staticTexts.matching(identifier: "moderation.banner").firstMatch.waitForExistence(timeout: 10) else {
            return false
        }
        guard toSettings(app) else { return false }
        let link = app.descendants(matching: .any)["settings.blockedAccounts"]
        for _ in 0..<5 where !(link.exists && link.isHittable) {
            app.swipeUp()
        }
        guard link.exists, link.isHittable else { return false }
        link.tap()
        return app.descendants(matching: .any)["blockedAccounts.row"].waitForExistence(timeout: 15)
    }

    /// A frame of 44 points at a fractional position reads a hair under it (a voice bubble's Play button is
    /// 43.99999999999994 tall), so the 44-point check allows a tenth of a point: the rounding of the layout, far from
    /// the points a smaller control would lose.
    private static let frameRounding: CGFloat = 0.1

    @MainActor
    private func assertLabelledAndAtLeast44(
        _ control: XCUIElement, name: String, in app: XCUIApplication, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let size = control.frame.size
        XCTAssertFalse(control.label.isEmpty, "\(name) has no label", file: file, line: line)
        XCTAssertGreaterThanOrEqual(
            size.width, 44 - Self.frameRounding, "\(name) is \(size): \(app.debugDescription)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(
            size.height, 44 - Self.frameRounding, "\(name) is \(size): \(app.debugDescription)", file: file, line: line)
    }

    /// The Profile tab's envelope, on screen.
    @MainActor
    private func toChatEnvelope(_ app: XCUIApplication) -> XCUIElement {
        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 25), app.debugDescription)
        profileTab.tap()
        let envelope = app.buttons["chat.inboxButton"]
        XCTAssertTrue(envelope.waitForExistence(timeout: 15), app.debugDescription)
        return envelope
    }

    /// Types a character, so that Send takes the place the microphone holds while the field is empty.
    @MainActor
    private func typeInTheComposer(_ app: XCUIApplication) {
        let composer = app.descendants(matching: .any)["chat.composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10), app.debugDescription)
        composer.tap()
        composer.typeText("a")
    }

    /// The envelope, then `@friend`'s conversation from the inbox (the UI-test chat seeds it).
    @MainActor
    private func toChatConversation(_ app: XCUIApplication) {
        toChatEnvelope(app).tap()
        let row = app.buttons.matching(identifier: "chat.inbox.row")
            .matching(NSPredicate(format: "label BEGINSWITH %@", "@friend")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["chat.conversation"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// `@friend`'s conversation, a recording (the recorder double answers with three silent seconds) that is stopped, and
    /// the review card that takes the composer's place.
    @MainActor
    private func toTheReviewCard(_ app: XCUIApplication) -> XCUIElement {
        toChatConversation(app)
        let microphone = app.buttons["chat.voice.record"]
        XCTAssertTrue(microphone.waitForExistence(timeout: 10), app.debugDescription)
        microphone.tap()
        let stop = app.buttons["chat.voice.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10), app.debugDescription)
        stop.tap()
        let card = app.descendants(matching: .any)["chat.voice.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        return card
    }

    /// Picks the language the sender spoke from the card's chip.
    @MainActor
    private func chooseSpokenLanguage(_ name: String, in app: XCUIApplication) {
        let chip = app.buttons["chat.voice.language"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), app.debugDescription)
        chip.tap()
        let item = app.buttons[name].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        item.tap()
    }

    /// The Delete Account row is the last of Settings, whose list builds its rows as they come into view: swipes up
    /// until the row can be tapped, then opens the sheet.
    @MainActor
    private func toDeleteAccountSheet(_ app: XCUIApplication) -> Bool {
        guard toSettings(app) else { return false }
        let row = app.buttons["settings.deleteAccount"]
        for _ in 0..<5 where !(row.exists && row.isHittable) {
            app.swipeUp()
        }
        guard row.exists, row.isHittable else { return false }
        row.tap()
        return app.descendants(matching: .any)["deleteAccount.sheet"].waitForExistence(timeout: 10)
    }
}
