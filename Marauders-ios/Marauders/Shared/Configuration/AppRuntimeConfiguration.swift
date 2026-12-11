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

    /// Whether the feed shows the clip's caption (bottom left, with its "more" button). It is hidden for now: the feed
    /// draws no caption, and the rail keeps the right edge, as it does for a clip that has none. Nothing is removed (the
    /// overlay and the caption the Worker stores stay; the full-screen player has a switch of its own, below). A UI
    /// test that covers the caption launches with `UITEST_SHOW_CAPTION`; one that does not sees what the shipped app
    /// shows. To bring the caption back, return `true`.
    static var showsCaption: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_SHOW_CAPTION")
    }

    /// Whether the full-screen player (the map's pins and a profile's grid open it) shows the clip's caption in its
    /// bottom bar. It is hidden for now: the bar goes from the dubbing status straight to the distance and its buttons.
    /// Nothing is removed (the caption the Worker stores stays, and so do the distance, "Open in Google Maps", "Play in
    /// Feed" and the "…" menu). A UI test that covers the caption launches with `UITEST_SHOW_PLAYER_CAPTION`; one that
    /// does not sees what the shipped app shows. To bring the caption back, return `true`.
    static var showsPlayerCaption: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_SHOW_PLAYER_CAPTION")
    }

    /// Whether the upload form has the Caption field, with the Details section that holds nothing else. It is hidden
    /// for now: the form goes from the video straight to the clip's location, and an upload sends no caption. Nothing
    /// is removed (the view model's `caption`, the multipart form and the Worker's `caption` field stay). A UI test
    /// that covers the field launches with `UITEST_SHOW_UPLOAD_CAPTION`; one that does not sees what the shipped app
    /// shows. To bring the field back, return `true`.
    static var showsUploadCaption: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_SHOW_UPLOAD_CAPTION")
    }

    /// Whether the upload form starts with three photos already chosen: the UI tests' fixture photos, prepared by the
    /// real preparer, as if picked from the library (the system picker cannot be driven by a test). Only a UI test that
    /// covers the photo strip launches with `UITEST_PICKED_PHOTOS`; the shipped app never starts with photos.
    static var startsWithPickedPhotos: Bool {
        isUITesting && ProcessInfo.processInfo.arguments.contains("UITEST_PICKED_PHOTOS")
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
