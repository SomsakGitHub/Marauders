//
//  PushRegistrar.swift
//  Marauders
//

import CryptoKit
import Foundation
import UIKit
import UserNotifications

// MARK: - The seam over UserNotifications

/// The system's notification center as the registrar uses it: what the viewer has allowed, and the question that asks
/// them. A seam so the registrar's tests never reach iOS (`UserNotifications` shows a dialog and needs a host app).
nonisolated protocol NotificationCenterProviding: Sendable {
    /// What the viewer has let the app do, read now: it can change in Settings while the app is closed.
    func permission() async -> PushPermission

    /// Shows the system's question and returns whether the viewer said yes. A viewer who was asked before gets their old
    /// answer without a question. It never throws: a refusal and an error both answer false.
    func requestAuthorization() async -> Bool
}

/// `UNUserNotificationCenter` behind `NotificationCenterProviding`.
///
/// It stores nothing: the center is taken inside each call and never kept, so making one calls nothing of iOS.
nonisolated struct SystemNotificationCenter: NotificationCenterProviding {
    /// What the system's question asks for: banners and sounds, and nothing else (no badge, no quiet or critical alerts).
    static let authorizationOptions: UNAuthorizationOptions = [.alert, .sound]

    func permission() async -> PushPermission {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        return Self.permission(for: settings.authorizationStatus)
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await UNUserNotificationCenter.current().requestAuthorization(
                options: Self.authorizationOptions)
        } catch {
            return false
        }
    }

    /// `provisional` (quiet delivery) and `ephemeral` (an App Clip) let the app notify, so they are `allowed`.
    ///
    /// A status iOS adds later is `allowed` too, on purpose. The registration rules act on the answer: `notDetermined`
    /// shows the system's question, and `denied` takes the phone's token off the Worker. A status nobody has seen yet
    /// must do neither, and `allowed` does the least harm: the app asks iOS for its token at each foreground and keeps it
    /// on the Worker. If the new status does forbid notifications, the phone simply shows nothing, and the viewer is
    /// neither asked again nor unregistered.
    static func permission(for status: UNAuthorizationStatus) -> PushPermission {
        switch status {
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        case .authorized, .provisional, .ephemeral:
            return .allowed
        @unknown default:
            return .allowed
        }
    }
}

// MARK: - The registrar

/// This iPhone's side of push notifications, on `UserNotifications`, `UIApplication` and the phone's defaults: what the
/// viewer allowed, the question asked of them, the request to iOS for a device token, and what the Worker last accepted
/// for this phone. The rules about when each is used are `RegisterPushDeviceUseCase` and
/// `UnregisterPushDeviceOnSignOutUseCase`.
///
/// Nothing in `init` calls iOS: it only keeps what it is given. iOS is reached when the rules ask the registrar a
/// question, never when one is made. The tests give it a fake center and a counter in place of the two system calls.
///
/// The registration is two keys in the defaults, the token and the account it was put under. It reads as present only
/// when both are non-empty text, so a pair that was cut short, an empty value and a value that is not text all read as
/// nothing. The account is held as a hash (`accountKey(forUserID:)`): Apple's user id is written nowhere.
///
/// What this launch has put (`registrationPutThisLaunch`) is not in the defaults: it lives in the registrar's memory, so
/// a new launch finds the stored registration and puts the token once all the same.
final class PushRegistrar: PushDeviceSystem {
    private enum Key {
        static let token = "push.registration.token"
        static let account = "push.registration.account"
    }

    let environment: PushEnvironment
    private let center: NotificationCenterProviding
    private let requestToken: @MainActor () -> Void
    private let defaults: UserDefaults

    /// - Parameters:
    ///   - center: What answers for the viewer's permission and shows the question.
    ///   - requestToken: Asks iOS for this phone's device token; iOS hands it back through the app delegate.
    ///   - defaults: Where the registration is kept between launches.
    ///   - environment: Which of Apple's push services this build's tokens come from.
    init(
        center: NotificationCenterProviding = SystemNotificationCenter(),
        requestToken: @escaping @MainActor () -> Void = { UIApplication.shared.registerForRemoteNotifications() },
        defaults: UserDefaults = .standard,
        environment: PushEnvironment = PushRegistrar.thisBuildsEnvironment()
    ) {
        self.center = center
        self.requestToken = requestToken
        self.defaults = defaults
        self.environment = environment
    }

    func permission() async -> PushPermission {
        await center.permission()
    }

    func requestPermission() async -> Bool {
        await center.requestAuthorization()
    }

    func requestDeviceToken() {
        requestToken()
    }

    var registration: PushRegistration? {
        get {
            // `object(forKey:)`, not `string(forKey:)`: that one reads a number as its digits (5 as "5").
            guard let token = defaults.object(forKey: Key.token) as? String, !token.isEmpty,
                let account = defaults.object(forKey: Key.account) as? String, !account.isEmpty
            else { return nil }
            return PushRegistration(token: token, accountKey: account)
        }
        set {
            if let newValue {
                defaults.set(newValue.token, forKey: Key.token)
                defaults.set(newValue.accountKey, forKey: Key.account)
            } else {
                defaults.removeObject(forKey: Key.token)
                defaults.removeObject(forKey: Key.account)
            }
        }
    }

    /// What this launch has put on the Worker successfully, in memory and nowhere else: a new launch makes a new registrar,
    /// which starts with nothing here whatever the defaults hold. The registration rules, the sign-out removal and the
    /// ended session all reach it through the one registrar the composition root gives them.
    var registrationPutThisLaunch: PushRegistration?

    /// The service this build's tokens come from: a simulator, or a build with a provisioning profile embedded (what a
    /// build run from Xcode has), is `sandbox`; a build from TestFlight or the App Store has neither and is `production`.
    nonisolated static func thisBuildsEnvironment() -> PushEnvironment {
        #if targetEnvironment(simulator)
            let isSimulator = true
        #else
            let isSimulator = false
        #endif
        let hasEmbeddedProvisioningProfile = Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil
        return PushEnvironment.forBuild(
            isSimulator: isSimulator, hasEmbeddedProvisioningProfile: hasEmbeddedProvisioningProfile)
    }

    /// A stable key of an account that hides its Apple user id: the SHA-256 of the id's UTF-8 bytes, as 64 lowercase
    /// hexadecimal characters. It is what `PushRegistration.accountKey` holds, so the id itself is never written to the
    /// defaults.
    nonisolated static func accountKey(forUserID userID: String) -> String {
        PushDeviceToken.hex(from: Data(SHA256.hash(data: Data(userID.utf8))))
    }
}
