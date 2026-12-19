//
//  PushRegistrarTests.swift
//  MaraudersTests
//

import Foundation
import Synchronization
import Testing
import UserNotifications

@testable import Marauders

/// This iPhone's side of push notifications: what the viewer allowed and the question asked of them, the request for a
/// device token, what the Worker last accepted (kept in the phone's defaults), and the key that stands for an account.
///
/// Nothing here reaches iOS. The notification center is a fake, the request for a token is a counter, every test runs on
/// a defaults suite of its own, and the one place that would talk to `UserNotifications`
/// (`SystemNotificationCenter`'s two calls) is not called: only its pure parts are.
@MainActor
struct PushRegistrarTests {
    private let suite = ThrowawayDefaults()
    private let tokenRequests = TokenRequestCounter()

    /// Fake device tokens of the shape of an iPhone's (64 lowercase hex characters), and fake Apple user ids of the
    /// shape of a real one (six digits, 32 hex characters, four digits): none belongs to anyone.
    private static let token = "ab12cd34ef56ab78cd90ef12ab34cd56ef78ab90cd12ef34ab56cd78ef90ab12"
    private static let otherToken = "0f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
    private static let alice = "001234.0a1b2c3d4e5f60718293a4b5c6d7e8f9.1234"
    private static let bob = "001234.f9e8d7c6b5a4938271605f4e3d2c1b0a.5678"

    /// The two keys the registration is kept under in an installed app's defaults: a rename would make every phone that
    /// registered before it look unregistered.
    private static let tokenDefaultsKey = "push.registration.token"
    private static let accountDefaultsKey = "push.registration.account"

    private func makeRegistrar(
        center: FakeNotificationCenter = FakeNotificationCenter(),
        defaults: UserDefaults? = nil,
        environment: PushEnvironment = .sandbox
    ) -> PushRegistrar {
        let counter = tokenRequests
        return PushRegistrar(
            center: center,
            requestToken: { counter.count += 1 },
            defaults: defaults ?? suite.defaults,
            environment: environment
        )
    }

    // MARK: - What iOS says the viewer allowed

    @Test func authorizedProvisionalAndEphemeralAreAllowed() {
        #expect(SystemNotificationCenter.permission(for: .authorized) == .allowed)
        #expect(SystemNotificationCenter.permission(for: .provisional) == .allowed)
        #expect(SystemNotificationCenter.permission(for: .ephemeral) == .allowed)
    }

    @Test func deniedIsDenied() {
        #expect(SystemNotificationCenter.permission(for: .denied) == .denied)
    }

    @Test func notDeterminedIsNotDetermined() {
        #expect(SystemNotificationCenter.permission(for: .notDetermined) == .notDetermined)
    }

    /// A status iOS adds later must do neither of the two things that cost something here: reading it as `notDetermined`
    /// would show the system's question again, and reading it as `denied` would take the phone's token off the Worker.
    /// `allowed` does the least harm: the app asks iOS for its token at each foreground and keeps it on the Worker.
    @Test func aStatusIosAddsLaterIsNeitherAskedAboutNorTakenBack() throws {
        for raw in [5, 99] {
            let future = try #require(UNAuthorizationStatus(rawValue: raw), "no status with raw value \(raw)")
            let permission = SystemNotificationCenter.permission(for: future)

            #expect(permission != .notDetermined, "raw value \(raw) would show the question again")
            #expect(permission != .denied, "raw value \(raw) would take the token off the Worker")
            #expect(permission == .allowed)
        }
    }

    /// The question asks for banners and sounds and nothing else: no badge, and no quiet or critical alerts.
    @Test func theQuestionAsksForAlertsAndSoundsOnly() {
        #expect(SystemNotificationCenter.authorizationOptions == [.alert, .sound])
    }

    /// The system's center is taken inside each call and never kept: one kept in a property would be a call to iOS the
    /// moment a `SystemNotificationCenter` is made. A struct that stores nothing has no size, so this fails when a
    /// property is added.
    @Test func theSystemCenterStoresNothingSoMakingOneCallsNoIos() {
        #expect(MemoryLayout<SystemNotificationCenter>.size == 0)
    }

    // MARK: - The registrar over a center

    @Test func theRegistrarForwardsPermissionAndTheRequest() async {
        let center = FakeNotificationCenter(permission: .notDetermined, answer: true)
        let registrar = makeRegistrar(center: center)

        // What iOS reports now comes back as it is, in each of its three states.
        for permission in [PushPermission.notDetermined, .denied, .allowed] {
            center.setPermission(permission)
            #expect(await registrar.permission() == permission)
        }
        #expect(center.permissionReads == 3)
        #expect(center.authorizationRequests == 0, "reading the permission shows the viewer nothing")

        // Each request goes to the center once, and the viewer's answer comes back unchanged.
        center.setPermission(.notDetermined)
        center.setAnswer(true)
        #expect(await registrar.requestPermission() == true)
        #expect(center.authorizationRequests == 1)

        center.setPermission(.notDetermined)
        center.setAnswer(false)
        #expect(await registrar.requestPermission() == false)
        #expect(center.authorizationRequests == 2)

        #expect(tokenRequests.count == 0, "the question and the token are separate steps: a yes does not fetch one")
    }

    @Test func requestDeviceTokenCallsTheClosureOnce() {
        let center = FakeNotificationCenter()
        let registrar = makeRegistrar(center: center)

        registrar.requestDeviceToken()

        #expect(tokenRequests.count == 1)

        // Every call asks iOS again: that is how a token iOS replaced, or one the Worker did not accept, comes back.
        registrar.requestDeviceToken()
        #expect(tokenRequests.count == 2)
        #expect(center.permissionReads == 0)
        #expect(center.authorizationRequests == 0, "asking for a token never asks the viewer anything")
    }

    /// Nothing in `init` calls iOS (the center, the closure that registers for remote notifications), and neither do the
    /// plain reads of the registration and the environment.
    @Test func constructingARegistrarCallsNothing() {
        let center = FakeNotificationCenter()

        let registrar = makeRegistrar(center: center)
        _ = registrar.registration
        _ = registrar.environment

        #expect(center.permissionReads == 0)
        #expect(center.authorizationRequests == 0)
        #expect(tokenRequests.count == 0)
    }

    // MARK: - Which of Apple's push services

    @Test func environmentIsWhatItWasGiven() {
        #expect(makeRegistrar(environment: .production).environment == .production)
        #expect(makeRegistrar(environment: .sandbox).environment == .sandbox)
    }

    /// The unit tests run on a simulator, and a simulator's tokens come from the sandbox service. (A build run from Xcode
    /// on an iPhone has a provisioning profile embedded and is `sandbox` too: only a store build is `production`.)
    @Test func thisBuildsEnvironmentIsSandboxWhereTheTestsRun() {
        #expect(PushRegistrar.thisBuildsEnvironment() == .sandbox)

        // A registrar made without an environment takes this build's.
        let registrar = PushRegistrar(center: FakeNotificationCenter(), requestToken: {}, defaults: suite.defaults)
        #expect(registrar.environment == .sandbox)
    }

    /// Neither helper needs the main actor, and both are `nonisolated` so that code off it can use them (a delegate
    /// callback, a detached task): this stops compiling if either is not.
    @Test func theBuildAndAccountHelpersCanBeUsedOffTheMainActor() async {
        let (key, environment) = await Task.detached {
            (PushRegistrar.accountKey(forUserID: "abc"), PushRegistrar.thisBuildsEnvironment())
        }.value

        #expect(key == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(environment == .sandbox)
    }

    // MARK: - What the Worker last accepted

    @Test func aRegistrationSurvivesInTheDefaults() {
        let accountKey = PushRegistrar.accountKey(forUserID: Self.alice)
        let registration = PushRegistration(token: Self.token, accountKey: accountKey)
        let first = makeRegistrar()
        #expect(first.registration == nil, "a phone that never registered has nothing")

        first.registration = registration

        #expect(first.registration == registration)
        // The next launch: a second registrar over the same defaults reads what the first one kept.
        #expect(makeRegistrar().registration == registration)
        // Defaults of another phone, or another test, hold nothing of it.
        let other = ThrowawayDefaults()
        #expect(makeRegistrar(defaults: other.defaults).registration == nil)

        first.registration = nil

        #expect(first.registration == nil)
        #expect(suite.defaults.object(forKey: Self.tokenDefaultsKey) == nil, "the token key is removed")
        #expect(suite.defaults.object(forKey: Self.accountDefaultsKey) == nil, "the account key is removed")
        #expect(makeRegistrar().registration == nil)
    }

    @Test func aNewRegistrationReplacesTheOldOneInBothKeys() {
        let alice = PushRegistrar.accountKey(forUserID: Self.alice)
        let bob = PushRegistrar.accountKey(forUserID: Self.bob)
        let registrar = makeRegistrar()
        registrar.registration = PushRegistration(token: Self.token, accountKey: alice)

        // Another account on the same phone, then a token iOS replaced for that account.
        registrar.registration = PushRegistration(token: Self.token, accountKey: bob)
        #expect(makeRegistrar().registration == PushRegistration(token: Self.token, accountKey: bob))

        registrar.registration = PushRegistration(token: Self.otherToken, accountKey: bob)
        #expect(makeRegistrar().registration == PushRegistration(token: Self.otherToken, accountKey: bob))
    }

    /// The defaults hold the two keys and nothing else, and what is under them is the token and the hashed account key:
    /// the Apple user id is written nowhere.
    @Test func theRegistrationIsKeptUnderTwoKeysAndTheUserIdIsNotAmongThem() throws {
        let accountKey = PushRegistrar.accountKey(forUserID: Self.alice)

        makeRegistrar().registration = PushRegistration(token: Self.token, accountKey: accountKey)

        #expect(suite.defaults.object(forKey: Self.tokenDefaultsKey) as? String == Self.token)
        #expect(suite.defaults.object(forKey: Self.accountDefaultsKey) as? String == accountKey)
        let domain = try #require(suite.defaults.persistentDomain(forName: suite.name))
        #expect(Set(domain.keys) == [Self.tokenDefaultsKey, Self.accountDefaultsKey])
        for (key, value) in domain {
            #expect(!"\(value)".contains(Self.alice), "\(key) holds the Apple user id")
            #expect(!"\(value)".contains("0a1b2c3d4e5f60718293a4b5c6d7e8f9"), "\(key) holds part of the Apple user id")
        }
    }

    @Test func aHalfWrittenRegistrationReadsAsNone() {
        let accountKey = PushRegistrar.accountKey(forUserID: Self.alice)

        suite.defaults.set(Self.token, forKey: Self.tokenDefaultsKey)
        #expect(makeRegistrar().registration == nil, "a token and no account")

        suite.defaults.removeObject(forKey: Self.tokenDefaultsKey)
        suite.defaults.set(accountKey, forKey: Self.accountDefaultsKey)
        #expect(makeRegistrar().registration == nil, "an account and no token")

        // Writing it whole again repairs it.
        suite.defaults.set(Self.token, forKey: Self.tokenDefaultsKey)
        #expect(makeRegistrar().registration == PushRegistration(token: Self.token, accountKey: accountKey))
    }

    @Test func anEmptyStringReadsAsNone() {
        let accountKey = PushRegistrar.accountKey(forUserID: Self.alice)
        let pairs: [(why: String, token: String, account: String)] = [
            ("an empty token", "", accountKey),
            ("an empty account", Self.token, ""),
            ("both empty", "", ""),
        ]

        for (why, token, account) in pairs {
            suite.defaults.set(token, forKey: Self.tokenDefaultsKey)
            suite.defaults.set(account, forKey: Self.accountDefaultsKey)

            #expect(makeRegistrar().registration == nil, "\(why)")
        }
    }

    /// `UserDefaults.string(forKey:)` reads a number as its digits (`5` as "5", `true` as "1"), so a value that is not
    /// text must be refused by looking at what is stored, not at what it can be turned into.
    @Test func aValueThatIsNotAStringReadsAsNone() {
        let accountKey = PushRegistrar.accountKey(forUserID: Self.alice)
        let notStrings: [(why: String, value: Any)] = [
            ("an integer", 5),
            ("a boolean", true),
            ("a number", 1.5),
            ("bytes", Data(Self.token.utf8)),
            ("a list", [Self.token]),
            ("a dictionary", ["token": Self.token]),
        ]

        for (why, value) in notStrings {
            suite.defaults.set(value, forKey: Self.tokenDefaultsKey)
            suite.defaults.set(accountKey, forKey: Self.accountDefaultsKey)
            #expect(makeRegistrar().registration == nil, "\(why) as the token")

            suite.defaults.set(Self.token, forKey: Self.tokenDefaultsKey)
            suite.defaults.set(value, forKey: Self.accountDefaultsKey)
            #expect(makeRegistrar().registration == nil, "\(why) as the account")
        }
    }

    // MARK: - The key that stands for an account

    @Test func accountKeyIsStableHexAndHidesTheId() {
        let key = PushRegistrar.accountKey(forUserID: Self.alice)

        #expect(key.count == 64)
        #expect(key.allSatisfy { "0123456789abcdef".contains($0) }, "lowercase hexadecimal")
        #expect(PushRegistrar.accountKey(forUserID: Self.alice) == key, "the same id gives the same key every time")
        #expect(PushRegistrar.accountKey(forUserID: Self.bob) != key, "another id gives another key")
        #expect(!key.contains(Self.alice))
        #expect(!key.contains("0a1b2c3d4e5f60718293a4b5c6d7e8f9"))
    }

    /// The key is the SHA-256 of the id's UTF-8 bytes in lowercase hex. The expected texts come from `shasum -a 256`, not
    /// from this code, so the algorithm and the byte encoding are both pinned.
    @Test func accountKeyIsTheSha256OfTheIdsUtf8Bytes() {
        let known: [(id: String, key: String)] = [
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("\u{E9}", "4a99557e4033c3539de2eb65472017cad5f9557f7a0625a09f1c3f6e2ba69c4c"),
            (Self.alice, "b782fe243f2f28fc339b268f97b91c9a25e7fe828c96b1d8f317cccca87d554c"),
        ]

        for (id, key) in known {
            #expect(PushRegistrar.accountKey(forUserID: id) == key, "\(id.debugDescription)")
        }
    }

    // MARK: - Under the registration rules

    /// The registrar is what `RegisterPushDeviceUseCase` is given in the app: a token is put once for each launch, and
    /// what the Worker accepted is kept across launches only for the sign-out removal to read. A new launch is a new
    /// registrar over the same defaults: it finds the stored registration and puts the token all the same, once.
    @Test func aTokenTheWorkerAcceptedIsPutOnceMoreWhenTheAppIsOpenedAgainButNotTwiceInOneLaunch() async {
        let repository = RecordingPushDeviceRepository()
        let signedIn = SignedInAccount(PushRegistrar.accountKey(forUserID: Self.alice))
        func useCase(over registrar: PushRegistrar) -> RegisterPushDeviceUseCase {
            RegisterPushDeviceUseCase(repository: repository, system: registrar, accountKey: { signedIn.key })
        }
        let firstLaunch = makeRegistrar(environment: .sandbox)
        let secondLaunch = makeRegistrar()

        let first = await useCase(over: firstLaunch).register(deviceToken: Self.token)
        let repeatInTheFirstLaunch = await useCase(over: firstLaunch).register(deviceToken: Self.token)

        #expect(first == .registered)
        #expect(repeatInTheFirstLaunch == .alreadyRegistered, "the same launch does not put it twice")
        #expect(repository.calls == [.register(token: Self.token, environment: .sandbox)])

        let next = await useCase(over: secondLaunch).register(deviceToken: Self.token)
        let repeatInTheSecondLaunch = await useCase(over: secondLaunch).register(deviceToken: Self.token)

        #expect(next == .registered, "the next launch puts it again, whatever the defaults hold")
        #expect(repeatInTheSecondLaunch == .alreadyRegistered)
        #expect(repository.calls.count == 2)

        signedIn.key = PushRegistrar.accountKey(forUserID: Self.bob)
        let otherAccount = await useCase(over: secondLaunch).register(deviceToken: Self.token)

        #expect(otherAccount == .registered, "the same token under another account is put again: the Worker moves it")
        #expect(repository.calls.count == 3)
    }

    /// What this launch has put lives in the registrar's memory and nowhere else: a new registrar over the same defaults
    /// starts with nothing there, and nothing of it is written to the defaults.
    @Test func whatThisLaunchPutIsKeptInMemoryOnly() {
        let accountKey = PushRegistrar.accountKey(forUserID: Self.alice)
        let registration = PushRegistration(token: Self.token, accountKey: accountKey)
        let first = makeRegistrar()
        #expect(first.registrationPutThisLaunch == nil, "a launch has put nothing yet")

        first.registrationPutThisLaunch = registration

        #expect(first.registrationPutThisLaunch == registration)
        #expect(first.registration == nil, "it is not the stored registration")
        #expect(suite.defaults.object(forKey: Self.tokenDefaultsKey) == nil, "nothing is written for it")
        #expect(suite.defaults.object(forKey: Self.accountDefaultsKey) == nil)
        #expect(suite.defaults.persistentDomain(forName: suite.name)?.isEmpty ?? true)
        #expect(makeRegistrar().registrationPutThisLaunch == nil, "the next launch starts with nothing")

        // And a stored registration is not a put of this launch.
        first.registration = registration
        #expect(makeRegistrar().registration == registration)
        #expect(makeRegistrar().registrationPutThisLaunch == nil, "a launch that finds one has still put nothing")

        first.registrationPutThisLaunch = nil
        #expect(first.registrationPutThisLaunch == nil)
        #expect(first.registration == registration, "forgetting the one leaves the other")
    }

    /// The question is shown once, a yes asks iOS for a token, and every later foreground asks for it again.
    @Test func aViewerIsAskedOnceAndEveryLaterForegroundAsksIosForTheToken() async {
        let center = FakeNotificationCenter(permission: .notDetermined, answer: true)
        let signedIn = PushRegistrar.accountKey(forUserID: Self.alice)
        let useCase = RegisterPushDeviceUseCase(
            repository: RecordingPushDeviceRepository(), system: makeRegistrar(center: center),
            accountKey: { signedIn })

        let first = await useCase.refreshPermission()
        let second = await useCase.refreshPermission()

        #expect(first == .asked(allowed: true))
        #expect(second == .tokenRequested)
        #expect(center.authorizationRequests == 1)
        #expect(tokenRequests.count == 2)
    }
}

// MARK: - Doubles

/// How many times the registrar asked iOS for a device token.
@MainActor
private final class TokenRequestCounter {
    var count = 0
}

/// The notification center as the registrar meets it: what iOS says the viewer allowed, what the viewer answers when
/// the question is shown, and how often each was asked. Like iOS, it shows the question only to a viewer who was never
/// asked, and a viewer who was asked gets their old answer back.
private final class FakeNotificationCenter: NotificationCenterProviding {
    private struct State {
        var permission: PushPermission
        var answer: Bool
        var permissionReads = 0
        var authorizationRequests = 0
    }

    private let state: Mutex<State>

    init(permission: PushPermission = .notDetermined, answer: Bool = true) {
        state = Mutex(State(permission: permission, answer: answer))
    }

    var permissionReads: Int { state.withLock { $0.permissionReads } }
    var authorizationRequests: Int { state.withLock { $0.authorizationRequests } }

    /// Plays a viewer who changed the switch in Settings.
    func setPermission(_ permission: PushPermission) {
        state.withLock { $0.permission = permission }
    }

    /// What the viewer says to the next question.
    func setAnswer(_ answer: Bool) {
        state.withLock { $0.answer = answer }
    }

    func permission() async -> PushPermission {
        state.withLock {
            $0.permissionReads += 1
            return $0.permission
        }
    }

    func requestAuthorization() async -> Bool {
        state.withLock {
            $0.authorizationRequests += 1
            if $0.permission == .notDetermined {
                $0.permission = $0.answer ? .allowed : .denied
            }
            return $0.permission == .allowed
        }
    }
}
