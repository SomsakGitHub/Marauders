//
//  ChatCompositionTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What the composition root builds for chat: the screens talk to the repository it was given, a session change empties
/// what belongs to the viewer, a block reaches the outbox and the unread count, and the profile stacks get the factories.
@MainActor
struct ChatCompositionTests {
    /// A container over the test's chat repository and defaults of its own, so a reading language it keeps never reaches
    /// the defaults the whole test run shares, and over a voice cache whose folder is never made, so a session change
    /// that empties the cache cannot reach the folder the app keeps its voice messages in. The voice services have their
    /// own tests (`ChatVoiceCompositionTests`). Its translation engine is a fake: the simulator's own cannot place a
    /// short text such as "ok", so a message the test hands it would stay as written and queue nothing.
    private func makeContainer(_ repository: StubChatRepository) -> AppDependencyContainer {
        AppDependencyContainer(
            chatRepository: repository, chatVoiceCache: .unused(), chatTranslationEngine: FakeChatTranslationEngine(),
            viewerDefaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static let english = ListeningLanguage.english

    @Test func theChatScreensTalkToTheRepositoryTheContainerWasGiven() async {
        let repository = StubChatRepository()
        let container = makeContainer(repository)

        let conversation = container.makeChatConversationViewModel(handle: "@alice")
        await conversation.reload()
        #expect(repository.fetches.map(\.handle) == ["@alice"])
        #expect(conversation.state == .loaded)

        container.chat.outbox.send("hi", to: "@alice")
        await waitUntil { repository.sends.count == 1 }
        #expect(repository.sends.map(\.handle) == ["@alice"])
        #expect(repository.sends.map(\.body) == ["hi"])
    }

    @Test func theInboxSetsTheSharedUnreadCountAndIsNewEachTime() async {
        let repository = StubChatRepository(inboxResults: [.success(ChatInbox(items: [], unreadCount: 3))])
        let container = makeContainer(repository)

        let inbox = container.makeChatInboxViewModel()
        await inbox.reload()

        #expect(repository.inboxFetchCount == 1)
        #expect(container.chat.unread.count == 3)
        // The view keeps its own in `@State`; the container never caches one.
        #expect(container.makeChatInboxViewModel() !== inbox)
    }

    @Test func readingAConversationRefreshesTheUnreadCount() async {
        let incoming = ChatMessage(body: "hello")
        let repository = StubChatRepository(
            unreadResults: [.success(0)],
            fetchResults: [.success(ChatMessagePage(items: [incoming], hasMore: false, canSend: true))])
        let container = makeContainer(repository)
        let conversation = container.makeChatConversationViewModel(handle: "@alice")
        conversation.setVisible(true)

        await conversation.reload()
        await waitUntil { repository.unreadFetchCount == 1 }

        #expect(repository.reads.map(\.messageID) == [incoming.id])
        #expect(repository.unreadFetchCount == 1)
    }

    @Test func aSessionChangeEmptiesWhatBelongsToTheViewer() async throws {
        let repository = StubChatRepository(
            unreadResults: [.success(4)], sendResults: [.failure(ChatError.serverError(503))])
        let container = makeContainer(repository)
        let chat = container.chat
        chat.reading.choose(.thai)

        chat.outbox.send("not sent", to: "@alice")
        await waitUntil { !chat.outbox.unsentItems.isEmpty }
        chat.outbox.setDraft("half typed", for: "@bob")
        await chat.unread.refresh()
        let message = ChatMessage(body: "ok")
        await chat.translation.prepare([message], from: "@carol", reading: Self.english, allowsHosting: true)
        let request = try #require(chat.translation.hostedRequest)
        await chat.translation.completeHosted(
            request, outcomes: [ChatTranslationOutcome(id: message.id, text: "okay", sourceCode: "nl")])
        try #require(chat.outbox.items(for: "@alice").count == 1)
        try #require(chat.outbox.draft(for: "@bob") == "half typed")
        try #require(chat.unread.count == 4)
        try #require(
            chat.translation.result(for: message, from: "@carol", reading: Self.english)
                == .translated(text: "okay", fromCode: "nl"))

        chat.resetForSessionChange()

        #expect(chat.outbox.items(for: "@alice").isEmpty)
        #expect(chat.outbox.draft(for: "@bob") == "")
        #expect(chat.unread.count == 0)
        #expect(chat.translation.result(for: message, from: "@carol", reading: Self.english) == .asWritten)
        #expect(chat.translation.hostedRequest == nil)
        // The reading language is the iPhone's, not the session's.
        #expect(chat.reading.language == .thai)
    }

    /// SwiftUI runs `ContentView`'s session handler from inside the next write to an observed model, which can be the
    /// outbox's own write of an item's state: the reset must happen in a task of its own, never inline.
    @Test func aSessionRestartResetsInATaskOfItsOwnThenRefreshesTheUnreadCountOnSignIn() async {
        let repository = StubChatRepository(
            unreadResults: [.success(2)], sendResults: [.failure(ChatError.serverError(503))])
        let container = makeContainer(repository)
        let chat = container.chat
        chat.outbox.send("not sent", to: "@alice")
        await waitUntil { !chat.outbox.unsentItems.isEmpty }

        let restart = chat.restartForSessionChange(signedIn: true)

        // Nothing changed inside the caller's statement.
        #expect(chat.outbox.items(for: "@alice").count == 1)
        #expect(repository.unreadFetchCount == 0)
        await restart.value
        #expect(chat.outbox.items(for: "@alice").isEmpty)
        #expect(repository.unreadFetchCount == 1)
        #expect(chat.unread.count == 2)
    }

    @Test func aSessionRestartOnSignOutResetsAndAsksNothing() async {
        let repository = StubChatRepository(sendResults: [.failure(ChatError.serverError(503))])
        let container = makeContainer(repository)
        let chat = container.chat
        chat.outbox.send("not sent", to: "@alice")
        await waitUntil { !chat.outbox.unsentItems.isEmpty }

        let restart = chat.restartForSessionChange(signedIn: false)
        #expect(chat.outbox.items(for: "@alice").count == 1)
        await restart.value

        #expect(chat.outbox.items(for: "@alice").isEmpty)
        #expect(repository.unreadFetchCount == 0)
    }

    @Test func blockingAPersonDropsTheirUnsentMessagesAndRefreshesTheUnreadCount() async {
        let repository = StubChatRepository(sendResults: [.failure(ChatError.serverError(503))])
        let container = makeContainer(repository)
        container.chat.outbox.send("not sent", to: "@alice")
        container.chat.outbox.send("not sent either", to: "@bob")
        await waitUntil { container.chat.outbox.unsentItems.count == 2 }
        let unreadFetches = repository.unreadFetchCount

        container.moderationViewModel.apply(ModerationOutcome(effects: [.account("@alice")], banner: "Blocked"))
        await waitUntil { repository.unreadFetchCount == unreadFetches + 1 }

        #expect(container.chat.outbox.items(for: "@alice").isEmpty)
        #expect(container.chat.outbox.items(for: "@bob").count == 1)
        #expect(repository.unreadFetchCount == unreadFetches + 1)
    }

    @Test func theProfileNavigationCarriesTheChatFactories() async {
        let repository = StubChatRepository()
        let container = makeContainer(repository)
        let chat = container.profileNavigation.chat

        let conversation = chat.makeConversationViewModel("@alice")
        #expect(conversation.handle == "@alice")
        await conversation.reload()
        #expect(repository.fetches.map(\.handle) == ["@alice"])

        await chat.makeInboxViewModel().reload()
        #expect(repository.inboxFetchCount == 1)

        #expect(chat.translation === container.chat.translation)
        #expect(chat.reading === container.chat.reading)
    }

    @Test func theReadingLanguageFollowsTheContainersListeningStore() {
        let container = makeContainer(StubChatRepository())
        container.listeningLanguageStore.choose(.spanish)
        #expect(container.chat.reading.language == .spanish)
    }

    // MARK: - One conversation per handle in a path (R31)

    @Test func openingAChatPushesItAfterWhatThePathHolds() {
        #expect(
            ProfileRoute.path([.chatInbox], openingChatWith: "@bob") == [.chatInbox, .chat(handle: "@bob")])
        #expect(ProfileRoute.path([], openingChatWith: "@bob") == [.chat(handle: "@bob")])
    }

    @Test func openingAChatThePathAlreadyHoldsGoesBackToIt() {
        let path: [ProfileRoute] = [
            .chatInbox, .chat(handle: "@alice"), .profile(handle: "@carol"), .chat(handle: "@bob"),
        ]
        #expect(ProfileRoute.path(path, openingChatWith: "@Alice") == [.chatInbox, .chat(handle: "@alice")])
        #expect(ProfileRoute.path(path, openingChatWith: "@bob") == path)
    }

    @Test func aBareHandleIsTheSamePerson() {
        let path: [ProfileRoute] = [.chatInbox, .chat(handle: "@alice"), .profile(handle: "@carol")]
        #expect(ProfileRoute.path(path, openingChatWith: "alice") == [.chatInbox, .chat(handle: "@alice")])
        let bare: [ProfileRoute] = [.chat(handle: "alice"), .profile(handle: "@carol")]
        #expect(ProfileRoute.path(bare, openingChatWith: " @Alice") == [.chat(handle: "alice")])
    }

    @Test func theMessageButtonClosesTheSheetAndOpensTheChatInTheProfileTab() {
        let router = AppRouter()
        router.openPublicProfile(handle: "@alice")
        router.profilePath = [.chatInbox]

        router.openChat(handle: "@alice")

        #expect(router.publicProfileRoute == nil)
        #expect(router.selectedTab == .profile)
        #expect(router.profilePath == [.chatInbox, .chat(handle: "@alice")])
    }
}
