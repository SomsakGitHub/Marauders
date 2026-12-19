//
//  PushEvents.swift
//  Marauders
//

import Foundation
import Observation

/// The inbox between the app delegate and the main screen. iOS tells the delegate about two things the main screen acts
/// on: this phone's device token, and a tap on a follow notice. The delegate drops each here, and the main screen takes
/// it when the app and the screen are ready for it, which may be later than it arrived: a tap that launched the app is
/// parked while the splash and the location gate are still up.
///
/// There is one for the app (`shared`), which the delegate and the container both reach; a test makes its own.
@MainActor
@Observable
final class PushEvents {
    static let shared = PushEvents()

    /// The newest device token iOS handed over, as lowercase hexadecimal text; nil until one arrives. It is the address of
    /// someone's notifications: it goes to the Worker in a request body, and it is kept in memory here. The phone's stored
    /// registration (`PushRegistrar`) holds it as well, and no log line does.
    private(set) var deviceToken: String?

    /// How many times iOS has handed over a token. A token that is handed over again, the same one, is another delivery:
    /// iOS hands it back every time the app asks for it, which the registration rules do at each foreground, and that is
    /// how a put that failed is tried again. Observation does not report a value that is set to what it already was, so
    /// the main screen watches this count and not the token.
    private(set) var deviceTokenDeliveries = 0

    /// The handle in a tapped follow notice that no one has opened yet, in the form the Worker stores it (`@`, lowercase).
    private(set) var tappedHandle: String?

    init() {}

    /// Keeps `deviceToken`. A token with no characters is ignored: iOS hands one over only when something is wrong, and the
    /// Worker would refuse it.
    func receive(deviceToken: String) {
        guard !deviceToken.isEmpty else { return }
        self.deviceToken = deviceToken
        deviceTokenDeliveries += 1
    }

    /// Parks a tapped notice's handle until the main screen takes it. A newer tap replaces an older one that was never
    /// taken. The caller passes only a handle `PushTapPayload.handle(from:)` accepted: nothing here checks it, because a
    /// notice's payload comes from outside the app and is read there, once.
    func park(tappedHandle: String) {
        self.tappedHandle = tappedHandle
    }

    /// Hands over the parked handle and forgets it, so a tap opens one profile once. Nil when no tap is waiting.
    func takeTappedHandle() -> String? {
        let handle = tappedHandle
        tappedHandle = nil
        return handle
    }
}
