//
//  PushEventsTests.swift
//  MaraudersTests
//

import Foundation
import Observation
import Synchronization
import Testing

@testable import Marauders

/// The inbox between the app delegate and the main screen: the phone's device token, and the tap that is waiting to open a
/// profile (Review Focus 4). Each test has an inbox of its own, so none touches the one the app shares.
@MainActor
struct PushEventsTests {
    // MARK: - The device token

    @Test func aTokenIsKept() {
        let events = PushEvents()
        #expect(events.deviceToken == nil, "nothing has been handed over yet")

        events.receive(deviceToken: "ab12cd34")
        #expect(events.deviceToken == "ab12cd34")

        events.receive(deviceToken: "0f1e2d3c")
        #expect(events.deviceToken == "0f1e2d3c", "a newer token replaces the one before")
    }

    /// iOS hands over a token with no bytes only when something is wrong; the Worker would refuse it, so it is not kept.
    @Test func anEmptyTokenIsIgnored() {
        let events = PushEvents()

        events.receive(deviceToken: "")
        #expect(events.deviceToken == nil)
        #expect(events.deviceTokenDeliveries == 0, "an empty token is not a delivery")

        events.receive(deviceToken: "ab12cd34")
        events.receive(deviceToken: "")
        #expect(events.deviceToken == "ab12cd34", "and it does not wipe the token that was kept")
        #expect(events.deviceTokenDeliveries == 1)
    }

    /// The same token comes back at every foreground: the app asks iOS for it each time. Observation does not tell a
    /// value that is set again from one that never changed, so the main screen watches this count to try again a put
    /// that failed.
    @Test func aTokenHandedOverAgainIsAnotherDelivery() {
        let events = PushEvents()
        #expect(events.deviceTokenDeliveries == 0)

        events.receive(deviceToken: "ab12cd34")
        events.receive(deviceToken: "ab12cd34")
        events.receive(deviceToken: "0f1e2d3c")

        #expect(events.deviceTokenDeliveries == 3)
        #expect(events.deviceToken == "0f1e2d3c")
    }

    /// The main screen's task is keyed on the count, so the screen must be told when it changes, for the same token too.
    @Test func aTokenHandedOverAgainIsReportedToWhoeverWatchesTheCount() {
        let events = PushEvents()
        events.receive(deviceToken: "ab12cd34")
        let told = Mutex(0)
        withObservationTracking {
            _ = events.deviceTokenDeliveries
        } onChange: {
            told.withLock { $0 += 1 }
        }

        events.receive(deviceToken: "ab12cd34")

        #expect(told.withLock { $0 } == 1)
    }

    // MARK: - The tap

    @Test func aTapIsTakenOnce() {
        let events = PushEvents()
        #expect(events.tappedHandle == nil)
        #expect(events.takeTappedHandle() == nil, "nothing was tapped, so nothing is taken")

        events.park(tappedHandle: "@alice")
        #expect(events.tappedHandle == "@alice")

        #expect(events.takeTappedHandle() == "@alice")
        #expect(events.takeTappedHandle() == nil, "taken once: the profile is not opened twice")
        #expect(events.tappedHandle == nil)
    }

    @Test func aNewerTapReplacesAnOlderOne() {
        let events = PushEvents()

        events.park(tappedHandle: "@alice")
        events.park(tappedHandle: "@bob")

        #expect(events.tappedHandle == "@bob")
        #expect(events.takeTappedHandle() == "@bob")
        #expect(events.takeTappedHandle() == nil, "the older tap is gone, not queued behind the newer one")
    }

    /// A tap that launched the app is parked before there is a main screen to look. It stays until someone takes it, and
    /// reading it does not take it.
    @Test func aTapParkedBeforeAnyoneLooksIsStillThere() {
        let events = PushEvents()
        events.park(tappedHandle: "@alice")

        #expect(events.tappedHandle == "@alice")
        #expect(events.tappedHandle == "@alice", "looking is not taking")
        #expect(events.takeTappedHandle() == "@alice")
    }

    /// The token and the tap are two separate things in one inbox.
    @Test func theTokenAndTheTapDoNotTouchEachOther() {
        let events = PushEvents()
        events.receive(deviceToken: "ab12cd34")
        events.park(tappedHandle: "@alice")

        #expect(events.takeTappedHandle() == "@alice")
        #expect(events.deviceToken == "ab12cd34", "taking the tap leaves the token")

        events.receive(deviceToken: "0f1e2d3c")
        #expect(events.tappedHandle == nil)
    }

    // MARK: - The shared inbox

    /// The app delegate and the container both reach the app's one inbox through `shared`; a test's own is never it.
    @Test func theAppSharesOneInboxAndATestsOwnIsNotIt() {
        let first = PushEvents.shared
        let second = PushEvents.shared
        #expect(first === second)
        #expect(PushEvents() !== PushEvents.shared)
    }

    // MARK: - The UI tests' stand-in for a tap

    /// A real notice cannot be delivered to a UI test, so a launch argument stands in for the tap. The text after the
    /// prefix is handed on as it is: the delegate checks it the way it checks a real notice's.
    @Test func theLaunchArgumentGivesTheTextAfterItsPrefix() {
        let arguments = ["UITEST", "UITEST_PUSH_TAP=@traveler", "UITEST_FAR_FRIEND"]

        #expect(AppRuntimeConfiguration.pushTapHandle(in: arguments, isUITesting: true) == "@traveler")
        #expect(
            AppRuntimeConfiguration.pushTapHandle(in: ["UITEST_PUSH_TAP=javascript:alert(1)"], isUITesting: true)
                == "javascript:alert(1)",
            "nothing is checked here")
        #expect(AppRuntimeConfiguration.pushTapHandle(in: ["UITEST_PUSH_TAP="], isUITesting: true) == "")
    }

    @Test func withoutTheArgumentThereIsNoStandInTap() {
        let notTheArgument: [[String]] = [[], ["UITEST"], ["UITEST_PUSH_TAP"], ["UITEST", "x-UITEST_PUSH_TAP=@a"]]

        for arguments in notTheArgument {
            #expect(AppRuntimeConfiguration.pushTapHandle(in: arguments, isUITesting: true) == nil, "\(arguments)")
        }
    }

    @Test func outsideUITestsTheArgumentIsIgnored() {
        #expect(AppRuntimeConfiguration.pushTapHandle(in: ["UITEST_PUSH_TAP=@traveler"], isUITesting: false) == nil)
        // This run is a unit test, whatever the app's own arguments say.
        #expect(AppRuntimeConfiguration.uiTestPushTapHandle == nil)
    }
}
