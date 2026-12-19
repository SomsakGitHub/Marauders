//
//  RegisterPushDeviceUseCase.swift
//  Marauders
//

import Foundation

/// The rules for putting this iPhone's push token on the Worker: when to ask the viewer for permission, when to ask iOS
/// for a token, when a token goes to the Worker, and when a token the Worker holds is taken back.
///
/// Its memory is two parts of `PushDeviceSystem`. `registrationPutThisLaunch` is what this launch put on the Worker
/// successfully, kept in memory only, and it alone decides whether a put is made: a token goes to the Worker at its first
/// delivery of each launch, and again whenever the token or the account differs, so a row the Worker lost meanwhile is put
/// back at the next launch. `registration` is what the Worker last accepted, kept between launches, and what a sign-out
/// removal reads to know which token to take back; a launch that finds one there does not take it for a put.
///
/// Both are written after a put that succeeded and never before, so a put that is still under way is in neither, and a
/// sign-out removal that runs meanwhile does not see it (spec Known limit 13). Both are cleared after a delete that
/// succeeded. A call that fails leaves both as they were.
///
/// Nothing here retries. A put that fails answers `.failed` and is not tried again inside the call; the retry is the next
/// foreground. While the permission is `allowed`, every `refreshPermission()` asks iOS for the token again, iOS hands it
/// back to `register(deviceToken:)`, and that puts it unless this launch has put it already.
struct RegisterPushDeviceUseCase {
    enum PermissionOutcome: Equatable {
        /// The viewer had not been asked and has now answered (`allowed` is the answer). A yes also asked iOS for a
        /// token.
        case asked(allowed: Bool)
        /// The viewer allowed notifications earlier: iOS was asked for the token again.
        case tokenRequested
        /// The viewer denied them, and the token the Worker held for this phone was deleted and forgotten (what the
        /// phone stored, and what this launch had put).
        case removedStoredToken
        /// The viewer denied them, but the delete did not go through (`reason` is for the log and never holds the
        /// token). The registration is kept, so the next foreground tries again.
        case couldNotRemoveStoredToken(reason: String)
        /// Nobody is signed in, or the viewer denied notifications and no token is registered: nothing was asked, nothing
        /// was requested and nothing was taken back.
        case nothingToDo
    }

    enum RegistrationOutcome: Equatable {
        /// The Worker accepted the token, and it is now remembered.
        case registered
        /// This launch already put this token for this account, so nothing was sent. It says what this launch did, not
        /// what the Worker holds now: a row the Worker has removed since is put back at the next launch.
        case alreadyRegistered
        /// Nobody is signed in, so nothing was sent.
        case notSignedIn
        /// The put went wrong, for any reason; `reason` is for the log and never holds the token.
        case failed(reason: String)
    }

    private let repository: PushDeviceRepository
    private let system: PushDeviceSystem
    private let signedInAccountKey: () -> String?

    /// `accountKey` names the account that is signed in now, or nil when nobody is; it is read each time it is needed,
    /// not when the use case is made.
    init(repository: PushDeviceRepository, system: PushDeviceSystem, accountKey: @escaping () -> String?) {
        self.repository = repository
        self.system = system
        self.signedInAccountKey = accountKey
    }

    /// Reads what the viewer has allowed and acts on it: asks once when they were never asked, asks iOS for a token on
    /// every call while they allow notifications, and takes the stored token back once they deny them. The caller says
    /// when it is the right time to ask (with the app active and nothing in front of the question).
    ///
    /// Nothing happens while nobody is signed in, whatever the viewer allowed. The system's question is shown once and a
    /// "Don't Allow" is final, so it is never spent before a session exists, however the caller times its calls; a token
    /// that came back could not be put without an account, and a delete needs the session's token. The call that finds
    /// somebody signed in does what is described above.
    func refreshPermission() async -> PermissionOutcome {
        guard signedInAccountKey() != nil else { return .nothingToDo }
        switch await system.permission() {
        case .notDetermined:
            let allowed = await system.requestPermission()
            if allowed { system.requestDeviceToken() }
            return .asked(allowed: allowed)
        case .allowed:
            system.requestDeviceToken()
            return .tokenRequested
        case .denied:
            return await removeStoredToken()
        }
    }

    /// Puts `deviceToken` on the Worker for the signed-in account, unless this launch already put exactly that: the same
    /// token under the same account. The same token under another account is put again, so the Worker moves it and the
    /// phone's previous owner stops hearing from it. The first delivery of a launch is put whatever the phone stored, so a
    /// row the Worker removed since the last launch comes back.
    ///
    /// The registration is written only after the put's answer, so a put that is still under way is not seen by a
    /// sign-out removal (spec Known limit 13).
    func register(deviceToken: String) async -> RegistrationOutcome {
        guard let accountKey = signedInAccountKey() else { return .notSignedIn }
        let registration = PushRegistration(token: deviceToken, accountKey: accountKey)
        if system.registrationPutThisLaunch == registration { return .alreadyRegistered }
        do {
            try await repository.register(token: deviceToken, environment: system.environment)
        } catch {
            return .failed(reason: Self.reason(for: error, hiding: deviceToken))
        }
        system.registration = registration
        system.registrationPutThisLaunch = registration
        return .registered
    }

    /// The viewer denied notifications: the token the Worker holds is of no use and is taken back, once per call. It is
    /// forgotten (the stored registration, and what this launch had put) only when the Worker said yes, so a delete that
    /// failed is tried again at the next foreground.
    private func removeStoredToken() async -> PermissionOutcome {
        guard let stored = system.registration else { return .nothingToDo }
        do {
            try await repository.unregister(token: stored.token)
        } catch {
            return .couldNotRemoveStoredToken(reason: Self.reason(for: error, hiding: stored.token))
        }
        system.registration = nil
        system.registrationPutThisLaunch = nil
        return .removedStoredToken
    }

    private static func reason(for error: Error, hiding token: String) -> String {
        PushDeviceToken.redacting(token, in: error.localizedDescription)
    }
}
