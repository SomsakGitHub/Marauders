//
//  ModerationViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What a block or a report takes off the screen, who is told, and the banner that tells the viewer.
@MainActor
struct ModerationViewModelTests {
    private struct Rig {
        let viewModel: ModerationViewModel
        let reports: StubReportRepository
        let blocks: StubUserBlockRepository
        let blocked: BlockedHandles
        /// What `onClipHidden` was called with, and `onAccountBlocked`.
        let clipsHidden: Recording<UUID>
        let accountsBlocked: Recording<String>
    }

    /// A view model over repositories that answer as the test says. The banner stays up for a minute unless a test shortens
    /// it, so no test depends on how fast the machine is.
    private func makeRig(
        reports: [Result<ReportReceipt, Error>] = [.success(ReportReceipt(blocked: false))],
        blocks: [Result<Void, Error>] = [.success(())],
        bannerDuration: Duration = .seconds(60)
    ) -> Rig {
        let reportRepository = StubReportRepository(results: reports)
        let blockRepository = StubUserBlockRepository(setResults: blocks)
        let handles = BlockedHandles()
        let viewModel = ModerationViewModel(
            report: ReportContentUseCase(repository: reportRepository),
            setBlock: SetUserBlockUseCase(repository: blockRepository),
            loadBlocked: LoadBlockedAccountsUseCase(repository: blockRepository),
            blocked: handles,
            bannerDuration: bannerDuration)
        let clips = Recording<UUID>()
        let accounts = Recording<String>()
        viewModel.onClipHidden = { clips.values.append($0) }
        viewModel.onAccountBlocked = { accounts.values.append($0) }
        return Rig(
            viewModel: viewModel, reports: reportRepository, blocks: blockRepository, blocked: handles,
            clipsHidden: clips, accountsBlocked: accounts)
    }

    /// Waits, for up to five seconds, for what the view model does on a task of its own.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Blocking

    @Test func aBlockReturnsItsOutcomeHidesTheHandleAndTellsTheScreensOnce() async {
        let rig = makeRig()
        let handle = "@Alice"

        let outcome = await rig.viewModel.block(handle: handle)

        let expected = ModerationOutcome(
            effects: [.account(handle)], banner: String(localized: "Blocked \(handle). You can undo this in Settings."))
        #expect(outcome == expected)
        #expect(rig.viewModel.banner == expected.banner)
        #expect(rig.blocked.isHidden("@Alice"))
        #expect(rig.blocked.isHidden("@alice"), "one account whatever its spelling")
        #expect(rig.accountsBlocked.values == ["@Alice"], "told once")
        #expect(rig.clipsHidden.values.isEmpty)
        #expect(rig.blocks.setCalls.map(\.blocked) == [true])
        #expect(rig.blocks.setCalls.map(\.handle) == ["@Alice"])
    }

    @Test(arguments: [
        ModerationError.serverError(503) as any Error, ModerationError.rateLimited, ModerationError.signInRequired,
        ModerationError.refused, ModerationError.invalidResponse, URLError(.notConnectedToInternet),
    ])
    func aBlockThatFailsReturnsNilHidesNothingAndSaysSo(_ error: any Error) async {
        let rig = makeRig(blocks: [.failure(error)])
        let handle = "@alice"

        let outcome = await rig.viewModel.block(handle: handle)

        #expect(outcome == nil)
        #expect(rig.viewModel.banner == String(localized: "Couldn't block \(handle). Please try again."))
        #expect(!rig.blocked.isHidden(handle))
        #expect(rig.accountsBlocked.values.isEmpty)
        #expect(rig.clipsHidden.values.isEmpty)
        #expect(rig.blocks.setCalls.count == 1)
    }

    /// A 404 is not a failure to the person: who they tried to block is gone, or a block already hides them, so they leave
    /// the screen all the same.
    @Test func aBlockAnsweredNotFoundStillTakesTheAccountOffTheScreen() async {
        let rig = makeRig(blocks: [.failure(ModerationError.notFound)])

        let outcome = await rig.viewModel.block(handle: "@alice")

        let expected = ModerationOutcome(
            effects: [.account("@alice")], banner: String(localized: "That's no longer available."))
        #expect(outcome == expected)
        #expect(rig.viewModel.banner == expected.banner)
        #expect(rig.blocked.isHidden("@alice"))
        #expect(rig.accountsBlocked.values == ["@alice"])
    }

    // MARK: - What an outcome does

    @Test func aClipsOutcomeCallsOnClipHiddenWithTheId() {
        let rig = makeRig()
        let id = UUID()

        rig.viewModel.apply(ModerationOutcome(effects: [.clip(id)], banner: "Gone"))

        #expect(rig.clipsHidden.values == [id])
        #expect(rig.accountsBlocked.values.isEmpty)
        #expect(rig.viewModel.banner == "Gone")
    }

    @Test func anOutcomeWithSeveralEffectsAppliesEachOfThemAndShowsOneBanner() {
        let rig = makeRig()
        let first = UUID()
        let second = UUID()
        let comment = UUID()

        rig.viewModel.apply(
            ModerationOutcome(
                effects: [.clip(first), .account("@Bob"), .comment(comment), .clip(second)], banner: "Done"))

        #expect(rig.clipsHidden.values == [first, second])
        #expect(rig.accountsBlocked.values == ["@Bob"])
        #expect(rig.blocked.isHidden("@bob"))
        #expect(rig.viewModel.banner == "Done")
    }

    // MARK: - The banner

    @Test func aBannerClearsAfterItsTime() async {
        let duration = Duration.milliseconds(50)
        let rig = makeRig(bannerDuration: duration)
        let clock = ContinuousClock()

        let shownAt = clock.now
        rig.viewModel.apply(ModerationOutcome(effects: [], banner: "Hello"))
        #expect(rig.viewModel.banner == "Hello", "it is up as soon as it is applied")

        await waitUntil { rig.viewModel.banner == nil }

        #expect(rig.viewModel.banner == nil, "and it comes down")
        // A sleep lasts at least as long as it was asked to, so this cannot fail on a slow machine.
        #expect(clock.now - shownAt >= duration, "but not before its time")
    }

    /// The first banner's timer must not take down the second one. The second is shown most of the way through the first's
    /// time, so a first timer that is still running would clear it long before its own time was up; how long the second
    /// lasted is read from the clock, so the test holds on a slow machine too (it only gets less likely to see the fault).
    @Test func aNewerBannerRestartsTheTimeInsteadOfBeingClearedByTheFirst() async {
        let duration = Duration.milliseconds(400)
        let rig = makeRig(bannerDuration: duration)
        let clock = ContinuousClock()
        let firstShownAt = clock.now
        rig.viewModel.apply(ModerationOutcome(effects: [], banner: "First"))

        await waitUntil { clock.now - firstShownAt >= duration * 3 / 4 }
        let secondShownAt = clock.now
        rig.viewModel.apply(ModerationOutcome(effects: [], banner: "Second"))
        #expect(rig.viewModel.banner == "Second", "the newer banner replaces the older at once")

        await waitUntil { rig.viewModel.banner == nil }

        #expect(rig.viewModel.banner == nil)
        #expect(clock.now - secondShownAt >= duration, "the second banner had its whole time")
    }

    // MARK: - Starting over

    @Test func resetClearsTheBannerAndTheBlockedHandles() async {
        let rig = makeRig()
        _ = await rig.viewModel.block(handle: "@alice")
        #expect(rig.viewModel.banner != nil)
        #expect(rig.blocked.isHidden("@alice"))

        rig.viewModel.reset()

        #expect(rig.viewModel.banner == nil)
        #expect(!rig.blocked.isHidden("@alice"))
    }

    /// The banner of the viewer who signed out must not take down one the next viewer sees: a reset ends its timer too.
    @Test func aBannerShownJustAfterAResetKeepsItsWholeTime() async {
        let duration = Duration.milliseconds(400)
        let rig = makeRig(bannerDuration: duration)
        let clock = ContinuousClock()
        let firstShownAt = clock.now
        rig.viewModel.apply(ModerationOutcome(effects: [], banner: "Before"))

        await waitUntil { clock.now - firstShownAt >= duration * 3 / 4 }
        rig.viewModel.reset()
        let secondShownAt = clock.now
        rig.viewModel.apply(ModerationOutcome(effects: [], banner: "After"))

        await waitUntil { rig.viewModel.banner == nil }

        #expect(rig.viewModel.banner == nil)
        #expect(clock.now - secondShownAt >= duration, "the banner after the reset had its whole time")
    }

    // MARK: - An answer that lands after a reset

    /// A block that was out when the viewer signed out is the viewer's before, whatever the answer: no account is hidden,
    /// no screen is told and no banner is shown to the next viewer, and the call says nothing was done.
    @Test(
        .timeLimit(.minutes(1)),
        arguments: [
            Result<Void, Error>.success(()), .failure(ModerationError.notFound),
            .failure(ModerationError.serverError(503)),
        ])
    func aBlockAnsweredAfterAResetChangesNothing(_ answer: Result<Void, Error>) async {
        let rig = makeRig(blocks: [answer, .success(())])
        let request = Gate()
        rig.blocks.beforeSetReturns = { call in
            if call == 1 { await request.wait() }
        }
        let viewModel = rig.viewModel

        let blocking = Task { await viewModel.block(handle: "@alice") }
        await waitUntil { rig.blocks.setCalls.count == 1 }
        #expect(rig.blocks.setCalls.count == 1, "the request is out")
        viewModel.reset()
        await request.open()
        let outcome = await blocking.value

        #expect(outcome == nil, "the answer is not the viewer's now")
        #expect(!rig.blocked.isHidden("@alice"))
        #expect(rig.accountsBlocked.values.isEmpty)
        #expect(rig.clipsHidden.values.isEmpty)
        #expect(viewModel.banner == nil)

        // The next viewer's own block goes through.
        let next = await viewModel.block(handle: "@bob")
        #expect(next != nil)
        #expect(rig.blocked.isHidden("@bob"))
        #expect(rig.accountsBlocked.values == ["@bob"])
    }

    /// The same for a report: its sheet was made for the viewer before, and its answer lands on a view model that has been
    /// cleared since.
    @Test(.timeLimit(.minutes(1)))
    func aReportAnsweredAfterAResetChangesNothing() async {
        let rig = makeRig(reports: [.success(ReportReceipt(blocked: true)), .success(ReportReceipt(blocked: false))])
        let request = Gate()
        rig.reports.beforeReturn = { call in
            if call == 1 { await request.wait() }
        }
        let clipID = UUID()
        let route = ReportRoute(target: .clip(clipID), ownerHandle: "@alice")
        let sheet = rig.viewModel.makeReportViewModel(for: route)
        sheet.reason = .spam

        let sending = Task { await sheet.send() }
        await waitUntil { rig.reports.submissions.count == 1 }
        #expect(rig.reports.submissions.count == 1, "the request is out")
        rig.viewModel.reset()
        await request.open()
        await sending.value

        #expect(rig.clipsHidden.values.isEmpty)
        #expect(rig.accountsBlocked.values.isEmpty)
        #expect(!rig.blocked.isHidden("@alice"))
        #expect(rig.viewModel.banner == nil)
        // The sheet itself is told it is stale, not that it finished: it closes without handing its screen anything.
        #expect(sheet.phase == .discarded)

        // A sheet made after the reset is the next viewer's, and what it reports is applied.
        let nextSheet = rig.viewModel.makeReportViewModel(for: route)
        nextSheet.reason = .spam
        await nextSheet.send()
        #expect(rig.clipsHidden.values == [clipID])
        #expect(rig.viewModel.banner == String(localized: "Thanks. We hid this for you and will review it."))
        let hidClip = ModerationOutcome(
            effects: [.clip(clipID)], banner: String(localized: "Thanks. We hid this for you and will review it."))
        #expect(nextSheet.phase == .finished(hidClip))
    }

    // MARK: - The sheets it makes

    @Test func aReportSheetItMakesHandsItsOutcomeToThisModel() async {
        let rig = makeRig()
        let clipID = UUID()
        let sheet = rig.viewModel.makeReportViewModel(for: ReportRoute(target: .clip(clipID), ownerHandle: "@alice"))
        sheet.reason = .violence

        await sheet.send()

        #expect(rig.reports.submissions.count == 1)
        #expect(rig.clipsHidden.values == [clipID])
        #expect(rig.accountsBlocked.values.isEmpty)
        #expect(rig.viewModel.banner == String(localized: "Thanks. We hid this for you and will review it."))
    }

    @Test func aPersonReportThatBlockedHidesTheAccountTheWayABlockDoes() async {
        let rig = makeRig(reports: [.success(ReportReceipt(blocked: true))])
        let handle = "@Alice"
        let route = ReportRoute(target: .user(handle: handle), ownerHandle: handle)
        let sheet = rig.viewModel.makeReportViewModel(for: route)
        sheet.reason = .harassment

        await sheet.send()

        #expect(rig.reports.submissions.map(\.alsoBlock) == [true], "the switch of a person report starts on")
        #expect(rig.blocked.isHidden("@alice"))
        #expect(rig.accountsBlocked.values == ["@Alice"])
        #expect(rig.viewModel.banner == String(localized: "Thanks. We blocked \(handle) and will review it."))
    }

    // MARK: - The blocked handles

    @Test func oneAccountIsOneEntryWhateverItsSpelling() {
        let handles = BlockedHandles()
        #expect(!handles.isHidden("@alice"))

        handles.hide("@Alice")

        #expect(handles.isHidden("@alice"))
        #expect(handles.isHidden("ALICE"))
        #expect(handles.isHidden(" @alice "))
        #expect(!handles.isHidden("@bob"))
    }

    @Test func anAccountComesBackWhenItIsUnhiddenAndEveryoneWhenTheSetIsReset() {
        let handles = BlockedHandles()
        handles.hide("@alice")
        handles.hide("@bob")

        handles.unhide("@ALICE")
        #expect(!handles.isHidden("@alice"))
        #expect(handles.isHidden("@bob"))

        handles.hide("@alice")
        handles.reset()
        #expect(!handles.isHidden("@alice"))
        #expect(!handles.isHidden("@bob"))
    }
}

/// The values a callback was called with, in order.
@MainActor
private final class Recording<Value> {
    var values: [Value] = []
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
