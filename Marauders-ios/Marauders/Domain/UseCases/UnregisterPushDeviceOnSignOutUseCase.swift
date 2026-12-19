//
//  UnregisterPushDeviceOnSignOutUseCase.swift
//  Marauders
//

import Foundation

/// Takes this iPhone's push token off the Worker as the viewer signs out, so the account that signed out stops getting
/// "someone started following you" on a phone that is no longer theirs. Only a request that carries the session's token
/// can do it, so a sign out runs this before it clears the token, and after the calls it already makes.
///
/// Best effort, like those: it never throws and never waits longer than the time it is given, so the sign out is never
/// held back by it. A viewer who is offline leaves the token on the Worker, which moves it to whoever registers this
/// phone next.
///
/// Whatever the outcome, the phone forgets what it had registered by then, and what this launch had put on the Worker: a
/// later account, the same one included, must put the token on the Worker again rather than be taken for registered
/// already. A put that is still under way has registered nothing yet, so it is not seen here and not forgotten either
/// (spec Known limit 13).
struct UnregisterPushDeviceOnSignOutUseCase {
    enum Outcome: Equatable, Sendable {
        /// The Worker took the token back.
        case removed
        /// The phone holds no registration, so nothing was asked. A put that is still under way has not written one yet.
        case nothingToRemove
        /// The call went wrong; `reason` is for the log and never holds the token.
        case failed(reason: String)
        /// No answer in time; the call was given up.
        case timedOut
    }

    private let repository: PushDeviceRepository
    private let system: PushDeviceSystem

    init(repository: PushDeviceRepository, system: PushDeviceSystem) {
        self.repository = repository
        self.system = system
    }

    /// Whether the phone holds a registration that a sign out would ask the Worker to take back. Read when asked.
    var hasRegistration: Bool { system.registration != nil }

    /// Makes the phone forget what the Worker last accepted for it, and what this launch had put, and asks the Worker
    /// nothing. A session that ended without a sign out (the Worker rejected its token, its account was deleted, Apple
    /// revoked the credential) cannot make the delete, but the phone must not go on believing the Worker holds its token
    /// for that account: the account key is the same when the same Apple ID signs up again, and a kept registration, or a
    /// kept memory of this launch's put, would make the phone skip the put the new account needs.
    func forgetRegistration() {
        system.registration = nil
        system.registrationPutThisLaunch = nil
    }

    /// Reads the registered token when it runs, not when the use case was made: it may have been replaced since. The
    /// registration is written only after a put's answer, so a put that is still under way is not seen here (spec Known
    /// limit 13).
    func execute(within timeout: Duration) async -> Outcome {
        guard let token = system.registration?.token else { return .nothingToRemove }
        let repository = repository
        let outcome = await TimeBoundedCall.run(timeout: timeout, { try await repository.unregister(token: token) })
        system.registration = nil
        system.registrationPutThisLaunch = nil
        switch outcome {
        case .finished:
            return .removed
        case .failed(let reason):
            return .failed(reason: PushDeviceToken.redacting(token, in: reason))
        case .timedOut:
            return .timedOut
        }
    }
}
