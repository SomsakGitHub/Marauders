//
//  AppDependencyContainerWiringTests.swift
//  MaraudersTests
//

import CoreLocation
import Foundation
import Testing

@testable import Marauders

/// What the composition root hands to the screens whose real collaborators are Data types. Presentation cannot name
/// those types, so a screen left unwired would quietly do nothing instead of failing to compile.
@MainActor
struct AppDependencyContainerWiringTests {
    @Test func theUploadScreenChecksTheAudioOfAClipItPrepares() async throws {
        let clip = try TestFixtureFiles.temporaryToneFile()
        defer { try? FileManager.default.removeItem(at: clip) }
        let container = AppDependencyContainer(videoExporter: StubVideoExporter(result: .success(clip)))
        await container.uploadViewModel.prepare(sourceURL: clip)
        // Without the real inspector the assessment would stay `.unknown`.
        #expect(container.uploadViewModel.audioAssessment?.signal == .detected)
    }

    @Test func theLanguageModelsScreenReadsTheRealDetectionModel() async throws {
        let viewModel = AppDependencyContainer().languageModelsViewModel
        await viewModel.refresh()
        let detection = try #require(viewModel.detectionModels.first)
        // A manager that supports nothing answers `.unsupported`; the real one answers for the model store.
        let status = viewModel.status(of: detection)
        #expect(status == .installed || status == .notInstalled)
    }

    @Test func thePickerChecksWhichLanguagesThisIPhoneCanServe() {
        #expect(AppDependencyContainer().listeningLanguageAvailability is SystemListeningLanguageAvailability)
    }

    @Test func theFeedPlaysFromTheSessionCacheItStartsFrom() {
        // The feed screen builds its player from the media cache its view model carries. Without the shared session
        // cache there, clips the cache already holds would stream again.
        let cache = AppDependencyContainer().feedViewModel.mediaCache
        #expect((cache as? SessionFeedStartupCache) === FeedStartupCache.shared)
    }

    @Test func theFeedWaitsForTheLaunchLocationGateAndBuildingTheContainerAsksNothing() async throws {
        let manager = FakeLocationManager(authorizationStatus: .notDetermined)
        let gate = LaunchLocationGate(manager: manager, useUITestState: false)
        let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
        let container = AppDependencyContainer(feedRepository: repository, launchLocationGate: gate)
        #expect(manager.authorizationRequestCount == 0)
        #expect(manager.locationRequestCount == 0)
        let load = Task { await container.feedViewModel.loadIfNeeded() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(repository.fetchCount == 0)

        gate.refresh()
        manager.authorizationStatus = .authorizedWhenInUse
        manager.simulateAuthorizationChange()
        manager.simulateLocations([CLLocation(latitude: 13.756331, longitude: 100.501762)])
        await load.value

        #expect(repository.positions == [ViewerPosition(latitude: 13.76, longitude: 100.5)])
    }

    @Test func voiceChatRunsOnTheIPhonesOwnDevicesOutsideUITests() {
        // Presentation cannot name these types, so a screen wired to a double (or to nothing) would not fail to compile.
        // The test run is not a UI test, so the container builds the real recorder, writer-down, player, speaker and
        // voices, whatever launch arguments the run carries.
        let devices = makeContainerWithOwnDefaults().chatVoiceDevices

        #expect(devices.makeRecorder() is ChatVoiceRecorder)
        #expect(devices.transcriber is ChatVoiceTranscriber)
        #expect(devices.player is ChatVoicePlayer)
        #expect(devices.speaker is ChatSpeechSpeaker)
        #expect(devices.voices is SystemNarrationVoices)
    }

    @Test func theAuthViewModelIsGivenBothUploadHooks() {
        // Presentation cannot name the uploader, so a view model left without its hooks would sign out and sign in
        // without a word to it: the account's clip would stay on the phone, and another account's upload would stay
        // ready to be sent.
        let authViewModel = AppDependencyContainer().authViewModel
        #expect(authViewModel.discardUploadOnSignOut != nil)
        #expect(authViewModel.checkUploadOnSignIn != nil)
    }

    // MARK: - The stores the screens share

    /// A container whose language stores keep their choices in a suite of the test's own, never in the defaults the
    /// whole test run shares.
    private func makeContainerWithOwnDefaults() -> AppDependencyContainer {
        AppDependencyContainer(viewerDefaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
    }

    @Test func theListeningPickerAndTheStoreAreOneChoice() {
        let container = makeContainerWithOwnDefaults()
        #expect(container.listeningLanguagePicker.choose(.spanish))
        #expect(container.listeningLanguageStore.explicit == .spanish)
    }

    @Test func theLanguageModelsScreenFollowsTheContainersListeningChoice() {
        let container = makeContainerWithOwnDefaults()
        container.listeningLanguageStore.choose(.thai)
        #expect(
            container.languageModelsViewModel.translationModels.map(\.id)
                == LanguageModel.translationModels(for: [.thai]).map(\.id))
    }

    @Test func theListeningStoreReadsWhatTheContainersMemoRemembers() {
        let container = makeContainerWithOwnDefaults()
        let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
        #expect(container.listeningLanguageStore.declaredCode(for: clip) == nil)
        container.detectedLanguageMemo.remember("es", for: clip.id)
        #expect(container.listeningLanguageStore.declaredCode(for: clip) == "es")
    }

    @Test func aDubbingViewModelTheContainerMakesSharesTheContainersStores() {
        let container = makeContainerWithOwnDefaults()
        let model = container.makeDubbingViewModel()
        #expect(model.memo === container.detectedLanguageMemo)
        #expect(model.reports === container.dubbedAudioReportMemory)
        #expect(model.consent === container.languageDetectionConsent)
    }

    @Test func decliningTheDetectionModelIsRememberedByTheContainer() {
        let container = makeContainerWithOwnDefaults()
        #expect(!container.languageDetectionConsent.declined)
        container.makeDubbingViewModel().declineDetectionModel()
        #expect(container.languageDetectionConsent.declined)
    }

    @Test func nothingOneContainerRemembersReachesAnother() {
        let first = makeContainerWithOwnDefaults()
        let second = makeContainerWithOwnDefaults()
        first.languageDetectionConsent.decline()
        first.listeningLanguageStore.choose(.thai)
        #expect(!second.languageDetectionConsent.declined)
        #expect(second.listeningLanguageStore.explicit == nil)
    }

    // MARK: - The uploader's rejections

    /// A container over stores of the test's own and over `uploader`, never the Keychain or the process-wide uploader
    /// the whole test run shares.
    private func makeContainer(
        storage: SignOutSessionStorage = SignOutSessionStorage(),
        uploader: BackgroundClipUploader
    ) -> AppDependencyContainer {
        AppDependencyContainer(
            sessionStores: (session: storage, accessToken: storage, refreshToken: MemoryRefreshTokenStore()),
            clipUploader: uploader)
    }

    @Test func theUploadersRejectionsReachTheViewerOfTheContainerThatConnectedThem() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let token = UploaderKit.validToken()
        let storage = SignOutSessionStorage(userID: "user-1", accessToken: token)
        let kept = makeContainer(storage: storage, uploader: kit.uploader)
        await kept.connectUploaderRejections()

        // SwiftUI builds a container for every new root view and keeps only the first; the others are dropped.
        do { _ = makeContainer(uploader: kit.uploader) }
        await UploaderKit.settle()

        let report = try #require(await kit.uploader.rejectionReporter)
        await report(token)

        #expect(storage.accessToken == nil, "the viewer whose token the Worker rejected is signed out")
        #expect(storage.userID == nil)
        #expect(!kept.authViewModel.isSignedIn)
    }

    @Test func buildingAContainerConnectsNothingToTheUploader() async {
        let kit = UploaderKit()
        defer { kit.cleanUp() }

        _ = makeContainer(uploader: kit.uploader)
        await UploaderKit.settle()

        #expect(await kit.uploader.rejectionReporter == nil)
    }

    // MARK: - Deleting the account

    /// A container over a session of the test's own (a test user of the Simulator's debug sign in, who needs no Apple
    /// answer to be signed in), the test's own uploader and a repository that answers as the test says.
    private func makeSignedInContainer(
        deleting repository: AccountDeletionRepository, kit: UploaderKit
    ) async -> (container: AppDependencyContainer, storage: SignOutSessionStorage) {
        let storage = SignOutSessionStorage(userID: "dev:wiring", accessToken: UploaderKit.validToken())
        let container = AppDependencyContainer(
            accountDeletionRepository: repository,
            sessionStores: (session: storage, accessToken: storage, refreshToken: MemoryRefreshTokenStore()),
            clipUploader: kit.uploader)
        await container.authViewModel.restoreSession()
        return (container, storage)
    }

    @Test func finishingADeletionSignsTheContainersViewerOut() async {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let repository = StubAccountDeletionRepository()
        let (container, storage) = await makeSignedInContainer(deleting: repository, kit: kit)
        #expect(container.authViewModel.isSignedIn, "the viewer is signed in before the deletion")

        await container.accountDeletionViewModel.delete(authorizationCode: "code-1")

        #expect(repository.codes == ["code-1"])
        #expect(container.accountDeletionViewModel.phase == .deleted)
        // Presentation cannot name the container's stores: a view model left without its callback would show the
        // confirmation of a deleted account to a viewer who is still signed in to it.
        #expect(storage.accessToken == nil)
        #expect(storage.userID == nil)
        #expect(!container.authViewModel.isSignedIn)
    }

    @Test func aFailedDeletionKeepsTheSession() async {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let repository = StubAccountDeletionRepository()
        let reason = AccountDeletionError.couldNotFinish
        repository.failure = reason
        let (container, storage) = await makeSignedInContainer(deleting: repository, kit: kit)

        await container.accountDeletionViewModel.delete(authorizationCode: "code-1")

        #expect(container.accountDeletionViewModel.phase == .failed(reason.errorDescription ?? ""))
        #expect(storage.accessToken != nil)
        #expect(storage.userID == "dev:wiring")
        #expect(container.authViewModel.isSignedIn)
    }

    @Test func theDeletionClearsThePersonalFeedCache() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        // The cache the container's feed starts from lives in the Caches folder of this app, so a deletion that did not
        // reach it would leave on the phone what the deleted account saw. A marker stands for one of its clips.
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "PersonalFeedStartup-v2", directoryHint: .isDirectory)
        let marker = folder.appending(path: "marker-\(UUID().uuidString).mp4")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: marker)
        defer { try? FileManager.default.removeItem(at: marker) }
        let (container, _) = await makeSignedInContainer(deleting: StubAccountDeletionRepository(), kit: kit)
        #expect(FileManager.default.fileExists(atPath: marker.path), "the marker is there before the deletion")

        await container.accountDeletionViewModel.delete(authorizationCode: "code-1")

        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    // MARK: - Reporting and blocking

    /// A container over report and block repositories of the test's own (and defaults of its own), so what a screen sends
    /// through the container's moderation view model can be seen reaching them.
    private func makeModerationContainer(
        reports: StubReportRepository = StubReportRepository(),
        blocks: StubUserBlockRepository = StubUserBlockRepository()
    ) -> AppDependencyContainer {
        AppDependencyContainer(
            reportRepository: reports, userBlockRepository: blocks,
            viewerDefaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
    }

    @Test func aBlockThroughTheContainersModerationViewModelReachesTheBlockRepository() async {
        let blocks = StubUserBlockRepository()
        let container = makeModerationContainer(blocks: blocks)

        let outcome = await container.moderationViewModel.block(handle: "@alice")

        #expect(outcome != nil)
        #expect(blocks.setCalls.map(\.blocked) == [true])
        #expect(blocks.setCalls.map(\.handle) == ["@alice"])
        // The set of handles the container keeps is the one the view model writes, which the lists will read.
        #expect(container.blockedHandles.isHidden("@alice"))
    }

    @Test func aReportThroughTheContainersModerationViewModelReachesTheReportRepository() async {
        let reports = StubReportRepository()
        let blocks = StubUserBlockRepository()
        let container = makeModerationContainer(reports: reports, blocks: blocks)
        let commentID = UUID()
        let sheet = container.moderationViewModel.makeReportViewModel(
            for: ReportRoute(target: .comment(commentID), ownerHandle: "@alice"))
        sheet.reason = .spam

        await sheet.send()

        #expect(reports.submissions.map(\.target) == [.comment(commentID)])
        #expect(blocks.setCalls.isEmpty, "a report goes to the report repository only")
        #expect(container.moderationViewModel.banner != nil)
    }

    // MARK: - What a report or a block takes off the screens

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// A gate that has answered, as the real one has by the time anything on screen can reach the feed. The feed asks the
    /// gate before every load and reload, and a gate nobody refreshes never answers.
    private func makeAnsweredGate() -> LaunchLocationGate {
        LaunchLocationGate(
            manager: FakeLocationManager(authorizationStatus: .authorizedWhenInUse), useUITestState: true,
            launchArguments: [])
    }

    /// A container whose feed, friend pins and follow lists are answered by the test's own stubs (the feed's being its
    /// own is also what leaves it without the phone's saved clips), whose gate has answered, and whose defaults are its
    /// own.
    private func makeScreensContainer(
        feed: [FeedVideo] = [], friends: [FriendLocation] = [], followList: [FollowListEntry] = []
    ) -> AppDependencyContainer {
        AppDependencyContainer(
            feedRepository: RecordingFeedRepository(result: .success(FeedPage(items: feed, hasMore: false))),
            locationSharingRepository: StubLocationSharingRepository(
                friends: .success(FriendLocations(sharing: true, friends: friends))),
            followListRepository: StubFollowListRepository(
                fetchResults: [.success(FollowListPage(entries: followList, nextCursor: nil))]),
            launchLocationGate: makeAnsweredGate(),
            viewerDefaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
    }

    private func clip(_ name: String, by author: String) -> FeedVideo {
        FeedVideo(
            streamURL: URL(string: "https://example.com/\(name).mp4")!, latitude: 1, longitude: 2, authorName: author)
    }

    @Test func aClipTheModerationViewModelHidesLeavesTheFeedAndTheMap() async {
        let hidden = clip("hidden", by: "@alice")
        let kept = clip("kept", by: "@alice")
        let container = makeScreensContainer(feed: [hidden, kept])
        await container.feedViewModel.reload()
        await container.feedViewModel.loadMapClips(country: nil)
        #expect(container.feedViewModel.videos.map(\.id) == [hidden.id, kept.id])

        container.moderationViewModel.apply(ModerationOutcome(effects: [.clip(hidden.id)], banner: "Hidden"))
        await waitUntil { container.feedViewModel.videos.map(\.id) == [kept.id] }

        // That clip only: the same person's other clip stays until they are blocked.
        #expect(container.feedViewModel.videos.map(\.id) == [kept.id])
        #expect(container.feedViewModel.mapFilteredClips.map(\.id) == [kept.id])
        #expect(!container.blockedHandles.isHidden("@alice"))
    }

    @Test func aPersonTheModerationViewModelBlocksLeavesTheFeedTheMapAndTheFriendPins() async throws {
        let alicesFirst = clip("a1", by: "@alice")
        let bobs = clip("b1", by: "@bob")
        let alicesSecond = clip("a2", by: "@alice")
        let alicePin = FriendLocation(
            handle: "@alice", avatarURL: nil, latitude: 13.76, longitude: 100.51, updatedAt: nil)
        let bobPin = FriendLocation(handle: "@bob", avatarURL: nil, latitude: 13.75, longitude: 100.5, updatedAt: nil)
        let container = makeScreensContainer(feed: [alicesFirst, bobs, alicesSecond], friends: [alicePin, bobPin])
        // `refresh()` tells the process-wide monitor that the viewer shares, and that is kept in the app's own defaults.
        let sharingKey = BackgroundLocationMonitor.sharingKey
        let savedChoice = UserDefaults.standard.object(forKey: sharingKey)
        defer {
            container.friendLocationsViewModel.reset(signedOut: true)
            if let savedChoice {
                UserDefaults.standard.set(savedChoice, forKey: sharingKey)
            } else {
                UserDefaults.standard.removeObject(forKey: sharingKey)
            }
        }
        await container.feedViewModel.reload()
        await container.feedViewModel.loadMapClips(country: nil)
        await container.friendLocationsViewModel.refresh()
        try #require(container.friendLocationsViewModel.friends == [alicePin, bobPin])

        container.moderationViewModel.apply(ModerationOutcome(effects: [.account("@Alice")], banner: "Blocked"))
        await waitUntil {
            container.feedViewModel.videos.count == 1 && container.friendLocationsViewModel.friends.count == 1
        }

        #expect(container.feedViewModel.videos.map(\.id) == [bobs.id])
        #expect(container.feedViewModel.mapFilteredClips.map(\.id) == [bobs.id])
        #expect(container.friendLocationsViewModel.friends == [bobPin])
        #expect(container.blockedHandles.isHidden("@alice"))
    }

    @Test func aFollowListTheContainerMakesLeavesOutWhomTheViewerBlocks() async {
        let bob = FollowListEntry(handle: "@bob", avatarURL: nil, followedByViewer: false, isViewer: false)
        let carol = FollowListEntry(handle: "@carol", avatarURL: nil, followedByViewer: false, isViewer: false)
        let container = makeScreensContainer(followList: [bob, carol])
        let list = container.makeFollowListViewModel(handle: "@alice", kind: .followers)
        await list.loadIfNeeded()
        #expect(list.visibleEntries == [bob, carol])

        container.moderationViewModel.apply(ModerationOutcome(effects: [.account("@bob")], banner: "Blocked"))

        #expect(list.visibleEntries == [carol])
    }

    // MARK: - Push notifications

    /// A device token of the shape of an iPhone's, and an Apple user id of the shape of a real one.
    private static let pushToken = "ab12cd34ef56ab78cd90ef12ab34cd56ef78ab90cd12ef34ab56cd78ef90ab12"
    private static let appleUserID = "001234.0a1b2c3d4e5f60718293a4b5c6d7e8f9.1234"

    /// A container over a saved session of the test's own, a Worker and an iPhone that are doubles, and an inbox of its
    /// own: nothing reaches the Keychain, the app's defaults, the shared inbox, the process-wide uploader or a URL.
    private func makePushContainer(
        repository: RecordingPushDeviceRepository, system: FakePushDeviceSystem, events: PushEvents = PushEvents(),
        storage: SignOutSessionStorage, kit: UploaderKit
    ) -> AppDependencyContainer {
        AppDependencyContainer(
            pushDeviceRepository: repository, pushSystem: system, pushEvents: events,
            sessionStores: (session: storage, accessToken: storage, refreshToken: MemoryRefreshTokenStore()),
            clipUploader: kit.uploader, viewerDefaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
    }

    @Test func signOutRemovesThePhoneThroughTheInjectedRepository() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let repository = RecordingPushDeviceRepository()
        let system = FakePushDeviceSystem(
            registration: PushRegistration(token: Self.pushToken, accountKey: "account-key"))
        let storage = SignOutSessionStorage(userID: Self.appleUserID, accessToken: UploaderKit.validToken())
        let container = makePushContainer(repository: repository, system: system, storage: storage, kit: kit)

        // Presentation cannot name the use case, so a view model left without its hook would sign out and leave the
        // phone's token on the Worker for the account that signed out. It is set before the first session restore.
        let hook = try #require(container.authViewModel.removePushDeviceOnSignOut)
        let outcome = await hook.execute(within: .seconds(30))

        #expect(outcome == .removed)
        #expect(repository.calls == [.unregister(token: Self.pushToken)])
        #expect(system.registration == nil, "and the phone forgets it")
    }

    /// The registration is what the Worker last accepted, kept under a key of the account. The Apple user id is the one
    /// thing that identifies a person across apps, so it is hashed before it reaches the registration, which the phone
    /// keeps and a log may show: 64 lowercase hexadecimal characters, never the id.
    @Test func theAccountKeyThePhoneRegistersUnderIsAHashNotTheAppleId() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let repository = RecordingPushDeviceRepository()
        let system = FakePushDeviceSystem(registration: nil)
        let events = PushEvents()
        let storage = SignOutSessionStorage(userID: Self.appleUserID, accessToken: UploaderKit.validToken())
        let container = makePushContainer(
            repository: repository, system: system, events: events, storage: storage, kit: kit)

        events.receive(deviceToken: Self.pushToken)
        #expect(
            container.pushNotifications.deviceToken == Self.pushToken,
            "the view model reads the inbox the container was given")
        await container.pushNotifications.deviceTokenArrived()

        let registration = try #require(system.registration, "the token was put and remembered")
        #expect(repository.calls == [.register(token: Self.pushToken, environment: .sandbox)])
        #expect(registration.token == Self.pushToken)
        #expect(registration.accountKey.count == 64)
        #expect(registration.accountKey.allSatisfy { "0123456789abcdef".contains($0) }, "lowercase hexadecimal")
        #expect(!registration.accountKey.contains(Self.appleUserID))
        #expect(registration.accountKey != Self.appleUserID)
        #expect(
            registration.accountKey == PushRegistrar.accountKey(forUserID: Self.appleUserID),
            "the hash of the id the saved session holds")
    }

    /// The sign-out hook and the registration rules read and write one registration. A hook given an iPhone of its own
    /// would find nothing to take back, and the account that signed out would go on getting notices on this phone.
    @Test func theSignOutHookSharesTheSystemWithTheRegisterUseCase() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let repository = RecordingPushDeviceRepository()
        let system = FakePushDeviceSystem(environment: .production, registration: nil)
        let events = PushEvents()
        let storage = SignOutSessionStorage(userID: Self.appleUserID, accessToken: UploaderKit.validToken())
        let container = makePushContainer(
            repository: repository, system: system, events: events, storage: storage, kit: kit)
        events.receive(deviceToken: Self.pushToken)
        await container.pushNotifications.deviceTokenArrived()
        try #require(system.registration != nil, "the registration rules wrote the registration")

        let hook = try #require(container.authViewModel.removePushDeviceOnSignOut)
        let outcome = await hook.execute(within: .seconds(30))

        #expect(outcome == .removed, "the hook found the token the registration rules put")
        #expect(
            repository.calls == [
                .register(token: Self.pushToken, environment: .production), .unregister(token: Self.pushToken),
            ])
        #expect(system.registration == nil)
    }

    /// What this launch has put on the Worker is one memory: the registration rules write and read it, the sign-out
    /// removal clears it, and so does an ended session through the view model's own forgetting. Each of the three reaches
    /// it through the one phone the container was given. One that was given a phone of its own would leave a put
    /// remembered that its account no longer has, and the same account signing in again would find its token skipped.
    @Test func theRegisterRulesTheSignOutRemovalAndAnEndedSessionShareOneMemoryOfThisLaunchsPut() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let repository = RecordingPushDeviceRepository()
        let system = FakePushDeviceSystem(registration: nil)
        let events = PushEvents()
        let accessToken = UploaderKit.validToken()
        let storage = SignOutSessionStorage(userID: Self.appleUserID, accessToken: accessToken)
        let container = makePushContainer(
            repository: repository, system: system, events: events, storage: storage, kit: kit)
        events.receive(deviceToken: Self.pushToken)
        let put: RecordingPushDeviceRepository.Call = .register(token: Self.pushToken, environment: .sandbox)
        let removal: RecordingPushDeviceRepository.Call = .unregister(token: Self.pushToken)

        // The registration rules write it, and read it: the second delivery of the token puts nothing.
        await container.pushNotifications.deviceTokenArrived()
        await container.pushNotifications.deviceTokenArrived()
        #expect(repository.calls == [put], "one put in all")
        try #require(system.registrationPutThisLaunch != nil, "the registration rules wrote it")

        // The sign-out removal clears it: the same token is put again.
        let hook = try #require(container.authViewModel.removePushDeviceOnSignOut)
        let outcome = await hook.execute(within: .seconds(30))
        #expect(outcome == .removed)
        #expect(system.registrationPutThisLaunch == nil, "the removal cleared it")
        await container.pushNotifications.deviceTokenArrived()
        #expect(repository.calls == [put, removal, put], "and the registration rules put the token again")

        // An ended session clears it through the view model's forgetting, which asks the Worker nothing.
        try #require(system.registrationPutThisLaunch != nil)
        container.authViewModel.handleRejectedAccessToken(accessToken)
        #expect(system.registrationPutThisLaunch == nil, "the ended session cleared it")
        #expect(system.registration == nil)
        #expect(repository.calls == [put, removal, put], "and the Worker was asked nothing")
    }

    /// Read from the saved session each time it is needed, never once when the container is made: a viewer who signs in
    /// after the app opened is the account the token is put under, and nobody signed in puts nothing.
    @Test func theAccountIsReadFromTheSavedSessionEachTimeItIsNeeded() async {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let repository = RecordingPushDeviceRepository()
        let system = FakePushDeviceSystem(registration: nil)
        let events = PushEvents()
        let storage = SignOutSessionStorage(accessToken: UploaderKit.validToken())
        let container = makePushContainer(
            repository: repository, system: system, events: events, storage: storage, kit: kit)
        events.receive(deviceToken: Self.pushToken)

        await container.pushNotifications.deviceTokenArrived()

        #expect(repository.calls.isEmpty, "nobody is signed in, so nothing is put")
        #expect(system.registration == nil)

        storage.userID = Self.appleUserID
        await container.pushNotifications.deviceTokenArrived()

        #expect(repository.calls == [.register(token: Self.pushToken, environment: .sandbox)])
        #expect(system.registration?.accountKey == PushRegistrar.accountKey(forUserID: Self.appleUserID))

        storage.userID = nil
        events.receive(deviceToken: String(Self.pushToken.reversed()))
        await container.pushNotifications.deviceTokenArrived()

        #expect(repository.calls.count == 1, "signed out again, nothing more is put")
    }
}

/// A deletion that succeeds, or fails the way the test says; it remembers the codes it was asked with.
private final class StubAccountDeletionRepository: AccountDeletionRepository, @unchecked Sendable {
    private(set) var codes: [String?] = []
    var failure: Error?

    func deleteAccount(authorizationCode: String?) async throws {
        codes.append(authorizationCode)
        if let failure { throw failure }
    }
}
