//
//  SignOutPushDeviceTests.swift
//  MaraudersTests
//

import AuthenticationServices
import Foundation
import Testing

@testable import Marauders
@testable import MaraudersAuth

/// Signing out takes this iPhone's push token off the Worker too, as the third call of the sign out: after the location
/// sharing call and the refresh token revoke, inside the same window, and without ever holding the sign out back. A
/// session that ended without the viewer asking has no working token to ask with, so it asks the Worker nothing; the
/// phone still forgets what it had registered, whichever way the session ended (Review Focus 3).
///
/// Serialized because the app's log is shared by every test and these tests also check what is not said in it.
@Suite(.serialized)
@MainActor
struct SignOutPushDeviceTests {
    private static let userID = "001234.abcdef.5678"
    private static let accountKey = "account-key-of-001234"

    /// A device token of the real shape (lowercase hexadecimal) that no other test uses, so a token that reached the
    /// shared log can only be this test's.
    private static func newToken() -> String {
        (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// A refresh token of the real shape (43 base64url characters) that no other test uses.
    private static func newRefreshToken() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "") + "-_abcdefghi"
    }

    private struct Harness {
        let viewModel: AuthViewModel
        let storage: SignOutSessionStorage
        let refresh: MemoryRefreshTokenStore
        let authAPI: SequencedAuthAPI
        let sharing: SignOutSharingRepository
        let repository: RecordingPushDeviceRepository
        let system: FakePushDeviceSystem
        let sequence: CallSequence
        let accessToken: String
        /// The device token the phone's registration holds when `registered` is true: the one a sign out must ask the
        /// Worker to remove. It is unique to the harness, so a log that mentions it was written by this test.
        let token: String
    }

    /// A viewer with a saved session whose sign out asks `sharing` first, the Worker's `authAPI` second and `repository`
    /// third, all inside `window`, the way the composition root wires it. The session is not restored yet.
    ///
    /// `switchesSharingOff: false` leaves the sharing call out. A test of a later step alone in a window of a few
    /// hundred milliseconds needs it: a sharing call that a busy machine slowed down would use the window up, and the
    /// later step would never be made.
    private func makeHarness(
        accessToken: String = TestAccessToken.make(expiresIn: 3_600),
        refreshToken: String? = SignOutPushDeviceTests.newRefreshToken(),
        registered: Bool = true,
        wiresThePhone: Bool = true,
        switchesSharingOff: Bool = true,
        window: Duration = .seconds(30),
        revoke: SequencedAuthAPI.Behavior = .answers,
        apple: ASAuthorizationAppleIDProvider.CredentialState = .authorized
    ) -> Harness {
        let token = Self.newToken()
        let sequence = CallSequence()
        let storage = SignOutSessionStorage(userID: Self.userID, accessToken: accessToken)
        let refresh = MemoryRefreshTokenStore(token: refreshToken)
        let authAPI = SequencedAuthAPI(behavior: revoke, sequence: sequence)
        authAPI.accessStore = storage
        let sharing = SignOutSharingRepository(sharing: true)
        sharing.session = storage
        sharing.whileAsked = { @Sendable in sequence.note(SignOutStep.sharing) }
        // A phone that holds a registration has put it in this launch as well: the memory of that put is one more thing a
        // session that ends must make it forget.
        let held = registered ? PushRegistration(token: token, accountKey: Self.accountKey) : nil
        let system = FakePushDeviceSystem(
            permission: .allowed, registration: held, registrationPutThisLaunch: held)
        let repository = RecordingPushDeviceRepository()
        repository.session = storage
        repository.sequence = sequence
        let viewModel = AuthViewModel(
            sessionStore: storage,
            tokenStore: storage,
            refreshTokenStore: refresh,
            authAPI: authAPI,
            credentialState: { _ in apple },
            signOutWindow: window
        )
        if switchesSharingOff {
            viewModel.stopSharingOnSignOut = StopLocationSharingOnSignOutUseCase(repository: sharing, timeout: window)
        }
        if wiresThePhone {
            viewModel.removePushDeviceOnSignOut = UnregisterPushDeviceOnSignOutUseCase(
                repository: repository, system: system)
        }
        return Harness(
            viewModel: viewModel, storage: storage, refresh: refresh, authAPI: authAPI, sharing: sharing,
            repository: repository, system: system, sequence: sequence, accessToken: accessToken, token: token)
    }

    private func signedIn(
        refreshToken: String? = SignOutPushDeviceTests.newRefreshToken(),
        registered: Bool = true,
        wiresThePhone: Bool = true,
        switchesSharingOff: Bool = true,
        window: Duration = .seconds(30),
        revoke: SequencedAuthAPI.Behavior = .answers
    ) async -> Harness {
        let harness = makeHarness(
            refreshToken: refreshToken, registered: registered, wiresThePhone: wiresThePhone,
            switchesSharingOff: switchesSharingOff, window: window, revoke: revoke)
        await harness.viewModel.restoreSession()
        return harness
    }

    // MARK: - the sign out

    @Test func signingOutRemovesThePhoneWhileTheSessionStillWorks() async throws {
        let log = LogWatch()
        let harness = await signedIn()
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.repository.calls == [.unregister(token: harness.token)])
        #expect(
            harness.repository.arrivals.map(\.accessToken) == [harness.accessToken],
            "the Worker is asked while the session still holds its token")
        #expect(harness.system.registration == nil, "the phone no longer remembers the account that signed out")
        #expect(harness.system.registrationPutThisLaunch == nil, "nor the put this launch made for it")
        #expect(!harness.viewModel.isSignedIn)
        #expect(harness.storage.accessToken == nil)
        #expect(await log.contains(.info, "push device removed before sign out"))
    }

    @Test func thePhoneIsRemovedAfterTheRefreshTokenIsRevoked() async throws {
        let harness = await signedIn()
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        let revoked = try #require(harness.authAPI.calls.first?.sequence)
        let removed = try #require(harness.repository.arrivals.first?.sequence)
        #expect(harness.authAPI.calls.count == 1)
        #expect(harness.repository.calls.count == 1)
        #expect(revoked < removed)
    }

    /// The window is shared in this order: sharing off, then the refresh token, then the phone.
    @Test func theThreeStepsRunInTheOrderSharingRevokePhone() async throws {
        let harness = await signedIn()
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.sequence.order == [SignOutStep.sharing, SignOutStep.revoke, SignOutStep.removePhone])
    }

    /// The steps do not depend on each other: one that failed leaves the next one its turn.
    @Test func aFailedSharingCallAndAFailedRevokeStillLetThePhoneBeRemoved() async throws {
        let log = LogWatch()
        let harness = await signedIn(revoke: .fails(SignOutSharingFailure(marker: UUID().uuidString)))
        harness.sharing.failure = SignOutSharingFailure(marker: UUID().uuidString)
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.sharing.calls.count == 1)
        #expect(harness.authAPI.calls.count == 1)
        #expect(harness.repository.calls == [.unregister(token: harness.token)])
        #expect(harness.system.registration == nil)
        #expect(!harness.viewModel.isSignedIn)
        #expect(await log.contains(.info, "push device removed before sign out"))
    }

    @Test(.timeLimit(.minutes(1)))
    func aSlowRemovalNeverHoldsTheSignOutBack() async throws {
        let log = LogWatch()
        let gate = SignOutGate()
        let window = Duration.milliseconds(500)
        let harness = await signedIn(switchesSharingOff: false, window: window)
        // The Worker never answers the removal: the gate stays shut and ignores cancellation, like a stuck transport.
        harness.repository.gate = gate
        try #require(harness.viewModel.isSignedIn)

        let clock = ContinuousClock()
        let started = clock.now
        await harness.viewModel.signOut()
        let elapsed = started.duration(to: clock.now)

        // A removal that held the sign out back would never end, since the gate stays shut.
        #expect(elapsed < window + .seconds(5), "the sign out ends with its window")
        #expect(!harness.viewModel.isSignedIn)
        #expect(!harness.viewModel.isSigningOut)
        #expect(harness.authAPI.calls.count == 1, "the revoke was still made")
        #expect(harness.repository.calls == [.unregister(token: harness.token)])
        #expect(harness.system.registration == nil, "given up, the registration is forgotten all the same")
        #expect(harness.storage.accessToken == nil)
        #expect(harness.refresh.token == nil)
        #expect(await log.contains(.warning, "push device not removed before sign out: no answer in time"))
        await gate.open()
    }

    @Test func aFailedRemovalIsLoggedAndTheSignOutGoesOn() async throws {
        let log = LogWatch()
        let harness = await signedIn()
        // An error whose own text carries the token: the reason that is logged is scrubbed whatever the error says.
        harness.repository.failure = PushLeakyFailure(leaking: harness.token)
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.repository.calls == [.unregister(token: harness.token)])
        #expect(harness.authAPI.calls.count == 1)
        #expect(!harness.viewModel.isSignedIn)
        #expect(!harness.viewModel.isSigningOut)
        #expect(harness.storage.userID == nil)
        #expect(harness.storage.accessToken == nil)
        #expect(harness.system.registration == nil)
        #expect(
            await log.contains(
                .warning, "push device not removed before sign out: the Worker refused [token] for this account"))
        #expect(!log.mentions(harness.token), "the token never reaches the log")
        #expect(harness.viewModel.errorMessage == nil, "the viewer is shown no error, and none holds the token")
    }

    // MARK: - no time left

    /// The sharing call used the whole window, so the revoke and the phone get none: neither is started, and each says so.
    @Test(.timeLimit(.minutes(1)))
    func noTimeLeftIsSaid() async throws {
        let log = LogWatch()
        let gate = SignOutGate()
        let harness = await signedIn(window: .milliseconds(200))
        // Sharing never answers, so it is given up when the window ends.
        harness.sharing.gate = gate
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.sharing.calls.count == 1)
        #expect(harness.authAPI.calls.isEmpty)
        #expect(harness.repository.calls.isEmpty, "the removal is given no time, so it is not even started")
        #expect(!harness.viewModel.isSignedIn)
        #expect(await log.contains(.warning, "push device not removed before sign out: no time left"))
        #expect(
            await log.contains(.warning, "refresh token not revoked before sign out: no time left"),
            "both steps say so in the one sign out")
        await gate.open()
    }

    /// What is left of the window after the revoke is what the phone gets: a revoke that never answers uses it up.
    @Test(.timeLimit(.minutes(1)))
    func aRevokeThatUsedUpTheRestOfTheWindowLeavesThePhoneNoTime() async throws {
        let log = LogWatch()
        let gate = SignOutGate()
        let harness = await signedIn(switchesSharingOff: false, window: .milliseconds(300), revoke: .stuck(gate))
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.authAPI.calls.count == 1)
        #expect(harness.repository.calls.isEmpty, "the removal is given no time, so it is not even started")
        #expect(!harness.viewModel.isSignedIn)
        #expect(await log.contains(.warning, "refresh token not revoked before sign out: no answer in time"))
        #expect(await log.contains(.warning, "push device not removed before sign out: no time left"))
        await gate.open()
    }

    /// A phone with nothing registered has nothing that was not removed, so there is nothing to warn about.
    @Test(.timeLimit(.minutes(1)))
    func noTimeLeftIsNotSaidWhenNothingIsRegistered() async throws {
        let log = LogWatch()
        let gate = SignOutGate()
        let harness = await signedIn(registered: false, window: .milliseconds(200))
        harness.sharing.gate = gate
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.repository.calls.isEmpty)
        #expect(!harness.viewModel.isSignedIn)
        #expect(
            await log.contains(.warning, "refresh token not revoked before sign out: no time left"),
            "the sign out did run out of time")
        #expect(await log.pushDeviceLines().isEmpty)
        await gate.open()
    }

    // MARK: - nothing to remove

    @Test func withoutTheHookSigningOutStillWorks() async throws {
        let log = LogWatch()
        let harness = await signedIn(wiresThePhone: false)
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.repository.calls.isEmpty)
        #expect(harness.sharing.calls.count == 1)
        #expect(harness.authAPI.calls.count == 1)
        #expect(!harness.viewModel.isSignedIn)
        #expect(harness.storage.userID == nil)
        #expect(harness.storage.accessToken == nil)
        #expect(harness.refresh.token == nil)
        #expect(await log.pushDeviceLines().isEmpty)
    }

    @Test func aPhoneWithNothingRegisteredAsksTheWorkerNothingAndSaysNothing() async throws {
        let log = LogWatch()
        let harness = await signedIn(registered: false)
        try #require(harness.viewModel.isSignedIn)

        await harness.viewModel.signOut()

        #expect(harness.repository.calls.isEmpty)
        #expect(harness.system.registration == nil)
        #expect(!harness.viewModel.isSignedIn)
        #expect(harness.storage.accessToken == nil)
        #expect(await log.pushDeviceLines().isEmpty)
    }

    // MARK: - sessions the Worker has already ended (Review Focus 3)

    /// Its token is no use to the Worker any more, so nothing can be asked of it.
    @Test func aRejectedSessionAsksTheWorkerNothing() async throws {
        let harness = await signedIn()
        try #require(harness.viewModel.isSignedIn)
        try #require(harness.system.registration != nil)

        harness.viewModel.handleRejectedAccessToken(harness.accessToken)
        try? await Task.sleep(for: .milliseconds(50))

        #expect(!harness.viewModel.isSignedIn)
        #expect(harness.repository.calls.isEmpty)
    }

    /// The account is gone on the Worker, and its push tokens with it.
    @Test func accountDeletionAsksTheWorkerNothing() async throws {
        let harness = await signedIn()
        try #require(harness.viewModel.isSignedIn)
        try #require(harness.system.registration != nil)

        await harness.viewModel.finishAccountDeletion()
        try? await Task.sleep(for: .milliseconds(50))

        #expect(!harness.viewModel.isSignedIn)
        #expect(harness.repository.calls.isEmpty)
    }

    // MARK: - the phone forgets whichever way the session ended (ruling R19)

    /// The account key is the same when the same Apple ID signs up again, so a registration that was kept would make
    /// the phone skip the put the new account needs.
    @Test func aRejectedSessionMakesThePhoneForgetItsRegistration() async throws {
        let harness = await signedIn()
        try #require(harness.viewModel.isSignedIn)
        try #require(harness.system.registration != nil)
        try #require(harness.system.registrationPutThisLaunch != nil)

        harness.viewModel.handleRejectedAccessToken(harness.accessToken)

        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil, "and so is the memory of this launch's put")
        #expect(harness.repository.calls.isEmpty)
    }

    @Test func accountDeletionMakesThePhoneForgetItsRegistration() async throws {
        let harness = await signedIn()
        try #require(harness.viewModel.isSignedIn)
        try #require(harness.system.registration != nil)
        try #require(harness.system.registrationPutThisLaunch != nil)

        await harness.viewModel.finishAccountDeletion()

        #expect(harness.system.registration == nil)
        #expect(harness.system.registrationPutThisLaunch == nil, "and so is the memory of this launch's put")
        #expect(harness.repository.calls.isEmpty)
    }

    /// The removal was skipped for lack of time, which leaves the registration alone; clearing the session does not.
    @Test(.timeLimit(.minutes(1)))
    func aSignOutWithNoTimeLeftStillMakesThePhoneForget() async throws {
        let gate = SignOutGate()
        let harness = await signedIn(window: .milliseconds(200))
        harness.sharing.gate = gate
        try #require(harness.viewModel.isSignedIn)
        try #require(harness.system.registration != nil)

        await harness.viewModel.signOut()

        #expect(harness.repository.calls.isEmpty, "the removal was skipped")
        #expect(harness.system.registration == nil, "and the phone forgot all the same")
        #expect(harness.system.registrationPutThisLaunch == nil, "the memory of this launch's put included")
        await gate.open()
    }

    /// A session that is found ended when the app restores it: its access token ran out with no refresh token to renew
    /// it, or Apple says the account behind it was revoked.
    @Test func anEndedSessionAtRestoreMakesThePhoneForget() async {
        let expired = makeHarness(accessToken: TestAccessToken.make(expiresIn: -60), refreshToken: nil)
        let revoked = makeHarness(apple: .revoked)

        for (reason, harness) in [("expired", expired), ("revoked", revoked)] {
            #expect(harness.system.registration != nil, "\(reason): the phone holds a registration to begin with")

            await harness.viewModel.restoreSession()

            #expect(!harness.viewModel.isSignedIn, "\(reason): the session is over")
            #expect(harness.system.registration == nil, "\(reason): the phone forgot the account")
            #expect(harness.system.registrationPutThisLaunch == nil, "\(reason): and the put this launch made for it")
            #expect(harness.repository.calls.isEmpty, "\(reason): nothing was asked of the Worker")
        }
    }
}

// MARK: - doubles

/// What the app's log gained since this was made. The log is shared with every other test and keeps only its last 250
/// entries, so a test asks about the entries that are new, and about what is not there as well as what is.
@MainActor
private struct LogWatch {
    private let before: Set<AppLogEntry.ID>

    init() {
        before = Set(AppLogStore.shared.entries.map(\.id))
    }

    private var added: [AppLogEntry] {
        AppLogStore.shared.entries.filter { !before.contains($0.id) }
    }

    /// `AppLog` writes from a task of its own, so an entry shows up a moment after the call that logged it.
    func contains(_ level: AppLogLevel, _ fragment: String) async -> Bool {
        for _ in 0..<300 {
            let found = added.contains {
                $0.category == "auth" && $0.level == level && $0.message.contains(fragment)
            }
            if found { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Every line the push device step wrote, after giving the log a moment to receive them.
    func pushDeviceLines() async -> [String] {
        try? await Task.sleep(for: .milliseconds(50))
        return added.filter { $0.category == "auth" && $0.message.hasPrefix("push device") }.map(\.message)
    }

    /// Whether any entry of the whole log, old or new, holds `text`.
    func mentions(_ text: String) -> Bool {
        AppLogStore.shared.entries.contains { $0.message.contains(text) }
    }
}

/// The Worker's sign-out route as a sign out meets it: it notes where the revoke came among the calls of the sign out
/// together with what the saved session held at that moment, and can fail or never answer.
private final class SequencedAuthAPI: AuthAPIClientProtocol, @unchecked Sendable {
    enum Behavior {
        case answers
        case fails(any Error)
        /// Waits at the gate and ignores cancellation, like a transport that is stuck.
        case stuck(SignOutGate)
    }

    struct Call: Equatable {
        let token: String
        /// The place the call took in the sign out's `CallSequence`.
        let sequence: Int
        /// What the saved session held when the call arrived.
        let storedAccessToken: String?
    }

    private let behavior: Behavior
    private let sequence: CallSequence
    var accessStore: SignOutSessionStorage?
    private(set) var calls: [Call] = []

    init(behavior: Behavior, sequence: CallSequence) {
        self.behavior = behavior
        self.sequence = sequence
    }

    func exchangeAppleIdentityToken(_ identityToken: String, countryCode: String) async throws -> AuthTokens {
        throw AuthAPIError.invalidResponse
    }

    func refreshTokens(using refreshToken: String) async throws -> AuthTokens {
        throw AuthAPIError.invalidResponse
    }

    func revokeRefreshToken(_ refreshToken: String) async throws {
        calls.append(
            Call(
                token: refreshToken,
                sequence: sequence.note(SignOutStep.revoke),
                storedAccessToken: accessStore?.accessToken
            ))
        switch behavior {
        case .answers:
            return
        case .fails(let error):
            throw error
        case .stuck(let gate):
            await gate.wait()
        }
    }
}
