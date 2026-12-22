//
//  FriendLocationsViewModelTests.swift
//  Marauders
//

import CoreLocation
import Foundation
import Testing

@testable import Marauders

@MainActor
struct FriendLocationsViewModelTests {
    private static let alice = FriendLocation(
        handle: "@alice", avatarURL: nil, latitude: 13.76, longitude: 100.51,
        updatedAt: Date(timeIntervalSince1970: 1_800_000_000)
    )
    private static let fix = CLLocation(latitude: 13.7563, longitude: 100.5018)

    private struct SUT {
        let viewModel: FriendLocationsViewModel
        let repository: StubLocationSharingRepository
        let manager: FakeLocationManager
        let reports: RecordingUserLocationRepository
        let clock: ForegroundLocationReporterTests.Clock
    }

    private func makeSUT(
        _ repository: StubLocationSharingRepository = StubLocationSharingRepository(),
        authorization: CLAuthorizationStatus = .authorizedAlways
    ) -> SUT {
        let manager = FakeLocationManager(authorizationStatus: authorization)
        let reports = RecordingUserLocationRepository()
        let clock = ForegroundLocationReporterTests.Clock()
        let reporter = ForegroundLocationReporter(
            locationManager: manager,
            report: ReportUserLocationUseCase(repository: reports),
            now: { clock.now }
        )
        let viewModel = FriendLocationsViewModel(
            loadFriends: LoadFriendLocationsUseCase(repository: repository),
            setSharing: SetLocationSharingUseCase(repository: repository),
            loadEveryone: LoadEveryoneLocationsUseCase(repository: repository),
            reporter: reporter,
            now: { clock.now }
        )
        return SUT(viewModel: viewModel, repository: repository, manager: manager, reports: reports, clock: clock)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func sharingIsUnknownUntilTheWorkerSays() {
        let sut = makeSUT()

        #expect(sut.viewModel.sharing == nil)
        #expect(sut.viewModel.friends.isEmpty)
    }

    @Test func aRefreshShowsWhatTheWorkerSays() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: [Self.alice]))))

        await sut.viewModel.refresh()

        #expect(sut.viewModel.sharing == true)
        #expect(sut.viewModel.located)
        #expect(sut.viewModel.friends == [Self.alice])
    }

    /// The Worker shows nobody to a viewer who does not share; the app does not either, whatever it is sent.
    @Test func aViewerWhoDoesNotShareSeesNobody() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: [Self.alice]))))

        await sut.viewModel.refresh()

        #expect(sut.viewModel.sharing == false)
        #expect(sut.viewModel.friends.isEmpty)
    }

    @Test func aFailedRefreshKeepsWhatIsShownForAWhile() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: [Self.alice]))))
        await sut.viewModel.refresh()

        sut.repository.friends = .failure(LocationSharingError.serverError(500))
        sut.clock.now += FriendLocationsViewModel.staleAfter
        await sut.viewModel.refresh()

        #expect(sut.viewModel.sharing == true)
        #expect(sut.viewModel.friends == [Self.alice])
    }

    /// The friend may have stopped sharing or unfollowed since; a pin the Worker has not confirmed for long goes.
    @Test func pinsGoOnceNoRefreshHasWorkedForFiveMinutes() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: [Self.alice]))))
        await sut.viewModel.refresh()

        sut.repository.friends = .failure(LocationSharingError.serverError(500))
        sut.clock.now += FriendLocationsViewModel.staleAfter + 1
        await sut.viewModel.refresh()

        #expect(sut.viewModel.friends.isEmpty)
    }

    @Test func turningSharingOnSendsTheViewersLocationAtOnceAndFetchesFriends() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: []))))
        await sut.viewModel.refresh()

        sut.repository.friends = .success(FriendLocations(sharing: true, friends: [Self.alice]))
        let failure = await sut.viewModel.setSharing(true)

        #expect(failure == nil)
        #expect(sut.repository.sharingChanges == [true])
        #expect(sut.viewModel.sharing == true)
        #expect(sut.manager.locationRequestCount == 1, "a fresh location goes out as soon as sharing is on")
        #expect(sut.viewModel.friends == [Self.alice])
        #expect(!sut.viewModel.isChangingSharing)
    }

    /// Turning sharing on forgets the location on file, so the Worker shows nobody until the viewer's own fix lands;
    /// the friends come as soon as it has.
    @Test func friendsComeOnceTheViewersFirstLocationHasGoneOut() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: []))))
        await sut.viewModel.refresh()
        sut.repository.friends = .success(FriendLocations(sharing: true, located: false, friends: []))

        await sut.viewModel.setSharing(true)
        #expect(!sut.viewModel.located)
        #expect(sut.viewModel.friends.isEmpty)

        sut.repository.friends = .success(FriendLocations(sharing: true, friends: [Self.alice]))
        sut.manager.simulateLocations([Self.fix])
        await waitUntil { sut.viewModel.friends == [Self.alice] }

        #expect(sut.reports.reportCount == 1)
        #expect(sut.viewModel.located)
        #expect(sut.viewModel.friends == [Self.alice])
    }

    @Test func turningSharingOffHidesFriendsAtOnce() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: [Self.alice]))))
        await sut.viewModel.refresh()

        await sut.viewModel.setSharing(false)

        #expect(sut.repository.sharingChanges == [false])
        #expect(sut.viewModel.sharing == false)
        #expect(sut.viewModel.friends.isEmpty)
        #expect(sut.manager.locationRequestCount == 0)
    }

    @Test func turningSharingOffDropsALocationStillOnItsWay() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: []))))
        await sut.viewModel.refresh()
        sut.repository.friends = .success(FriendLocations(sharing: true, friends: []))
        await sut.viewModel.setSharing(true)
        #expect(sut.manager.locationRequestCount == 1)

        await sut.viewModel.setSharing(false)
        sut.manager.simulateLocations([Self.fix])
        try? await Task.sleep(for: .milliseconds(50))

        #expect(sut.reports.reportCount == 0, "the viewer stopped sharing before the fix arrived")
    }

    @Test func aFailedChangeKeepsTheSwitchWhereItWasAndSaysWhy() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: []))))
        await sut.viewModel.refresh()

        sut.repository.change = .failure(LocationSharingError.serverError(503))
        let failure = await sut.viewModel.setSharing(true)

        #expect(failure == "Server responded with status 503")
        #expect(sut.viewModel.sharing == false)
        #expect(!sut.viewModel.isChangingSharing)
        #expect(sut.manager.locationRequestCount == 0)
    }

    @Test func aFailedChangeThatDoesNotDescribeItselfGetsTheGeneralText() async {
        struct Opaque: Error {}
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: []))))
        await sut.viewModel.refresh()

        sut.repository.change = .failure(Opaque())
        let failure = await sut.viewModel.setSharing(true)

        #expect(failure == "Couldn't change location sharing")
        #expect(sut.viewModel.sharing == false)
    }

    /// The map refreshes every minute: an answer that left the Worker before the viewer turned sharing off must not turn
    /// it back on, or the app would go on sending the location of someone who just stopped.
    @Test func aRefreshAnsweredAfterATurnOffDoesNotUndoIt() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: [Self.alice]))))
        await sut.viewModel.refresh()
        let gate = SharingGate()
        sut.repository.beforeFriends = { await gate.wait() }

        let olderRefresh = Task { await sut.viewModel.refresh() }
        await waitUntil { sut.repository.friendRequests == 2 }
        await sut.viewModel.setSharing(false)
        await gate.open()
        await olderRefresh.value

        #expect(sut.viewModel.sharing == false)
        #expect(sut.viewModel.friends.isEmpty)
    }

    @Test func theViewersLocationGoesOutOnlyWhileTheyShare() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: []))))

        sut.viewModel.reportLocationIfDue()
        #expect(sut.manager.locationRequestCount == 0, "nothing is known yet")

        await sut.viewModel.refresh()
        sut.viewModel.reportLocationIfDue()
        #expect(sut.manager.locationRequestCount == 0, "the viewer does not share")

        sut.repository.friends = .success(FriendLocations(sharing: true, friends: []))
        await sut.viewModel.refresh()
        sut.viewModel.reportLocationIfDue()
        #expect(sut.manager.locationRequestCount == 1)
    }

    @Test func resetForgetsTheEndedSession() async {
        let sut = makeSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: [Self.alice]))))
        await sut.viewModel.refresh()

        sut.viewModel.reset(signedOut: true)
        sut.viewModel.reportLocationIfDue()

        #expect(sut.viewModel.sharing == nil)
        #expect(sut.viewModel.friends.isEmpty)
        #expect(sut.manager.locationRequestCount == 0)
    }

    // MARK: Sharing while closed

    private struct MonitoredSUT {
        let viewModel: FriendLocationsViewModel
        let repository: StubLocationSharingRepository
        let manager: FakeLocationManager
        let defaults: UserDefaults
        let suiteName: String
    }

    private func makeMonitoredSUT(
        _ repository: StubLocationSharingRepository = StubLocationSharingRepository()
    ) -> MonitoredSUT {
        let manager = FakeLocationManager(authorizationStatus: .authorizedAlways)
        let suiteName = "FriendLocationsViewModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let monitor = BackgroundLocationMonitor(
            locationManager: manager,
            report: ReportUserLocationUseCase(repository: RecordingUserLocationRepository()),
            defaults: defaults,
            holdAwake: { _ in {} }
        )
        let viewModel = FriendLocationsViewModel(
            loadFriends: LoadFriendLocationsUseCase(repository: repository),
            setSharing: SetLocationSharingUseCase(repository: repository),
            backgroundMonitor: monitor
        )
        return MonitoredSUT(
            viewModel: viewModel, repository: repository, manager: manager, defaults: defaults, suiteName: suiteName)
    }

    @Test func theWorkerSayingTheViewerSharesStartsSharingWhileClosed() async {
        let sut = makeMonitoredSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: []))))
        defer { sut.defaults.removePersistentDomain(forName: sut.suiteName) }

        await sut.viewModel.refresh()
        #expect(sut.manager.significantChangeStarts == 1)
        #expect(sut.manager.visitStarts == 1)

        sut.repository.friends = .success(FriendLocations(sharing: false, friends: []))
        await sut.viewModel.refresh()
        #expect(sut.manager.significantChangeStops == 1, "turned off on another device")
    }

    @Test func turningSharingOnAndOffStartsAndStopsSharingWhileClosed() async {
        let sut = makeMonitoredSUT()
        defer { sut.defaults.removePersistentDomain(forName: sut.suiteName) }

        await sut.viewModel.setSharing(true)
        #expect(sut.manager.significantChangeStarts == 1)

        await sut.viewModel.setSharing(false)
        #expect(sut.manager.significantChangeStops == 1)
        #expect(sut.manager.visitStops == 1)
    }

    /// Turning it off stops the location going out before the Worker has answered.
    @Test func turningSharingOffStopsSharingWhileClosedAtOnce() async {
        let repository = StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: [])))
        let sut = makeMonitoredSUT(repository)
        defer { sut.defaults.removePersistentDomain(forName: sut.suiteName) }
        await sut.viewModel.refresh()
        repository.change = .failure(URLError(.notConnectedToInternet))

        await sut.viewModel.setSharing(false)

        #expect(sut.manager.significantChangeStops == 1)
    }

    /// The saved session coming back at launch is a sign-in, and must not stop what a launch in the background sends.
    @Test func onlyASignOutStopsSharingWhileClosed() async {
        let sut = makeMonitoredSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: []))))
        defer { sut.defaults.removePersistentDomain(forName: sut.suiteName) }
        await sut.viewModel.refresh()

        sut.viewModel.reset(signedOut: false)
        #expect(sut.manager.significantChangeStops == 0)

        sut.viewModel.reset(signedOut: true)
        #expect(sut.manager.significantChangeStops == 1)
    }

    @Test func lacksAlwaysAccessFollowsTheLocationPermission() async {
        let sut = makeMonitoredSUT(
            StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: []))))
        defer { sut.defaults.removePersistentDomain(forName: sut.suiteName) }
        await sut.viewModel.refresh()
        #expect(!sut.viewModel.lacksAlwaysAccess)

        sut.manager.authorizationStatus = .authorizedWhenInUse
        sut.manager.simulateAuthorizationChange()

        #expect(sut.viewModel.lacksAlwaysAccess)
    }

    @Test func withoutAMonitorAlwaysAccessIsNotAsked() {
        let sut = makeSUT()

        #expect(!sut.viewModel.lacksAlwaysAccess)
    }

    @Test func anAnswerThatArrivesAfterAResetChangesNothing() async {
        let repository = StubLocationSharingRepository(
            friends: .success(FriendLocations(sharing: true, friends: [Self.alice])))
        let gate = SharingGate()
        repository.beforeFriends = { await gate.wait() }
        let sut = makeSUT(repository)

        let refresh = Task { await sut.viewModel.refresh() }
        await waitUntil { repository.friendRequests == 1 }
        sut.viewModel.reset(signedOut: true)
        await gate.open()
        await refresh.value

        #expect(sut.viewModel.sharing == nil)
        #expect(sut.viewModel.friends.isEmpty)
    }

    // MARK: A person the viewer blocked

    private static let bob = FriendLocation(
        handle: "@bob", avatarURL: nil, latitude: 13.75, longitude: 100.5, updatedAt: nil)

    /// A model of a viewer who shares, whose next refresh shows `friends`.
    private func makeSUT(showing friends: [FriendLocation]) -> SUT {
        makeSUT(StubLocationSharingRepository(friends: .success(FriendLocations(sharing: true, friends: friends))))
    }

    @Test func removingAFriendTakesThatPinOffAndLeavesTheRest() async {
        let sut = makeSUT(showing: [Self.alice, Self.bob])
        await sut.viewModel.refresh()

        sut.viewModel.removeFriend(handle: "@alice")

        #expect(sut.viewModel.friends == [Self.bob])
        #expect(sut.viewModel.sharing == true, "only the pin goes: the viewer still shares")
    }

    /// The Worker stores a handle with its `@` and in lowercase; the one a block carries is the one the screen had, in
    /// whatever spelling, and a pin's handle may be spelled either way too.
    @Test(arguments: [("@alice", "@Alice"), ("@Alice", "@alice"), ("@alice", "alice"), ("@alice", " @ALICE ")])
    func removingAFriendReadsHandlesTheWayTheWorkerStoresThem(pinHandle: String, handle: String) async {
        let pin = FriendLocation(handle: pinHandle, avatarURL: nil, latitude: 13.76, longitude: 100.51, updatedAt: nil)
        let sut = makeSUT(showing: [pin, Self.bob])
        await sut.viewModel.refresh()

        sut.viewModel.removeFriend(handle: handle)

        #expect(sut.viewModel.friends == [Self.bob])
    }

    @Test func removingSomeoneWhoHasNoPinChangesNothing() async {
        let sut = makeSUT(showing: [Self.alice])
        await sut.viewModel.refresh()

        sut.viewModel.removeFriend(handle: "@nobody")

        #expect(sut.viewModel.friends == [Self.alice])
    }

    /// The map refreshes every minute: an answer that left the Worker before the viewer blocked someone still lists that
    /// person, and must not bring the pin back until the next refresh.
    @Test func aRefreshAnsweredAfterARemovalDoesNotBringThePinBack() async {
        let sut = makeSUT(showing: [Self.alice, Self.bob])
        await sut.viewModel.refresh()
        let gate = SharingGate()
        sut.repository.beforeFriends = { await gate.wait() }

        let olderRefresh = Task { await sut.viewModel.refresh() }
        await waitUntil { sut.repository.friendRequests == 2 }
        sut.viewModel.removeFriend(handle: "@alice")
        await gate.open()
        await olderRefresh.value

        #expect(sut.viewModel.friends == [Self.bob])
        #expect(sut.viewModel.sharing == true, "the dropped answer changes only the pins: the viewer still shares")
    }

    // MARK: The admin view

    /// A model of an admin who shares, has agreed and sees `friends`, after one refresh, whose Everyone lists `everyone`.
    private func makeAdminSUT(friends: [FriendLocation] = [], everyone: [FriendLocation] = []) async -> SUT {
        let repository = StubLocationSharingRepository(
            friends: .success(FriendLocations(sharing: true, friends: friends, isAdmin: true, adminConsent: true)))
        repository.everyone = .success(EveryoneLocations(people: everyone, truncated: false))
        let sut = makeSUT(repository)
        await sut.viewModel.refresh()
        return sut
    }

    /// The admin view does not depend on the admin's own sharing.
    @Test func onlyAnAdminCanShowEveryone() async {
        let repository = StubLocationSharingRepository(friends: .success(FriendLocations(sharing: false, friends: [])))
        repository.everyone = .success(EveryoneLocations(people: [Self.bob], truncated: false))
        let sut = makeSUT(repository)
        await sut.viewModel.refresh()

        await sut.viewModel.setShowsEveryone(true)
        #expect(!sut.viewModel.isAdmin)
        #expect(!sut.viewModel.showsEveryone)
        #expect(repository.everyoneRequests == 0)

        repository.friends = .success(FriendLocations(sharing: false, friends: [], isAdmin: true))
        await sut.viewModel.refresh()
        await sut.viewModel.setShowsEveryone(true)

        #expect(sut.viewModel.isAdmin)
        #expect(sut.viewModel.showsEveryone)
        #expect(sut.viewModel.mapPins == [Self.bob])
    }

    /// A friend who is also on the list keeps one pin, the friend's, however the two spell the handle.
    @Test func everyoneJoinsTheFriendsWithOnePinEach() async {
        let listedAlice = FriendLocation(
            handle: "@Alice", avatarURL: nil, latitude: 13.7, longitude: 100.4, updatedAt: nil)
        let sut = await makeAdminSUT(friends: [Self.alice], everyone: [listedAlice, Self.bob])
        #expect(sut.viewModel.mapPins == [Self.alice])

        await sut.viewModel.setShowsEveryone(true)
        #expect(sut.viewModel.mapPins == [Self.alice, Self.bob])

        await sut.viewModel.setShowsEveryone(false)
        #expect(sut.viewModel.mapPins == [Self.alice])
        #expect(sut.viewModel.everyone.isEmpty)
    }

    @Test func aFirstListThatFailsSaysSo() async {
        let sut = await makeAdminSUT()
        sut.repository.everyone = .failure(LocationSharingError.serverError(500))

        await sut.viewModel.setShowsEveryone(true)
        #expect(sut.viewModel.showsEveryone)
        #expect(sut.viewModel.everyoneFailed)
        #expect(!sut.viewModel.hasLoadedEveryone)

        sut.repository.everyone = .success(EveryoneLocations(people: [Self.bob], truncated: true))
        await sut.viewModel.refreshEveryone()

        #expect(!sut.viewModel.everyoneFailed)
        #expect(sut.viewModel.hasLoadedEveryone)
        #expect(sut.viewModel.everyone == [Self.bob])
        #expect(sut.viewModel.everyoneTruncated)
    }

    /// The admin flag can be taken back while the app is open: the next answer about friends says so, or the list is
    /// refused.
    @Test(arguments: [false, true])
    func adminTakenBackSwitchesEveryoneOff(byARefusedList: Bool) async {
        let sut = await makeAdminSUT(friends: [Self.alice], everyone: [Self.bob])
        await sut.viewModel.setShowsEveryone(true)
        #expect(sut.viewModel.mapPins == [Self.alice, Self.bob])

        if byARefusedList {
            sut.repository.everyone = .failure(LocationSharingError.serverError(403))
            await sut.viewModel.refreshEveryone()
        } else {
            sut.repository.friends = .success(FriendLocations(sharing: true, friends: [Self.alice]))
            await sut.viewModel.refresh()
        }

        #expect(!sut.viewModel.isAdmin)
        #expect(!sut.viewModel.showsEveryone)
        #expect(sut.viewModel.everyone.isEmpty)
        #expect(sut.viewModel.mapPins == [Self.alice])
    }

    @Test func blockingSomeoneTakesThemOffBothListsAtOnce() async {
        let sut = await makeAdminSUT(friends: [Self.alice], everyone: [Self.alice, Self.bob])
        await sut.viewModel.setShowsEveryone(true)
        let gate = SharingGate()
        sut.repository.beforeEveryone = { await gate.wait() }
        let olderList = Task { await sut.viewModel.refreshEveryone() }
        await waitUntil { sut.repository.everyoneRequests == 2 }

        sut.viewModel.removeFriend(handle: "@alice")
        #expect(sut.viewModel.friends.isEmpty)
        #expect(sut.viewModel.everyone == [Self.bob])

        await gate.open()
        await olderList.value
        #expect(sut.viewModel.mapPins == [Self.bob], "the list asked before the block does not bring the pin back")
    }

    @Test func aListThatArrivesAfterEveryoneIsOffChangesNothing() async {
        let sut = await makeAdminSUT(everyone: [Self.bob])
        let gate = SharingGate()
        sut.repository.beforeEveryone = { await gate.wait() }
        let showing = Task { await sut.viewModel.setShowsEveryone(true) }
        await waitUntil { sut.repository.everyoneRequests == 1 }

        await sut.viewModel.setShowsEveryone(false)
        await gate.open()
        await showing.value

        #expect(!sut.viewModel.showsEveryone)
        #expect(sut.viewModel.everyone.isEmpty)
        #expect(!sut.viewModel.hasLoadedEveryone)
    }

    /// A list asked in the ended session must not show in the next one, even with Everyone on again there.
    @Test func aListThatArrivesAfterSignOutChangesNothing() async {
        let sut = await makeAdminSUT(everyone: [Self.bob])
        let gate = SharingGate()
        sut.repository.beforeEveryone = { await gate.wait() }
        let showing = Task { await sut.viewModel.setShowsEveryone(true) }
        await waitUntil { sut.repository.everyoneRequests == 1 }

        sut.viewModel.reset(signedOut: true)
        sut.repository.beforeEveryone = nil
        sut.repository.everyone = .success(EveryoneLocations(people: [Self.alice], truncated: false))
        await sut.viewModel.refresh()
        await sut.viewModel.setShowsEveryone(true)
        await gate.open()
        await showing.value

        #expect(sut.viewModel.everyone == [Self.alice])
    }

    @Test func aResetForgetsTheAdminView() async {
        let repository = StubLocationSharingRepository(
            friends: .success(FriendLocations(sharing: true, friends: [], isAdmin: true, adminConsent: false)))
        repository.everyone = .success(EveryoneLocations(people: [Self.bob], truncated: true))
        let sut = makeSUT(repository)
        await sut.viewModel.refresh()
        await sut.viewModel.setShowsEveryone(true)

        sut.viewModel.reset(signedOut: true)

        #expect(!sut.viewModel.isAdmin)
        #expect(!sut.viewModel.showsEveryone)
        #expect(sut.viewModel.everyone.isEmpty)
        #expect(!sut.viewModel.everyoneTruncated)
        #expect(!sut.viewModel.hasLoadedEveryone)
        #expect(!sut.viewModel.everyoneFailed)
        #expect(!sut.viewModel.needsAdminConsent)
        #expect(sut.viewModel.mapPins.isEmpty)
    }

    /// Kept as long as friends' pins are. Once dropped, the map says it could not load rather than that nobody agreed.
    @Test func aFailedListIsKeptForAWhileAndThenDropped() async {
        let sut = await makeAdminSUT(everyone: [Self.bob])
        await sut.viewModel.setShowsEveryone(true)

        sut.repository.everyone = .failure(LocationSharingError.serverError(500))
        sut.clock.now += FriendLocationsViewModel.staleAfter
        await sut.viewModel.refreshEveryone()
        #expect(sut.viewModel.everyone == [Self.bob])
        #expect(!sut.viewModel.everyoneFailed)

        sut.clock.now += 1
        await sut.viewModel.refreshEveryone()
        #expect(sut.viewModel.showsEveryone)
        #expect(sut.viewModel.everyone.isEmpty)
        #expect(sut.viewModel.everyoneFailed)
        #expect(!sut.viewModel.hasLoadedEveryone)
    }

    /// Someone who turned sharing on before the admin view existed is asked once, not every minute.
    @Test func asksASharerWhoHasNotAgreedOnce() async {
        let notAgreed = FriendLocations(sharing: true, friends: [], adminConsent: false)
        let sut = makeSUT(StubLocationSharingRepository(friends: .success(notAgreed)))
        #expect(!sut.viewModel.needsAdminConsent)

        await sut.viewModel.refresh()
        #expect(sut.viewModel.needsAdminConsent)

        sut.repository.friends = .success(FriendLocations(sharing: true, friends: [], adminConsent: true))
        await sut.viewModel.refresh()
        #expect(!sut.viewModel.needsAdminConsent, "agreed on another device")

        sut.repository.friends = .success(notAgreed)
        await sut.viewModel.refresh()
        #expect(sut.viewModel.needsAdminConsent, "still not answered")

        await sut.viewModel.answerAdminConsent(allow: true)
        await sut.viewModel.refresh()
        #expect(!sut.viewModel.needsAdminConsent, "answered: an answer the Worker gave before does not ask again")
    }

    @Test(arguments: [
        FriendLocations(sharing: true, friends: []),
        FriendLocations(sharing: false, friends: [], adminConsent: false),
        FriendLocations(sharing: true, friends: [], adminConsent: true),
    ])
    func asksNothingWhenTheWorkerDoesNotSayOrTheViewerDoesNotShare(answer: FriendLocations) async {
        let sut = makeSUT(StubLocationSharingRepository(friends: .success(answer)))

        await sut.viewModel.refresh()

        #expect(!sut.viewModel.needsAdminConsent)
    }

    @Test(arguments: [true, false])
    func allowingRecordsItAndStoppingTurnsSharingOff(allow: Bool) async {
        let sut = makeSUT(
            StubLocationSharingRepository(
                friends: .success(FriendLocations(sharing: true, friends: [Self.alice], adminConsent: false))))
        await sut.viewModel.refresh()
        sut.repository.friends = .success(FriendLocations(sharing: true, friends: [Self.alice], adminConsent: true))

        let failure = await sut.viewModel.answerAdminConsent(allow: allow)

        #expect(failure == nil)
        #expect(sut.repository.sharingChanges == [allow])
        #expect(sut.viewModel.sharing == allow)
        #expect(!sut.viewModel.needsAdminConsent)
        #expect(sut.viewModel.friends == (allow ? [Self.alice] : []))
    }

    @Test func aNewSessionIsAskedAgain() async {
        let notAgreed = FriendLocations(sharing: true, friends: [], adminConsent: false)
        let sut = makeSUT(StubLocationSharingRepository(friends: .success(notAgreed)))
        await sut.viewModel.refresh()
        await sut.viewModel.answerAdminConsent(allow: true)

        sut.viewModel.reset(signedOut: false)
        await sut.viewModel.refresh()

        #expect(sut.viewModel.needsAdminConsent)
    }

    /// Nothing is recorded, sharing stays as it was, and the question waits for the next launch.
    @Test func aFailedAnswerChangesNothingAndIsNotAskedAgain() async {
        let sut = makeSUT(
            StubLocationSharingRepository(
                friends: .success(FriendLocations(sharing: true, friends: [], adminConsent: false))))
        await sut.viewModel.refresh()
        sut.repository.change = .failure(LocationSharingError.serverError(503))

        let failure = await sut.viewModel.answerAdminConsent(allow: true)

        #expect(failure == "Server responded with status 503")
        #expect(sut.viewModel.sharing == true)
        #expect(!sut.viewModel.needsAdminConsent)
        await sut.viewModel.refresh()
        #expect(!sut.viewModel.needsAdminConsent)
    }

    private static let sharerNotAgreed = FriendLocations(sharing: true, friends: [alice], adminConsent: false)

    /// The question can stay up for a while: sharing switched off on another phone in the meantime stays off.
    @Test func allowingDoesNotTurnSharingBackOnAfterAnotherPhoneTurnedItOff() async {
        let sut = makeSUT(StubLocationSharingRepository(friends: .success(Self.sharerNotAgreed)))
        await sut.viewModel.refresh()
        sut.repository.friends = .success(FriendLocations(sharing: false, friends: [], adminConsent: false))

        let failure = await sut.viewModel.answerAdminConsent(allow: true)

        #expect(failure == nil)
        #expect(sut.repository.sharingChanges.isEmpty)
        #expect(sut.viewModel.sharing == false)
        #expect(sut.viewModel.friends.isEmpty)
        #expect(!sut.viewModel.needsAdminConsent)
    }

    /// Without the Worker's word that sharing is still on, allowing changes nothing.
    @Test func allowingThatCannotCheckSharingChangesNothingAndSaysSo() async {
        let sut = makeSUT(StubLocationSharingRepository(friends: .success(Self.sharerNotAgreed)))
        await sut.viewModel.refresh()
        sut.repository.friends = .failure(LocationSharingError.serverError(503))

        let failure = await sut.viewModel.answerAdminConsent(allow: true)

        #expect(failure == "Server responded with status 503")
        #expect(sut.repository.sharingChanges.isEmpty)
        #expect(sut.viewModel.sharing == true)
    }

    /// The switch is within reach while the check is out: turning sharing off then is the later word.
    @Test func turningSharingOffWhileAllowingIsBeingCheckedWins() async {
        let gate = SharingGate()
        let sut = makeSUT(StubLocationSharingRepository(friends: .success(Self.sharerNotAgreed)))
        await sut.viewModel.refresh()
        sut.repository.beforeFriends = { await gate.wait() }

        let allowing = Task { await sut.viewModel.answerAdminConsent(allow: true) }
        await waitUntil { sut.repository.friendRequests == 2 }
        await sut.viewModel.setSharing(false)
        sut.repository.friends = .success(FriendLocations(sharing: false, friends: []))
        await gate.open()
        _ = await allowing.value

        #expect(sut.repository.sharingChanges == [false])
        #expect(sut.viewModel.sharing == false)
    }
}

final class StubLocationSharingRepository: LocationSharingRepository, @unchecked Sendable {
    var friends: Result<FriendLocations, Error>
    var change: Result<Bool, Error>?
    var beforeFriends: (@Sendable () async -> Void)?
    var everyone: Result<EveryoneLocations, Error> = .success(EveryoneLocations(people: [], truncated: false))
    var beforeEveryone: (@Sendable () async -> Void)?
    private(set) var friendRequests = 0
    private(set) var everyoneRequests = 0
    private(set) var sharingChanges: [Bool] = []

    init(friends: Result<FriendLocations, Error> = .success(FriendLocations(sharing: false, friends: []))) {
        self.friends = friends
    }

    func friendLocations() async throws -> FriendLocations {
        friendRequests += 1
        let answer = friends
        await beforeFriends?()
        return try answer.get()
    }

    func setSharing(_ enabled: Bool) async throws -> Bool {
        sharingChanges.append(enabled)
        if let change { return try change.get() }
        return enabled
    }

    func everyoneLocations() async throws -> EveryoneLocations {
        everyoneRequests += 1
        let answer = everyone
        await beforeEveryone?()
        return try answer.get()
    }
}

private actor SharingGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }
}
