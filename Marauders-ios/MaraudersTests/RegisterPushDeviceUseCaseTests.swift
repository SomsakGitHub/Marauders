//
//  RegisterPushDeviceUseCaseTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// When this iPhone asks for notification permission and a device token, and when its token goes to the Worker
/// (Review Focus 3 and 5). The system and the Worker are doubles: nothing here reaches Apple or a URL session.
@MainActor
struct RegisterPushDeviceUseCaseTests {
    /// Fake device tokens of the shape of an iPhone's (64 lowercase hex characters).
    private static let token = "ab12cd34ef56ab78cd90ef12ab34cd56ef78ab90cd12ef34ab56cd78ef90ab12"
    private static let otherToken = "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
    private static let alice = "001234.alice.0001"
    private static let bob = "001234.bob.0002"

    private struct Harness {
        let useCase: RegisterPushDeviceUseCase
        let system: FakePushDeviceSystem
        let repository: RecordingPushDeviceRepository
        let account: SignedInAccount
    }

    private func makeHarness(
        permission: PushPermission = .allowed,
        viewerAnswer: Bool = true,
        environment: PushEnvironment = .sandbox,
        registration: PushRegistration? = nil,
        registrationPutThisLaunch: PushRegistration? = nil,
        account: String? = RegisterPushDeviceUseCaseTests.alice
    ) -> Harness {
        let system = FakePushDeviceSystem(
            permission: permission, viewerAnswer: viewerAnswer, environment: environment, registration: registration,
            registrationPutThisLaunch: registrationPutThisLaunch)
        let repository = RecordingPushDeviceRepository()
        let signedIn = SignedInAccount(account)
        let useCase = RegisterPushDeviceUseCase(
            repository: repository, system: system, accountKey: { signedIn.key })
        return Harness(useCase: useCase, system: system, repository: repository, account: signedIn)
    }

    // MARK: - The permission (Review Focus 5)

    @Test func aViewerWhoWasNotAskedYetIsAskedOnceAndAYesAsksIosForAToken() async {
        let harness = makeHarness(permission: .notDetermined, viewerAnswer: true)

        let outcome = await harness.useCase.refreshPermission()

        #expect(outcome == .asked(allowed: true))
        #expect(harness.system.permissionRequests == 1)
        #expect(harness.system.tokenRequests == 1)
        #expect(harness.repository.calls.isEmpty, "the Worker hears nothing until iOS hands a token back")
    }

    @Test func aNoIsFinalSoNoTokenIsRequestedAndTheViewerIsNeverAskedAgain() async {
        let harness = makeHarness(permission: .notDetermined, viewerAnswer: false)

        let first = await harness.useCase.refreshPermission()
        #expect(first == .asked(allowed: false))
        #expect(harness.system.permissionRequests == 1)
        #expect(harness.system.tokenRequests == 0)

        // The next time the app is opened, and the one after: the question is not shown again and no token is asked for.
        let second = await harness.useCase.refreshPermission()
        let third = await harness.useCase.refreshPermission()
        #expect(second == .nothingToDo)
        #expect(third == .nothingToDo)
        #expect(harness.system.permissionRequests == 1)
        #expect(harness.system.tokenRequests == 0)
        #expect(harness.repository.calls.isEmpty)
    }

    /// After a yes the viewer is not asked again, but every foreground asks iOS for the token again: that is how a
    /// failed registration, a sign-in on a phone that already said yes, and a token iOS replaced all come back to the
    /// Worker.
    @Test func anAllowedViewerIsNeverAskedAndEveryCallAsksIosForAToken() async {
        let harness = makeHarness(permission: .allowed)

        let first = await harness.useCase.refreshPermission()
        let second = await harness.useCase.refreshPermission()
        let third = await harness.useCase.refreshPermission()

        #expect([first, second, third] == [.tokenRequested, .tokenRequested, .tokenRequested])
        #expect(harness.system.permissionRequests == 0)
        #expect(harness.system.tokenRequests == 3)
        #expect(harness.repository.calls.isEmpty)
    }

    /// A viewer who is registered already is still asked about on every foreground: iOS may have replaced the token or
    /// the Worker may have lost it, and only a token that comes back can tell, because a put needs one.
    @Test func anAllowedViewerWhoIsRegisteredStillAsksIosForTheTokenEveryTime() async {
        let registered = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(permission: .allowed, registration: registered, registrationPutThisLaunch: registered)

        let first = await harness.useCase.refreshPermission()
        let second = await harness.useCase.refreshPermission()

        #expect([first, second] == [.tokenRequested, .tokenRequested])
        #expect(harness.system.tokenRequests == 2)
        #expect(harness.repository.calls.isEmpty, "asking iOS is not a put: only a token that comes back is one")
        #expect(harness.system.registration == registered)
    }

    @Test func aViewerWhoSaidYesIsNotAskedAgainOnTheNextLaunch() async {
        let harness = makeHarness(permission: .notDetermined, viewerAnswer: true)

        let first = await harness.useCase.refreshPermission()
        let second = await harness.useCase.refreshPermission()

        #expect(first == .asked(allowed: true))
        #expect(second == .tokenRequested)
        #expect(harness.system.permissionRequests == 1)
        #expect(harness.system.tokenRequests == 2)
    }

    @Test func aDeniedViewerIsNeverAskedAndNoTokenIsRequested() async {
        let harness = makeHarness(permission: .denied)

        let outcome = await harness.useCase.refreshPermission()

        #expect(outcome == .nothingToDo, "nothing is stored, so there is nothing to take back")
        #expect(harness.system.permissionRequests == 0)
        #expect(harness.system.tokenRequests == 0)
        #expect(harness.repository.calls.isEmpty, "the Worker is not asked about a phone it never heard of")
    }

    @Test func aDeniedViewerWithAStoredTokenHasItDeletedOnceAndTheRegistrationCleared() async {
        let stored = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(permission: .denied, registration: stored, registrationPutThisLaunch: stored)

        let first = await harness.useCase.refreshPermission()
        let second = await harness.useCase.refreshPermission()

        #expect(first == .removedStoredToken)
        #expect(harness.repository.calls == [.unregister(token: Self.token)])
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil, "and so is what this launch had put")
        #expect(second == .nothingToDo, "the next foreground has nothing left to take back")
        #expect(harness.repository.calls.count == 1)
        #expect(harness.system.permissionRequests == 0)
        #expect(harness.system.tokenRequests == 0)
    }

    @Test func aDeleteThatFailsKeepsTheRegistrationSoTheNextForegroundTriesAgain() async {
        let stored = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(permission: .denied, registration: stored, registrationPutThisLaunch: stored)
        harness.repository.failure = PushDeviceError.serverError(503)

        let failed = await harness.useCase.refreshPermission()

        #expect(failed == .couldNotRemoveStoredToken(reason: "Server responded with status 503"))
        #expect(harness.system.registration == stored, "what the Worker may still hold is still remembered")
        #expect(harness.system.registrationPutThisLaunch == stored, "and so is what this launch put")
        #expect(harness.repository.calls == [.unregister(token: Self.token)], "one delete per call, no retry inside it")

        harness.repository.failure = nil
        let retried = await harness.useCase.refreshPermission()

        #expect(retried == .removedStoredToken)
        #expect(harness.repository.calls == [.unregister(token: Self.token), .unregister(token: Self.token)])
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil)
    }

    /// The viewer said yes, the phone was registered, and later the viewer switched notifications off in iOS Settings.
    @Test func aDenialInSettingsLaterStopsHoldingTheTokenOnTheWorker() async {
        let harness = makeHarness(permission: .allowed)
        _ = await harness.useCase.refreshPermission()
        let registered = await harness.useCase.register(deviceToken: Self.token)
        #expect(registered == .registered)

        harness.system.currentPermission = .denied
        let outcome = await harness.useCase.refreshPermission()

        #expect(outcome == .removedStoredToken)
        #expect(
            harness.repository.calls == [
                .register(token: Self.token, environment: .sandbox), .unregister(token: Self.token),
            ])
        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil)
        #expect(harness.system.permissionRequests == 0, "and the app never asks again")
    }

    /// The token the Worker was asked to drop is on it no more, so the same token is put again once the viewer allows
    /// notifications again in Settings, and not taken for one this launch has put already.
    @Test func theSameTokenIsPutAgainAfterADenialTookItBackAndTheViewerAllowedAgain() async {
        let harness = makeHarness(permission: .allowed)
        let first = await harness.useCase.register(deviceToken: Self.token)
        harness.system.currentPermission = .denied
        let removal = await harness.useCase.refreshPermission()
        harness.system.currentPermission = .allowed

        let again = await harness.useCase.register(deviceToken: Self.token)

        #expect(first == .registered)
        #expect(removal == .removedStoredToken)
        #expect(again == .registered, "put, not taken for registered")
        #expect(
            harness.repository.calls == [
                .register(token: Self.token, environment: .sandbox), .unregister(token: Self.token),
                .register(token: Self.token, environment: .sandbox),
            ])
    }

    // MARK: - Putting the token on the Worker (Review Focus 3)

    @Test func noAccountPutsNothing() async {
        let harness = makeHarness(account: nil)

        let outcome = await harness.useCase.register(deviceToken: Self.token)

        #expect(outcome == .notSignedIn)
        #expect(harness.repository.calls.isEmpty)
        #expect(harness.system.registration == nil)
    }

    @Test func aFirstTokenIsPutWithTheSystemsEnvironmentAndThenStoredWithTheAccount() async {
        for environment in [PushEnvironment.sandbox, .production] {
            let harness = makeHarness(environment: environment)

            let outcome = await harness.useCase.register(deviceToken: Self.token)

            #expect(outcome == .registered, "\(environment)")
            #expect(
                harness.repository.calls == [.register(token: Self.token, environment: environment)],
                "\(environment)")
            #expect(
                harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.alice),
                "\(environment)")
            #expect(
                harness.system.registrationPutThisLaunch == PushRegistration(token: Self.token, accountKey: Self.alice),
                "\(environment): this launch remembers having put it")
        }
    }

    /// Once for each launch: a second delivery of the same token for the same account, in the same launch, is not put.
    @Test func theSameTokenUnderTheSameAccountPutsNothingMoreInTheSameLaunch() async {
        let harness = makeHarness()

        let first = await harness.useCase.register(deviceToken: Self.token)
        let second = await harness.useCase.register(deviceToken: Self.token)
        let third = await harness.useCase.register(deviceToken: Self.token)

        #expect(first == .registered)
        #expect(second == .alreadyRegistered)
        #expect(third == .alreadyRegistered)
        #expect(harness.repository.calls == [.register(token: Self.token, environment: .sandbox)], "one put in all")
    }

    /// What a launch finds: the phone's defaults still hold what the Worker accepted last time, and this launch has put
    /// nothing. The token goes to the Worker all the same, once: a row the Worker removed while the token was still
    /// valid (Apple's answer at a first real send, the Worker's trim to ten phones) comes back at the next launch.
    @Test func aRegistrationRememberedFromTheLastLaunchIsPutOnceMoreAtTheFirstTokenOfThisLaunch() async {
        let remembered = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(registration: remembered)

        let first = await harness.useCase.register(deviceToken: Self.token)
        let second = await harness.useCase.register(deviceToken: Self.token)

        #expect(first == .registered, "this launch has put nothing, whatever the defaults hold")
        #expect(second == .alreadyRegistered, "and its second delivery is not put")
        #expect(harness.repository.calls == [.register(token: Self.token, environment: .sandbox)], "one put in all")
        #expect(harness.system.registration == remembered)
        #expect(harness.system.registrationPutThisLaunch == remembered)
    }

    /// A stored registration that is not the one asked for changes nothing: it is not what decides.
    @Test func aStoredRegistrationOfAnotherTokenOrAccountIsNotWhatDecides() async {
        let others = [
            PushRegistration(token: Self.otherToken, accountKey: Self.alice),
            PushRegistration(token: Self.token, accountKey: Self.bob),
        ]
        for stored in others {
            let harness = makeHarness(registration: stored)

            let outcome = await harness.useCase.register(deviceToken: Self.token)

            #expect(outcome == .registered, "\(stored)")
            #expect(harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.alice))
        }
    }

    /// What this launch put is not what the phone stored: asking again after a put needs no stored registration, and the
    /// memory of a put is not lost with it.
    @Test func whatThisLaunchPutDecidesWhateverTheDefaultsHold() async {
        let putThisLaunch = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(registration: nil, registrationPutThisLaunch: putThisLaunch)

        let outcome = await harness.useCase.register(deviceToken: Self.token)

        #expect(outcome == .alreadyRegistered)
        #expect(harness.repository.calls.isEmpty)
        #expect(harness.system.registration == nil, "nothing is written when nothing is put")
    }

    /// A phone that changes hands (Review Focus 3): the same token for another account must reach the Worker, which
    /// moves it, or the first owner's notices would go on arriving on it.
    @Test func theSameTokenUnderAnotherAccountIsPutAgain() async {
        let harness = makeHarness(account: Self.alice)
        let first = await harness.useCase.register(deviceToken: Self.token)

        harness.account.key = Self.bob
        let second = await harness.useCase.register(deviceToken: Self.token)
        let third = await harness.useCase.register(deviceToken: Self.token)

        #expect(first == .registered)
        #expect(second == .registered)
        #expect(third == .alreadyRegistered)
        let put = RecordingPushDeviceRepository.Call.register(token: Self.token, environment: .sandbox)
        #expect(harness.repository.calls == [put, put], "once for each account")
        #expect(harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.bob))
        #expect(harness.system.registrationPutThisLaunch == PushRegistration(token: Self.token, accountKey: Self.bob))
    }

    @Test func aNewTokenUnderTheSameAccountIsPutAgain() async {
        let harness = makeHarness()
        _ = await harness.useCase.register(deviceToken: Self.token)

        let outcome = await harness.useCase.register(deviceToken: Self.otherToken)

        #expect(outcome == .registered)
        #expect(
            harness.repository.calls == [
                .register(token: Self.token, environment: .sandbox),
                .register(token: Self.otherToken, environment: .sandbox),
            ])
        let expected = PushRegistration(token: Self.otherToken, accountKey: Self.alice)
        #expect(harness.system.registration == expected)
        #expect(harness.system.registrationPutThisLaunch == expected)
    }

    // MARK: - A put that fails

    @Test func aFailedPutIsReportedAndLeavesTheStoredRegistrationAsItWas() async {
        // Nothing was stored: nothing is stored after, and this launch has put nothing.
        let empty = makeHarness()
        empty.repository.failure = PushDeviceError.serverError(500)
        let none = await empty.useCase.register(deviceToken: Self.token)
        #expect(none == .failed(reason: "Server responded with status 500"))
        #expect(empty.system.registration == nil)
        #expect(empty.system.registrationPutThisLaunch == nil)

        // Another token was stored and put: it stays, and is not replaced by one the Worker never accepted.
        let before = PushRegistration(token: Self.otherToken, accountKey: Self.alice)
        let held = makeHarness(registration: before, registrationPutThisLaunch: before)
        held.repository.failure = PushDeviceError.serverError(500)
        let kept = await held.useCase.register(deviceToken: Self.token)
        #expect(kept == .failed(reason: "Server responded with status 500"))
        #expect(held.system.registration == before)
        #expect(held.system.registrationPutThisLaunch == before)
    }

    /// Every way a put can fail is one outcome, with the text of the error for the log. `signInRequired` is one of them:
    /// the Worker answers 401 for an account it does not know, too, so it is not a reason to stop trying later.
    @Test func everyKindOfFailureIsReportedWithItsText() async {
        let failures: [any Error] = [
            PushDeviceError.signInRequired,
            PushDeviceError.rateLimited,
            PushDeviceError.serverError(503),
            URLError(.notConnectedToInternet),
            CancellationError(),
        ]
        for failure in failures {
            let harness = makeHarness()
            harness.repository.failure = failure

            let outcome = await harness.useCase.register(deviceToken: Self.token)

            #expect(outcome == .failed(reason: failure.localizedDescription), "\(failure)")
            #expect(harness.system.registration == nil, "\(failure)")
            #expect(harness.system.registrationPutThisLaunch == nil, "\(failure)")
        }
    }

    /// No retry loop: a call that fails puts once and answers. The retry is the next time iOS hands the token back,
    /// which the next foreground makes happen.
    @Test func aFailedPutIsNotRetriedInsideTheCallButTheNextDeliveryOfTheSameTokenPutsAgain() async {
        let harness = makeHarness()
        harness.repository.failure = PushDeviceError.serverError(503)

        let first = await harness.useCase.register(deviceToken: Self.token)
        #expect(first == .failed(reason: "Server responded with status 503"))
        #expect(harness.repository.calls.count == 1, "one put per call")

        let second = await harness.useCase.register(deviceToken: Self.token)
        #expect(second == .failed(reason: "Server responded with status 503"))
        #expect(harness.repository.calls.count == 2, "the same token is put again, once for this call")

        harness.repository.failure = nil
        let third = await harness.useCase.register(deviceToken: Self.token)
        #expect(third == .registered)
        #expect(harness.repository.calls.count == 3)
        #expect(harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.alice))
        #expect(
            harness.system.registrationPutThisLaunch == PushRegistration(token: Self.token, accountKey: Self.alice),
            "the put that went through is what this launch remembers")
    }

    @Test func aSuccessfulPutIsNotRepeatedForTheSameToken() async {
        let harness = makeHarness()

        let first = await harness.useCase.register(deviceToken: Self.token)
        let second = await harness.useCase.register(deviceToken: Self.token)

        #expect(first == .registered)
        #expect(second == .alreadyRegistered)
        #expect(harness.repository.calls.count == 1)
    }

    // MARK: - What a reason may hold

    /// A reason goes to the log, and a device token is the address of someone's notifications: whatever error came
    /// back, its text is scrubbed of the token before it is handed on, by every path that reports a reason.
    @Test func noReasonEverHoldsTheDeviceToken() async {
        let leaky = PushLeakyFailure(leaking: Self.token)

        let put = makeHarness()
        put.repository.failure = leaky
        let registration = await put.useCase.register(deviceToken: Self.token)

        let stored = PushRegistration(token: Self.token, accountKey: Self.alice)
        let denied = makeHarness(permission: .denied, registration: stored)
        denied.repository.failure = leaky
        let permission = await denied.useCase.refreshPermission()

        guard case .failed(let putReason) = registration else {
            Issue.record("expected a failure, got \(registration)")
            return
        }
        guard case .couldNotRemoveStoredToken(let deleteReason) = permission else {
            Issue.record("expected a failure, got \(permission)")
            return
        }
        for reason in [putReason, deleteReason] {
            #expect(!reason.contains(Self.token))
            #expect(reason.contains("the Worker refused"), "the rest of the text is kept for the log")
        }
    }

    // MARK: - Nobody is signed in (Review Focus 5)

    /// The system's question is shown once and "Don't Allow" is final, so the rules themselves refuse to ask before a
    /// session exists, whatever the caller's timing: a viewer who has not signed in yet is not spent on the question.
    @Test func signedOutAViewerWhoWasNotAskedYetIsNotAskedAndNothingIsRequested() async {
        let harness = makeHarness(permission: .notDetermined, viewerAnswer: true, account: nil)

        let outcome = await harness.useCase.refreshPermission()

        #expect(outcome == .nothingToDo)
        #expect(harness.system.permissionRequests == 0, "the one-shot question waits for a session")
        #expect(harness.system.tokenRequests == 0)
        #expect(harness.system.currentPermission == .notDetermined, "the viewer is as undecided as they were")
        #expect(harness.repository.calls.isEmpty)

        // Signed in, the same call asks.
        harness.account.key = Self.alice
        let signedIn = await harness.useCase.refreshPermission()

        #expect(signedIn == .asked(allowed: true))
        #expect(harness.system.permissionRequests == 1)
        #expect(harness.system.tokenRequests == 1)
    }

    /// A delete needs the session's token, so a signed-out phone would send one that cannot work at every foreground. The
    /// registration stays, and the next foreground that is signed in takes the token back.
    @Test func signedOutADeniedViewerWithAStoredTokenDeletesNothing() async {
        let stored = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(permission: .denied, registration: stored, account: nil)

        let outcome = await harness.useCase.refreshPermission()

        #expect(outcome == .nothingToDo)
        #expect(harness.repository.calls.isEmpty, "no delete is tried without a session")
        #expect(harness.system.registration == stored, "and what the Worker may still hold is still remembered")

        // Signed in, the same call takes the stored token back.
        harness.account.key = Self.alice
        let signedIn = await harness.useCase.refreshPermission()

        #expect(signedIn == .removedStoredToken)
        #expect(harness.repository.calls == [.unregister(token: Self.token)])
    }

    @Test func signedOutAViewerWhoAllowedNotificationsGetsNoTokenRequest() async {
        let harness = makeHarness(permission: .allowed, account: nil)

        let outcome = await harness.useCase.refreshPermission()

        #expect(outcome == .nothingToDo)
        #expect(harness.system.tokenRequests == 0, "a token that comes back could not be put without an account")
        #expect(harness.system.permissionRequests == 0)
        #expect(harness.repository.calls.isEmpty)
    }
}
