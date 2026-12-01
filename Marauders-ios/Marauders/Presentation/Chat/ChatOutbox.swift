//
//  ChatOutbox.swift
//  Marauders
//

import Foundation
import Observation

/// Every chat message the viewer wrote that is not delivered yet, and every half-typed draft, per conversation, kept for
/// the whole app session so leaving a screen loses neither. Each send runs in a task the outbox owns, so it outlives
/// the screen it was written on, and the app is held awake while a request is out. Messages of one conversation go out
/// one at a time, in the order written; a failed one does not hold the ones behind it.
@MainActor
@Observable
final class ChatOutbox {
    struct Item: Identifiable, Equatable {
        let clientID: UUID
        let handle: String
        let body: String
        let createdAt: Date
        var state: State
        var id: UUID { clientID }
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
    private let holdAwake: @MainActor (String) -> @MainActor () -> Void
    private let now: () -> Date

    init(
        send: SendChatMessageUseCase,
        holdAwake: @escaping @MainActor (String) -> @MainActor () -> Void = BackgroundExecution.begin,
        now: @escaping () -> Date = Date.init
    ) {
        self.sendMessage = send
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
        let item = Item(clientID: UUID(), handle: handle, body: body, createdAt: now(), state: .sending)
        rows.append(Row(item: item, sequence: nextSequence))
        nextSequence += 1
        drafts[key] = nil
        enqueue(item.clientID, key: key)
    }

    /// Sends a failed item again with the same client id, after whatever its conversation already has queued.
    func retry(_ clientID: UUID) {
        guard let index = rows.firstIndex(where: { $0.item.clientID == clientID }),
            case .failed(_, canRetry: true) = rows[index].item.state
        else { return }
        rows[index].item.state = .sending
        enqueue(clientID, key: UserHandle.normalized(rows[index].item.handle))
    }

    /// Removes the item at once. A request already out for it finishes on its own and its answer changes nothing.
    func discard(_ clientID: UUID) {
        rows.removeAll { $0.item.clientID == clientID }
        for key in queues.keys {
            queues[key]?.removeAll { $0 == clientID }
        }
    }

    /// Removes every item of the conversation at once, the same way.
    func discard(handle: String) {
        let key = UserHandle.normalized(handle)
        rows.removeAll { UserHandle.normalized($0.item.handle) == key }
        queues[key] = []
    }

    /// Who hears a delivered message of the conversation (its screen, while it is open). Nil stops it.
    func setDeliveryHandler(_ handler: ((ChatMessage) -> Void)?, for handle: String) {
        deliveryHandlers[UserHandle.normalized(handle)] = handler
    }

    /// Drops every item and draft. An answer that lands later changes nothing.
    func reset() {
        generation += 1
        rows = []
        drafts = [:]
        queues = [:]
        senders = [:]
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
            let message = try await sendMessage.execute(handle: item.handle, body: item.body, clientID: item.clientID)
            guard generation == self.generation,
                let index = rows.firstIndex(where: { $0.item.clientID == item.clientID })
            else { return }
            rows.remove(at: index)
            deliveryHandlers[key]?(message)
        } catch {
            guard generation == self.generation,
                let index = rows.firstIndex(where: { $0.item.clientID == item.clientID })
            else { return }
            rows[index].item.state = .failed(reason: error.localizedDescription, canRetry: Self.canRetry(error))
        }
    }

    /// False for a refusal that sending again cannot change.
    private static func canRetry(_ error: Error) -> Bool {
        switch error as? ChatError {
        case .notFound, .notMutual, .invalidBody:
            return false
        default:
            return true
        }
    }
}
