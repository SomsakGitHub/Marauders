//
//  LaunchLocationGate.swift
//  Marauders
//

import CoreLocation
import Foundation
import Observation

/// Asks for the viewer's location when the app opens and holds the app until it is allowed.
///
/// What it decides is the PERMISSION, not a position: a viewer who allowed location but whose phone has no fix yet (a
/// Simulator with no location set, a bad signal) passes with no position after `fixTimeout`, and the feed loads
/// without the clips near them. A viewer who said Don't Allow (or whose location is restricted) is `blocked`, from any
/// state: `AppRootView` shows the screen that sends them to Settings, and the feed stays silent behind it until the
/// system reports a change or the app becomes active again.
///
/// Building a gate touches no system API: CoreLocation reports the status the moment a delegate is set, so the delegate
/// is installed by the first `refresh()` and a gate that is built and never refreshed (a test, a preview, a copy
/// SwiftUI builds and drops) never prompts. It logs state names only, never a coordinate.
@MainActor
@Observable
final class LaunchLocationGate {
    enum State: Equatable {
        /// Reading the status, or waiting for the one position.
        case checking
        /// The system's dialog is up.
        case asking
        /// Not allowed: the app shows the screen that sends the viewer to Settings.
        case blocked
        /// Allowed. The position is nil when no usable fix came in time.
        case ready(ViewerPosition?)
    }

    private(set) var state: State = .checking

    @ObservationIgnored private let manager: any LocationManaging
    @ObservationIgnored private let bridge = LocationManagerDelegateBridge()
    @ObservationIgnored private let useUITestState: Bool
    @ObservationIgnored private let fixTimeout: Duration
    @ObservationIgnored private let sleep: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var isBridgeInstalled = false
    /// Whether the dialog was asked for since the status last was something else than "not determined".
    @ObservationIgnored private var hasAsked = false
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private var timeout: Task<Void, Never>?
    @ObservationIgnored private var waiters: [CheckedContinuation<ViewerPosition?, Never>] = []

    /// - Parameters:
    ///   - fixTimeout: how long a read waits for a fix before the viewer passes with none.
    ///   - sleep: waits for `fixTimeout`; a test replaces it so that no test sleeps for real.
    init(
        manager: any LocationManaging = CLLocationManager(), useUITestState: Bool = AppRuntimeConfiguration.isUITesting,
        launchArguments: [String] = ProcessInfo.processInfo.arguments, fixTimeout: Duration = .seconds(2),
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.manager = manager
        self.useUITestState = useUITestState
        self.fixTimeout = fixTimeout
        self.sleep = sleep
        if useUITestState {
            // Under UI tests the gate decides at once and never touches the system: Bangkok, or blocked on request.
            state =
                launchArguments.contains("UITEST_LAUNCH_LOCATION_DENIED")
                ? .blocked : .ready(ViewerPosition(latitude: 13.7563, longitude: 100.5018))
        }
    }

    /// The app came to the front (`AppRootView` calls it on every return, the first at launch). It reads the status again,
    /// and while the status is still "not determined" it asks again: the system can drop its dialog without an answer (the
    /// viewer left the app while it was up) or an Allow Once can lapse while the app is in the background, where a request
    /// shows nothing, and in neither case does it tell the app, so the gate would be `asking` with no dialog on screen for
    /// ever. A request made while a dialog is up is ignored by the system, so asking on every return costs nothing.
    func appBecameActive() {
        hasAsked = false
        refresh()
    }

    /// Reads the status again: the delegate calls it when the system reports a change, which can be the same thing
    /// again, so it asks for the permission only if nothing has asked since the status last was something else.
    func refresh() {
        guard !useUITestState else { return }
        installBridgeIfNeeded()
        switch manager.authorizationStatus {
        case .notDetermined:
            cancelRead()
            set(.asking)
            // One request for as long as the status stays "not determined": the system tells the delegate the same
            // thing more than once, and a second request while the dialog is up does nothing but confuse the log.
            if !hasAsked {
                hasAsked = true
                manager.requestWhenInUseAuthorization()
            }
        case .authorizedWhenInUse, .authorizedAlways:
            hasAsked = false
            startReading()
        case .denied, .restricted:
            hasAsked = false
            cancelRead()
            set(.blocked)
        @unknown default:
            // A status this build does not know cannot be shown to be a refusal: pass without a position rather than
            // lock the viewer out of the app.
            hasAsked = false
            cancelRead()
            set(.ready(nil))
        }
    }

    /// Returns when the state is `.ready` (at once if it already is), and waits while it is `checking`, `asking` or
    /// `blocked`. The answer is nil when the gate passed without a usable fix.
    func position() async -> ViewerPosition? {
        if case .ready(let position) = state { return position }
        return await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func installBridgeIfNeeded() {
        guard !isBridgeInstalled else { return }
        isBridgeInstalled = true
        bridge.onAuthorizationChange = { [weak self] in self?.refresh() }
        bridge.onLocations = { [weak self] locations in self?.receive(locations) }
        bridge.onFailure = { [weak self] _ in self?.finishReading(with: nil) }
        manager.delegate = bridge
    }

    private func startReading() {
        if case .ready = state { return }
        guard !isReading else { return }
        isReading = true
        set(.checking)
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        manager.requestLocation()
        timeout?.cancel()
        let duration = fixTimeout
        let sleep = sleep
        timeout = Task { [weak self] in
            do { try await sleep(duration) } catch { return }
            // A timer whose wake-up was already waiting for the main actor when `cancelRead()` ran still gets here, and
            // by then a newer read may be going: the answer to that one is not this timer's to give.
            guard !Task.isCancelled else { return }
            self?.finishReading(with: nil)
        }
    }

    private func receive(_ locations: [CLLocation]) {
        guard isReading else { return }
        guard let location = locations.last, location.horizontalAccuracy >= 0,
            CLLocationCoordinate2DIsValid(location.coordinate)
        else {
            finishReading(with: nil)
            return
        }
        finishReading(
            with: ViewerPosition(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude))
    }

    /// Ends the read that is running. Anything that arrives once the state is `.ready` or `.blocked` finds no read
    /// running and is ignored: a fix after the timeout, a second fix, a fix after the permission was taken away.
    private func finishReading(with position: ViewerPosition?) {
        guard isReading else { return }
        cancelRead()
        set(.ready(position))
    }

    private func cancelRead() {
        isReading = false
        timeout?.cancel()
        timeout = nil
    }

    private func set(_ newState: State) {
        guard newState != state else { return }
        state = newState
        switch newState {
        case .checking: AppLog.info("launch.location", "state=checking")
        case .asking: AppLog.info("launch.location", "state=asking")
        case .blocked: AppLog.info("launch.location", "state=blocked")
        case .ready(let position):
            AppLog.info("launch.location", "state=ready position=\(position == nil ? "none" : "yes")")
        }
        if case .ready(let position) = newState {
            let released = waiters
            waiters = []
            for waiter in released { waiter.resume(returning: position) }
        }
    }
}
