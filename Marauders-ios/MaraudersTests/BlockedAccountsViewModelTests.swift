//
//  BlockedAccountsViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Observation
import Testing

@testable import Marauders

private let alice = BlockedAccount(handle: "@alice", avatarURL: URL(string: "https://example.com/alice.jpg"))
private let bob = BlockedAccount(handle: "@bob", avatarURL: nil)
private let carol = BlockedAccount(handle: "@Carol", avatarURL: nil)

/// The model of the Blocked accounts screen: the list it loads, what Unblock does to a row and to the accounts the app
/// hides, and an answer that lands after the viewer has changed.
@MainActor
struct BlockedAccountsViewModelTests {
    private struct Rig {
        let moderation: ModerationViewModel
        let viewModel: BlockedAccountsViewModel
        let blocks: StubUserBlockRepository
        let blocked: BlockedHandles
    }

    /// A model over a repository that answers as the test says, made the way the Settings row makes it.
    private func makeRig(
        list: [Result<[BlockedAccount], Error>] = [.success([])],
        unblocks: [Result<Void, Error>] = [.success(())]
    ) -> Rig {
        let repository = StubUserBlockRepository(setResults: unblocks, listResults: list)
        let handles = BlockedHandles()
        let moderation = ModerationViewModel(
            report: ReportContentUseCase(repository: StubReportRepository()),
            setBlock: SetUserBlockUseCase(repository: repository),
            loadBlocked: LoadBlockedAccountsUseCase(repository: repository),
            blocked: handles)
        return Rig(
            moderation: moderation, viewModel: moderation.makeBlockedAccountsViewModel(), blocks: repository,
            blocked: handles)
    }

    /// Waits, for up to five seconds, for what a task of the test has started.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private let loadFailure = String(localized: "Couldn't load this list")

    // MARK: - The list

    @Test func loadShowsTheAccountsInTheOrderGivenAndAsksOnce() async {
        let rig = makeRig(list: [.success([carol, alice, bob])])
        #expect(rig.viewModel.state == .idle)
        #expect(rig.viewModel.accounts.isEmpty)

        await rig.viewModel.loadIfNeeded()
        await rig.viewModel.loadIfNeeded()

        #expect(rig.viewModel.state == .loaded)
        #expect(rig.viewModel.accounts == [carol, alice, bob])
        #expect(rig.viewModel.errorMessage == nil)
        #expect(rig.blocks.listCallCount == 1, "a list that is showing is not asked for again")
    }

    @Test func noBlocksIsALoadedListWithNoRows() async {
        let rig = makeRig(list: [.success([])])

        await rig.viewModel.loadIfNeeded()

        #expect(rig.viewModel.state == .loaded)
        #expect(rig.viewModel.accounts.isEmpty)
        #expect(rig.viewModel.errorMessage == nil)
    }

    @Test(arguments: [
        ModerationError.serverError(503) as any Error, ModerationError.signInRequired, ModerationError.invalidResponse,
        URLError(.notConnectedToInternet),
    ])
    func aFailedLoadIsFailedAndReloadRecovers(_ error: any Error) async {
        let rig = makeRig(list: [.failure(error), .success([alice])])

        await rig.viewModel.loadIfNeeded()

        #expect(rig.viewModel.state == .failed(loadFailure))
        #expect(rig.viewModel.accounts.isEmpty)
        #expect(rig.blocks.listCallCount == 1)

        await rig.viewModel.reload()

        #expect(rig.viewModel.state == .loaded)
        #expect(rig.viewModel.accounts == [alice])
        #expect(rig.blocks.listCallCount == 2)
    }

    /// A list that is already showing stays on screen when the refresh fails, and says so; the next refresh clears the
    /// text.
    @Test func aFailedRefreshKeepsTheListAndSaysSo() async {
        let rig = makeRig(list: [
            .success([alice, bob]), .failure(URLError(.timedOut)), .success([bob]),
        ])
        await rig.viewModel.loadIfNeeded()

        await rig.viewModel.reload()

        #expect(rig.viewModel.state == .loaded)
        #expect(rig.viewModel.accounts == [alice, bob])
        #expect(rig.viewModel.errorMessage == loadFailure)

        await rig.viewModel.reload()

        #expect(rig.viewModel.accounts == [bob])
        #expect(rig.viewModel.errorMessage == nil)
    }

    /// SwiftUI cancels the task that loads when the viewer leaves the screen. That is not a failure: the screen is left
    /// waiting, so showing it again loads the list.
    @Test(.timeLimit(.minutes(1)))
    func aLoadThatWasCancelledHasNotFailed() async {
        let rig = makeRig(list: [.failure(URLError(.cancelled)), .success([alice])])
        let request = Gate()
        rig.blocks.beforeListReturns = { call in
            if call == 1 { await request.wait() }
        }
        let viewModel = rig.viewModel

        let loading = Task { await viewModel.loadIfNeeded() }
        await waitUntil { rig.blocks.listCallCount == 1 }
        #expect(rig.blocks.listCallCount == 1, "the request is out")
        loading.cancel()
        await request.open()
        await loading.value

        #expect(viewModel.state == .idle)
        #expect(viewModel.errorMessage == nil)

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.accounts == [alice])
    }

    // MARK: - Unblock

    @Test func unblockRemovesTheRowAndShowsTheAccountAgain() async {
        let rig = makeRig(list: [.success([alice, bob])])
        await rig.viewModel.loadIfNeeded()
        rig.blocked.hide("@alice")
        rig.blocked.hide("@bob")

        await rig.viewModel.unblock(alice)

        #expect(rig.viewModel.accounts == [bob])
        #expect(!rig.blocked.isHidden("@alice"), "an account that is not blocked any more is not hidden")
        #expect(rig.blocked.isHidden("@bob"))
        #expect(rig.viewModel.errorMessage == nil)
        #expect(rig.blocks.setCalls.map(\.blocked) == [false])
        #expect(rig.blocks.setCalls.map(\.handle) == ["@alice"])
        #expect(!rig.viewModel.isUnblocking(alice))
    }

    /// The account is gone, or there is no block to take back: either way no block is left, so the row goes.
    @Test func anUnblockAnsweredNotFoundRemovesTheRowToo() async {
        let rig = makeRig(list: [.success([alice, bob])], unblocks: [.failure(ModerationError.notFound)])
        await rig.viewModel.loadIfNeeded()
        rig.blocked.hide("@alice")

        await rig.viewModel.unblock(alice)

        #expect(rig.viewModel.accounts == [bob])
        #expect(!rig.blocked.isHidden("@alice"))
        #expect(rig.viewModel.errorMessage == nil, "not a failure to the person")
    }

    @Test(arguments: [
        ModerationError.serverError(503) as any Error, ModerationError.rateLimited, ModerationError.signInRequired,
        ModerationError.refused, ModerationError.invalidResponse, URLError(.notConnectedToInternet),
    ])
    func anUnblockThatFailsKeepsTheRowAndSaysSo(_ error: any Error) async {
        let rig = makeRig(list: [.success([alice, bob])], unblocks: [.failure(error)])
        await rig.viewModel.loadIfNeeded()
        rig.blocked.hide("@alice")
        let handle = alice.handle

        await rig.viewModel.unblock(alice)

        #expect(rig.viewModel.accounts == [alice, bob])
        #expect(rig.viewModel.state == .loaded)
        #expect(rig.blocked.isHidden("@alice"), "the block is still there")
        #expect(rig.viewModel.errorMessage == String(localized: "Couldn't unblock \(handle). Please try again."))
        #expect(rig.blocks.setCalls.count == 1)
        #expect(!rig.viewModel.isUnblocking(alice), "the row can be tried again")
    }

    @Test func theNextUnblockClearsTheMessageOfTheLast() async {
        let rig = makeRig(
            list: [.success([alice, bob])], unblocks: [.failure(ModerationError.serverError(503)), .success(())])
        await rig.viewModel.loadIfNeeded()
        await rig.viewModel.unblock(alice)
        #expect(rig.viewModel.errorMessage != nil)

        await rig.viewModel.unblock(alice)

        #expect(rig.viewModel.errorMessage == nil)
        #expect(rig.viewModel.accounts == [bob])
        #expect(rig.blocks.setCalls.count == 2)
    }

    /// One tap is one request, however the handle is spelled: the answer to the first removes the row.
    @Test(.timeLimit(.minutes(1)))
    func aSecondTapWhileOneIsOutSendsNothing() async {
        let rig = makeRig(list: [.success([alice, bob])])
        await rig.viewModel.loadIfNeeded()
        let request = Gate()
        rig.blocks.beforeSetReturns = { call in
            if call == 1 { await request.wait() }
        }
        let viewModel = rig.viewModel

        let first = Task { await viewModel.unblock(alice) }
        await waitUntil { rig.blocks.setCalls.count == 1 }
        #expect(rig.blocks.setCalls.count == 1, "the request is out")
        #expect(viewModel.isUnblocking(alice))

        await viewModel.unblock(alice)
        await viewModel.unblock(BlockedAccount(handle: "@ALICE", avatarURL: nil))

        #expect(rig.blocks.setCalls.count == 1, "the taps made meanwhile sent nothing")
        #expect(viewModel.accounts == [alice, bob], "and the row stays until the answer")

        await request.open()
        await first.value

        #expect(viewModel.accounts == [bob])
        #expect(rig.blocks.setCalls.count == 1)
        #expect(!viewModel.isUnblocking(alice))
    }

    /// The tap that is ignored is a second one for the same account; another account's Unblock goes through at once.
    @Test(.timeLimit(.minutes(1)))
    func anotherAccountCanBeUnblockedWhileOneIsOut() async {
        let rig = makeRig(list: [.success([alice, bob])])
        await rig.viewModel.loadIfNeeded()
        let request = Gate()
        rig.blocks.beforeSetReturns = { call in
            if call == 1 { await request.wait() }
        }
        let viewModel = rig.viewModel

        let first = Task { await viewModel.unblock(alice) }
        await waitUntil { rig.blocks.setCalls.count == 1 }

        await viewModel.unblock(bob)

        #expect(rig.blocks.setCalls.map(\.handle) == ["@alice", "@bob"])
        #expect(viewModel.accounts == [alice])

        await request.open()
        await first.value

        #expect(viewModel.accounts.isEmpty)
    }

    // MARK: - An answer that lands after a reset

    /// A list that was asked for when the viewer signed out is the viewer's before, whatever the answer: it fills
    /// nothing and says nothing. The screen of the viewer after asks for its own.
    @Test(
        .timeLimit(.minutes(1)),
        arguments: [Result<[BlockedAccount], Error>.success([alice]), .failure(ModerationError.serverError(503))])
    func aLoadAnsweredAfterAResetChangesNothing(_ answer: Result<[BlockedAccount], Error>) async {
        let rig = makeRig(list: [answer, .success([bob])])
        let request = Gate()
        rig.blocks.beforeListReturns = { call in
            if call == 1 { await request.wait() }
        }
        let viewModel = rig.viewModel

        let loading = Task { await viewModel.loadIfNeeded() }
        await waitUntil { rig.blocks.listCallCount == 1 }
        #expect(rig.blocks.listCallCount == 1, "the request is out")
        rig.moderation.reset()
        await request.open()
        await loading.value

        #expect(viewModel.accounts.isEmpty, "the viewer before's list is not shown")
        #expect(viewModel.state == .loading)
        #expect(viewModel.errorMessage == nil)

        // The next viewer's screen loads its own list.
        let next = rig.moderation.makeBlockedAccountsViewModel()
        await next.loadIfNeeded()
        #expect(next.state == .loaded)
        #expect(next.accounts == [bob])
    }

    /// The same for a refresh of a list that is showing: the rows stay as they were and no text is set.
    @Test(
        .timeLimit(.minutes(1)),
        arguments: [Result<[BlockedAccount], Error>.success([carol]), .failure(ModerationError.serverError(503))])
    func aRefreshAnsweredAfterAResetChangesNothing(_ answer: Result<[BlockedAccount], Error>) async {
        let rig = makeRig(list: [.success([alice, bob]), answer, .success([bob])])
        let viewModel = rig.viewModel
        await viewModel.loadIfNeeded()
        let request = Gate()
        rig.blocks.beforeListReturns = { call in
            if call == 2 { await request.wait() }
        }

        let refreshing = Task { await viewModel.reload() }
        await waitUntil { rig.blocks.listCallCount == 2 }
        #expect(rig.blocks.listCallCount == 2, "the request is out")
        rig.moderation.reset()
        await request.open()
        await refreshing.value

        #expect(viewModel.accounts == [alice, bob], "the answer replaced nothing")
        #expect(viewModel.state == .loaded)
        #expect(viewModel.errorMessage == nil)

        let next = rig.moderation.makeBlockedAccountsViewModel()
        await next.loadIfNeeded()
        #expect(next.accounts == [bob])
    }

    /// An unblock that was out when the viewer signed out is the viewer's before: whatever the answer, it does not show
    /// the account again to the next viewer, who may have blocked the same person, and it says nothing. The next
    /// viewer's own unblock goes through.
    @Test(
        .timeLimit(.minutes(1)),
        arguments: [
            Result<Void, Error>.success(()), .failure(ModerationError.notFound),
            .failure(ModerationError.serverError(503)),
        ])
    func anUnblockAnsweredAfterAResetChangesNothing(_ answer: Result<Void, Error>) async {
        let rig = makeRig(list: [.success([alice, bob])], unblocks: [answer, .success(())])
        let viewModel = rig.viewModel
        await viewModel.loadIfNeeded()
        rig.blocked.hide("@alice")
        let request = Gate()
        rig.blocks.beforeSetReturns = { call in
            if call == 1 { await request.wait() }
        }

        let unblocking = Task { await viewModel.unblock(alice) }
        await waitUntil { rig.blocks.setCalls.count == 1 }
        #expect(rig.blocks.setCalls.count == 1, "the request is out")
        rig.moderation.reset()
        // The next viewer blocks the same person.
        rig.blocked.hide("@alice")
        await request.open()
        await unblocking.value

        #expect(rig.blocked.isHidden("@alice"), "the next viewer's block is still in force")
        #expect(viewModel.accounts == [alice, bob], "the viewer before's rows are untouched")
        #expect(viewModel.errorMessage == nil)

        // The next viewer's own screen and its own unblock.
        let next = rig.moderation.makeBlockedAccountsViewModel()
        await next.loadIfNeeded()
        await next.unblock(alice)
        #expect(next.accounts == [bob])
        #expect(!rig.blocked.isHidden("@alice"))
        #expect(next.errorMessage == nil)
    }

    // MARK: - A screen that outlives its viewer

    /// Settings keeps the screen up when the viewer signs out, so the screen closes itself: the model says whether it
    /// is still the viewer's, in a way that updates a view that reads it.
    @Test func theScreenIsToldWhenItsViewerIsGone() {
        let rig = makeRig()
        let told = Flag()
        #expect(rig.viewModel.viewerIsCurrent)
        withObservationTracking {
            _ = rig.viewModel.viewerIsCurrent
        } onChange: {
            told.raise()
        }

        rig.moderation.reset()

        #expect(told.isRaised, "a view that read it is updated")
        #expect(!rig.viewModel.viewerIsCurrent)
        #expect(rig.moderation.makeBlockedAccountsViewModel().viewerIsCurrent, "the next viewer's screen is theirs")
    }

    /// A screen that stays up after a sign-out asks for nothing: the request would go out under the next viewer's
    /// session.
    @Test func aModelOfAViewerWhoIsGoneAsksForNoList() async {
        let rig = makeRig(list: [.success([alice])])
        rig.moderation.reset()

        await rig.viewModel.loadIfNeeded()
        await rig.viewModel.reload()

        #expect(rig.blocks.listCallCount == 0, "nothing is sent under the next viewer's session")
        #expect(rig.viewModel.state == .idle)
        #expect(rig.viewModel.accounts.isEmpty)
        #expect(rig.viewModel.errorMessage == nil)
    }

    /// Its Unblock sends nothing either: it would unblock the account for the next viewer, who did not ask.
    @Test func aModelOfAViewerWhoIsGoneSendsNoUnblock() async {
        let rig = makeRig(list: [.success([alice, bob])])
        await rig.viewModel.loadIfNeeded()
        rig.moderation.reset()
        // The next viewer has blocked the same person.
        rig.blocked.hide("@alice")

        await rig.viewModel.unblock(alice)

        #expect(rig.blocks.setCalls.isEmpty, "an unblock under the next viewer's session would be theirs")
        #expect(rig.blocked.isHidden("@alice"), "the next viewer's block is still in force")
        #expect(rig.viewModel.accounts == [alice, bob])
        #expect(rig.viewModel.errorMessage == nil)
    }
}

/// Raised by a closure that may run anywhere, read by the test.
private final class Flag: @unchecked Sendable {
    private(set) var isRaised = false

    func raise() { isRaised = true }
}

/// Holds a stubbed request in flight until the test lets it go.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }
}
