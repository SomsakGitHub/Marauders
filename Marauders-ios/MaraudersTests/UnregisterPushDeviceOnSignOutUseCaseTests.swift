//
//  UnregisterPushDeviceOnSignOutUseCaseTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What a sign out asks of the Worker about this iPhone's push token: take it back, never be held back by the answer,
/// and leave nothing on the phone that points at the account that signed out, a put that is still under way apart: the
/// registration is written only after a put's answer, so the removal does not see it (spec Known limit 13; Review Focus 3).
@MainActor
struct UnregisterPushDeviceOnSignOutUseCaseTests {
    private static let token = "ab12cd34ef56ab78cd90ef12ab34cd56ef78ab90cd12ef34ab56cd78ef90ab12"
    private static let otherToken = "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
    private static let alice = "001234.alice.0001"
    private static let stored = PushRegistration(token: token, accountKey: alice)

    private struct Harness {
        let useCase: UnregisterPushDeviceOnSignOutUseCase
        let system: FakePushDeviceSystem
        let repository: RecordingPushDeviceRepository
    }

    /// A phone that holds `registration` has put it in this launch too, which is what makes the removal's forgetting
    /// show: a put that was made and is then forgotten is put again, a put that was never made would be put anyway.
    private func makeHarness(registration: PushRegistration? = UnregisterPushDeviceOnSignOutUseCaseTests.stored)
        -> Harness
    {
        let system = FakePushDeviceSystem(
            permission: .allowed, registration: registration, registrationPutThisLaunch: registration)
        let repository = RecordingPushDeviceRepository()
        let useCase = UnregisterPushDeviceOnSignOutUseCase(repository: repository, system: system)
        return Harness(useCase: useCase, system: system, repository: repository)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func nothingStoredAsksTheWorkerNothing() async {
        let harness = makeHarness(registration: nil)

        let outcome = await harness.useCase.execute(within: .seconds(30))

        #expect(outcome == .nothingToRemove)
        #expect(harness.repository.calls.isEmpty)
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil)
    }

    @Test func aStoredTokenIsDeletedOnceAndTheRegistrationIsCleared() async {
        let harness = makeHarness()

        let outcome = await harness.useCase.execute(within: .seconds(30))

        #expect(outcome == .removed)
        #expect(harness.repository.calls == [.unregister(token: Self.token)])
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil, "and so is what this launch had put")
    }

    @Test func aDeleteThatFailsIsReportedWithItsReasonAndTheRegistrationIsClearedAnyway() async {
        let harness = makeHarness()
        harness.repository.failure = PushDeviceError.serverError(503)

        let outcome = await harness.useCase.execute(within: .seconds(30))

        #expect(outcome == .failed(reason: "Server responded with status 503"))
        #expect(harness.repository.calls == [.unregister(token: Self.token)], "tried once")
        #expect(harness.system.registration == nil, "the account that signed out is not remembered")
        #expect(harness.system.registrationPutThisLaunch == nil, "nor is the put this launch made for it")
    }

    /// A session the Worker no longer accepts, or one that is gone, cannot make the call: it is a failure like any
    /// other, and the phone still forgets the account.
    @Test func everyKindOfFailureClearsTheRegistrationToo() async {
        let failures: [any Error] = [
            PushDeviceError.signInRequired,
            PushDeviceError.rateLimited,
            URLError(.notConnectedToInternet),
        ]
        for failure in failures {
            let harness = makeHarness()
            harness.repository.failure = failure

            let outcome = await harness.useCase.execute(within: .seconds(30))

            #expect(outcome == .failed(reason: failure.localizedDescription), "\(failure)")
            #expect(harness.system.registration == nil, "\(failure)")
            #expect(harness.system.registrationPutThisLaunch == nil, "\(failure)")
        }
    }

    /// A transport that never answers must not hold the sign out back: the bound is the use case's own, not the
    /// request's.
    @Test(.timeLimit(.minutes(1)))
    func aCallThatNeverAnswersIsGivenUpAtTheTimeoutAndTheRegistrationIsCleared() async {
        let gate = SignOutGate()
        let harness = makeHarness()
        harness.repository.gate = gate

        let outcome = await harness.useCase.execute(within: .milliseconds(50))

        #expect(outcome == .timedOut)
        #expect(harness.repository.calls == [.unregister(token: Self.token)])
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil)
        await gate.open()
    }

    /// A request that is given up must not go on in the background: `URLSession` ends it when its task is cancelled.
    @Test(.timeLimit(.minutes(1)))
    func aSlowCallIsCancelledWhenTheTimeoutIsReached() async {
        let harness = makeHarness()
        harness.repository.delay = .seconds(60)

        let outcome = await harness.useCase.execute(within: .milliseconds(50))
        await waitUntil { harness.repository.cancelledCalls == 1 }

        #expect(outcome == .timedOut)
        #expect(harness.repository.cancelledCalls == 1)
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil)
    }

    /// The answer that arrives first is the outcome; the timer that is left behind changes nothing later.
    @Test func anAnswerInTimeIsNotOverruledByTheTimer() async {
        let harness = makeHarness()
        harness.repository.delay = .milliseconds(10)

        let outcome = await harness.useCase.execute(within: .seconds(30))

        #expect(outcome == .removed)
        #expect(harness.repository.cancelledCalls == 0)
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil)
    }

    /// The use case reads the token when the sign out runs, not when it was made: a registration that was stored or
    /// replaced since is the one that is taken back.
    @Test func theStoredTokenIsReadWhenTheSignOutRuns() async {
        let harness = makeHarness(registration: nil)
        harness.system.registration = PushRegistration(token: Self.otherToken, accountKey: Self.alice)

        let outcome = await harness.useCase.execute(within: .seconds(30))

        #expect(outcome == .removed)
        #expect(harness.repository.calls == [.unregister(token: Self.otherToken)])
    }

    // MARK: - A phone that changes hands (Review Focus 3)

    /// Whatever became of the delete, the phone no longer remembers that the Worker holds its token: whoever signs in
    /// next, the same account included, puts it again.
    @Test func afterASignOutTheSameTokenIsPutAgainWhateverBecameOfTheDelete() async {
        let outcomes: [(name: String, failure: (any Error)?)] = [
            ("removed", nil),
            ("failed", PushDeviceError.serverError(503)),
            ("session rejected", PushDeviceError.signInRequired),
        ]
        for (name, failure) in outcomes {
            let harness = makeHarness()
            harness.repository.failure = failure
            _ = await harness.useCase.execute(within: .seconds(30))
            harness.repository.failure = nil
            let signedIn = SignedInAccount(Self.alice)
            let next = RegisterPushDeviceUseCase(
                repository: harness.repository, system: harness.system, accountKey: { signedIn.key })

            let again = await next.register(deviceToken: Self.token)

            #expect(again == .registered, "\(name): the token is put, not taken for registered")
            #expect(
                harness.repository.calls.last == .register(token: Self.token, environment: .sandbox), "\(name)")
            #expect(
                harness.system.registrationPutThisLaunch == PushRegistration(token: Self.token, accountKey: Self.alice),
                "\(name): and this launch remembers the new put")
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func afterASignOutThatTimedOutTheTokenIsPutAgainToo() async {
        let gate = SignOutGate()
        let harness = makeHarness()
        harness.repository.gate = gate
        let outcome = await harness.useCase.execute(within: .milliseconds(50))
        await gate.open()
        let signedIn = SignedInAccount(Self.alice)
        let next = RegisterPushDeviceUseCase(
            repository: harness.repository, system: harness.system, accountKey: { signedIn.key })

        let again = await next.register(deviceToken: Self.token)

        #expect(outcome == .timedOut)
        #expect(again == .registered, "the same account puts the token again, not taken for registered already")
        #expect(harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.alice))
    }

    // MARK: - What a reason may hold

    @Test func noReasonEverHoldsTheDeviceToken() async {
        let harness = makeHarness()
        harness.repository.failure = PushLeakyFailure(leaking: Self.token)

        let outcome = await harness.useCase.execute(within: .seconds(30))

        guard case .failed(let reason) = outcome else {
            Issue.record("expected a failure, got \(outcome)")
            return
        }
        #expect(!reason.contains(Self.token))
        #expect(reason.contains("the Worker refused"), "the rest of the text is kept for the log")
    }

    // MARK: - A session that ended without a sign out

    /// A session the Worker has already ended cannot ask it anything, but the phone must not go on believing the Worker
    /// holds its token for that account: the same Apple ID that signs up again after a deletion has the same account
    /// key, and the next put must not be skipped as already made.
    @Test func forgettingClearsTheRegistrationAndAsksNothing() async {
        let harness = makeHarness()

        harness.useCase.forgetRegistration()
        harness.useCase.forgetRegistration()

        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil, "what this launch had put is forgotten too")
        #expect(harness.repository.calls.isEmpty, "the Worker is not asked, and nothing is repeated either")
        let signedIn = SignedInAccount(Self.alice)
        let next = RegisterPushDeviceUseCase(
            repository: harness.repository, system: harness.system, accountKey: { signedIn.key })

        let again = await next.register(deviceToken: Self.token)

        #expect(again == .registered, "the token is put again, not taken for registered")
        #expect(harness.repository.calls == [.register(token: Self.token, environment: .sandbox)])
    }

    /// Read when it is asked, not when the use case was made: a sign out asks it to tell whether the phone has anything
    /// the Worker should be asked to take back.
    @Test func hasRegistrationIsTrueOnlyWhileOneIsHeld() async {
        let harness = makeHarness(registration: nil)
        #expect(!harness.useCase.hasRegistration, "nothing was ever registered")

        harness.system.registration = Self.stored
        #expect(harness.useCase.hasRegistration)

        _ = await harness.useCase.execute(within: .seconds(30))
        #expect(!harness.useCase.hasRegistration, "a sign out leaves none")

        harness.system.registration = Self.stored
        harness.useCase.forgetRegistration()
        #expect(!harness.useCase.hasRegistration, "nor does forgetting")
    }
}
