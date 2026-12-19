//
//  PushNotificationsViewModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What the main screen does with notifications: asks the viewer once, puts the phone's token on the Worker, takes it back
/// when the viewer denies notifications, and hands over the tap that opens a profile (Review Focus 4 and 5). The phone and
/// the Worker are doubles and each test has an inbox of its own, so nothing here reaches iOS, Apple or a URL session.
@MainActor
struct PushNotificationsViewModelTests {
    /// Fake device tokens of the shape of an iPhone's (64 lowercase hex characters).
    private static let token = "ab12cd34ef56ab78cd90ef12ab34cd56ef78ab90cd12ef34ab56cd78ef90ab12"
    private static let otherToken = "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
    /// What the account that is signed in is called to the registration rules.
    private static let alice = "account-key-of-alice"

    private struct Harness {
        let viewModel: PushNotificationsViewModel
        let events: PushEvents
        let system: FakePushDeviceSystem
        let repository: RecordingPushDeviceRepository
        let account: SignedInAccount
    }

    private func makeHarness(
        permission: PushPermission = .allowed,
        viewerAnswer: Bool = true,
        environment: PushEnvironment = .sandbox,
        registration: PushRegistration? = nil,
        account: String? = PushNotificationsViewModelTests.alice,
        events: PushEvents = PushEvents(),
        isUITesting: Bool = false
    ) -> Harness {
        let system = FakePushDeviceSystem(
            permission: permission, viewerAnswer: viewerAnswer, environment: environment, registration: registration)
        let repository = RecordingPushDeviceRepository()
        let signedIn = SignedInAccount(account)
        let register = RegisterPushDeviceUseCase(
            repository: repository, system: system, accountKey: { signedIn.key })
        let viewModel = PushNotificationsViewModel(events: events, register: register, isUITesting: isUITesting)
        return Harness(viewModel: viewModel, events: events, system: system, repository: repository, account: signedIn)
    }

    /// A device token of the real shape that no other test uses, so a token that reached the shared log can only be this
    /// test's.
    private static func newToken() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// A handle of the real shape that no other test uses.
    private static func newHandle() -> String {
        "@h" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    // MARK: - Asking (Review Focus 5)

    @Test func readyAsksTheUseCaseOnce() async {
        let harness = makeHarness(permission: .notDetermined, viewerAnswer: true)

        await harness.viewModel.mainScreenIsReady()

        #expect(harness.system.permissionRequests == 1, "an undecided viewer is asked")
        #expect(harness.system.tokenRequests == 1, "and a yes asks iOS for the token")
        #expect(harness.repository.calls.isEmpty, "the Worker hears nothing until iOS hands the token back")

        // The next foreground: the viewer is not asked again, and iOS is asked for the token again.
        await harness.viewModel.mainScreenIsReady()

        #expect(harness.system.permissionRequests == 1)
        #expect(harness.system.tokenRequests == 2)
    }

    @Test func aNoFromTheViewerIsFinalAndAsksIosForNoToken() async {
        let harness = makeHarness(permission: .notDetermined, viewerAnswer: false)

        await harness.viewModel.mainScreenIsReady()
        await harness.viewModel.mainScreenIsReady()

        #expect(harness.system.permissionRequests == 1, "asked once and never again")
        #expect(harness.system.tokenRequests == 0)
        #expect(harness.repository.calls.isEmpty)
    }

    /// The use case refuses to ask before a session exists (ruling R20(a)): the question is one-shot.
    @Test func readyWhileNobodyIsSignedInAsksNothing() async {
        let harness = makeHarness(permission: .notDetermined, account: nil)

        await harness.viewModel.mainScreenIsReady()

        #expect(harness.system.permissionRequests == 0)
        #expect(harness.system.tokenRequests == 0)
        #expect(harness.repository.calls.isEmpty)
    }

    @Test func aDeniedPermissionRemovesTheStoredToken() async {
        let stored = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(permission: .denied, registration: stored)

        await harness.viewModel.mainScreenIsReady()
        await harness.viewModel.mainScreenIsReady()

        #expect(
            harness.repository.calls == [.unregister(token: Self.token)], "taken back once, not at every foreground")
        #expect(harness.system.registration == nil)
        #expect(harness.system.permissionRequests == 0, "the viewer is never asked again")
        #expect(harness.system.tokenRequests == 0, "and iOS is asked for no token")
    }

    /// The permission dialog sends the app inactive and back, which starts the view's task again while the first call may
    /// still be waiting for the viewer's answer (ruling R20(b)): the second call must not show the question again.
    @Test(.timeLimit(.minutes(1)))
    func aSecondReadyWhileTheFirstIsAskingDoesNotAskAgain() async {
        let gate = SignOutGate()
        let harness = makeHarness(permission: .notDetermined, viewerAnswer: true)
        harness.system.permissionGate = gate
        let viewModel = harness.viewModel
        let system = harness.system

        // The first call reaches the system's question and waits there for the viewer.
        let first = Task { await viewModel.mainScreenIsReady() }
        await Self.waitUntil { system.permissionRequests == 1 }
        #expect(system.permissionRequests == 1, "the first call is at the question")

        // The second call arrives while the question is still up.
        let secondDone = Flag()
        let second = Task {
            await viewModel.mainScreenIsReady()
            secondDone.raise()
        }
        await Self.waitUntil { secondDone.isRaised }
        #expect(secondDone.isRaised, "the second call returns at once, while the first is still waiting")
        #expect(system.permissionRequests == 1, "and does not ask the viewer a second time")

        await gate.open()
        await first.value
        await second.value

        #expect(system.permissionRequests == 1)
        #expect(system.tokenRequests == 1, "the viewer's yes asked iOS for one token")
    }

    /// Single flight is only for a call that is still running: the one after it asks again.
    @Test func aReadyAfterTheFirstHasFinishedRunsAgain() async {
        let harness = makeHarness(permission: .allowed)

        await harness.viewModel.mainScreenIsReady()
        await harness.viewModel.mainScreenIsReady()
        await harness.viewModel.mainScreenIsReady()

        #expect(harness.system.tokenRequests == 3, "every foreground asks iOS for the token again")
    }

    // MARK: - The token (Review Focus 3)

    @Test func aTokenFromTheDelegateIsPutOnceWithTheSystemsEnvironment() async {
        for environment in [PushEnvironment.sandbox, .production] {
            let harness = makeHarness(environment: environment)
            harness.events.receive(deviceToken: Self.token)

            await harness.viewModel.deviceTokenArrived()
            await harness.viewModel.deviceTokenArrived()

            #expect(
                harness.repository.calls == [.register(token: Self.token, environment: environment)],
                "\(environment): one put in all")
            #expect(
                harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.alice),
                "\(environment)")
        }
    }

    /// A launch finds what the Worker accepted last time in the defaults, and still puts the token once, at its first
    /// delivery: a row the Worker removed meanwhile is put back (ruling R25). A repeat in the same launch is not put.
    @Test func aTokenStoredByAnEarlierLaunchIsPutAtTheFirstDeliveryOfThisOne() async {
        let stored = PushRegistration(token: Self.token, accountKey: Self.alice)
        let harness = makeHarness(registration: stored)
        harness.events.receive(deviceToken: Self.token)

        await harness.viewModel.deviceTokenArrived()
        await harness.viewModel.deviceTokenArrived()

        #expect(
            harness.repository.calls == [.register(token: Self.token, environment: .sandbox)],
            "put once, at the first delivery, whatever the defaults held")
    }

    @Test func withNoTokenInTheInboxNothingIsPut() async {
        let harness = makeHarness()

        await harness.viewModel.deviceTokenArrived()

        #expect(harness.repository.calls.isEmpty)
        #expect(harness.system.registration == nil)
    }

    @Test func aTokenThatArrivesWhileNobodyIsSignedInIsNotPut() async {
        let harness = makeHarness(account: nil)
        harness.events.receive(deviceToken: Self.token)

        await harness.viewModel.deviceTokenArrived()

        #expect(harness.repository.calls.isEmpty)
        #expect(harness.system.registration == nil)

        // The viewer signs in: the token that is waiting in the inbox goes to the Worker.
        harness.account.key = Self.alice
        await harness.viewModel.deviceTokenArrived()

        #expect(harness.repository.calls == [.register(token: Self.token, environment: .sandbox)])
    }

    /// A put that failed is not remembered: the token arrives again at the next foreground and goes again.
    @Test func aFailedPutIsTriedAgainWhenTheTokenArrivesAgain() async {
        let harness = makeHarness()
        harness.events.receive(deviceToken: Self.token)
        harness.repository.failure = PushDeviceError.serverError(503)

        await harness.viewModel.deviceTokenArrived()
        #expect(harness.system.registration == nil, "the Worker never said yes")

        harness.repository.failure = nil
        harness.events.receive(deviceToken: Self.token)
        await harness.viewModel.deviceTokenArrived()

        #expect(harness.repository.calls.count == 2)
        #expect(harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.alice))
    }

    /// A put that the task's cancellation ended is not a failure. The view's task starts again whenever a fact it is keyed
    /// on changes (the permission dialog's inactive-and-back does it), and the Worker never answered the put it cancelled:
    /// nothing is remembered, no warning says the registration failed, and the next delivery puts the token again.
    @Test(.timeLimit(.minutes(1)))
    func aPutCancelledMidFlightIsNotRememberedNotLoggedAsAFailureAndIsPutAgain() async {
        let watch = PushLogWatch()
        let barrier = "barrier-" + UUID().uuidString.lowercased()
        let harness = makeHarness()
        harness.repository.delay = .seconds(60)
        harness.events.receive(deviceToken: Self.token)
        let viewModel = harness.viewModel
        let repository = harness.repository

        let cancelled = Task { await viewModel.deviceTokenArrived() }
        await Self.waitUntil { repository.calls.count == 1 }
        cancelled.cancel()
        await cancelled.value

        #expect(repository.cancelledCalls == 1, "the put was cancelled while it waited for the Worker")
        #expect(harness.system.registration == nil, "the Worker never said yes")
        #expect(harness.system.registrationPutThisLaunch == nil, "so this launch has put nothing")

        repository.delay = nil
        await viewModel.deviceTokenArrived()

        #expect(repository.calls.count == 2, "the next delivery puts the token again")
        #expect(harness.system.registration == PushRegistration(token: Self.token, accountKey: Self.alice))
        // The log keeps the lines in the order they were written: once the barrier is there, every line above it is.
        AppLog.debug("push", barrier)
        #expect(await watch.contains(.debug, barrier))
        let warning = "registration failed: " + CancellationError().localizedDescription
        let warnings = watch.lines.filter { $0.level == .warning && $0.message == warning }
        #expect(warnings.isEmpty, "a cancelled put is no failure")
    }

    /// A newer token is not dropped because a put is still running (ruling R20(b)): `deviceTokenArrived()` is not
    /// single-flight.
    @Test(.timeLimit(.minutes(1)))
    func aNewerTokenIsPutEvenWhileAnEarlierPutIsStillRunning() async {
        let gate = SignOutGate()
        let harness = makeHarness()
        harness.repository.gate = gate
        let viewModel = harness.viewModel
        let repository = harness.repository
        harness.events.receive(deviceToken: Self.token)

        let first = Task { await viewModel.deviceTokenArrived() }
        await Self.waitUntil { repository.calls.count == 1 }
        harness.events.receive(deviceToken: Self.otherToken)
        let second = Task { await viewModel.deviceTokenArrived() }
        await Self.waitUntil { repository.calls.count == 2 }
        await gate.open()
        await first.value
        await second.value

        #expect(
            repository.calls == [
                .register(token: Self.token, environment: .sandbox),
                .register(token: Self.otherToken, environment: .sandbox),
            ])
    }

    // MARK: - Under UI tests

    /// Under `UITEST` the system's dialog would block the tests, so the view model touches nothing: it does not read the
    /// permission, ask, request a token or call the Worker, whatever the phone says and whatever is in the inbox.
    @Test func underUITestingNothingTouchesIOSOrTheNetwork() async {
        let stored = PushRegistration(token: Self.token, accountKey: Self.alice)
        for permission in [PushPermission.notDetermined, .allowed, .denied] {
            let harness = makeHarness(permission: permission, registration: stored, isUITesting: true)
            harness.events.receive(deviceToken: Self.otherToken)

            await harness.viewModel.mainScreenIsReady()
            await harness.viewModel.deviceTokenArrived()

            #expect(harness.system.permissionRequests == 0, "\(permission)")
            #expect(harness.system.tokenRequests == 0, "\(permission)")
            #expect(harness.repository.calls.isEmpty, "\(permission)")
            #expect(harness.system.registration == stored, "\(permission): nothing was written or forgotten")
        }
    }

    /// A launch argument stands in for a tap under `UITEST`, so the tap still reaches the main screen there.
    @Test func underUITestingATapStillReachesTheMainScreen() {
        let harness = makeHarness(isUITesting: true)
        harness.events.park(tappedHandle: "@traveler")

        #expect(harness.viewModel.tappedHandle == "@traveler")
        #expect(harness.viewModel.takeTappedHandle() == "@traveler")
        #expect(harness.viewModel.takeTappedHandle() == nil)
    }

    // MARK: - The tap (Review Focus 4)

    @Test func takeTappedHandleReturnsItOnce() {
        // A tap that launched the app is parked before the view model is made.
        let events = PushEvents()
        events.park(tappedHandle: "@alice")
        let harness = makeHarness(events: events)

        #expect(harness.viewModel.tappedHandle == "@alice")
        #expect(harness.viewModel.takeTappedHandle() == "@alice")
        #expect(harness.viewModel.takeTappedHandle() == nil, "taken once: the profile opens once")
        #expect(harness.viewModel.tappedHandle == nil)
        #expect(events.tappedHandle == nil, "it was taken out of the inbox, not read from a copy of it")
    }

    @Test func theViewModelShowsWhatTheInboxHolds() {
        let harness = makeHarness()
        #expect(harness.viewModel.deviceToken == nil)
        #expect(harness.viewModel.deviceTokenDeliveries == 0)
        #expect(harness.viewModel.tappedHandle == nil)

        harness.events.receive(deviceToken: Self.token)
        harness.events.receive(deviceToken: Self.token)
        harness.events.park(tappedHandle: "@alice")

        #expect(harness.viewModel.deviceToken == Self.token)
        #expect(harness.viewModel.deviceTokenDeliveries == 2)
        #expect(harness.viewModel.tappedHandle == "@alice")
    }

    // MARK: - What the log says

    /// The log is a screen anyone can export, and a token is the address of someone's notifications: whatever an error
    /// says and whatever is in the inbox, no line holds the token or the handle.
    @Test func noLogLineHoldsTheTokenOrTheHandle() async {
        let watch = PushLogWatch()
        let token = Self.newToken()
        let handle = Self.newHandle()

        // A put that fails with an error whose own text carries the token.
        let putting = makeHarness()
        putting.events.receive(deviceToken: token)
        putting.events.park(tappedHandle: handle)
        putting.repository.failure = PushLeakyFailure(leaking: token)
        await putting.viewModel.deviceTokenArrived()
        _ = putting.viewModel.takeTappedHandle()

        // A delete that fails the same way.
        let removing = makeHarness(
            permission: .denied, registration: PushRegistration(token: token, accountKey: Self.alice))
        removing.repository.failure = PushLeakyFailure(leaking: token)
        await removing.viewModel.mainScreenIsReady()

        // Outcomes that go well.
        let working = makeHarness(permission: .allowed)
        working.events.receive(deviceToken: token)
        await working.viewModel.mainScreenIsReady()
        await working.viewModel.deviceTokenArrived()
        await working.viewModel.deviceTokenArrived()

        let reason = "the Worker refused [token] for this account"
        #expect(await watch.contains(.warning, "registration failed: \(reason)"))
        #expect(
            await watch.contains(.warning, "stored token not removed: \(reason)"),
            "a reason is kept for the log, with the token scrubbed out of it")
        #expect(!watch.logMentions(token), "the token never reaches the log")
        #expect(!watch.logMentions(handle), "and neither does the handle")
    }

    @Test func theOutcomesAreLoggedUnderPush() async {
        let watch = PushLogWatch()
        let marker = UUID().uuidString
        let asked = makeHarness(permission: .notDetermined, viewerAnswer: true)
        asked.events.receive(deviceToken: Self.token)
        await asked.viewModel.mainScreenIsReady()
        await asked.viewModel.deviceTokenArrived()
        await asked.viewModel.deviceTokenArrived()

        let failing = makeHarness()
        failing.events.receive(deviceToken: Self.otherToken)
        failing.repository.failure = PushLeakyFailure(leaking: marker)
        await failing.viewModel.deviceTokenArrived()

        #expect(await watch.contains(.info, "permission asked, allowed"))
        #expect(await watch.contains(.info, "token registered"))
        #expect(await watch.contains(.debug, "token already registered"))
        #expect(await watch.contains(.warning, "registration failed: the Worker refused \(marker) for this account"))
    }

    // MARK: - The two rules of the main screen

    /// The five facts, each as it is while the app is open on its main screen with nothing in front of it unless it is
    /// given.
    private static func state(
        signedIn: Bool = true, active: Bool = true, splash: Bool = false, signInSheet: Bool = false,
        deleteAccountSheet: Bool = false
    ) -> PushMainScreenState {
        PushMainScreenState(
            isSignedIn: signedIn, isActive: active, isSplashShowing: splash, showingSignIn: signInSheet,
            showingDeleteAccount: deleteAccountSheet)
    }

    /// Each of the five facts alone turned the way that is in the question's way, by name.
    private static let eachFactInTheWay: [(name: String, state: PushMainScreenState)] = [
        ("signed out", state(signedIn: false)),
        ("the app is not active", state(active: false)),
        ("the splash is showing", state(splash: true)),
        ("the sign-in sheet is up", state(signInSheet: true)),
        ("the delete-account sheet is up", state(deleteAccountSheet: true)),
    ]

    @Test func theQuestionIsAskedOnlyWhenAllFiveFactsAreClear() {
        #expect(Self.state().mayAsk)

        for (name, state) in Self.eachFactInTheWay {
            #expect(!state.mayAsk, "\(name): the viewer is not asked")
        }
    }

    /// A tap needs no session, since a public profile is public; it waits for the app, the splash and the two sheets.
    @Test func aTappedProfileOpensWhenTheScreenIsClearWhetherOrNotAnyoneIsSignedIn() {
        #expect(Self.state().mayOpenTappedProfile)

        for (name, state) in Self.eachFactInTheWay where name != "signed out" {
            #expect(!state.mayOpenTappedProfile, "\(name): the profile waits")
        }
        let signedOut = Self.eachFactInTheWay.first { $0.name == "signed out" }?.state
        #expect(signedOut?.mayOpenTappedProfile == true, "a viewer who is not signed in can still open a profile")
        #expect(signedOut?.mayAsk == false)
    }

    // MARK: - Helpers

    /// Calls `condition` until it holds or a few seconds went by: the calls under test run in tasks of their own.
    private static func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<500 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// Whether something has happened, for a test that waits for it.
@MainActor
private final class Flag {
    private(set) var isRaised = false

    func raise() {
        isRaised = true
    }
}

/// What the app's log gained under `push` since this was made. The log is shared with every other test and keeps only its
/// last 250 entries, so a test asks about the entries that are new, and about what is not there as well as what is.
@MainActor
private struct PushLogWatch {
    private let before: Set<AppLogEntry.ID>

    init() {
        before = Set(AppLogStore.shared.entries.map(\.id))
    }

    /// The `push` lines written since this was made.
    var lines: [AppLogEntry] {
        AppLogStore.shared.entries.filter { !before.contains($0.id) && $0.category == "push" }
    }

    /// `AppLog` writes from a task of its own, so an entry shows up a moment after the call that logged it.
    func contains(_ level: AppLogLevel, _ message: String) async -> Bool {
        for _ in 0..<300 {
            if lines.contains(where: { $0.level == level && $0.message == message }) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Whether any entry of the whole log, old or new and of any category, holds `text`.
    func logMentions(_ text: String) -> Bool {
        AppLogStore.shared.entries.contains { $0.message.contains(text) }
    }
}
