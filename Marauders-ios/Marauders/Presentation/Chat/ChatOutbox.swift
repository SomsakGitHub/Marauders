//
//  ChatOutbox.swift
//  Marauders
//

import Foundation
import Observation

/// Every chat message the viewer wrote that is not delivered yet, and every half-typed draft, per conversation, kept for
/// the whole app session so leaving a screen loses neither. A message is text or a voice message. Each send runs in a
/// task the outbox owns, so it outlives the screen it was written on, and the app is held awake while a request is out.
/// Messages of one conversation, text and voice together, go out one at a time, in the order written; a failed one does
/// not hold the ones behind it.
///
/// The recording of a voice item is the outbox's from the moment the item is written. A failed send keeps it, for a retry
/// and for the bubble that replays it. When the message is delivered the file moves into the voice cache under the
/// message's id, so the sender's own bubble needs no download. When the item is removed (one, a whole conversation, or
/// everything at sign-out) the file is deleted through the cache.
@MainActor
@Observable
final class ChatOutbox {
    struct Item: Identifiable, Equatable {
        /// What a voice message holds besides its text: the recording on this iPhone and how it was written down.
        struct Voice: Equatable {
            let fileURL: URL
            let durationMs: Int
            /// Base language code of the text, when the text has one. Nil for audio only.
            let language: String?
        }

        let clientID: UUID
        let handle: String
        /// What the viewer wrote. For a voice message it is the transcript, which is `""` when the message is audio only,
        /// so whatever shows an item as a whole reads `previewText` and never this.
        let body: String
        /// Set for a voice message and nil for text.
        let voice: Voice?
        let createdAt: Date
        var state: State
        var id: UUID { clientID }

        /// What a line that shows the item as a whole says: the text of a text item, and "Voice message 0:12" for a voice
        /// item, whatever its text, so an item with no text is never an empty line.
        var previewText: String {
            guard let voice else { return body }
            let length = ChatVoice(durationMs: voice.durationMs).durationText
            return String(localized: "Voice message \(length)")
        }
    }

    enum State: Equatable {
        /// Waiting for its turn or out on the network.
        case sending
        /// Not sent. `canRetry` is false when sending it again cannot succeed later.
        case failed(reason: String, canRetry: Bool)
    }

    /// An item and when it was written, so equal timestamps can never swap two items.
    private struct Row {
        var item: Item
        let sequence: Int
    }

    /// In the order written.
    private var rows: [Row] = []
    /// Keyed by `UserHandle.normalized`.
    private var drafts: [String: String] = [:]
    /// Keyed by `UserHandle.normalized`.
    @ObservationIgnored private var deliveryHandlers: [String: (ChatMessage) -> Void] = [:]
    /// The client ids waiting for their turn, per conversation, in the order they go out.
    @ObservationIgnored private var queues: [String: [UUID]] = [:]
    /// The task that sends a conversation's queue, while it has one.
    @ObservationIgnored private var senders: [String: Task<Void, Never>] = [:]
    /// Moved on by `reset()`, so an answer to a request from before it changes nothing.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var nextSequence = 0
    private let sendMessage: SendChatMessageUseCase
    private let sendVoiceMessage: SendChatVoiceMessageUseCase
    private let voiceFiles: ChatVoiceCache
    private let holdAwake: @MainActor (String) -> @MainActor () -> Void
    private let now: () -> Date

    /// - Parameters:
    ///   - send: sends a text item.
    ///   - sendVoice: sends a voice item.
    ///   - voiceFiles: where the recording of a delivered voice message moves to, and what deletes the recording of an
    ///     item that is removed.
    init(
        send: SendChatMessageUseCase,
        sendVoice: SendChatVoiceMessageUseCase,
        voiceFiles: ChatVoiceCache,
        holdAwake: @escaping @MainActor (String) -> @MainActor () -> Void = BackgroundExecution.begin,
        now: @escaping () -> Date = Date.init
    ) {
        self.sendMessage = send
        self.sendVoiceMessage = sendVoice
        self.voiceFiles = voiceFiles
        self.holdAwake = holdAwake
        self.now = now
    }

    /// The conversation's items, oldest first.
    func items(for handle: String) -> [Item] {
        let key = UserHandle.normalized(handle)
        return rows.sorted { $0.sequence < $1.sequence }
            .map(\.item)
            .filter { UserHandle.normalized($0.handle) == key }
    }

    /// Every item that was not sent, newest first.
    var unsentItems: [Item] {
        rows.sorted { $0.sequence > $1.sequence }
            .map(\.item)
            .filter {
                if case .failed = $0.state { return true }
                return false
            }
    }

    func draft(for handle: String) -> String {
        drafts[UserHandle.normalized(handle)] ?? ""
    }

    func setDraft(_ text: String, for handle: String) {
        let key = UserHandle.normalized(handle)
        drafts[key] = text.isEmpty ? nil : text
    }

    /// Adds the message with a new client id, sends it after the ones written before it, and clears the draft.
    func send(_ body: String, to handle: String) {
        let key = UserHandle.normalized(handle)
        let item = Item(clientID: UUID(), handle: handle, body: body, voice: nil, createdAt: now(), state: .sending)
        append(item)
        drafts[key] = nil
        enqueue(item.clientID, key: key)
    }

    /// Adds the voice message with a new client id and sends it after the ones written before it, text and voice alike.
    /// The recording's file is the outbox's from now on: the caller must not delete it. A text draft is left as it is,
    /// because a voice message is not written in the text field.
    func sendVoice(_ draft: ChatVoiceDraft, to handle: String) {
        let voice = Item.Voice(
            fileURL: draft.recording.fileURL, durationMs: draft.recording.durationMs, language: draft.language)
        let item = Item(
            clientID: UUID(), handle: handle, body: draft.transcript, voice: voice, createdAt: now(), state: .sending)
        append(item)
        enqueue(item.clientID, key: UserHandle.normalized(handle))
    }

    /// Sends a failed item again with the same client id, and for a voice item the same file, after whatever its
    /// conversation already has queued.
    func retry(_ clientID: UUID) {
        guard let index = rows.firstIndex(where: { $0.item.clientID == clientID }),
            case .failed(_, canRetry: true) = rows[index].item.state
        else { return }
        rows[index].item.state = .sending
        enqueue(clientID, key: UserHandle.normalized(rows[index].item.handle))
    }

    /// Removes the item at once, and deletes its recording when it has one. A request already out for it finishes on its
    /// own and its answer changes nothing: the item is not brought back and no file is adopted.
    func discard(_ clientID: UUID) {
        removeRows { $0.item.clientID == clientID }
        for key in queues.keys {
            queues[key]?.removeAll { $0 == clientID }
        }
    }

    /// Removes every item of the conversation at once, and deletes their recordings, the same way.
    func discard(handle: String) {
        let key = UserHandle.normalized(handle)
        removeRows { UserHandle.normalized($0.item.handle) == key }
        queues[key] = []
    }

    /// Who hears a delivered message of the conversation (its screen, while it is open). Nil stops it.
    func setDeliveryHandler(_ handler: ((ChatMessage) -> Void)?, for handle: String) {
        deliveryHandlers[UserHandle.normalized(handle)] = handler
    }

    /// Drops every item, recordings included (the ones of requests that are out too), and every draft. An answer that
    /// lands later changes nothing: it neither brings an item back nor moves a file into the cache.
    func reset() {
        generation += 1
        removeRows { _ in true }
        drafts = [:]
        queues = [:]
        senders = [:]
    }

    // MARK: - Rows

    private func append(_ item: Item) {
        rows.append(Row(item: item, sequence: nextSequence))
        nextSequence += 1
    }

    /// Takes out the rows `isRemoved` picks and deletes the recording of each voice item among them. This is the one place
    /// where removing an item deletes its file; a delivered message's file is moved by `deliver`, not deleted.
    private func removeRows(where isRemoved: (Row) -> Bool) {
        let removed = rows.filter(isRemoved)
        rows.removeAll(where: isRemoved)
        for row in removed {
            if let voice = row.item.voice { voiceFiles.discard(voice.fileURL) }
        }
    }

    // MARK: - Sending

    private func enqueue(_ clientID: UUID, key: String) {
        queues[key, default: []].append(clientID)
        guard senders[key] == nil else { return }
        let generation = generation
        senders[key] = Task { [weak self] in
            await self?.sendQueue(of: key, generation: generation)
        }
    }

    /// Sends the conversation's queue one item at a time until it is empty.
    private func sendQueue(of key: String, generation: Int) async {
        while generation == self.generation, let clientID = queues[key]?.first {
            queues[key]?.removeFirst()
            guard let item = rows.first(where: { $0.item.clientID == clientID })?.item else { continue }
            await deliver(item, key: key, generation: generation)
        }
        guard generation == self.generation else { return }
        senders[key] = nil
        queues[key] = nil
    }

    private func deliver(_ item: Item, key: String, generation: Int) async {
        let release = holdAwake("chat-send")
        defer { release() }
        do {
            let message = try await post(item)
            // An item that was removed while its request was out, and every item of a session that ended, is not here any
            // more (or this is not its generation): the answer changes nothing, and no file is adopted.
            guard generation == self.generation,
                let index = rows.firstIndex(where: { $0.item.clientID == item.clientID })
            else { return }
            // The audio goes into the cache before the item is removed and its screen is told, so the bubble that takes
            // the item's place finds it there.
            if let voice = item.voice { keepAudio(at: voice.fileURL, ofMessage: message.id) }
            rows.remove(at: index)
            deliveryHandlers[key]?(message)
        } catch {
            guard generation == self.generation,
                let index = rows.firstIndex(where: { $0.item.clientID == item.clientID })
            else { return }
            rows[index].item.state = .failed(reason: error.localizedDescription, canRetry: Self.canRetry(error))
        }
    }

    /// Sends the item on the route of its kind. A retry is the same call: the item's client id, and for a voice item the
    /// same file, so the Worker answers the message it stored and writes nothing twice.
    private func post(_ item: Item) async throws -> ChatMessage {
        guard let voice = item.voice else {
            return try await sendMessage.execute(handle: item.handle, body: item.body, clientID: item.clientID)
        }
        let draft = ChatVoiceDraft(
            recording: ChatVoiceRecording(fileURL: voice.fileURL, durationMs: voice.durationMs),
            transcript: item.body, language: voice.language)
        return try await sendVoiceMessage.execute(handle: item.handle, draft: draft, clientID: item.clientID)
    }

    /// Moves the recording of a delivered voice message into the voice cache as the audio of message `id`. The message
    /// is on the server whatever happens here, so when the file cannot be moved the message still counts as delivered:
    /// the recording is deleted so that it does not stay on the iPhone, and the bubble downloads the audio when it is
    /// played. Never throws, so a delivered item can never be left in the outbox because of its file.
    private func keepAudio(at file: URL, ofMessage id: UUID) {
        do {
            try voiceFiles.adopt(file, forMessage: id)
        } catch {
            voiceFiles.discard(file)
            AppLog.warning("voice", "the audio of a delivered voice message was not cached: \(Self.describe(error))")
        }
    }

    /// False for a refusal that sending again cannot change.
    private static func canRetry(_ error: Error) -> Bool {
        switch error as? ChatError {
        case .notFound, .notMutual, .invalidBody, .invalidVoice:
            return false
        default:
            return true
        }
    }

    /// The domain and code of an error: enough to find it again, and no path or name.
    private static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}
