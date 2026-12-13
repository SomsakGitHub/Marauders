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
