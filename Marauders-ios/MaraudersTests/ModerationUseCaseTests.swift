//
//  ModerationUseCaseTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ModerationUseCaseTests {
    private static let clipID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private static let commentID = UUID(uuidString: "66666666-7777-4888-9999-000000000000")!

    // MARK: - ReportContentUseCase

    @Test func reportingHandsTheRepositoryTheTrimmedNoteAndEverythingElseUnchanged() async throws {
        let repository = StubReportRepository(results: [.success(ReportReceipt(blocked: true))])
        let useCase = ReportContentUseCase(repository: repository)

        let receipt = try await useCase.execute(
            ReportSubmission(target: .clip(Self.clipID), reason: .harassment, note: "  rude \n", alsoBlock: true))

        #expect(receipt == ReportReceipt(blocked: true))
        #expect(
            repository.submissions == [
                ReportSubmission(target: .clip(Self.clipID), reason: .harassment, note: "rude", alsoBlock: true)
            ])
    }

    @Test(arguments: [nil, "", "   ", "\n\t \n"])
    func aBlankNoteGoesAsNone(note: String?) async throws {
        let repository = StubReportRepository()

        _ = try await ReportContentUseCase(repository: repository).execute(
            ReportSubmission(target: .comment(Self.commentID), reason: .spam, note: note, alsoBlock: false))

        #expect(
            repository.submissions == [
                ReportSubmission(target: .comment(Self.commentID), reason: .spam, note: nil, alsoBlock: false)
            ])
    }

    @Test func theTargetTheReasonAndTheSwitchAreNotTouched() async throws {
        let repository = StubReportRepository()
        let useCase = ReportContentUseCase(repository: repository)
        let submissions = [
            ReportSubmission(target: .clip(Self.clipID), reason: .spam, note: "ที่นี่ 😀", alsoBlock: true),
            ReportSubmission(target: .comment(Self.commentID), reason: .harassment, note: "one\ntwo", alsoBlock: false),
            ReportSubmission(target: .user(handle: "@Alice"), reason: .privateInfo, note: nil, alsoBlock: true),
        ]

        for submission in submissions {
            _ = try await useCase.execute(submission)
        }

        // A note with nothing to trim, and none, are what they were.
        #expect(repository.submissions == submissions)
    }

    @Test func aReportReturnsTheReceiptItGot() async throws {
        let repository = StubReportRepository(results: [
            .success(ReportReceipt(blocked: false)), .success(ReportReceipt(blocked: true)),
        ])
        let useCase = ReportContentUseCase(repository: repository)
        let submission = ReportSubmission(target: .user(handle: "@alice"), reason: .other, note: nil, alsoBlock: true)

        #expect(try await useCase.execute(submission) == ReportReceipt(blocked: false))
        #expect(try await useCase.execute(submission) == ReportReceipt(blocked: true))
    }

    @Test func aReportThatFailsThrowsTheErrorUnchanged() async {
        let repository = StubReportRepository(results: [.failure(ModerationError.rateLimited)])
        let useCase = ReportContentUseCase(repository: repository)

        await #expect(throws: ModerationError.rateLimited) {
            _ = try await useCase.execute(
                ReportSubmission(target: .clip(Self.clipID), reason: .violence, note: nil, alsoBlock: false))
        }
        #expect(repository.submissions.count == 1)
    }

    // MARK: - SetUserBlockUseCase

    @Test(arguments: [true, false])
    func blockingAndUnblockingPassTheHandleAndTheStateOn(blocked: Bool) async throws {
        let repository = StubUserBlockRepository()

        try await SetUserBlockUseCase(repository: repository).execute(handle: "@Alice", blocked: blocked)

        #expect(repository.setCalls.count == 1)
        #expect(repository.setCalls.first?.blocked == blocked)
        #expect(repository.setCalls.first?.handle == "@Alice")
    }

    @Test func aBlockThatFailsThrowsTheErrorUnchanged() async {
        let repository = StubUserBlockRepository(setResults: [.failure(ModerationError.notFound)])
        let useCase = SetUserBlockUseCase(repository: repository)

        await #expect(throws: ModerationError.notFound) {
            try await useCase.execute(handle: "@alice", blocked: true)
        }
    }

    // MARK: - LoadBlockedAccountsUseCase

    @Test func theBlockedAccountsComeBackAsTheRepositoryGaveThem() async throws {
        let accounts = [
            BlockedAccount(handle: "@newest", avatarURL: URL(string: "https://example.com/n.jpg")),
            BlockedAccount(handle: "@oldest", avatarURL: nil),
        ]
        let repository = StubUserBlockRepository(listResults: [.success(accounts)])

        let loaded = try await LoadBlockedAccountsUseCase(repository: repository).execute()

        #expect(loaded == accounts)
        #expect(repository.listCallCount == 1)
    }

    @Test func aListThatFailsThrowsTheErrorUnchanged() async {
        let repository = StubUserBlockRepository(listResults: [.failure(ModerationError.serverError(503))])
        let useCase = LoadBlockedAccountsUseCase(repository: repository)

        await #expect(throws: ModerationError.serverError(503)) {
            _ = try await useCase.execute()
        }
    }

    // MARK: - The repositories UI tests run on

    /// So that a UI test can block someone and then find them in Settings, the in-memory list answers as the Worker's does:
    /// newest first, each account once, and nothing for an account that was never blocked.
    @Test func theUITestBlockListBehavesLikeTheWorkersList() async throws {
        let repository = UITestUserBlockRepository(blocked: [
            BlockedAccount(handle: "@newer", avatarURL: nil), BlockedAccount(handle: "@older", avatarURL: nil),
        ])
        let block = SetUserBlockUseCase(repository: repository)
        let load = LoadBlockedAccountsUseCase(repository: repository)

        try await block.execute(handle: "@Friend", blocked: true)
        #expect(try await load.execute().map(\.handle) == ["@friend", "@newer", "@older"])

        // The same account again, written another way, is not a second row and does not move.
        try await block.execute(handle: "friend", blocked: true)
        try await block.execute(handle: "@NEWER", blocked: true)
        #expect(try await load.execute().map(\.handle) == ["@friend", "@newer", "@older"])

        try await block.execute(handle: "@NEWER", blocked: false)
        try await block.execute(handle: "@never-blocked", blocked: false)
        #expect(try await load.execute().map(\.handle) == ["@friend", "@older"])
    }

    @Test func theUITestBlockListStartsEmpty() async throws {
        let repository = UITestUserBlockRepository()

        #expect(try await LoadBlockedAccountsUseCase(repository: repository).execute().isEmpty)
    }

    /// With `failsOnce` the first report fails like an unreachable Worker and the next one goes through, so a UI test sees
    /// the error, taps "Try Again" and sees the report taken. Without it nothing fails. Each call is remembered.
    @Test func theUITestReportRepositoryFailsItsFirstCallOnlyWhenToldTo() async throws {
        let submission = ReportSubmission(target: .clip(Self.clipID), reason: .spam, note: nil, alsoBlock: true)

        let failing = UITestReportRepository(failsOnce: true)
        await #expect(throws: ModerationError.serverError(503)) {
            _ = try await failing.report(submission)
        }
        #expect(try await failing.report(submission) == ReportReceipt(blocked: true))
        #expect(try await failing.report(submission) == ReportReceipt(blocked: true))
        #expect(failing.submissions == [submission, submission, submission])

        // The receipt says the person was blocked only when the report asked for it.
        let withoutBlock = ReportSubmission(target: submission.target, reason: .spam, note: nil, alsoBlock: false)
        let steady = UITestReportRepository(failsOnce: false)
        #expect(try await steady.report(submission) == ReportReceipt(blocked: true))
        #expect(try await steady.report(withoutBlock) == ReportReceipt(blocked: false))
        #expect(steady.submissions == [submission, withoutBlock])
    }
}
