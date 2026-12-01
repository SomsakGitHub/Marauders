//
//  ChatUnreadViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatUnreadViewModelTests {
    private func makeSUT(
        unreadResults: [Result<Int, Error>] = [.success(0)]
    ) -> (ChatUnreadViewModel, StubChatRepository) {
        let repository = StubChatRepository(unreadResults: unreadResults)
        return (ChatUnreadViewModel(load: LoadChatUnreadCountUseCase(repository: repository)), repository)
    }

    /// Holds the request with call number `held` until the gate opens; every other request answers at once.
    private func hold(_ repository: StubChatRepository, call held: Int, on gate: SignOutGate) {
        repository.beforeUnreadReturns = { call in
            if call == held { await gate.wait() }
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        await UploaderKit.waitUntil(condition)
    }

    // MARK: - Refresh

    @Test func refreshSetsTheCount() async {
        let (viewModel, repository) = makeSUT(unreadResults: [.success(3)])
        #expect(viewModel.count == 0)

        await viewModel.refresh()

        #expect(viewModel.count == 3)
        #expect(repository.unreadFetchCount == 1)
    }

    @Test func aFailedRefreshKeepsTheCount() async {
        let (viewModel, repository) = makeSUT(unreadResults: [
            .success(2), .failure(ChatError.serverError(503)), .success(4),
        ])
        await viewModel.refresh()

        await viewModel.refresh()

        #expect(repository.unreadFetchCount == 2)
        #expect(viewModel.count == 2)

        // The failure leaves nothing behind: the next answer is applied.
        await viewModel.refresh()

        #expect(viewModel.count == 4)
    }

    @Test(.timeLimit(.minutes(1)))
    func anOlderAnswerIsDropped() async {
        // The first request is asked before the second and answers after it, with what was true before.
        let (viewModel, repository) = makeSUT(unreadResults: [.success(5), .success(1)])
        let gate = SignOutGate()
        hold(repository, call: 1, on: gate)

        let older = Task { await viewModel.refresh() }
        await waitUntil { repository.unreadFetchCount == 1 }
        await viewModel.refresh()
        #expect(viewModel.count == 1)

        await gate.open()
        await older.value

        #expect(viewModel.count == 1)
    }

    // MARK: - Set and reset (ruling R21a)

    @Test(.timeLimit(.minutes(1)))
    func aRefreshStillOutWhenTheInboxSetsTheCountIsDropped() async {
        let (viewModel, repository) = makeSUT(unreadResults: [.success(7)])
        let gate = SignOutGate()
        hold(repository, call: 1, on: gate)

        let refresh = Task { await viewModel.refresh() }
        await waitUntil { repository.unreadFetchCount == 1 }
        viewModel.set(2)
        #expect(viewModel.count == 2)

        await gate.open()
        await refresh.value

        #expect(viewModel.count == 2)

        // Setting the count does not close the door on the answers that come after it.
        await viewModel.refresh()

        #expect(viewModel.count == 7)
    }

    @Test(.timeLimit(.minutes(1)))
    func resetZeroesTheCountAndIgnoresALateAnswer() async {
        let (viewModel, repository) = makeSUT(unreadResults: [.success(4), .success(9)])
        await viewModel.refresh()
        #expect(viewModel.count == 4)
        let gate = SignOutGate()
        hold(repository, call: 2, on: gate)

        let late = Task { await viewModel.refresh() }
        await waitUntil { repository.unreadFetchCount == 2 }
        viewModel.reset()
        #expect(viewModel.count == 0)

        await gate.open()
        await late.value

        #expect(viewModel.count == 0)

        // The next viewer's own answers are applied.
        await viewModel.refresh()

        #expect(viewModel.count == 9)
    }
}
