//
//  ReportViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The report sheet from the first look to the last word: what it lets the viewer send, the one request a tap makes, and
/// what each answer of the Worker takes off the screen.
@MainActor
struct ReportViewModelTests {
    private static let clipID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private static let commentID = UUID(uuidString: "66666666-7777-4888-9999-000000000000")!

    private static let clipRoute = ReportRoute(target: .clip(clipID), ownerHandle: "@alice")
    private static let commentRoute = ReportRoute(target: .comment(commentID), ownerHandle: "@alice")
    private static let personRoute = ReportRoute(target: .user(handle: "@alice"), ownerHandle: "@alice")

    private static let hidThis = String(localized: "Thanks. We hid this for you and will review it.")
    private static let noLongerAvailable = String(localized: "That's no longer available.")
    private static let couldNotSend = String(localized: "Couldn't send your report. Please try again.")

    private struct Rig {
        let viewModel: ReportViewModel
        let repository: StubReportRepository
        let applied: AppliedOutcomes
    }

    /// A sheet over a repository that answers as the test says, and a record of what it handed to `apply`. The viewer who
    /// opened it is the current one unless `isCurrent` says otherwise.
    private func makeRig(
        _ route: ReportRoute,
        results: [Result<ReportReceipt, Error>] = [.success(ReportReceipt(blocked: false))],
        isCurrent: @escaping () -> Bool = { true }
    ) -> Rig {
        let repository = StubReportRepository(results: results)
        let applied = AppliedOutcomes()
        let viewModel = ReportViewModel(
            route: route, report: ReportContentUseCase(repository: repository), isCurrent: isCurrent,
            apply: { applied.outcomes.append($0) })
        return Rig(viewModel: viewModel, repository: repository, applied: applied)
    }

    /// Waits, for up to five seconds, for work the view model starts as a task of its own.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    // MARK: - Before sending

    @Test func aNewSheetCannotSendUntilAReasonIsChosen() async {
        let rig = makeRig(Self.clipRoute)

        #expect(rig.viewModel.reason == nil)
        #expect(!rig.viewModel.canSend)
        #expect(rig.viewModel.phase == .editing)

        await rig.viewModel.send()
        #expect(rig.repository.submissions.isEmpty, "no reason, no request")
        #expect(rig.viewModel.phase == .editing)

        rig.viewModel.reason = .spam
        #expect(rig.viewModel.canSend)
    }

    @Test func theSwitchStartsOnForAPersonAndOffForAClipOrAComment() {
        #expect(makeRig(Self.personRoute).viewModel.alsoBlock)
        #expect(!makeRig(Self.clipRoute).viewModel.alsoBlock)
        #expect(!makeRig(Self.commentRoute).viewModel.alsoBlock)
        for route in [Self.personRoute, Self.clipRoute, Self.commentRoute] {
            #expect(makeRig(route).viewModel.offersBlock, "\(route.target) has an owner account to block")
        }
    }

    /// A clip with no owner account has nobody to block: the sheet offers no switch, and whatever the switch was left at,
    /// the Worker is not asked for a block.
    @Test func withNobodyToBlockTheSubmissionNeverAsksForABlock() async {
        let routes = [
            ReportRoute(target: .clip(Self.clipID), ownerHandle: nil),
            ReportRoute(target: .comment(Self.commentID), ownerHandle: nil),
            ReportRoute(target: .user(handle: "@ghost"), ownerHandle: nil),
        ]
        for route in routes {
            let rig = makeRig(route)
            rig.viewModel.reason = .other
            rig.viewModel.alsoBlock = true
            #expect(!rig.viewModel.offersBlock, "\(route.target)")

            await rig.viewModel.send()

            #expect(rig.repository.submissions.map(\.alsoBlock) == [false], "\(route.target)")
        }
    }

    @Test func sendGivesTheRepositoryTheTargetTheReasonTheTrimmedNoteAndTheSwitchOnce() async {
        let rig = makeRig(Self.clipRoute, results: [.success(ReportReceipt(blocked: true))])
        rig.viewModel.reason = .harassment
        rig.viewModel.note = "  rude \n"
        rig.viewModel.alsoBlock = true

        await rig.viewModel.send()

        #expect(
            rig.repository.submissions == [
                ReportSubmission(target: .clip(Self.clipID), reason: .harassment, note: "rude", alsoBlock: true)
            ])
    }

    @Test func aSwitchLeftOffAndABlankNoteSendNoBlockAndNoNote() async {
        let rig = makeRig(Self.personRoute)
        rig.viewModel.reason = .privateInfo
        rig.viewModel.note = " \n "
        rig.viewModel.alsoBlock = false

        await rig.viewModel.send()

        #expect(
            rig.repository.submissions == [
                ReportSubmission(target: .user(handle: "@alice"), reason: .privateInfo, note: nil, alsoBlock: false)
            ])
    }

    // MARK: - The note (Review Focus 1)

    /// The Worker and Postgres count code points, and so does the sheet. `ที่` is one character of three scalars and `😀`
    /// is two UTF-16 units, so a count of characters or of UTF-16 units would stop or let through the wrong notes.
    @Test func theLimitIsThreeHundredCharactersCountedLikeTheWorkerCountsThem() {
        let viewModel = makeRig(Self.commentRoute).viewModel
        let cases: [(note: String, count: Int, isOver: Bool)] = [
            (String(repeating: "😀", count: 300), 300, false),
            (String(repeating: "ที่", count: 100), 300, false),
            (String(repeating: "😀", count: 301), 301, true),
            (String(repeating: "ที่", count: 101), 303, true),
        ]

        for (note, count, isOver) in cases {
            viewModel.note = note
            #expect(viewModel.noteCount == count, "\(note.prefix(1)) in a note of \(count) scalars")
            #expect(viewModel.isOverLimit == isOver, "\(note.prefix(1)) in a note of \(count) scalars")
        }
    }

    @Test func aNoteOverTheLimitCannotBeSent() async {
        let rig = makeRig(Self.commentRoute)
        rig.viewModel.reason = .hate

        for note in [String(repeating: "😀", count: 301), String(repeating: "ที่", count: 101)] {
            rig.viewModel.note = note
            #expect(!rig.viewModel.canSend)
            await rig.viewModel.send()
        }
        #expect(rig.repository.submissions.isEmpty)
        #expect(rig.viewModel.phase == .editing)

        // Back at the limit the same sheet sends, and the note goes as it is.
        let atTheLimit = String(repeating: "ที่", count: 100)
        rig.viewModel.note = atTheLimit
        #expect(rig.viewModel.canSend)
        await rig.viewModel.send()
        #expect(rig.repository.submissions.map(\.note) == [atTheLimit])
    }

    /// What counts is the note as it will be sent: the whitespace around it is trimmed before it is counted.
    @Test func theCountLeavesOutTheWhitespaceAroundTheNote() {
        let viewModel = makeRig(Self.clipRoute).viewModel

        viewModel.note = "  \n" + String(repeating: "😀", count: 300) + " \n "
        #expect(viewModel.noteCount == 300)
        #expect(!viewModel.isOverLimit)

        viewModel.note = " \n "
        #expect(viewModel.noteCount == 0)
        #expect(!viewModel.isOverLimit)
    }

    // MARK: - One tap, one request, and a failure that can be tried again (Review Focus 2)

    @Test(.timeLimit(.minutes(1)))
    func aSecondSendWhileTheFirstIsInFlightSendsNothing() async {
        let rig = makeRig(Self.clipRoute)
        let request = Gate()
        // Only the first request is held. A second one, if the sheet let it through, is answered at once, so a broken guard
        // fails the expectations below instead of leaving the second tap waiting on the gate until the time limit.
        rig.repository.beforeReturn = { call in
            if call == 1 { await request.wait() }
        }
        let viewModel = rig.viewModel
        viewModel.reason = .spam

        let first = Task { await viewModel.send() }
        await waitUntil { rig.repository.submissions.count == 1 }
        #expect(viewModel.phase == .sending)
        #expect(!viewModel.canSend, "a request is in flight")

        await viewModel.send()

        #expect(rig.repository.submissions.count == 1, "the second tap sent nothing")
        #expect(viewModel.phase == .sending)
        #expect(rig.applied.outcomes.isEmpty, "nothing is hidden before the Worker has answered")

        await request.open()
        await first.value
        let hidClip = ModerationOutcome(effects: [.clip(Self.clipID)], banner: Self.hidThis)
        #expect(viewModel.phase == .finished(hidClip))
        #expect(rig.repository.submissions.count == 1, "one tap, one request")
        #expect(rig.applied.outcomes == [hidClip], "one request, one outcome")
    }

    @Test func aFailedReportShowsTheErrorAppliesNothingAndTheNextSendWorks() async {
        let rig = makeRig(
            Self.clipRoute,
            results: [.failure(ModerationError.serverError(503)), .success(ReportReceipt(blocked: false))])
        let viewModel = rig.viewModel
        viewModel.reason = .harassment
        viewModel.note = "rude"

        await viewModel.send()

        #expect(viewModel.phase == .failed(Self.couldNotSend))
        #expect(rig.applied.outcomes.isEmpty, "nothing is hidden when the report did not go through")
        #expect(viewModel.canSend, "the sheet stays open and \"Try Again\" can send")
        #expect(viewModel.reason == .harassment)
        #expect(viewModel.note == "rude")

        await viewModel.send()

        let hidClip = ModerationOutcome(effects: [.clip(Self.clipID)], banner: Self.hidThis)
        #expect(viewModel.phase == .finished(hidClip))
        #expect(rig.applied.outcomes == [hidClip])
        #expect(rig.repository.submissions.count == 2, "the failed request and the one that worked")
        #expect(rig.repository.submissions[0] == rig.repository.submissions[1], "the same report, sent again")
    }

    /// A 404 is the only answer that is not a failure to the person; every other error leaves the sheet open.
    @Test(arguments: [
        ModerationError.serverError(503) as any Error, ModerationError.rateLimited, ModerationError.signInRequired,
        ModerationError.refused, ModerationError.invalidResponse, URLError(.notConnectedToInternet),
        URLError(.timedOut),
    ])
    func anyErrorButNotFoundLeavesTheSheetOpenToTryAgain(_ error: any Error) async {
        let rig = makeRig(Self.commentRoute, results: [.failure(error)])
        rig.viewModel.reason = .spam

        await rig.viewModel.send()

        #expect(rig.viewModel.phase == .failed(Self.couldNotSend))
        #expect(rig.applied.outcomes.isEmpty)
        #expect(rig.viewModel.canSend)
    }

    @Test func aFinishedReportCannotBeSentAgain() async {
        let rig = makeRig(Self.clipRoute)
        rig.viewModel.reason = .spam
        await rig.viewModel.send()
        #expect(rig.applied.outcomes.count == 1)

        // A second tap on a button that is still on screen as the sheet closes.
        #expect(!rig.viewModel.canSend)
        await rig.viewModel.send()

        #expect(rig.repository.submissions.count == 1)
        #expect(rig.applied.outcomes.count == 1, "the banner and the removals are not repeated")
    }

    // MARK: - What a report that was taken does

    @Test func aReportOfAClipOrACommentHidesThatItem() async {
        let cases: [(route: ReportRoute, item: ModerationEffect)] = [
            (Self.clipRoute, .clip(Self.clipID)),
            (Self.commentRoute, .comment(Self.commentID)),
        ]
        for (route, item) in cases {
            let rig = makeRig(route)
            rig.viewModel.reason = .violence

            await rig.viewModel.send()

            let expected = ModerationOutcome(effects: [item], banner: Self.hidThis)
            #expect(rig.viewModel.phase == .finished(expected), "\(route.target)")
            #expect(rig.applied.outcomes == [expected], "\(route.target)")
        }
    }

    /// A report of a person hides nothing by itself: the hide is the block the switch adds.
    @Test func aReportOfAPersonWithoutTheBlockHidesNothing() async {
        let rig = makeRig(Self.personRoute)
        rig.viewModel.reason = .harassment
        rig.viewModel.alsoBlock = false

        await rig.viewModel.send()

        let expected = ModerationOutcome(effects: [], banner: String(localized: "Thanks. We'll review it."))
        #expect(rig.viewModel.phase == .finished(expected))
        #expect(rig.applied.outcomes == [expected])
        #expect(rig.repository.submissions.map(\.alsoBlock) == [false])
    }

    @Test func aReportThatBlockedHidesTheItemAndItsOwner() async {
        let owner = "@alice"
        let banner = String(localized: "Thanks. We blocked \(owner) and will review it.")
        let cases: [(route: ReportRoute, effects: [ModerationEffect])] = [
            (Self.clipRoute, [.clip(Self.clipID), .account(owner)]),
            (Self.commentRoute, [.comment(Self.commentID), .account(owner)]),
            // The person is the owner: there is no clip or comment besides the account.
            (Self.personRoute, [.account(owner)]),
        ]
        for (route, effects) in cases {
            let rig = makeRig(route, results: [.success(ReportReceipt(blocked: true))])
            rig.viewModel.reason = .harassment
            rig.viewModel.alsoBlock = true

            await rig.viewModel.send()

            let expected = ModerationOutcome(effects: effects, banner: banner)
            #expect(rig.viewModel.phase == .finished(expected), "\(route.target)")
            #expect(rig.applied.outcomes == [expected], "\(route.target)")
            #expect(rig.repository.submissions.map(\.alsoBlock) == [true], "\(route.target)")
        }
    }

    /// The Worker says whether a block exists: the outcome follows its word, not what was asked.
    @Test func theOutcomeFollowsWhatTheWorkerSaysAboutTheBlock() async {
        let rig = makeRig(Self.clipRoute, results: [.success(ReportReceipt(blocked: false))])
        rig.viewModel.reason = .spam
        rig.viewModel.alsoBlock = true

        await rig.viewModel.send()

        let expected = ModerationOutcome(effects: [.clip(Self.clipID)], banner: Self.hidThis)
        #expect(rig.repository.submissions.map(\.alsoBlock) == [true], "the block was asked for")
        #expect(rig.applied.outcomes == [expected], "and the owner is not hidden, because none was blocked")
    }

    // MARK: - Something that is already gone (Review Focus 4)

    @Test func aClipThatIsAlreadyGoneIsDroppedWithoutAnError() async {
        let rig = makeRig(Self.clipRoute, results: [.failure(ModerationError.notFound)])
        rig.viewModel.reason = .spam
        // The block was asked for too, but a report that found nothing blocked nobody: only the clip leaves the screen.
        rig.viewModel.alsoBlock = true

        await rig.viewModel.send()

        let expected = ModerationOutcome(effects: [.clip(Self.clipID)], banner: Self.noLongerAvailable)
        #expect(rig.viewModel.phase == .finished(expected))
        #expect(rig.applied.outcomes == [expected])
        #expect(rig.repository.submissions.count == 1, "a 404 is not tried again")
    }

    @Test func aCommentThatIsAlreadyGoneIsDroppedWithoutAnError() async {
        let rig = makeRig(Self.commentRoute, results: [.failure(ModerationError.notFound)])
        rig.viewModel.reason = .hate

        await rig.viewModel.send()

        let expected = ModerationOutcome(effects: [.comment(Self.commentID)], banner: Self.noLongerAvailable)
        #expect(rig.viewModel.phase == .finished(expected))
        #expect(rig.applied.outcomes == [expected])
    }

    @Test func aPersonWhoIsAlreadyGoneIsDroppedWithoutAnError() async {
        let rig = makeRig(Self.personRoute, results: [.failure(ModerationError.notFound)])
        rig.viewModel.reason = .harassment

        await rig.viewModel.send()

        let expected = ModerationOutcome(effects: [.account("@alice")], banner: Self.noLongerAvailable)
        #expect(rig.viewModel.phase == .finished(expected))
        #expect(rig.applied.outcomes == [expected])
    }

    // MARK: - A viewer who is gone

    /// A report whose answer lands after the viewer who sent it was replaced (a sign-out, a sign-in) is that viewer's:
    /// nothing is applied, and the sheet tells its screen nothing, which would drop a row or close a profile of the next
    /// viewer. The sheet's own phase says so, and the sheet closes on it. A 404 is an answer like any other here.
    @Test(.timeLimit(.minutes(1)))
    func aReportAnsweredAfterTheViewerWasReplacedIsDiscardedAndAppliesNothing() async {
        let answers: [Result<ReportReceipt, Error>] = [
            .success(ReportReceipt(blocked: true)), .success(ReportReceipt(blocked: false)),
            .failure(ModerationError.notFound),
        ]
        for answer in answers {
            let viewer = ViewerOfTheSheet()
            let rig = makeRig(Self.clipRoute, results: [answer], isCurrent: { viewer.isCurrent })
            let request = Gate()
            rig.repository.beforeReturn = { _ in await request.wait() }
            rig.viewModel.reason = .spam

            let sending = Task { await rig.viewModel.send() }
            await waitUntil { rig.repository.submissions.count == 1 }
            #expect(rig.viewModel.phase == .sending, "\(answer): the request is out")
            viewer.isCurrent = false
            await request.open()
            await sending.value

            #expect(rig.viewModel.phase == .discarded, "\(answer)")
            #expect(rig.applied.outcomes.isEmpty, "\(answer): nothing is hidden for the viewer who is here now")
            #expect(!rig.viewModel.canSend, "\(answer): a discarded report is not sent again")
        }
    }

    /// The same sheet while its viewer is still the current one: the answer is applied and finishes it, as ever.
    @Test func aReportAnsweredWhileTheViewerIsStillTheCurrentOneFinishesAsBefore() async {
        let viewer = ViewerOfTheSheet()
        let rig = makeRig(Self.commentRoute, isCurrent: { viewer.isCurrent })
        rig.viewModel.reason = .spam

        await rig.viewModel.send()

        let expected = ModerationOutcome(effects: [.comment(Self.commentID)], banner: Self.hidThis)
        #expect(rig.viewModel.phase == .finished(expected))
        #expect(rig.applied.outcomes == [expected])
    }

    // MARK: - The routes

    @Test func aRouteIsKnownByItsTargetOrItsNormalizedHandle() {
        #expect(Self.clipRoute.id == Self.clipID.uuidString)
        #expect(Self.commentRoute.id == Self.commentID.uuidString)
        #expect(ReportRoute(target: .user(handle: "@Alice"), ownerHandle: "@Alice").id == "@alice")
        #expect(BlockRoute(handle: "@Alice").id == "@alice")
        #expect(BlockRoute(handle: "alice").id == BlockRoute(handle: "@ALICE").id)
    }
}

/// The outcomes the sheet handed to `apply`, in order.
@MainActor
private final class AppliedOutcomes {
    var outcomes: [ModerationOutcome] = []
}

/// What `ModerationViewModel` tells a sheet through `isCurrent`: false once a sign-in or a sign-out has made the sheet
/// one of the viewer before.
@MainActor
private final class ViewerOfTheSheet {
    var isCurrent = true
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
