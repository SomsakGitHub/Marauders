//
//  FollowListViewModelTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct FollowListViewModelTests {
    private static let handle = "@alice"

    private func entry(_ handle: String, followedByViewer: Bool = false) -> FollowListEntry {
        FollowListEntry(handle: handle, avatarURL: nil, followedByViewer: followedByViewer, isViewer: false)
    }

    private func entries(count: Int, prefix: String = "user") -> [FollowListEntry] {
        (0..<count).map { entry("@\(prefix)\($0)") }
    }

    private func page(_ entries: [FollowListEntry], nextCursor: String? = nil) -> FollowListPage {
        FollowListPage(entries: entries, nextCursor: nextCursor)
    }

    private func makeSUT(
        kind: FollowListKind = .followers,
        fetchResults: [Result<FollowListPage, Error>] = [.success(FollowListPage(entries: [], nextCursor: nil))]
    ) -> (FollowListViewModel, StubFollowListRepository) {
        let repository = StubFollowListRepository(fetchResults: fetchResults)
        let viewModel = FollowListViewModel(
            handle: Self.handle,
            kind: kind,
            loadList: LoadFollowListUseCase(repository: repository)
        )
        return (viewModel, repository)
    }

    /// A model that has loaded `first`, with the Worker's cursor "c1" when `hasMore`, and whose later answers are `then`.
    private func loadedSUT(
        _ first: [FollowListEntry],
        hasMore: Bool = true,
        then: [Result<FollowListPage, Error>] = []
    ) async -> (FollowListViewModel, StubFollowListRepository) {
        let firstPage: Result<FollowListPage, Error> = .success(page(first, nextCursor: hasMore ? "c1" : nil))
        let (viewModel, repository) = makeSUT(fetchResults: [firstPage] + then)
        await viewModel.loadIfNeeded()
        return (viewModel, repository)
    }

    // MARK: - Loading

    @Test func loadShowsTheFirstPage() async {
        let rows = [entry("@bob"), entry("@carol", followedByViewer: true)]
        let (viewModel, repository) = makeSUT(kind: .following, fetchResults: [.success(page(rows))])
        #expect(viewModel.state == .idle)

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.entries == rows)
        #expect(!viewModel.hasMore)
        #expect(!viewModel.needsSignIn)
        #expect(repository.fetches.count == 1)
        #expect(repository.fetches.first?.handle == "@alice")
        #expect(repository.fetches.first?.kind == .following)
        #expect(repository.fetches.first?.cursor == nil)
        #expect(repository.fetches.first?.limit == FollowListRules.pageSize)
    }

    @Test func anAccountWithoutFollowersLoadsAsEmpty() async {
        let (viewModel, _) = makeSUT()

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.entries.isEmpty)
        #expect(!viewModel.hasMore)
    }

    @Test func loadIfNeededOnlyLoadsOnce() async {
        let (viewModel, repository) = makeSUT()

        await viewModel.loadIfNeeded()
        await viewModel.loadIfNeeded()

        #expect(repository.fetches.count == 1)
    }

    @Test func reloadReplacesTheListWithTheFirstPage() async {
        let (viewModel, repository) = await loadedSUT(entries(count: 3), then: [.success(page([entry("@new")]))])

        await viewModel.reload()

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.cursor == nil)
        #expect(viewModel.entries == [entry("@new")])
        #expect(!viewModel.hasMore)
        #expect(viewModel.state == .loaded)
    }

    // MARK: - Failures

    @Test(
        arguments: [
            (FollowListError.notFound, "This profile is no longer available"),
            (FollowListError.rateLimited, "Too many requests, try again in a moment"),
            (FollowListError.serverError(500), "Couldn't load this list"),
            (FollowListError.invalidResponse, "Couldn't load this list"),
            (URLError(.notConnectedToInternet), "Couldn't load this list"),
        ] as [(any Error, String)])
    func aFailedFirstLoadShowsTheRightMessage(error: any Error, message: String) async {
        let (viewModel, _) = makeSUT(fetchResults: [.failure(error)])

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .failed(message))
        #expect(!viewModel.needsSignIn)
        #expect(viewModel.entries.isEmpty)
    }

    @Test func aRejectedSessionAsksToSignIn() async {
        let (viewModel, _) = makeSUT(fetchResults: [.failure(FollowListError.signInRequired)])

        await viewModel.loadIfNeeded()

        #expect(viewModel.needsSignIn)
        #expect(viewModel.state == .failed("Sign in required"))
    }

    @Test func aFailedLoadCanBeRetried() async {
        let (viewModel, repository) = makeSUT(fetchResults: [
            .failure(FollowListError.signInRequired),
            .success(page([entry("@bob")])),
        ])
        await viewModel.loadIfNeeded()
        #expect(viewModel.needsSignIn)

        await viewModel.reload()

        #expect(viewModel.state == .loaded)
        #expect(!viewModel.needsSignIn)
        #expect(viewModel.entries == [entry("@bob")])
        #expect(repository.fetches.count == 2)
    }

    @Test func aFailedRefreshKeepsTheListOnScreen() async {
        let rows = entries(count: 3)
        let (viewModel, _) = await loadedSUT(rows, then: [.failure(FollowListError.serverError(500))])

        await viewModel.reload()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.entries == rows)
        #expect(viewModel.hasMore)
        #expect(!viewModel.needsSignIn)
    }

    @Test func aRejectedSessionDuringARefreshAsksToSignInAndKeepsTheRows() async {
        let rows = entries(count: 3)
        let (viewModel, _) = await loadedSUT(rows, then: [.failure(FollowListError.signInRequired)])

        await viewModel.reload()

        #expect(viewModel.needsSignIn)
        #expect(viewModel.state == .loaded)
        #expect(viewModel.entries == rows)
    }

    // MARK: - Paging

    @Test func aRowNearTheEndLoadsTheNextPageWithTheWorkersCursor() async {
        let first = entries(count: 30)
        let (viewModel, repository) = await loadedSUT(first, then: [.success(page(entries(count: 30, prefix: "next")))])

        await viewModel.loadMoreIfNeeded(currentItem: first[25])

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.cursor == "c1")
        #expect(repository.fetches.last?.limit == FollowListRules.pageSize)
        #expect(viewModel.entries.count == 60)
        #expect(!viewModel.hasMore)
        #expect(!viewModel.isLoadingMore)
    }

    @Test func aRowFarFromTheEndLoadsNothing() async {
        let first = entries(count: 30)
        let (viewModel, repository) = await loadedSUT(first)

        await viewModel.loadMoreIfNeeded(currentItem: first[24])

        #expect(repository.fetches.count == 1)
        #expect(viewModel.entries.count == 30)
    }

    @Test func nothingLoadsMoreBeforeTheFirstPageIsIn() async {
        let (viewModel, repository) = makeSUT()

        await viewModel.loadMoreIfNeeded(currentItem: entry("@bob"))

        #expect(repository.fetches.isEmpty)
    }

    @Test func theLastPageEndsTheList() async {
        let first = entries(count: 30)
        let (viewModel, repository) = await loadedSUT(first, hasMore: false)
        #expect(!viewModel.hasMore)

        await viewModel.loadMoreIfNeeded(currentItem: first[29])

        #expect(repository.fetches.count == 1)
    }

    @Test func aPageThatRepeatsRowsAddsOnlyTheNewOnes() async {
        let first = entries(count: 29) + [entry("@bob")]
        let (viewModel, _) = await loadedSUT(first, then: [.success(page([entry("@Bob"), entry("@new")]))])

        await viewModel.loadMoreIfNeeded(currentItem: first[29])

        #expect(viewModel.entries.count == 31)
        #expect(viewModel.entries.last?.handle == "@new")
        #expect(viewModel.entries.filter { $0.id == "@bob" }.count == 1)
    }

    @Test func aWorkerThatRepeatsTheCursorEndsTheList() async {
        let first = entries(count: 30)
        let (viewModel, _) = await loadedSUT(first, then: [.success(page([entry("@new")], nextCursor: "c1"))])

        await viewModel.loadMoreIfNeeded(currentItem: first[29])

        #expect(viewModel.entries.count == 31)
        #expect(!viewModel.hasMore)
    }

    @Test func aFailedPageWaitsForTryAgain() async {
        let first = entries(count: 30)
        let (viewModel, repository) = await loadedSUT(
            first,
            then: [
                .failure(FollowListError.serverError(500)),
                .success(page([entry("@new")])),
            ])

        await viewModel.loadMoreIfNeeded(currentItem: first[29])

        #expect(viewModel.loadMoreFailed)
        #expect(!viewModel.isLoadingMore)
        #expect(viewModel.state == .loaded)
        #expect(viewModel.entries.count == 30)
        #expect(repository.fetches.count == 2)

        // Scrolling to the same row again does not ask again: only Try Again does.
        await viewModel.loadMoreIfNeeded(currentItem: first[29])
        #expect(repository.fetches.count == 2)

        await viewModel.retryLoadMore()

        #expect(!viewModel.loadMoreFailed)
        #expect(repository.fetches.count == 3)
        #expect(repository.fetches.last?.cursor == "c1")
        #expect(viewModel.entries.count == 31)
    }

    @Test func aRejectedSessionOnALaterPageAsksToSignIn() async {
        let first = entries(count: 30)
        let (viewModel, _) = await loadedSUT(first, then: [.failure(FollowListError.signInRequired)])

        await viewModel.loadMoreIfNeeded(currentItem: first[29])

        #expect(viewModel.loadMoreFailed)
        #expect(viewModel.needsSignIn)
        #expect(viewModel.entries.count == 30)
    }

    @Test func aRowAppearingDuringARefreshLoadsNoPage() async {
        let first = entries(count: 30)
        let (viewModel, repository) = await loadedSUT(
            first, then: [.success(page(entries(count: 30, prefix: "fresh"), nextCursor: "c2"))])
        repository.beforeFetchReturns = { [viewModel] count in
            guard count == 2 else { return }
            // The refresh is out, and a row near the end of the old list appears.
            await viewModel.loadMoreIfNeeded(currentItem: first[29])
        }

        await viewModel.reload()

        #expect(repository.fetches.count == 2)
        #expect(viewModel.entries.count == 30)
        #expect(viewModel.entries.first?.handle == "@fresh0")
    }

    // MARK: - Answers that arrive late

    @Test func anOlderAnswerIsDroppedAfterARefresh() async {
        let (viewModel, repository) = makeSUT(fetchResults: [
            .success(page([entry("@old")])),
            .success(page([entry("@fresh")])),
        ])
        repository.beforeFetchReturns = { [viewModel] count in
            guard count == 1 else { return }
            // The first request is still out when a refresh starts and finishes.
            await viewModel.reload()
        }

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.entries == [entry("@fresh")])
        #expect(repository.fetches.count == 2)
    }

    @Test func aRefreshDuringAPageRequestDropsThatPage() async {
        let first = entries(count: 30)
        let (viewModel, repository) = await loadedSUT(
            first,
            then: [
                .success(page([entry("@stalePage")], nextCursor: "c2")),
                .success(page([entry("@fresh")])),
            ])
        repository.beforeFetchReturns = { [viewModel] count in
            guard count == 2 else { return }
            // The next page is out when the viewer pulls to refresh.
            await viewModel.reload()
        }

        await viewModel.loadMoreIfNeeded(currentItem: first[29])

        #expect(viewModel.entries == [entry("@fresh")])
        #expect(!viewModel.hasMore)
        #expect(!viewModel.isLoadingMore)
        #expect(viewModel.state == .loaded)
    }

    @Test func aSessionChangeDropsAnAnswerInFlight() async {
        let (viewModel, repository) = makeSUT(fetchResults: [.success(page([entry("@old")]))])
        repository.beforeFetchReturns = { [viewModel] _ in
            await MainActor.run { viewModel.resetForSessionChange() }
        }

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .idle)
        #expect(viewModel.entries.isEmpty)
        #expect(!viewModel.hasMore)
    }

    /// SwiftUI cancels the task that started a load when the viewer leaves the tab, and the HTTP client reports that as a
    /// transport error. A load that was only cancelled has not failed: showing the tab again asks again.
    @Test func aLoadCancelledWhileItsFirstPageIsOutGoesBackToWaiting() async {
        let (viewModel, repository) = makeSUT(fetchResults: [
            .failure(HTTPClientError.transport("cancelled")),
            .success(page([entry("@bob")])),
        ])
        let load = LoadTask()
        repository.beforeFetchReturns = { count in
            if count == 1 { load.task?.cancel() }
        }
        load.task = Task { await viewModel.loadIfNeeded() }
        await load.task?.value

        #expect(viewModel.state == .idle)
        #expect(viewModel.entries.isEmpty)

        await viewModel.loadIfNeeded()

        #expect(viewModel.state == .loaded)
        #expect(viewModel.entries == [entry("@bob")])
        #expect(repository.fetches.count == 2)
    }

    @Test func aPageRequestCancelledWhileItIsOutIsNotAFailure() async {
        let first = entries(count: 30)
        let (viewModel, repository) = await loadedSUT(
            first,
            then: [
                .failure(HTTPClientError.transport("cancelled")),
                .success(page([entry("@more")])),
            ])
        let load = LoadTask()
        repository.beforeFetchReturns = { count in
            if count == 2 { load.task?.cancel() }
        }
        load.task = Task { await viewModel.loadMoreIfNeeded(currentItem: first[29]) }
        await load.task?.value

        #expect(!viewModel.loadMoreFailed)
        #expect(!viewModel.isLoadingMore)
        #expect(viewModel.hasMore)

        await viewModel.loadMoreIfNeeded(currentItem: first[29])

        #expect(viewModel.entries.last == entry("@more"))
        #expect(repository.fetches.count == 3)
    }

    @Test func resetForSessionChangeEmptiesTheList() async {
        let (viewModel, repository) = await loadedSUT(entries(count: 3), then: [.success(page([entry("@again")]))])

        viewModel.resetForSessionChange()

        #expect(viewModel.state == .idle)
        #expect(viewModel.entries.isEmpty)
        #expect(!viewModel.hasMore)
        #expect(!viewModel.needsSignIn)
        #expect(!viewModel.loadMoreFailed)
        #expect(!viewModel.isLoadingMore)

        await viewModel.loadIfNeeded()

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.cursor == nil)
        #expect(viewModel.entries == [entry("@again")])
    }

    @Test func resetForSessionChangeClearsTheSignInPrompt() async {
        let (viewModel, _) = makeSUT(fetchResults: [.failure(FollowListError.signInRequired)])
        await viewModel.loadIfNeeded()
        #expect(viewModel.needsSignIn)

        viewModel.resetForSessionChange()

        #expect(!viewModel.needsSignIn)
        #expect(viewModel.state == .idle)
    }

    // MARK: - People the viewer blocked

    /// A model over `rows`, loaded, that reads `blocked`: the set the screens share. With `hasMore` the Worker holds a
    /// page after them (cursor "c1"), and `then` is what it answers to the next requests.
    private func loadedSUT(
        _ rows: [FollowListEntry], blocked: BlockedHandles?, hasMore: Bool = false,
        then: [Result<FollowListPage, Error>] = []
    ) async -> (FollowListViewModel, StubFollowListRepository) {
        let first: Result<FollowListPage, Error> = .success(page(rows, nextCursor: hasMore ? "c1" : nil))
        let repository = StubFollowListRepository(fetchResults: [first] + then)
        let viewModel = FollowListViewModel(
            handle: Self.handle, kind: .followers, loadList: LoadFollowListUseCase(repository: repository),
            blocked: blocked)
        await viewModel.loadIfNeeded()
        return (viewModel, repository)
    }

    @Test func visibleEntriesLeaveOutWhomTheViewerBlockedAndHaveThemBackOnceUnblocked() async {
        let rows = [entry("@bob"), entry("@carol"), entry("@dave")]
        let blocked = BlockedHandles()
        let (viewModel, _) = await loadedSUT(rows, blocked: blocked)
        #expect(viewModel.visibleEntries == rows)

        blocked.hide("@carol")

        #expect(viewModel.visibleEntries == [rows[0], rows[2]])
        #expect(viewModel.entries == rows, "the loaded rows are the Worker's; only what is shown changes")

        blocked.unhide("@carol")

        #expect(viewModel.visibleEntries == rows)
    }

    /// A row's handle and the blocked one are the same account whatever their spelling.
    @Test(arguments: [("@Carol", "@carol"), ("@carol", "@CAROL"), ("@carol", "carol")])
    func visibleEntriesCompareHandlesTheWayTheWorkerStoresThem(rowHandle: String, blockedHandle: String) async {
        let rows = [entry("@bob"), entry(rowHandle)]
        let blocked = BlockedHandles()
        let (viewModel, _) = await loadedSUT(rows, blocked: blocked)

        blocked.hide(blockedHandle)

        #expect(viewModel.visibleEntries == [rows[0]])
    }

    @Test func withoutTheBlockedHandlesEveryEntryIsVisible() async {
        let rows = [entry("@bob"), entry("@carol")]
        let (viewModel, _) = await loadedSUT(rows, blocked: nil)

        #expect(viewModel.visibleEntries == viewModel.entries)
        #expect(viewModel.visibleEntries == rows)
    }

    /// The list was asked for before the block, and its answer lands after it: the person is still left out.
    @Test func aPageThatLandsAfterABlockStillLeavesThePersonOut() async {
        let blocked = BlockedHandles()
        let repository = StubFollowListRepository(fetchResults: [.success(page([entry("@bob"), entry("@carol")]))])
        let viewModel = FollowListViewModel(
            handle: Self.handle, kind: .followers, loadList: LoadFollowListUseCase(repository: repository),
            blocked: blocked)
        repository.beforeFetchReturns = { _ in
            await MainActor.run { blocked.hide("@carol") }
        }

        await viewModel.loadIfNeeded()

        #expect(viewModel.entries.map(\.handle) == ["@bob", "@carol"])
        #expect(viewModel.visibleEntries.map(\.handle) == ["@bob"])
    }

    /// The screen draws `visibleEntries`, so the rows it shows decide when the next page is asked for. Here every row
    /// loaded after the last one the viewer can see is blocked, more of them than the distance that triggers a page: over
    /// `entries` no row on screen would ever be near enough, and the list would stop at the last row shown.
    @Test func theLastRowShownAsksForTheNextPageWhenTheRowsLoadedAfterItAreBlocked() async {
        let shown = entries(count: 20)
        let amongThem = entries(count: 2, prefix: "blockedAmong")
        let atTheEnd = entries(count: FollowListRules.prefetchDistance + 1, prefix: "blockedAtTheEnd")
        let nextPage = entries(count: 3, prefix: "next")
        let blocked = BlockedHandles()
        for row in amongThem + atTheEnd { blocked.hide(row.handle) }
        // The loaded rows: one blocked account first, one after the tenth row shown, and the run at the end.
        var loaded = shown + atTheEnd
        loaded.insert(amongThem[1], at: 10)
        loaded.insert(amongThem[0], at: 0)
        let (viewModel, repository) = await loadedSUT(
            loaded, blocked: blocked, hasMore: true, then: [.success(page(nextPage))])
        #expect(viewModel.visibleEntries == shown)

        // The sixth row from the end of what is shown is one too far, though the two blocked rows before it put its place
        // among the loaded rows at 16.
        await viewModel.loadMoreIfNeeded(currentItem: shown[14])
        #expect(repository.fetches.count == 1)

        await viewModel.loadMoreIfNeeded(currentItem: shown[19])

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.cursor == "c1")
        #expect(viewModel.visibleEntries == shown + nextPage)
        #expect(!viewModel.hasMore)
    }

    // MARK: - Every row loaded is one the viewer blocked

    /// `count` rows whose accounts the viewer has blocked.
    private func blockedRows(_ count: Int, prefix: String, in blocked: BlockedHandles) -> [FollowListEntry] {
        let rows = entries(count: count, prefix: prefix)
        for row in rows { blocked.hide(row.handle) }
        return rows
    }

    /// With every row loaded blocked no row is on screen, so none appears to ask for the next page, and the list would
    /// say "No followers yet" while the Worker holds more. The screen asks for the page itself.
    @Test func aListWhoseLoadedRowsAreAllBlockedAsksForTheNextPageWithTheWorkersCursor() async {
        let blocked = BlockedHandles()
        let hidden = blockedRows(3, prefix: "hidden", in: blocked)
        let shown = entries(count: 2, prefix: "shown")
        let (viewModel, repository) = await loadedSUT(
            hidden, blocked: blocked, hasMore: true, then: [.success(page(shown))])
        #expect(viewModel.visibleEntries.isEmpty)
        #expect(viewModel.hasMore)
        #expect(!viewModel.isEmpty, "the Worker holds more: this is not the end of an empty list")

        await viewModel.loadMoreWhileNothingIsShown()

        #expect(repository.fetches.count == 2)
        #expect(repository.fetches.last?.cursor == "c1")
        #expect(viewModel.visibleEntries == shown)
        #expect(!viewModel.isEmpty)
    }

    /// Page after page can be all blocked: it asks again with each new cursor, and stops at the first page that shows a row.
    @Test func itKeepsAskingWhilePageAfterPageIsBlockedAndStopsAtTheFirstThatShowsARow() async {
        let blocked = BlockedHandles()
        let first = blockedRows(2, prefix: "first", in: blocked)
        let second = blockedRows(2, prefix: "second", in: blocked)
        let third = blockedRows(2, prefix: "third", in: blocked)
        let shown = entries(count: 2, prefix: "shown")
        let (viewModel, repository) = await loadedSUT(
            first, blocked: blocked, hasMore: true,
            then: [
                .success(page(second, nextCursor: "c2")),
                .success(page(third, nextCursor: "c3")),
                .success(page(shown, nextCursor: "c4")),
            ])

        await viewModel.loadMoreWhileNothingIsShown()

        #expect(repository.fetches.map(\.cursor) == [nil, "c1", "c2", "c3"])
        #expect(viewModel.visibleEntries == shown)
        #expect(viewModel.hasMore, "the Worker still holds a page after the one that showed a row")
    }

    /// The list that really ends, with nothing the viewer can see, is the empty list: nothing more is asked for.
    @Test func aListThatEndsWithEveryRowBlockedIsEmptyAndAsksForNothing() async {
        let blocked = BlockedHandles()
        let hidden = blockedRows(2, prefix: "hidden", in: blocked)
        let (viewModel, repository) = await loadedSUT(hidden, blocked: blocked, hasMore: false)
        #expect(viewModel.isEmpty)

        await viewModel.loadMoreWhileNothingIsShown()

        #expect(repository.fetches.count == 1)
        #expect(viewModel.isEmpty)
    }

    @Test func aListThatShowsARowIsNotEmptyAndAsksForNothingItself() async {
        let blocked = BlockedHandles()
        let hidden = blockedRows(1, prefix: "hidden", in: blocked)
        let shown = entries(count: 1, prefix: "shown")
        let (viewModel, repository) = await loadedSUT(hidden + shown, blocked: blocked, hasMore: true)
        #expect(!viewModel.isEmpty)

        await viewModel.loadMoreWhileNothingIsShown()

        #expect(repository.fetches.count == 1, "the rows on screen ask for the next page as they appear")
    }

    /// A page that failed stops it: scrolling does not retry, and neither does this. The screen offers "Try Again", which
    /// asks for the page again and shows what comes back.
    @Test func aFailedPageStopsItUntilTheViewerTriesAgain() async {
        let blocked = BlockedHandles()
        let hidden = blockedRows(2, prefix: "hidden", in: blocked)
        let shown = entries(count: 1, prefix: "shown")
        let (viewModel, repository) = await loadedSUT(
            hidden, blocked: blocked, hasMore: true,
            then: [.failure(URLError(.notConnectedToInternet)), .success(page(shown))])

        await viewModel.loadMoreWhileNothingIsShown()

        #expect(repository.fetches.count == 2)
        #expect(viewModel.loadMoreFailed)
        #expect(!viewModel.isEmpty, "the failure and its button are shown, not \"No followers yet\"")

        await viewModel.loadMoreWhileNothingIsShown()
        #expect(repository.fetches.count == 2, "it does not retry on its own")

        await viewModel.retryLoadMore()

        #expect(repository.fetches.count == 3)
        #expect(repository.fetches.last?.cursor == "c1")
        #expect(viewModel.visibleEntries == shown)
    }

    /// SwiftUI cancels the task that calls it when the viewer leaves the list, and a request that was cancelled has not
    /// failed: asking again at once would go on for as long as the pages stay blocked.
    @Test func itStopsAskingOnceItsTaskIsCancelled() async {
        let blocked = BlockedHandles()
        let first = blockedRows(1, prefix: "first", in: blocked)
        var later: [Result<FollowListPage, Error>] = []
        for number in 2...30 {
            later.append(
                .success(
                    page(blockedRows(1, prefix: "page\(number)", in: blocked), nextCursor: "c\(number)")))
        }
        let (viewModel, repository) = await loadedSUT(first, blocked: blocked, hasMore: true, then: later)
        let load = LoadTask()
        repository.beforeFetchReturns = { count in
            if count == 2 { load.task?.cancel() }
        }

        load.task = Task { await viewModel.loadMoreWhileNothingIsShown() }
        await load.task?.value

        #expect(repository.fetches.count == 2, "the page that was out when it was cancelled is the last one asked for")
    }
}

/// Holds the task a test starts, so the stub's "in flight" hook can cancel it the way SwiftUI cancels a view's task.
private final class LoadTask: @unchecked Sendable {
    var task: Task<Void, Never>?
}
