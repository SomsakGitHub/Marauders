//
//  ChatInboxViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatInboxViewModelTests {
    /// Every time a test names is a number of seconds after this one.
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    /// A view model with everything it reads, so a test can move the outbox, the blocked set and the unread count.
    private struct Fixture {
        let viewModel: ChatInboxViewModel
        let repository: StubChatRepository
        let outbox: ChatOutbox
        let blocked: BlockedHandles
        let unread: ChatUnreadViewModel
        let clock: HandClock
    }

    /// The time the outbox stamps the messages it is given with, moved by hand.
    @MainActor
    private final class HandClock {
        var now = ChatInboxViewModelTests.start
    }

    /// Every send fails unless the test scripts otherwise, so a message sent here is a message that was not sent.
    private func makeSUT(
        inboxResults: [Result<ChatInbox, Error>] = [.success(ChatInbox(items: [], unreadCount: 0))],
        sendResults: [Result<ChatMessage, Error>] = [.failure(ChatError.serverError(500))]
    ) -> Fixture {
        let repository = StubChatRepository(inboxResults: inboxResults, sendResults: sendResults)
        let clock = HandClock()
        let outbox = ChatOutbox(
            send: SendChatMessageUseCase(repository: repository),
            sendVoice: SendChatVoiceMessageUseCase(repository: repository),
            voiceFiles: .unused(),
            holdAwake: { _ in {} },
            now: { clock.now }
        )
        let blocked = BlockedHandles()
        let unread = ChatUnreadViewModel(load: LoadChatUnreadCountUseCase(repository: repository))
        let viewModel = ChatInboxViewModel(
            load: LoadChatInboxUseCase(repository: repository), outbox: outbox, blocked: blocked, unread: unread)
        return Fixture(
            viewModel: viewModel, repository: repository, outbox: outbox, blocked: blocked, unread: unread,
            clock: clock)
    }

    private func time(_ second: Int) -> Date {
        Self.start.addingTimeInterval(TimeInterval(second))
    }

    private func conversation(
        _ handle: String, last body: String = "hi", at second: Int, unread: Bool = false, fromViewer: Bool = false,
        avatar: URL? = nil
    ) -> ChatConversation {
        ChatConversation(
            handle: handle, avatarURL: avatar,
            lastMessage: ChatMessage(body: body, createdAt: time(second), fromViewer: fromViewer),
            isUnread: unread)
    }

    private func inbox(_ items: [ChatConversation], unread: Int = 0) -> Result<ChatInbox, Error> {
        .success(ChatInbox(items: items, unreadCount: unread))
    }

    /// The row the Worker's conversation shows as, with the newest unsent text when the test expects one.
    private func row(_ conversation: ChatConversation, unsent: String? = nil) -> ChatInboxRow {
        ChatInboxRow(
            handle: conversation.handle, avatarURL: conversation.avatarURL, lastMessage: conversation.lastMessage,
            unsentPreview: unsent, isUnread: conversation.isUnread)
    }

    private func unsentOnlyRow(_ handle: String, _ preview: String) -> ChatInboxRow {
        ChatInboxRow(handle: handle, avatarURL: nil, lastMessage: nil, unsentPreview: preview, isUnread: false)
    }

    /// Sends `body` at `second` and waits until the send has failed, so the outbox lists it as not sent.
    private func failSend(_ body: String, to handle: String, at second: Int, in sut: Fixture) async {
        sut.clock.now = time(second)
        let listed = sut.outbox.unsentItems.count
        sut.outbox.send(body, to: handle)
        await waitUntil { sut.outbox.unsentItems.count == listed + 1 }
    }

    /// Holds the inbox request with call number `held` until the gate opens; every other request answers at once.
    private func hold(_ repository: StubChatRepository, call held: Int, on gate: SignOutGate) {
        repository.beforeInboxReturns = { call in
            if call == held { await gate.wait() }
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        await UploaderKit.waitUntil(condition)
    }

    // MARK: - Loading

    @Test func loadShowsConversationsAndSetsTheUnreadCount() async {
        let avatar = URL(string: "https://example.com/alice.png")
        let alice = conversation("@alice", last: "see you", at: 20, unread: true, avatar: avatar)
        let bob = conversation("@bob", last: "ok", at: 10, fromViewer: true)
        let sut = makeSUT(inboxResults: [inbox([alice, bob], unread: 1)])
        #expect(sut.viewModel.state == .idle)
        #expect(sut.viewModel.rows.isEmpty)

        await sut.viewModel.loadIfNeeded()
        // Loaded already: another call asks for nothing.
        await sut.viewModel.loadIfNeeded()

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(alice), row(bob)])
        #expect(sut.viewModel.rows.map(\.id) == ["@alice", "@bob"])
        #expect(sut.unread.count == 1)
        #expect(sut.repository.inboxFetchCount == 1)
    }

    @Test func anEmptyInboxIsLoadedAndEmpty() async {
        let sut = makeSUT(inboxResults: [inbox([], unread: 0)])
        sut.unread.set(4)

        await sut.viewModel.loadIfNeeded()

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows.isEmpty)
        #expect(sut.unread.count == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func theFirstLoadShowsLoadingUntilItAnswers() async {
        let sut = makeSUT(inboxResults: [inbox([conversation("@alice", at: 10)])])
        let gate = SignOutGate()
        hold(sut.repository, call: 1, on: gate)

        let load = Task { await sut.viewModel.loadIfNeeded() }
        await waitUntil { sut.repository.inboxFetchCount == 1 }

        #expect(sut.viewModel.state == .loading)
        #expect(sut.viewModel.rows.isEmpty)

        // A screen that shows again while the first load is out does not ask a second time.
        await sut.viewModel.loadIfNeeded()
        #expect(sut.repository.inboxFetchCount == 1)

        await gate.open()
        await load.value

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailedFirstLoadStaysFailedUntilReloadAsksAgain() async {
        let alice = conversation("@alice", at: 10)
        let sut = makeSUT(inboxResults: [.failure(ChatError.serverError(500)), inbox([alice], unread: 1)])

        await sut.viewModel.loadIfNeeded()

        #expect(sut.viewModel.state == .failed(ChatError.serverError(500).localizedDescription))
        #expect(sut.viewModel.rows.isEmpty)

        // Only a screen that was never loaded loads itself; a failed one waits to be asked again.
        await sut.viewModel.loadIfNeeded()
        #expect(sut.repository.inboxFetchCount == 1)

        // No answer is held yet, so the screen shows that it is loading.
        let gate = SignOutGate()
        hold(sut.repository, call: 2, on: gate)
        let reload = Task { await sut.viewModel.reload() }
        await waitUntil { sut.repository.inboxFetchCount == 2 }
        #expect(sut.viewModel.state == .loading)

        await gate.open()
        await reload.value

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(alice)])
        #expect(sut.unread.count == 1)
    }

    // MARK: - Reloading

    @Test(.timeLimit(.minutes(1)))
    func reloadKeepsTheRowsOnScreenWhileItRefreshes() async {
        let alice = conversation("@alice", at: 10)
        let bob = conversation("@bob", at: 20)
        let sut = makeSUT(inboxResults: [inbox([alice], unread: 0), inbox([bob, alice], unread: 3)])
        await sut.viewModel.loadIfNeeded()
        let gate = SignOutGate()
        hold(sut.repository, call: 2, on: gate)

        let reload = Task { await sut.viewModel.reload() }
        await waitUntil { sut.repository.inboxFetchCount == 2 }

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(alice)])
        #expect(sut.unread.count == 0)

        await gate.open()
        await reload.value

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(bob), row(alice)])
        #expect(sut.unread.count == 3)
    }

    @Test func aFailedReloadKeepsTheRowsAndSaysSo() async {
        let alice = conversation("@alice", at: 10, unread: true)
        let sut = makeSUT(inboxResults: [inbox([alice], unread: 1), .failure(ChatError.serverError(503))])
        await sut.viewModel.loadIfNeeded()

        await sut.viewModel.reload()

        #expect(sut.viewModel.state == .failed(ChatError.serverError(503).localizedDescription))
        #expect(sut.viewModel.rows == [row(alice)])
        #expect(sut.unread.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aReloadAfterAFailureKeepsTheFailedStateAndTheRowsWhileItIsOut() async {
        let alice = conversation("@alice", at: 10)
        let sut = makeSUT(inboxResults: [
            inbox([alice]), .failure(ChatError.serverError(503)), inbox([alice], unread: 2),
        ])
        await sut.viewModel.loadIfNeeded()
        await sut.viewModel.reload()
        let gate = SignOutGate()
        hold(sut.repository, call: 3, on: gate)

        let reload = Task { await sut.viewModel.reload() }
        await waitUntil { sut.repository.inboxFetchCount == 3 }

        // An answer is held, so the screen has rows to show: a spinner does not replace them.
        #expect(sut.viewModel.state == .failed(ChatError.serverError(503).localizedDescription))
        #expect(sut.viewModel.rows == [row(alice)])

        await gate.open()
        await reload.value

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.unread.count == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func anOlderInboxAnswerIsDropped() async {
        let alice = conversation("@alice", at: 10)
        let bob = conversation("@bob", at: 20)
        // The first request is asked before the second and answers after it, with what was true before.
        let sut = makeSUT(inboxResults: [inbox([alice], unread: 5), inbox([bob], unread: 1)])
        let gate = SignOutGate()
        hold(sut.repository, call: 1, on: gate)

        let older = Task { await sut.viewModel.reload() }
        await waitUntil { sut.repository.inboxFetchCount == 1 }
        await sut.viewModel.reload()
        #expect(sut.viewModel.rows == [row(bob)])
        #expect(sut.unread.count == 1)

        await gate.open()
        await older.value

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(bob)])
        // Its unread count goes with it.
        #expect(sut.unread.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func anOlderFailureIsDropped() async {
        let bob = conversation("@bob", at: 10)
        let sut = makeSUT(inboxResults: [.failure(ChatError.serverError(503)), inbox([bob], unread: 1)])
        let gate = SignOutGate()
        hold(sut.repository, call: 1, on: gate)

        let older = Task { await sut.viewModel.reload() }
        await waitUntil { sut.repository.inboxFetchCount == 1 }
        await sut.viewModel.reload()
        #expect(sut.viewModel.state == .loaded)

        await gate.open()
        await older.value

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(bob)])
    }

    // MARK: - Cancelled loads (ruling R24)

    @Test(.timeLimit(.minutes(1)))
    func aCancelledFirstLoadGoesBackToWaitingSoShowingTheScreenAgainLoads() async {
        let alice = conversation("@alice", at: 10)
        // The first request throws, as the request of a task that was cancelled does.
        let sut = makeSUT(inboxResults: [.failure(URLError(.cancelled)), inbox([alice], unread: 1)])
        let gate = SignOutGate()
        hold(sut.repository, call: 1, on: gate)

        let load = Task { await sut.viewModel.loadIfNeeded() }
        await waitUntil { sut.repository.inboxFetchCount == 1 }
        load.cancel()
        await gate.open()
        await load.value

        // Not a failure: the screen has shown nothing yet, so it waits to be loaded.
        #expect(sut.viewModel.state == .idle)
        #expect(sut.viewModel.rows.isEmpty)

        await sut.viewModel.loadIfNeeded()

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(alice)])
        #expect(sut.unread.count == 1)
        #expect(sut.repository.inboxFetchCount == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledReloadKeepsWhatIsOnScreen() async {
        let alice = conversation("@alice", at: 10, unread: true)
        let sut = makeSUT(inboxResults: [inbox([alice], unread: 1), .failure(URLError(.cancelled))])
        await sut.viewModel.loadIfNeeded()
        let gate = SignOutGate()
        hold(sut.repository, call: 2, on: gate)

        let reload = Task { await sut.viewModel.reload() }
        await waitUntil { sut.repository.inboxFetchCount == 2 }
        reload.cancel()
        await gate.open()
        await reload.value

        #expect(sut.viewModel.state == .loaded)
        #expect(sut.viewModel.rows == [row(alice)])
        #expect(sut.unread.count == 1)
    }

    // MARK: - Blocked handles

    @Test func aBlockedHandleIsLeftOutEvenIfTheWorkerListedIt() async {
        let alice = conversation("@alice", at: 20, unread: true)
        let bob = conversation("@bob", at: 10)
        let sut = makeSUT(inboxResults: [inbox([alice, bob], unread: 2)])
        // Blocked under another spelling: one account is one entry.
        sut.blocked.hide("Alice")

        await sut.viewModel.loadIfNeeded()

        #expect(sut.viewModel.rows == [row(bob)])
        // The count is the Worker's, as it answered: it already leaves a blocked pair out, so nothing is recounted.
        #expect(sut.unread.count == 2)
    }

    @Test func aBlockShowsAtOnceWithoutAReload() async {
        let alice = conversation("@alice", at: 20)
        let bob = conversation("@bob", at: 10)
        let sut = makeSUT(inboxResults: [inbox([alice, bob])])
        await sut.viewModel.loadIfNeeded()
        await failSend("to alice", to: "@alice", at: 25, in: sut)
        await failSend("to carol", to: "@carol", at: 5, in: sut)
        #expect(sut.viewModel.rows.map(\.handle) == ["@alice", "@bob", "@carol"])

        // Rows of the Worker's and a row that exists only as an unsent message, hidden the moment they are blocked.
        sut.blocked.hide("@alice")
        sut.blocked.hide("@carol")

        #expect(sut.viewModel.rows == [row(bob)])

        sut.blocked.unhide("@alice")
        sut.blocked.unhide("@carol")

        #expect(sut.viewModel.rows.map(\.handle) == ["@alice", "@bob", "@carol"])
        #expect(sut.repository.inboxFetchCount == 1)
    }

    // MARK: - Unsent messages

    @Test func aConversationWithOnlyAnUnsentMessageIsListed() async {
        let bob = conversation("@bob", at: 10)
        let sut = makeSUT(inboxResults: [inbox([bob])])

        // It is listed before any answer: an unsent message never vanishes.
        await failSend("Are you there?", to: "@carol", at: 30, in: sut)
        #expect(sut.viewModel.state == .idle)
        #expect(sut.viewModel.rows == [unsentOnlyRow("@carol", "Are you there?")])

        await sut.viewModel.loadIfNeeded()

        #expect(sut.viewModel.rows == [unsentOnlyRow("@carol", "Are you there?"), row(bob)])
        // Nothing to show but the text: no last message, no avatar, and never unread.
        let carol = sut.viewModel.rows.first
        #expect(carol?.id == "@carol")
        #expect(carol?.lastMessage == nil)
        #expect(carol?.avatarURL == nil)
        #expect(carol?.isUnread == false)
    }

    @Test func anUnsentMessageMarksItsConversation() async {
        let alice = conversation("@alice", at: 10, unread: true)
        let bob = conversation("@bob", at: 5)
        let sut = makeSUT(inboxResults: [inbox([alice, bob], unread: 1)])
        await sut.viewModel.loadIfNeeded()
        #expect(sut.viewModel.rows.map(\.unsentPreview) == [nil, nil])

        // Written to another spelling of the handle: the same account, so the same row.
        await failSend("first try", to: "Alice", at: 20, in: sut)
        await failSend("second try", to: "@alice", at: 30, in: sut)

        // The newest unsent text, on the Worker's row, which keeps what the Worker said about it.
        #expect(sut.viewModel.rows == [row(alice, unsent: "second try"), row(bob)])
        #expect(sut.viewModel.rows.first?.isUnread == true)
        // It shows at once: nothing was asked again.
        #expect(sut.repository.inboxFetchCount == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aMessageStillBeingSentMarksNothing() async {
        let alice = conversation("@alice", at: 10)
        let sut = makeSUT(inboxResults: [inbox([alice])], sendResults: [])
        await sut.viewModel.loadIfNeeded()
        let gate = SignOutGate()
        sut.repository.beforeSendReturns = { _ in await gate.wait() }

        sut.outbox.send("to alice", to: "@alice")
        sut.outbox.send("to bob", to: "@bob")
        await waitUntil { sut.repository.sends.count == 2 }

        // Both are out. A message in flight is delivered or fails soon, so it marks nothing yet.
        #expect(sut.viewModel.rows == [row(alice)])

        await gate.open()
        await waitUntil { sut.outbox.items(for: "@alice").isEmpty && sut.outbox.items(for: "@bob").isEmpty }
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.items(for: "@bob").isEmpty)

        // Delivered, so it is not unsent either.
        #expect(sut.viewModel.rows == [row(alice)])
    }

    // MARK: - Order (rulings R21b and R23d)

    @Test func rowsAreNewestFirstByTheLaterOfTheLastMessageAndTheNewestUnsentOne() async {
        let bob = conversation("@bob", at: 40)
        let alice = conversation("@alice", at: 20)
        let dave = conversation("@dave", at: 10)
        let eve = conversation("@eve", at: 7)
        let sut = makeSUT(inboxResults: [inbox([bob, alice, dave, eve])])
        await sut.viewModel.loadIfNeeded()
        #expect(sut.viewModel.rows.map(\.handle) == ["@bob", "@alice", "@dave", "@eve"])

        // Older than the last message: it does not move the conversation, which stays above Eve's.
        await failSend("older than the last message", to: "@dave", at: 5, in: sut)
        // A conversation of unsent messages only sorts by the time of its newest one.
        await failSend("only unsent", to: "@carol", at: 30, in: sut)
        #expect(sut.viewModel.rows.map(\.handle) == ["@bob", "@carol", "@alice", "@dave", "@eve"])

        // Newer than the last message: the conversation moves up to it.
        await failSend("newer than the last message", to: "@alice", at: 50, in: sut)
        #expect(sut.viewModel.rows.map(\.handle) == ["@alice", "@bob", "@carol", "@dave", "@eve"])
    }

    @Test func aTieListsTheWorkersRowsFirstInItsOrderThenUnsentOnlyOnesByHandle() async {
        // Every time is the same second, so only the rule for a tie can tell the rows apart.
        let sut = makeSUT(inboxResults: [inbox([conversation("@zed", at: 10), conversation("@amy", at: 10)])])
        await sut.viewModel.loadIfNeeded()
        await failSend("one", to: "@yan", at: 10, in: sut)
        await failSend("two", to: "@bea", at: 10, in: sut)
        await failSend("three", to: "@cal", at: 10, in: sut)

        #expect(sut.viewModel.rows.map(\.handle) == ["@zed", "@amy", "@bea", "@cal", "@yan"])
    }

    // MARK: - The last message as one line (Review Focus 2)

    private func voiceRow(body: String, durationMs: Int = 12_000, isUnread: Bool = false) -> ChatInboxRow {
        let last = ChatMessage(
            body: body, createdAt: time(1), fromViewer: false, voice: ChatVoice(durationMs: durationMs))
        return row(ChatConversation(handle: "@alice", avatarURL: nil, lastMessage: last, isUnread: isUnread))
    }

    @Test func aVoiceLastMessageReadsAsTheVoiceMessageLineWhateverItsTextOrTranslation() {
        let audioOnly = voiceRow(body: "")
        let withText = voiceRow(body: "ขอบคุณที่ติดตามนะครับ")

        #expect(audioOnly.previewText(translated: nil) == "Voice message 0:12")
        #expect(withText.previewText(translated: nil) == "Voice message 0:12")
        // A translation of the text exists: the line is still the voice message's, never its words.
        #expect(withText.previewText(translated: "Thank you for following") == "Voice message 0:12")
        #expect(audioOnly.previewText(translated: "Thank you for following") == "Voice message 0:12")
        // The line is one thing, and it follows the length.
        #expect(voiceRow(body: "", durationMs: 5_000).previewText(translated: nil) == "Voice message 0:05")
    }

    @Test func aVoiceLastMessageIsNeverAnEmptyLine() {
        #expect(voiceRow(body: "").previewText(translated: nil).isEmpty == false)
        #expect(voiceRow(body: "   \n").previewText(translated: nil).isEmpty == false)
        #expect(voiceRow(body: "\u{200B}").previewText(translated: "").isEmpty == false)
    }

    @Test func aTextLastMessageReadsAsItsTranslationElseItsText() {
        let text = row(conversation("@alice", last: "สวัสดีครับ", at: 1))

        #expect(text.previewText(translated: "Hello") == "Hello")
        #expect(text.previewText(translated: nil) == "สวัสดีครับ")
    }

    @Test func aConversationOfUnsentMessagesOnlyHasNoLastMessageLine() {
        let unsentOnly = unsentOnlyRow("@carol", "Voice message 0:12")

        #expect(unsentOnly.lastMessage == nil)
        #expect(unsentOnly.previewText(translated: nil).isEmpty)
        #expect(unsentOnly.previewText(translated: "ignored").isEmpty)
    }

    /// The row's two lines, the last message and the unsent one, and the unsent bubble of the conversation are read from
    /// the one helper and the one key (R53), so they cannot drift apart.
    @Test func theLastMessageLineTheUnsentLineAndTheUnsentBubbleOfAVoiceMessageAreTheSameWords() {
        let unsent = ChatOutbox.Item(
            clientID: UUID(), handle: "@alice", body: "",
            voice: ChatOutbox.Item.Voice(
                fileURL: URL(filePath: "/tmp/not-a-real-recording.m4a"), durationMs: 12_000, language: nil),
            createdAt: time(1), state: .sending)
        let voice = ChatVoice(durationMs: 12_000)

        #expect(unsent.previewText == voice.previewText)
        #expect(unsent.previewText == voiceRow(body: "").previewText(translated: nil))
        let bubble = ChatVoiceBubbleContent(voice: voice, state: .idle, subject: .unsent)
        #expect(bubble.accessibilityLabel == unsent.previewText)
    }
}
