//
//  PushDeviceSystem.swift
//  Marauders
//

import Foundation

/// This iPhone's side of push notifications, as the registration rules see it: what the viewer allowed, asking iOS for a
/// device token, what the Worker last accepted for this phone, and what this launch has put on it. The rules in
/// `RegisterPushDeviceUseCase` and `UnregisterPushDeviceOnSignOutUseCase` decide when each part is used; the app's
/// implementation puts them on `UserNotifications`, the app delegate and the phone's defaults (and, for what this launch
/// has put, on memory).
protocol PushDeviceSystem: AnyObject {
    /// Which of Apple's two push services this build's tokens come from.
    var environment: PushEnvironment { get }

    /// What the viewer has let the app do, read now: it can change in Settings while the app is closed.
    func permission() async -> PushPermission

    /// Shows the system's question and returns whether the viewer said yes. iOS asks only once, so a viewer who was
    /// asked before gets their old answer without a question.
    func requestPermission() async -> Bool

    /// Asks iOS for this phone's device token. The token is handed back later, through the app delegate, to
    /// `RegisterPushDeviceUseCase.register(deviceToken:)`. Calling it again is how a token that iOS replaced, or one the
    /// Worker did not accept, comes back to be registered.
    func requestDeviceToken()

    /// What the Worker last accepted for this phone, kept between launches; nil when nothing is registered. A sign-out
    /// removal reads it to know which token to take back. It does not decide whether a put is made: a launch that finds one
    /// here still puts the token once (`registrationPutThisLaunch`).
    var registration: PushRegistration? { get set }

    /// What this launch has put on the Worker successfully, kept in memory only: it is nil at the start of every launch,
    /// whatever `registration` holds. The registration rules put a token at its first delivery of a launch, and again when
    /// the token or the account differs from this; a repeat of the same token for the same account in the same launch is
    /// not put. A put that failed or was cancelled leaves it as it was.
    ///
    /// It is cleared whenever the phone forgets, or the Worker is asked to drop, what was put: a sign-out removal, the
    /// removal when notifications are denied, and a stored session that is cleared. Otherwise a sign-out and a sign-in of
    /// the same account inside one launch would skip the put that account needs.
    var registrationPutThisLaunch: PushRegistration? { get set }
}
