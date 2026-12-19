//
//  PushDoubles.swift
//  MaraudersTests
//

import Foundation
import Synchronization

@testable import Marauders

/// The calls of a sign out in the order they arrived, shared by the doubles that take them, so a test can tell which
/// came first. The doubles are called from tasks of their own while the test reads, which the lock makes safe.
final class CallSequence: Sendable {
    private let steps = Mutex<[String]>([])

    /// Notes that `step` has just arrived and returns its place in the order, counted from 1.
    @discardableResult
    func note(_ step: String) -> Int {
        steps.withLock {
            $0.append(step)
            return $0.count
        }
    }

    /// Every step that arrived, in the order it arrived.
    var order: [String] { steps.withLock { $0 } }
}

/// What the doubles of a sign out call their steps in a `CallSequence`.
enum SignOutStep {
    static let sharing = "location sharing switched off"
    static let revoke = "refresh token revoked"
    static let registerPhone = "push device registered"
    static let removePhone = "push device removed"
}

/// The iPhone's side of push notifications as the registration rules meet it: what iOS says the viewer allowed, what
/// the viewer answers when it asks, how often it was asked for a permission and for a token, and the registration the
/// app keeps. Nothing here reaches `UserNotifications` or Apple.
final class FakePushDeviceSystem: PushDeviceSystem {
    var environment: PushEnvironment
    /// What `permission()` reads now. A test changes it to play a viewer who switched notifications off in Settings.
    var currentPermission: PushPermission
    /// What the viewer answers when the system's question is shown. As with iOS, a question that was answered is never
    /// shown again: the answer becomes `currentPermission`, and a later `requestPermission()` only reports it.
    var viewerAnswer: Bool
    /// What the Worker last accepted for this phone, as the app keeps it between launches.
    var registration: PushRegistration?
    /// What this launch has put on the Worker successfully, as the app keeps it: in memory only. A test that plays a
    /// phone that has put its token in this launch gives it the same registration as `registration`; a fresh launch,
    /// with whatever the defaults hold, leaves it nil.
    var registrationPutThisLaunch: PushRegistration?
    /// The system's question waits here, once it was counted, before the viewer's answer is applied, like a question
    /// the viewer has not answered yet. Nil answers at once.
    var permissionGate: SignOutGate?
    /// How many times the system's question was asked for, answered or not.
    private(set) var permissionRequests = 0
    /// How many times iOS was asked for a device token.
    private(set) var tokenRequests = 0

    init(
        permission: PushPermission = .notDetermined,
        viewerAnswer: Bool = true,
        environment: PushEnvironment = .sandbox,
        registration: PushRegistration? = nil,
        registrationPutThisLaunch: PushRegistration? = nil
    ) {
        self.currentPermission = permission
        self.viewerAnswer = viewerAnswer
        self.environment = environment
        self.registration = registration
        self.registrationPutThisLaunch = registrationPutThisLaunch
    }

    func permission() async -> PushPermission {
        currentPermission
    }

    func requestPermission() async -> Bool {
        permissionRequests += 1
        if let permissionGate { await permissionGate.wait() }
        if currentPermission == .notDetermined {
            currentPermission = viewerAnswer ? .allowed : .denied
        }
        return currentPermission == .allowed
    }

    func requestDeviceToken() {
        tokenRequests += 1
    }
}

/// The Worker's push-device routes as the registration rules meet them: every call in the order it arrived, with the
/// token and the environment it carried, what the saved session and the sign out around it looked like at that moment,
/// and a call that can fail, answer late or never answer.
final class RecordingPushDeviceRepository: PushDeviceRepository, @unchecked Sendable {
    enum Call: Equatable {
        case register(token: String, environment: PushEnvironment)
        case unregister(token: String)
    }

    /// What was true when a call arrived.
    struct Arrival: Equatable {
        /// The access token the saved session held; nil once a sign out has cleared it.
        let accessToken: String?
        /// The place the call took in `sequence`; nil when no sequence is shared.
        let sequence: Int?
    }

    /// Thrown by a call instead of answering; a test clears it to play a Worker that is well again.
    var failure: Error?
    /// A call waits here before it answers, and ignores cancellation while it does, like a transport that is stuck.
    var gate: SignOutGate?
    /// A call answers this late, but gives way to cancellation the way a `URLSession` request does.
    var delay: Duration?
    /// The session a sign out is clearing; read when a call arrives, to tell whether it still had its token.
    var session: SignOutSessionStorage?
    /// Shared with the other doubles of a sign out: each call notes itself in it when it arrives.
    var sequence: CallSequence?
    private(set) var calls: [Call] = []
    /// What each call found when it arrived, in the order of `calls`.
    private(set) var arrivals: [Arrival] = []
    /// How many calls were cancelled while they waited for `delay`.
    private(set) var cancelledCalls = 0

    func register(token: String, environment: PushEnvironment) async throws {
        calls.append(.register(token: token, environment: environment))
        noteArrival(as: SignOutStep.registerPhone)
        try await answer()
    }

    func unregister(token: String) async throws {
        calls.append(.unregister(token: token))
        noteArrival(as: SignOutStep.removePhone)
        try await answer()
    }

    private func noteArrival(as step: String) {
        arrivals.append(Arrival(accessToken: session?.accessToken, sequence: sequence?.note(step)))
    }

    private func answer() async throws {
        if let gate { await gate.wait() }
        if let delay {
            do {
                try await Task.sleep(for: delay)
            } catch {
                cancelledCalls += 1
                throw error
            }
        }
        if let failure { throw failure }
    }
}

/// The viewer who is signed in, as the registration rules read it each time they need it: a test signs in as someone
/// else, or out, by changing `key`.
final class SignedInAccount {
    var key: String?

    init(_ key: String?) {
        self.key = key
    }
}

/// An error whose text carries a device token, as no real one does: the proof that a reason handed to the log is
/// scrubbed whatever the error says.
struct PushLeakyFailure: LocalizedError {
    let leaking: String

    var errorDescription: String? { "the Worker refused \(leaking) for this account" }
}
