//
//  AppRuntimeConfiguration.swift
//  Marauders
//

import Foundation

enum AppRuntimeConfiguration {
    /// Pass `UITEST` in `XCUIApplication.launchArguments` for deterministic UI tests (mock feed, short splash).
    static var isUITesting: Bool {
        ProcessInfo.processInfo.arguments.contains("UITEST")
    }

    /// Whether the Map tab shows clips: the video and photo pins, the country filter that narrows them and the "No clips in
    /// this area" note. They are hidden for now: the map shows only the viewer and the mutual followers who share their
    /// location. Nothing is removed (the pins, the clustering, the filter and the map's clip loading stay in the code), and
    /// UI tests still show the pins so they keep covering the player the pins open; a test that covers the hidden map
    /// launches with `UITEST_HIDE_MAP_CLIPS`. To bring the clips back, return `true`.
    static var showsMapClips: Bool {
        isUITesting && !ProcessInfo.processInfo.arguments.contains("UITEST_HIDE_MAP_CLIPS")
    }

    /// Whether the feed offers comments. They are hidden for now: outside UI tests the feed has no Comments
    /// button, so nothing opens the sheet. Nothing is removed (the sheet, the Worker's routes and the saved
    /// comments stay), and UI tests still show the button so they keep covering the feature. To bring comments
    /// back, return `true`.
    static var showsComments: Bool {
        isUITesting
    }

    /// Whether the feed's rail has the Choose audio button. It is hidden for now: the rail has no audio choice. Nothing
    /// is removed (the menu behind the button and dubbing stay; the full-screen player has a switch of its own, below).
    /// A UI test that covers the button launches with `UITEST_SHOW_CHOOSE_AUDIO`; one that does not sees what the
    /// shipped app shows. To bring the button back, return `true`.
    static var showsChooseAudio: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_SHOW_CHOOSE_AUDIO")
    }

    /// Whether the full-screen player (the map's pins and a profile's grid open it) offers the audio choice: the
    /// "Choose audio" button in its bottom bar, and the dialog that used to open by itself as the player appeared. Both
    /// are hidden for now. Nothing is removed (the dialog, dubbing and the status line stay, and a player the feed opens
    /// for a language the viewer picked there still starts that dubbing). A UI test that covers them launches with
    /// `UITEST_SHOW_PLAYER_CHOOSE_AUDIO`; one that does not sees what the shipped app shows. To bring the button and
    /// the dialog back, return `true`.
    static var showsPlayerChooseAudio: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_SHOW_PLAYER_CHOOSE_AUDIO")
    }

    /// Whether the feed's rail has the More button (report the clip, block its author). It is hidden for now: the rail
    /// has no More. Nothing is removed (the menu, the report sheet and the other places that offer Report and Block
    /// stay). A UI test that covers the button launches with `UITEST_SHOW_MORE`; one that does not sees what the
    /// shipped app shows. To bring the button back, return `true`.
    static var showsMore: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_SHOW_MORE")
    }

    /// Whether the upload form starts with three photos already chosen: the UI tests' fixture photos, prepared by the
    /// real preparer, as if picked from the library (the system picker cannot be driven by a test). Only a UI test that
    /// covers the photo strip launches with `UITEST_PICKED_PHOTOS`; the shipped app never starts with photos.
    static var startsWithPickedPhotos: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_PICKED_PHOTOS")
    }

    /// Whether the UI-test friend `@traveler` is about 50 km from the viewer, far outside the view the map opens on, instead of
    /// about 2 km. Only a UI test that covers the map framing its friends launches with `UITEST_FAR_FRIEND`.
    static var uiTestFriendIsFarAway: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_FAR_FRIEND")
    }

    /// Whether the UI-test friend `@traveler` last reported 3 hours ago instead of 5 minutes ago, so their pin is the
    /// last place they were seen and not a live position. Only a UI test that covers the pin's freshness launches with
    /// `UITEST_STALE_FRIEND`.
    static var uiTestFriendIsStale: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_STALE_FRIEND")
    }

    /// Whether the UI-test viewer is an admin, so the Map offers Everyone. Only a UI test that covers the admin view
    /// launches with `UITEST_ADMIN`.
    static var uiTestViewerIsAdmin: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_ADMIN")
    }

    /// Whether the UI-test viewer already shares their location without having agreed that admins see it, so the app asks
    /// them. Only a UI test that covers the question launches with `UITEST_ADMIN_CONSENT_NEEDED`.
    static var uiTestAdminConsentNeeded: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_ADMIN_CONSENT_NEEDED")
    }

    /// The handle a UI test taps, as if it had tapped a follow notice: the text after `UITEST_PUSH_TAP=` in a launch
    /// argument, with nothing checked about it here (the app delegate reads it the way it reads a real notice's, so a
    /// handle that is not one opens nothing). A real notice cannot be delivered to a UI test, so this stands in for it.
    /// Nil unless the run is a UI test and carries the argument.
    static var uiTestPushTapHandle: String? {
        pushTapHandle(in: ProcessInfo.processInfo.arguments, isUITesting: isUITesting)
    }

    /// `uiTestPushTapHandle` for the given launch `arguments`: the text after `UITEST_PUSH_TAP=` in the first argument
    /// that has it, and nil when none does or the run is not a UI test.
    static func pushTapHandle(in arguments: [String], isUITesting: Bool) -> String? {
        guard isUITesting else { return nil }
        let prefix = "UITEST_PUSH_TAP="
        return arguments.first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    static var uiTestUsesEmptyFeed: Bool {
        UITestFeedMode.current == .mockEmpty
    }

    /// What the force-update gate hears under `UITEST`: nothing unless a launch argument next to `UITEST` asks for an
    /// answer (the gate is otherwise off and never uses the network; docs/adr/012-force-update.md).
    static var uiTestUpdateScenario: UITestUpdateScenario {
        UITestUpdateScenario(arguments: ProcessInfo.processInfo.arguments)
    }
}
