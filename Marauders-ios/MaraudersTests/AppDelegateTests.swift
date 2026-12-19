//
//  AppDelegateTests.swift
//  MaraudersTests
//

import Foundation
import Testing
import UIKit
import UserNotifications

@testable import Marauders

/// The entitlements file is read where it lies in the repository, through this file's own path: the tests run where the
/// sources are, which is a simulator and not an iPhone (the same rule as `LocalizationCatalogTests`).
private let sourcesAreReadable: Bool = {
    #if targetEnvironment(simulator)
        return true
    #else
        return false
    #endif
}()

/// What the app delegate hands the inbox the main screen reads (`PushEvents`): the device token iOS gives this phone, and
/// the handle in a tapped follow notice (Review Focus 3 and 4).
///
/// Each test has a delegate and an inbox of its own. The app's shared inbox belongs to the app these tests run in, which
/// is signed in as the dev user: a token left there would be put on the real Worker. And nothing here calls the
/// notification center of iOS: no question, no token request and no delegate is set. The one thing read is the center's
/// delegate, to see that a delegate that has to leave it alone did, and that the app's own is in place. (The center is
/// also handed to the delegate's two notice methods, as iOS hands it, and is not called.)
///
/// Serialized because the app's log is shared by every test and a test here counts the lines a refused tap leaves in it.
@Suite(.serialized)
@MainActor
struct AppDelegateTests {
    /// A delegate and the inbox it fills. The delegate is the test's own and nothing here has it launch outside UI
    /// testing: that would put it in the notification center in place of the delegate of the app that hosts the tests.
    private func makeDelegate(
        isUITesting: Bool = false, uiTestTapHandle: String? = nil
    ) -> (delegate: AppDelegate, events: PushEvents) {
        let events = PushEvents()
        return (AppDelegate(events: events, isUITesting: isUITesting, uiTestTapHandle: uiTestTapHandle), events)
    }

    /// iOS handing `token` to the delegate.
    private func deliver(_ token: Data, to delegate: AppDelegate) {
        delegate.application(UIApplication.shared, didRegisterForRemoteNotificationsWithDeviceToken: token)
    }

    /// The app finishing its launch with `delegate` as its delegate. Only for a delegate that is under UI testing.
    private func launch(_ delegate: AppDelegate) -> Bool {
        delegate.application(UIApplication.shared, didFinishLaunchingWithOptions: nil)
    }

    // MARK: - The device token

    @Test func aTokenFromIOSBecomesLowercaseHexInTheInbox() {
        let (delegate, events) = makeDelegate()

        deliver(Data([0xAB, 0x01]), to: delegate)
        #expect(events.deviceToken == "ab01")

        deliver(Data([0x00, 0xFF, 0x0A]), to: delegate)
        #expect(events.deviceToken == "00ff0a", "a small byte keeps its leading zero, a large one is lowercase")

        // iOS fixes no length for a token: a long one is two characters for every byte.
        let bytes = (0..<100).map { UInt8(truncatingIfNeeded: $0 * 37 + 5) }
        deliver(Data(bytes), to: delegate)
        let expected = bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
        #expect(events.deviceToken?.count == 200)
        #expect(events.deviceToken == expected)
        #expect(events.deviceToken?.allSatisfy { "0123456789abcdef".contains($0) } == true)
    }

    /// iOS hands over a token with no bytes only when something is wrong, and the Worker would refuse it.
    @Test func anEmptyTokenIsIgnored() {
        let (delegate, events) = makeDelegate()

        deliver(Data(), to: delegate)
        #expect(events.deviceToken == nil)
        #expect(events.deviceTokenDeliveries == 0, "an empty token is not a delivery")

        deliver(Data([0xAB, 0x01]), to: delegate)
        deliver(Data(), to: delegate)
        #expect(events.deviceToken == "ab01", "and it does not wipe the token that was kept")
        #expect(events.deviceTokenDeliveries == 1)
    }

    /// Ruling C22: the main screen asks iOS for the token at every foreground and iOS hands the same one back; each
    /// delivery counts, and that count is how a put that failed is tried again. A delegate that dropped a token it had
    /// seen already would end the retry.
    @Test func everyCallbackWithATokenIsADeliveryTheSameTokenAgainIncluded() {
        let (delegate, events) = makeDelegate()

        deliver(Data([0xAB, 0x01]), to: delegate)
        deliver(Data([0xAB, 0x01]), to: delegate)

        #expect(events.deviceTokenDeliveries == 2, "the same token handed over twice is two deliveries")
        #expect(events.deviceToken == "ab01")

        deliver(Data([0x0F, 0x1E]), to: delegate)
        #expect(events.deviceTokenDeliveries == 3)
        #expect(events.deviceToken == "0f1e")
    }

    // MARK: - A tap on a notice

    /// The payload the Worker sends for a follow (`followAlertPayload`), as iOS hands it over: the alert, and the
    /// handle beside it.
    private static let followNotice: [AnyHashable: Any] = [
        "aps": [
            "alert": ["loc-key": "push.follow.body", "loc-args": ["@alice"]] as [String: Any],
            "sound": "default",
            "thread-id": "follows",
        ] as [String: Any],
        "handle": "@alice",
    ]

    @Test func aTapWithAHandleParksIt() {
        let (delegate, events) = makeDelegate()

        delegate.receiveTap(userInfo: Self.followNotice)

        #expect(events.tappedHandle == "@alice")
        #expect(events.takeTappedHandle() == "@alice", "the main screen takes it from there")
    }

    /// What is parked is the handle `PushTapPayload` accepted, in the form the Worker stores it, and not the text that
    /// came in.
    @Test func aTapParksTheHandleInTheFormTheWorkerStoresIt() {
        let (delegate, events) = makeDelegate()

        delegate.receiveTap(userInfo: ["handle": "@Alice"])

        #expect(events.tappedHandle == "@alice")
    }

    /// Review Focus 4: a payload comes from outside the app, and the inbox takes any string, so the delegate is the one
    /// place that checks it. Each of these opens nothing.
    private static let notHandles: [(name: String, userInfo: [AnyHashable: Any])] = [
        ("no handle key", ["aps": ["alert": "x"] as [String: Any]]),
        ("an empty payload", [:]),
        ("a number", ["handle": 42]),
        ("a list", ["handle": ["@alice"]]),
        ("javascript:", ["handle": "javascript:alert(1)"]),
        ("200 characters", ["handle": "@" + String(repeating: "a", count: 199)]),
        ("64 characters", ["handle": "@" + String(repeating: "a", count: 64)]),
        ("no name", ["handle": "@"]),
        ("a line break", ["handle": "@alice\nbob"]),
    ]

    @Test func aTapWithNoHandleOrAHostileOneParksNothing() {
        for (name, userInfo) in Self.notHandles {
            let (delegate, events) = makeDelegate()

            delegate.receiveTap(userInfo: userInfo)

            #expect(events.tappedHandle == nil, "\(name): nothing is parked")
        }
    }

    @Test func aHostileTapDoesNotReplaceAGoodOneThatIsWaiting() {
        let (delegate, events) = makeDelegate()
        delegate.receiveTap(userInfo: Self.followNotice)

        for (name, userInfo) in Self.notHandles {
            delegate.receiveTap(userInfo: userInfo)

            #expect(events.tappedHandle == "@alice", "\(name): the handle that was waiting stays")
        }
    }

    /// A tap that is refused leaves one line, with nothing of the payload in it, so a refused tap can be told from a
    /// delegate that was never set (a by-hand run reads the log). The payloads below are hostile on purpose: each holds a
    /// marker, and no line of the log may.
    @Test func aTapWithNoValidHandleLeavesOneFixedLineAndNothingOfThePayload() async {
        let watch = DelegateLogWatch()
        let marker = "hostile-" + UUID().uuidString.lowercased()
        let barrier = "barrier-" + UUID().uuidString.lowercased()
        let (delegate, events) = makeDelegate()
        let hostile: [[AnyHashable: Any]] = [
            ["handle": "javascript:" + marker],
            ["handle": "@" + marker + "\n"],
            ["handle": 42],
            ["aps": ["alert": marker] as [String: Any]],
            [:],
        ]

        for userInfo in hostile { delegate.receiveTap(userInfo: userInfo) }
        // The log keeps the lines in the order they were written: once the barrier is there, every line above it is.
        AppLog.debug("push", barrier)

        #expect(await watch.contains(.debug, barrier))
        let refusals = watch.lines.filter { $0.level == .debug && $0.message == "a tapped notice held no valid handle" }
        #expect(refusals.count == hostile.count, "each refused tap says so, once")
        #expect(!watch.logMentions(marker), "and says nothing of what the payload held")
        #expect(events.tappedHandle == nil)
    }

    // MARK: - Under UI tests

    /// A UI test cannot be sent a notice, so a launch argument stands in for the tap. Nothing else about notifications
    /// runs: the notification center's delegate is the one the app already has.
    @Test func underUITestingTheStandInTapIsParkedAndNothingElseIsTouched() {
        let before = UNUserNotificationCenter.current().delegate
        let (delegate, events) = makeDelegate(isUITesting: true, uiTestTapHandle: "@traveler")

        let finished = launch(delegate)

        #expect(finished, "the launch goes on")
        #expect(events.tappedHandle == "@traveler")
        #expect(events.deviceToken == nil, "no token is asked of iOS or handed over")
        #expect(events.deviceTokenDeliveries == 0)
        #expect(UNUserNotificationCenter.current().delegate === before, "the notification center was left alone")
        #expect(UNUserNotificationCenter.current().delegate !== delegate, "this delegate was not put there")

        // A stand-in that is not a handle opens nothing, as a real notice's would not.
        let (hostile, hostileEvents) = makeDelegate(isUITesting: true, uiTestTapHandle: "javascript:alert(1)")
        #expect(launch(hostile))
        #expect(hostileEvents.tappedHandle == nil)
        #expect(UNUserNotificationCenter.current().delegate === before)
    }

    /// The stand-in is read the way a real notice's handle is: a value that is not a handle opens nothing.
    @Test func aStandInThatIsNotAHandleParksNothingAndLeavesTheCenterAlone() {
        let before = UNUserNotificationCenter.current().delegate
        let standIns: [String?] = [
            nil, "", "@", "javascript:alert(1)", "@" + String(repeating: "a", count: 199), "@alice\nbob",
        ]

        for standIn in standIns {
            let (delegate, events) = makeDelegate(isUITesting: true, uiTestTapHandle: standIn)

            #expect(launch(delegate), "\(standIn ?? "nil"): the launch goes on")

            #expect(events.tappedHandle == nil, "\(standIn ?? "nil"): nothing is parked")
            #expect(UNUserNotificationCenter.current().delegate === before, "\(standIn ?? "nil"): the center is alone")
        }
    }

    @Test func theStandInIsParkedInTheFormTheWorkerStoresIt() {
        let (delegate, events) = makeDelegate(isUITesting: true, uiTestTapHandle: "@Traveler")

        #expect(launch(delegate))

        #expect(events.tappedHandle == "@traveler")
    }

    // MARK: - A notice that arrives while the app is open

    @Test func foregroundPresentationHasABannerAndNoSound() {
        let options = AppDelegate.foregroundPresentation

        #expect(options.contains(.banner), "the notice shows as a banner")
        #expect(options.contains(.list), "and stays in the notification list")
        #expect(!options.contains(.sound), "while the app is open it makes no sound")
        #expect(!options.contains(.badge))
        #expect(options == [.banner, .list])
    }

    // MARK: - The blocks UserNotifications waits for

    /// The message iOS sends a delegate for a tap on a notice, and the one for a notice that arrives while the app is open:
    /// a message of the Objective-C runtime with a block to call when the delegate is done, sent from a thread of iOS's
    /// own choosing. The tests below send these from a background thread, to the method that implements each.
    /// The two messages carry the notification center and the notice (or the tap on it) as objects; the runtime does not
    /// look at their types.
    ///
    /// The block is `@escaping`, as UserNotifications' own is: the delegate keeps it until its method is done, long after
    /// the message has returned. Without it Swift treats the block as one the callee must not keep and stops the test
    /// when the message returns and the block is still held.
    private typealias TapBlock = @convention(block) () -> Void
    private typealias PresentBlock = @convention(block) (UNNotificationPresentationOptions) -> Void
    private typealias TapMessage =
        @convention(c) (AnyObject, Selector, AnyObject, AnyObject, @escaping TapBlock) -> Void
    private typealias PresentMessage =
        @convention(c) (AnyObject, Selector, AnyObject, AnyObject, @escaping PresentBlock) -> Void

    /// UIKit's own block for a tap touches `UIApplication` and asserts the main thread when the tap launched the app, so
    /// the delegate must call the block on the main thread, whichever thread the message came from. A delegate method that
    /// was `nonisolated` called it from a thread of the concurrency pool, and the app crashed on a tap while it was closed
    /// (ADR-025, "Decisions made while building").
    @Test func theBlockOfATapIsCalledOnTheMainThreadWhicheverThreadSentTheMessage() async throws {
        let (delegate, events) = makeDelegate()
        let response = try #require(StandInResponse(handle: "@alice"))
        let selector = #selector(
            UNUserNotificationCenterDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:))
        let implementation = try #require(
            class_getInstanceMethod(AppDelegate.self, selector).map(method_getImplementation))
        let send = unsafeBitCast(implementation, to: TapMessage.self)
        let center = UnsafeTransfer(UNUserNotificationCenter.current())
        let sent = UnsafeTransfer(response)

        let calledOnTheMainThread = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                send(delegate, selector, center.value, sent.value) {
                    continuation.resume(returning: Thread.isMainThread)
                }
            }
        }

        #expect(calledOnTheMainThread, "the block of a tap is called on the main thread")
        #expect(events.tappedHandle == "@alice", "and only once the tap has been handled")
    }

    /// The same for a notice that arrives while the app is open, whose block carries the way to show it.
    @Test func theBlockOfANoticeThatArrivesWhileTheAppIsOpenIsCalledOnTheMainThreadToo() async throws {
        let (delegate, _) = makeDelegate()
        let notice = try #require(StandInNotice(handle: "@alice"))
        let selector = #selector(
            UNUserNotificationCenterDelegate.userNotificationCenter(_:willPresent:withCompletionHandler:))
        let implementation = try #require(
            class_getInstanceMethod(AppDelegate.self, selector).map(method_getImplementation))
        let send = unsafeBitCast(implementation, to: PresentMessage.self)
        let center = UnsafeTransfer(UNUserNotificationCenter.current())
        let sent = UnsafeTransfer(notice)

        let answer = await withCheckedContinuation {
            (continuation: CheckedContinuation<(onMainThread: Bool, options: UNNotificationPresentationOptions), Never>)
            in
            DispatchQueue.global(qos: .userInitiated).async {
                send(delegate, selector, center.value, sent.value) { options in
                    continuation.resume(returning: (Thread.isMainThread, options))
                }
            }
        }

        #expect(answer.onMainThread, "the block of a notice is called on the main thread")
        #expect(answer.options == AppDelegate.foregroundPresentation, "and carries a banner and a list line, no sound")
    }

    // MARK: - When iOS cannot register this phone

    /// What `didFailToRegisterForRemoteNotificationsWithError` was given: an error whose text is a marker, to see that the
    /// text is not what the log says.
    private struct RegistrationRefused: LocalizedError {
        let text: String
        var errorDescription: String? { text }
    }

    @Test func aFailureToRegisterLogsOneFixedLineAndNeverTheErrorsText() async {
        let watch = DelegateLogWatch()
        let marker = "refused-" + UUID().uuidString.lowercased()
        let (delegate, events) = makeDelegate()

        delegate.application(
            UIApplication.shared, didFailToRegisterForRemoteNotificationsWithError: RegistrationRefused(text: marker))

        #expect(await watch.contains(.warning, "iOS could not register this phone"))
        #expect(!watch.logMentions(marker), "the error's own text never reaches the log")
        #expect(events.deviceToken == nil)
        #expect(events.deviceTokenDeliveries == 0, "a failure is not a delivery")
    }

    /// The log is a screen anyone can export, and a token is the address of someone's notifications: whatever the
    /// delegate is handed, no line it writes holds the token or the handle.
    @Test func nothingTheDelegateDoesPutsATokenOrAHandleInTheLog() async {
        let watch = DelegateLogWatch()
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        let token = bytes.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
        let handle = "@h" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let (delegate, _) = makeDelegate()
        let (standIn, _) = makeDelegate(isUITesting: true, uiTestTapHandle: handle)

        deliver(Data(bytes), to: delegate)
        delegate.receiveTap(userInfo: ["handle": handle])
        _ = launch(standIn)
        // The failure's line is the last one written, and the log keeps them in order: once it is there, the rest is.
        delegate.application(
            UIApplication.shared,
            didFailToRegisterForRemoteNotificationsWithError: RegistrationRefused(text: token + handle))
        #expect(await watch.contains(.warning, "iOS could not register this phone"))

        #expect(!watch.logMentions(token), "the token never reaches the log")
        #expect(!watch.logMentions(handle), "and neither does the handle")
    }

    // MARK: - The app's own delegate

    /// `@UIApplicationDelegateAdaptor` makes the app's delegate with the plain `init()`, and the main screen reads the
    /// app's shared inbox: a delegate that filled another one would hand the token and the tap to nobody. Only the
    /// identity is read, so nothing is put in the app's inbox.
    @Test func theAdaptorsPlainInitFillsTheAppsOwnInbox() {
        #expect(AppDelegate().events === PushEvents.shared)
    }

    /// The hosted unit tests launch the app without `UITEST`, so the delegate the adaptor made set itself as the
    /// notification center's delegate when the launch finished: a tap that launched the app, and a notice that arrives
    /// while the app is open, reach it. Only the center's delegate is read.
    @Test func theNotificationCentersDelegateIsTheAppsOwnDelegate() {
        #expect(UNUserNotificationCenter.current().delegate is AppDelegate)
    }

    // MARK: - The capability

    private static let entitlementsFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // MaraudersTests
        .deletingLastPathComponent()  // Marauders-ios
        .appending(path: "Marauders/Marauders.entitlements")

    /// The only project setting this feature changes: the app may ask Apple for a device token. `development` is what
    /// Xcode signs a Run with, and the App Store's signing swaps in the production service for a build it distributes.
    /// A device build with it needs Push enabled on the App ID.
    @Test(.enabled(if: sourcesAreReadable))
    func theAppAsksForPushOnTheDevelopmentServerAndKeepsSignInWithApple() throws {
        let data = try Data(contentsOf: Self.entitlementsFile)
        let object = try PropertyListSerialization.propertyList(from: data, format: nil)
        let plist = try #require(object as? [String: Any])

        #expect(plist["aps-environment"] as? String == "development")
        #expect(plist["com.apple.developer.applesignin"] as? [String] == ["Default"], "Sign in with Apple stays")
        #expect(Set(plist.keys) == ["aps-environment", "com.apple.developer.applesignin"], "nothing else is added")
    }
}

/// What the app's log gained under `push` since this was made. The log is shared with every other test and keeps only its
/// last 250 entries, so a test asks about the entries that are new, and about what is not there as well as what is.
@MainActor
private struct DelegateLogWatch {
    private let before: Set<AppLogEntry.ID>

    init() {
        before = Set(AppLogStore.shared.entries.map(\.id))
    }

    /// The `push` lines written since this was made.
    var lines: [AppLogEntry] {
        AppLogStore.shared.entries.filter { !before.contains($0.id) && $0.category == "push" }
    }

    /// `AppLog` writes from a task of its own, so an entry shows up a moment after the call that logged it.
    func contains(_ level: AppLogLevel, _ message: String) async -> Bool {
        for _ in 0..<500 {
            if lines.contains(where: { $0.level == level && $0.message == message }) { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Whether any entry of the whole log, old or new and of any category, holds `text`.
    func logMentions(_ text: String) -> Bool {
        AppLogStore.shared.entries.contains { $0.message.contains(text) }
    }
}

/// A value handed to another thread by a test that knows it is used by that thread alone while the test waits.
private struct UnsafeTransfer<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

/// A reader over an archive that holds nothing, which is what a notification's `init(coder:)` is given below.
private func emptyArchiveReader() -> NSKeyedUnarchiver? {
    guard let data = try? NSKeyedArchiver.archivedData(withRootObject: "", requiringSecureCoding: false),
        let reader = try? NSKeyedUnarchiver(forReadingFrom: data)
    else { return nil }
    reader.requiresSecureCoding = false
    return reader
}

/// A `UNNotification` for a test. iOS makes the real ones and gives no way to make another, so this one answers `request`
/// with a request of the test's own that carries `handle` the way the Worker's payload does. It uses public API only: a
/// subclass, and the archive reader above.
private final class StandInNotice: UNNotification {
    private let standInRequest: UNNotificationRequest

    init?(handle: String) {
        let content = UNMutableNotificationContent()
        content.userInfo = ["handle": handle]
        standInRequest = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        guard let reader = emptyArchiveReader() else { return nil }
        super.init(coder: reader)
    }

    required init?(coder: NSCoder) { return nil }

    override var request: UNNotificationRequest { standInRequest }
}

/// A `UNNotificationResponse` for a test: the tap on a `StandInNotice`.
private final class StandInResponse: UNNotificationResponse {
    private let standInNotice: StandInNotice

    init?(handle: String) {
        guard let notice = StandInNotice(handle: handle), let reader = emptyArchiveReader() else { return nil }
        standInNotice = notice
        super.init(coder: reader)
    }

    required init?(coder: NSCoder) { return nil }

    override var notification: UNNotification { standInNotice }
}
