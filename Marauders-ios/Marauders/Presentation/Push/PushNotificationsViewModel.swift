//
//  PushNotificationsViewModel.swift
//  Marauders
//

import Foundation
import Observation

/// What the main screen does with notifications: asks the viewer once, puts this phone's device token on the Worker, takes
/// it back when the viewer denies notifications, and hands over the tap that opens a profile. The rules are
/// `RegisterPushDeviceUseCase`'s; this decides nothing about them. It reads the inbox the app delegate fills
/// (`PushEvents`), calls the use case when `ContentView` says the screen is ready or a token has arrived, and logs the
/// outcome under `push`. No line holds a token or a handle, and a reason is the use case's own text, with the token
/// already scrubbed out of it.
///
/// Under UI tests nothing runs: the system's question would block them, so no permission is read or asked, no token is
/// requested and nothing reaches the Worker. The tap still gets through, since a launch argument stands in for it.
@MainActor
@Observable
final class PushNotificationsViewModel {
    @ObservationIgnored private let events: PushEvents
    @ObservationIgnored private let register: RegisterPushDeviceUseCase
    @ObservationIgnored private let isUITesting: Bool
    /// Whether a call of `mainScreenIsReady()` is still running.
    @ObservationIgnored private var isGettingReady = false

    init(
        events: PushEvents, register: RegisterPushDeviceUseCase,
        isUITesting: Bool = AppRuntimeConfiguration.isUITesting
    ) {
        self.events = events
        self.register = register
        self.isUITesting = isUITesting
    }

    /// The newest device token the delegate handed over.
    var deviceToken: String? { events.deviceToken }

    /// How many times the delegate has handed a token over, the same one again included (`PushEvents`).
    var deviceTokenDeliveries: Int { events.deviceTokenDeliveries }

    /// The handle of a tapped notice that has not been opened yet.
    var tappedHandle: String? { events.tappedHandle }

    /// The main screen is up: someone is signed in, the app is active, and nothing is in front of the question
    /// (`PushMainScreenState.mayAsk`). Asks the viewer if they were never asked, asks iOS for the token again while they
    /// allow notifications, and takes the stored token back once they deny them.
    ///
    /// One call at a time. The system's question sends the app inactive and back, which starts the view's task again while
    /// the first call may still be waiting for the answer; a call that arrives while another is running returns at once,
    /// so the question is never put twice.
    func mainScreenIsReady() async {
        guard !isUITesting, !isGettingReady else { return }
        isGettingReady = true
        defer { isGettingReady = false }
        let outcome = await register.refreshPermission()
        Self.log(outcome)
    }

    /// iOS handed over a token, or someone signed in with one in the inbox: puts it on the Worker unless this launch
    /// already put it for this account. Not one call at a time: two puts of one token do no harm, and a newer token must
    /// not wait behind an older one.
    ///
    /// A put that the task's cancellation ended is not a failure and is not logged as one: the view's task starts again
    /// whenever a fact it is keyed on changes, nothing was remembered, and the next delivery puts the token again.
    func deviceTokenArrived() async {
        guard !isUITesting, let token = events.deviceToken else { return }
        let outcome = await register.register(deviceToken: token)
        if case .failed = outcome, Task.isCancelled { return }
        Self.log(outcome)
    }

    /// Hands over the tapped notice's handle, once. Nil when no tap is waiting.
    func takeTappedHandle() -> String? {
        events.takeTappedHandle()
    }

    // MARK: - The log

    private static func log(_ outcome: RegisterPushDeviceUseCase.PermissionOutcome) {
        switch outcome {
        case .asked(let allowed):
            AppLog.info("push", allowed ? "permission asked, allowed" : "permission asked, not allowed")
        case .tokenRequested:
            AppLog.debug("push", "token requested from iOS")
        case .removedStoredToken:
            AppLog.info("push", "notifications are denied, the stored token was taken off the Worker")
        case .couldNotRemoveStoredToken(let reason):
            AppLog.warning("push", "stored token not removed: \(reason)")
        case .nothingToDo:
            break
        }
    }

    private static func log(_ outcome: RegisterPushDeviceUseCase.RegistrationOutcome) {
        switch outcome {
        case .registered:
            AppLog.info("push", "token registered")
        case .alreadyRegistered:
            AppLog.debug("push", "token already registered")
        case .notSignedIn:
            AppLog.info("push", "token not registered: nobody is signed in")
        case .failed(let reason):
            AppLog.warning("push", "registration failed: \(reason)")
        }
    }
}

/// What `ContentView` knows that decides whether the viewer may be asked about notifications and whether a tapped profile
/// may open. It is a value, so the two rules are tested and the view only fills it in, and it is what the view's tasks are
/// keyed on: a task starts again whenever any fact changes, and the rule is checked inside it.
///
/// The system's question is shown once and "Don't Allow" is final, so it waits until it can be seen and answered: the
/// viewer is signed in (a question before that would be spent on a phone nobody can notify), the app is active, the splash
/// is gone, and neither the sign-in sheet nor the delete-account sheet is up.
struct PushMainScreenState: Equatable {
    /// Someone is signed in.
    let isSignedIn: Bool
    /// The scene is active: not inactive (a dialog, the app switcher) and not in the background.
    let isActive: Bool
    let isSplashShowing: Bool
    let showingSignIn: Bool
    let showingDeleteAccount: Bool

    /// The viewer may be asked about notifications, and their token may be asked of iOS.
    var mayAsk: Bool { isSignedIn && screenIsClear }

    /// A tapped notice may open its profile. A tap needs no session, since a public profile is public; it waits for the
    /// app, the splash and the two sheets, so it opens where it can be seen.
    var mayOpenTappedProfile: Bool { screenIsClear }

    /// The app is active and nothing covers the main screen.
    private var screenIsClear: Bool {
        isActive && !isSplashShowing && !showingSignIn && !showingDeleteAccount
    }
}
