//
//  StubChatRepository.swift
//  MaraudersTests
//

import Foundation

@testable import Marauders

/// A `ChatRepository` and `ChatVoiceRepository` that answers from a script and remembers what it was asked. Each queue
/// of results holds one result per call, in order, and the last one repeats when the queue runs out. A `before…Returns`
/// hook runs while the request is "in flight" (after it was recorded, before it answers) with the number of calls of its
/// kind made so far, so a test can hold a request there and interleave another action.
final class StubChatRepository: ChatRepository, ChatVoiceRepository, @unchecked Sendable {
    var inboxResults: [Result<ChatInbox, Error>]
    var unreadResults: [Result<Int, Error>]
    var fetchResults: [Result<ChatMessagePage, Error>]
    /// With nothing scripted a send answers the message it was asked to store, as the viewer's own.
    var sendResults: [Result<ChatMessage, Error>]
    /// With nothing scripted a voice send answers the voice message it was asked to store, as the viewer's own.
    var voiceSendResults: [Result<ChatMessage, Error>]
    /// With nothing scripted a download answers the bytes of `audio(of:)`.
    var audioResults: [Result<Data, Error>]
    var readResult: Result<Void, Error> = .success(())
    var beforeInboxReturns: (@Sendable (Int) async -> Void)?
    var beforeUnreadReturns: (@Sendable (Int) async -> Void)?
    var beforeFetchReturns: (@Sendable (Int) async -> Void)?
    var beforeSendReturns: (@Sendable (Int) async -> Void)?
    var beforeVoiceSendReturns: (@Sendable (Int) async -> Void)?
    private(set) var inboxFetchCount = 0
    private(set) var unreadFetchCount = 0
    private(set) var fetches: [(handle: String, before: UUID?, after: UUID?, limit: Int)] = []
    private(set) var sends: [(handle: String, body: String, language: String?, clientID: UUID)] = []
    private(set) var voiceSends: [(handle: String, draft: ChatVoiceDraft, clientID: UUID)] = []
    /// The client id of every send, text and voice together, in the order the requests went out.
    private(set) var sentClientIDs: [UUID] = []
    private(set) var audioRequests: [(handle: String, messageID: UUID)] = []
    private(set) var reads: [(handle: String, messageID: UUID)] = []

    init(
        inboxResults: [Result<ChatInbox, Error>] = [.success(ChatInbox(items: [], unreadCount: 0))],
        unreadResults: [Result<Int, Error>] = [.success(0)],
        fetchResults: [Result<ChatMessagePage, Error>] = [
            .success(ChatMessagePage(items: [], hasMore: false, canSend: true))
        ],
        sendResults: [Result<ChatMessage, Error>] = [],
        voiceSendResults: [Result<ChatMessage, Error>] = [],
        audioResults: [Result<Data, Error>] = []
    ) {
        self.inboxResults = inboxResults
        self.unreadResults = unreadResults
        self.fetchResults = fetchResults
        self.sendResults = sendResults
        self.voiceSendResults = voiceSendResults
        self.audioResults = audioResults
    }

    /// What a download answers when nothing is scripted: bytes of the message's own, so a test can tell whose audio it got.
    static func audio(of id: UUID) -> Data {
        Data("the audio of \(id.uuidString)".utf8)
    }

    func fetchInbox() async throws -> ChatInbox {
        let result = inboxResults[min(inboxFetchCount, inboxResults.count - 1)]
        inboxFetchCount += 1
        await beforeInboxReturns?(inboxFetchCount)
        return try result.get()
    }

    func fetchUnreadCount() async throws -> Int {
        let result = unreadResults[min(unreadFetchCount, unreadResults.count - 1)]
        unreadFetchCount += 1
        await beforeUnreadReturns?(unreadFetchCount)
        return try result.get()
    }

    func fetchMessages(handle: String, before: UUID?, after: UUID?, limit: Int) async throws -> ChatMessagePage {
        let result = fetchResults[min(fetches.count, fetchResults.count - 1)]
        fetches.append((handle, before, after, limit))
        await beforeFetchReturns?(fetches.count)
        return try result.get()
    }

    func sendMessage(handle: String, body: String, language: String?, clientID: UUID) async throws -> ChatMessage {
        let scripted = sendResults.isEmpty ? nil : sendResults[min(sends.count, sendResults.count - 1)]
        sends.append((handle, body, language, clientID))
        sentClientIDs.append(clientID)
        await beforeSendReturns?(sends.count)
        if let scripted {
            return try scripted.get()
        }
        return ChatMessage(body: body, fromViewer: true, clientID: clientID)
    }

    func markRead(handle: String, throughMessageID: UUID) async throws {
        reads.append((handle, throughMessageID))
        try readResult.get()
    }

    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        let scripted =
            voiceSendResults.isEmpty ? nil : voiceSendResults[min(voiceSends.count, voiceSendResults.count - 1)]
        voiceSends.append((handle, draft, clientID))
        sentClientIDs.append(clientID)
        await beforeVoiceSendReturns?(voiceSends.count)
        if let scripted {
            return try scripted.get()
        }
        return ChatMessage(
            body: draft.transcript, fromViewer: true, clientID: clientID,
            voice: ChatVoice(durationMs: draft.recording.durationMs))
    }

    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data {
        let scripted = audioResults.isEmpty ? nil : audioResults[min(audioRequests.count, audioResults.count - 1)]
        audioRequests.append((handle, messageID))
        if let scripted {
            return try scripted.get()
        }
        return Self.audio(of: messageID)
    }
}
