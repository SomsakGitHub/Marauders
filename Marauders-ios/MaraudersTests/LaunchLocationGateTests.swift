//
//  LaunchLocationGateTests.swift
//  MaraudersTests
//

import CoreLocation
import Foundation
import Testing

@testable import Marauders

/// What `gate.position()` returned, for a test that reads it after the gate has decided.
@MainActor
private final class PositionBox {
    private(set) var finished = false
    private(set) var value: ViewerPosition?

    func finish(with value: ViewerPosition?) {
        self.value = value
        finished = true
    }
}

/// The gate's timer, run by hand: each `sleep` call waits until the test fires it, or until its task is cancelled (which
/// ends it with an error, as a real sleep does), so no test depends on how long anything takes. One that is never fired
/// stays suspended, which costs nothing.
@MainActor
private final class ManualSleep {
    private(set) var durations: [Duration] = []
    private var pending: [Int: CheckedContinuation<Void, Error>] = [:]

    func sleep(_ duration: Duration) async throws {
        let index = durations.count
        durations.append(duration)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    pending[index] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.pending.removeValue(forKey: index)?.resume(throwing: CancellationError()) }
        }
    }

    /// Ends the `index`th sleep as if its time had passed. One that was cancelled, or that was fired already, is gone.
    func fire(_ index: Int) {
        pending.removeValue(forKey: index)?.resume()
    }
}

/// Waits, for up to five seconds of real time and without sleeping, for work that a task of the gate's does.
@MainActor
private func waitUntil(_ condition: () -> Bool) async {
    let deadline = ContinuousClock.now.advanced(by: .seconds(5))
    while !condition(), ContinuousClock.now < deadline {
        await Task.yield()
    }
}

@MainActor
struct LaunchLocationGateTests {
    private static let bangkok = CLLocation(latitude: 13.756331, longitude: 100.501762)
    private static let roundedBangkok = ViewerPosition(latitude: 13.76, longitude: 100.5)

    /// The gate's timer is a `ManualSleep` that nothing fires, so no test meets it by accident; the timer tests pass
    /// their own and fire it.
    private func makeGate(
        _ status: CLAuthorizationStatus, sleep: ManualSleep = ManualSleep()
    ) -> (LaunchLocationGate, FakeLocationManager) {
        let manager = FakeLocationManager(authorizationStatus: status)
        let gate = LaunchLocationGate(manager: manager, useUITestState: false, sleep: { try await sleep.sleep($0) })
        return (gate, manager)
    }

    // MARK: Asking

    @Test func notDeterminedAsksOnceAndWaitsForTheAnswer() {
        let manager = FakeLocationManager(authorizationStatus: .notDetermined)
        let gate = LaunchLocationGate(manager: manager, useUITestState: false)
        gate.refresh()
        #expect(gate.state == .asking)
        #expect(manager.authorizationRequestCount == 1)
        gate.refresh()
        #expect(manager.authorizationRequestCount == 1)
    }

    @Test func buildingTheGateTouchesNothing() {
        let manager = FakeLocationManager(authorizationStatus: .notDetermined)
        let gate = LaunchLocationGate(manager: manager, useUITestState: false)

        #expect(gate.state == .checking)
        #expect(manager.delegate == nil)
        #expect(manager.authorizationRequestCount == 0)
        #expect(manager.locationRequestCount == 0)
    }

    @Test func theFirstRefreshInstallsTheDelegate() {
        let (gate, manager) = makeGate(.notDetermined)

        gate.refresh()

        #expect(manager.delegate != nil)
    }

    @Test func allowOnceLapsingAsksAgain() {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()
        #expect(manager.authorizationRequestCount == 1)
        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()
        manager.simulateLocations([Self.bangkok])
        #expect(gate.state == .ready(Self.roundedBangkok))

        manager.authorizationStatus = .notDetermined
        manager.simulateAuthorizationChange()

        #expect(gate.state == .asking)
        #expect(manager.authorizationRequestCount == 2)
    }

    /// The system can drop its dialog without an answer (the viewer left the app while it was up) and tells nobody, so
    /// the status stays "not determined": coming back to the app asks again, or the splash would wait for ever.
    @Test func comingBackWithTheDialogGoneAsksAgain() {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()
        #expect(manager.authorizationRequestCount == 1)

        gate.appBecameActive()

        #expect(gate.state == .asking)
        #expect(manager.authorizationRequestCount == 2)
    }

    /// An Allow Once that lapsed while the app was in the background: the system tells the app, which asks at once, but a
    /// request made from the background shows nothing, so the app asks again when it is in front.
    @Test func anAllowOnceThatLapsedInTheBackgroundIsAskedAgainWhenTheAppIsInFront() {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()
        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()
        manager.simulateLocations([Self.bangkok])
        manager.authorizationStatus = .notDetermined
        manager.simulateAuthorizationChange()
        #expect(manager.authorizationRequestCount == 2)

        gate.appBecameActive()

        #expect(manager.authorizationRequestCount == 3)
    }

    /// What the system reports again while its dialog is up does not ask again: only coming to the front does.
    @Test func theSystemReportingTheSameStatusAgainDoesNotAsk() {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()
        gate.appBecameActive()
        #expect(manager.authorizationRequestCount == 2)

        manager.simulateAuthorizationChange()
        manager.simulateAuthorizationChange()

        #expect(manager.authorizationRequestCount == 2)
    }

    /// Coming back to an app whose dialog was answered asks for nothing and does not start a second read.
    @Test func comingBackAfterTheAnswerAsksForNothingAndReadsOnce() {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()
        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()
        #expect(manager.locationRequestCount == 1)

        gate.appBecameActive()

        #expect(manager.authorizationRequestCount == 1)
        #expect(manager.locationRequestCount == 1)
        #expect(gate.state == .checking)
    }

    // MARK: Reading the position

    @Test func whileUsingReadsOnePositionAndRoundsIt() {
        let manager = FakeLocationManager(authorizationStatus: .authorizedWhenInUse)
        let gate = LaunchLocationGate(manager: manager, useUITestState: false)
        gate.refresh()
        #expect(gate.state == .checking)
        #expect(manager.authorizationRequestCount == 0)
        #expect(manager.locationRequestCount == 1)
        #expect(manager.desiredAccuracy == kCLLocationAccuracyKilometer)
        manager.simulateLocations([CLLocation(latitude: 13.756331, longitude: 100.501762)])
        #expect(gate.state == .ready(ViewerPosition(latitude: 13.76, longitude: 100.5)))
    }

    @Test func alwaysPassesToo() {
        let (gate, manager) = makeGate(.authorizedAlways)
        gate.refresh()
        #expect(gate.state == .checking)
        #expect(manager.authorizationRequestCount == 0)
        #expect(manager.locationRequestCount == 1)
        #expect(manager.desiredAccuracy == kCLLocationAccuracyKilometer)
        manager.simulateLocations([Self.bangkok])
        #expect(gate.state == .ready(Self.roundedBangkok))
    }

    @Test func allowingTheDialogReadsThePosition() {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()
        #expect(gate.state == .asking)

        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()

        #expect(gate.state == .checking)
        #expect(manager.locationRequestCount == 1)
        manager.simulateLocations([Self.bangkok])
        #expect(gate.state == .ready(Self.roundedBangkok))
    }

    @Test func onlyOneReadRunsAtATime() {
        let (gate, manager) = makeGate(.authorizedWhenInUse)
        gate.refresh()
        gate.refresh()
        gate.refresh()
        #expect(manager.locationRequestCount == 1)
        manager.simulateLocations([Self.bangkok])
        gate.refresh()
        gate.refresh()
        #expect(manager.locationRequestCount == 1)
        #expect(gate.state == .ready(Self.roundedBangkok))
    }

    @Test func theSystemAnsweringTwiceReadsOnce() {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()

        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()
        manager.simulateAuthorizationChange()

        #expect(manager.locationRequestCount == 1)
        #expect(manager.authorizationRequestCount == 1)
        #expect(gate.state == .checking)
    }

    // MARK: Without a position

    @Test func noFixInTheTimeoutPassesWithNone() async {
        let sleep = ManualSleep()
        let (gate, manager) = makeGate(.authorizedWhenInUse, sleep: sleep)
        gate.refresh()
        await waitUntil { sleep.durations.count == 1 }
        #expect(gate.state == .checking, "the timer has not run out")

        sleep.fire(0)
        await waitUntil { gate.state != .checking }

        #expect(gate.state == .ready(nil))
        #expect(manager.locationRequestCount == 1)
    }

    /// The two seconds of the design, counted from the `requestLocation()` that follows the permission.
    @Test func theFixIsGivenTwoSecondsFromTheRequest() async {
        let sleep = ManualSleep()
        let manager = FakeLocationManager(authorizationStatus: .authorizedWhenInUse)
        let gate = LaunchLocationGate(manager: manager, useUITestState: false, sleep: { try await sleep.sleep($0) })

        gate.refresh()
        await waitUntil { sleep.durations.count == 1 }

        #expect(sleep.durations == [.seconds(2)])
        #expect(manager.locationRequestCount == 1)
    }

    @Test func aFailureOfTheFixPassesWithNone() {
        let (gate, manager) = makeGate(.authorizedWhenInUse)
        gate.refresh()
        manager.simulateFailure(CLError(.locationUnknown))
        #expect(gate.state == .ready(nil))

        let (second, secondManager) = makeGate(.authorizedWhenInUse)
        second.refresh()
        let invalid = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 13.75, longitude: 100.5), altitude: 0, horizontalAccuracy: -1,
            verticalAccuracy: -1, timestamp: Date())
        secondManager.simulateLocations([invalid])
        #expect(second.state == .ready(nil))
    }

    @Test func anInvalidCoordinatePassesWithNone() {
        let (gate, manager) = makeGate(.authorizedWhenInUse)
        gate.refresh()
        let nowhere = CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 123, longitude: 456), altitude: 0, horizontalAccuracy: 10,
            verticalAccuracy: 10, timestamp: Date())

        manager.simulateLocations([nowhere])

        #expect(gate.state == .ready(nil))
    }

    /// A timer whose wake-up was already waiting for the main actor when its read was cancelled still gets to run
    /// afterwards, and by then a newer read may be going: the answer to that one is not the old timer's to give.
    @Test func aTimerThatWokeBeforeItWasCancelledEndsNothingNewer() async {
        let sleep = ManualSleep()
        let (gate, manager) = makeGate(.authorizedWhenInUse, sleep: sleep)
        gate.refresh()
        await waitUntil { sleep.durations.count == 1 }
        sleep.fire(0)  // the first timer runs out; its wake-up waits for the main actor, which this test holds
        manager.authorizationStatus = .denied
        manager.simulateAuthorizationChange()
        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()
        #expect(gate.state == .checking)
        #expect(manager.locationRequestCount == 2)

        await waitUntil { sleep.durations.count == 2 }  // the first timer's wake-up has run before the second starts

        #expect(gate.state == .checking, "the first read's timer answered for the second read")
        manager.simulateLocations([Self.bangkok])
        #expect(gate.state == .ready(Self.roundedBangkok))
    }

    @Test func aFixAfterTheTimeoutOrAfterReadyIsIgnored() async {
        let sleep = ManualSleep()
        let (late, lateManager) = makeGate(.authorizedWhenInUse, sleep: sleep)
        late.refresh()
        await waitUntil { sleep.durations.count == 1 }
        sleep.fire(0)
        await waitUntil { late.state != .checking }
        #expect(late.state == .ready(nil))
        lateManager.simulateLocations([Self.bangkok])
        #expect(late.state == .ready(nil))

        let (ready, readyManager) = makeGate(.authorizedWhenInUse)
        ready.refresh()
        readyManager.simulateLocations([Self.bangkok])
        #expect(ready.state == .ready(Self.roundedBangkok))
        readyManager.simulateLocations([CLLocation(latitude: 35.68, longitude: 139.69)])
        #expect(ready.state == .ready(Self.roundedBangkok))
    }

    // MARK: Not allowed

    @Test func deniedAndRestrictedBlockAndRequestNothing() {
        for status in [CLAuthorizationStatus.denied, .restricted] {
            let (gate, manager) = makeGate(status)
            gate.refresh()
            #expect(gate.state == .blocked)
            #expect(manager.authorizationRequestCount == 0)
            #expect(manager.locationRequestCount == 0)
        }
    }

    @Test func revokingWhileReadingBlocksAndTheLateFixIsIgnored() async {
        let sleep = ManualSleep()
        let (gate, manager) = makeGate(.authorizedWhenInUse, sleep: sleep)
        gate.refresh()
        await waitUntil { sleep.durations.count == 1 }
        #expect(gate.state == .checking)

        manager.authorizationStatus = .denied
        manager.simulateAuthorizationChange()
        #expect(gate.state == .blocked)

        manager.simulateLocations([Self.bangkok])
        #expect(gate.state == .blocked)
        sleep.fire(0)  // the revoked read's timer: cancelled, so it has nothing to end
        await Task.yield()
        #expect(gate.state == .blocked)
    }

    @Test func allowingInSettingsLetsABlockedGatePass() {
        let (gate, manager) = makeGate(.denied)
        gate.refresh()
        #expect(gate.state == .blocked)

        manager.authorizationStatus = .authorizedWhenInUse
        gate.refresh()

        #expect(gate.state == .checking)
        manager.simulateLocations([Self.bangkok])
        #expect(gate.state == .ready(Self.roundedBangkok))
    }

    @Test func turningLocationOffWhileReadyBlocks() {
        let (gate, manager) = makeGate(.authorizedWhenInUse)
        gate.refresh()
        manager.simulateLocations([Self.bangkok])
        #expect(gate.state == .ready(Self.roundedBangkok))

        manager.authorizationStatus = .denied
        manager.simulateAuthorizationChange()

        #expect(gate.state == .blocked)
    }

    // MARK: Waiting for the gate

    @Test func positionWaitsForTheGateToDecide() async throws {
        let (gate, manager) = makeGate(.notDetermined)
        gate.refresh()
        let box = PositionBox()
        let waiting = Task { @MainActor in
            box.finish(with: await gate.position())
        }

        try await Task.sleep(for: .milliseconds(30))
        #expect(!box.finished, "the dialog is still up")

        manager.authorizationStatus = .denied
        manager.simulateAuthorizationChange()
        try await Task.sleep(for: .milliseconds(30))
        #expect(!box.finished, "the app is blocked")

        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()
        try await Task.sleep(for: .milliseconds(30))
        #expect(!box.finished, "the position is being read")

        manager.simulateLocations([Self.bangkok])
        await waiting.value
        #expect(box.value == Self.roundedBangkok)
    }

    @Test func positionIsNilWhenTheGatePassesWithNone() async {
        let (gate, manager) = makeGate(.authorizedWhenInUse)
        gate.refresh()
        let box = PositionBox()
        let waiting = Task { @MainActor in
            box.finish(with: await gate.position())
        }
        await Task.yield()

        manager.simulateFailure(CLError(.locationUnknown))
        await waiting.value

        #expect(box.finished)
        #expect(box.value == nil)
    }

    @Test func positionAnswersAtOnceOnAGateThatIsReady() async {
        let (gate, manager) = makeGate(.authorizedWhenInUse)
        gate.refresh()
        manager.simulateLocations([Self.bangkok])

        let position = await gate.position()

        #expect(position == Self.roundedBangkok)
    }

    @Test func everyWaiterIsReleased() async {
        let (gate, manager) = makeGate(.authorizedWhenInUse)
        gate.refresh()
        let first = PositionBox()
        let second = PositionBox()
        let firstTask = Task { @MainActor in first.finish(with: await gate.position()) }
        let secondTask = Task { @MainActor in second.finish(with: await gate.position()) }
        await Task.yield()

        manager.simulateLocations([Self.bangkok])
        await firstTask.value
        await secondTask.value

        #expect(first.value == Self.roundedBangkok)
        #expect(second.value == Self.roundedBangkok)
    }

    // MARK: UI tests

    @Test func underUITestTheGatePassesAtOnceWithTheBangkokCoordinate() {
        let manager = FakeLocationManager(authorizationStatus: .notDetermined)
        let gate = LaunchLocationGate(manager: manager, useUITestState: true, launchArguments: ["UITEST"])
        #expect(gate.state == .ready(ViewerPosition(latitude: 13.7563, longitude: 100.5018)))

        gate.refresh()

        #expect(manager.authorizationRequestCount == 0)
        #expect(manager.locationRequestCount == 0)
        #expect(manager.delegate == nil)
        #expect(gate.state == .ready(ViewerPosition(latitude: 13.7563, longitude: 100.5018)))

        let denied = LaunchLocationGate(
            manager: manager, useUITestState: true, launchArguments: ["UITEST", "UITEST_LAUNCH_LOCATION_DENIED"])
        #expect(denied.state == .blocked)
        denied.refresh()
        #expect(denied.state == .blocked)
        #expect(manager.authorizationRequestCount == 0)
    }
}
