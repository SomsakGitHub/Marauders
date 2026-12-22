//
//  MaraudersUITests.swift
//  Marauders
//

import XCTest

final class MaraudersUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testSmokeFeedTabVisibleWithMockData() throws {
        let app = launchApp()

        let feedTab = app.tabBars.buttons["Feed"]
        XCTAssertTrue(feedTab.waitForExistence(timeout: 15))
        XCTAssertTrue(feedTab.isSelected)

        XCTAssertTrue(app.otherElements["feed.root"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testSmokeCanOpenMapTab() throws {
        let app = launchApp()

        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()

        XCTAssertTrue(app.descendants(matching: .any)["map.root"].waitForExistence(timeout: 15))
    }

    @MainActor
    func testPlaceSearchShowsChoicesAndConfirmsSelectedPin() throws {
        let app = launchApp()
        app.tabBars.buttons["Upload"].tap()
        let choose = app.buttons["upload.chooseClipLocation"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.tap()
        let field = app.textFields["upload.clipLocationPicker.searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("CentralWorld Bangkok")
        let results = app.descendants(matching: .any)["upload.clipLocationPicker.results"].firstMatch
        XCTAssertTrue(results.waitForExistence(timeout: 25), app.debugDescription)
        let first = results.buttons.firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertFalse(results.exists)
        app.buttons["upload.clipLocationPicker.confirm"].tap()
        XCTAssertTrue(app.staticTexts["upload.clipLocation.value"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testSmokeUploadTab() throws {
        let app = launchApp()

        let uploadTab = app.tabBars.buttons["Upload"]
        XCTAssertTrue(uploadTab.waitForExistence(timeout: 15))
        uploadTab.tap()

        XCTAssertTrue(app.navigationBars["Upload"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["upload.root"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["upload.pickVideo"].waitForExistence(timeout: 10))
    }

    /// The form offers a video and photos, as two buttons, and holds neither: no strip of photos.
    @MainActor
    func testTheUploadFormOffersVideoAndPhotos() throws {
        let app = launchApp()
        let uploadTab = app.tabBars.buttons["Upload"]
        XCTAssertTrue(uploadTab.waitForExistence(timeout: 15), app.debugDescription)
        uploadTab.tap()

        let pickVideo = app.descendants(matching: .any)["upload.pickVideo"].firstMatch
        let pickPhotos = app.descendants(matching: .any)["upload.pickPhotos"].firstMatch
        XCTAssertTrue(pickVideo.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(pickPhotos.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(pickVideo.isHittable, app.debugDescription)
        XCTAssertTrue(pickPhotos.isHittable, app.debugDescription)
        XCTAssertTrue(pickPhotos.label.contains("Choose Photos"), pickPhotos.label)
        XCTAssertFalse(app.descendants(matching: .any)["upload.photos"].exists, app.debugDescription)
    }

    /// `UITEST_PICKED_PHOTOS` starts the form with the three fixture photos, prepared by the real preparer (the system
    /// picker cannot be driven by a test). Each photo is named by its place and can be removed; once none is left the
    /// form is back to choosing. Nothing is uploaded: the test only reads whether Upload to Feed is enabled.
    @MainActor
    func testPickedPhotosShowInAStripAndEachCanBeRemoved() throws {
        let app = launchApp(extraArguments: ["UITEST_PICKED_PHOTOS"])
        let uploadTab = app.tabBars.buttons["Upload"]
        XCTAssertTrue(uploadTab.waitForExistence(timeout: 15), app.debugDescription)
        uploadTab.tap()

        let strip = app.descendants(matching: .any)["upload.photos"].firstMatch
        XCTAssertTrue(strip.waitForExistence(timeout: 15), app.debugDescription)
        for number in 1...3 {
            let photo = app.descendants(matching: .any)["upload.photo.\(number)"].firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout: 5), app.debugDescription)
            XCTAssertEqual(photo.label, "Photo \(number) of 3")
        }
        let pickPhotos = app.descendants(matching: .any)["upload.pickPhotos"].firstMatch
        XCTAssertTrue(pickPhotos.label.contains("Add Photos"), pickPhotos.label)
        let upload = app.buttons["Upload to Feed"]
        XCTAssertTrue(upload.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilEnabled(upload), app.debugDescription)

        app.descendants(matching: .any)["upload.removePhoto.2"].firstMatch.tap()
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["upload.photo.3"].firstMatch), app.debugDescription)
        XCTAssertTrue(
            waitUntilLabel(app.descendants(matching: .any)["upload.photo.2"].firstMatch, is: "Photo 2 of 2"),
            app.debugDescription)

        app.descendants(matching: .any)["upload.removePhoto.2"].firstMatch.tap()
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["upload.photo.2"].firstMatch), app.debugDescription)
        app.descendants(matching: .any)["upload.removePhoto.1"].firstMatch.tap()
        XCTAssertTrue(waitUntilGone(strip), app.debugDescription)
        XCTAssertTrue(waitUntilDisabled(upload), app.debugDescription)
        XCTAssertTrue(pickPhotos.label.contains("Choose Photos"), pickPhotos.label)
    }

    /// The form has the Details section and, in it, a Caption field that takes text.
    @MainActor
    func testTheUploadFormHasACaptionField() throws {
        let app = launchApp()
        let uploadTab = app.tabBars.buttons["Upload"]
        XCTAssertTrue(uploadTab.waitForExistence(timeout: 15), app.debugDescription)
        uploadTab.tap()
        let caption = app.descendants(matching: .any)["upload.caption"].firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Details"].exists, app.debugDescription)
        caption.tap()
        caption.typeText("Sunset")
        XCTAssertEqual(caption.value as? String, "Sunset", app.debugDescription)
    }

    @MainActor
    func testSmokeProfileTab() throws {
        let app = launchApp()

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()

        XCTAssertTrue(app.descendants(matching: .any)["profile.root"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["profile.signOut"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testProfileCanDeleteOwnClip() throws {
        let app = launchApp()

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()

        let clip = app.buttons["profile.clip"]
        XCTAssertTrue(clip.waitForExistence(timeout: 15))
        clip.tap()

        let deleteButton = app.buttons["clip.delete"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 10))
        deleteButton.tap()

        let confirmDelete = app.buttons["Delete"]
        XCTAssertTrue(confirmDelete.waitForExistence(timeout: 10))
        confirmDelete.tap()

        let emptyState = app.staticTexts["No clips yet"]
        XCTAssertTrue(emptyState.waitForExistence(timeout: 10))
    }

    @MainActor
    func testSmokeEmptyFeedShowsEmptyState() throws {
        let app = launchApp(extraArguments: ["UITEST_EMPTY_FEED"])

        XCTAssertTrue(app.tabBars.buttons["Feed"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.otherElements["feed.root"].waitForExistence(timeout: 10))

        let emptyFeedBanner = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "No clips to show yet")
        ).firstMatch
        XCTAssertTrue(emptyFeedBanner.waitForExistence(timeout: 15))
    }

    @MainActor
    func testFeedAvatarOpensPublicProfile() throws {
        let app = launchApp()

        XCTAssertTrue(app.otherElements["feed.root"].waitForExistence(timeout: 15))

        let avatar = app.buttons["feed.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 10))
        avatar.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].waitForExistence(timeout: 15)
        )
    }

    /// What the shipped app shows: the Map tab has no video or photo pins and no country filter, only the map and its own
    /// buttons (`AppRuntimeConfiguration.showsMapClips`). The other map tests launch without the flag and see the pins.
    @MainActor
    func testTheMapShowsNoClipsWhenTheyAreHidden() throws {
        let app = launchApp(extraArguments: ["UITEST_HIDE_MAP_CLIPS"])

        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()

        XCTAssertTrue(app.descendants(matching: .any)["map.root"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.buttons["map.currentLocation"].waitForExistence(timeout: 15), app.debugDescription)
        // The fixture's pins appear within a second or two of the tab opening when they are shown.
        XCTAssertFalse(app.buttons["map.clipPin"].firstMatch.waitForExistence(timeout: 4), app.debugDescription)
        XCTAssertFalse(app.buttons["map.filters"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["map.nearMeEmpty"].exists)
    }

    @MainActor
    func testMapClipAuthorOpensPublicProfile() throws {
        let app = launchApp()

        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()

        let pin = app.buttons["map.clipPin"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 15))
        pin.tap()

        let author = app.buttons["clip.author"]
        XCTAssertTrue(author.waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntilHittable(author), app.debugDescription)
        let authorHandle = author.label
        author.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].waitForExistence(timeout: 15)
        )
        let shownHandle = app.staticTexts["publicProfile.handle"]
        XCTAssertTrue(shownHandle.waitForExistence(timeout: 10))
        XCTAssertEqual(shownHandle.label, authorHandle)
    }

    @MainActor
    func testProfileShowsChangeAvatarControl() throws {
        let app = launchApp()

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()

        XCTAssertTrue(app.descendants(matching: .any)["profile.root"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["profile.avatar"].waitForExistence(timeout: 10))
    }

    /// "Ready for sex" is a switch under the country. It reads as a switch by its name, it starts off, and each tap turns
    /// it on or off.
    @MainActor
    func testProfileLetsTheUserTurnReadyForSexOnAndOff() throws {
        let app = launchApp()

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()

        let ready = app.switches["profile.readyForSex"]
        XCTAssertTrue(ready.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(ready.label, "Ready for sex")
        XCTAssertEqual(ready.value as? String, "0")

        ready.tap()
        XCTAssertTrue(waitUntilValue(ready, is: "1"), app.debugDescription)

        ready.tap()
        XCTAssertTrue(waitUntilValue(ready, is: "0"), app.debugDescription)
    }

    /// Another person's profile says "Ready for sex" under the country while their status is on (the stand-in turns it
    /// on for the fixture clip's author, @traveler).
    @MainActor
    func testAPublicProfileShowsReadyForSexWhileItIsOn() throws {
        let app = launchApp()
        openTravelersProfile(app)

        let status = app.staticTexts["publicProfile.readyForSex"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(status.label, "Ready for sex")
    }

    /// "Sex" is a menu under the country: "Not set" until the person picks, a pick shows at once, and "Prefer not to
    /// say" takes it off.
    @MainActor
    func testProfileLetsTheUserPickASexAndTakeItOff() throws {
        let app = launchApp()

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()

        let sex = app.buttons["profile.sex"]
        XCTAssertTrue(sex.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(sex.label, "Sex")
        XCTAssertEqual(sex.value as? String, "Not set")

        chooseFromMore(app, button: "profile.sex", identifier: "profile.sex.female", label: "Female")
        XCTAssertTrue(waitUntilValue(sex, is: "Female"), app.debugDescription)

        chooseFromMore(app, button: "profile.sex", identifier: "profile.sex.clear", label: "Prefer not to say")
        XCTAssertTrue(waitUntilValue(sex, is: "Not set"), app.debugDescription)
    }

    /// Another person's profile says their sex under the country (the stand-in makes the fixture clip's author,
    /// @traveler, Female).
    @MainActor
    func testAPublicProfileShowsTheSexOfAPerson() throws {
        let app = launchApp()
        openTravelersProfile(app)

        let sex = app.staticTexts["publicProfile.sex"]
        XCTAssertTrue(sex.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(sex.label, "Female")
    }

    @MainActor
    func testStreamingFeedForwardAndReverseSwipes() throws {
        let app = launchApp(extraArguments: ["UITEST_STREAMING_FEED"])
        let feed = app.otherElements["feed.root"]
        XCTAssertTrue(feed.waitForExistence(timeout: 15))
        XCTAssertTrue(streamingClip(0, in: app).waitForExistence(timeout: 10))
        attachFeedScreenshot(app, name: "initial")
        for iteration in 0..<3 {
            feed.swipeUp(velocity: .fast)
            XCTAssertTrue(streamingClip(1, in: app).waitForExistence(timeout: 10))
            attachFeedScreenshot(app, name: "forward-\(iteration)")
            feed.swipeDown(velocity: .fast)
            XCTAssertTrue(streamingClip(0, in: app).waitForExistence(timeout: 10))
            attachFeedScreenshot(app, name: "reverse-\(iteration)")
        }
        XCTAssertFalse(app.buttons["Play Again"].exists)
    }

    @MainActor
    func testStreamingShortDragsReturnToSameClipInBothDirections() throws {
        let app = launchApp(extraArguments: ["UITEST_STREAMING_FEED"])
        let feed = app.otherElements["feed.root"]
        XCTAssertTrue(feed.waitForExistence(timeout: 15))
        XCTAssertTrue(streamingClip(0, in: app).waitForExistence(timeout: 10))
        let middle = feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(
            forDuration: 0.1,
            thenDragTo: feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(streamingClip(0, in: app).waitForExistence(timeout: 10))
        feed.swipeUp(velocity: .fast)
        XCTAssertTrue(streamingClip(1, in: app).waitForExistence(timeout: 10))
        middle.press(
            forDuration: 0.1,
            thenDragTo: feed.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)),
            withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(streamingClip(1, in: app).waitForExistence(timeout: 10))
        feed.swipeDown(velocity: .fast)
        XCTAssertTrue(streamingClip(0, in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Play Again"].exists)
    }

    @MainActor
    func testGuestFeedAudioChoiceRequiresSignIn() throws {
        // The player's own switch is on too: the checks that its audio button never appears only mean something then.
        let app = launchApp(extraArguments: [
            "UITEST_STREAMING_FEED", "UITEST_GUEST", "UITEST_SHOW_CHOOSE_AUDIO", "UITEST_SHOW_PLAYER_CHOOSE_AUDIO",
        ])
        XCTAssertTrue(streamingClip(0, in: app).waitForExistence(timeout: 15))
        let choose = app.buttons["feed.chooseAudio"]
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        choose.tap()
        XCTAssertTrue(app.buttons["auth.closeSignIn"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["clip.chooseAudio"].exists)
        app.buttons["auth.closeSignIn"].tap()
        XCTAssertTrue(app.tabBars.buttons["Feed"].isSelected)
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.tap()
        app.buttons["auth.completeUITestSignIn"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons["Feed"].isSelected)
        XCTAssertFalse(app.buttons["auth.closeSignIn"].exists)
        XCTAssertFalse(app.buttons["clip.chooseAudio"].exists)
        XCTAssertFalse(app.buttons["clip.closeVideo"].exists)
        XCTAssertFalse(app.buttons["Listen in Thai (AI)"].exists)
        XCTAssertTrue(streamingClip(0, in: app).exists)

    }

    @MainActor
    func testSignInDetectedCountryCanBeChanged() throws {
        let app = launchApp(extraArguments: ["UITEST_STREAMING_FEED", "UITEST_GUEST", "UITEST_SHOW_CHOOSE_AUDIO"])
        let choose = app.buttons["feed.chooseAudio"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        choose.tap()
        let country = app.buttons["signin.country"]
        XCTAssertTrue(country.waitForExistence(timeout: 5))
        XCTAssertTrue(country.label.contains("🇹🇭"))
        country.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("United States")
        let usa = app.buttons["country.US"]
        XCTAssertTrue(usa.waitForExistence(timeout: 5))
        usa.tap()
        XCTAssertTrue(country.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(country.label.contains("🇺🇸"))
        XCTAssertTrue(app.buttons["signin.apple"].isEnabled)
        app.buttons["auth.closeSignIn"].tap()
    }

    @MainActor
    func testSignInRequiresLocationPermission() throws {
        let app = launchApp(extraArguments: [
            "UITEST_STREAMING_FEED", "UITEST_GUEST", "UITEST_LOCATION_DENIED", "UITEST_SHOW_CHOOSE_AUDIO",
        ])
        let choose = app.buttons["feed.chooseAudio"]
        XCTAssertTrue(choose.waitForExistence(timeout: 15))
        choose.tap()
        let apple = app.buttons["signin.apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        XCTAssertFalse(apple.isEnabled)
        XCTAssertFalse(app.buttons["auth.completeUITestSignIn"].isEnabled)
        XCTAssertTrue(app.buttons["signin.allowLocation"].exists)
        app.buttons["auth.closeSignIn"].tap()
    }

    @MainActor
    func testTabsUseSharedSignInAndCancelReturnsToSource() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        for tab in ["Map", "Profile", "Upload"] {
            app.tabBars.buttons[tab].tap()
            let open = app.buttons["auth.openSignIn"]
            XCTAssertTrue(open.waitForExistence(timeout: 10), app.debugDescription)
            open.tap()
            let close = app.buttons["auth.closeSignIn"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["signin.country"].exists)
            close.tap()
            XCTAssertTrue(app.tabBars.buttons[tab].isSelected)
            XCTAssertTrue(open.waitForExistence(timeout: 5))
        }
    }

    /// The feed always plays the original audio, so a button for it would do nothing. The menu lists only what changes
    /// the sound: a "Listen in …" button per language, and the language picker.
    @MainActor
    func testTheFeedAudioMenuHasNoOriginalAudioButton() throws {
        let app = launchApp(extraArguments: ["UITEST_STREAMING_FEED", "UITEST_SHOW_CHOOSE_AUDIO"])
        let choose = app.buttons["feed.chooseAudio"]
        XCTAssertTrue(choose.waitForExistence(timeout: 20))
        choose.tap()
        // The menu is up once its AI choice is; without this the next check would pass on a menu that never opened.
        XCTAssertTrue(app.buttons["Listen in Thai (AI)"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Original audio"].exists, app.debugDescription)
    }

    /// The feed's Choose audio button is hidden for now (`AppRuntimeConfiguration.showsChooseAudio`). A launch without
    /// `UITEST_SHOW_CHOOSE_AUDIO` is what the shipped app shows: the rail with its other buttons and no audio choice.
    /// The tests that cover the audio choice pass that argument.
    @MainActor
    func testTheFeedRailHasNoChooseAudioButtonUnlessATestAsksForIt() throws {
        let app = launchApp(extraArguments: ["UITEST_STREAMING_FEED"])
        // The rail is up once its like button is; without this the check below would pass on a feed that never loaded.
        XCTAssertTrue(app.buttons["feed.like"].waitForExistence(timeout: 20), app.debugDescription)
        // A short wait catches an audio button that is drawn a moment after the like button.
        XCTAssertFalse(app.buttons["feed.chooseAudio"].waitForExistence(timeout: 3), app.debugDescription)
    }

    /// The feed's More button is hidden for now (`AppRuntimeConfiguration.showsMore`). A launch without
    /// `UITEST_SHOW_MORE` is what the shipped app shows: the rail with its other buttons and no More. The tests that
    /// report or block from the rail pass that argument.
    @MainActor
    func testTheFeedRailHasNoMoreButtonUnlessATestAsksForIt() throws {
        let app = launchApp(extraArguments: ["UITEST_STREAMING_FEED"])
        // The rail is up once its like button is; without this the check below would pass on a feed that never loaded.
        XCTAssertTrue(app.buttons["feed.like"].waitForExistence(timeout: 20), app.debugDescription)
        // A short wait catches a More button that is drawn a moment after the like button.
        XCTAssertFalse(app.buttons["feed.more"].waitForExistence(timeout: 3), app.debugDescription)
    }

    /// The full-screen player's Choose audio is hidden for now (`AppRuntimeConfiguration.showsPlayerChooseAudio`): its
    /// bottom bar has no audio button, and no audio dialog opens by itself as it appears. A launch without
    /// `UITEST_SHOW_PLAYER_CHOOSE_AUDIO` is what the shipped app shows. The tests that cover the player's audio choice
    /// pass that argument.
    @MainActor
    func testTheClipPlayerHasNoChooseAudioUnlessATestAsksForIt() throws {
        let app = launchApp()
        openMapPlayer(app)
        // The player is up once its bottom bar is; without this the checks below would pass on a player that never opened.
        XCTAssertTrue(app.buttons["clip.playInFeed"].waitForExistence(timeout: 15), app.debugDescription)
        // A short wait catches an audio choice that comes a moment after the player: the dialog opens as it appears.
        XCTAssertFalse(app.buttons["clip.chooseAudio"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertFalse(app.buttons["Original audio"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons["Change listening language…"].exists, app.debugDescription)
    }

    /// The other half of the test above, and what makes its absences mean something: with the switch on, the same
    /// player opens the audio dialog by itself, and the button that opens it again is in its bottom bar.
    @MainActor
    func testTheClipPlayerOffersItsAudioChoiceWhenATestAsksForIt() throws {
        let app = launchApp(extraArguments: ["UITEST_SHOW_PLAYER_CHOOSE_AUDIO"])
        openMapPlayer(app)
        let originalAudio = app.buttons["Original audio"]
        XCTAssertTrue(originalAudio.waitForExistence(timeout: 10), app.debugDescription)
        originalAudio.tap()
        XCTAssertTrue(waitUntilGone(originalAudio), app.debugDescription)
        let choose = app.buttons["clip.chooseAudio"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5), app.debugDescription)
        choose.tap()
        XCTAssertTrue(app.buttons["Change listening language…"].waitForExistence(timeout: 5), app.debugDescription)
    }

    /// The full-screen player's bottom bar draws the clip's caption (the fixture clip's is "UI test clip").
    @MainActor
    func testTheClipPlayerShowsItsCaption() throws {
        let app = launchApp()
        openMapPlayer(app)
        XCTAssertTrue(app.buttons["clip.playInFeed"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["UI test clip"].waitForExistence(timeout: 5), app.debugDescription)
    }

    // MARK: - Captions in another language

    /// What `UITEST_FOREIGN_CAPTION` gives the fixture clip, and what the UI-test translation engine makes of it for the
    /// English viewer of the UI tests.
    private static let foreignCaption = "ตลาดเช้าที่เชียงใหม่ อร่อยมากเลย"
    private static let foreignCaptionInEnglish = "Morning market in Chiang Mai, so delicious."

    /// A caption in a language the viewer does not read reaches the feed translated, with the note that says from which
    /// language and the button that brings the original back.
    @MainActor
    func testAForeignCaptionShowsTranslatedInTheFeedWithItsNote() throws {
        let app = launchApp(extraArguments: ["UITEST_FOREIGN_CAPTION"])
        let caption = app.staticTexts["feed.caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilLabel(caption, is: Self.foreignCaptionInEnglish), caption.label)
        let note = app.staticTexts["caption.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(note.label, "Translated on this iPhone from Thai")
        let toggle = app.buttons["caption.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(toggle.label, "Show original")
    }

    /// "Show original" swaps the caption for the words as they were written and leaves only the way back; "Show
    /// translation" brings the translation and its note back.
    @MainActor
    func testShowOriginalAndShowTranslationSwapTheFeedCaption() throws {
        let app = launchApp(extraArguments: ["UITEST_FOREIGN_CAPTION"])
        let caption = app.staticTexts["feed.caption"]
        let note = app.staticTexts["caption.note"]
        let toggle = app.buttons["caption.toggle"]
        XCTAssertTrue(caption.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilLabel(caption, is: Self.foreignCaptionInEnglish), caption.label)
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        toggle.tap()
        XCTAssertTrue(waitUntilLabel(caption, is: Self.foreignCaption), caption.label)
        XCTAssertTrue(waitUntilLabel(toggle, is: "Show translation"), toggle.label)
        XCTAssertTrue(waitUntilGone(note), app.debugDescription)
        toggle.tap()
        XCTAssertTrue(waitUntilLabel(caption, is: Self.foreignCaptionInEnglish), caption.label)
        XCTAssertTrue(waitUntilLabel(toggle, is: "Show original"), toggle.label)
        XCTAssertTrue(note.waitForExistence(timeout: 5), app.debugDescription)
    }

    /// The full-screen player draws the same translated caption and note as the feed.
    @MainActor
    func testTheClipPlayerShowsAForeignCaptionTranslatedWithItsNote() throws {
        let app = launchApp(extraArguments: ["UITEST_FOREIGN_CAPTION"])
        openMapPlayer(app)
        XCTAssertTrue(app.buttons["clip.playInFeed"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts[Self.foreignCaptionInEnglish].waitForExistence(timeout: 5), app.debugDescription)
        let note = app.staticTexts["caption.note"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(note.label, "Translated on this iPhone from Thai")
        let toggle = app.buttons["caption.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(toggle.label, "Show original")
    }

    /// The choice to read the original is the clip's, not the screen's: the player opened again still shows it.
    @MainActor
    func testTheOriginalCaptionChosenOnThePlayerStaysChosenWhenItOpensAgain() throws {
        let app = launchApp(extraArguments: ["UITEST_FOREIGN_CAPTION"])
        openMapPlayer(app)
        let toggle = app.buttons["caption.toggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        toggle.tap()
        XCTAssertTrue(app.staticTexts[Self.foreignCaption].waitForExistence(timeout: 5), app.debugDescription)
        app.buttons["clip.closeVideo"].tap()
        XCTAssertTrue(playerClosed(app), app.debugDescription)
        openMapPlayer(app)
        XCTAssertTrue(app.staticTexts[Self.foreignCaption].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.buttons["caption.toggle"].label, "Show translation")
    }

    /// The control of the tests above: a caption the viewer reads as it is has no note, no button and no spinner.
    @MainActor
    func testACaptionInTheViewersLanguageHasNoNoteAndNoSpinner() throws {
        let app = launchApp()
        XCTAssertTrue(app.staticTexts["feed.caption"].waitForExistence(timeout: 15), app.debugDescription)
        for identifier in ["caption.note", "caption.toggle", "caption.translating"] {
            XCTAssertFalse(
                app.descendants(matching: .any)[identifier].waitForExistence(timeout: 3), "\(identifier) appeared")
        }
    }

    @MainActor
    func testAIAudioRequiresViewerChoiceAndHandlesUnavailableService() throws {
        // The player the feed opens has the audio button too, and the test goes back to the original audio with it.
        let app = launchApp(extraArguments: [
            "UITEST_STREAMING_FEED", "UITEST_SHOW_CHOOSE_AUDIO", "UITEST_SHOW_PLAYER_CHOOSE_AUDIO",
        ])
        let choose = app.buttons["feed.chooseAudio"]
        XCTAssertTrue(choose.waitForExistence(timeout: 20))
        choose.tap()
        // The menu has no button for the original audio, which the feed already plays,
        // so the viewer declines with a tap outside it.
        let outside = app.otherElements["PopoverDismissRegion"]
        XCTAssertTrue(outside.waitForExistence(timeout: 5), app.debugDescription)
        outside.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        XCTAssertTrue(waitUntilGone(app.buttons["Listen in Thai (AI)"]), app.debugDescription)
        XCTAssertFalse(app.buttons["clip.chooseAudio"].exists)
        choose.tap()
        app.buttons["Listen in Thai (AI)"].tap()
        let unavailable = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "isn't ready to translate"))
            .firstMatch
        XCTAssertTrue(unavailable.waitForExistence(timeout: 15))
        attachFeedScreenshot(app, name: "ai-audio-unavailable-original-remains")
        app.buttons["clip.chooseAudio"].tap()
        app.buttons["Original audio"].tap()
        // The notice goes once the view model has cleared it and SwiftUI has redrawn, a moment after the tap returns.
        XCTAssertTrue(waitUntilGone(unavailable), app.debugDescription)
        app.buttons["clip.closeVideo"].tap()
        XCTAssertTrue(choose.waitForExistence(timeout: 10))
    }

    @MainActor
    func testFeedCommentsCanBeReadPostedAndDeleted() throws {
        let app = launchApp()
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()

        XCTAssertTrue(app.descendants(matching: .any)["comments.root"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            commentRow(app, containing: "UI test comment from me").waitForExistence(timeout: 10), app.debugDescription)
        let friendsRow = commentRow(app, containing: "UI test comment from a friend")
        XCTAssertTrue(friendsRow.exists)
        attachFeedScreenshot(app, name: "comments-sheet")

        // Delete is offered on the viewer's own comments and on the ones under the viewer's clip, not on a friend's.
        friendsRow.swipeLeft()
        XCTAssertFalse(deleteAction(app).waitForExistence(timeout: 1), app.debugDescription)

        let input = app.descendants(matching: .any)["comments.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        let send = app.buttons["comments.send"]
        XCTAssertFalse(send.isEnabled)
        input.tap()
        input.typeText("Great clip!")
        XCTAssertTrue(send.isEnabled)
        send.tap()

        let posted = commentRow(app, containing: "Great clip!")
        XCTAssertTrue(posted.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(send.isEnabled)

        posted.swipeLeft()
        let delete = deleteAction(app)
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
        delete.tap()
        // A confirmation dialog button shows up twice in the tree (the button and the label inside it).
        let confirm = app.buttons["comments.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(waitUntilGone(posted), app.debugDescription)
        XCTAssertTrue(commentRow(app, containing: "UI test comment from me").exists)

        app.buttons["comments.close"].firstMatch.tap()
        XCTAssertTrue(waitUntilGone(app.descendants(matching: .any)["comments.root"]))
        XCTAssertTrue(open.waitForExistence(timeout: 5))
    }

    @MainActor
    func testTheCommentsButtonCountsWhatTheViewerPostsAndDeletes() throws {
        let app = launchApp()
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(open.label, "Comments")
        XCTAssertEqual(open.value as? String, "2")

        open.tap()
        let root = app.descendants(matching: .any)["comments.root"]
        XCTAssertTrue(root.waitForExistence(timeout: 10))
        let input = app.descendants(matching: .any)["comments.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Counted")
        app.buttons["comments.send"].tap()
        let posted = commentRow(app, containing: "Counted")
        XCTAssertTrue(posted.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["comments.close"].firstMatch.tap()
        XCTAssertTrue(waitUntilGone(root))
        XCTAssertTrue(waitUntilValue(open, is: "3"), app.debugDescription)
        attachFeedScreenshot(app, name: "clip-comment-count")

        open.tap()
        XCTAssertTrue(posted.waitForExistence(timeout: 10), app.debugDescription)
        posted.swipeLeft()
        let delete = deleteAction(app)
        XCTAssertTrue(delete.waitForExistence(timeout: 5), app.debugDescription)
        delete.tap()
        let confirm = app.buttons["comments.confirmDelete"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(waitUntilGone(posted), app.debugDescription)
        app.buttons["comments.close"].firstMatch.tap()
        XCTAssertTrue(waitUntilGone(root))
        XCTAssertTrue(waitUntilValue(open, is: "2"), app.debugDescription)
    }

    @MainActor
    func testACommentInAnotherLanguageGivesThePageASwitchAndNoButtonOfItsOwn() throws {
        let app = launchApp()
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        XCTAssertTrue(app.descendants(matching: .any)["comments.root"].waitForExistence(timeout: 10))

        let input = app.descendants(matching: .any)["comments.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("Este lugar es increíble, volveremos pronto")
        app.buttons["comments.send"].tap()
        // On an iPhone with Apple's Spanish to English pair installed the page translates the new comment at once, so
        // its row can already read the English words when it is looked up; a Simulator keeps the Spanish ones.
        let posted = commentRow(app, containingAnyOf: ["Este lugar es", "This place is incredible"])
        XCTAssertTrue(posted.waitForExistence(timeout: 10), app.debugDescription)
        // The UI-test viewer is in the US, so the Spanish comment gives the page its Show originals switch, while
        // the English comments seeded for the clip alone did not. No comment has a button of its own.
        XCTAssertTrue(app.buttons["comments.pageTranslation"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(app.buttons.matching(identifier: "comments.translate").count, 0, app.debugDescription)
    }

    @MainActor
    func testSwipingTheCommentsSheetDownClosesItAndItOpensAgain() throws {
        let app = launchApp()
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let root = app.descendants(matching: .any)["comments.root"]
        XCTAssertTrue(root.waitForExistence(timeout: 10))

        // Dragging the sheet down by its title closes it the way the close button does.
        dragCommentsSheetDown(app)
        XCTAssertTrue(waitUntilGone(root), app.debugDescription)
        XCTAssertTrue(open.waitForExistence(timeout: 5))

        open.tap()
        XCTAssertTrue(root.waitForExistence(timeout: 10), app.debugDescription)
    }

    @MainActor
    func testSwipingTheCommentsSheetDownClosesItWhileTheKeyboardIsUp() throws {
        let app = launchApp()
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let root = app.descendants(matching: .any)["comments.root"]
        let input = app.descendants(matching: .any)["comments.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()

        // The control for the draft test below: the same sheet, the same keyboard and the same drags, nothing typed.
        // Without it, that test could pass because the drag was too weak and not because the draft held the sheet.
        XCTAssertTrue(swipeCommentsSheetAway(app, root: root), app.debugDescription)
        XCTAssertTrue(open.waitForExistence(timeout: 5))
    }

    @MainActor
    func testAHalfTypedCommentSurvivesASwipeDown() throws {
        let app = launchApp()
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()
        let root = app.descendants(matching: .any)["comments.root"]
        let input = app.descendants(matching: .any)["comments.input"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("Not sent yet")

        // The same drags that close the sheet in the test above.
        XCTAssertFalse(swipeCommentsSheetAway(app, root: root), "the sheet should stay open while a draft is typed")

        // A stray swipe keeps the sheet and the draft; the close button still discards both.
        XCTAssertEqual(input.value as? String, "Not sent yet")
        app.buttons["comments.close"].firstMatch.tap()
        XCTAssertTrue(waitUntilGone(root), app.debugDescription)
    }

    @MainActor
    func testGuestCanReadCommentsButMustSignInToWrite() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()

        XCTAssertTrue(
            commentRow(app, containing: "UI test comment from a friend").waitForExistence(timeout: 10),
            app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["comments.input"].exists)
        let signIn = app.buttons["comments.signIn"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 5))
        signIn.tap()

        // The comments sheet gives way to the shared sign-in screen; closing it returns to the feed.
        XCTAssertTrue(app.buttons["auth.closeSignIn"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["comments.root"].exists)
        app.buttons["auth.closeSignIn"].tap()
        XCTAssertTrue(app.tabBars.buttons["Feed"].isSelected)
        // The feed's own button stays in the tree under a sheet, so only the sheet's root says it did not come back.
        XCTAssertFalse(
            app.descendants(matching: .any)["comments.root"].waitForExistence(timeout: 2), "the sheet must stay closed")
        XCTAssertTrue(open.waitForExistence(timeout: 5))

        // Once signed in, the same sheet offers the composer instead of the sign-in button.
        open.tap()
        XCTAssertTrue(signIn.waitForExistence(timeout: 10))
        signIn.tap()
        let complete = app.buttons["auth.completeUITestSignIn"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        complete.tap()
        // The feed behind the closing sign-in sheet also has the button; wait for the sheet to be gone first.
        XCTAssertTrue(waitUntilGone(app.buttons["auth.closeSignIn"]), app.debugDescription)
        // Signing in leaves the viewer on the feed, not back in the sheet that sent them to sign in.
        XCTAssertFalse(
            app.descendants(matching: .any)["comments.root"].waitForExistence(timeout: 2), "the sheet must stay closed")
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["comments.input"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["comments.signIn"].exists)
    }

    @MainActor
    func testTheClipStaysPausedBehindSignInFromCommentsAndPlaysAgainWhenViewerBacksOut() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        // The paused glyph is the only sign of the player's state the screen gives.
        let paused = app.descendants(matching: .any)["feed.pausedIndicator"]
        let closeSignIn = app.buttons["auth.closeSignIn"]

        open.tap()
        let signIn = app.buttons["comments.signIn"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), app.debugDescription)
        signIn.tap()
        XCTAssertTrue(closeSignIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(paused.waitForExistence(timeout: 5), "the clip should be paused while the viewer signs in")

        // A system alert or the Apple sign-in sheet takes the app through the background and back, which asks the feed
        // to start playing again.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(closeSignIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(waitUntilGone(paused, timeout: 3), "the clip must not start behind the sign-in screen")

        closeSignIn.tap()
        XCTAssertTrue(waitUntilGone(paused), "the clip should play again once the viewer backs out of signing in")
    }

    /// `UITEST_REJECTED_SESSION`: the viewer is signed in, but the Worker answers 401 to every request that carries
    /// their token. The profile is the first to ask; the 401 must sign the viewer out without any screen handling it.
    @MainActor
    func testARejectedSessionSignsTheViewerOutAndTheSharedSignInTakesOver() throws {
        let app = launchApp(extraArguments: ["UITEST_REJECTED_SESSION"])

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()

        let gate = app.descendants(matching: .any)["profile.signInRequired"]
        XCTAssertTrue(gate.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["profile.root"].exists)

        // The gate leads to the shared sign-in screen, like it does for a guest.
        let open = app.buttons["auth.openSignIn"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        // The gate appears while the app is still busy with the sign-out, and a tap before the button can be hit lands
        // nowhere.
        XCTAssertTrue(waitUntilHittable(open), app.debugDescription)
        open.tap()
        let close = app.buttons["auth.closeSignIn"]
        XCTAssertTrue(close.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["signin.country"].exists)
        close.tap()
        XCTAssertTrue(app.tabBars.buttons["Profile"].isSelected)
        XCTAssertTrue(open.waitForExistence(timeout: 5))

        // The other tabs that need a session are gated too, and the feed carries on for a guest.
        app.tabBars.buttons["Upload"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["upload.signInRequired"].waitForExistence(timeout: 10), app.debugDescription
        )
        app.tabBars.buttons["Feed"].tap()
        XCTAssertTrue(app.buttons["feed.comments"].waitForExistence(timeout: 15), app.debugDescription)
    }

    /// The 401 that ends the session arrives as the profile's own load fails. Signing in again must start a new load
    /// instead of landing on the error the old one left behind.
    @MainActor
    func testSigningInAgainAfterARejectedSessionDoesNotLandOnTheOldProfileError() throws {
        let app = launchApp(extraArguments: ["UITEST_REJECTED_SESSION"])
        app.tabBars.buttons["Profile"].tap()

        let open = app.buttons["auth.openSignIn"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(open), app.debugDescription)
        open.tap()
        let complete = app.buttons["auth.completeUITestSignIn"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        complete.tap()

        // The test sign-in stores no token, so the new load fails by itself ("Sign in required"). What matters is that
        // it ran: the 401 of the first one must be gone.
        XCTAssertTrue(app.buttons["profile.retry"].waitForExistence(timeout: 10), app.debugDescription)
        let old401 = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "401")).firstMatch
        XCTAssertFalse(old401.exists, app.debugDescription)
    }

    /// The comments read is the one request that is repeated as a guest after a 401. It must still show the comments,
    /// the sheet must stay open although the 401 signed the viewer out, and the composer gives way to the sign-in button.
    @MainActor
    func testARejectedSessionStillLetsTheViewerReadCommentsAsAGuest() throws {
        let app = launchApp(extraArguments: ["UITEST_REJECTED_SESSION"])
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        open.tap()

        let comment = commentRow(app, containing: "UI test comment from a friend")
        XCTAssertTrue(comment.waitForExistence(timeout: 10), app.debugDescription)
        let signIn = app.buttons["comments.signIn"].firstMatch
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["comments.input"].exists)

        // Signing out closes nothing: the sheet and its list are still there a moment later.
        XCTAssertTrue(app.descendants(matching: .any)["comments.root"].waitForExistence(timeout: 2))
        XCTAssertTrue(comment.exists)

        // From here on it is the guest flow: the button gives way to the shared sign-in screen.
        signIn.tap()
        XCTAssertTrue(app.buttons["auth.closeSignIn"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["comments.root"].exists)
        app.buttons["auth.closeSignIn"].tap()
        XCTAssertTrue(app.tabBars.buttons["Feed"].isSelected)
        XCTAssertTrue(open.waitForExistence(timeout: 5))
    }

    @MainActor
    func testFeedClipCanBeLikedAndUnliked() throws {
        let app = launchApp()
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(like.label, "Like")
        XCTAssertEqual(like.value as? String, "0")
        // The floor is the heart's button (27 × 42.3 pt) less a point, so a narrower icon cannot shrink the tap target
        // unnoticed. The bolt's button measures 27 × 55 pt at `.title`; at `.title2` it was 21.3 pt wide and this
        // failed, which is why the icon is `.title` (docs/adr/019-like-bolt.md).
        XCTAssertGreaterThanOrEqual(like.frame.width, 26, "the like button is \(like.frame.size)")
        XCTAssertGreaterThanOrEqual(like.frame.height, 41, "the like button is \(like.frame.size)")

        like.tap()
        XCTAssertTrue(waitUntilLabel(like, is: "Unlike"), app.debugDescription)
        XCTAssertEqual(like.value as? String, "1")
        attachFeedScreenshot(app, name: "clip-liked")

        like.tap()
        XCTAssertTrue(waitUntilLabel(like, is: "Like"), app.debugDescription)
        XCTAssertEqual(like.value as? String, "0")
    }

    @MainActor
    func testGuestLikeRequiresSignInAndTheClipPlaysAgainWhenViewerBacksOut() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 15))
        let paused = app.descendants(matching: .any)["feed.pausedIndicator"]
        let closeSignIn = app.buttons["auth.closeSignIn"]

        like.tap()
        XCTAssertTrue(closeSignIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(paused.waitForExistence(timeout: 5), "the clip should be paused while the viewer signs in")
        // The tap asked for sign-in, not for a like.
        XCTAssertEqual(like.label, "Like")

        closeSignIn.tap()
        XCTAssertTrue(waitUntilGone(paused), "the clip should play again once the viewer backs out of signing in")
        XCTAssertEqual(like.label, "Like")
        XCTAssertEqual(like.value as? String, "0")

        // After signing in the next tap is a like.
        like.tap()
        let complete = app.buttons["auth.completeUITestSignIn"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        complete.tap()
        XCTAssertTrue(waitUntilGone(closeSignIn), app.debugDescription)
        XCTAssertTrue(like.waitForExistence(timeout: 10))
        XCTAssertEqual(like.label, "Like")
        like.tap()
        XCTAssertTrue(waitUntilLabel(like, is: "Unlike"), app.debugDescription)
    }

    /// The Worker rejects the session on the like itself: the viewer is signed out, the bolt is an outline again, and
    /// the next tap is a guest's.
    @MainActor
    func testARejectedSessionOnALikeSignsTheViewerOutAndTakesTheLikeBack() throws {
        let app = launchApp(extraArguments: ["UITEST_REJECTED_SESSION"])
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 15))

        like.tap()
        // Nothing else asks the Worker anything here, so a gated Upload tab shows the 401 to the like ended the session.
        app.tabBars.buttons["Upload"].tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["upload.signInRequired"].waitForExistence(timeout: 15), app.debugDescription
        )

        // The feed has reloaded for the guest: the bolt is an outline and a tap asks to sign in.
        app.tabBars.buttons["Feed"].tap()
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilLabel(like, is: "Like"), app.debugDescription)
        XCTAssertEqual(like.value as? String, "0")
        XCTAssertTrue(waitUntilHittable(like), app.debugDescription)
        like.tap()
        XCTAssertTrue(app.buttons["auth.closeSignIn"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// A double tap on the clip likes it, as on TikTok, and another one never takes the like back.
    @MainActor
    func testDoubleTapOnTheClipLikesItAndNeverTakesTheLikeBack() throws {
        let app = launchApp()
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(like.label, "Like")
        let clip = clipArea(app)

        clip.doubleTap()
        XCTAssertTrue(waitUntilLabel(like, is: "Unlike"), app.debugDescription)
        attachFeedScreenshot(app, name: "double-tap-heart")
        XCTAssertEqual(like.value as? String, "1")

        clip.doubleTap()
        XCTAssertFalse(waitUntilLabel(like, is: "Like", timeout: 2), "a double tap never takes the like back")
        XCTAssertEqual(like.value as? String, "1")
    }

    @MainActor
    func testGuestDoubleTapAsksToSignInInsteadOfLiking() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)

        clipArea(app).doubleTap()
        XCTAssertTrue(app.buttons["auth.closeSignIn"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(like.label, "Like")
    }

    /// The "+" on the author's avatar follows them, as on TikTok; their profile then says Following and counts the
    /// viewer, and Following there stops the follow, which brings the "+" back.
    @MainActor
    func testTheAvatarsPlusFollowsTheAuthorAndTheirProfileCanStopIt() throws {
        let app = launchApp()
        let follow = app.buttons["feed.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(follow.label, "Follow @traveler")

        follow.tap()
        XCTAssertTrue(waitUntilGone(follow), "the + goes once the viewer follows the author")
        attachFeedScreenshot(app, name: "feed-followed-author")

        app.buttons["feed.avatar"].tap()
        let profileFollow = app.buttons["publicProfile.follow"]
        XCTAssertTrue(profileFollow.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilLabel(profileFollow, is: "Following"), app.debugDescription)
        let followers = app.descendants(matching: .any)["publicProfile.followerCount"]
        XCTAssertTrue(waitUntilValue(followers, is: "1"), app.debugDescription)
        attachFeedScreenshot(app, name: "profile-following")

        profileFollow.tap()
        XCTAssertTrue(waitUntilLabel(profileFollow, is: "Follow"), app.debugDescription)
        XCTAssertTrue(waitUntilValue(followers, is: "0"), app.debugDescription)

        app.buttons["publicProfile.close"].tap()
        XCTAssertTrue(follow.waitForExistence(timeout: 10), "the + is back once the viewer stopped following")
    }

    /// The "+" overlaps the avatar's lower edge; a tap on the face above the dot is still a tap on the avatar.
    @MainActor
    func testTappingTheLowerPartOfTheAvatarOpensTheProfileInsteadOfFollowing() throws {
        let app = launchApp()
        let avatar = app.buttons["feed.avatar"]
        let follow = app.buttons["feed.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)

        // 16 points above the bottom of the 48-point avatar, clear of the red dot.
        avatar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 32.0 / 48.0)).tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].waitForExistence(timeout: 15), app.debugDescription)
        let profileFollow = app.buttons["publicProfile.follow"]
        XCTAssertTrue(profileFollow.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(profileFollow.label, "Follow", "the tap opened the profile and followed nobody")
    }

    /// Following from the profile also takes the "+" off the author's clips in the feed, and the viewer's own profile
    /// counts the account they now follow without a reload.
    @MainActor
    func testFollowingFromAProfileReachesTheFeedAndTheViewersOwnProfile() throws {
        let app = launchApp()
        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()
        let following = app.descendants(matching: .any)["profile.followingCount"]
        XCTAssertTrue(following.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(following.value as? String, "0")

        app.tabBars.buttons["Feed"].tap()
        let avatar = app.buttons["feed.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 15))
        avatar.tap()
        let profileFollow = app.buttons["publicProfile.follow"]
        XCTAssertTrue(profileFollow.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(profileFollow.label, "Follow")
        profileFollow.tap()
        XCTAssertTrue(waitUntilLabel(profileFollow, is: "Following"), app.debugDescription)
        app.buttons["publicProfile.close"].tap()

        XCTAssertTrue(avatar.waitForExistence(timeout: 10))
        XCTAssertFalse(
            app.buttons["feed.follow"].exists, "the feed must not offer to follow someone the viewer follows")

        profileTab.tap()
        XCTAssertTrue(waitUntilValue(following, is: "1"), app.debugDescription)
    }

    @MainActor
    func testGuestFollowFromTheFeedAsksToSignInInstead() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let follow = app.buttons["feed.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)

        follow.tap()
        let closeSignIn = app.buttons["auth.closeSignIn"]
        XCTAssertTrue(closeSignIn.waitForExistence(timeout: 10), app.debugDescription)
        closeSignIn.tap()

        XCTAssertTrue(waitUntilGone(closeSignIn), app.debugDescription)
        XCTAssertTrue(follow.waitForExistence(timeout: 5), "a guest's tap asked to sign in, it followed nobody")
    }

    /// A guest's Follow on a profile opens sign-in over it, so once signed in they are still on the profile and can
    /// follow from there.
    @MainActor
    func testGuestSignsInFromAProfileAndStaysOnItToFollow() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let avatar = app.buttons["feed.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 15), app.debugDescription)
        avatar.tap()
        let profileFollow = app.buttons["publicProfile.follow"]
        XCTAssertTrue(profileFollow.waitForExistence(timeout: 15), app.debugDescription)

        profileFollow.tap()
        let complete = app.buttons["auth.completeUITestSignIn"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        complete.tap()
        XCTAssertTrue(waitUntilGone(app.buttons["auth.closeSignIn"]), app.debugDescription)

        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].exists, "the viewer is still on the profile")
        XCTAssertTrue(waitUntilLabel(profileFollow, is: "Follow"), "signing in follows nobody on the viewer's behalf")
        XCTAssertTrue(waitUntilHittable(profileFollow), app.debugDescription)
        profileFollow.tap()
        XCTAssertTrue(waitUntilLabel(profileFollow, is: "Following"), app.debugDescription)
    }

    /// The viewer's own Followers and Following open from the Profile tab's header. In the UI-test world nobody follows
    /// the viewer and the viewer follows nobody yet, so both lists start empty.
    @MainActor
    func testTheViewersOwnListsOpenFromTheProfileHeaderAndStartEmpty() throws {
        let app = launchApp()
        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()
        let followers = app.descendants(matching: .any)["profile.followerCount"]
        XCTAssertTrue(followers.waitForExistence(timeout: 15), app.debugDescription)

        followers.tap()
        let empty = app.descendants(matching: .any)["followList.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(empty.label, "No followers yet")
        // The guest test below relies on this identifier being absent when no list is open, so it must be present when one is.
        XCTAssertTrue(app.descendants(matching: .any)["followList.root"].exists, app.debugDescription)
        attachFeedScreenshot(app, name: "follow-list-empty")

        app.segmentedControls["followList.tabs"].buttons["Following"].tap()
        XCTAssertTrue(waitUntilLabel(empty, is: "Not following anyone yet"), app.debugDescription)

        goBack(app)
        XCTAssertTrue(followers.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// An account the viewer follows is listed with a Following button, and its row opens its profile; Back returns to
    /// the list.
    @MainActor
    func testAFollowedAccountIsListedAndItsRowOpensItsProfile() throws {
        let app = launchApp()
        _ = openFollowingListAfterFollowingTheFeedAuthor(app)

        let row = app.buttons["followList.row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(row.label, "@traveler")
        XCTAssertEqual(app.buttons["followList.follow"].firstMatch.label, "Following")
        attachFeedScreenshot(app, name: "follow-list-following")

        row.tap()
        XCTAssertTrue(app.buttons["publicProfile.follow"].waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(app.staticTexts["publicProfile.handle"].label, "@traveler")

        goBack(app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// The button in a row follows and unfollows like every other Follow button; the row stays on screen when the viewer
    /// stops following, as on TikTok, and the count on the viewer's profile follows each change.
    @MainActor
    func testFollowingAndUnfollowingFromARowKeepsTheProfileCountInStep() throws {
        let app = launchApp()
        let following = openFollowingListAfterFollowingTheFeedAuthor(app)

        let rowButton = app.buttons["followList.follow"].firstMatch
        XCTAssertTrue(rowButton.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(rowButton.label, "Following")

        rowButton.tap()
        XCTAssertTrue(waitUntilLabel(rowButton, is: "Follow"), app.debugDescription)
        XCTAssertTrue(app.buttons["followList.row"].firstMatch.exists, "the row stays after an unfollow")
        rowButton.tap()
        XCTAssertTrue(waitUntilLabel(rowButton, is: "Following"), app.debugDescription)

        goBack(app)
        XCTAssertTrue(waitUntilValue(following, is: "1"), app.debugDescription)
        following.tap()
        XCTAssertTrue(rowButton.waitForExistence(timeout: 10), app.debugDescription)
        rowButton.tap()
        XCTAssertTrue(waitUntilLabel(rowButton, is: "Follow"), app.debugDescription)

        goBack(app)
        XCTAssertTrue(waitUntilValue(following, is: "0"), app.debugDescription)
        following.tap()
        // The next load drops the account the viewer stopped following.
        XCTAssertTrue(
            app.descendants(matching: .any)["followList.empty"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Another account's Followers open from its profile sheet, list the viewer on their own row without a Follow
    /// button, and a row opens its profile in the same sheet.
    @MainActor
    func testAPublicProfileListsItsFollowersAndTheViewersOwnRowHasNoFollowButton() throws {
        let app = launchApp()
        let avatar = app.buttons["feed.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 15), app.debugDescription)
        avatar.tap()
        let profileFollow = app.buttons["publicProfile.follow"]
        XCTAssertTrue(profileFollow.waitForExistence(timeout: 15), app.debugDescription)
        profileFollow.tap()
        XCTAssertTrue(waitUntilLabel(profileFollow, is: "Following"), app.debugDescription)
        let followers = app.descendants(matching: .any)["publicProfile.followerCount"]
        XCTAssertTrue(waitUntilValue(followers, is: "1"), app.debugDescription)

        followers.tap()
        let row = app.buttons["followList.row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(row.label, "@marauders")
        XCTAssertFalse(app.buttons["followList.follow"].exists, "the viewer's own row has no Follow button")
        attachFeedScreenshot(app, name: "follow-list-followers")

        let tabs = app.segmentedControls["followList.tabs"]
        tabs.buttons["Following"].tap()
        let empty = app.descendants(matching: .any)["followList.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(empty.label, "Not following anyone yet")
        tabs.buttons["Followers"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)

        row.tap()
        let handle = app.staticTexts["publicProfile.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(handle.label, "@marauders")
        XCTAssertTrue(app.descendants(matching: .any)["publicProfile.clipCount"].exists)
        XCTAssertFalse(app.buttons["publicProfile.follow"].exists, "the viewer cannot follow themself")
        // The viewer's own status is off until they turn it on, so their profile says nothing about it.
        XCTAssertFalse(app.staticTexts["publicProfile.readyForSex"].exists, app.debugDescription)

        goBack(app)
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        goBack(app)
        XCTAssertTrue(profileFollow.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["publicProfile.close"].tap()
    }

    /// A guest sees the counts; a tap on one asks to sign in, and signing in opens nothing by itself.
    @MainActor
    func testAGuestsTapOnACountAsksToSignInAndOpensNothingAfterwards() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let avatar = app.buttons["feed.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 15), app.debugDescription)
        avatar.tap()
        XCTAssertTrue(app.buttons["publicProfile.follow"].waitForExistence(timeout: 15), app.debugDescription)
        let followers = app.descendants(matching: .any)["publicProfile.followerCount"]
        XCTAssertTrue(followers.waitForExistence(timeout: 10), app.debugDescription)

        followers.tap()
        let complete = app.buttons["auth.completeUITestSignIn"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        complete.tap()
        XCTAssertTrue(waitUntilGone(app.buttons["auth.closeSignIn"]), app.debugDescription)

        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].exists, "the viewer is still on the profile")
        XCTAssertFalse(app.descendants(matching: .any)["followList.root"].exists, "signing in opens no list by itself")
    }

    /// Follows the feed's author (`@traveler`) from the "+", then opens the Following list on the viewer's own profile.
    /// Returns the profile's Following count, so a test can read it again after going back.
    @MainActor
    private func openFollowingListAfterFollowingTheFeedAuthor(_ app: XCUIApplication) -> XCUIElement {
        let follow = app.buttons["feed.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)
        follow.tap()
        XCTAssertTrue(waitUntilGone(follow), "the + goes once the viewer follows the author")

        app.tabBars.buttons["Profile"].tap()
        let following = app.descendants(matching: .any)["profile.followingCount"]
        XCTAssertTrue(following.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilValue(following, is: "1"), app.debugDescription)
        following.tap()
        return following
    }

    /// Inside a pushed screen the navigation bar's leading button is Back.
    @MainActor
    private func goBack(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    /// Location sharing works both ways between mutual followers. `@traveler` follows the viewer back and shares in the
    /// UI-test world, so once the viewer follows them and shares too, they show on the map and their pin opens their
    /// profile; one tap on the switch stops sharing and takes them off at once.
    @MainActor
    func testSharingLocationShowsAMutualFollowerOnTheMap() throws {
        let app = launchApp()
        let follow = app.buttons["feed.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)
        follow.tap()
        XCTAssertTrue(waitUntilGone(follow), app.debugDescription)

        app.tabBars.buttons["Map"].tap()
        let share = app.descendants(matching: .any)["map.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilLabel(share, is: "Share location"), app.debugDescription)
        let friend = app.descendants(matching: .any)["map.friend"]
        XCTAssertFalse(friend.exists, "nobody shows before the viewer shares")

        XCTAssertTrue(waitUntilHittable(share), app.debugDescription)
        share.tap()
        let confirm = app.alerts.buttons["Share location"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()

        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(
            friend.label.contains("Last seen"), "a friend who reported 5 minutes ago is live: \(friend.label)")
        XCTAssertTrue(waitUntilLabel(share, is: "Sharing location"), app.debugDescription)
        attachFeedScreenshot(app, name: "map-mutual-follower")
        friend.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].waitForExistence(timeout: 15), app.debugDescription)
        let handle = app.staticTexts["publicProfile.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(handle.label, "@traveler")
        app.buttons["publicProfile.close"].tap()

        XCTAssertTrue(waitUntilHittable(share), app.debugDescription)
        share.tap()
        XCTAssertTrue(waitUntilGone(friend), "stopping sharing takes the friend off the map at once")
        XCTAssertTrue(waitUntilLabel(share, is: "Share location"), app.debugDescription)
    }

    /// Follows `@traveler` from the feed, opens the Map tab and turns location sharing on, so the friend shows. What the
    /// friend is like comes from the launch arguments: about 50 km away with `UITEST_FAR_FRIEND` (far outside the 5 km
    /// the map opens on), or last seen hours ago with `UITEST_STALE_FRIEND`. Answers the share button.
    @MainActor
    private func followTheFriendAndShareLocation(_ app: XCUIApplication) -> XCUIElement {
        let follow = app.buttons["feed.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)
        follow.tap()
        XCTAssertTrue(waitUntilGone(follow), app.debugDescription)

        app.tabBars.buttons["Map"].tap()
        let share = app.descendants(matching: .any)["map.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(share), app.debugDescription)
        share.tap()
        let confirm = app.alerts.buttons["Share location"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        return share
    }

    /// A friend who is far from the viewer is on screen as soon as they show: the map frames the viewer and the friends
    /// together instead of staying on the 5 km around the viewer, where the friend would be off the edge.
    @MainActor
    func testAFriendFarAwayIsInViewAsSoonAsTheyShowOnTheMap() throws {
        let app = launchApp(extraArguments: ["UITEST_FAR_FRIEND"])
        _ = followTheFriendAndShareLocation(app)

        let friend = app.descendants(matching: .any)["map.friend"]
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Each time the Map tab opens the friends are in view, however far they are. The locate button is the other way to
    /// frame the map: it centers on the viewer alone, which is what its name says, so a friend far away is off the edge.
    @MainActor
    func testTheMapOpensWithAFriendFarAwayInView() throws {
        let app = launchApp(extraArguments: ["UITEST_FAR_FRIEND"])
        _ = followTheFriendAndShareLocation(app)
        let friend = app.descendants(matching: .any)["map.friend"]
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)

        let locate = app.buttons["map.currentLocation"]
        XCTAssertTrue(waitUntilHittable(locate), app.debugDescription)
        locate.tap()
        XCTAssertTrue(waitUntilGone(friend), "the locate button centers on the viewer alone: \(app.debugDescription)")

        app.tabBars.buttons["Feed"].tap()
        XCTAssertTrue(app.buttons["feed.avatar"].waitForExistence(timeout: 15), app.debugDescription)
        app.tabBars.buttons["Map"].tap()
        XCTAssertTrue(friend.waitForExistence(timeout: 10), "the friend is in view as the tab opens: \(app.debugDescription)")
    }

    /// A friend whose iPhone last reported hours ago (`UITEST_STALE_FRIEND`) is the last place they were seen, not a
    /// live position, and the pin says so in words: the colour of its ring alone would tell VoiceOver nothing. A friend
    /// who reported 5 minutes ago says nothing of the kind (`testSharingLocationShowsAMutualFollowerOnTheMap`).
    @MainActor
    func testAFriendWhoReportedHoursAgoIsLastSeenAndNotLive() throws {
        let app = launchApp(extraArguments: ["UITEST_STALE_FRIEND"])
        _ = followTheFriendAndShareLocation(app)

        let friend = app.descendants(matching: .any)["map.friend"]
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(
            friend.label.contains("Last seen"), "a pin 3 hours old says it is the last place seen: \(friend.label)")
        attachFeedScreenshot(app, name: "map-friend-last-seen")
    }

    /// The Map's filter button narrows the friends to one sex. @traveler (the only friend) is Female: Male takes the
    /// pin off and the pill says why, Female and All bring it back. The button's value says the choice meanwhile.
    @MainActor
    func testTheMapSexFilterShowsOnlyTheFriendsWhoMatch() throws {
        let app = launchApp()
        _ = followTheFriendAndShareLocation(app)
        let friend = app.descendants(matching: .any)["map.friend"]
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
        let filter = app.buttons["map.sexFilter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(filter.label, "Filter by sex")
        XCTAssertEqual(filter.value as? String, "All")

        chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.male", label: "Male")
        XCTAssertTrue(waitUntilValue(filter, is: "Male"), app.debugDescription)
        XCTAssertTrue(waitUntilGone(friend), app.debugDescription)
        let none = app.staticTexts["map.friendsNoMatch"]
        XCTAssertTrue(none.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(none.label, "No friends match this filter")
        XCTAssertFalse(app.descendants(matching: .any)["map.friendsEmpty"].exists)
        attachFeedScreenshot(app, name: "map-sex-filter-no-match")

        chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.female", label: "Female")
        XCTAssertTrue(waitUntilValue(filter, is: "Female"), app.debugDescription)
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilGone(none), app.debugDescription)

        chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.all", label: "All")
        XCTAssertTrue(waitUntilValue(filter, is: "All"), app.debugDescription)
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
    }

    /// The camera follows the filter: a friend far away who does not match leaves the view with the pin (the map falls
    /// back to the viewer's surroundings), and is in view again as soon as the filter matches them. The last steps tell
    /// the camera from the pin: the pin of a friend who matches comes back in the frame it left, so the locate button
    /// first centers the map on the viewer alone, where the far friend is off the edge, and only a camera that frames
    /// the friends again brings them back.
    @MainActor
    func testTheMapFramesTheFriendsWhoMatchWhenTheFilterChanges() throws {
        let app = launchApp(extraArguments: ["UITEST_FAR_FRIEND"])
        _ = followTheFriendAndShareLocation(app)
        let friend = app.descendants(matching: .any)["map.friend"]
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)

        chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.male", label: "Male")
        XCTAssertTrue(waitUntilGone(friend), app.debugDescription)
        chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.female", label: "Female")
        XCTAssertTrue(
            friend.waitForExistence(timeout: 10), "the camera frames the friend again: \(app.debugDescription)")

        let locate = app.buttons["map.currentLocation"]
        XCTAssertTrue(waitUntilHittable(locate), app.debugDescription)
        locate.tap()
        XCTAssertTrue(waitUntilGone(friend), "the locate button centers on the viewer alone: \(app.debugDescription)")
        chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.all", label: "All")
        XCTAssertTrue(
            friend.waitForExistence(timeout: 10),
            "a change of the choice frames the friends it shows: \(app.debugDescription)")
    }

    /// Sharing alone shows nobody: only someone the viewer follows who follows them back can appear.
    @MainActor
    func testSharingWithoutAMutualFollowShowsNobody() throws {
        let app = launchApp()
        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()
        let share = app.descendants(matching: .any)["map.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(share), app.debugDescription)

        share.tap()
        let confirm = app.alerts.buttons["Share location"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()

        XCTAssertTrue(
            app.descendants(matching: .any)["map.friendsEmpty"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["map.friend"].exists)
        XCTAssertFalse(
            app.descendants(matching: .any)["map.friendsNoMatch"].exists,
            "with no friend at all the filter has nothing to say")
    }

    /// Settings has the same switch, so sharing can be stopped even when location access is off and the map stays shut.
    @MainActor
    func testSettingsTurnsLocationSharingOnAndOffAndTheMapAgrees() throws {
        let app = launchApp()
        openSettings(app)
        let toggle = app.switches["settings.locationSharing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilValue(toggle, is: "0"), app.debugDescription)

        XCTAssertTrue(waitUntilHittable(toggle), app.debugDescription)
        toggle.switches.firstMatch.tap()
        let confirm = app.alerts.buttons["Share location"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "turning sharing on asks first")
        confirm.tap()
        XCTAssertTrue(waitUntilValue(toggle, is: "1"), app.debugDescription)

        app.tabBars.buttons["Map"].tap()
        let share = app.descendants(matching: .any)["map.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilLabel(share, is: "Sharing location"), app.debugDescription)

        openSettings(app)
        XCTAssertTrue(waitUntilHittable(toggle), app.debugDescription)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(waitUntilValue(toggle, is: "0"), "turning it off needs no confirmation")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// Signing out takes the viewer off their mutual followers' maps: it switches sharing off on the Worker (the UI-test
    /// world's in-memory one) while the session still works. After the next sign in the Settings switch says what the
    /// Worker says, off, and nothing turns it on again: the viewer chooses once more.
    @MainActor
    func testSigningOutSwitchesLocationSharingOffUntilTheViewerChoosesAgain() throws {
        let app = launchApp()
        openSettings(app)
        let toggle = app.switches["settings.locationSharing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(toggle), app.debugDescription)
        toggle.switches.firstMatch.tap()
        let confirm = app.alerts.buttons["Share location"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(waitUntilValue(toggle, is: "1"), app.debugDescription)

        app.tabBars.buttons["Profile"].tap()
        let signOut = app.buttons["profile.signOut"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 15), app.debugDescription)
        signOut.tap()
        let open = app.buttons["auth.openSignIn"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(open), app.debugDescription)
        open.tap()
        let complete = app.buttons["auth.completeUITestSignIn"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        complete.tap()

        openSettings(app)
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(
            waitUntilValue(toggle, is: "1", timeout: 3),
            "the sign out switched sharing off, and nothing turned it on again")
        XCTAssertEqual(toggle.value as? String, "0")

        // The viewer chooses again: the switch works, and asks first.
        XCTAssertTrue(waitUntilHittable(toggle), app.debugDescription)
        toggle.switches.firstMatch.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), app.debugDescription)
        confirm.tap()
        XCTAssertTrue(waitUntilValue(toggle, is: "1"), app.debugDescription)
    }

    /// The listening-language picker opens from Settings. The check of which languages this iPhone can serve comes from
    /// the environment, which the app root installs, and a Debug build stops here when that is left out.
    @MainActor
    func testSettingsOpensTheListeningLanguagePicker() throws {
        let app = launchApp()
        openSettings(app)
        let row = app.descendants(matching: .any)["settings.listeningLanguage"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["listeningLanguage.root"].waitForExistence(timeout: 10),
            app.debugDescription)
        // The first row; the language rows further down are only on screen once the list is scrolled to them.
        XCTAssertTrue(
            app.descendants(matching: .any)["listeningLanguage.automatic"].waitForExistence(timeout: 10),
            app.debugDescription)
    }

    /// The language models list opens from Settings with the manager the composition root created for it. Its own
    /// test, not a second step of the picker's: under More the back button of a pushed screen belongs to the More list.
    @MainActor
    func testSettingsOpensTheLanguageModels() throws {
        let app = launchApp()
        openSettings(app)
        let row = app.descendants(matching: .any)["settings.languageModels"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), app.debugDescription)
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["languageModels.root"].waitForExistence(timeout: 10),
            app.debugDescription)
    }

    @MainActor
    func testDecliningTheSharingPromptSharesNothing() throws {
        let app = launchApp()
        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()
        let share = app.descendants(matching: .any)["map.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(share), app.debugDescription)

        share.tap()
        let cancel = app.alerts.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.tap()

        XCTAssertTrue(waitUntilLabel(share, is: "Share location"), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["map.friendsEmpty"].exists)
    }

    // MARK: - The admin view of the map

    /// An admin's Everyone adds to the map the people who agreed that admins see their location, here `@stranger`, whom
    /// the viewer does not follow, and says how many show. Off again, they go.
    @MainActor
    func testAnAdminSeesEveryoneWhoAgreedOnTheMap() throws {
        let app = launchApp(extraArguments: ["UITEST_ADMIN"])
        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()
        let everyone = app.buttons["map.everyone"]
        XCTAssertTrue(everyone.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(everyone.label, "Everyone")
        XCTAssertFalse(everyone.isSelected)
        let pin = app.descendants(matching: .any)["map.friend"]
        XCTAssertFalse(pin.exists, "nobody shows before Everyone is on")

        XCTAssertTrue(waitUntilHittable(everyone), app.debugDescription)
        everyone.tap()

        let status = app.descendants(matching: .any)["map.everyoneStatus"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilLabel(status, is: "People shown: 1"), app.debugDescription)
        XCTAssertTrue(pin.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(pin.label.contains("@stranger"), pin.label)
        XCTAssertTrue(everyone.isSelected)
        attachFeedScreenshot(app, name: "map-everyone")

        everyone.tap()
        XCTAssertTrue(waitUntilGone(pin), app.debugDescription)
        XCTAssertTrue(waitUntilGone(status), app.debugDescription)
        XCTAssertFalse(everyone.isSelected)
    }

    @MainActor
    func testAViewerWhoIsNotAnAdminHasNoEveryoneButton() throws {
        let app = launchApp()
        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15))
        mapTab.tap()
        // The switch is enabled once the Worker's stand-in has answered, which is when the button would appear.
        let share = app.descendants(matching: .any)["map.shareLocation"]
        XCTAssertTrue(share.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilEnabled(share), app.debugDescription)
        XCTAssertTrue(app.buttons["map.sexFilter"].exists, app.debugDescription)
        XCTAssertFalse(app.buttons["map.everyone"].exists, app.debugDescription)
    }

    /// Someone who turned sharing on before admins could see locations is asked once; allowing keeps sharing on.
    @MainActor
    func testASharerIsAskedAboutTheAdminAndCanAllow() throws {
        let app = launchApp(extraArguments: ["UITEST_ADMIN_CONSENT_NEEDED"])
        let question = app.alerts["Let Marauders admins see your location too?"]
        XCTAssertTrue(question.waitForExistence(timeout: 20), app.debugDescription)
        question.buttons["Allow"].tap()
        XCTAssertTrue(waitUntilGone(question), app.debugDescription)

        openSettings(app)
        let toggle = app.switches["settings.locationSharing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilValue(toggle, is: "1"), app.debugDescription)
        XCTAssertFalse(question.exists, "asked once")
    }

    @MainActor
    func testASharerIsAskedAboutTheAdminAndCanStopSharing() throws {
        let app = launchApp(extraArguments: ["UITEST_ADMIN_CONSENT_NEEDED"])
        let question = app.alerts["Let Marauders admins see your location too?"]
        XCTAssertTrue(question.waitForExistence(timeout: 20), app.debugDescription)
        question.buttons["Stop sharing location"].tap()
        XCTAssertTrue(waitUntilGone(question), app.debugDescription)

        openSettings(app)
        let toggle = app.switches["settings.locationSharing"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilValue(toggle, is: "0"), app.debugDescription)
        XCTAssertFalse(question.exists, "asked once")
    }

    @MainActor
    func testSettingsShowsTheAppLanguageRowAndOpensIOSSettings() throws {
        let app = launchApp()
        openSettings(app)

        let row = app.buttons["settings.appLanguage"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        // The row names the language the app's texts are in; these tests launch the app in English.
        let shown = "\(row.label) \(row.value as? String ?? "")"
        XCTAssertTrue(shown.contains("App language"), shown)
        XCTAssertTrue(shown.contains("English"), shown)

        // The app cannot change its own language: the row hands over to the app's page in iOS Settings.
        row.tap()
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        XCTAssertTrue(settings.wait(for: .runningForeground, timeout: 10))
    }

    // MARK: - Photo posts

    // `UITEST_PHOTO_POST` puts the fixture's photo post (three drawn photos, `UITestPhotoFixture`) on top of the feed,
    // with the usual clip under it, and first in the viewer's own profile grid. The clip cannot be played
    // (`example.com` serves no video), so its failure card is what the engine would wrongly show over a photo.

    /// The photo post opens on its first photo and a swipe left moves through the rest, stopping at the last. The clip
    /// under it loads, and fails, in the background meanwhile: neither its failure card nor the paused glyph may show
    /// on the photo page, so they are looked for after every step and once more after a wait long enough for that
    /// failure to have arrived.
    @MainActor
    func testAPhotoPostShowsItsFirstPhotoAndSwipesThroughTheRest() throws {
        let app = launchApp(extraArguments: ["UITEST_PHOTO_POST"])
        let photos = app.descendants(matching: .any)["feed.photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(photos.label, "Photos")
        XCTAssertTrue(waitUntilValue(photos, is: "Photo 1 of 3"), app.debugDescription)
        assertNothingOfTheClipOnThePhotoPage(app)

        photos.swipeLeft()
        XCTAssertTrue(waitUntilValue(photos, is: "Photo 2 of 3"), app.debugDescription)
        assertNothingOfTheClipOnThePhotoPage(app)

        photos.swipeLeft()
        XCTAssertTrue(waitUntilValue(photos, is: "Photo 3 of 3"), app.debugDescription)
        assertNothingOfTheClipOnThePhotoPage(app)

        photos.swipeLeft()
        XCTAssertFalse(waitUntilValue(photos, is: "Photo 4 of 3", timeout: 2), "the slideshow went past its last photo")
        XCTAssertEqual(photos.value as? String, "Photo 3 of 3")
        assertNothingOfTheClipOnThePhotoPage(app)

        pause(Self.clipFailureWait)
        XCTAssertEqual(photos.value as? String, "Photo 3 of 3")
        assertNothingOfTheClipOnThePhotoPage(app)
    }

    /// Review Focus 1 and 2 of the photo-posts plan. The swipe up starts over the photo page, so it is also the check
    /// that a vertical swipe on a photo pages the feed past the slideshow's own horizontal scroll view. The clip's
    /// failure card shows on the clip's page and only there: back on the photo it is gone, and it stays gone.
    @MainActor
    func testAClipsFailureDoesNotFollowTheViewerBackToThePhotoPost() throws {
        let app = launchApp(extraArguments: ["UITEST_PHOTO_POST"])
        let photos = app.descendants(matching: .any)["feed.photos"]
        let playAgain = app.buttons["Play Again"]
        XCTAssertTrue(photos.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(photos), app.debugDescription)
        photos.swipeLeft()
        XCTAssertTrue(waitUntilValue(photos, is: "Photo 2 of 3"), app.debugDescription)
        let shownPhoto = photos.value as? String

        app.otherElements["feed.root"].swipeUp()
        XCTAssertTrue(playAgain.waitForExistence(timeout: 30), app.debugDescription)
        XCTAssertFalse(photos.isHittable, "the photo page is still on screen: \(app.debugDescription)")

        app.otherElements["feed.root"].swipeDown()
        XCTAssertTrue(waitUntilHittable(photos), app.debugDescription)
        XCTAssertEqual(photos.value as? String, shownPhoto, "the photo page lost its selected photo")
        XCTAssertTrue(waitUntilGone(playAgain, timeout: 5), "the clip's failure followed the viewer back")
        // A late answer of the clip must not bring it back either.
        pause(Self.clipFailureWait)
        assertNothingOfTheClipOnThePhotoPage(app)
        XCTAssertTrue(photos.isHittable, app.debugDescription)
    }

    /// A tap on a photo does nothing (there is no video to pause); a double tap still likes the post.
    ///
    /// The single-tap half is a smoke check only and cannot fail on its own: the paused glyph shows only when the engine
    /// is paused, and the engine never pauses a photo page. The unit tests `FeedPhotoPagingTests` own the tap behaviour;
    /// the double-tap half is the real check here.
    @MainActor
    func testATapOnAPhotoDoesNotPauseAndADoubleTapLikesThePost() throws {
        let app = launchApp(extraArguments: ["UITEST_PHOTO_POST"])
        let photos = app.descendants(matching: .any)["feed.photos"]
        let like = app.buttons["feed.like"]
        XCTAssertTrue(photos.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(like.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(like.label, "Like")

        clipArea(app).tap()
        pause(1)
        XCTAssertFalse(
            app.descendants(matching: .any)["feed.pausedIndicator"].exists,
            "a tap on a photo paused something: \(app.debugDescription)")

        clipArea(app).doubleTap()
        XCTAssertTrue(waitUntilLabel(like, is: "Unlike"), app.debugDescription)
        XCTAssertEqual(like.value as? String, "1")
        XCTAssertFalse(app.descendants(matching: .any)["feed.pausedIndicator"].exists, app.debugDescription)
    }

    /// The viewer's own photo post, first in the profile grid, opens in the photo viewer with the player's bars.
    @MainActor
    func testTheProfileGridOpensAPhotoPostInTheViewer() throws {
        let app = launchApp(extraArguments: ["UITEST_PHOTO_POST"])
        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
        profileTab.tap()
        let post = app.buttons.matching(identifier: "profile.clip").firstMatch
        XCTAssertTrue(post.waitForExistence(timeout: 15), app.debugDescription)
        post.tap()

        let photos = app.descendants(matching: .any)["viewer.photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(photos.label, "Photos")
        XCTAssertTrue(waitUntilValue(photos, is: "Photo 1 of 3"), app.debugDescription)
        photos.swipeLeft()
        XCTAssertTrue(waitUntilValue(photos, is: "Photo 2 of 3"), app.debugDescription)

        // The viewer's own profile opens the player with no author action, so the handle is a text, not the
        // `clip.author` button another person's post has (the clip player does the same). The profile under the viewer
        // has the same handle; the viewer's is the one that is not covered.
        let handles = app.staticTexts.matching(NSPredicate(format: "label == %@", "@marauders"))
        XCTAssertTrue(handles.allElementsBoundByIndex.contains { $0.isHittable }, app.debugDescription)
        XCTAssertTrue(app.buttons["clip.delete"].exists, app.debugDescription)
        let close = app.buttons["clip.closeVideo"]
        XCTAssertTrue(close.exists, app.debugDescription)
        XCTAssertEqual(close.label, "Close photos")

        close.tap()
        XCTAssertTrue(waitUntilGone(photos), app.debugDescription)
    }

    /// Long enough for the fixture clip's failure to have reached the screen: it shows within a few seconds of the clip
    /// becoming the one on screen.
    private static let clipFailureWait: TimeInterval = 10

    /// The clip under the photo post shows neither its failure card, nor a spinner, nor its paused glyph on the photo
    /// page. The photo page's own spinner turns up only while a photo loads, and the fixture's photos are drawn at once.
    @MainActor
    private func assertNothingOfTheClipOnThePhotoPage(
        _ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertFalse(
            app.buttons["Play Again"].exists, "the clip's failure shows on the photo page: \(app.debugDescription)",
            file: file, line: line)
        XCTAssertFalse(
            app.activityIndicators.firstMatch.exists, "a spinner shows on the photo page: \(app.debugDescription)",
            file: file, line: line)
        XCTAssertFalse(
            app.descendants(matching: .any)["feed.pausedIndicator"].exists,
            "the paused glyph shows on the photo page: \(app.debugDescription)", file: file, line: line)
    }

    // MARK: - Feed filter

    // The fixture feed has one clip, by @traveler, who is from Thailand and shows Female: the UI tests' repository answers
    // it for All, for Female and for Thailand, and with an empty page for any other sex or country, as the Worker would.
    // The clip is on screen while its rail's Like button is.

    /// The Feed's sex button narrows the posts to the ones whose author shows that sex. Male leaves nothing, so the
    /// screen says so, keeps both buttons and offers Show all; Show all brings the clip back, and Female keeps it.
    @MainActor
    func testTheFeedSexFilterShowsOnlyThePostsWhoseAuthorMatches() throws {
        let app = launchApp()
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 20), app.debugDescription)
        let filter = app.buttons["feed.sexFilter"]
        XCTAssertTrue(filter.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(filter.label, "Filter by sex")
        XCTAssertEqual(filter.value as? String, "All")

        chooseFromMore(app, button: "feed.sexFilter", identifier: "feed.sexFilter.male", label: "Male")
        XCTAssertTrue(waitUntilValue(filter, is: "Male"), app.debugDescription)
        XCTAssertTrue(waitUntilGone(like), "the clip of a woman is on the feed under Male: \(app.debugDescription)")
        let noMatch = app.staticTexts["feed.noMatch"]
        XCTAssertTrue(noMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(noMatch.label, "No posts match this filter")
        XCTAssertFalse(
            app.staticTexts["No clips to show yet"].exists, "a filter that matches nothing is not an empty feed")
        XCTAssertTrue(waitUntilHittable(filter), "the sex button is covered: \(app.debugDescription)")
        XCTAssertTrue(
            waitUntilHittable(app.buttons["feed.countryFilter"]),
            "the country button is covered: \(app.debugDescription)")
        attachFeedScreenshot(app, name: "feed-sex-filter-no-match")

        let showAll = app.buttons["feed.showAll"]
        XCTAssertTrue(showAll.waitForExistence(timeout: 5), app.debugDescription)
        showAll.tap()
        XCTAssertTrue(
            like.waitForExistence(timeout: 15), "Show all did not bring the clip back: \(app.debugDescription)")
        XCTAssertTrue(waitUntilValue(filter, is: "All"), app.debugDescription)
        XCTAssertTrue(waitUntilGone(noMatch), app.debugDescription)

        chooseFromMore(app, button: "feed.sexFilter", identifier: "feed.sexFilter.female", label: "Female")
        XCTAssertTrue(waitUntilValue(filter, is: "Female"), app.debugDescription)
        XCTAssertTrue(
            like.waitForExistence(timeout: 15), "the clip of a woman left under Female: \(app.debugDescription)")
        XCTAssertFalse(noMatch.exists, app.debugDescription)
    }

    /// The Feed's country button opens the list of countries and narrows the posts to the one chosen: Japan has none of
    /// the fixture's, Thailand has the clip, and All countries brings back the ordinary feed.
    @MainActor
    func testTheFeedCountryFilterNarrowsThePosts() throws {
        let app = launchApp()
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 20), app.debugDescription)
        let country = app.buttons["feed.countryFilter"]
        XCTAssertTrue(country.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(country.label, "Filter by country")
        XCTAssertEqual(country.value as? String, "All countries")

        chooseFeedCountry(app, searching: "Japan", code: "JP")
        XCTAssertTrue(waitUntilValue(country, is: "Japan"), app.debugDescription)
        XCTAssertTrue(
            waitUntilGone(like), "the clip of a Thai author is on the feed under Japan: \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["feed.noMatch"].waitForExistence(timeout: 10), app.debugDescription)

        chooseFeedCountry(app, searching: "Thailand", code: "TH")
        XCTAssertTrue(waitUntilValue(country, is: "Thailand"), app.debugDescription)
        XCTAssertTrue(
            like.waitForExistence(timeout: 15), "the clip is not back under Thailand: \(app.debugDescription)")
        XCTAssertFalse(app.staticTexts["feed.noMatch"].exists, app.debugDescription)

        openFeedCountries(app)
        let all = app.buttons["feed.country.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 5), app.debugDescription)
        all.tap()
        XCTAssertTrue(waitUntilValue(country, is: "All countries"), app.debugDescription)
        XCTAssertTrue(like.waitForExistence(timeout: 15), app.debugDescription)
    }

    /// The two filters together are an AND: a woman's clip is on the feed with Thailand and not with Japan, whichever
    /// of the two is chosen last, and Show all takes both off at once.
    @MainActor
    func testTheTwoFeedFiltersWorkTogether() throws {
        let app = launchApp()
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 20), app.debugDescription)
        let sex = app.buttons["feed.sexFilter"]
        let country = app.buttons["feed.countryFilter"]
        XCTAssertTrue(sex.waitForExistence(timeout: 10), app.debugDescription)

        chooseFromMore(app, button: "feed.sexFilter", identifier: "feed.sexFilter.female", label: "Female")
        XCTAssertTrue(waitUntilValue(sex, is: "Female"), app.debugDescription)
        chooseFeedCountry(app, searching: "Japan", code: "JP")
        XCTAssertTrue(waitUntilValue(country, is: "Japan"), app.debugDescription)
        XCTAssertTrue(waitUntilGone(like), "Female with Japan shows a post: \(app.debugDescription)")
        XCTAssertTrue(app.staticTexts["feed.noMatch"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(sex.value as? String, "Female", "choosing a country changed the sex filter")

        chooseFeedCountry(app, searching: "Thailand", code: "TH")
        XCTAssertTrue(waitUntilValue(country, is: "Thailand"), app.debugDescription)
        XCTAssertTrue(like.waitForExistence(timeout: 15), "Female with Thailand shows nothing: \(app.debugDescription)")
        XCTAssertEqual(sex.value as? String, "Female", app.debugDescription)

        chooseFromMore(app, button: "feed.sexFilter", identifier: "feed.sexFilter.male", label: "Male")
        XCTAssertTrue(waitUntilValue(sex, is: "Male"), app.debugDescription)
        // The empty answer only shows once the reload has ended empty, so the clip's absence is not just the spinner.
        XCTAssertTrue(
            app.staticTexts["feed.noMatch"].waitForExistence(timeout: 10),
            "Male with Thailand shows a post: \(app.debugDescription)")
        XCTAssertFalse(like.exists, app.debugDescription)
        XCTAssertEqual(country.value as? String, "Thailand", "choosing a sex changed the country filter")

        // Show all takes both filters off with one press.
        let showAll = app.buttons["feed.showAll"]
        XCTAssertTrue(showAll.waitForExistence(timeout: 5), app.debugDescription)
        showAll.tap()
        XCTAssertTrue(
            like.waitForExistence(timeout: 15), "Show all did not bring the clip back: \(app.debugDescription)")
        XCTAssertTrue(waitUntilValue(sex, is: "All"), app.debugDescription)
        XCTAssertTrue(waitUntilValue(country, is: "All countries"), app.debugDescription)
        XCTAssertFalse(app.staticTexts["feed.noMatch"].exists, app.debugDescription)
    }

    /// The list of countries holds the clip while it is open, as the comments do, and the clip plays again when the list
    /// closes. The paused glyph is the only sign of the player's state the screen gives.
    @MainActor
    func testTheCountryListHoldsTheClipAndItPlaysAgainWhenTheListCloses() throws {
        let app = launchApp()
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 20), app.debugDescription)
        let paused = app.descendants(matching: .any)["feed.pausedIndicator"]
        XCTAssertTrue(waitUntilGone(paused), "the clip does not play at launch: \(app.debugDescription)")

        openFeedCountries(app)
        XCTAssertTrue(
            paused.waitForExistence(timeout: 5), "the clip plays under the list of countries: \(app.debugDescription)")

        app.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntilGone(app.descendants(matching: .any)["feed.country.list"]), app.debugDescription)
        XCTAssertTrue(
            waitUntilGone(paused), "the clip did not play again when the list closed: \(app.debugDescription)")
    }

    /// The list of countries, opened while a filtered page is still out (`UITEST_SLOW_FILTERED_FEED` answers it 8 s
    /// late), is the same list once the page has landed under it (the text typed in its search is still there), and the
    /// first post of the new page plays when the list closes: an empty list was all there was when the list opened, so
    /// the clip it held is the one that has to start.
    @MainActor
    func testACountryListOpenedWhileTheFilteredPageIsOutStaysOpenAndTheClipPlaysWhenItCloses() throws {
        let app = launchApp(extraArguments: ["UITEST_SLOW_FILTERED_FEED"])
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 20), app.debugDescription)
        let paused = app.descendants(matching: .any)["feed.pausedIndicator"]
        let list = app.descendants(matching: .any)["feed.country.list"]

        let requested = chooseFemaleWithTheAnswerHeldBack(app)
        XCTAssertTrue(waitUntilGone(like, timeout: 3), "the reload did not start: \(app.debugDescription)")
        app.buttons["feed.countryFilter"].tap()
        XCTAssertTrue(list.waitForExistence(timeout: 10), app.debugDescription)
        // The order this test is about: the list is open before the page lands. Under the list the feed can still be
        // queried, so no clip there means the reload is still out.
        assertTheFilteredPageIsStillOut(app, since: requested, opened: "the list of countries")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        search.typeText("Thai")

        // The thing under test is what the landing of the page does, so here, and only here, a fixed wait is right.
        waitPastTheLanding(since: requested)
        XCTAssertTrue(like.exists, "the filtered page has not landed after the wait: \(app.debugDescription)")
        XCTAssertTrue(
            paused.exists, "the clip of the new page is not held under the list: \(app.debugDescription)")
        XCTAssertTrue(list.exists, "the landing closed the list of countries: \(app.debugDescription)")
        XCTAssertEqual(
            search.value as? String, "Thai",
            "the list is not the one that was opened (its search lost its text): \(app.debugDescription)")

        // While the search is active its own close button stands where the list's Cancel is: end the search first.
        let endSearch = app.buttons["close"]
        XCTAssertTrue(endSearch.waitForExistence(timeout: 5), app.debugDescription)
        endSearch.tap()
        let cancel = app.buttons["Cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(list.exists, "ending the search closed the list: \(app.debugDescription)")
        cancel.tap()
        XCTAssertTrue(waitUntilGone(list), app.debugDescription)
        XCTAssertTrue(
            waitUntilGone(paused),
            "the first post of the new page did not play when the list closed: \(app.debugDescription)")
        XCTAssertTrue(like.exists, app.debugDescription)
    }

    /// The sex menu, opened while a filtered page is still out (`UITEST_SLOW_FILTERED_FEED` answers it 8 s late), stays
    /// open when the page lands: the landing must not rebuild the button the menu hangs on.
    @MainActor
    func testTheSexMenuStaysOpenWhenTheFilteredPageLands() throws {
        let app = launchApp(extraArguments: ["UITEST_SLOW_FILTERED_FEED"])
        let like = app.buttons["feed.like"]
        XCTAssertTrue(like.waitForExistence(timeout: 20), app.debugDescription)
        let all = sexMenuItem(app, identifier: "feed.sexFilter.all", label: "All")

        let requested = chooseFemaleWithTheAnswerHeldBack(app)
        XCTAssertTrue(waitUntilGone(like, timeout: 3), "the reload did not start: \(app.debugDescription)")
        app.buttons["feed.sexFilter"].tap()
        XCTAssertTrue(all.waitForExistence(timeout: 10), app.debugDescription)
        // The order this test is about: the menu is open before the page lands.
        assertTheFilteredPageIsStillOut(app, since: requested, opened: "the sex menu")

        // The thing under test is what the landing of the page does, so here, and only here, a fixed wait is right.
        waitPastTheLanding(since: requested)
        XCTAssertTrue(all.exists, "the landing of the filtered page closed the sex menu: \(app.debugDescription)")
        XCTAssertTrue(like.exists, "the filtered page has not landed after the wait: \(app.debugDescription)")

        // Female again changes nothing and closes the menu.
        sexMenuItem(app, identifier: "feed.sexFilter.female", label: "Female").tap()
        XCTAssertTrue(waitUntilGone(all), app.debugDescription)
        XCTAssertEqual(app.buttons["feed.sexFilter"].value as? String, "Female", app.debugDescription)
        XCTAssertTrue(like.exists, app.debugDescription)
    }

    /// Chooses Female from the Feed's sex menu with the filtered answer held back by `UITEST_SLOW_FILTERED_FEED`, and
    /// returns the moment just before the tap: the answer cannot land before that moment plus the 8 s the hook waits.
    @MainActor
    private func chooseFemaleWithTheAnswerHeldBack(_ app: XCUIApplication) -> Date {
        let sex = app.buttons["feed.sexFilter"]
        XCTAssertTrue(waitUntilHittable(sex), app.debugDescription)
        sex.tap()
        let female = sexMenuItem(app, identifier: "feed.sexFilter.female", label: "Female")
        XCTAssertTrue(female.waitForExistence(timeout: 10), app.debugDescription)
        let requested = Date()
        female.tap()
        return requested
    }

    /// How long `UITEST_SLOW_FILTERED_FEED` holds a filtered answer back.
    private static let filteredAnswerDelay: TimeInterval = 8

    /// Fails loudly unless the filtered page is still out: no clip on the feed, and at least a second less time gone
    /// since the filter was chosen than `UITEST_SLOW_FILTERED_FEED` holds the answer back. A tap can wait for the app to
    /// be idle, so without this check a slow run could open the control only after the page landed and prove nothing.
    @MainActor
    private func assertTheFilteredPageIsStillOut(
        _ app: XCUIApplication, since requested: Date, opened control: String,
        file: StaticString = #filePath, line: UInt = #line
    ) {
        let elapsed = Date().timeIntervalSince(requested)
        XCTAssertLessThan(
            elapsed, Self.filteredAnswerDelay - 1,
            "\(control) opened \(elapsed) s after the filter was chosen, too late to be sure the page was still out",
            file: file, line: line)
        XCTAssertFalse(
            app.buttons["feed.like"].exists,
            "the filtered page had already landed when \(control) opened: \(app.debugDescription)", file: file,
            line: line)
    }

    /// Waits until the filtered answer chosen at `requested` has been on screen for about 2 seconds.
    @MainActor
    private func waitPastTheLanding(since requested: Date) {
        pause(max(0.1, Self.filteredAnswerDelay + 2 - Date().timeIntervalSince(requested)))
    }

    /// An item of the Feed's sex menu, by its identifier, or by its English label where XCUITest does not expose the
    /// identifier of a menu item.
    @MainActor
    private func sexMenuItem(_ app: XCUIApplication, identifier: String, label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, label)).firstMatch
    }

    /// Opens the Feed's list of countries from its button, and waits for the list.
    @MainActor
    private func openFeedCountries(_ app: XCUIApplication) {
        let button = app.buttons["feed.countryFilter"]
        XCTAssertTrue(waitUntilHittable(button), app.debugDescription)
        button.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["feed.country.list"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// Picks `code` from the Feed's list of countries. The list is long, so it is searched for `name` first.
    @MainActor
    private func chooseFeedCountry(_ app: XCUIApplication, searching name: String, code: String) {
        openFeedCountries(app)
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5), app.debugDescription)
        search.tap()
        search.typeText(name)
        let row = app.buttons["feed.country.\(code)"]
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        // The row's centre is not on its flag, its name or its tick: the whole row has to take the tap.
        row.tap()
    }

    // MARK: - Report and block

    /// The banner that tells the viewer what a report or a block did. It can exist in two hosts at once (the feed under
    /// the comments sheet), so the first one is read.
    @MainActor
    private func moderationBanner(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(identifier: "moderation.banner").firstMatch
    }

    /// Opens a More menu (the rail's, unless `button` names another) and picks one item: by its identifier, or by its
    /// English label where XCUITest does not expose the identifier of a menu item. The rail's More is there only when
    /// the test launched with `UITEST_SHOW_MORE`.
    @MainActor
    private func chooseFromMore(
        _ app: XCUIApplication, button: String = "feed.more", identifier: String, label: String
    ) {
        let more = app.buttons[button]
        XCTAssertTrue(more.waitForExistence(timeout: 15), app.debugDescription)
        more.tap()
        let item = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, label))
            .firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        item.tap()
    }

    /// The fixture feed has one clip, so once it is hidden the rail, and its like button, is gone with it. (Not More:
    /// the rail has none unless a test launches with `UITEST_SHOW_MORE`.)
    @MainActor
    private func clipLeftTheFeed(_ app: XCUIApplication) -> Bool {
        waitUntilGone(app.buttons["feed.like"])
    }

    /// The streaming feed's clip on screen, found by its author's avatar (`@stream<index>`), which is there whatever
    /// the clip's caption does (the fixture's is "Streaming test clip <index>").
    @MainActor
    private func streamingClip(_ index: Int, in app: XCUIApplication) -> XCUIElement {
        app.buttons["Open @stream\(index) profile"]
    }

    /// The reason sheet of the fixture clip, with its Send button: More, then "Report this clip".
    @MainActor
    private func openReportSheet(_ app: XCUIApplication) -> XCUIElement {
        chooseFromMore(app, identifier: "moderation.report", label: "Report this clip")
        let send = app.buttons["report.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), app.debugDescription)
        return send
    }

    /// A viewer reports the clip from the rail: Send waits for a reason, the sheet closes on the Worker's answer, the clip
    /// goes with it (the fixture feed has one) and a banner says so.
    @MainActor
    func testAClipCanBeReportedFromTheRail() throws {
        let app = launchApp(extraArguments: ["UITEST_SHOW_MORE"])
        let send = openReportSheet(app)
        XCTAssertFalse(send.isEnabled, "a report needs a reason first")

        app.buttons["report.reason.spam"].tap()
        XCTAssertTrue(waitUntilEnabled(send), app.debugDescription)
        send.tap()

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We hid this for you and will review it.")
        XCTAssertTrue(waitUntilGone(send), "the sheet is still up: \(app.debugDescription)")
        XCTAssertTrue(clipLeftTheFeed(app), "the reported clip is still there: \(app.debugDescription)")
        attachFeedScreenshot(app, name: "clip-reported")
    }

    /// `UITEST_REPORT_FAILS_ONCE`: the first report fails the way an unreachable Worker does. The sheet stays open and
    /// says so, nothing is hidden, and Try Again sends the same report, which the second answer takes.
    @MainActor
    func testAFailedReportKeepsTheSheetAndCanBeRetried() throws {
        let app = launchApp(extraArguments: ["UITEST_REPORT_FAILS_ONCE", "UITEST_SHOW_MORE"])
        let send = openReportSheet(app)
        app.buttons["report.reason.harassment"].tap()
        XCTAssertTrue(waitUntilEnabled(send), app.debugDescription)
        send.tap()

        let error = app.staticTexts["report.error"]
        XCTAssertTrue(error.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(error.label, "Couldn't send your report. Please try again.")
        XCTAssertTrue(send.exists, "the sheet stays open: \(app.debugDescription)")
        XCTAssertTrue(waitUntilLabel(send, is: "Try Again"), app.debugDescription)
        XCTAssertTrue(send.isEnabled, "the report can be sent again")
        XCTAssertFalse(moderationBanner(app).exists, "nothing is hidden before the Worker has taken the report")
        attachFeedScreenshot(app, name: "report-failed")

        send.tap()
        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We hid this for you and will review it.")
        XCTAssertTrue(waitUntilGone(send), "the sheet is still up: \(app.debugDescription)")
        XCTAssertFalse(error.exists)
        XCTAssertTrue(clipLeftTheFeed(app), "the reported clip is still there: \(app.debugDescription)")
    }

    /// The clip has an owner account, so the sheet offers "Also block @traveler", off for a clip; switched on, the banner
    /// says the person was blocked too.
    @MainActor
    func testReportingAClipCanAlsoBlockItsAuthor() throws {
        let app = launchApp(extraArguments: ["UITEST_SHOW_MORE"])
        let send = openReportSheet(app)
        let alsoBlock = app.switches["report.alsoBlock"]
        XCTAssertTrue(alsoBlock.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(alsoBlock.value as? String, "0", "reporting one clip does not block its author by itself")

        app.buttons["report.reason.hate"].tap()
        XCTAssertTrue(waitUntilHittable(alsoBlock), app.debugDescription)
        alsoBlock.switches.firstMatch.tap()
        XCTAssertTrue(waitUntilValue(alsoBlock, is: "1"), app.debugDescription)
        send.tap()

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We blocked @traveler and will review it.")
        XCTAssertTrue(waitUntilGone(send), "the sheet is still up: \(app.debugDescription)")
        XCTAssertTrue(clipLeftTheFeed(app), "the author's clip is still there: \(app.debugDescription)")
    }

    /// Block asks first. Cancel leaves everything as it was; Block takes the author's clip off the feed and says so.
    @MainActor
    func testBlockingFromTheRailAsksFirst() throws {
        let app = launchApp(extraArguments: ["UITEST_SHOW_MORE"])
        chooseFromMore(app, identifier: "moderation.block", label: "Block @traveler")

        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(alert.staticTexts["Block @traveler?"].exists, app.debugDescription)
        let message = "They won't see your clips, comments or location, and you won't see theirs. They won't be told."
        XCTAssertTrue(alert.staticTexts[message].exists, app.debugDescription)
        alert.buttons["Cancel"].tap()
        XCTAssertTrue(waitUntilGone(alert), app.debugDescription)
        XCTAssertTrue(app.buttons["feed.more"].exists, "Cancel keeps the clip")
        XCTAssertFalse(moderationBanner(app).exists, "Cancel blocks nobody")

        chooseFromMore(app, identifier: "moderation.block", label: "Block @traveler")
        let confirm = app.alerts.buttons["Block"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription)
        confirm.tap()

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @traveler. You can undo this in Settings.")
        XCTAssertTrue(clipLeftTheFeed(app), "the author's clip is still there: \(app.debugDescription)")
        attachFeedScreenshot(app, name: "author-blocked")
    }

    /// A guest who taps More is sent to sign in: no menu opens and nothing is sent. Closing the sign-in leaves the feed as
    /// it was.
    @MainActor
    func testAGuestWhoTapsMoreIsAskedToSignIn() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST", "UITEST_SHOW_MORE"])
        let more = app.buttons["feed.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), app.debugDescription)
        more.tap()

        let signIn = app.descendants(matching: .any)["auth.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Report this clip"].exists, "a guest gets the sign-in screen, not the menu")
        XCTAssertFalse(app.buttons["moderation.report"].exists)
        XCTAssertFalse(app.buttons["report.send"].exists)

        app.buttons["auth.closeSignIn"].tap()
        XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(moderationBanner(app).exists)
    }

    /// The clip on screen is the one reported: the next clip takes its place and the author on the rail changes with it.
    @MainActor
    func testReportingTheClipOnScreenShowsTheNextOne() throws {
        let app = launchApp(extraArguments: ["UITEST_STREAMING_FEED", "UITEST_SHOW_MORE"])
        let avatar = app.buttons["feed.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(avatar.label, "Open @stream0 profile")

        let send = openReportSheet(app)
        app.buttons["report.reason.spam"].tap()
        XCTAssertTrue(waitUntilEnabled(send), app.debugDescription)
        send.tap()
        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We hid this for you and will review it.")

        let gone = NSPredicate(format: "label != %@", "Open @stream0 profile")
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: gone, object: avatar)], timeout: 15),
            .completed, "the reported clip is still on screen: \(app.debugDescription)")
        XCTAssertTrue(avatar.label.hasPrefix("Open @stream"), avatar.label)
        XCTAssertTrue(waitUntilGone(send), "the sheet is still up: \(app.debugDescription)")
        XCTAssertTrue(app.buttons["feed.more"].exists, "the next clip has its rail: \(app.debugDescription)")
    }

    // MARK: - Report and block: comments, profiles and the clip player

    /// Opens the comments of the fixture clip and waits for its two rows: the viewer's own and a friend's. Answers the
    /// friend's row.
    @MainActor
    private func openFixtureComments(_ app: XCUIApplication) -> XCUIElement {
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), app.debugDescription)
        open.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["comments.root"].waitForExistence(timeout: 10), app.debugDescription)
        let friendsRow = commentRow(app, containing: "UI test comment from a friend")
        XCTAssertTrue(friendsRow.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(commentRow(app, containing: "UI test comment from me").exists, app.debugDescription)
        return friendsRow
    }

    /// Opens the public profile of the fixture clip's author (`@traveler`) from the feed's avatar.
    @MainActor
    private func openTravelersProfile(_ app: XCUIApplication) {
        let avatar = app.buttons["feed.avatar"]
        XCTAssertTrue(avatar.waitForExistence(timeout: 15), app.debugDescription)
        avatar.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].waitForExistence(timeout: 15), app.debugDescription)
    }

    /// Opens the player of the profile grid's one clip. It does not answer the audio dialog: the player opens none by
    /// itself unless a launch asks for it with `UITEST_SHOW_PLAYER_CHOOSE_AUDIO`.
    @MainActor
    private func openProfileGridPlayer(_ app: XCUIApplication) {
        let clip = app.buttons["publicProfile.clip"]
        XCTAssertTrue(clip.waitForExistence(timeout: 15), app.debugDescription)
        clip.tap()
    }

    /// Opens the player of the map's one clip, from its pin. It does not answer the audio dialog either (see above).
    @MainActor
    private func openMapPlayer(_ app: XCUIApplication) {
        let mapTab = app.tabBars.buttons["Map"]
        XCTAssertTrue(mapTab.waitForExistence(timeout: 15), app.debugDescription)
        mapTab.tap()
        let pin = app.buttons["map.clipPin"].firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 15), app.debugDescription)
        pin.tap()
    }

    /// The full-screen player is gone: its Close button is.
    @MainActor
    private func playerClosed(_ app: XCUIApplication) -> Bool {
        waitUntilGone(app.buttons["clip.closeVideo"])
    }

    /// Picks `reason` in the open report sheet and sends it: Send waits for a reason.
    @MainActor
    private func sendReport(_ app: XCUIApplication, reason: String) {
        let send = app.buttons["report.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["report.reason.\(reason)"].tap()
        XCTAssertTrue(waitUntilEnabled(send), app.debugDescription)
        send.tap()
    }

    /// Answers the block alert of `handle` with Block.
    @MainActor
    private func confirmBlock(_ app: XCUIApplication, handle: String) {
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(alert.staticTexts["Block \(handle)?"].exists, app.debugDescription)
        let confirm = app.alerts.buttons["Block"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription)
        confirm.tap()
    }

    /// A comment of someone else has a More and the viewer's own has none. Reporting the friend's comment takes that row
    /// off the list and leaves the viewer's.
    @MainActor
    func testACommentCanBeReported() throws {
        let app = launchApp()
        let friendsRow = openFixtureComments(app)
        let more = app.buttons.matching(identifier: "comments.more")
        XCTAssertTrue(more.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(more.count, 1, "the viewer's own comment has no More: \(app.debugDescription)")

        chooseFromMore(app, button: "comments.more", identifier: "moderation.report", label: "Report this comment")
        sendReport(app, reason: "harassment")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We hid this for you and will review it.")
        XCTAssertTrue(waitUntilGone(app.buttons["report.send"]), "the sheet is still up: \(app.debugDescription)")
        XCTAssertTrue(waitUntilGone(friendsRow), "the reported comment is still listed: \(app.debugDescription)")
        XCTAssertTrue(commentRow(app, containing: "UI test comment from me").exists, "the viewer's own comment stays")
        XCTAssertTrue(waitUntilGone(app.buttons["comments.more"]), "no one else's comment is left to report")
        attachFeedScreenshot(app, name: "comment-reported")
    }

    /// Blocking the author of a comment asks first, and takes every comment of theirs off the list.
    @MainActor
    func testBlockingACommentsAuthorDropsTheirRows() throws {
        let app = launchApp()
        let friendsRow = openFixtureComments(app)

        chooseFromMore(app, button: "comments.more", identifier: "moderation.block", label: "Block @friend")
        confirmBlock(app, handle: "@friend")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @friend. You can undo this in Settings.")
        XCTAssertTrue(waitUntilGone(friendsRow), "the blocked comment is still listed: \(app.debugDescription)")
        XCTAssertTrue(commentRow(app, containing: "UI test comment from me").exists, "the viewer's own comment stays")
        attachFeedScreenshot(app, name: "comment-author-blocked")
    }

    /// Reporting a person blocks them by default (the switch is on), so the profile closes, the banner says so and the
    /// person's clip leaves the feed under it.
    @MainActor
    func testAPersonReportBlocksByDefaultAndTheProfileCloses() throws {
        let app = launchApp()
        openTravelersProfile(app)

        chooseFromMore(app, button: "publicProfile.more", identifier: "moderation.report", label: "Report @traveler")
        let alsoBlock = app.switches["report.alsoBlock"]
        XCTAssertTrue(alsoBlock.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(alsoBlock.value as? String, "1", "a person report blocks by default")
        sendReport(app, reason: "spam")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We blocked @traveler and will review it.")
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["publicProfile.root"]),
            "the blocked person's profile is still open: \(app.debugDescription)")
        XCTAssertTrue(clipLeftTheFeed(app), "the blocked person's clip is still there: \(app.debugDescription)")
    }

    /// Block asks first from a profile's menu too; Block closes the profile and says so.
    @MainActor
    func testAProfileCanBeBlockedFromItsMenu() throws {
        let app = launchApp()
        openTravelersProfile(app)

        chooseFromMore(app, button: "publicProfile.more", identifier: "moderation.block", label: "Block @traveler")
        confirmBlock(app, handle: "@traveler")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @traveler. You can undo this in Settings.")
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["publicProfile.root"]),
            "the blocked person's profile is still open: \(app.debugDescription)")
        XCTAssertTrue(clipLeftTheFeed(app), "the blocked person's clip is still there: \(app.debugDescription)")
    }

    /// A clip opened from a map pin has a "…" beside Close: reporting it closes the player and takes the pin off, and the
    /// banner says so on the map the player leaves, which is where it must be once the player's own copy has gone.
    @MainActor
    func testAClipOfTheMapCanBeReportedFromThePlayer() throws {
        let app = launchApp()
        openMapPlayer(app)

        chooseFromMore(app, button: "clip.more", identifier: "moderation.report", label: "Report this clip")
        sendReport(app, reason: "spam")

        // Read at once: the banner lives four seconds.
        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We hid this for you and will review it.")
        XCTAssertTrue(playerClosed(app), "the player is still open: \(app.debugDescription)")
        XCTAssertTrue(waitUntilGone(app.buttons["map.clipPin"]), "the reported clip's pin is still there")
    }

    /// The same "…" blocks the clip's author, which also closes the player and takes the pin off, under the same banner.
    @MainActor
    func testAClipOfTheMapCanBeBlockedFromThePlayer() throws {
        let app = launchApp()
        openMapPlayer(app)

        chooseFromMore(app, button: "clip.more", identifier: "moderation.block", label: "Block @traveler")
        confirmBlock(app, handle: "@traveler")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @traveler. You can undo this in Settings.")
        XCTAssertTrue(playerClosed(app), "the player is still open: \(app.debugDescription)")
        // Taken while the banner is still up, to see what it covers on the map.
        attachFeedScreenshot(app, name: "map-banner")
        XCTAssertTrue(waitUntilGone(app.buttons["map.clipPin"]), "the blocked person's pin is still there")
    }

    /// A clip opened from another person's profile grid has the same "…": reporting it closes the player and takes the
    /// clip off the grid, under the profile's own banner.
    @MainActor
    func testAClipOfAProfileGridCanBeReportedFromThePlayer() throws {
        let app = launchApp()
        openTravelersProfile(app)
        openProfileGridPlayer(app)

        chooseFromMore(app, button: "clip.more", identifier: "moderation.report", label: "Report this clip")
        sendReport(app, reason: "spam")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Thanks. We hid this for you and will review it.")
        XCTAssertTrue(playerClosed(app), "the player is still open: \(app.debugDescription)")
        // Taken while the banner is still up, to see what it covers on the profile's sheet.
        attachFeedScreenshot(app, name: "profile-sheet-banner")
        XCTAssertTrue(waitUntilGone(app.buttons["publicProfile.clip"]), "the reported clip is still in the grid")
        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].exists, "reporting a clip leaves the profile open")
    }

    /// The same "…" blocks the grid clip's author, who is the profile's person: the player closes by itself while the
    /// screen it was opened from closes with its person, and the banner says so as they leave.
    @MainActor
    func testAClipOfAProfileGridCanBeBlockedFromThePlayer() throws {
        let app = launchApp()
        openTravelersProfile(app)
        openProfileGridPlayer(app)

        chooseFromMore(app, button: "clip.more", identifier: "moderation.block", label: "Block @traveler")
        confirmBlock(app, handle: "@traveler")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @traveler. You can undo this in Settings.")
        XCTAssertTrue(playerClosed(app), "the player is still open: \(app.debugDescription)")
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["publicProfile.root"]),
            "the blocked person's profile is still open: \(app.debugDescription)")
        XCTAssertTrue(clipLeftTheFeed(app), "the blocked person's clip is still there: \(app.debugDescription)")
    }

    /// A profile pushed from a follow list in the Profile tab, and blocked there, pops back to the list: the list shows
    /// the banner once the profile that was showing it has gone, and it is the only one on screen.
    @MainActor
    func testABlockedProfilePushedFromAFollowListPopsBackAndShowsTheBanner() throws {
        let app = launchApp()
        _ = openFollowingListAfterFollowingTheFeedAuthor(app)
        let row = app.buttons["followList.row"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        XCTAssertTrue(app.buttons["publicProfile.follow"].waitForExistence(timeout: 15), app.debugDescription)

        chooseFromMore(app, button: "publicProfile.more", identifier: "moderation.block", label: "Block @traveler")
        confirmBlock(app, handle: "@traveler")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @traveler. You can undo this in Settings.")
        XCTAssertTrue(
            waitUntilGone(app.buttons["publicProfile.follow"]),
            "the blocked person's profile is still open: \(app.debugDescription)")
        // The list's, and not also one of a screen it covers. Counted first: the banner is up for 4 seconds.
        XCTAssertEqual(
            app.staticTexts.matching(identifier: "moderation.banner").count, 1,
            "more than one banner is on screen: \(app.debugDescription)")
        XCTAssertTrue(
            app.descendants(matching: .any)["followList.root"].exists,
            "the profile popped back to the list it came from")
        // Taken while the banner is still up, to see what it covers on the Profile tab.
        attachFeedScreenshot(app, name: "profile-tab-banner")
    }

    /// What a guest's tap on a "…" leaves behind: no menu, no report sheet and no banner, since nothing was sent.
    @MainActor
    private func assertNothingWasOpenedOrSent(_ app: XCUIApplication) {
        XCTAssertFalse(app.buttons["moderation.report"].exists, "a guest gets the sign-in screen, not the menu")
        XCTAssertFalse(app.descendants(matching: .any)["report.sheet"].exists)
        XCTAssertFalse(app.buttons["report.send"].exists)
        XCTAssertFalse(moderationBanner(app).exists)
    }

    /// A guest who taps "…" on a comment opens no menu: the comments sheet gives way to the sign-in screen, and nothing
    /// is reported.
    @MainActor
    func testAGuestWhoTapsMoreOnACommentIsAskedToSignIn() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        let open = app.buttons["feed.comments"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), app.debugDescription)
        open.tap()
        XCTAssertTrue(
            commentRow(app, containing: "UI test comment from a friend").waitForExistence(timeout: 10),
            app.debugDescription)
        let more = app.buttons["comments.more"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 10), app.debugDescription)
        more.tap()

        let signIn = app.descendants(matching: .any)["auth.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["comments.root"].exists, "the comments sheet has closed")
        assertNothingWasOpenedOrSent(app)

        app.buttons["auth.closeSignIn"].tap()
        XCTAssertTrue(waitUntilGone(signIn), app.debugDescription)
        XCTAssertTrue(open.waitForExistence(timeout: 10), "the viewer is back on the feed: \(app.debugDescription)")
        XCTAssertFalse(moderationBanner(app).exists, "a guest's tap reported nothing")
    }

    /// A guest who taps "…" in a person's profile opens no menu: the sign-in screen opens over the profile, and nothing
    /// is reported.
    @MainActor
    func testAGuestWhoTapsMoreInAProfileIsAskedToSignIn() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        openTravelersProfile(app)
        let more = app.buttons["publicProfile.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), app.debugDescription)
        more.tap()

        let signIn = app.descendants(matching: .any)["auth.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].exists, "the sign-in screen opens over the profile")
        assertNothingWasOpenedOrSent(app)

        app.buttons["auth.closeSignIn"].tap()
        XCTAssertTrue(waitUntilGone(signIn), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].exists, "the viewer is still on the profile")
    }

    /// A guest who taps "…" in a profile grid's player opens no menu: the player closes and, once it has, the sign-in
    /// screen opens (a screen presented while the player is still leaving would be dropped). (RF 4)
    @MainActor
    func testAGuestWhoTapsMoreInAProfileGridPlayerIsAskedToSignIn() throws {
        let app = launchApp(extraArguments: ["UITEST_GUEST"])
        openTravelersProfile(app)
        openProfileGridPlayer(app)

        let more = app.buttons["clip.more"]
        XCTAssertTrue(more.waitForExistence(timeout: 15), app.debugDescription)
        more.tap()

        let signIn = app.descendants(matching: .any)["auth.signIn"]
        XCTAssertTrue(signIn.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["clip.closeVideo"].exists, "the player has closed: \(app.debugDescription)")
        assertNothingWasOpenedOrSent(app)

        app.buttons["auth.closeSignIn"].tap()
        XCTAssertTrue(waitUntilGone(signIn), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any)["publicProfile.root"].exists, "the viewer is still on the profile")
        XCTAssertTrue(app.buttons["publicProfile.clip"].exists, "a guest's tap reported nothing")
    }

    // MARK: - Chat

    /// The UI-test chat (`UITestChatRepository`) has `@friend`, whose last message is unread, and `@olena`, read. The
    /// Profile tab counts the unread conversation, the envelope opens the inbox with a dot on `@friend`, and reading
    /// `@friend` takes the dot and the tab's count away.
    @MainActor
    func testTheInboxListsConversationsAndTheProfileTabCountsWhatIsUnread() throws {
        let app = launchApp()
        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(
            // XCUITest reads a tab's `.badge(1)` as the value "1 item".
            waitUntilValue(profileTab, is: "1 item"),
            "the Profile tab reads \(String(describing: profileTab.value)): \(app.debugDescription)")

        openChatInbox(app)
        let friend = chatInboxRow(app, handle: "@friend")
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(chatInboxRow(app, handle: "@olena").exists, app.debugDescription)
        let dots = app.descendants(matching: .any).matching(identifier: "chat.inbox.unread")
        XCTAssertEqual(dots.count, 1, app.debugDescription)
        let dot = dots.firstMatch
        XCTAssertEqual(dot.label, "Unread")
        XCTAssertTrue(
            friend.frame.minY <= dot.frame.midY && dot.frame.midY <= friend.frame.maxY,
            "the dot is on @friend's row: \(app.debugDescription)")
        attachFeedScreenshot(app, name: "chat-inbox-unread")

        friend.tap()
        XCTAssertTrue(chatMessage(app, "Glad to talk with you.").waitForExistence(timeout: 10), app.debugDescription)
        goBack(app)

        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilGone(dot), "the dot is still on @friend: \(app.debugDescription)")
        XCTAssertTrue(
            waitUntilNoValue(profileTab),
            "the Profile tab still reads \(String(describing: profileTab.value)): \(app.debugDescription)")
    }

    /// RF 4: `@friend`'s Thai messages read in English with a caption that says so; the viewer's own has none. Show
    /// originals puts the Thai back without captions, and Translate all brings the English back.
    @MainActor
    func testAConversationShowsTheOtherPersonsMessageInTheReadersLanguageAndTheOriginalOnRequest() throws {
        let app = launchApp()
        openChatInbox(app)
        openConversation(app, handle: "@friend")

        let captions = app.descendants(matching: .any).matching(identifier: "chat.translatedFrom")
        XCTAssertTrue(captions.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilCount(captions, is: 2), app.debugDescription)
        for index in 0..<captions.count {
            XCTAssertEqual(captions.element(boundBy: index).label, "Translated on this iPhone from Thai")
        }
        XCTAssertTrue(chatMessage(app, "Hello! How are you today?").exists, app.debugDescription)
        XCTAssertTrue(chatMessage(app, "Glad to talk with you.").exists, app.debugDescription)
        let own = chatMessage(app, "Hi! I'm good, thanks.")
        XCTAssertTrue(own.exists, app.debugDescription)
        for index in 0..<captions.count {
            let caption = captions.element(boundBy: index).frame
            XCTAssertFalse(
                caption.minY >= own.frame.maxY && caption.minY - own.frame.maxY < 12,
                "a caption sits under the viewer's own message: \(app.debugDescription)")
        }
        attachFeedScreenshot(app, name: "chat-translated")

        let toggle = app.buttons["chat.showOriginals"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertEqual(toggle.label, "Show originals")
        toggle.tap()
        XCTAssertTrue(
            chatMessage(app, "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(chatMessage(app, "ดีใจที่ได้คุยกัน").exists, app.debugDescription)
        XCTAssertTrue(own.exists, app.debugDescription)
        XCTAssertTrue(waitUntilCount(captions, is: 0), app.debugDescription)
        XCTAssertFalse(chatMessage(app, "Hello! How are you today?").exists, app.debugDescription)
        XCTAssertTrue(waitUntilLabel(toggle, is: "Translate all"), app.debugDescription)

        toggle.tap()
        XCTAssertTrue(chatMessage(app, "Hello! How are you today?").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(chatMessage(app, "Glad to talk with you.").exists, app.debugDescription)
        XCTAssertTrue(waitUntilCount(captions, is: 2), app.debugDescription)
        XCTAssertFalse(chatMessage(app, "ดีใจที่ได้คุยกัน").exists, app.debugDescription)
    }

    /// RF 2: a send that fails stays on screen as "Not sent. Tap to retry.", the inbox says so, and it is still there
    /// when the conversation opens again; a tap sends it, and it shows once.
    @MainActor
    func testSendingShowsTheMessageAndAFailedSendStaysUntilItIsRetried() throws {
        let app = launchApp(extraArguments: ["UITEST_CHAT_SEND_FAILS_ONCE"])
        openChatInbox(app)
        openConversation(app, handle: "@friend")

        sendChatMessage(app, "On my way")
        let unsent = app.descendants(matching: .any)["chat.unsent"]
        XCTAssertTrue(unsent.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(unsent.label, "On my way")
        XCTAssertEqual(unsent.value as? String, "Not sent. Tap to retry.")
        attachFeedScreenshot(app, name: "chat-not-sent")

        goBack(app)
        let friend = chatInboxRow(app, handle: "@friend")
        XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(
            friend.label.contains("Not sent: On my way"),
            "the inbox row reads \"\(friend.label)\": \(app.debugDescription)")

        friend.tap()
        XCTAssertTrue(unsent.waitForExistence(timeout: 10), "the unsent message is gone: \(app.debugDescription)")
        XCTAssertEqual(unsent.label, "On my way")

        unsent.tap()
        XCTAssertTrue(waitUntilGone(unsent), app.debugDescription)
        let sent = chatMessages(app, "On my way")
        XCTAssertTrue(sent.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        // Past one 5-second poll, so a copy the poll brought in would show too.
        pause(6)
        XCTAssertEqual(sent.count, 1, "\"On my way\" shows more than once: \(app.debugDescription)")
        XCTAssertFalse(unsent.exists, app.debugDescription)

        // Only a delivered message becomes the conversation's last message: a send stuck going out would not.
        goBack(app)
        assertInboxRow(app, handle: "@friend", showsDelivered: "On my way")
    }

    /// R27 (a): Message on the profile of someone the viewer follows and who follows them back closes the sheet and
    /// opens the conversation in the Profile tab, where a message can be sent.
    @MainActor
    func testAMutualFollowsProfileOffersMessageAndTheChatOpensInTheProfileTab() throws {
        let app = launchApp()
        openTravelersProfile(app)
        let follow = app.buttons["publicProfile.follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertFalse(app.buttons["publicProfile.message"].exists, "Message waits for a mutual follow")
        follow.tap()
        XCTAssertTrue(waitUntilLabel(follow, is: "Following"), app.debugDescription)

        let message = app.buttons["publicProfile.message"]
        XCTAssertTrue(message.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(message.label, "Message")
        message.tap()

        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["publicProfile.root"]),
            "the profile sheet is still open: \(app.debugDescription)")
        let conversation = app.descendants(matching: .any)["chat.conversation"]
        XCTAssertTrue(conversation.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.tabBars.buttons["Profile"].isSelected, app.debugDescription)
        XCTAssertTrue(app.navigationBars["@traveler"].exists, app.debugDescription)
        attachFeedScreenshot(app, name: "chat-from-profile")

        sendChatMessage(app, "Hi from the sheet")
        let sent = chatMessages(app, "Hi from the sheet")
        XCTAssertTrue(sent.firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        pause(6)
        XCTAssertFalse(app.descendants(matching: .any)["chat.unsent"].exists, app.debugDescription)
        XCTAssertEqual(sent.count, 1, "the message shows more than once: \(app.debugDescription)")

        // Only a delivered message becomes the conversation's last message: a send stuck going out would not.
        goBack(app)
        let envelope = app.buttons["chat.inboxButton"]
        XCTAssertTrue(envelope.waitForExistence(timeout: 10), app.debugDescription)
        envelope.tap()
        assertInboxRow(app, handle: "@traveler", showsDelivered: "Hi from the sheet")
    }

    /// RF 3: Block from the conversation's "…" asks first, closes the conversation onto the inbox, which says so and no
    /// longer lists the person.
    @MainActor
    func testBlockingFromTheConversationClosesItAndDropsItFromTheInbox() throws {
        let app = launchApp()
        openChatInbox(app)
        openConversation(app, handle: "@friend")

        chooseFromMore(app, button: "chat.more", identifier: "moderation.block", label: "Block @friend")
        confirmBlock(app, handle: "@friend")

        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @friend. You can undo this in Settings.")
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["chat.conversation"]),
            "the conversation is still open: \(app.debugDescription)")
        XCTAssertTrue(app.descendants(matching: .any)["chat.inbox"].exists, app.debugDescription)
        attachFeedScreenshot(app, name: "chat-blocked")
        XCTAssertTrue(waitUntilGone(chatInboxRow(app, handle: "@friend")), app.debugDescription)
        XCTAssertTrue(chatInboxRow(app, handle: "@olena").exists, app.debugDescription)
    }

    /// The header says the reading language; Thai shows `@friend`'s messages as written with no caption, and English
    /// translates them again.
    @MainActor
    func testTheReadingLanguageCanBeChangedFromTheConversation() throws {
        let app = launchApp()
        openChatInbox(app)
        openConversation(app, handle: "@friend")

        let reading = app.buttons["chat.readingLanguage"]
        XCTAssertTrue(reading.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(reading.label, "Reading in: English", "a launch starts with no saved choice")
        let captions = app.descendants(matching: .any).matching(identifier: "chat.translatedFrom")
        XCTAssertTrue(waitUntilCount(captions, is: 2), app.debugDescription)

        chooseReadingLanguage(app, "Thai")
        XCTAssertTrue(waitUntilLabel(reading, is: "Reading in: Thai"), app.debugDescription)
        XCTAssertTrue(
            chatMessage(app, "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(chatMessage(app, "ดีใจที่ได้คุยกัน").exists, app.debugDescription)
        XCTAssertTrue(chatMessage(app, "Hi! I'm good, thanks.").exists, app.debugDescription)
        XCTAssertTrue(waitUntilCount(captions, is: 0), app.debugDescription)
        XCTAssertFalse(app.buttons["chat.showOriginals"].exists, "nothing is translated, so nothing has an original")
        attachFeedScreenshot(app, name: "chat-reading-thai")

        chooseReadingLanguage(app, "English")
        XCTAssertTrue(waitUntilLabel(reading, is: "Reading in: English"), app.debugDescription)
        XCTAssertTrue(chatMessage(app, "Hello! How are you today?").waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(chatMessage(app, "Glad to talk with you.").exists, app.debugDescription)
        XCTAssertTrue(waitUntilCount(captions, is: 2), app.debugDescription)
    }

    // MARK: - Voice messages

    /// What the UI-test doubles write down and translate (`UITestVoiceTranscriber`, `UITestChatRepository`): the canned text
    /// of a recording in Thai and in Russian, and the fixed English translation of the seeded Thai voice message.
    private static let cannedThai = "สวัสดี วันนี้เป็นอย่างไรบ้าง"
    private static let cannedRussian = "Привет, как дела сегодня?"
    private static let seededTranslation = "Thanks for following! See you around."

    /// A recording is stopped into the review card, which writes it down once a language is chosen, and Send puts a
    /// delivered voice bubble in the conversation with its words under it and nothing left as not sent. The recorder
    /// double answers with three silent seconds and the microphone permission is always granted.
    @MainActor
    func testRecordingAVoiceMessageShowsTheCardAndSendsIt() throws {
        let app = launchApp()
        openFriendsConversation(app)
        let all = app.descendants(matching: .any)
        let bubbles = all.matching(identifier: "chat.voice.bubble")
        XCTAssertEqual(bubbles.count, 0, "the conversation starts without a voice message: \(app.debugDescription)")

        let microphone = app.buttons["chat.voice.record"]
        XCTAssertTrue(microphone.waitForExistence(timeout: 10), app.debugDescription)
        microphone.tap()
        let stop = app.buttons["chat.voice.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(all["chat.voice.timer"].label, "Recording, 0:03 of 1:00")
        XCTAssertEqual(stop.value as? String, "0:03")
        stop.tap()

        let card = all["chat.voice.card"]
        XCTAssertTrue(card.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(app.buttons["chat.voice.replay"].value as? String, "3 seconds")
        // The reading language is English, which is neither Thai nor Russian: the card starts with no language chosen.
        let words = cardWords(app)
        XCTAssertEqual(words.label, "Choose the language you spoke.")
        chooseSpokenLanguage("Thai", in: app)
        XCTAssertTrue(
            waitUntilLabel(words, is: Self.cannedThai), "the card reads \"\(words.label)\": \(app.debugDescription)")

        app.buttons["chat.voice.send"].tap()
        let sent = bubbles.matching(NSPredicate(format: "label == %@", "Voice message")).firstMatch
        XCTAssertTrue(sent.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilGone(card), app.debugDescription)
        XCTAssertTrue(waitUntilCount(bubbles, is: 1), app.debugDescription)
        XCTAssertEqual(sent.value as? String, "3 seconds")
        XCTAssertFalse(all["chat.unsent"].exists, "the voice message is shown as not sent: \(app.debugDescription)")
        let text = chatMessage(app, Self.cannedThai)
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(text.value as? String, "You")
        XCTAssertTrue(app.buttons["chat.voice.record"].waitForExistence(timeout: 10), "the microphone is not back")
        attachFeedScreenshot(app, name: "chat-voice-sent")
    }

    /// Cancel ends the recording and leaves nothing of it: the composer is back, there is no card, no bubble and nothing
    /// not sent, and a new recording starts, so the recorder was not left running.
    @MainActor
    func testCancellingARecordingLeavesNothing() throws {
        let app = launchApp()
        openFriendsConversation(app)
        let all = app.descendants(matching: .any)
        let microphone = app.buttons["chat.voice.record"]
        let bar = all["chat.voice.recording"]
        XCTAssertTrue(microphone.waitForExistence(timeout: 10), app.debugDescription)
        microphone.tap()
        XCTAssertTrue(bar.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["chat.voice.cancel"].tap()

        XCTAssertTrue(waitUntilGone(bar), app.debugDescription)
        XCTAssertTrue(microphone.waitForExistence(timeout: 10), "the composer is not back: \(app.debugDescription)")
        XCTAssertTrue(all["chat.composer"].firstMatch.exists, app.debugDescription)
        XCTAssertFalse(all["chat.voice.card"].exists, app.debugDescription)
        XCTAssertEqual(all.matching(identifier: "chat.voice.bubble").count, 0, app.debugDescription)
        XCTAssertFalse(all["chat.unsent"].exists, app.debugDescription)
        XCTAssertTrue(chatMessage(app, "Glad to talk with you.").exists, app.debugDescription)

        microphone.tap()
        XCTAssertTrue(app.buttons["chat.voice.stop"].waitForExistence(timeout: 10), "the recorder stayed running")
        app.buttons["chat.voice.cancel"].tap()
        XCTAssertTrue(waitUntilGone(bar), app.debugDescription)
    }

    /// A voice message whose send failed stays in the conversation with "Not sent. Tap to retry.", and a tap on that line
    /// sends it. Its bubble is not delivered yet, so its Play button says the recording's own length (three seconds: the
    /// recorder double's, not the seeded message's twelve) and, while a replay runs, that it plays.
    @MainActor
    func testAVoiceMessageThatFailedToSendCanBeRetried() throws {
        let app = launchApp(extraArguments: ["UITEST_CHAT_SEND_FAILS_ONCE"])
        openFriendsConversation(app)
        sendARecording(app, in: "Thai", writtenAs: Self.cannedThai)

        let all = app.descendants(matching: .any)
        let unsent = all["chat.unsent"]
        XCTAssertTrue(unsent.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(unsent.label, "Voice message 0:03")
        XCTAssertEqual(unsent.value as? String, "Not sent. Tap to retry.")
        let bubbles = all.matching(identifier: "chat.voice.bubble")
        XCTAssertEqual(bubbles.count, 1, app.debugDescription)
        let bubble = bubbles.firstMatch
        XCTAssertEqual(bubble.label, "Voice message 0:03")
        attachFeedScreenshot(app, name: "chat-voice-not-sent")

        let play = bubble.buttons["chat.voice.play"]
        XCTAssertEqual(play.value as? String, "3 seconds")
        play.tap()
        XCTAssertTrue(
            waitUntilValue(play, is: "3 seconds, Playing"),
            "the replay of a message not sent reads \"\(play.value as? String ?? "")\": \(app.debugDescription)")
        // Three silent seconds end by themselves.
        XCTAssertTrue(waitUntilValue(play, is: "3 seconds"), app.debugDescription)

        unsent.tap()
        XCTAssertTrue(waitUntilGone(unsent), app.debugDescription)
        let delivered = bubbles.matching(NSPredicate(format: "label == %@", "Voice message")).firstMatch
        XCTAssertTrue(delivered.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilCount(bubbles, is: 1), "the voice message shows more than once: \(app.debugDescription)")
        XCTAssertEqual(delivered.value as? String, "3 seconds")
        // Delivered exactly once: once the delivered bubble is there, no "Not sent" line is left and its words are shown
        // once.
        XCTAssertFalse(all["chat.unsent"].exists, "a \"Not sent\" line is left: \(app.debugDescription)")
        XCTAssertEqual(
            chatMessages(app, Self.cannedThai).count, 1, "its words show more than once: \(app.debugDescription)")
    }

    /// V03's path: Remove, from the context menu of a voice message that was not sent, takes the bubble and the words
    /// under it away while its replay is under way. The replay is held on Pause, which does not end by itself the way three
    /// playing seconds do, so it is engaged whenever Remove comes. That the replay STOPS is proved by the unit tests of
    /// `ChatConversationViewModelTests` that run `remove(_:)` over the real playback
    /// (`removingAVoiceMessageThatWasNotSentEndsTheReplayOfItsOwnBubble` and `…EndsAPausedReplayToo`): the sound is not in
    /// the accessibility tree and nothing else on screen depends on it, so no UI test could tell it. This test covers the
    /// path: the menu offers Remove, it removes the bubble while a replay is under way, and the conversation is whole
    /// afterwards.
    @MainActor
    func testAVoiceMessageNotSentCanBeRemovedWhileItsReplayIsPaused() throws {
        let app = launchApp(extraArguments: ["UITEST_CHAT_SEND_FAILS_ONCE"])
        openFriendsConversation(app)
        sendARecording(app, in: "Thai", writtenAs: Self.cannedThai)

        let all = app.descendants(matching: .any)
        let unsent = all["chat.unsent"]
        XCTAssertTrue(unsent.waitForExistence(timeout: 10), app.debugDescription)
        let bubble = all.matching(identifier: "chat.voice.bubble").firstMatch
        let play = bubble.buttons["chat.voice.play"]
        XCTAssertTrue(
            holdReplayPaused(play, length: "3 seconds"), "the replay cannot be held on Pause: \(app.debugDescription)")
        XCTAssertEqual(bubble.value as? String, "Paused")

        bubble.press(forDuration: 1.2)
        let remove = app.buttons["Remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "the bubble offers no Remove: \(app.debugDescription)")
        remove.tap()

        XCTAssertTrue(waitUntilGone(bubble), app.debugDescription)
        XCTAssertTrue(waitUntilGone(unsent), app.debugDescription)
        XCTAssertFalse(chatMessage(app, Self.cannedThai).exists, "its words are still there: \(app.debugDescription)")
        XCTAssertTrue(app.buttons["chat.voice.record"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(chatMessage(app, "Glad to talk with you.").exists, app.debugDescription)
    }

    /// The Thai voice message of the seed has its bubble, its words in the reader's language (the fixed English
    /// translation) and Listen; Listen makes the speaker, which never finishes by itself, hold that translation until
    /// Stop. The audio-only message has a bubble and says it has no text, with no Listen of its own.
    @MainActor
    func testAReceivedVoiceMessageShowsItsTranslationAndListen() throws {
        let app = launchApp(extraArguments: ["UITEST_CHAT_VOICE_SEED"])
        openFriendsConversation(app)
        let all = app.descendants(matching: .any)
        let bubbles = all.matching(identifier: "chat.voice.bubble")
        XCTAssertTrue(waitUntilCount(bubbles, is: 2), app.debugDescription)
        let thai = bubbles.matching(NSPredicate(format: "value == %@", "12 seconds")).firstMatch
        let audioOnly = bubbles.matching(NSPredicate(format: "value == %@", "5 seconds")).firstMatch
        XCTAssertTrue(thai.exists, app.debugDescription)
        XCTAssertTrue(audioOnly.exists, app.debugDescription)
        XCTAssertEqual(thai.label, "Voice message")
        XCTAssertEqual(thai.buttons["chat.voice.play"].value as? String, "12 seconds")

        let translation = chatMessage(app, Self.seededTranslation)
        XCTAssertTrue(translation.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(translation.value as? String, "@friend")
        let noText = all["chat.noText"]
        XCTAssertTrue(noText.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(noText.label, "No text for this message.")
        let listen = all.matching(identifier: "chat.listen")
        XCTAssertEqual(listen.count, 1, "only the message with text can be listened to: \(app.debugDescription)")
        let spoken = all["chat.spoken"]
        XCTAssertEqual(spoken.label, "", "something is spoken before Listen is tapped")
        XCTAssertEqual(listen.firstMatch.label, "Listen in English")
        attachFeedScreenshot(app, name: "chat-voice-received")

        listen.firstMatch.tap()
        XCTAssertTrue(
            waitUntilLabel(spoken, is: Self.seededTranslation), "the speaker was asked to say \"\(spoken.label)\"")
        XCTAssertTrue(waitUntilLabel(listen.firstMatch, is: "Stop"), app.debugDescription)
        // The speaker does not finish on its own: it is still saying the translation when Stop is tapped.
        XCTAssertEqual(spoken.label, Self.seededTranslation)
        listen.firstMatch.tap()
        XCTAssertTrue(waitUntilLabel(spoken, is: ""), "the speaker still says \"\(spoken.label)\"")
        XCTAssertTrue(waitUntilLabel(listen.firstMatch, is: "Listen in English"), app.debugDescription)
    }

    /// An iPhone with no voice for the reader's language offers no Listen: the translation is on screen, the Listen it
    /// would sit under is not (the pair of the previous test, with the one launch argument that takes the voices away).
    @MainActor
    func testNoVoiceInstalledHidesListen() throws {
        let app = launchApp(extraArguments: ["UITEST_CHAT_VOICE_SEED", "UITEST_NO_SPEECH_VOICE"])
        openFriendsConversation(app)
        let all = app.descendants(matching: .any)
        XCTAssertTrue(waitUntilCount(all.matching(identifier: "chat.voice.bubble"), is: 2), app.debugDescription)
        let translation = chatMessage(app, Self.seededTranslation)
        XCTAssertTrue(translation.waitForExistence(timeout: 15), "no translation: \(app.debugDescription)")
        XCTAssertFalse(all["chat.listen"].waitForExistence(timeout: 2), "Listen is offered: \(app.debugDescription)")
    }

    /// Russian needs a speech pack this iPhone does not have: the card says so and offers Download, Send still sends the
    /// recording without words, and Download writes the next one down in Russian. The language chosen on the first card
    /// is the second card's own.
    @MainActor
    func testTheCardOffersTheSpeechPackWhenRussianNeedsIt() throws {
        let app = launchApp(extraArguments: ["UITEST_VOICE_PACK_MISSING"])
        openFriendsConversation(app)
        let all = app.descendants(matching: .any)
        let bubbles = all.matching(identifier: "chat.voice.bubble")
        let delivered = NSPredicate(format: "label == %@", "Voice message")

        let first = recordIntoTheCard(app)
        chooseSpokenLanguage("Russian", in: app)
        let download = app.buttons["chat.voice.download"]
        XCTAssertTrue(download.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(download.label, "Download")
        XCTAssertTrue(download.isEnabled, app.debugDescription)
        XCTAssertEqual(
            cardWords(app).label, "To write down Russian, this iPhone needs a speech pack from Apple.")
        let send = app.buttons["chat.voice.send"]
        XCTAssertTrue(send.isEnabled, app.debugDescription)
        send.tap()
        XCTAssertTrue(bubbles.matching(delivered).firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilGone(first), app.debugDescription)
        XCTAssertTrue(waitUntilCount(bubbles, is: 1), app.debugDescription)
        XCTAssertFalse(all["chat.unsent"].exists, app.debugDescription)
        XCTAssertFalse(chatMessage(app, Self.cannedRussian).exists, "words went with a recording that had none")

        recordIntoTheCard(app)
        XCTAssertEqual(app.buttons["chat.voice.language"].value as? String, "Russian", "the language is not kept")
        XCTAssertTrue(download.waitForExistence(timeout: 10), app.debugDescription)
        download.tap()
        XCTAssertTrue(
            waitUntilLabel(cardWords(app), is: Self.cannedRussian),
            "the card reads \"\(cardWords(app).label)\": \(app.debugDescription)")
        XCTAssertTrue(waitUntilGone(download), "Download stays after the pack is installed: \(app.debugDescription)")
        app.buttons["chat.voice.send"].tap()
        XCTAssertTrue(waitUntilCount(bubbles, is: 2), app.debugDescription)
        let text = chatMessage(app, Self.cannedRussian)
        XCTAssertTrue(text.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(text.value as? String, "You")
    }

    /// When writing the recording down fails the card says so and offers Try again, and Send still sends the recording
    /// with no words: a voice bubble and no text bubble of the viewer's.
    @MainActor
    func testTheCardSaysItFailedAndSendStillWorks() throws {
        let app = launchApp(extraArguments: ["UITEST_VOICE_TRANSCRIBE_FAILS"])
        openFriendsConversation(app)
        let all = app.descendants(matching: .any)
        let bubbles = all.matching(identifier: "chat.voice.bubble")
        let ownMessages = all.matching(identifier: "chat.message").matching(NSPredicate(format: "value == %@", "You"))
        let ownBefore = ownMessages.count

        let card = recordIntoTheCard(app)
        chooseSpokenLanguage("Thai", in: app)
        XCTAssertTrue(
            waitUntilLabel(cardWords(app), is: "Couldn't write this down."),
            "the card reads \"\(cardWords(app).label)\": \(app.debugDescription)")
        let tryAgain = app.buttons["chat.voice.tryAgain"]
        XCTAssertTrue(tryAgain.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(tryAgain.label, "Try again")
        XCTAssertTrue(tryAgain.isEnabled, app.debugDescription)
        attachFeedScreenshot(app, name: "chat-voice-failed")

        let send = app.buttons["chat.voice.send"]
        XCTAssertTrue(send.isEnabled, app.debugDescription)
        send.tap()
        let delivered = bubbles.matching(NSPredicate(format: "label == %@", "Voice message")).firstMatch
        XCTAssertTrue(delivered.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(waitUntilGone(card), app.debugDescription)
        XCTAssertTrue(waitUntilCount(bubbles, is: 1), app.debugDescription)
        XCTAssertFalse(all["chat.unsent"].exists, app.debugDescription)
        XCTAssertEqual(ownMessages.count, ownBefore, "a text came with a recording that had none")
    }

    /// R66: neither the playback nor the listen model refuses to start while a recording runs, so the disabled state of
    /// Play and Listen is the only guard. They are off while the bar is up and on again once the recording is cancelled.
    @MainActor
    func testPlayAndListenAreOffWhileRecording() throws {
        let app = launchApp(extraArguments: ["UITEST_CHAT_VOICE_SEED"])
        openFriendsConversation(app)
        let all = app.descendants(matching: .any)
        let plays = all.matching(identifier: "chat.voice.play")
        let listen = all["chat.listen"]
        XCTAssertTrue(waitUntilCount(plays, is: 2), app.debugDescription)
        XCTAssertTrue(listen.waitForExistence(timeout: 15), app.debugDescription)
        let thaiPlay = plays.matching(NSPredicate(format: "value == %@", "12 seconds")).firstMatch
        let audioOnlyPlay = plays.matching(NSPredicate(format: "value == %@", "5 seconds")).firstMatch
        let controls = [
            ("Play of the Thai message", thaiPlay), ("Play of the audio-only message", audioOnlyPlay),
            ("Listen", listen),
        ]
        for (name, control) in controls {
            XCTAssertTrue(control.isEnabled, "\(name) is off before a recording starts: \(app.debugDescription)")
        }

        app.buttons["chat.voice.record"].tap()
        XCTAssertTrue(app.buttons["chat.voice.stop"].waitForExistence(timeout: 10), app.debugDescription)
        for (name, control) in controls {
            XCTAssertTrue(waitUntilDisabled(control), "\(name) is on while a recording runs: \(app.debugDescription)")
        }

        app.buttons["chat.voice.cancel"].tap()
        XCTAssertTrue(waitUntilGone(app.buttons["chat.voice.stop"]), app.debugDescription)
        for (name, control) in controls {
            XCTAssertTrue(waitUntilEnabled(control), "\(name) stays off after the recording: \(app.debugDescription)")
        }
    }

    /// The Profile tab, then the envelope at the leading side of its navigation bar: the inbox.
    @MainActor
    private func openChatInbox(_ app: XCUIApplication) {
        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 15), app.debugDescription)
        profileTab.tap()
        let envelope = app.buttons["chat.inboxButton"]
        XCTAssertTrue(envelope.waitForExistence(timeout: 15), app.debugDescription)
        envelope.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["chat.inbox"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// `handle`'s inbox row previews `text` as its last message, with nothing marked as not sent.
    @MainActor
    private func assertInboxRow(
        _ app: XCUIApplication, handle: String, showsDelivered text: String, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            app.descendants(matching: .any)["chat.inbox"].waitForExistence(timeout: 10), app.debugDescription,
            file: file, line: line)
        let row = chatInboxRow(app, handle: handle)
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription, file: file, line: line)
        XCTAssertTrue(
            row.label.contains(text), "the inbox row reads \"\(row.label)\": \(app.debugDescription)", file: file,
            line: line)
        XCTAssertFalse(row.label.contains("Not sent"), "the inbox row reads \"\(row.label)\"", file: file, line: line)
    }

    /// The inbox row of `handle`: its label starts with the handle, then the preview.
    @MainActor
    private func chatInboxRow(_ app: XCUIApplication, handle: String) -> XCUIElement {
        app.buttons.matching(identifier: "chat.inbox.row")
            .matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", handle, "\(handle), "))
            .firstMatch
    }

    /// Opens `handle`'s conversation from the inbox and waits for its messages.
    @MainActor
    private func openConversation(_ app: XCUIApplication, handle: String) {
        let row = chatInboxRow(app, handle: handle)
        XCTAssertTrue(row.waitForExistence(timeout: 10), app.debugDescription)
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["chat.conversation"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "chat.message").firstMatch.waitForExistence(
                timeout: 10), app.debugDescription)
    }

    /// Every message bubble that reads `text`.
    @MainActor
    private func chatMessages(_ app: XCUIApplication, _ text: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "chat.message")
            .matching(NSPredicate(format: "label == %@", text))
    }

    @MainActor
    private func chatMessage(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        chatMessages(app, text).firstMatch
    }

    /// Types `text` in the composer and taps Send.
    @MainActor
    private func sendChatMessage(_ app: XCUIApplication, _ text: String) {
        let composer = app.descendants(matching: .any)["chat.composer"].firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10), app.debugDescription)
        composer.tap()
        composer.typeText(text)
        let send = app.buttons["chat.send"]
        XCTAssertTrue(waitUntilEnabled(send), app.debugDescription)
        send.tap()
    }

    /// Opens the reading-language menu and picks `language` by its English name.
    @MainActor
    private func chooseReadingLanguage(_ app: XCUIApplication, _ language: String) {
        app.buttons["chat.readingLanguage"].tap()
        let item = app.buttons[language].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        item.tap()
    }

    @MainActor
    private func waitUntilCount(_ query: XCUIElementQuery, is count: Int, timeout: TimeInterval = 10) -> Bool {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == %d", count), object: query)
        return XCTWaiter().wait(for: [matches], timeout: timeout) == .completed
    }

    /// A tab with no badge has no value.
    @MainActor
    private func waitUntilNoValue(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let none = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == nil OR value == ''"), object: element)
        return XCTWaiter().wait(for: [none], timeout: timeout) == .completed
    }

    /// Lets time pass with nothing to wait for, so something that would happen later has the chance to.
    @MainActor
    private func pause(_ seconds: TimeInterval) {
        _ = XCTWaiter().wait(for: [XCTestExpectation(description: "pause")], timeout: seconds)
    }

    // MARK: Voice helpers

    /// `@friend`'s conversation, from the Profile tab's inbox.
    @MainActor
    private func openFriendsConversation(_ app: XCUIApplication) {
        openChatInbox(app)
        openConversation(app, handle: "@friend")
    }

    /// Records (the recorder double answers with three silent seconds) and stops: the review card takes the composer's
    /// place. Returns the card, looked up by identifier because it is a scroll view at the largest text sizes.
    @MainActor
    @discardableResult
    private func recordIntoTheCard(_ app: XCUIApplication) -> XCUIElement {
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

    /// Picks the language the sender spoke from the card's chip, by its English name.
    @MainActor
    private func chooseSpokenLanguage(_ name: String, in app: XCUIApplication) {
        let chip = app.buttons["chat.voice.language"]
        XCTAssertTrue(chip.waitForExistence(timeout: 10), app.debugDescription)
        chip.tap()
        let item = app.buttons[name].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), app.debugDescription)
        item.tap()
    }

    /// What the card's text area says: the words written down from the recording, or the note of its state. A transcript
    /// is drawn twice at an ordinary text size (the second copy sizes its box), so the first match is the one to read.
    @MainActor
    private func cardWords(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["chat.voice.text"].firstMatch
    }

    /// Records, writes the recording down in `language` (the words are what the transcriber double answers for it) and
    /// sends it, with the words. The card's chip is chosen first because the reading language, English, is not one a
    /// recording is written down in.
    @MainActor
    private func sendARecording(_ app: XCUIApplication, in language: String, writtenAs words: String) {
        recordIntoTheCard(app)
        chooseSpokenLanguage(language, in: app)
        XCTAssertTrue(waitUntilLabel(cardWords(app), is: words), "the card reads \"\(cardWords(app).label)\"")
        let send = app.buttons["chat.voice.send"]
        XCTAssertTrue(send.isEnabled, app.debugDescription)
        send.tap()
    }

    /// Starts the replay on `play` and pauses it: a paused replay stays under way until it is resumed or stopped, where
    /// three silent seconds end by themselves. A tap that comes after the end starts the replay again and not pauses it,
    /// so the sequence is tried again from the state it reached, at most three times. False when it was never held.
    @MainActor
    private func holdReplayPaused(_ play: XCUIElement, length: String) -> Bool {
        for _ in 0..<3 {
            play.tap()
            guard waitUntilValue(play, is: "\(length), Playing", timeout: 5) else { continue }
            play.tap()
            if waitUntilValue(play, is: "\(length), Paused", timeout: 5) { return true }
            // The pause came late and started it again: let it end before the next try.
            _ = waitUntilValue(play, is: length, timeout: 10)
        }
        return false
    }

    // MARK: - Blocked accounts

    /// Settings builds its rows as they come into view, and the Account section is its last: swipes up until `row` can
    /// be tapped. Nil when the end of the list was reached without it.
    @MainActor
    private func revealSettingsRow(_ app: XCUIApplication, _ row: XCUIElement) -> XCUIElement? {
        for _ in 0..<5 {
            if row.exists, row.isHittable { return row }
            app.swipeUp()
        }
        return row.exists && row.isHittable ? row : nil
    }

    /// Opens Settings › Account › Blocked accounts. The viewer of a default `UITEST` launch is signed in.
    @MainActor
    private func openBlockedAccounts(_ app: XCUIApplication) throws {
        openSettings(app)
        let link = app.descendants(matching: .any)["settings.blockedAccounts"]
        let row = try XCTUnwrap(revealSettingsRow(app, link), app.debugDescription)
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["blockedAccounts.root"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// A block made from the rail is listed in Settings › Account › Blocked accounts; Unblock takes the account off the
    /// list, which then says nobody is blocked.
    @MainActor
    func testBlockedAccountsListsWhoWasBlockedAndUnblockingEmptiesIt() throws {
        let app = launchApp(extraArguments: ["UITEST_SHOW_MORE"])
        chooseFromMore(app, identifier: "moderation.block", label: "Block @traveler")
        confirmBlock(app, handle: "@traveler")
        let banner = moderationBanner(app)
        XCTAssertTrue(banner.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(banner.label, "Blocked @traveler. You can undo this in Settings.")

        try openBlockedAccounts(app)
        let rows = app.descendants(matching: .any).matching(identifier: "blockedAccounts.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(rows.count, 1, app.debugDescription)
        XCTAssertTrue(rows.firstMatch.staticTexts["@traveler"].exists, app.debugDescription)
        XCTAssertFalse(app.descendants(matching: .any)["blockedAccounts.empty"].exists)
        attachFeedScreenshot(app, name: "blocked-accounts")

        let unblock = app.buttons["blockedAccounts.unblock"]
        XCTAssertTrue(waitUntilHittable(unblock), app.debugDescription)
        unblock.tap()

        let empty = app.descendants(matching: .any)["blockedAccounts.empty"]
        XCTAssertTrue(empty.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(empty.label, "You haven't blocked anyone.")
        XCTAssertTrue(waitUntilGone(rows.firstMatch), "the row is still listed: \(app.debugDescription)")
        attachFeedScreenshot(app, name: "blocked-accounts-empty")
    }

    /// A guest has no account to block from: Settings has no Blocked accounts row.
    @MainActor
    func testAGuestHasNoBlockedAccountsRow() throws {
        let guest = launchApp(extraArguments: ["UITEST_GUEST"])
        openSettings(guest)
        XCTAssertTrue(guest.descendants(matching: .any)["settings.root"].waitForExistence(timeout: 15))
        // To the end of the list, so a row that is only not built yet cannot pass for one that is not there.
        for _ in 0..<3 { guest.swipeUp() }
        XCTAssertFalse(guest.descendants(matching: .any)["settings.blockedAccounts"].exists, guest.debugDescription)
    }

    /// Settings does not take the screen back when the viewer signs out from another tab, so the screen closes itself:
    /// the next viewer to open Settings finds Settings, not the list of the one before, whose Unblock buttons would
    /// send under their session. That next viewer signs in again and opens the screen for the first time: it loads, as
    /// a screen built for a viewer who is already gone would not (it asks for nothing and waits for ever).
    @MainActor
    func testSigningOutClosesTheBlockedAccountsScreen() throws {
        let app = launchApp(extraArguments: ["UITEST_SHOW_MORE"])
        chooseFromMore(app, identifier: "moderation.block", label: "Block @traveler")
        confirmBlock(app, handle: "@traveler")
        XCTAssertTrue(moderationBanner(app).waitForExistence(timeout: 10), app.debugDescription)
        try openBlockedAccounts(app)
        let rows = app.descendants(matching: .any).matching(identifier: "blockedAccounts.row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15), app.debugDescription)

        app.tabBars.buttons["Profile"].tap()
        let signOut = app.buttons["profile.signOut"]
        XCTAssertTrue(signOut.waitForExistence(timeout: 15), app.debugDescription)
        signOut.tap()
        XCTAssertTrue(app.buttons["auth.openSignIn"].waitForExistence(timeout: 15), app.debugDescription)

        openSettings(app)
        XCTAssertTrue(
            app.descendants(matching: .any)["settings.root"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(
            waitUntilGone(app.descendants(matching: .any)["blockedAccounts.root"]),
            "the screen of the viewer who signed out is still open: \(app.debugDescription)")

        // The next viewer signs in and opens it for the first time. The UI-test world keeps one list of blocks for the
        // whole run, so the account the first viewer blocked is there to be read.
        app.tabBars.buttons["Profile"].tap()
        let open = app.buttons["auth.openSignIn"]
        XCTAssertTrue(open.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(waitUntilHittable(open), app.debugDescription)
        open.tap()
        let complete = app.buttons["auth.completeUITestSignIn"]
        XCTAssertTrue(complete.waitForExistence(timeout: 10), app.debugDescription)
        complete.tap()
        XCTAssertTrue(waitUntilGone(app.buttons["auth.closeSignIn"]), app.debugDescription)

        try openBlockedAccounts(app)
        // The rows and the footer are drawn only once the list has loaded, and a spinner until then: the root alone
        // proves nothing, since the list is there from the start.
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(rows.firstMatch.staticTexts["@traveler"].exists, app.debugDescription)
        let footerText = NSPredicate(format: "label BEGINSWITH %@", "People you block")
        let footer = app.descendants(matching: .any).matching(footerText).firstMatch
        XCTAssertTrue(footer.waitForExistence(timeout: 5), app.debugDescription)
    }

    // MARK: - Delete Account

    /// The Delete Account row, scrolled into view (see `revealSettingsRow`).
    @MainActor
    private func revealDeleteAccountRow(_ app: XCUIApplication) -> XCUIElement? {
        revealSettingsRow(app, app.buttons["settings.deleteAccount"])
    }

    /// Opens the deletion sheet from Settings. The viewer of a default `UITEST` launch is signed in.
    @MainActor
    private func openDeleteAccountSheet(_ app: XCUIApplication) throws {
        openSettings(app)
        let row = try XCTUnwrap(revealDeleteAccountRow(app), app.debugDescription)
        row.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["deleteAccount.sheet"].waitForExistence(timeout: 10), app.debugDescription)
    }

    /// The Account section is for a viewer who has an account to delete: a guest's Settings has no such row.
    @MainActor
    func testDeleteAccountRowShowsOnlyWhenSignedIn() throws {
        let app = launchApp()
        openSettings(app)
        XCTAssertNotNil(revealDeleteAccountRow(app), "a signed-in viewer sees the row: \(app.debugDescription)")
        app.terminate()

        let guest = launchApp(extraArguments: ["UITEST_GUEST"])
        openSettings(guest)
        XCTAssertTrue(guest.descendants(matching: .any)["settings.root"].waitForExistence(timeout: 15))
        // To the end of the list, so a row that is only not built yet cannot pass for one that is not there.
        for _ in 0..<3 { guest.swipeUp() }
        XCTAssertFalse(guest.buttons["settings.deleteAccount"].exists, guest.debugDescription)
    }

    @MainActor
    func testDeleteAccountSheetOpensAndCancelClosesIt() throws {
        let app = launchApp()
        try openDeleteAccountSheet(app)
        attachFeedScreenshot(app, name: "delete-account-sheet")

        let cancel = app.buttons["deleteAccount.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.tap()

        XCTAssertTrue(waitUntilGone(app.descendants(matching: .any)["deleteAccount.sheet"]), app.debugDescription)
        XCTAssertTrue(app.descendants(matching: .any)["settings.root"].exists, "Settings is still there")
    }

    /// Apple's sheet cannot be driven by a test, so a Debug build in UI-test mode has a plain button in its place (same
    /// identifier). The deletion takes a moment, so the progress is on screen, and the viewer ends signed out.
    @MainActor
    func testConfirmingTheDeletionSignsTheViewerOutAndShowsTheConfirmation() throws {
        let app = launchApp()
        try openDeleteAccountSheet(app)
        let confirm = app.buttons["deleteAccount.appleButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription)
        confirm.tap()

        let done = app.buttons["deleteAccount.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Your account was deleted"].exists, app.debugDescription)
        attachFeedScreenshot(app, name: "delete-account-deleted")
        done.tap()
        XCTAssertTrue(waitUntilGone(app.descendants(matching: .any)["deleteAccount.sheet"]), app.debugDescription)

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 10), app.debugDescription)
        profileTab.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["profile.signInRequired"].waitForExistence(timeout: 15),
            "the viewer is signed out: \(app.debugDescription)")
        XCTAssertFalse(app.descendants(matching: .any)["profile.root"].exists)
    }

    /// `UITEST_ACCOUNT_DELETION_FAILS`: the deletion answers that it could not finish. The sheet says so, offers the
    /// button again, and the viewer is still signed in.
    @MainActor
    func testAFailedDeletionShowsTheMessageAndKeepsTheSession() throws {
        let app = launchApp(extraArguments: ["UITEST_ACCOUNT_DELETION_FAILS"])
        try openDeleteAccountSheet(app)
        let confirm = app.buttons["deleteAccount.appleButton"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), app.debugDescription)
        confirm.tap()

        let message = app.staticTexts["deleteAccount.error"]
        XCTAssertTrue(message.waitForExistence(timeout: 15), app.debugDescription)
        XCTAssertEqual(message.label, "We couldn't finish deleting your account. Please try again.")
        XCTAssertTrue(app.buttons["deleteAccount.appleButton"].exists, "the viewer can try again")
        attachFeedScreenshot(app, name: "delete-account-failed")

        app.buttons["deleteAccount.cancel"].tap()
        XCTAssertTrue(waitUntilGone(app.descendants(matching: .any)["deleteAccount.sheet"]), app.debugDescription)

        let profileTab = app.tabBars.buttons["Profile"]
        XCTAssertTrue(profileTab.waitForExistence(timeout: 10), app.debugDescription)
        profileTab.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["profile.root"].waitForExistence(timeout: 15),
            "the viewer is still signed in: \(app.debugDescription)")
        XCTAssertFalse(app.descendants(matching: .any)["profile.signInRequired"].exists)
    }

    /// Settings is a tab of its own, or under More when the tab bar has no room for it (Debug builds add Log).
    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        let settingsTab = app.tabBars.buttons["Settings"]
        if settingsTab.waitForExistence(timeout: 5) {
            settingsTab.tap()
            return
        }
        app.tabBars.buttons["More"].tap()
        let row = app.cells.staticTexts["Settings"].firstMatch
        if row.waitForExistence(timeout: 5) {
            row.tap()
        } else {
            // More keeps the last screen it showed: Settings is open already.
            XCTAssertTrue(
                app.descendants(matching: .any)["settings.root"].waitForExistence(timeout: 5), app.debugDescription)
        }
    }

    /// A point on the clip itself: above the middle, clear of the card a clip that cannot play shows, the caption and
    /// the rail.
    @MainActor
    private func clipArea(_ app: XCUIApplication) -> XCUICoordinate {
        app.otherElements["feed.root"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
    }

    @MainActor
    private func commentRow(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        commentRow(app, containingAnyOf: [text])
    }

    /// A comment row whose label holds any of `texts`. A comment in another language reads in the viewer's own language
    /// on an iPhone that has the language pair installed, and in its own words anywhere else (a Simulator cannot
    /// translate), so a test that posts one has to look for both.
    @MainActor
    private func commentRow(_ app: XCUIApplication, containingAnyOf texts: [String]) -> XCUIElement {
        let any = NSCompoundPredicate(
            orPredicateWithSubpredicates: texts.map { NSPredicate(format: "label CONTAINS %@", $0) })
        return app.descendants(matching: .any)
            .matching(identifier: "comments.row")
            .matching(any)
            .firstMatch
    }

    /// Drags the comments sheet down by its title bar, hard and fast enough to dismiss it, as a thumb would. The
    /// feed's own button is captioned "Comments" too, so the title is looked up inside the sheet's bar; and an
    /// element's own `swipeDown` travels only as far as the element is tall, which for a title is not far.
    @MainActor
    private func dragCommentsSheetDown(_ app: XCUIApplication) {
        let title = app.navigationBars["Comments"].staticTexts["Comments"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), app.debugDescription)
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// Drags the comments sheet down until it closes, twice at most: a sheet open to its large size first settles at the
    /// medium one. True when the sheet is gone.
    @MainActor
    private func swipeCommentsSheetAway(_ app: XCUIApplication, root: XCUIElement) -> Bool {
        for _ in 0..<2 {
            dragCommentsSheetDown(app)
            if waitUntilGone(root, timeout: 3) { return true }
        }
        return false
    }

    /// The Delete action a swiped comment row offers, whether it is found by identifier or by its label.
    @MainActor
    private func deleteAction(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", "comments.delete", "Delete"))
            .firstMatch
    }

    @MainActor
    private func waitUntilGone(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    @MainActor
    private func waitUntilLabel(_ element: XCUIElement, is label: String, timeout: TimeInterval = 10) -> Bool {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element)
        return XCTWaiter().wait(for: [matches], timeout: timeout) == .completed
    }

    @MainActor
    private func waitUntilValue(_ element: XCUIElement, is value: String, timeout: TimeInterval = 10) -> Bool {
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter().wait(for: [matches], timeout: timeout) == .completed
    }

    @MainActor
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    @MainActor
    private func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: element)
        return XCTWaiter().wait(for: [enabled], timeout: timeout) == .completed
    }

    @MainActor
    private func waitUntilDisabled(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == false"), object: element)
        return XCTWaiter().wait(for: [disabled], timeout: timeout) == .completed
    }

    @MainActor
    private func attachFeedScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launchApp(extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        // English keeps label lookups stable on devices set to another language.
        app.launchArguments = ["UITEST", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extraArguments

        var environment = app.launchEnvironment
        environment["UITEST"] = "1"
        if extraArguments.contains("UITEST_EMPTY_FEED") {
            environment["UITEST_EMPTY_FEED"] = "1"
        }
        app.launchEnvironment = environment

        app.launch()
        return app
    }

    // MARK: - A tap on a follow notification

    // A real notification cannot be delivered to a UI test, so `UITEST_PUSH_TAP=<handle>` stands in for the tap: the
    // app delegate parks the handle at launch and reads it the way it reads a real notice's payload. Under UI tests
    // nothing else of iOS's notification system runs: no question, no token request, no call to the Worker.

    /// A tapped follow notice opens the follower's profile, once. The delegate parks the tap at launch, before the main
    /// screen exists, so this is also the proof of the delegate adaptor in `MaraudersApp`, of the delegate's plain
    /// `init()` filling the app's one inbox, and that a tap that arrives early is not lost and opens its profile once.
    /// It does not prove that the tap waits for the splash: that rule is unit-tested, on `PushMainScreenState`, in
    /// `PushNotificationsViewModelTests`.
    /// `@traveler` is the account the UI-test world has a profile for.
    @MainActor
    func testATappedFollowNoticeOpensTheFollowersProfile() throws {
        let app = launchApp(extraArguments: ["UITEST_PUSH_TAP=@traveler"])

        let profile = app.descendants(matching: .any)["publicProfile.root"]
        XCTAssertTrue(profile.waitForExistence(timeout: 15), app.debugDescription)
        let handle = app.staticTexts["publicProfile.handle"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertEqual(handle.label, "@traveler")

        // The profile does not come back by itself once it is closed (the second check below tells a tap that was kept
        // from one that was taken).
        let close = app.buttons["publicProfile.close"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), app.debugDescription)
        close.tap()
        XCTAssertTrue(waitUntilGone(profile), app.debugDescription)
        XCTAssertFalse(
            profile.waitForExistence(timeout: 3), "the profile came back after it was closed: \(app.debugDescription)")

        // A change on the main screen makes the app look for a tap again, and it finds none: the delete-account sheet
        // opens and closes. (Nothing else changes once the profile is closed, so the check above cannot tell a tap
        // that was kept from one that was taken.)
        try openDeleteAccountSheet(app)
        let cancel = app.buttons["deleteAccount.cancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), app.debugDescription)
        cancel.tap()
        XCTAssertTrue(waitUntilGone(app.descendants(matching: .any)["deleteAccount.sheet"]), app.debugDescription)
        XCTAssertFalse(
            profile.waitForExistence(timeout: 3), "the profile came back when a sheet closed: \(app.debugDescription)")
    }

    /// A tap whose handle is not a handle opens nothing. The delegate reads the stand-in the way it reads a real
    /// notice's payload, and `javascript:alert(1)` is no handle (a colon and parentheses are in no handle), so nothing
    /// is parked and the app stays on the feed. A system dialog would keep the app inactive and the wait below would pass
    /// for that reason alone, so the test looks for one after the wait.
    @MainActor
    func testAHostileTapOpensNothing() throws {
        let app = launchApp(extraArguments: ["UITEST_PUSH_TAP=javascript:alert(1)"])

        XCTAssertTrue(app.otherElements["feed.root"].waitForExistence(timeout: 15), app.debugDescription)
        // A tap that is taken opens its profile within a moment of the main screen showing.
        XCTAssertFalse(
            app.descendants(matching: .any)["publicProfile.root"].waitForExistence(timeout: 5),
            "a hostile tap opened a profile: \(app.debugDescription)")
        assertNoSystemDialog("a system dialog is up, so the wait above proved nothing about the tap")
    }

    /// The system's notification question never shows under UI tests: it would stop every test behind it. A system
    /// dialog is SpringBoard's, not the app's, so it is looked for there, once the main screen has been up long enough
    /// for the question to be asked (it is asked when the main screen is ready and someone is signed in). Any system
    /// alert fails it, the app's or not: a dialog that an earlier launch without `UITEST` left on the simulator does,
    /// and keeps the app inactive too.
    @MainActor
    func testNoNotificationDialogShowsUnderUITests() throws {
        let app = launchApp()
        XCTAssertTrue(app.otherElements["feed.root"].waitForExistence(timeout: 15), app.debugDescription)

        pause(4)
        assertNoSystemDialog(
            "a system dialog is up: answer it on the simulator; a launch without UITEST, such as the hosted unit tests, "
                + "can leave the notification question")
    }

    /// Fails when a system dialog is up. A system dialog is SpringBoard's, not the app's, so it is looked for there.
    @MainActor
    private func assertNoSystemDialog(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertEqual(
            springboard.alerts.count, 0, "\(message): \(springboard.alerts.debugDescription)", file: file, line: line)
    }
}
