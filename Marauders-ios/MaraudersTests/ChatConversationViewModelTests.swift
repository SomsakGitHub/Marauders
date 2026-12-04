//
//  ChatConversationViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatConversationViewModelTests {
    private static let handle = "@alice"
    /// Before today, so a message the stub delivers (stamped now) is always the newest.
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeSUT(
        fetchResults: [Result<ChatMessagePage, Error>] = [
            .success(ChatMessagePage(items: [], hasMore: false, canSend: true))
        ],
        sendResults: [Result<ChatMessage, Error>] = [],
        sleep: @escaping @Sendable (Duration) async throws -> Void = { _ in }
    ) -> (ChatConversationViewModel, StubChatRepository, ChatOutbox) {
        let repository = StubChatRepository(fetchResults: fetchResults, sendResults: sendResults)
        let outbox = ChatOutbox(
            send: SendChatMessageUseCase(repository: repository),
            sendVoice: SendChatVoiceMessageUseCase(repository: repository),
            voiceFiles: .unused(),
            holdAwake: { _ in {} })
        let viewModel = ChatConversationViewModel(
            handle: Self.handle,
            loadMessages: LoadChatMessagesUseCase(repository: repository),
            markRead: MarkChatReadUseCase(repository: repository),
            outbox: outbox,
            sleep: sleep
        )
        return (viewModel, repository, outbox)
    }

    /// A view model that loaded `items` as its first page; every later fetch answers `then` unless the test scripts more.
    private func loadedSUT(
        _ items: [ChatMessage],
        hasMore: Bool = false,
        then later: [Result<ChatMessagePage, Error>] = [],
        sendResults: [Result<ChatMessage, Error>] = []
    ) async -> (ChatConversationViewModel, StubChatRepository, ChatOutbox) {
        let (viewModel, repository, outbox) = makeSUT(
            fetchResults: [page(items, hasMore: hasMore)] + later, sendResults: sendResults)
        await viewModel.loadIfNeeded()
        return (viewModel, repository, outbox)
    }

    private func message(_ body: String, at second: Int, fromViewer: Bool = false, clientID: UUID? = nil)
        -> ChatMessage
    {
        ChatMessage(
            body: body, createdAt: Self.start.addingTimeInterval(TimeInterval(second)), fromViewer: fromViewer,
            clientID: clientID)
    }

    private func page(_ items: [ChatMessage], hasMore: Bool = false, canSend: Bool = true)
        -> Result<ChatMessagePage, Error>
    {
        .success(ChatMessagePage(items: items, hasMore: hasMore, canSend: canSend))
    }

    /// Holds the fetch with call number `held` until the gate opens; every other fetch answers at once.
    private func holdFetch(_ repository: StubChatRepository, call held: Int, on gate: SignOutGate) {
        repository.beforeFetchReturns = { call in
            if call == held { await gate.wait() }
        }
    }

    private func holdSend(_ repository: StubChatRepository, on gate: SignOutGate) {
        repository.beforeSendReturns = { _ in await gate.wait() }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        await UploaderKit.waitUntil(condition)
    }

    // MARK: - Loading

    @Test func loadShowsTheNewestPageAndCanSend() async {
        let newer = message("second", at: 2)
        let older = message("first", at: 1)
        let (viewModel, repository, _) = makeSUT(fetchResults: [page([newer, older], hasMore: true, canSend: true)])

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [newer, older])
        #expect(viewModel.canSend)
        #expect(viewModel.hasMore)
        #expect(repository.fetches.count == 1)
        #expect(repository.fetches.first?.handle == Self.handle)
        #expect(repository.fetches.first?.before == nil)
        #expect(repository.fetches.first?.after == nil)
        #expect(repository.fetches.first?.limit == 30)
    }

    @Test func aFailedLoadShowsFailedAndReloadRecovers() async {
        let only = message("hi", at: 1)
        let (viewModel, _, _) = makeSUT(fetchResults: [.failure(ChatError.serverError(500)), page([only])])

        await viewModel.loadIfNeeded()
        #expect(viewModel.state == .failed(ChatError.serverError(500).localizedDescription))
        #expect(viewModel.messages.isEmpty)

        await viewModel.reload()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [only])
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledFirstLoadGoesBackToWaitingSoShowingTheScreenAgainLoads() async {
        let only = message("hi", at: 1)
        let (viewModel, repository, _) = makeSUT(fetchResults: [.failure(URLError(.cancelled)), page([only])])
        let gate = SignOutGate()
        holdFetch(repository, call: 1, on: gate)

        // SwiftUI cancels the screen's task while the first request is out.
        let load = Task { await viewModel.loadIfNeeded() }
        await waitUntil { repository.fetches.count == 1 }
        load.cancel()
        await gate.open()
        await load.value

        #expect(viewModel.state == .idle)
        #expect(viewModel.messages.isEmpty)

        await viewModel.loadIfNeeded()

        #expect(repository.fetches.count == 2)
        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [only])
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledReloadKeepsTheListAndTheState() async {
        let only = message("hi", at: 1)
        let (viewModel, repository, _) = await loadedSUT([only], then: [.failure(URLError(.cancelled))])
        let gate = SignOutGate()
        holdFetch(repository, call: 2, on: gate)

        let reload = Task { await viewModel.reload() }
        await waitUntil { repository.fetches.count == 2 }
        reload.cancel()
        await gate.open()
        await reload.value

        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [only])
    }

    @Test func aFailedReloadShowsFailedAndKeepsTheMessagesItHolds() async {
        let only = message("hi", at: 1)
        let (viewModel, _, _) = await loadedSUT([only], then: [.failure(ChatError.serverError(500))])

        await viewModel.reload()

        #expect(viewModel.state == .failed(ChatError.serverError(500).localizedDescription))
        #expect(viewModel.messages == [only])
    }

    /// Holds the fetches with the call numbers given until their gates open; every other fetch answers at once.
    private func holdFetches(_ repository: StubChatRepository, _ gates: [Int: SignOutGate]) {
        repository.beforeFetchReturns = { call in
            if let gate = gates[call] { await gate.wait() }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledRetryFromAFailureEndsFailedAsBefore() async {
        let failed = ChatError.serverError(500).localizedDescription
        let (viewModel, repository, _) = makeSUT(
            fetchResults: [.failure(ChatError.serverError(500)), .failure(URLError(.cancelled))])
        await viewModel.loadIfNeeded()
        #expect(viewModel.state == .failed(failed))
        let gate = SignOutGate()
        holdFetch(repository, call: 2, on: gate)

        let retry = Task { await viewModel.reload() }
        await waitUntil { repository.fetches.count == 2 }
        #expect(viewModel.state == .loading)
        retry.cancel()
        await gate.open()
        await retry.value

        #expect(viewModel.state == .failed(failed))
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledLoadThatStartedWhileLoadingGoesBackToWaiting() async {
        let only = message("hi", at: 1)
        let (viewModel, repository, _) = makeSUT(fetchResults: [page([only]), .failure(URLError(.cancelled))])
        let first = SignOutGate()
        let second = SignOutGate()
        holdFetches(repository, [1: first, 2: second])

        let loadA = Task { await viewModel.reload() }
        await waitUntil { repository.fetches.count == 1 }
        let loadB = Task { await viewModel.reload() }
        await waitUntil { repository.fetches.count == 2 }
        loadB.cancel()
        await second.open()
        await loadB.value

        // B started while A was loading, so it goes back to waiting.
        #expect(viewModel.state == .idle)

        await first.open()
        await loadA.value
        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [only])
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledLoadNeverOverwritesALoadThatWasApplied() async {
        let only = message("hi", at: 1)
        let (viewModel, repository, _) = makeSUT(fetchResults: [page([only]), .failure(URLError(.cancelled))])
        let first = SignOutGate()
        let second = SignOutGate()
        holdFetches(repository, [1: first, 2: second])

        let loadA = Task { await viewModel.reload() }
        await waitUntil { repository.fetches.count == 1 }
        let loadB = Task { await viewModel.reload() }
        await waitUntil { repository.fetches.count == 2 }
        // A's answer lands and is applied; then B is cancelled.
        await first.open()
        await loadA.value
        #expect(viewModel.state == .loaded)
        loadB.cancel()
        await second.open()
        await loadB.value

        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [only])
    }

    @Test(.timeLimit(.minutes(1)))
    func aLoadStartedWhileAnotherIsLoadingIsNotLost() async {
        let stale = message("stale", at: 1)
        let fresh = message("fresh", at: 2)
        let (viewModel, repository, _) = makeSUT(fetchResults: [page([stale]), page([fresh])])
        let first = SignOutGate()
        holdFetch(repository, call: 1, on: first)

        // The screen's task starts, is cancelled by a scene-phase flip and starts again before the first ends.
        let earlier = Task { await viewModel.loadIfNeeded() }
        await waitUntil { repository.fetches.count == 1 }
        #expect(viewModel.state == .loading)
        await viewModel.loadIfNeeded()

        #expect(repository.fetches.count == 2)
        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [fresh])

        // The earlier answer is older than the one applied, so it is dropped.
        await first.open()
        await earlier.value
        #expect(viewModel.messages == [fresh])
    }

    // MARK: - Polling

    @Test func aPollAfterAReplacingPollAsksFromTheReplacedPagesNewest() async {
        let first = message("first", at: 1)
        let ninth = message("ninth", at: 9)
        let tenth = message("tenth", at: 10)
        let (viewModel, repository, _) = await loadedSUT(
            [first], then: [page([tenth, ninth], hasMore: true), page([])])

        await viewModel.poll()
        await viewModel.poll()

        #expect(repository.fetches.last?.after == tenth.id)
    }

    @Test func anEmptyPollKeepsWherePollsAskFrom() async {
        let first = message("first", at: 1)
        let second = message("second", at: 2)
        let (viewModel, repository, _) = await loadedSUT([second, first], then: [page([])])

        await viewModel.poll()
        await viewModel.poll()

        #expect(repository.fetches.map(\.after) == [nil, second.id, second.id])
    }

    @Test(.timeLimit(.minutes(1)))
    func aDeliveryIntoAnEmptyConversationLeavesThePollAskingForTheNewestPage() async {
        let mine = message("mine", at: 1, fromViewer: true)
        let (viewModel, repository, _) = await loadedSUT([], then: [page([mine])], sendResults: [.success(mine)])
        viewModel.setVisible(true)
        viewModel.draft = "mine"
        viewModel.send()
        await waitUntil { viewModel.messages == [mine] }

        await viewModel.poll()

        #expect(repository.fetches.last?.after == nil)
        #expect(viewModel.messages == [mine])
    }

    /// An error with a description no other test logs, so the app log can be searched for it.
    private nonisolated struct UniqueError: LocalizedError {
        let marker = "chat-test-\(UUID().uuidString)"
        var errorDescription: String? { marker }
    }

    /// Whether the app log holds a line with `marker`, given the time `AppLog`'s own task needs to write it.
    private func logHolds(_ marker: String) async -> Bool {
        for _ in 0..<20 {
            if AppLogStore.shared.entries.contains(where: { $0.message.contains(marker) }) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledPollOrOlderPageLogsNothing() async {
        let older = message("older", at: 1)
        let pollError = UniqueError()
        let olderError = UniqueError()
        let (viewModel, repository, _) = await loadedSUT(
            [older], hasMore: true, then: [.failure(pollError), .failure(olderError)])
        let gate = SignOutGate()
        holdFetches(repository, [2: gate, 3: gate])

        let poll = Task { await viewModel.poll() }
        await waitUntil { repository.fetches.count == 2 }
        poll.cancel()
        let loadOlder = Task { await viewModel.loadOlder() }
        await waitUntil { repository.fetches.count == 3 }
        loadOlder.cancel()
        await gate.open()
        await poll.value
        await loadOlder.value

        #expect(await logHolds(pollError.marker) == false)
        #expect(await logHolds(olderError.marker) == false)

        // The same failures, not cancelled, are logged.
        let shown = UniqueError()
        repository.fetchResults = [.failure(shown)]
        await viewModel.poll()
        #expect(await logHolds(shown.marker))
    }

    @Test func pollAsksOnlyForNewerMessagesAndMergesThem() async {
        let first = message("first", at: 1)
        let second = message("second", at: 2)
        let third = message("third", at: 3)
        let (viewModel, repository, _) = await loadedSUT([second, first], then: [page([third, second])])

        await viewModel.poll()

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.after == second.id)
        #expect(repository.fetches.last?.before == nil)
        #expect(viewModel.messages == [third, second, first])
    }

    @Test func anOldAnswerNeverOverwritesANewerOne() async {
        let first = message("first", at: 1)
        let second = message("second", at: 2)
        let (viewModel, repository, _) = await loadedSUT(
            [first],
            then: [
                // The reload's answer, served before the unfollow and before `second`.
                page([first], canSend: true),
                // The poll's answer, served after both.
                page([second], canSend: false),
            ])
        let gate = SignOutGate()
        holdFetch(repository, call: 2, on: gate)

        let reload = Task { await viewModel.reload() }
        await waitUntil { repository.fetches.count == 2 }
        await viewModel.poll()
        #expect(viewModel.messages == [second, first])
        await gate.open()
        await reload.value

        #expect(viewModel.messages == [second, first])
        #expect(viewModel.canSend == false)
        #expect(viewModel.state == .loaded)
    }

    @Test func aPollThatFindsNothingChangesNothing() async {
        let only = message("hi", at: 1)
        let (viewModel, _, _) = await loadedSUT([only], hasMore: true, then: [page([], hasMore: false)])

        await viewModel.poll()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [only])
        #expect(viewModel.hasMore)
        #expect(viewModel.canSend)
    }

    @Test func aPollNeverSwitchesOffLoadingOlderMessages() async {
        let older = message("older", at: 1)
        let newer = message("newer", at: 2)
        let (viewModel, repository, _) = await loadedSUT(
            [older], hasMore: true, then: [page([newer], hasMore: false), page([])])

        await viewModel.poll()
        #expect(viewModel.messages == [newer, older])
        #expect(viewModel.hasMore)

        await viewModel.loadOlder()
        #expect(repository.fetches.last?.before == older.id)
    }

    @Test func aPollWithMoreBehindItReplacesTheListInsteadOfLeavingAHole() async {
        let first = message("first", at: 1)
        let second = message("second", at: 2)
        let ninth = message("ninth", at: 9)
        let tenth = message("tenth", at: 10)
        let (viewModel, repository, _) = await loadedSUT(
            [second, first], hasMore: false, then: [page([tenth, ninth], hasMore: true), page([])])

        await viewModel.poll()

        #expect(repository.fetches.last?.after == second.id)
        #expect(viewModel.messages == [tenth, ninth])
        #expect(viewModel.hasMore)

        await viewModel.loadOlder()
        #expect(repository.fetches.last?.before == ninth.id)
    }

    @Test func anEmptyConversationPollsForTheNewestPage() async {
        let first = message("first", at: 1)
        let (viewModel, repository, _) = await loadedSUT([], then: [page([first])])

        await viewModel.poll()

        #expect(repository.fetches.last?.after == nil)
        #expect(repository.fetches.last?.before == nil)
        #expect(viewModel.messages == [first])
    }

    @Test func aFailedPollChangesNothing() async {
        let only = message("hi", at: 1)
        let (viewModel, _, _) = await loadedSUT(
            [only], hasMore: true, then: [.failure(ChatError.serverError(503))])

        await viewModel.poll()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [only])
        #expect(viewModel.hasMore)
        #expect(viewModel.canSend)
    }

    @Test(.timeLimit(.minutes(1)))
    func aPollThatIsNotFoundEndsTheConversation() async {
        let only = message("hi", at: 1)
        let (viewModel, repository, _) = await loadedSUT([only], then: [.failure(ChatError.notFound)])

        await viewModel.runPolling()

        #expect(viewModel.state == .unavailable)
        #expect(repository.fetches.count == 2)

        await viewModel.poll()
        await viewModel.reload()
        await viewModel.loadOlder()
        #expect(repository.fetches.count == 2)
    }

    @Test func aNotFoundOnAnyCallEndsTheConversation() async {
        let (firstLoad, _, _) = makeSUT(fetchResults: [.failure(ChatError.notFound)])
        await firstLoad.loadIfNeeded()
        #expect(firstLoad.state == .unavailable)

        let only = message("hi", at: 1)
        let (older, _, _) = await loadedSUT([only], hasMore: true, then: [.failure(ChatError.notFound)])
        await older.loadOlder()
        #expect(older.state == .unavailable)

        let (read, repository, _) = await loadedSUT([only])
        repository.readResult = .failure(ChatError.notFound)
        read.setVisible(true)
        await waitUntil { read.state == .unavailable }
        #expect(read.state == .unavailable)
    }

    /// Puts one failed (retryable) item for `handle` in the outbox; the repository's sends must fail.
    private func failedItem(in outbox: ChatOutbox, to handle: String = Self.handle) async {
        outbox.send("Not sent to \(handle)", to: handle)
        await waitUntil { outbox.items(for: handle).allSatisfy { $0.state != .sending } }
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailedSendToSomeoneWhoIsGoneLeavesNoUnsentRow() async {
        let (viewModel, repository, outbox) = await loadedSUT(
            [message("hi", at: 1)], then: [.failure(ChatError.notFound)], sendResults: [.failure(ChatError.notFound)])
        let inbox = ChatInboxViewModel(
            load: LoadChatInboxUseCase(repository: repository), outbox: outbox, blocked: BlockedHandles(),
            unread: ChatUnreadViewModel(load: LoadChatUnreadCountUseCase(repository: repository)))
        viewModel.draft = "Still there?"
        viewModel.send()
        await waitUntil { viewModel.pending.allSatisfy { $0.state != .sending } }
        #expect(
            viewModel.pending.map(\.state) == [
                .failed(reason: ChatError.notFound.localizedDescription, canRetry: false)
            ])
        #expect(inbox.rows.map(\.handle) == [Self.handle])

        // The next poll learns the person is gone and the screen closes.
        await viewModel.poll()

        #expect(viewModel.state == .unavailable)
        #expect(outbox.items(for: Self.handle).isEmpty)
        #expect(inbox.rows.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func everyPathThatEndsTheConversationDiscardsItsUnsentMessages() async {
        let failingSends: [Result<ChatMessage, Error>] = [.failure(ChatError.serverError(503))]
        let only = message("hi", at: 1)

        // The first load.
        let (firstLoad, _, firstOutbox) = makeSUT(
            fetchResults: [.failure(ChatError.notFound)], sendResults: failingSends)
        await failedItem(in: firstOutbox)
        await failedItem(in: firstOutbox, to: "@bob")
        await firstLoad.loadIfNeeded()
        #expect(firstLoad.state == .unavailable)
        #expect(firstOutbox.items(for: Self.handle).isEmpty)
        // Another conversation's message stays.
        #expect(firstOutbox.items(for: "@bob").count == 1)

        // A reload.
        let (reload, _, reloadOutbox) = await loadedSUT(
            [only], then: [.failure(ChatError.notFound)], sendResults: failingSends)
        await failedItem(in: reloadOutbox)
        await reload.reload()
        #expect(reload.state == .unavailable)
        #expect(reloadOutbox.items(for: Self.handle).isEmpty)

        // An older page.
        let (older, _, olderOutbox) = await loadedSUT(
            [only], hasMore: true, then: [.failure(ChatError.notFound)], sendResults: failingSends)
        await failedItem(in: olderOutbox)
        await older.loadOlder()
        #expect(older.state == .unavailable)
        #expect(olderOutbox.items(for: Self.handle).isEmpty)

        // A poll.
        let (poll, _, pollOutbox) = await loadedSUT(
            [only], then: [.failure(ChatError.notFound)], sendResults: failingSends)
        await failedItem(in: pollOutbox)
        await poll.poll()
        #expect(poll.state == .unavailable)
        #expect(pollOutbox.items(for: Self.handle).isEmpty)

        // The read marker.
        let (read, readRepository, readOutbox) = await loadedSUT([only], sendResults: failingSends)
        await failedItem(in: readOutbox)
        readRepository.readResult = .failure(ChatError.notFound)
        read.setVisible(true)
        await waitUntil { read.state == .unavailable }
        #expect(readOutbox.items(for: Self.handle).isEmpty)
    }

    @Test func afterAnUnfollowTheHistoryStaysAndSendingIsOff() async {
        let only = message("hi", at: 1)
        let (viewModel, _, _) = await loadedSUT([only], then: [page([], canSend: false)])
        viewModel.draft = "Still there?"
        #expect(viewModel.canPost)

        await viewModel.poll()

        #expect(viewModel.canSend == false)
        #expect(viewModel.messages == [only])
        #expect(viewModel.canPost == false)
    }

    @Test(.timeLimit(.minutes(1)))
    func pollingRunsEveryIntervalUntilCancelled() async {
        let sleeps = Sleeps()
        let (viewModel, repository, _) = makeSUT(
            fetchResults: [page([message("hi", at: 1)])],
            sleep: { duration in
                sleeps.record(duration)
                try Task.checkCancellation()
            })
        await viewModel.loadIfNeeded()
        let polling = PollingTask()
        // The load was call 1, so the third poll is call 4.
        repository.beforeFetchReturns = { call in
            if call == 4 { polling.task?.cancel() }
        }

        polling.task = Task { await viewModel.runPolling() }
        await polling.task?.value

        #expect(repository.fetches.count == 4)
        #expect(sleeps.durations == [.seconds(5), .seconds(5), .seconds(5)])
        #expect(ChatRules.openConversationPollInterval == .seconds(5))
    }

    /// A sleep that never ends on its own: only cancelling the task that sleeps ends it.
    private static let sleepUntilCancelled: @Sendable (Duration) async throws -> Void = { _ in
        try await Task.sleep(for: .seconds(3600))
    }

    @Test(.timeLimit(.minutes(1)))
    func showingALoadedConversationAgainPollsAtOnce() async {
        let first = message("first", at: 1)
        let theirs = message("theirs", at: 2)
        let (viewModel, repository, _) = makeSUT(fetchResults: [page([first])], sleep: Self.sleepUntilCancelled)
        let shown = Task { await viewModel.stayCurrent() }
        await waitUntil { viewModel.state == .loaded }
        shown.cancel()
        await shown.value
        viewModel.setVisible(false)

        // A message reaches the Worker while the screen is hidden.
        repository.fetchResults = [page([theirs])]
        let shownAgain = Task { await viewModel.stayCurrent() }
        // The fake sleep never returns, so only a poll before the first sleep can bring it.
        await waitUntil { viewModel.messages.contains(theirs) }
        shownAgain.cancel()
        await shownAgain.value

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.after == first.id)
        #expect(viewModel.messages == [theirs, first])
    }

    @Test(.timeLimit(.minutes(1)))
    func theFirstAppearanceLoadsAndDoesNotPollStraightAfter() async {
        let first = message("first", at: 1)
        let (viewModel, repository, _) = makeSUT(fetchResults: [page([first])], sleep: Self.sleepUntilCancelled)

        let shown = Task { await viewModel.stayCurrent() }
        await waitUntil { viewModel.state == .loaded }
        await UploaderKit.settle()
        shown.cancel()
        await shown.value

        #expect(repository.fetches.count == 1)
        #expect(repository.fetches.first?.after == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func aConversationThatIsNotLoadedDoesNotPollOnShowingAgain() async {
        let (viewModel, repository, _) = makeSUT(
            fetchResults: [.failure(ChatError.serverError(500))], sleep: Self.sleepUntilCancelled)
        let shown = Task { await viewModel.stayCurrent() }
        await waitUntil { viewModel.state != .idle && viewModel.state != .loading }
        shown.cancel()
        await shown.value
        viewModel.setVisible(false)

        let shownAgain = Task { await viewModel.stayCurrent() }
        await UploaderKit.settle()
        shownAgain.cancel()
        await shownAgain.value

        #expect(viewModel.state == .failed(ChatError.serverError(500).localizedDescription))
        #expect(repository.fetches.count == 1)
    }

    // MARK: - Older pages

    @Test func loadOlderPagesFromTheOldestShownMessage() async {
        let first = message("first", at: 1)
        let second = message("second", at: 2)
        let third = message("third", at: 3)
        let (viewModel, repository, _) = await loadedSUT(
            [third, second], hasMore: true, then: [page([first], hasMore: false), page([])])

        await viewModel.loadOlder()

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.before == second.id)
        #expect(repository.fetches.last?.after == nil)
        #expect(repository.fetches.last?.limit == 30)
        #expect(viewModel.messages == [third, second, first])
        #expect(viewModel.hasMore == false)

        // An older page does not move where the poll asks from.
        await viewModel.poll()
        #expect(repository.fetches.last?.after == third.id)
    }

    @Test(.timeLimit(.minutes(1)))
    func aReplayedDeliveryOlderThanThePageNeverMovesWhereOlderPagesStart() async {
        let ninth = message("ninth", at: 9)
        let tenth = message("tenth", at: 10)
        // An outbox retry of a message the Worker already stored long ago: answered with its original time.
        let replayed = message("from long ago", at: 1, fromViewer: true)
        let (viewModel, repository, _) = await loadedSUT(
            [tenth, ninth], hasMore: true, then: [page([])], sendResults: [.success(replayed)])
        viewModel.setVisible(true)
        viewModel.draft = "from long ago"
        viewModel.send()
        await waitUntil { viewModel.messages.contains(replayed) }
        #expect(viewModel.messages.last == replayed)

        await viewModel.loadOlder()

        #expect(repository.fetches.last?.before == ninth.id)
    }

    @Test func aFailedLoadOlderKeepsTheListAndAnotherTryIsAllowed() async {
        let first = message("first", at: 1)
        let second = message("second", at: 2)
        let (viewModel, repository, _) = await loadedSUT(
            [second], hasMore: true, then: [.failure(ChatError.serverError(500)), page([first])])

        await viewModel.loadOlder()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.messages == [second])
        #expect(viewModel.hasMore)

        await viewModel.loadOlder()

        #expect(repository.fetches.count == 3)
        #expect(repository.fetches.last?.before == second.id)
        #expect(viewModel.messages == [second, first])
    }

    // MARK: - Composer

    @Test func aThousandCodePointsCanBePostedAndOneMoreCannot() async {
        let (viewModel, _, _) = await loadedSUT([])

        viewModel.draft = String(repeating: "ที่", count: 333)
        #expect(viewModel.canPost)
        #expect(viewModel.remainingCharacters == 1)

        viewModel.draft = String(repeating: "ที่", count: 334)
        #expect(viewModel.canPost == false)
        #expect(viewModel.remainingCharacters == -2)

        viewModel.draft = String(repeating: "😀", count: 1000)
        #expect(viewModel.canPost)
        #expect(viewModel.remainingCharacters == 0)

        viewModel.draft = String(repeating: "😀", count: 1001)
        #expect(viewModel.canPost == false)
        #expect(viewModel.remainingCharacters == -1)
    }

    @Test(.timeLimit(.minutes(1)))
    func sendingClearsTheDraftAndShowsAPendingRow() async {
        let (viewModel, repository, outbox) = await loadedSUT([])
        let gate = SignOutGate()
        holdSend(repository, on: gate)
        viewModel.draft = "  Hello  "

        viewModel.send()

        #expect(viewModel.draft == "")
        #expect(viewModel.pending.map(\.body) == ["Hello"])
        #expect(viewModel.pending.map(\.state) == [.sending])
        #expect(viewModel.pending.first?.handle == Self.handle)

        await gate.open()
        await waitUntil { outbox.items(for: Self.handle).isEmpty }
    }

    @Test(.timeLimit(.minutes(1)))
    func aPendingRowGoesWhenThePollAlreadyHoldsItsMessage() async throws {
        let (viewModel, repository, outbox) = await loadedSUT([message("hi", at: 1)])
        let gate = SignOutGate()
        holdSend(repository, on: gate)
        viewModel.draft = "Hello"
        viewModel.send()
        let item = try #require(viewModel.pending.first)
        // The Worker stored the message, and the poll brings it before the send's own answer.
        let stored = message("Hello", at: 2, fromViewer: true, clientID: item.clientID)
        repository.fetchResults = [page([stored])]

        await viewModel.poll()

        #expect(viewModel.pending.isEmpty)
        #expect(viewModel.messages.filter { $0.clientID == item.clientID }.count == 1)

        await gate.open()
        await waitUntil { outbox.items(for: Self.handle).isEmpty }
    }

    @Test(.timeLimit(.minutes(1)))
    func aDeliveredMessageIsMergedOnceEvenIfThePollAlsoReturnsIt() async {
        let first = message("hi", at: 1)
        let delivered = message("Hello", at: 2, fromViewer: true)
        let (viewModel, repository, _) = await loadedSUT([first], sendResults: [.success(delivered)])
        viewModel.setVisible(true)

        // Delivered first, then the poll brings it too.
        viewModel.draft = "Hello"
        viewModel.send()
        await waitUntil { viewModel.messages.contains(delivered) }
        repository.fetchResults = [page([delivered])]
        await viewModel.poll()

        // The poll asks from the last fetched message, never from a delivered one.
        #expect(repository.fetches.last?.after == first.id)
        #expect(viewModel.messages == [delivered, first])

        // Polled first, then delivered.
        let later = message("Again", at: 3, fromViewer: true)
        repository.sendResults = [.success(later)]
        let gate = SignOutGate()
        holdSend(repository, on: gate)
        viewModel.draft = "Again"
        viewModel.send()
        await waitUntil { repository.sends.count == 2 }
        repository.fetchResults = [page([later])]
        await viewModel.poll()
        // `delivered` came back in the last poll's answer, so the poll asks from it now.
        #expect(repository.fetches.last?.after == delivered.id)
        await gate.open()
        await waitUntil { viewModel.pending.isEmpty && repository.sends.count == 2 }
        await UploaderKit.settle()

        #expect(viewModel.messages == [later, delivered, first])
    }

    @Test(.timeLimit(.minutes(1)))
    func aMessageTheOtherPersonSentJustBeforeTheViewersDeliveredOneStillArrives() async {
        let x = message("x", at: 1)
        let theirs = message("theirs", at: 2)
        let mine = message("mine", at: 3, fromViewer: true)
        let (viewModel, repository, _) = await loadedSUT([x], sendResults: [.success(mine)])
        viewModel.setVisible(true)

        // The Worker stored `theirs`, then `mine`; the send's answer lands before the next poll.
        viewModel.draft = "mine"
        viewModel.send()
        await waitUntil { viewModel.messages.contains(mine) }
        repository.fetchResults = [page([mine, theirs])]
        await viewModel.poll()

        #expect(repository.fetches.last?.after == x.id)
        #expect(viewModel.messages == [mine, theirs, x])
    }

    @Test(.timeLimit(.minutes(1)))
    func aDeliveryWhileAPollIsOutDoesNotMoveWhereTheNextPollAsksFrom() async {
        let x = message("x", at: 1)
        let theirs = message("theirs", at: 2)
        let mine = message("mine", at: 3, fromViewer: true)
        let (viewModel, repository, _) = await loadedSUT(
            [x], then: [page([theirs]), page([mine, theirs])], sendResults: [.success(mine)])
        viewModel.setVisible(true)
        let gate = SignOutGate()
        holdFetch(repository, call: 2, on: gate)

        let held = Task { await viewModel.poll() }
        await waitUntil { repository.fetches.count == 2 }
        viewModel.draft = "mine"
        viewModel.send()
        await waitUntil { viewModel.messages.contains(mine) }
        await gate.open()
        await held.value

        await viewModel.poll()

        #expect(repository.fetches.count == 3)
        #expect(repository.fetches.last?.after == x.id)
        #expect(viewModel.messages == [mine, theirs, x])
    }

    @Test func retryAndRemoveActOnTheOutboxItem() async throws {
        let (viewModel, repository, _) = await loadedSUT(
            [], sendResults: [.failure(ChatError.serverError(503)), .failure(ChatError.serverError(503))])
        viewModel.draft = "one"
        viewModel.send()
        await waitUntil { viewModel.pending.first?.state != .sending }
        let item = try #require(viewModel.pending.first)

        viewModel.retry(item)
        await waitUntil { repository.sends.count == 2 && viewModel.pending.first?.state != .sending }
        #expect(repository.sends.map(\.clientID) == [item.clientID, item.clientID])

        viewModel.remove(item)
        #expect(viewModel.pending.isEmpty)
    }

    // MARK: - Read

    @Test(.timeLimit(.minutes(1)))
    func readIsMarkedThroughTheOtherPersonsNewestMessageOnlyWhileVisibleAndOnlyOnce() async {
        let theirs1 = message("one", at: 1)
        let mine2 = message("two", at: 2, fromViewer: true)
        let theirs3 = message("three", at: 3)
        let theirs4 = message("four", at: 4)
        let (viewModel, repository, _) = await loadedSUT(
            [theirs1], then: [page([]), page([mine2]), page([theirs3]), page([theirs4])])
        let unread = Counter()
        viewModel.onUnreadChanged = { unread.count += 1 }
        #expect(repository.reads.isEmpty)

        viewModel.setVisible(true)
        await waitUntil { unread.count == 1 }
        #expect(repository.reads.map(\.messageID) == [theirs1.id])
        #expect(repository.reads.map(\.handle) == [Self.handle])

        // Nothing new of theirs: no call, not from a poll and not from showing the screen again.
        await viewModel.poll()
        viewModel.setVisible(false)
        viewModel.setVisible(true)
        await UploaderKit.settle()
        #expect(repository.reads.count == 1)

        // The newest shown message is the viewer's own.
        await viewModel.poll()
        await UploaderKit.settle()
        #expect(repository.reads.count == 1)

        // A message of theirs arrives while the screen is hidden: marked once it shows.
        viewModel.setVisible(false)
        await viewModel.poll()
        await UploaderKit.settle()
        #expect(repository.reads.count == 1)
        viewModel.setVisible(true)
        await waitUntil { unread.count == 2 }
        #expect(repository.reads.map(\.messageID) == [theirs1.id, theirs3.id])

        // A message of theirs arrives while it shows.
        await viewModel.poll()
        await waitUntil { unread.count == 3 }
        #expect(repository.reads.map(\.messageID) == [theirs1.id, theirs3.id, theirs4.id])
        #expect(unread.count == 3)
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailedMarkReadIsTriedAgainAndShowsNoError() async {
        let theirs = message("one", at: 1)
        let (viewModel, repository, _) = await loadedSUT([theirs], then: [page([])])
        let unread = Counter()
        viewModel.onUnreadChanged = { unread.count += 1 }
        repository.readResult = .failure(ChatError.serverError(503))

        viewModel.setVisible(true)
        await waitUntil { repository.reads.count == 1 }
        await UploaderKit.settle()
        #expect(viewModel.state == .loaded)
        #expect(unread.count == 0)

        // The next poll tries again.
        await viewModel.poll()
        await UploaderKit.settle()
        #expect(repository.reads.count == 2)

        // So does showing the screen again, and this time it goes through.
        repository.readResult = .success(())
        viewModel.setVisible(false)
        viewModel.setVisible(true)
        await waitUntil { unread.count == 1 }
        #expect(repository.reads.map(\.messageID) == [theirs.id, theirs.id, theirs.id])
        #expect(viewModel.state == .loaded)
    }

    @Test(.timeLimit(.minutes(1)))
    func aHiddenScreenHearsNoDelivery() async {
        let (viewModel, _, outbox) = await loadedSUT([])
        viewModel.setVisible(true)
        viewModel.setVisible(false)

        viewModel.draft = "Hello"
        viewModel.send()
        await waitUntil { outbox.items(for: Self.handle).isEmpty }
        await UploaderKit.settle()

        #expect(viewModel.messages.isEmpty)
    }

    // MARK: - A delivery ends the replay of its unsent bubble (R51)

    @Test(.timeLimit(.minutes(1)))
    func aDeliveryEndsTheReplayOfItsOwnUnsentBubble() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let item = await rig.writeVoiceMessageThatIsStillGoingOut()
        try rig.replay(item)
        #expect(rig.playback.state(for: item.clientID) == .playing(progress: 0))
        #expect(rig.coordinator.current == .voiceMessage)

        await rig.letTheSendAnswer()

        let delivered = try #require(rig.delivered)
        #expect(rig.viewModel.messages.count == 2)
        #expect(delivered.clientID == item.clientID)
        #expect(rig.playback.state(for: item.clientID) == .idle)
        #expect(rig.playback.state(for: delivered.id) == .idle)
        #expect(rig.player.calls == [.play(try #require(item.voice).fileURL), .stop])
        #expect(rig.coordinator.current == nil)
        #expect(rig.outbox.items(for: ReplayRig.handle).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func aDeliveryEndsAPausedReplayToo() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let item = await rig.writeVoiceMessageThatIsStillGoingOut()
        try rig.replay(item)
        try rig.replay(item)
        #expect(rig.playback.state(for: item.clientID) == .paused(progress: 0))

        await rig.letTheSendAnswer()

        #expect(rig.viewModel.messages.count == 2)
        #expect(rig.playback.state(for: item.clientID) == .idle)
        #expect(rig.player.calls == [.play(try #require(item.voice).fileURL), .pause, .stop])
        #expect(rig.coordinator.current == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func aDeliveryNeverCutsAnotherMessageThatPlaysUnderItsOwnId() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let theirs = rig.theirVoiceMessage
        await rig.playTheirMessage(theirs)
        let item = await rig.writeVoiceMessageThatIsStillGoingOut()
        #expect(rig.playback.state(for: theirs.id) == .playing(progress: 0))

        await rig.letTheSendAnswer()

        #expect(rig.viewModel.messages.count == 2)
        #expect(rig.playback.state(for: theirs.id) == .playing(progress: 0))
        #expect(rig.playback.state(for: item.clientID) == .idle)
        #expect(rig.player.calls == [.play(rig.cache.url(forMessage: theirs.id))])
        #expect(rig.coordinator.current == .voiceMessage)
    }

    @Test(.timeLimit(.minutes(1)))
    func aDeliveryWithNoClientIDLeavesWhatPlays() async throws {
        let rig = ReplayRig(
            voiceSendResults: [.success(ChatMessage(body: "", fromViewer: true, voice: ChatVoice(durationMs: 3_000)))])
        await rig.openConversation()
        let item = await rig.writeVoiceMessageThatIsStillGoingOut()
        try rig.replay(item)

        await rig.letTheSendAnswer()

        // The message carries no client id, so it cannot be told from the replay's own: the replay is not its.
        let delivered = try #require(rig.delivered)
        #expect(delivered.clientID == nil)
        #expect(rig.playback.state(for: item.clientID) == .playing(progress: 0))
        #expect(rig.player.calls == [.play(try #require(item.voice).fileURL)])
    }

    @Test(.timeLimit(.minutes(1)))
    func aDeliveryWithNothingPlayingChangesNothing() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let item = await rig.writeVoiceMessageThatIsStillGoingOut()

        await rig.letTheSendAnswer()

        let delivered = try #require(rig.delivered)
        #expect(rig.viewModel.messages.count == 2)
        #expect(rig.playback.state(for: item.clientID) == .idle)
        #expect(rig.playback.state(for: delivered.id) == .idle)
        #expect(rig.player.calls.isEmpty)
        #expect(rig.coordinator.current == nil)
    }

    /// A replay that failed is not a turn, so `stop()` would end whichever message plays now: the one the person started
    /// after it. A delivery must leave that one alone.
    @Test(.timeLimit(.minutes(1)))
    func aDeliveryAfterAFailedReplayLeavesTheMessageThatPlaysNow() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let theirs = rig.theirVoiceMessage
        let item = await rig.writeVoiceMessageThatIsStillGoingOut()
        rig.player.refusesToPlay = true
        try rig.replay(item)
        #expect(rig.playback.state(for: item.clientID) == .failed)
        rig.player.refusesToPlay = false
        await rig.playTheirMessage(theirs)

        await rig.letTheSendAnswer()

        #expect(rig.viewModel.messages.count == 2)
        #expect(rig.playback.state(for: theirs.id) == .playing(progress: 0))
        #expect(rig.playback.state(for: item.clientID) == .failed)
        #expect(
            rig.player.calls == [
                .play(try #require(item.voice).fileURL), .play(rig.cache.url(forMessage: theirs.id)),
            ])
        #expect(rig.coordinator.current == .voiceMessage)
    }

    /// Without a playback (every conversation these tests built before voice messages) a delivery works as it always did.
    @Test(.timeLimit(.minutes(1)))
    func aConversationWithNoPlaybackStillTakesTheDelivery() async throws {
        let mine = message("mine", at: 1, fromViewer: true, clientID: UUID())
        let (viewModel, _, _) = await loadedSUT([], sendResults: [.success(mine)])
        viewModel.setVisible(true)
        viewModel.draft = "mine"
        viewModel.send()

        await waitUntil { viewModel.messages == [mine] }

        #expect(viewModel.messages == [mine])
    }

    // MARK: - Removing a message that was not sent ends its replay (R90)

    /// The screen offers Remove on a message that was not sent, and removing a voice item deletes its recording, so a replay
    /// of that recording ends first: nothing may play on with no bubble to show it, as with a delivery.
    @Test(.timeLimit(.minutes(1)))
    func removingAVoiceMessageThatWasNotSentEndsTheReplayOfItsOwnBubble() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let item = try await rig.writeVoiceMessageThatFailedToSend()
        try rig.replay(item)
        #expect(rig.playback.state(for: item.clientID) == .playing(progress: 0))
        #expect(rig.coordinator.current == .voiceMessage)

        rig.viewModel.remove(item)

        #expect(rig.playback.state(for: item.clientID) == .idle)
        #expect(rig.player.calls == [.play(try #require(item.voice).fileURL), .stop])
        #expect(rig.coordinator.current == nil)
        #expect(rig.outbox.items(for: ReplayRig.handle).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func removingAVoiceMessageThatWasNotSentEndsAPausedReplayToo() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let item = try await rig.writeVoiceMessageThatFailedToSend()
        try rig.replay(item)
        try rig.replay(item)
        #expect(rig.playback.state(for: item.clientID) == .paused(progress: 0))

        rig.viewModel.remove(item)

        #expect(rig.playback.state(for: item.clientID) == .idle)
        #expect(rig.player.calls == [.play(try #require(item.voice).fileURL), .pause, .stop])
        #expect(rig.coordinator.current == nil)
        #expect(rig.outbox.items(for: ReplayRig.handle).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func removingAVoiceMessageThatWasNotSentNeverCutsAnotherMessageThatPlaysUnderItsOwnId() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let theirs = rig.theirVoiceMessage
        await rig.playTheirMessage(theirs)
        let item = try await rig.writeVoiceMessageThatFailedToSend()
        #expect(rig.playback.state(for: theirs.id) == .playing(progress: 0))

        rig.viewModel.remove(item)

        #expect(rig.playback.state(for: theirs.id) == .playing(progress: 0))
        #expect(rig.player.calls == [.play(rig.cache.url(forMessage: theirs.id))])
        #expect(rig.coordinator.current == .voiceMessage)
        #expect(rig.outbox.items(for: ReplayRig.handle).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func removingAVoiceMessageThatWasNotSentWithNothingPlayingLeavesThePlayerAlone() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let item = try await rig.writeVoiceMessageThatFailedToSend()

        rig.viewModel.remove(item)

        #expect(rig.playback.state(for: item.clientID) == .idle)
        #expect(rig.player.calls.isEmpty)
        #expect(rig.coordinator.current == nil)
        #expect(rig.outbox.items(for: ReplayRig.handle).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func removingATextMessageThatWasNotSentLeavesTheMessageThatPlays() async throws {
        let rig = ReplayRig()
        await rig.openConversation()
        let theirs = rig.theirVoiceMessage
        await rig.playTheirMessage(theirs)
        let item = try await rig.writeTextMessageThatFailedToSend()

        rig.viewModel.remove(item)

        #expect(rig.playback.state(for: theirs.id) == .playing(progress: 0))
        #expect(rig.player.calls == [.play(rig.cache.url(forMessage: theirs.id))])
        #expect(rig.coordinator.current == .voiceMessage)
        #expect(rig.outbox.items(for: ReplayRig.handle).isEmpty)
    }
}

/// A conversation over the REAL playback and a fake player, with the voice message that is still going out: what a
/// replay and a delivery, or a removal, do to each other is read as the final state of the playback and the calls the
/// player got. Each rig makes its own folder and removes it when the test lets it go.
@MainActor
private final class ReplayRig {
    static let handle = "@alice"

    let repository: StubChatRepository
    let outbox: ChatOutbox
    let player = FakeVoicePlayer()
    let coordinator = ChatAudioCoordinator()
    let cache: ChatVoiceCache
    let playback: ChatVoicePlayback
    let viewModel: ChatConversationViewModel
    /// A voice message of the other person, as a loaded page holds it; older than anything the stub delivers.
    let theirVoiceMessage = ChatMessage(
        body: "", createdAt: Date(timeIntervalSince1970: 1_700_000_000), fromViewer: false,
        voice: ChatVoice(durationMs: 8_000))

    private let root = FileManager.default.temporaryDirectory.appending(
        path: "ReplayRig-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let gate = SignOutGate()

    init(voiceSendResults: [Result<ChatMessage, Error>] = []) {
        let repository = StubChatRepository(
            fetchResults: [
                .success(ChatMessagePage(items: [theirVoiceMessage], hasMore: false, canSend: true))
            ],
            voiceSendResults: voiceSendResults)
        let cache = ChatVoiceCache(directory: root.appending(path: "chat-voice", directoryHint: .isDirectory))
        let outbox = ChatOutbox(
            send: SendChatMessageUseCase(repository: repository),
            sendVoice: SendChatVoiceMessageUseCase(repository: repository),
            voiceFiles: cache,
            holdAwake: { _ in {} })
        let playback = ChatVoicePlayback(
            player: player, cache: cache, fetch: FetchChatVoiceAudioUseCase(repository: repository),
            coordinator: coordinator)
        self.repository = repository
        self.cache = cache
        self.outbox = outbox
        self.playback = playback
        viewModel = ChatConversationViewModel(
            handle: Self.handle,
            loadMessages: LoadChatMessagesUseCase(repository: repository),
            markRead: MarkChatReadUseCase(repository: repository),
            outbox: outbox,
            playback: playback,
            sleep: { _ in })
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// Loads the page (it holds their voice message) and shows the screen, so it hears what the outbox delivers.
    func openConversation() async {
        await viewModel.loadIfNeeded()
        viewModel.setVisible(true)
    }

    /// Writes a voice message and waits until its request is out and held: the item is in the outbox, not delivered.
    func writeVoiceMessageThatIsStillGoingOut() async -> ChatOutbox.Item {
        let gate = gate
        repository.beforeVoiceSendReturns = { _ in await gate.wait() }
        outbox.sendVoice(draft(), to: Self.handle)
        await UploaderKit.waitUntil { self.repository.voiceSends.count == 1 }
        return outbox.items(for: Self.handle)[0]
    }

    /// Writes a voice message whose send fails and waits until the outbox holds it as not sent: what the screen offers
    /// Remove on. Nothing holds the request back, so the failure comes at once.
    func writeVoiceMessageThatFailedToSend() async throws -> ChatOutbox.Item {
        repository.voiceSendResults = [.failure(ChatError.serverError(500))]
        outbox.sendVoice(draft(), to: Self.handle)
        return try await theItemThatWasNotSent()
    }

    /// The same for a text message.
    func writeTextMessageThatFailedToSend() async throws -> ChatOutbox.Item {
        repository.sendResults = [.failure(ChatError.serverError(500))]
        outbox.send("Hello", to: Self.handle)
        return try await theItemThatWasNotSent()
    }

    /// The outbox's item once it is not sent. A wait that gives up with no item, or with one in another state, fails the
    /// test here instead of trapping on an empty list.
    private func theItemThatWasNotSent() async throws -> ChatOutbox.Item {
        await UploaderKit.waitUntil {
            if case .failed = self.outbox.items(for: Self.handle).first?.state { return true }
            return false
        }
        let item = try #require(outbox.items(for: Self.handle).first)
        guard case .failed = item.state else {
            Issue.record("the item is not failed: \(item.state)")
            return item
        }
        return item
    }

    /// The server's answer comes in, the outbox delivers the message and the screen shows it.
    func letTheSendAnswer() async {
        await gate.open()
        await UploaderKit.waitUntil { self.delivered != nil }
    }

    /// The viewer's own message, once the screen has taken it.
    var delivered: ChatMessage? {
        viewModel.messages.first { $0.fromViewer }
    }

    /// A tap on the Play button of the unsent bubble: the replay of its local file under its client id.
    func replay(_ item: ChatOutbox.Item) throws {
        let voice = try #require(item.voice)
        playback.toggleLocal(file: voice.fileURL, key: item.clientID, durationMs: voice.durationMs)
    }

    /// A tap on the Play button of their message: it downloads and plays under its own id.
    func playTheirMessage(_ message: ChatMessage) async {
        await playback.toggle(messageID: message.id, handle: Self.handle, durationMs: message.voice?.durationMs ?? 0)
    }

    private func draft() -> ChatVoiceDraft {
        let file = root.appending(path: "recording-\(UUID().uuidString).m4a")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? Data("a recording".utf8).write(to: file)
        return ChatVoiceDraft(
            recording: ChatVoiceRecording(fileURL: file, durationMs: 3_000), transcript: "", language: nil)
    }
}

/// Counts the calls of `onUnreadChanged`.
private final class Counter {
    var count = 0
}

/// The durations an injected `sleep` was asked for.
private nonisolated final class Sleeps: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Duration] = []

    var durations: [Duration] { lock.withLock { recorded } }

    func record(_ duration: Duration) {
        lock.withLock { recorded.append(duration) }
    }
}

/// Lets the fetch hook reach the polling task it cancels.
private nonisolated final class PollingTask: @unchecked Sendable {
    var task: Task<Void, Never>?
}
