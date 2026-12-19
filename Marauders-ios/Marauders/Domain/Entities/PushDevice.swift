//
//  PushDevice.swift
//  Marauders
//

import Foundation

/// Which of Apple's two push services issued a device token: a build run from Xcode, or on a simulator, gets `sandbox`
/// tokens and a build from TestFlight or the App Store gets `production` ones, and a token only works with the service
/// that issued it. The raw values are the words the Worker's push-device route takes.
nonisolated enum PushEnvironment: String, Sendable, Equatable {
    case sandbox
    case production
}

/// What registering or removing this iPhone on the Worker throws, read from the Worker's statuses as the other clients'
/// errors are. No screen shows it: its text goes to the log, so it is plain English and holds nothing that was sent, a
/// device token above all.
enum PushDeviceError: LocalizedError, Equatable {
    /// 401, or no session to send with: in that case nothing is sent at all.
    case signInRequired
    /// 429: too many calls from this account within the minute.
    case rateLimited
    /// Any other answer of the Worker, with its status.
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .signInRequired:
            return "Sign in required"
        case .rateLimited:
            return "Too many requests, try again shortly"
        case .serverError(let code):
            return "Server responded with status \(code)"
        }
    }
}

extension PushEnvironment {
    /// The service this build's tokens come from: a simulator, or a build with a provisioning profile embedded (what a
    /// build run from Xcode has), is `sandbox`; a build without either, from TestFlight or the App Store, is
    /// `production`. The caller reads the two facts from the running app, so this stays a rule that needs no bundle.
    nonisolated static func forBuild(isSimulator: Bool, hasEmbeddedProvisioningProfile: Bool) -> PushEnvironment {
        isSimulator || hasEmbeddedProvisioningProfile ? .sandbox : .production
    }
}

/// Whether the viewer has let Marauders show notifications, as iOS reports it now. It can change at any time: the
/// viewer can switch notifications off in Settings after saying yes.
nonisolated enum PushPermission: Equatable, Sendable {
    /// The viewer has not been asked yet.
    case notDetermined
    /// The viewer said no, in the system's question or later in Settings. The app asks only once, so this is final.
    case denied
    /// The viewer said yes.
    case allowed
}

/// What the Worker last accepted for this iPhone: the push token, and the account it was put under. The app keeps it
/// between launches so that a sign-out can take that token back off the Worker. The same pair, kept in memory only, is
/// what this launch has put (`PushDeviceSystem.registrationPutThisLaunch`), and that is what decides whether a token that
/// iOS hands over is put: it is, unless this launch has put exactly that token for that account.
nonisolated struct PushRegistration: Equatable, Sendable {
    let token: String
    /// A stable key of the account that was signed in when the Worker accepted the token.
    let accountKey: String
}

/// A device token as the Worker takes it. It is the address of someone's notifications, so it goes to the Worker in a
/// request body and is written nowhere else.
nonisolated enum PushDeviceToken {
    /// The token's bytes as lowercase hexadecimal text, the form the Worker validates. iOS fixes no length for a token,
    /// so nothing here assumes one.
    static func hex(from data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    /// `text` with every copy of `token` replaced, for a reason that goes to the log: whatever an error says, the
    /// reason that is handed on never holds the token.
    static func redacting(_ token: String, in text: String) -> String {
        guard !token.isEmpty else { return text }
        return text.replacingOccurrences(of: token, with: "[token]")
    }
}

/// What a tapped notification may ask the app to open. The payload comes from outside the app, so nothing in it is
/// trusted: a handle is read only when it has exactly the shape a handle has.
nonisolated enum PushTapPayload {
    /// The handle in a follow notification, in the form the Worker stores it (`@`, lowercase), or nil when the payload
    /// has none or it is not a handle: a value that is not a string, a name that is empty or has more than 63
    /// characters, or any character outside `a-z 0-9 . _` (a line break and a NUL included). Nil opens nothing.
    ///
    /// The shape is checked one character at a time, on the text `UserHandle.normalized` makes of it: that trims blanks
    /// but not line breaks, and a regular expression's `$` would let a final newline through.
    static func handle(from userInfo: [AnyHashable: Any]) -> String? {
        guard let sent = userInfo["handle"] as? String else { return nil }
        let handle = UserHandle.normalized(sent)
        let scalars = handle.unicodeScalars
        guard scalars.first == "@" else { return nil }
        let name = scalars.dropFirst()
        guard (1...63).contains(name.count), name.allSatisfy(isHandleScalar) else { return nil }
        return handle
    }

    private static func isHandleScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a"..."z", "0"..."9", ".", "_":
            return true
        default:
            return false
        }
    }
}
