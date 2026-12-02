//
//  AppRouter.swift
//  Marauders
//

import Foundation
import Observation

/// A public profile to present modally (from a tapped author handle).
struct PublicProfileRoute: Identifiable, Equatable {
    var id: String { handle }
    let handle: String
}

/// Presentation-level navigation state (tabs). Views bind here; coordinators mutate routes.
@MainActor
@Observable
final class AppRouter {
    var selectedTab: MainTab = .feed
    /// Non-nil while a public profile sheet is presented.
    var publicProfileRoute: PublicProfileRoute?
    /// What the Profile tab's stack has pushed.
    var profilePath: [ProfileRoute] = []

    func openPublicProfile(handle: String) {
        publicProfileRoute = PublicProfileRoute(handle: handle)
    }

    /// Opens the conversation with `handle` in the Profile tab, whichever screen asked: the profile sheet closes, the
    /// tab is selected, and the conversation is pushed on its stack, or gone back to when the stack already holds it.
    /// A conversation is not shown inside the sheet: hosting its translations there was never proven on a phone.
    func openChat(handle: String) {
        publicProfileRoute = nil
        selectedTab = .profile
        profilePath = ProfileRoute.path(profilePath, openingChatWith: handle)
    }

    func showFeed() {
        selectedTab = .feed
    }

    func showMap() {
        selectedTab = .map
    }

    func showUpload() {
        selectedTab = .upload
    }

    #if DEBUG
        func showDebugLog() {
            selectedTab = .log
        }
    #endif
}
