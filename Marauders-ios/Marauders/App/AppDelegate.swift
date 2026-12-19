//
//  AppDelegate.swift
//  Marauders
//

import UIKit
import UserNotifications

/// What iOS tells the app about notifications, handed on to the inbox the main screen reads (`PushEvents`): the device
/// token iOS gives this phone, and a tap on a follow notice. It decides nothing. The main screen asks the questions, and
/// `RegisterPushDeviceUseCase` says when a token goes to the Worker; `ContentView` opens the profile once the app and the
/// screen are ready for it. SwiftUI makes the delegate (`@UIApplicationDelegateAdaptor` in `MaraudersApp`) with the plain
/// `init()`, which has it fill the app's one inbox.
///
/// A notice's payload comes from outside the app. The handle in it is read by `PushTapPayload.handle(from:)` and by
/// nothing else, because the inbox keeps whatever string it is given: only a handle that has exactly the shape of one is
/// ever parked, whether the tap is a real one or the launch argument a UI test taps with.
///
/// The log is a screen anyone can export, so nothing here writes a token or a handle to it.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    /// How a notice that arrives while the app is open is shown: as a banner and as a line in the notification list,
    /// without a sound. The viewer is looking at the app, so the notice is shown but does not make a noise.
    nonisolated static let foregroundPresentation: UNNotificationPresentationOptions = [.banner, .list]

    /// The inbox this delegate fills: the app's own, unless a test hands it another.
    let events: PushEvents
    /// Whether this run is a UI test, in which no part of iOS's notification system is used.
    private let isUITesting: Bool
    /// The handle a UI test taps with (`UITEST_PUSH_TAP=` in the launch arguments), unchecked until it is read.
    private let uiTestTapHandle: String?

    init(
        events: PushEvents = .shared, isUITesting: Bool = AppRuntimeConfiguration.isUITesting,
        uiTestTapHandle: String? = AppRuntimeConfiguration.uiTestPushTapHandle
    ) {
        self.events = events
        self.isUITesting = isUITesting
        self.uiTestTapHandle = uiTestTapHandle
        super.init()
    }

    /// The initializer SwiftUI needs to make the app's delegate: the app's inbox and the launch arguments of this run.
    override convenience init() {
        self.init(events: .shared)
    }

    // MARK: - Launch

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        // A build without the pass starts nothing (`MaraudersApp`, docs/ci-cd.md), this included.
        guard ClientKey.appMayRun() else { return true }
        if isUITesting {
            // A UI test cannot be sent a notice, so a launch argument stands in for the tap. It is read the way a real
            // notice's handle is. The system's notification center is never touched here: nothing of iOS's
            // notification system is used in a UI test.
            if let uiTestTapHandle, let handle = PushTapPayload.handle(from: ["handle": uiTestTapHandle]) {
                events.park(tappedHandle: handle)
            }
            return true
        }
        // The delegate must be set before the launch ends: then a tap that launched the app is delivered to
        // `userNotificationCenter(_:didReceive:)` as well, and not only a tap while the app is running.
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    // MARK: - The device token

    /// iOS hands over the token each time the app asks for it (the main screen does at every foreground), the same token
    /// again included. Every call goes to the inbox, and none is dropped for being a repeat: each one counts as a
    /// delivery, which is how a put that failed is tried again. A token with no bytes is ignored there.
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        events.receive(deviceToken: PushDeviceToken.hex(from: deviceToken))
    }

    /// iOS could not give this phone a token: no network, or the build has no push capability. The viewer can do nothing
    /// about it and the next foreground asks again, so it is only logged. The error's own text is left out, since it is
    /// not under this app's control and the log is exportable.
    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
        AppLog.warning("push", "iOS could not register this phone")
    }

    // MARK: - Notices

    // UserNotifications may call the two methods below on any thread, and hands each one a completion handler to call when
    // the method is done. Called from Objective-C, an `async` method runs in a task the compiler starts: the task goes to
    // the actor the method belongs to, runs the body there, and calls the completion handler there. These two belong to
    // the main actor, so the handler is called on the main thread whichever thread UserNotifications used. That matters:
    // when a tap has launched the app, UIKit's handler touches `UIApplication` and asserts the main thread, and a
    // `nonisolated` method called it from a thread of the concurrency pool and crashed the app (ADR-025, "Decisions made
    // while building"). Of a tapped notice only the payload's handle is read, checked by `PushTapPayload`, and only the
    // checked `String` goes to the inbox.

    /// A notice that arrives while the app is open: shown as a banner and in the list, with no sound.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        Self.foregroundPresentation
    }

    /// The viewer tapped a notice, with the app closed, in the background or open.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        receiveTap(userInfo: response.notification.request.content.userInfo)
    }

    /// The payload of a tapped notice: parks the handle in it for the main screen when, and only when, it is one
    /// (`PushTapPayload.handle(from:)`). A payload with no valid handle opens nothing and leaves one line in the log that
    /// holds no part of it, so a tap that was refused can be told from a delegate that was never set.
    func receiveTap(userInfo: [AnyHashable: Any]) {
        guard let handle = PushTapPayload.handle(from: userInfo) else {
            AppLog.debug("push", "a tapped notice held no valid handle")
            return
        }
        events.park(tappedHandle: handle)
    }
}
