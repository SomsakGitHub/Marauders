//
//  ChatOutboxVoiceTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The outbox with voice items. A voice item shares its conversation's queue with the text items and goes out one at a
/// time in the order written. Its recording is the outbox's from the moment it is written until the message is delivered
/// (the file then moves into the voice cache under the message's id) or the item is removed (the file is deleted). Every
/// test works in a folder of its own and removes it afterwards, so this is a class.
@MainActor
final class ChatOutboxVoiceTests {
    private let root = FileManager.default.temporaryDirectory.appending(
        path: "ChatOutboxVoiceTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// Where the recorder puts a recording.
    private var recordingsDirectory: URL { root.appending(path: "chat-voice-recordings", directoryHint: .isDirectory) }
    /// The voice cache's folder.
    private var cacheDirectory: URL { root.appending(path: "chat-voice", directoryHint: .isDirectory) }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// Everything a test works with: the outbox, the repository it talks to, the cache it hands files to, and the record
    /// of the background time it asked for.
    private struct Fixture {
        let outbox: ChatOutbox
        let repository: StubChatRepository
        let voiceFiles: ChatVoiceCache
        let holds: BackgroundHolds
    }

    private func makeSUT(
        inboxResults: [Result<ChatInbox, Error>] = [.success(ChatInbox(items: [], unreadCount: 0))],
        sendResults: [Result<ChatMessage, Error>] = [],
        voiceSendResults: [Result<ChatMessage, Error>] = []
    ) -> Fixture {
        let repository = StubChatRepository(
            inboxResults: inboxResults, sendResults: sendResults, voiceSendResults: voiceSendResults)
        let voiceFiles = ChatVoiceCache(directory: cacheDirectory)
        let holds = BackgroundHolds()
        let outbox = ChatOutbox(
            send: SendChatMessageUseCase(repository: repository),
            sendVoice: SendChatVoiceMessageUseCase(repository: repository),
            voiceFiles: voiceFiles,
            holdAwake: { holds.begin($0) }
        )
        return Fixture(outbox: outbox, repository: repository, voiceFiles: voiceFiles, holds: holds)
    }

    /// Makes `handle`'s conversation hear delivered messages, and notes what the world looked like when each one came.
    private func listen(to handle: String, in sut: Fixture) -> Heard {
        let heard = Heard()
        sut.outbox.setDeliveryHandler(
            { [weak outbox = sut.outbox, voiceFiles = sut.voiceFiles] message in
                heard.deliveries.append(
                    Heard.Delivery(
                        message: message,
                        wasCached: voiceFiles.contains(message.id),
                        itemsLeft: outbox?.items(for: handle).count ?? -1))
            },
            for: handle)
        return heard
    }

    /// The bytes of a recording: its own, so a test can tell whose audio a file holds.
    private static func audio(of url: URL) -> Data {
        Data("the recording \(url.lastPathComponent)".utf8)
    }

    /// A new recording in the recorder's folder, as the composer hands it over.
    private func makeRecording(durationMs: Int = 12_000) throws -> ChatVoiceRecording {
        try FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        let url = recordingsDirectory.appending(path: "\(UUID().uuidString).m4a", directoryHint: .notDirectory)
        try Self.audio(of: url).write(to: url)
        return ChatVoiceRecording(fileURL: url, durationMs: durationMs)
    }

    /// Makes a recording that was deleted exist again, so that only the outbox's own rules can keep it out of the cache.
    private func putBack(_ recording: ChatVoiceRecording) throws {
        try Self.audio(of: recording.fileURL).write(to: recording.fileURL)
    }

    private func draft(
        _ recording: ChatVoiceRecording, transcript: String = "สวัสดี", language: String? = "th"
    ) -> ChatVoiceDraft {
        ChatVoiceDraft(recording: recording, transcript: transcript, language: language)
    }

    /// The names of the files in `directory`; none when it does not exist.
    private func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func isFailed(_ item: ChatOutbox.Item?) -> Bool {
        if case .failed = item?.state { return true }
        return false
    }

    private func waitUntil(_ condition: () -> Bool) async {
        await UploaderKit.waitUntil(condition)
    }

    // MARK: - Delivery

    @Test(.timeLimit(.minutes(1)))
    func aVoiceItemIsDeliveredRemovedAndItsFileAdoptedUnderTheMessagesId() async throws {
        let sut = makeSUT()
        let heard = listen(to: "@alice", in: sut)
        let recording = try makeRecording(durationMs: 12_000)

        sut.outbox.sendVoice(draft(recording, transcript: "สวัสดี", language: "th"), to: "@Alice")
        let item = try #require(sut.outbox.items(for: "@alice").first)

        // Until it is delivered the item holds the recording, its length and its language, with the text as its body.
        #expect(item.state == .sending)
        #expect(item.handle == "@Alice")
        #expect(item.body == "สวัสดี")
        #expect(item.voice == ChatOutbox.Item.Voice(fileURL: recording.fileURL, durationMs: 12_000, language: "th"))

        await waitUntil { heard.deliveries.count == 1 }
        await UploaderKit.settle()

        let delivery = try #require(heard.deliveries.first)
        let message = delivery.message
        let cached = sut.voiceFiles.url(forMessage: message.id)
        #expect(heard.deliveries.count == 1)
        #expect(message.clientID == item.clientID)
        #expect(message.voice == ChatVoice(durationMs: 12_000))
        // The screen hears of the message after the item is gone and its audio is in the cache.
        #expect(delivery.itemsLeft == 0)
        #expect(delivery.wasCached)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.unsentItems.isEmpty)
        // The file was moved, not copied: the cache holds the recording's own bytes and the recorder's folder is empty.
        #expect(names(in: cacheDirectory) == [cached.lastPathComponent])
        #expect(try Data(contentsOf: cached) == Self.audio(of: recording.fileURL))
        #expect(!exists(recording.fileURL))
        #expect(names(in: recordingsDirectory).isEmpty)
        // The Worker was asked once, on the voice route, with the same client id and what the person made.
        #expect(sut.repository.sends.isEmpty)
        #expect(sut.repository.voiceSends.map(\.clientID) == [item.clientID])
        #expect(sut.repository.voiceSends.map(\.handle) == ["@Alice"])
        #expect(sut.repository.voiceSends.map(\.draft) == [draft(recording, transcript: "สวัสดี", language: "th")])
    }

    @Test(.timeLimit(.minutes(1)))
    func anAudioOnlyItemIsDeliveredAndNeverRefusedForHavingNoText() async throws {
        let sut = makeSUT()
        let heard = listen(to: "@alice", in: sut)
        let recording = try makeRecording(durationMs: 5_000)

        sut.outbox.sendVoice(draft(recording, transcript: "", language: nil), to: "@alice")
        let item = try #require(sut.outbox.items(for: "@alice").first)
        #expect(item.body == "")
        #expect(item.voice == ChatOutbox.Item.Voice(fileURL: recording.fileURL, durationMs: 5_000, language: nil))

        await waitUntil { heard.deliveries.count == 1 }
        await UploaderKit.settle()

        // Text with nothing in it is refused by the text route; a voice message is audio only and goes through.
        let delivery = try #require(heard.deliveries.first)
        #expect(heard.deliveries.count == 1)
        #expect(delivery.message.body == "")
        #expect(delivery.message.voice == ChatVoice(durationMs: 5_000))
        #expect(delivery.itemsLeft == 0)
        #expect(delivery.wasCached)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.repository.sends.isEmpty)
        #expect(sut.repository.voiceSends.map(\.draft) == [draft(recording, transcript: "", language: nil)])
        #expect(names(in: cacheDirectory) == [sut.voiceFiles.url(forMessage: delivery.message.id).lastPathComponent])
        #expect(names(in: recordingsDirectory).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func aVoiceSendHoldsTheAppAwakeWhileItsRequestIsOut() async throws {
        let sut = makeSUT()
        let gate = SignOutGate()
        sut.repository.beforeVoiceSendReturns = { _ in await gate.wait() }
        let heard = listen(to: "@alice", in: sut)
        let recording = try makeRecording()

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { sut.repository.voiceSends.count == 1 }

        #expect(sut.holds.begun == ["chat-send"])
        #expect(sut.holds.released == 0)

        await gate.open()
        await waitUntil { heard.deliveries.count == 1 }
        await UploaderKit.settle()

        #expect(sut.holds.begun == ["chat-send"])
        #expect(sut.holds.released == 1)
    }

    // MARK: - Failing and retrying

    @Test(.timeLimit(.minutes(1)))
    func aFailedSendKeepsTheItemAndItsFile() async throws {
        let sut = makeSUT(voiceSendResults: [.failure(ChatError.serverError(503))])
        let heard = listen(to: "@alice", in: sut)
        let recording = try makeRecording()

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { isFailed(sut.outbox.items(for: "@alice").first) }
        await UploaderKit.settle()

        let item = try #require(sut.outbox.items(for: "@alice").first)
        #expect(sut.outbox.items(for: "@alice").count == 1)
        #expect(item.state == .failed(reason: ChatError.serverError(503).localizedDescription, canRetry: true))
        #expect(item.voice?.fileURL == recording.fileURL)
        #expect(sut.outbox.unsentItems.map(\.clientID) == [item.clientID])
        // The recording is where it was, untouched, and nothing reached the cache.
        #expect(try Data(contentsOf: recording.fileURL) == Self.audio(of: recording.fileURL))
        #expect(names(in: cacheDirectory).isEmpty)
        #expect(heard.deliveries.isEmpty)
    }

    /// Review Focus 3: a retry is the same send. The Worker answers a repeat of the client id with the message it stored,
    /// so a new id would post the message twice, and a copy of the file would not be the file the outbox keeps.
    @Test(.timeLimit(.minutes(1)))
    func aRetrySendsTheSameClientIDAndTheSameFileUntilItIsDelivered() async throws {
        let stored = ChatMessage(body: "สวัสดี", fromViewer: true, voice: ChatVoice(durationMs: 12_000))
        let sut = makeSUT(voiceSendResults: [
            .failure(ChatError.serverError(503)), .failure(URLError(.timedOut)), .success(stored),
        ])
        let heard = listen(to: "@alice", in: sut)
        let recording = try makeRecording()

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { isFailed(sut.outbox.items(for: "@alice").first) }
        let item = try #require(sut.outbox.items(for: "@alice").first)

        sut.outbox.retry(item.clientID)
        await waitUntil { sut.repository.voiceSends.count == 2 && isFailed(sut.outbox.items(for: "@alice").first) }

        // Between two attempts it is still the one item, with its file.
        #expect(sut.outbox.items(for: "@alice").map(\.clientID) == [item.clientID])
        #expect(sut.outbox.items(for: "@alice").first?.voice == item.voice)
        #expect(try Data(contentsOf: recording.fileURL) == Self.audio(of: recording.fileURL))
        #expect(names(in: cacheDirectory).isEmpty)

        sut.outbox.retry(item.clientID)
        await waitUntil { heard.deliveries.count == 1 }
        await UploaderKit.settle()

        #expect(sut.repository.voiceSends.map(\.clientID) == [item.clientID, item.clientID, item.clientID])
        let sentFiles = sut.repository.voiceSends.map(\.draft.recording.fileURL)
        #expect(sentFiles == Array(repeating: recording.fileURL, count: 3))
        #expect(sut.repository.voiceSends.map(\.draft) == Array(repeating: draft(recording), count: 3))
        #expect(sut.repository.sends.isEmpty)
        // Delivered once, and the file the person recorded is the one in the cache.
        #expect(heard.deliveries.map(\.message) == [stored])
        #expect(heard.deliveries.first?.itemsLeft == 0)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(names(in: cacheDirectory) == [sut.voiceFiles.url(forMessage: stored.id).lastPathComponent])
        #expect(try Data(contentsOf: sut.voiceFiles.url(forMessage: stored.id)) == Self.audio(of: recording.fileURL))
        #expect(!exists(recording.fileURL))
    }

    @Test(.timeLimit(.minutes(1)), arguments: [ChatError.invalidVoice, .notMutual, .notFound, .invalidBody])
    func aRefusalThatSendingAgainCannotChangeIsNeverRetriedAndKeepsTheFile(error: ChatError) async throws {
        let sut = makeSUT(voiceSendResults: [.failure(error)])
        let recording = try makeRecording()

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { isFailed(sut.outbox.items(for: "@alice").first) }
        let item = try #require(sut.outbox.items(for: "@alice").first)
        #expect(item.state == .failed(reason: error.localizedDescription, canRetry: false))

        sut.outbox.retry(item.clientID)
        await UploaderKit.settle()

        // The retry did nothing: one request, the item as it was, its file where it was.
        #expect(sut.repository.voiceSends.count == 1)
        #expect(sut.outbox.items(for: "@alice") == [item])
        #expect(try Data(contentsOf: recording.fileURL) == Self.audio(of: recording.fileURL))
        #expect(names(in: cacheDirectory).isEmpty)
    }

    @Test(
        .timeLimit(.minutes(1)),
        arguments: [ChatError.rateLimited, .tryAgain, .signInRequired, .invalidResponse, .serverError(500)])
    func anyOtherChatFailureOfAVoiceSendCanBeRetried(error: ChatError) async throws {
        let sut = makeSUT(voiceSendResults: [.failure(error)])
        let recording = try makeRecording()

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { isFailed(sut.outbox.items(for: "@alice").first) }

        let item = try #require(sut.outbox.items(for: "@alice").first)
        #expect(item.state == .failed(reason: error.localizedDescription, canRetry: true))
        #expect(exists(recording.fileURL))
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailureThatIsNotAChatErrorCanBeRetried() async throws {
        let offline = URLError(.notConnectedToInternet)
        let sut = makeSUT(voiceSendResults: [.failure(offline)])
        let recording = try makeRecording()

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { isFailed(sut.outbox.items(for: "@alice").first) }

        let item = try #require(sut.outbox.items(for: "@alice").first)
        #expect(item.state == .failed(reason: offline.localizedDescription, canRetry: true))
        #expect(exists(recording.fileURL))
    }

    @Test(
        .timeLimit(.minutes(1)),
        arguments: [
            (0, "สวัสดี"), (ChatRules.maxVoiceMilliseconds + 1, "สวัสดี"),
            (12_000, String(repeating: "ก", count: ChatRules.maxVoiceTranscriptCharacters + 1)),
        ])
    func aDraftTheWorkerWouldRefuseFailsAtOnceWithoutARequestAndKeepsItsFile(durationMs: Int, transcript: String)
        async throws
    {
        let sut = makeSUT()
        let recording = try makeRecording(durationMs: durationMs)

        sut.outbox.sendVoice(draft(recording, transcript: transcript), to: "@alice")
        await waitUntil { isFailed(sut.outbox.items(for: "@alice").first) }
        await UploaderKit.settle()

        let item = try #require(sut.outbox.items(for: "@alice").first)
        #expect(item.state == .failed(reason: ChatError.invalidVoice.localizedDescription, canRetry: false))
        #expect(sut.repository.voiceSends.isEmpty)
        #expect(sut.repository.sends.isEmpty)
        #expect(exists(recording.fileURL))
        #expect(names(in: cacheDirectory).isEmpty)
    }

    // MARK: - One queue for text and voice

    /// A voice message is sent from the card, not from the field: what the person has typed stays where it is.
    @Test(.timeLimit(.minutes(1)))
    func aVoiceSendLeavesTheTextDraftAlone() async throws {
        let sut = makeSUT()
        sut.outbox.setDraft("x", for: "@alice")

        sut.outbox.sendVoice(draft(try makeRecording()), to: "@alice")
        await waitUntil { !sut.repository.voiceSends.isEmpty }

        #expect(sut.outbox.draft(for: "@alice") == "x")
    }

    @Test(.timeLimit(.minutes(1)))
    func aTextAndAVoiceItemOfOneConversationGoOutInTheOrderWrittenOneAtATime() async throws {
        let sut = makeSUT()
        let textGate = SignOutGate()
        let voiceGate = SignOutGate()
        sut.repository.beforeSendReturns = { call in if call == 1 { await textGate.wait() } }
        sut.repository.beforeVoiceSendReturns = { call in if call == 1 { await voiceGate.wait() } }
        let heard = listen(to: "@alice", in: sut)
        let first = try makeRecording()
        let second = try makeRecording()

        // Text, voice, text, voice: written together, so only the queue can order them.
        sut.outbox.send("one", to: "@alice")
        sut.outbox.sendVoice(draft(first), to: "@alice")
        sut.outbox.send("three", to: "@alice")
        sut.outbox.sendVoice(draft(second, transcript: "", language: nil), to: "@alice")
        let ids = sut.outbox.items(for: "@alice").map(\.clientID)
        try #require(ids.count == 4)
        #expect(sut.outbox.items(for: "@alice").map(\.body) == ["one", "สวัสดี", "three", ""])

        // The first text is out and holds the whole conversation.
        await waitUntil { sut.repository.sentClientIDs.count == 1 }
        await UploaderKit.settle()
        #expect(sut.repository.sentClientIDs == [ids[0]])
        #expect(sut.outbox.items(for: "@alice").map(\.state) == Array(repeating: .sending, count: 4))

        // The voice item goes next, and holds the text behind it.
        await textGate.open()
        await waitUntil { sut.repository.sentClientIDs.count == 2 }
        await UploaderKit.settle()
        #expect(sut.repository.sentClientIDs == [ids[0], ids[1]])
        #expect(heard.deliveries.compactMap(\.message.clientID) == [ids[0]])
        #expect(sut.outbox.items(for: "@alice").map(\.clientID) == Array(ids.dropFirst()))

        await voiceGate.open()
        await waitUntil { heard.deliveries.count == 4 }
        await UploaderKit.settle()

        #expect(sut.repository.sentClientIDs == ids)
        #expect(sut.repository.sends.map(\.body) == ["one", "three"])
        #expect(sut.repository.voiceSends.map(\.draft) == [draft(first), draft(second, transcript: "", language: nil)])
        #expect(heard.deliveries.compactMap(\.message.clientID) == ids)
        #expect(heard.deliveries.map(\.itemsLeft) == [3, 2, 1, 0])
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        // Each voice message's file is in the cache by the time its screen hears of it, and the text ones have none.
        #expect(heard.deliveries.map(\.wasCached) == [false, true, false, true])
        #expect(names(in: cacheDirectory).count == 2)
        #expect(names(in: recordingsDirectory).isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailedItemOfEitherKindDoesNotHoldTheOnesBehindIt() async throws {
        let delivered = ChatMessage(body: "สวัสดี", fromViewer: true, voice: ChatVoice(durationMs: 12_000))
        let sut = makeSUT(
            sendResults: [.failure(ChatError.serverError(500)), .success(ChatMessage(body: "four", fromViewer: true))],
            voiceSendResults: [.success(delivered), .failure(ChatError.serverError(500))])
        let heard = listen(to: "@alice", in: sut)
        let second = try makeRecording()
        let third = try makeRecording()

        // A text that fails, a voice message that goes, a voice message that fails, a text that goes.
        sut.outbox.send("one", to: "@alice")
        sut.outbox.sendVoice(draft(second), to: "@alice")
        sut.outbox.sendVoice(draft(third), to: "@alice")
        sut.outbox.send("four", to: "@alice")
        let ids = sut.outbox.items(for: "@alice").map(\.clientID)
        try #require(ids.count == 4)
        await waitUntil { sut.repository.sentClientIDs.count == 4 && heard.deliveries.count == 2 }
        await UploaderKit.settle()

        #expect(sut.repository.sentClientIDs == ids)
        #expect(heard.deliveries.map(\.message.body) == ["สวัสดี", "four"])
        #expect(sut.outbox.items(for: "@alice").map(\.clientID) == [ids[0], ids[2]])
        #expect(sut.outbox.unsentItems.map(\.clientID) == [ids[2], ids[0]])
        let allFailed = sut.outbox.items(for: "@alice").allSatisfy { isFailed($0) }
        #expect(allFailed)
        // The delivered voice message's file moved into the cache; the one that failed stays where it was.
        #expect(names(in: cacheDirectory) == [sut.voiceFiles.url(forMessage: delivered.id).lastPathComponent])
        #expect(!exists(second.fileURL))
        #expect(try Data(contentsOf: third.fileURL) == Self.audio(of: third.fileURL))
        #expect(names(in: recordingsDirectory) == [third.fileURL.lastPathComponent])
    }

    // MARK: - Removing items deletes their files

    @Test(.timeLimit(.minutes(1)))
    func discardingAnItemDeletesItsFileAndOnlyItsFile() async throws {
        let sut = makeSUT(voiceSendResults: [.failure(ChatError.serverError(500))])
        let first = try makeRecording()
        let second = try makeRecording()

        sut.outbox.sendVoice(draft(first), to: "@alice")
        sut.outbox.sendVoice(draft(second), to: "@alice")
        await waitUntil { sut.outbox.unsentItems.count == 2 }
        let ids = sut.outbox.items(for: "@alice").map(\.clientID)
        try #require(ids.count == 2)

        sut.outbox.discard(ids[0])

        #expect(sut.outbox.items(for: "@alice").map(\.clientID) == [ids[1]])
        #expect(!exists(first.fileURL))
        #expect(try Data(contentsOf: second.fileURL) == Self.audio(of: second.fileURL))
        #expect(names(in: cacheDirectory).isEmpty)

        sut.outbox.discard(ids[1])

        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.unsentItems.isEmpty)
        #expect(names(in: recordingsDirectory).isEmpty)
        #expect(names(in: cacheDirectory).isEmpty)
    }

    /// Review Focus 3: the viewer removes an item while its request is out. It goes at once, file and all, and the
    /// answer that arrives later, good or bad, finds nothing to change and nothing to adopt. The recording is put back
    /// before the answer, so that only the outbox's own rule, not a missing file, keeps it out of the cache.
    @Test(.timeLimit(.minutes(1)), arguments: [true, false])
    func discardingAnItemWhileItsRequestIsOutDeletesItAtOnceAndALateAnswerChangesNothing(succeeds: Bool) async throws {
        let stored = ChatMessage(body: "สวัสดี", fromViewer: true, voice: ChatVoice(durationMs: 12_000))
        let sut = makeSUT(voiceSendResults: [succeeds ? .success(stored) : .failure(ChatError.serverError(500))])
        let gate = SignOutGate()
        sut.repository.beforeVoiceSendReturns = { _ in await gate.wait() }
        let heard = listen(to: "@alice", in: sut)
        let recording = try makeRecording()

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { sut.repository.voiceSends.count == 1 }
        let clientID = try #require(sut.outbox.items(for: "@alice").first?.clientID)

        sut.outbox.discard(clientID)

        // At once, with the request still out.
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(!exists(recording.fileURL))
        #expect(sut.holds.released == 0)

        try putBack(recording)
        await gate.open()
        await waitUntil { sut.holds.released == 1 }
        await UploaderKit.settle()

        #expect(heard.deliveries.isEmpty)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.unsentItems.isEmpty)
        #expect(names(in: cacheDirectory).isEmpty)
        #expect(!sut.voiceFiles.contains(stored.id))
        #expect(names(in: recordingsDirectory) == [recording.fileURL.lastPathComponent])
    }

    @Test(.timeLimit(.minutes(1)))
    func discardingAConversationDeletesEveryFileOfItAndLeavesTheOthers() async throws {
        let stored = ChatMessage(body: "สวัสดี", fromViewer: true, voice: ChatVoice(durationMs: 12_000))
        // The first send is held and then answers; the second, to another conversation, fails.
        let sut = makeSUT(voiceSendResults: [.success(stored), .failure(ChatError.serverError(500))])
        let gate = SignOutGate()
        sut.repository.beforeVoiceSendReturns = { call in if call == 1 { await gate.wait() } }
        let heard = listen(to: "@alice", in: sut)
        let inFlight = try makeRecording()
        let queued = try makeRecording()
        let bobs = try makeRecording()

        sut.outbox.sendVoice(draft(inFlight), to: "@alice")
        await waitUntil { sut.repository.voiceSends.count == 1 }
        sut.outbox.sendVoice(draft(queued), to: "@alice")
        sut.outbox.send("queued text", to: "@alice")
        sut.outbox.sendVoice(draft(bobs), to: "@bob")
        await waitUntil { isFailed(sut.outbox.items(for: "@bob").first) }
        let bobsItem = try #require(sut.outbox.items(for: "@bob").first)

        sut.outbox.discard(handle: "ALICE")

        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(!exists(inFlight.fileURL))
        #expect(!exists(queued.fileURL))
        #expect(sut.outbox.items(for: "@bob") == [bobsItem])
        #expect(try Data(contentsOf: bobs.fileURL) == Self.audio(of: bobs.fileURL))

        try putBack(inFlight)
        await gate.open()
        await waitUntil { sut.holds.released == 2 }
        await UploaderKit.settle()

        // The one that was out finished alone; the two behind it never went out.
        #expect(heard.deliveries.isEmpty)
        #expect(sut.repository.sentClientIDs.count == 2)
        #expect(sut.repository.sends.isEmpty)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.items(for: "@bob") == [bobsItem])
        #expect(names(in: cacheDirectory).isEmpty)
        // Nothing was adopted: the put-back file of the request that was out is where it was, and so is bob's.
        let left = [inFlight.fileURL, bobs.fileURL].map(\.lastPathComponent).sorted()
        #expect(names(in: recordingsDirectory).sorted() == left)
    }

    /// Review Focus 3: a sign-out while an upload is in flight. Everything of the old session goes, files included, and
    /// the answer that lands later neither brings the item back nor puts its file in the cache.
    @Test(.timeLimit(.minutes(1)))
    func resetDeletesTheFilesOfFailedQueuedAndSendingItemsAndALateAnswerChangesNothing() async throws {
        let stored = ChatMessage(body: "สวัสดี", fromViewer: true, voice: ChatVoice(durationMs: 12_000))
        let sut = makeSUT(voiceSendResults: [.success(stored), .failure(ChatError.serverError(500))])
        let gate = SignOutGate()
        sut.repository.beforeVoiceSendReturns = { call in if call == 1 { await gate.wait() } }
        let heard = listen(to: "@alice", in: sut)
        let inFlight = try makeRecording()
        let queued = try makeRecording()
        let failed = try makeRecording()

        sut.outbox.sendVoice(draft(inFlight), to: "@alice")
        await waitUntil { sut.repository.voiceSends.count == 1 }
        sut.outbox.sendVoice(draft(queued), to: "@alice")
        sut.outbox.sendVoice(draft(failed), to: "@bob")
        await waitUntil { isFailed(sut.outbox.items(for: "@bob").first) }
        sut.outbox.setDraft("half typed", for: "@alice")

        sut.outbox.reset()

        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.items(for: "@bob").isEmpty)
        #expect(sut.outbox.unsentItems.isEmpty)
        #expect(sut.outbox.draft(for: "@alice") == "")
        #expect(!exists(inFlight.fileURL))
        #expect(!exists(queued.fileURL))
        #expect(!exists(failed.fileURL))
        #expect(names(in: recordingsDirectory).isEmpty)

        try putBack(inFlight)
        await gate.open()
        await waitUntil { sut.holds.released == 2 }
        await UploaderKit.settle()

        #expect(heard.deliveries.isEmpty)
        #expect(sut.repository.sentClientIDs.count == 2)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.unsentItems.isEmpty)
        #expect(names(in: cacheDirectory).isEmpty)
        #expect(!sut.voiceFiles.contains(stored.id))
        #expect(names(in: recordingsDirectory) == [inFlight.fileURL.lastPathComponent])
    }

    @Test(.timeLimit(.minutes(1)))
    func aSenderFromBeforeAResetNeverTouchesTheNewSessionsVoiceItemsOrFiles() async throws {
        let sut = makeSUT()
        let old = SignOutGate()
        let new = SignOutGate()
        sut.repository.beforeVoiceSendReturns = { call in
            if call == 1 { await old.wait() }
            if call == 2 { await new.wait() }
        }
        let heard = listen(to: "@alice", in: sut)
        let oldRecording = try makeRecording()
        let newOne = try makeRecording()
        let newTwo = try makeRecording()

        sut.outbox.sendVoice(draft(oldRecording), to: "@alice")
        await waitUntil { sut.repository.voiceSends.count == 1 }

        // Sign-out and sign-in while the old request is out, then two voice messages of the new session.
        sut.outbox.reset()
        try putBack(oldRecording)
        sut.outbox.sendVoice(draft(newOne), to: "@alice")
        sut.outbox.sendVoice(draft(newTwo), to: "@alice")
        await waitUntil { sut.repository.voiceSends.count == 2 }
        let newIDs = sut.outbox.items(for: "@alice").map(\.clientID)
        #expect(newIDs.count == 2)

        // The old request ends: its sender stops, and the second new message still waits behind the first.
        await old.open()
        await waitUntil { sut.holds.released == 1 }
        await UploaderKit.settle()
        #expect(sut.repository.voiceSends.map(\.clientID).count == 2)
        #expect(heard.deliveries.isEmpty)
        #expect(sut.outbox.items(for: "@alice").map(\.clientID) == newIDs)
        #expect(names(in: cacheDirectory).isEmpty)

        await new.open()
        await waitUntil { heard.deliveries.count == 2 }
        await UploaderKit.settle()

        #expect(sut.repository.voiceSends.map(\.clientID).suffix(2) == newIDs[...])
        #expect(heard.deliveries.compactMap(\.message.clientID) == newIDs)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        // Only the new session's two messages are in the cache, and the old recording was never taken.
        #expect(names(in: cacheDirectory).count == 2)
        #expect(heard.deliveries.map(\.wasCached) == [true, true])
        #expect(names(in: recordingsDirectory) == [oldRecording.fileURL.lastPathComponent])
    }

    // MARK: - When the audio cannot be kept

    enum AudioLoss: CaseIterable, Sendable {
        /// Something that is not a folder lies where the voice cache's folder should be.
        case cacheFolderBlocked
        /// The recording is gone by the time the answer comes, so there is nothing to move.
        case recordingGone
    }

    /// The lines of the app log about audio that was not cached, which `AppLog`'s own task writes a moment after the
    /// call. `known` holds the entries that were there before the test began.
    private func uncachedLines(since known: Set<UUID>) -> [String] {
        AppLogStore.shared.entries
            .filter { !known.contains($0.id) && $0.category == "voice" && $0.message.contains("was not cached") }
            .map(\.message)
    }

    /// Waits for those lines and takes them the moment they are there. The log keeps only its newest 250 entries and
    /// every other test of the run writes to it too, so a line read again later may be gone already.
    private func waitForUncachedLines(since known: Set<UUID>) async -> [String] {
        for _ in 0..<5_000 {
            let lines = uncachedLines(since: known)
            if !lines.isEmpty { return lines }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return []
    }

    /// The message is on the server whatever becomes of its audio, so it is delivered: leaving it in the outbox would
    /// show it twice and send it again. The recording is deleted so that it does not leak, and the log tells it without a
    /// path, a handle or an id. The two cases run one after the other because both write the same kind of log line.
    @Test(.timeLimit(.minutes(1)), .serialized, arguments: AudioLoss.allCases)
    func aMessageThatIsOnTheServerIsDeliveredEvenWhenItsAudioCannotBeCached(loss: AudioLoss) async throws {
        let sut = makeSUT()
        let heard = listen(to: "@alice", in: sut)
        let recording = try makeRecording()
        let known = Set(AppLogStore.shared.entries.map(\.id))
        let obstacle = Data("something in the way".utf8)
        switch loss {
        case .cacheFolderBlocked:
            try obstacle.write(to: cacheDirectory)
        case .recordingGone:
            let file = recording.fileURL
            sut.repository.beforeVoiceSendReturns = { _ in try? FileManager.default.removeItem(at: file) }
        }

        sut.outbox.sendVoice(draft(recording), to: "@alice")
        let item = try #require(sut.outbox.items(for: "@alice").first)
        await waitUntil { heard.deliveries.count == 1 }
        let lines = await waitForUncachedLines(since: known)
        await UploaderKit.settle()

        let delivery = try #require(heard.deliveries.first)
        #expect(heard.deliveries.count == 1)
        #expect(delivery.message.clientID == item.clientID)
        #expect(delivery.itemsLeft == 0)
        #expect(!delivery.wasCached)
        #expect(sut.outbox.items(for: "@alice").isEmpty)
        #expect(sut.outbox.unsentItems.isEmpty)
        // Nothing leaks: the recording is deleted, and the cache holds nothing of the message.
        #expect(!exists(recording.fileURL))
        #expect(names(in: recordingsDirectory).isEmpty)
        #expect(!sut.voiceFiles.contains(delivery.message.id))
        if loss == .cacheFolderBlocked {
            #expect(try Data(contentsOf: cacheDirectory) == obstacle)
        }
        // Said in the log, and no line names a path, a handle or an id.
        #expect(!lines.isEmpty)
        let secrets = [
            recording.fileURL.path, recording.fileURL.lastPathComponent, cacheDirectory.path, root.lastPathComponent,
            "alice", item.clientID.uuidString, delivery.message.id.uuidString,
        ].map { $0.lowercased() }
        for line in lines {
            for secret in secrets {
                #expect(!line.lowercased().contains(secret), "the log line names \(secret): \(line)")
            }
        }
    }

    // MARK: - What the item says about itself

    @Test(
        .timeLimit(.minutes(1)),
        arguments: [(12_000, "0:12"), (1, "0:01"), (12_001, "0:13"), (59_600, "1:00"), (60_000, "1:00")])
    func anAudioOnlyItemReadsVoiceMessageWithItsLengthNeverAnEmptyLine(durationMs: Int, length: String) async throws {
        let sut = makeSUT(voiceSendResults: [.failure(ChatError.serverError(500))])
        let recording = try makeRecording(durationMs: durationMs)

        sut.outbox.sendVoice(draft(recording, transcript: "", language: nil), to: "@alice")
        await waitUntil { isFailed(sut.outbox.items(for: "@alice").first) }

        let item = try #require(sut.outbox.items(for: "@alice").first)
        #expect(item.body == "")
        #expect(item.previewText == "Voice message \(length)")
    }

    @Test(.timeLimit(.minutes(1)))
    func aVoiceItemWithTextAndATextItemReadAsTheirOwnPreview() async throws {
        let sut = makeSUT(
            sendResults: [.failure(ChatError.serverError(500))],
            voiceSendResults: [.failure(ChatError.serverError(500))])
        let recording = try makeRecording(durationMs: 12_000)

        sut.outbox.send("see you at eight", to: "@alice")
        sut.outbox.sendVoice(draft(recording, transcript: "สวัสดี", language: "th"), to: "@alice")
        await waitUntil { sut.outbox.unsentItems.count == 2 }

        let items = sut.outbox.items(for: "@alice")
        // A text item reads as what it says; a voice item never reads as its text, whatever the text is.
        #expect(items.map(\.body) == ["see you at eight", "สวัสดี"])
        #expect(items.map(\.previewText) == ["see you at eight", "Voice message 0:12"])
    }

    @Test(.timeLimit(.minutes(1)))
    func theInboxShowsTheNewestUnsentItemAsItsPreviewTextNeverAsAnEmptyLine() async throws {
        let alice = ChatConversation(
            handle: "@alice", avatarURL: nil, lastMessage: ChatMessage(body: "hi", fromViewer: false), isUnread: false)
        let failure: Result<ChatMessage, Error> = .failure(ChatError.serverError(500))
        let sut = makeSUT(
            inboxResults: [.success(ChatInbox(items: [alice], unreadCount: 0))], sendResults: [failure],
            voiceSendResults: [failure])
        let inbox = ChatInboxViewModel(
            load: LoadChatInboxUseCase(repository: sut.repository), outbox: sut.outbox, blocked: BlockedHandles(),
            unread: ChatUnreadViewModel(load: LoadChatUnreadCountUseCase(repository: sut.repository)))
        await inbox.reload()
        let audioOnly = try makeRecording(durationMs: 12_000)
        let withText = try makeRecording(durationMs: 5_000)

        // @alice has history: an unsent text, then an unsent voice message with no text. @bob has nothing but an unsent
        // voice message with text. @carol has nothing but an unsent text.
        sut.outbox.send("older text", to: "@alice")
        await waitUntil { sut.outbox.unsentItems.count == 1 }
        sut.outbox.sendVoice(draft(audioOnly, transcript: "", language: nil), to: "@alice")
        sut.outbox.sendVoice(draft(withText, transcript: "สวัสดี"), to: "@bob")
        sut.outbox.send("plain text", to: "@carol")
        await waitUntil { sut.outbox.unsentItems.count == 4 }

        let previews = Dictionary(
            uniqueKeysWithValues: inbox.rows.compactMap { row in row.unsentPreview.map { (row.id, $0) } })
        #expect(previews == ["@alice": "Voice message 0:12", "@bob": "Voice message 0:05", "@carol": "plain text"])
        #expect(inbox.rows.first { $0.id == "@alice" }?.lastMessage?.body == "hi")
        #expect(inbox.rows.first { $0.id == "@bob" }?.lastMessage == nil)
        // The row says what the outbox's own item says about itself.
        #expect(previews["@alice"] == sut.outbox.items(for: "@alice").last?.previewText)
        #expect(previews["@bob"] == sut.outbox.items(for: "@bob").last?.previewText)

        // A text written after the voice message is the newest, and says itself.
        sut.outbox.send("and a text", to: "@alice")
        await waitUntil { sut.outbox.unsentItems.count == 5 }
        let later = inbox.rows.first { $0.id == "@alice" }?.unsentPreview
        #expect(later == "and a text")
    }

    // MARK: - The composition root

    /// R3: the container takes one repository for both halves of chat, so the outbox it builds sends voice messages
    /// through the very repository a test hands it.
    @Test(.timeLimit(.minutes(1)))
    func theContainersOutboxSendsVoiceMessagesThroughTheRepositoryItWasGiven() async throws {
        let repository = StubChatRepository(voiceSendResults: [.failure(ChatError.notMutual)])
        let container = AppDependencyContainer(
            chatRepository: repository, viewerDefaults: UserDefaults(suiteName: "tests.\(UUID().uuidString)")!)
        let recording = try makeRecording()

        container.chat.outbox.sendVoice(draft(recording), to: "@alice")
        await waitUntil { isFailed(container.chat.outbox.items(for: "@alice").first) }

        #expect(repository.voiceSends.map(\.handle) == ["@alice"])
        #expect(repository.voiceSends.map(\.draft) == [draft(recording)])
        #expect(repository.sends.isEmpty)
        // The file is the outbox's until the item goes: `discard(handle:)`, which blocking a person calls, deletes it.
        #expect(exists(recording.fileURL))
        container.chat.outbox.discard(handle: "@alice")
        #expect(!exists(recording.fileURL))
    }

    // MARK: - The new text

    /// Only the English text of a key is in the code, so a catalog that lacked the key would still read "Voice message
    /// 0:12" in English tests. The built app's Thai file is what a Thai iPhone reads.
    @Test func theVoicePreviewHasItsThaiTextInTheBuiltApp() throws {
        let path = try #require(
            Bundle.main.path(forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: "th"),
            "the app bundle has no th.lproj/Localizable.strings")
        let thai = try #require(NSDictionary(contentsOfFile: path) as? [String: String])

        let text = try #require(thai["Voice message %@"], "th.lproj has no text for \"Voice message %@\"")

        #expect(text.contains("%@"))
        #expect(text.unicodeScalars.contains { (0x0E00...0x0E7F).contains($0.value) }, "no Thai in \(text)")
    }

    // MARK: - Doubles

    /// What a conversation's delivery handler heard, and what the world looked like at that moment.
    @MainActor
    private final class Heard {
        struct Delivery {
            let message: ChatMessage
            /// Whether the message's audio was already in the voice cache.
            let wasCached: Bool
            /// How many items the conversation still had in the outbox.
            let itemsLeft: Int
        }

        var deliveries: [Delivery] = []
    }

    /// Records the background tasks the outbox begins and how many it gives back.
    @MainActor
    private final class BackgroundHolds {
        private(set) var begun: [String] = []
        private(set) var released = 0

        func begin(_ name: String) -> @MainActor () -> Void {
            begun.append(name)
            return { [self] in released += 1 }
        }
    }
}
