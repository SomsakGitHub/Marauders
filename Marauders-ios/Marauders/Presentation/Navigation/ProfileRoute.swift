//
//  ProfileRoute.swift
//  Marauders
//

import SwiftUI

/// Where a push inside a profile's `NavigationStack` goes: a follower or following list, another account's profile, a
/// conversation with another account, or the inbox.
enum ProfileRoute: Hashable {
    case followList(handle: String, kind: FollowListKind)
    case profile(handle: String)
    case chat(handle: String)
    case chatInbox

    /// `path` with the conversation with `handle` on top. A conversation the path already holds for that person (the
    /// viewer left it open and came back another way) is gone back to instead of pushed again: two screens of one
    /// conversation would take each other's delivered messages away (the outbox hears one screen per handle).
    static func path(_ path: [ProfileRoute], openingChatWith handle: String) -> [ProfileRoute] {
        let key = UserHandle.normalized(handle)
        let open = path.firstIndex { route in
            guard case .chat(let other) = route else { return false }
            return UserHandle.normalized(other) == key
        }
        guard let open else { return path + [.chat(handle: handle)] }
        return Array(path[...open])
    }
}

/// What the chat screens a profile stack pushes need: their view models, built by the composition root, and the
/// translations, reading language and voice services every chat screen shares.
struct ChatNavigation {
    let makeConversationViewModel: (String) -> ChatConversationViewModel
    let makeInboxViewModel: () -> ChatInboxViewModel
    let translation: ChatTranslationModel
    let reading: ChatReadingLanguageStore
    let voice: ChatVoiceServices
}

/// What the screens that push profiles and lists need. `ContentView` builds it once and hands it down, so the Profile
/// tab and the profile sheet push the same screens against the same follows and the same session.
struct ProfileNavigation {
    let authViewModel: AuthViewModel
    let followsViewModel: UserFollowsViewModel
    let makePublicProfileViewModel: (String) -> PublicProfileViewModel
    let makeFollowListViewModel: (String, FollowListKind) -> FollowListViewModel
    let chat: ChatNavigation
}

/// The screen a `ProfileRoute` opens. Every profile stack registers it with `navigationDestination(for:)`, so a push
/// from any depth resolves.
struct ProfileRouteDestination: View {
    let route: ProfileRoute
    let navigation: ProfileNavigation

    var body: some View {
        switch route {
        case .profile(let handle):
            PublicProfileDestination(handle: handle, navigation: navigation)
        case .followList(let handle, let kind):
            FollowListView(handle: handle, kind: kind, navigation: navigation)
        case .chat(let handle):
            ChatConversationDestination(handle: handle, navigation: navigation)
        case .chatInbox:
            ChatInboxDestination(navigation: navigation)
        }
    }
}

/// A profile pushed from a list. A destination closure runs again whenever the stack's content does, so the view model
/// is kept in `@State` here: a new one would load nothing and lose what the viewer was looking at.
private struct PublicProfileDestination: View {
    @State private var viewModel: PublicProfileViewModel
    private let authViewModel: AuthViewModel

    init(handle: String, navigation: ProfileNavigation) {
        _viewModel = State(initialValue: navigation.makePublicProfileViewModel(handle))
        authViewModel = navigation.authViewModel
    }

    var body: some View {
        PublicProfileScreen(viewModel: viewModel, authViewModel: authViewModel)
    }
}

/// A conversation, kept in `@State` for the same reason.
private struct ChatConversationDestination: View {
    @State private var viewModel: ChatConversationViewModel
    private let navigation: ProfileNavigation

    init(handle: String, navigation: ProfileNavigation) {
        _viewModel = State(initialValue: navigation.chat.makeConversationViewModel(handle))
        self.navigation = navigation
    }

    var body: some View {
        ChatConversationView(
            viewModel: viewModel,
            translation: navigation.chat.translation,
            reading: navigation.chat.reading,
            voice: navigation.chat.voice,
            authViewModel: navigation.authViewModel
        )
    }
}

/// The inbox, kept in `@State` for the same reason.
private struct ChatInboxDestination: View {
    @State private var viewModel: ChatInboxViewModel
    private let navigation: ProfileNavigation

    init(navigation: ProfileNavigation) {
        _viewModel = State(initialValue: navigation.chat.makeInboxViewModel())
        self.navigation = navigation
    }

    var body: some View {
        ChatInboxView(viewModel: viewModel, translation: navigation.chat.translation, reading: navigation.chat.reading)
    }
}
