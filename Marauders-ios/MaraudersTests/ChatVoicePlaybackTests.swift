//
//  ChatVoicePlaybackTests.swift
//  Marauders
//

import Foundation
import Observation
import Testing

@testable import Marauders

/// The playback of voice messages over a fake player, a fake download and a fake clock for the progress.
///
/// What these tests guard most is the state machine: one state per message id, one message at a time, and a result that
/// arrives late (a download that finishes after the person started another message, stopped, left the conversation or
/// signed out) changing nothing. So each of those is checked against the FINAL state of every message, the exact calls
/// the player got, the folder of the cache and the number of downloads, not only against "something was called".
///
/// Nothing here plays a sound or waits for a real clock: the progress sampler sleeps through `FakeTicker`, which the test
/// moves one tick at a time.
///
/// A class, so each test's own cache folder is removed after it. A test that waits for ever fails after a minute.
@MainActor
@Suite(.timeLimit(.minutes(1)))
final class ChatVoicePlaybackTests {
    // MARK: - The rig

    private let root = FileManager.default.temporaryDirectory.appending(
        path: "ChatVoicePlaybackTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let handle = "@friend"
    private let interval = Duration.milliseconds(100)
    private let player = FakeVoicePlayer()
    private let coordinator = ChatAudioCoordinator()
    private let ticker = FakeTicker()
    private let downloads = VoiceDownloads()
    /// Two messages of the conversation, and a key for an outbox file.
    private let a = UUID()
    private let b = UUID()
    private let outboxKey = UUID()
    private lazy var playback: ChatVoicePlayback = makePlayback()

    private var cacheDirectory: URL { root.appending(path: "chat-voice", directoryHint: .isDirectory) }
    private var cache: ChatVoiceCache { ChatVoiceCache(directory: cacheDirectory) }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func makePlayback(downloads: VoiceDownloads? = nil) -> ChatVoicePlayback {
        let ticker = ticker
        return ChatVoicePlayback(
            player: player, cache: cache,
            fetch: FetchChatVoiceAudioUseCase(repository: downloads ?? self.downloads), coordinator: coordinator,
            sampleInterval: interval, sleep: { try await ticker.sleep($0) })
    }

    private func state(_ id: UUID) -> ChatVoicePlayback.State {
        playback.state(for: id)
    }

    /// The person taps the message's Play button, and the test waits for everything that does.
    private func tap(_ id: UUID, durationMs: Int = 12_000) async {
        await playback.toggle(messageID: id, handle: handle, durationMs: durationMs)
    }

    /// The same tap, without waiting: for a download that a test holds.
    private func tapWithoutWaiting(_ id: UUID, durationMs: Int = 12_000) -> Task<Void, Never> {
        let playback = playback
        let handle = handle
        return Task { await playback.toggle(messageID: id, handle: handle, durationMs: durationMs) }
    }

    /// What `cache.url(forMessage:)` says for the message: the file the player is asked to play.
    private func file(_ id: UUID) -> URL {
        cache.url(forMessage: id)
    }

    private func cachedNames() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path)) ?? []).sorted()
    }

    /// A recording the outbox holds, outside the cache.
    private func makeOutboxFile() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "recording.m4a")
        try Data("a recording".utf8).write(to: url)
        return url
    }

    /// Lets the main actor run what is queued until `condition` holds, a bounded number of times, so a test that is
    /// wrong fails instead of hanging.
    private func waitUntil(_ what: String, _ condition: () async -> Bool) async {
        for _ in 0..<5_000 {
            if await condition() { return }
            await Task.yield()
        }
        Issue.record("Never happened: \(what)")
    }

    private func waitForRequests(_ count: Int) async {
        await waitUntil("\(count) download(s) asked for") { downloads.requests.count >= count }
    }

    /// Lets the main actor run what is queued, a fixed number of times: for what must NOT happen, which no condition
    /// can be waited for.
    private func settle() async {
        for _ in 0..<200 {
            await Task.yield()
        }
    }

    // MARK: - Playing

    @Test func theFirstToggleDownloadsOnceStoresTheFileAndPlaysIt() async throws {
        #expect(state(a) == .idle)

        await tap(a)

        #expect(downloads.requests == [a])
        #expect(downloads.handles == [handle])
        #expect(cache.contains(a))
        #expect(try Data(contentsOf: file(a)) == VoiceDownloads.audio(of: a))
        #expect(player.calls == [.play(file(a))])
        #expect(state(a) == .playing(progress: 0))
        #expect(state(b) == .idle)
    }

    @Test func whileTheAudioIsOnItsWayTheMessageIsLoading() async {
        downloads.hold(a)

        let first = tapWithoutWaiting(a)
        await waitForRequests(1)

        #expect(state(a) == .loading)
        #expect(player.calls.isEmpty)
        #expect(!cache.contains(a))
        // The output is the message's from the tap on, so nothing else can start under it.
        #expect(coordinator.current == .voiceMessage)

        downloads.release(a)
        await first.value
        #expect(state(a) == .playing(progress: 0))
        #expect(player.calls == [.play(file(a))])
    }

    @Test func aSecondToggleOnAPlayingMessagePausesAndTheNextResumes() async {
        await tap(a)
        player.currentTimeMs = 6_000

        await tap(a)
        #expect(state(a) == .paused(progress: 0.5))
        #expect(player.calls == [.play(file(a)), .pause])

        await tap(a)
        #expect(state(a) == .playing(progress: 0.5))
        #expect(player.calls == [.play(file(a)), .pause, .resume])
        #expect(downloads.requests == [a])
    }

    @Test func aSecondPlayOfTheSameMessageDoesNotDownload() async {
        await tap(a)
        player.finish()
        #expect(state(a) == .idle)

        await tap(a)

        #expect(downloads.requests == [a])
        #expect(player.calls == [.play(file(a)), .play(file(a))])
        #expect(state(a) == .playing(progress: 0))
    }

    /// The system may purge `Caches` at any time: a message whose file is gone is simply downloaded again.
    @Test func aCachedFileThatWasPurgedDownloadsAgain() async throws {
        await tap(a)
        player.finish()
        try FileManager.default.removeItem(at: file(a))
        #expect(!cache.contains(a))

        await tap(a)

        #expect(downloads.requests == [a, a])
        #expect(cache.contains(a))
        #expect(try Data(contentsOf: file(a)) == VoiceDownloads.audio(of: a))
        #expect(player.calls == [.play(file(a)), .play(file(a))])
        #expect(state(a) == .playing(progress: 0))
    }

    @Test func aFailedDownloadIsFailedAndANewTapRetries() async {
        downloads.fail(a)

        await tap(a)

        #expect(state(a) == .failed)
        #expect(player.calls.isEmpty)
        #expect(!cache.contains(a))
        #expect(coordinator.current == nil)

        downloads.recover(a)
        await tap(a)

        #expect(downloads.requests == [a, a])
        #expect(state(a) == .playing(progress: 0))
        #expect(player.calls == [.play(file(a))])
    }

    /// The download came, but the cache cannot keep it (a file sits where its folder should be): there is nothing to
    /// play, and the next tap tries again.
    @Test func aDownloadThatCannotBeStoredIsFailed() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("in the way".utf8).write(to: cacheDirectory)

        await tap(a)

        #expect(state(a) == .failed)
        #expect(player.calls.isEmpty)
        #expect(coordinator.current == nil)
    }

    /// A copy the player cannot play is thrown away, so that the retry brings a new one instead of failing on the same
    /// bytes for good.
    @Test func aCachedFileThePlayerCannotPlayIsDiscardedAndTheRetryDownloadsAgain() async {
        player.refusesToPlay = true

        await tap(a)

        #expect(state(a) == .failed)
        #expect(player.calls == [.play(file(a))])
        #expect(!cache.contains(a))
        #expect(coordinator.current == nil)

        player.refusesToPlay = false
        await tap(a)

        #expect(downloads.requests == [a, a])
        #expect(state(a) == .playing(progress: 0))
    }

    // MARK: - One message at a time

    /// R24: a message that starts while another plays stops it. There is one player and no seeking, so the first one
    /// cannot be resumed in place afterwards: it goes back to the start.
    @Test func startingAnotherMessageReturnsThePlayingOneToIdle() async {
        await tap(a)
        await ticker.untilSleeping()

        await tap(b)

        #expect(state(a) == .idle)
        #expect(state(b) == .playing(progress: 0))
        #expect(player.calls == [.play(file(a)), .stop, .play(file(b))])
        #expect(downloads.requests == [a, b])
        // The first message's sampler is gone, the second one's runs.
        await waitUntil("only the second message's sampler is left") { ticker.started == 2 && ticker.sleeping == 1 }
        #expect(ticker.sleeping == 1)
    }

    @Test func startingAnotherMessageReturnsAPausedOneToIdleToo() async {
        await tap(a)
        player.currentTimeMs = 6_000
        await tap(a)
        #expect(state(a) == .paused(progress: 0.5))

        await tap(b)

        #expect(state(a) == .idle)
        #expect(state(b) == .playing(progress: 0))
        #expect(player.calls == [.play(file(a)), .pause, .stop, .play(file(b))])
    }

    /// The message that was cut off starts from the beginning when it is tapped again.
    @Test func aMessageThatWasCutOffPlaysFromTheStartWithoutANewDownload() async {
        await tap(a)
        await tap(b)

        await tap(a)

        #expect(state(a) == .playing(progress: 0))
        #expect(state(b) == .idle)
        #expect(player.calls == [.play(file(a)), .stop, .play(file(b)), .stop, .play(file(a))])
        #expect(downloads.requests == [a, b])
    }

    @Test func startingAnotherMessageWhileOneLoadsLeavesTheLoadingOneIdleAndItsLateAudioChangesNothing() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)
        #expect(state(a) == .loading)

        await tap(b)

        #expect(state(a) == .idle)
        #expect(state(b) == .playing(progress: 0))
        #expect(player.calls == [.play(file(b))])

        // The first message's audio arrives after all that.
        downloads.release(a)
        await first.value

        #expect(state(a) == .idle)
        #expect(state(b) == .playing(progress: 0))
        #expect(player.calls == [.play(file(b))])
        #expect(!cache.contains(a))
        #expect(cachedNames() == [file(b).lastPathComponent])
        #expect(coordinator.current == .voiceMessage)
    }

    @Test func aTapWhileLoadingDoesNothing() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)

        // A tap that does nothing returns at once. These taps do not wait: one that wrongly starts a second
        // download would wait for the one nobody releases, and the checks below must fail, not the run hang.
        let second = tapWithoutWaiting(a)
        let third = tapWithoutWaiting(a)
        await settle()

        #expect(state(a) == .loading)
        #expect(downloads.requests == [a])
        #expect(player.calls.isEmpty)

        downloads.release(a)
        await first.value
        await second.value
        await third.value

        #expect(downloads.requests == [a])
        #expect(player.calls == [.play(file(a))])
        #expect(state(a) == .playing(progress: 0))
    }

    /// A message the person taps again after stopping it, while the first download is still out: the first download's
    /// answer must not start a second play on top of the new one.
    @Test func aStaleDownloadOfTheSameMessageDoesNotPlayAgainAfterTheNewTap() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)
        playback.stop()
        #expect(state(a) == .idle)

        let second = tapWithoutWaiting(a)
        await waitForRequests(2)
        #expect(state(a) == .loading)

        downloads.release(a)
        await first.value
        await second.value

        #expect(state(a) == .playing(progress: 0))
        #expect(player.calls == [.play(file(a))])
        #expect(downloads.requests == [a, a])
    }

    // MARK: - A download that is not wanted any more

    @Test func aDownloadThatFinishesAfterStopNeitherPlaysNorStores() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)

        playback.stop()
        #expect(state(a) == .idle)
        downloads.release(a)
        await first.value

        #expect(state(a) == .idle)
        #expect(player.calls.isEmpty)
        #expect(!cache.contains(a))
        #expect(cachedNames().isEmpty)
        #expect(coordinator.current == nil)
    }

    /// Sign-out clears the cache, and a download that is still out must not fill it again: a private conversation's
    /// audio must not outlive the session.
    @Test func aDownloadThatFinishesAfterResetNeitherPlaysNorStores() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)

        playback.reset()
        downloads.release(a)
        await first.value

        #expect(state(a) == .idle)
        #expect(player.calls.isEmpty)
        #expect(cachedNames().isEmpty)
        #expect(coordinator.current == nil)
    }

    @Test func aDownloadThatFinishesAfterTheConversationWasLeftNeitherPlaysNorStores() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)

        coordinator.stopAll()
        downloads.release(a)
        await first.value

        #expect(state(a) == .idle)
        #expect(player.calls.isEmpty)
        #expect(cachedNames().isEmpty)
    }

    /// The answer of a download that failed after the person moved on does not mark the message failed.
    @Test func aDownloadThatFailsAfterStopLeavesTheMessageIdle() async {
        downloads.hold(a)
        downloads.fail(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)

        playback.stop()
        downloads.release(a)
        await first.value

        #expect(state(a) == .idle)
    }

    /// An abandoned download is cancelled too, not only ignored, so it stops using the network.
    @Test func anAbandonedDownloadIsCancelled() async {
        let cooperative = VoiceDownloads(honorsCancellation: true)
        let playback = makePlayback(downloads: cooperative)
        let a = a
        let handle = handle
        cooperative.hold(a)
        let first = Task { await playback.toggle(messageID: a, handle: handle, durationMs: 12_000) }
        await waitUntil("a download asked for") { cooperative.requests.count == 1 }

        playback.stop()

        // The download stops by itself when its task is cancelled, and the tap then returns. If the playback did not
        // cancel it, the download would hold forever: so release it after the wait, and a regression fails the check
        // below instead of leaving the tap, and the test, waiting for ever.
        await waitUntil("the download noticed") { cooperative.cancelled == 1 }
        cooperative.release(a)
        await first.value

        #expect(cooperative.cancelled == 1)
        #expect(playback.state(for: a) == .idle)
        #expect(player.calls.isEmpty)
        #expect(cachedNames().isEmpty)
    }

    // MARK: - Finishing, stopping, resetting

    @Test func finishingReturnsToIdleAndFreesTheOutput() async {
        await tap(a)
        #expect(coordinator.current == .voiceMessage)

        player.finish()

        #expect(state(a) == .idle)
        #expect(coordinator.current == nil)
        // The file ended on its own: nothing more is asked of the player.
        #expect(player.calls == [.play(file(a))])
        await ticker.untilIdle()
    }

    /// R97: a call, Siri, the app leaving the screen or the headphones taken away end the message through the REAL player
    /// (over a fake engine and session): the bubble is idle, its sampler stops and the output is free.
    @Test(arguments: ChatVoicePlayerTests.SystemEnd.allCases)
    func aSystemEndOfThePlayerReturnsTheMessageToIdleStopsTheSamplerAndFreesTheOutput(
        _ end: ChatVoicePlayerTests.SystemEnd
    ) async throws {
        let log = ChatVoicePlayerTests.EventLog()
        let engines = ChatVoicePlayerTests.Engines(log: log)
        let center = ChatVoiceRecorderTests.RecordingNotificationCenter()
        let player = ChatVoicePlayer(
            audioSession: ChatVoicePlayerTests.FakeSession(log: log), makeEngine: { try engines.make($0) },
            notificationCenter: center, notificationQueue: nil)
        let ticker = ticker
        let playback = ChatVoicePlayback(
            player: player, cache: cache, fetch: FetchChatVoiceAudioUseCase(repository: downloads),
            coordinator: coordinator, sampleInterval: interval, sleep: { try await ticker.sleep($0) })
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        await ticker.untilSleeping()
        try #require(playback.state(for: a) == .playing(progress: 0))
        try #require(coordinator.current == .voiceMessage)

        end.post(on: center)

        #expect(playback.state(for: a) == .idle)
        #expect(coordinator.current == nil)
        await ticker.untilIdle()
        #expect(ticker.sleeping == 0)
        #expect(center.observerCount == 0)
    }

    /// The player cannot resume the file, ends it, and says so before `resume` returns: the playback must not write
    /// `.playing` over that.
    @Test func aFileThatCannotBeResumedEndsAndIsNotBroughtBackToPlaying() async {
        await tap(a)
        await ticker.untilSleeping()
        await tap(a)
        #expect(state(a) == .paused(progress: 0))
        player.endsOnResume = true

        await tap(a)

        #expect(state(a) == .idle)
        #expect(coordinator.current == nil)
        #expect(player.calls == [.play(file(a)), .pause, .resume])
        await ticker.untilIdle()
        #expect(ticker.sleeping == 0)
    }

    @Test func aFinishWithNothingPlayingChangesNothing() {
        // The playback exists, and has attached itself to the player, once its state is read.
        #expect(state(a) == .idle)

        player.finish()

        #expect(state(a) == .idle)
        #expect(player.calls.isEmpty)
        #expect(coordinator.current == nil)
    }

    @Test func stopReturnsTheCurrentMessageToIdleAndKeepsAFailedOneFailed() async {
        downloads.fail(b)
        await tap(b)
        await tap(a)
        #expect(state(b) == .failed)

        playback.stop()

        #expect(state(a) == .idle)
        #expect(state(b) == .failed)
        #expect(player.calls == [.play(file(a)), .stop])
        #expect(coordinator.current == nil)
        await ticker.untilIdle()
    }

    @Test func stopWithNothingPlayingDoesNothing() {
        playback.stop()
        playback.stop()

        #expect(player.calls.isEmpty)
        #expect(state(a) == .idle)
    }

    @Test func stopOfAPausedMessageStopsThePlayer() async {
        await tap(a)
        await tap(a)
        #expect(state(a) == .paused(progress: 0))

        playback.stop()

        #expect(state(a) == .idle)
        #expect(player.calls == [.play(file(a)), .pause, .stop])
    }

    @Test func resetStopsPlaybackClearsEveryStateAndEmptiesTheCache() async {
        downloads.fail(b)
        await tap(b)
        await tap(a)
        #expect(state(b) == .failed)
        #expect(cache.contains(a))

        playback.reset()

        #expect(state(a) == .idle)
        #expect(state(b) == .idle)
        #expect(player.calls == [.play(file(a)), .stop])
        #expect(cachedNames().isEmpty)
        #expect(coordinator.current == nil)
        await ticker.untilIdle()

        // What was cached is downloaded again.
        downloads.recover(b)
        await tap(a)
        #expect(downloads.requests == [b, a, a])
    }

    @Test func resetWithNothingPlayingStillEmptiesTheCache() throws {
        try cache.store(Data("left from before".utf8), forMessage: a)

        playback.reset()

        #expect(cachedNames().isEmpty)
        #expect(player.calls.isEmpty)
    }

    // MARK: - An outbox file

    @Test func anOutboxFilePlaysWithoutADownload() async throws {
        let recording = try makeOutboxFile()

        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 3_000)

        #expect(downloads.requests.isEmpty)
        #expect(player.calls == [.play(recording)])
        #expect(state(outboxKey) == .playing(progress: 0))
        #expect(!cache.contains(outboxKey))
        #expect(coordinator.current == .voiceMessage)
    }

    @Test func anOutboxFileIsPausedAndResumedByTheSameKey() async throws {
        let recording = try makeOutboxFile()
        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 4_000)
        player.currentTimeMs = 1_000

        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 4_000)
        #expect(state(outboxKey) == .paused(progress: 0.25))

        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 4_000)
        #expect(state(outboxKey) == .playing(progress: 0.25))
        #expect(player.calls == [.play(recording), .pause, .resume])
    }

    @Test func anOutboxFileThatEndsReturnsToIdleAndIsNeverDeleted() async throws {
        let recording = try makeOutboxFile()
        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 3_000)

        player.finish()

        #expect(state(outboxKey) == .idle)
        #expect(FileManager.default.fileExists(atPath: recording.path))
    }

    /// The recording is the person's, not the cache's: whatever goes wrong, the playback never deletes it.
    @Test func anOutboxFileThePlayerCannotPlayIsFailedAndKept() throws {
        let recording = try makeOutboxFile()
        player.refusesToPlay = true

        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 3_000)

        #expect(state(outboxKey) == .failed)
        #expect(FileManager.default.fileExists(atPath: recording.path))
        #expect(coordinator.current == nil)

        player.refusesToPlay = false
        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 3_000)
        #expect(state(outboxKey) == .playing(progress: 0))
    }

    @Test func anOutboxFileAndAMessageTakeTurns() async throws {
        let recording = try makeOutboxFile()
        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 3_000)

        await tap(a)

        #expect(state(outboxKey) == .idle)
        #expect(state(a) == .playing(progress: 0))
        #expect(player.calls == [.play(recording), .stop, .play(file(a))])

        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 3_000)
        #expect(state(a) == .idle)
        #expect(state(outboxKey) == .playing(progress: 0))
    }

    // MARK: - Keyed by the message id

    /// A page merge replaces message values, not the playback: what a state belongs to is the id alone, however the
    /// page that carries the message spells it (the id in lower case, the handle in capitals).
    @Test func aMessageIsKnownByItsIdAlone() async throws {
        await tap(a)
        player.currentTimeMs = 6_000
        let sameID = try #require(UUID(uuidString: a.uuidString.lowercased()))

        #expect(playback.state(for: sameID) == .playing(progress: 0))
        #expect(state(b) == .idle)

        // The merged copy of the message arrives with another spelling of the handle: it is the same message, so a tap
        // pauses it and nothing is downloaded.
        await playback.toggle(messageID: sameID, handle: "@FRIEND", durationMs: 12_000)

        #expect(playback.state(for: a) == .paused(progress: 0.5))
        #expect(downloads.requests == [a])
        #expect(player.calls == [.play(file(a)), .pause])
    }

    @Test func aStateChangeIsObserved() async {
        let changed = Flag()
        withObservationTracking {
            _ = playback.state(for: a)
        } onChange: {
            changed.raise()
        }

        await tap(a)

        #expect(changed.isRaised)
    }

    /// A page that is merged while a message plays (a poll, a reload, an older page) replaces message VALUES in the
    /// conversation. The playback's state belongs to the id alone, so none of them moves it, restarts the file or cuts it.
    @Test func aPageMergedWhileAMessagePlaysLeavesThePlaybackAsItWas() async throws {
        let voice = ChatVoice(durationMs: 12_000)
        let playing = ChatMessage(id: a, body: "", createdAt: Date(timeIntervalSince1970: 1_000), voice: voice)
        let sameMessageAgain = ChatMessage(
            id: a, body: "", language: "th", createdAt: Date(timeIntervalSince1970: 1_000), voice: voice)
        let newer = ChatMessage(body: "newer", createdAt: Date(timeIntervalSince1970: 2_000))
        let older = ChatMessage(body: "older", createdAt: Date(timeIntervalSince1970: 500))
        let repository = StubChatRepository(
            fetchResults: [
                .success(ChatMessagePage(items: [playing], hasMore: true, canSend: true)),
                .success(ChatMessagePage(items: [newer], hasMore: false, canSend: true)),
                .success(ChatMessagePage(items: [sameMessageAgain], hasMore: true, canSend: true)),
                .success(ChatMessagePage(items: [older], hasMore: false, canSend: true)),
            ])
        let outbox = ChatOutbox(
            send: SendChatMessageUseCase(repository: repository),
            sendVoice: SendChatVoiceMessageUseCase(repository: repository),
            voiceFiles: cache,
            holdAwake: { _ in {} })
        let conversation = ChatConversationViewModel(
            handle: handle,
            loadMessages: LoadChatMessagesUseCase(repository: repository),
            markRead: MarkChatReadUseCase(repository: repository),
            outbox: outbox,
            playback: playback,
            sleep: { _ in })
        await conversation.loadIfNeeded()
        await tap(a)
        player.currentTimeMs = 6_000
        await ticker.untilSleeping()
        ticker.tick()
        await ticker.untilSleeping()
        #expect(state(a) == .playing(progress: 0.5))

        await conversation.poll()
        #expect(conversation.messages == [newer, playing])
        await conversation.reload()
        #expect(conversation.messages == [sameMessageAgain])
        await conversation.loadOlder()
        #expect(conversation.messages == [sameMessageAgain, older])

        #expect(repository.fetches.count == 4)
        #expect(state(a) == .playing(progress: 0.5))
        #expect(state(b) == .idle)
        #expect(player.calls == [.play(file(a))])
        #expect(downloads.requests == [a])
        #expect(coordinator.current == .voiceMessage)
    }

    // MARK: - Ending what belongs to one key

    @Test func endingByKeyStopsTheMessageThatPlaysUnderItAndNoOther() async {
        await tap(a)

        playback.stop(ifEngagedBy: b)
        #expect(state(a) == .playing(progress: 0))
        #expect(player.calls == [.play(file(a))])

        playback.stop(ifEngagedBy: a)
        #expect(state(a) == .idle)
        #expect(player.calls == [.play(file(a)), .stop])
        #expect(coordinator.current == nil)
    }

    @Test func endingByKeyStopsAPausedMessageToo() async {
        await tap(a)
        await tap(a)
        #expect(state(a) == .paused(progress: 0))

        playback.stop(ifEngagedBy: a)

        #expect(state(a) == .idle)
        #expect(player.calls == [.play(file(a)), .pause, .stop])
        #expect(coordinator.current == nil)
    }

    @Test func endingByKeyAbandonsAMessageWhoseAudioIsOnItsWay() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)
        #expect(state(a) == .loading)

        playback.stop(ifEngagedBy: a)
        downloads.release(a)
        await first.value

        #expect(state(a) == .idle)
        #expect(player.calls.isEmpty)
        #expect(!cache.contains(a))
        #expect(coordinator.current == nil)
    }

    @Test func endingByKeyOfAnIdleMessageChangesNothing() async {
        playback.stop(ifEngagedBy: a)
        #expect(player.calls.isEmpty)
        #expect(coordinator.current == nil)

        await tap(b)
        playback.stop(ifEngagedBy: a)

        #expect(state(b) == .playing(progress: 0))
        #expect(player.calls == [.play(file(b))])
    }

    /// A message that failed is not the turn. `stop()` would end the message that plays now, which is not the one asked for.
    @Test func endingByKeyOfAFailedMessageLeavesTheMessageThatPlaysNow() async throws {
        let recording = try makeOutboxFile()
        player.refusesToPlay = true
        playback.toggleLocal(file: recording, key: outboxKey, durationMs: 3_000)
        #expect(state(outboxKey) == .failed)
        player.refusesToPlay = false
        await tap(a)

        playback.stop(ifEngagedBy: outboxKey)

        #expect(state(outboxKey) == .failed)
        #expect(state(a) == .playing(progress: 0))
        #expect(player.calls == [.play(recording), .play(file(a))])
        #expect(coordinator.current == .voiceMessage)
    }

    // MARK: - The progress

    @Test func progressFollowsThePlayersTimeOverTheMessageLength() async {
        await tap(a, durationMs: 12_000)
        await ticker.untilSleeping()
        #expect(ticker.durations == [interval])

        player.currentTimeMs = 3_000
        ticker.tick()
        await ticker.untilSleeping()
        #expect(state(a) == .playing(progress: 0.25))

        player.currentTimeMs = 9_000
        ticker.tick()
        await ticker.untilSleeping()
        #expect(state(a) == .playing(progress: 0.75))
        #expect(ticker.durations == [interval, interval, interval])
    }

    @Test func progressIsKeptBetweenZeroAndOne() async {
        await tap(a, durationMs: 10_000)
        await ticker.untilSleeping()

        // The file ran a little past the length the server stated.
        player.currentTimeMs = 10_500
        ticker.tick()
        await ticker.untilSleeping()
        #expect(state(a) == .playing(progress: 1))

        player.currentTimeMs = -40
        ticker.tick()
        await ticker.untilSleeping()
        #expect(state(a) == .playing(progress: 0))
    }

    @Test func aMessageWithNoLengthHasNoProgress() async {
        await tap(a, durationMs: 0)
        await ticker.untilSleeping()

        player.currentTimeMs = 5_000
        ticker.tick()
        await ticker.untilSleeping()

        #expect(state(a) == .playing(progress: 0))
    }

    @Test func pausingStopsTheSamplingAndKeepsTheProgressWhereItStopped() async {
        await tap(a, durationMs: 12_000)
        await ticker.untilSleeping()
        player.currentTimeMs = 6_000

        await tap(a)

        // The pause itself reads the time, so the bar stops exactly where the sound did.
        #expect(state(a) == .paused(progress: 0.5))
        await ticker.untilIdle()
        player.currentTimeMs = 9_000
        ticker.tick()
        await ticker.untilIdle()
        #expect(state(a) == .paused(progress: 0.5))

        // Resuming starts sampling again.
        await tap(a)
        #expect(state(a) == .playing(progress: 0.5))
        await ticker.untilSleeping()
        player.currentTimeMs = 9_000
        ticker.tick()
        await ticker.untilSleeping()
        #expect(state(a) == .playing(progress: 0.75))
        #expect(ticker.sleeping == 1)
    }

    /// Every way a message can end, and the sampler that went with it.
    enum Exit: CaseIterable, CustomTestStringConvertible {
        case stop, finish, reset, stopAll, speechStarts, recordingStarts

        var testDescription: String { "\(self)" }
    }

    @Test(arguments: Exit.allCases)
    func theSamplerEndsWithTheMessage(_ exit: Exit) async {
        await tap(a)
        await ticker.untilSleeping()
        #expect(ticker.sleeping == 1)

        switch exit {
        case .stop: playback.stop()
        case .finish: player.finish()
        case .reset: playback.reset()
        case .stopAll: coordinator.stopAll()
        case .speechStarts: coordinator.willStart(.speech)
        case .recordingStarts: coordinator.willStart(.recording)
        }

        await ticker.untilIdle()
        #expect(ticker.sleeping == 0)
        #expect(state(a) == .idle)
        #expect(coordinator.current != .voiceMessage)
        // Nothing is left to wake: a tick now changes nothing.
        ticker.tick()
        await Task.yield()
        #expect(state(a) == .idle)
    }

    /// The sampler was resumed, and the message ended before it got to run: it must not write a state back.
    @Test func aTickThatArrivesAfterTheMessageEndedChangesNothing() async {
        await tap(a)
        await ticker.untilSleeping()
        player.currentTimeMs = 6_000

        ticker.tick()
        player.finish()
        await ticker.untilIdle()

        #expect(state(a) == .idle)
        // It did not go on to sleep again.
        #expect(ticker.started == 1)
    }

    @Test func aTickThatArrivesAfterAnotherMessageStartedDoesNotWriteIntoIt() async {
        await tap(a, durationMs: 12_000)
        await ticker.untilSleeping()
        player.currentTimeMs = 6_000

        ticker.tick()
        await tap(b, durationMs: 4_000)
        await waitUntil("only the second message's sampler is left") { ticker.started == 2 && ticker.sleeping == 1 }

        // The first message's sampler never wrote 6,000 / 12,000 anywhere, and b is untouched by it.
        #expect(state(a) == .idle)
        #expect(state(b) == .playing(progress: 0))
    }

    /// Nothing outlives the playback: not the sampler, not a sound.
    @Test func theSamplerNeverOutlivesThePlayback() async {
        var strong: ChatVoicePlayback? = makePlayback()
        weak let weakPlayback = strong
        await strong?.toggle(messageID: a, handle: handle, durationMs: 12_000)
        await ticker.untilSleeping()
        #expect(ticker.sleeping == 1)

        strong = nil

        await ticker.untilIdle()
        #expect(ticker.sleeping == 0)
        #expect(weakPlayback == nil)
        // The message that was playing does not go on playing with nobody left to stop it.
        #expect(player.calls == [.play(file(a)), .stop])
    }

    // MARK: - One output at a time

    @Test func startingAMessageStopsSpeechThroughTheCoordinator() async {
        let stopped = Stopped()
        coordinator.register(.speech) { stopped.outputs.append(.speech) }

        await tap(a)

        #expect(stopped.outputs == [.speech])
        #expect(coordinator.current == .voiceMessage)
    }

    @Test func startingSpeechStopsThePlayingMessage() async {
        await tap(a)

        coordinator.willStart(.speech)

        #expect(state(a) == .idle)
        #expect(player.calls == [.play(file(a)), .stop])
        #expect(coordinator.current == .speech)
    }

    @Test func startingARecordingStopsAPausedMessage() async {
        await tap(a)
        await tap(a)
        #expect(state(a) == .paused(progress: 0))

        coordinator.willStart(.recording)

        #expect(state(a) == .idle)
        #expect(player.calls == [.play(file(a)), .pause, .stop])
        #expect(coordinator.isRecording)
        #expect(coordinator.current == .recording)
    }

    @Test func startingSpeechWhileAMessageLoadsAbandonsTheLoad() async {
        downloads.hold(a)
        let first = tapWithoutWaiting(a)
        await waitForRequests(1)

        coordinator.willStart(.speech)
        downloads.release(a)
        await first.value

        #expect(state(a) == .idle)
        #expect(player.calls.isEmpty)
        #expect(coordinator.current == .speech)
        #expect(cachedNames().isEmpty)
    }

    @Test func leavingTheConversationStopsEverythingThroughTheCoordinator() async {
        await tap(a)
        await ticker.untilSleeping()

        coordinator.stopAll()

        #expect(state(a) == .idle)
        #expect(player.calls == [.play(file(a)), .stop])
        #expect(coordinator.current == nil)
        await ticker.untilIdle()
    }

    // MARK: - A paused message does not hold the screen (R108, R111)

    /// A playback over a coordinator that reports what it asks of the screen, in order.
    private func keptPlayback() -> (ChatVoicePlayback, ChatAudioCoordinator, ChatAudioCoordinatorTests.KeeperSpy) {
        let keeper = ChatAudioCoordinatorTests.KeeperSpy()
        let coordinator = ChatAudioCoordinator(screenAwake: keeper)
        let ticker = ticker
        let playback = ChatVoicePlayback(
            player: player, cache: cache, fetch: FetchChatVoiceAudioUseCase(repository: downloads),
            coordinator: coordinator, sampleInterval: interval, sleep: { try await ticker.sleep($0) })
        return (playback, coordinator, keeper)
    }

    @Test func pausingReleasesTheScreenAndResumingHoldsItAgain() async {
        let (playback, _, keeper) = keptPlayback()
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        #expect(keeper.values == [true])

        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        #expect(playback.state(for: a) == .paused(progress: 0))
        #expect(keeper.values == [true, false])

        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        #expect(playback.state(for: a) == .playing(progress: 0))
        #expect(keeper.values == [true, false, true])

        player.finish()
        #expect(playback.state(for: a) == .idle)
        #expect(keeper.values == [true, false, true, false])
        await ticker.untilIdle()
    }

    @Test func stoppingAPausedMessageReleasesNothingMore() async {
        let (playback, _, keeper) = keptPlayback()
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        #expect(keeper.values == [true, false])

        playback.stop()

        #expect(playback.state(for: a) == .idle)
        #expect(keeper.values == [true, false])
    }

    @Test func anotherMessageAfterAPausedOneHoldsTheScreenAgain() async {
        let (playback, _, keeper) = keptPlayback()
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        #expect(keeper.values == [true, false])

        await playback.toggle(messageID: b, handle: handle, durationMs: 12_000)
        #expect(playback.state(for: a) == .idle)
        #expect(playback.state(for: b) == .playing(progress: 0))
        #expect(keeper.values == [true, false, true])

        player.finish()
        #expect(keeper.values == [true, false, true, false])
        await ticker.untilIdle()
    }

    @Test func aRecordingAfterAPausedMessageHoldsTheScreenForItself() async {
        let (playback, coordinator, keeper) = keptPlayback()
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        #expect(keeper.values == [true, false])

        coordinator.willStart(.recording)
        #expect(playback.state(for: a) == .idle)
        #expect(coordinator.isRecording)
        #expect(keeper.values == [true, false, true])

        coordinator.didStop(.recording)
        #expect(keeper.values == [true, false, true, false])
    }

    @Test func aCardReplayReleasesTheScreenWhilePausedAndHoldsItWhenResumed() async throws {
        let (playback, _, keeper) = keptPlayback()
        let file = try makeOutboxFile()

        playback.toggleLocal(file: file, key: outboxKey, durationMs: 3_000)
        playback.toggleLocal(file: file, key: outboxKey, durationMs: 3_000)
        #expect(playback.state(for: outboxKey) == .paused(progress: 0))
        #expect(keeper.values == [true, false])

        playback.toggleLocal(file: file, key: outboxKey, durationMs: 3_000)
        #expect(playback.state(for: outboxKey) == .playing(progress: 0))
        #expect(keeper.values == [true, false, true])

        playback.stop()
        #expect(keeper.values == [true, false, true, false])
        await ticker.untilIdle()
    }

    /// The player ends a paused file too (a system end, R97): the message is idle and nothing is held or released again.
    @Test func aPausedFileThatThePlayerEndsLeavesTheScreenReleased() async {
        let (playback, _, keeper) = keptPlayback()
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        await playback.toggle(messageID: a, handle: handle, durationMs: 12_000)
        #expect(keeper.values == [true, false])

        player.finish()

        #expect(playback.state(for: a) == .idle)
        #expect(keeper.values == [true, false])
    }

    /// A message can be played again after the output was taken from it.
    @Test func aMessageCanPlayAgainAfterSpeechTookTheOutput() async {
        await tap(a)
        coordinator.willStart(.speech)
        coordinator.didStop(.speech)

        await tap(a)

        #expect(state(a) == .playing(progress: 0))
        #expect(coordinator.current == .voiceMessage)
    }
}

// MARK: - Fakes

/// The downloads of the audio: it counts them, answers each message with bytes of its own, can fail a message, and can
/// hold a message's download until the test lets it go, ignoring cancellation while it holds unless it was built to
/// honor it (a stuck connection against a `URLSession` request).
///
/// `ChatVoiceRepository` is main-actor isolated, like every protocol of the app's module, so the fake is too.
@MainActor
private final class VoiceDownloads: ChatVoiceRepository {
    struct Failure: Error {}

    private(set) var requests: [UUID] = []
    private(set) var handles: [String] = []
    /// How many held downloads noticed that their task was cancelled.
    private(set) var cancelled = 0
    private var held: Set<UUID> = []
    private var failing: Set<UUID> = []
    private let honorsCancellation: Bool

    init(honorsCancellation: Bool = false) {
        self.honorsCancellation = honorsCancellation
    }

    /// What the Worker answers for the message: bytes of its own, so a test can tell whose audio was stored.
    static func audio(of id: UUID) -> Data {
        Data("the audio of \(id.uuidString)".utf8)
    }

    func hold(_ id: UUID) { held.insert(id) }
    func release(_ id: UUID) { held.remove(id) }
    func fail(_ id: UUID) { failing.insert(id) }
    func recover(_ id: UUID) { failing.remove(id) }

    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data {
        requests.append(messageID)
        handles.append(handle)
        while held.contains(messageID) {
            if honorsCancellation && Task.isCancelled {
                cancelled += 1
                throw CancellationError()
            }
            await Task.yield()
        }
        if failing.contains(messageID) { throw Failure() }
        return Self.audio(of: messageID)
    }

    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        throw Failure()
    }
}

/// The clock of the progress sampler: a sleep lasts until the test ticks it, and a cancelled sleep ends at once.
@MainActor
private final class FakeTicker {
    private var waiting: CheckedContinuation<Void, any Error>?
    /// Sleeps begun, ever.
    private(set) var started = 0
    /// Sleeps that have begun and not ended.
    private(set) var sleeping = 0
    /// The length each sleep was asked for.
    private(set) var durations: [Duration] = []

    func sleep(_ duration: Duration) async throws {
        started += 1
        sleeping += 1
        durations.append(duration)
        defer { sleeping -= 1 }
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                waiting = continuation
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiting() }
        }
    }

    /// Ends the sleep that is under way.
    func tick() {
        let continuation = waiting
        waiting = nil
        continuation?.resume()
    }

    private func cancelWaiting() {
        let continuation = waiting
        waiting = nil
        continuation?.resume(throwing: CancellationError())
    }

    /// Waits until a sleep is under way.
    func untilSleeping() async {
        for _ in 0..<5_000 {
            if waiting != nil { return }
            await Task.yield()
        }
        Issue.record("Never happened: the sampler went to sleep")
    }

    /// Waits until no sleep is under way.
    func untilIdle() async {
        for _ in 0..<5_000 {
            if sleeping == 0 { return }
            await Task.yield()
        }
        Issue.record("Never happened: the sampler ended")
    }
}

/// The outputs a stop closure was asked to stop.
@MainActor
private final class Stopped {
    var outputs: [ChatAudioCoordinator.Output] = []
}

/// Raised by a closure that may run anywhere, read by the test.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool { lock.withLock { raised } }

    func raise() { lock.withLock { raised = true } }
}
