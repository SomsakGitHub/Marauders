//
//  ChatConversationViewModel.swift
//  Marauders
//

import Foundation
import Observation

/// One conversation: its newest page, the newer messages a poll brings while it is on screen, the older pages the viewer
/// scrolls to, the messages the outbox delivers, and the viewer's own messages that are not delivered yet.
@MainActor
@Observable
final class ChatConversationViewModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
        /// The other person is gone or a block hides them (404). Polling ends.
        case unavailable
    }

    /// The other person.
    let handle: String
    private(set) var state: LoadState = .idle
    /// Newest first.
    private(set) var messages: [ChatMessage] = []
    /// Whether the two follow each other now, from the newest answer.
    private(set) var canSend = false
    /// Whether older messages exist than the oldest one listed. Only a load, a reload and an older page set it: a poll's
    /// answer speaks of the messages newer than the list, not of older ones.
    private(set) var hasMore = false

    /// The outbox's draft for this conversation, so leaving the screen keeps it.
    var draft: String {
        get { outbox.draft(for: handle) }
        set { outbox.setDraft(newValue, for: handle) }
    }

    /// The viewer's messages that are not delivered yet, oldest first. One whose message the list already holds (a poll
    /// brought it before the send's own answer) is left out, so it shows once.
    var pending: [ChatOutbox.Item] {
        let listed = Set(messages.compactMap(\.clientID))
        return outbox.items(for: handle).filter { !listed.contains($0.clientID) }
    }

    var canPost: Bool {
        state == .loaded && canSend && ChatRules.normalized(draft) != nil
    }

    /// Characters left in the draft, counted as the Worker counts them; negative once it is too long.
    var remainingCharacters: Int {
        ChatRules.maxCharacters
            - CommentRules.characterCount(draft.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Called after each read marker that went through, so the unread count can follow.
    @ObservationIgnored var onUnreadChanged: () -> Void = {}

    /// Given to every request as it goes out. An answer older than the newest one applied is dropped.
    @ObservationIgnored private var lastSequence = 0
    @ObservationIgnored private var appliedSequence = 0
    /// Where a poll asks from: the newest message of the last applied answer of a load, reload or poll. Never a message
    /// the outbox delivered: a message the other person sent just before it is older than it, so a poll from it would
    /// never bring that message. An older page leaves it alone.
    @ObservationIgnored private var pollCursor: UUID?
    /// Where an older page asks from: the oldest message of the last applied load, reload, replacing poll or older page.
    /// Never a message the outbox delivered: a repeated send is answered with the message stored long ago, which can be
    /// older than the whole list, and an older page from it would skip the history in between.
    @ObservationIgnored private var olderCursor: UUID?
    @ObservationIgnored private var isLoadingOlder = false
    @ObservationIgnored private var isVisible = false
    /// The message the read marker went through last, and the one a request is out for.
    @ObservationIgnored private var markedReadID: UUID?
    @ObservationIgnored private var markingReadID: UUID?

    private let loadMessages: LoadChatMessagesUseCase
    private let markRead: MarkChatReadUseCase
    private let outbox: ChatOutbox
    private let playback: ChatVoicePlayback?
    private let pollInterval: Duration
    private let sleep: @Sendable (Duration) async throws -> Void

    /// `playback` is the voice playback the conversation's bubbles use. A message the outbox delivers, and an item the
    /// viewer removes, end the replay of their own unsent bubble through it, so a bubble never plays on after it has been
    /// replaced or removed; a conversation built without one has no voice bubbles to end.
    init(
        handle: String,
        loadMessages: LoadChatMessagesUseCase,
        markRead: MarkChatReadUseCase,
        outbox: ChatOutbox,
        playback: ChatVoicePlayback? = nil,
        pollInterval: Duration = ChatRules.openConversationPollInterval,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.handle = handle
        self.loadMessages = loadMessages
        self.markRead = markRead
        self.outbox = outbox
        self.playback = playback
        self.pollInterval = pollInterval
        self.sleep = sleep
    }

    /// Loads unless a list or an answer is there. A load still out does not stop it: the screen's task that started it
    /// may have been cancelled, and the newer answer wins (the older one is dropped by its sequence).
    func loadIfNeeded() async {
        guard state == .idle || state == .loading else { return }
        await reload()
    }

    /// Loads the newest page and replaces the list with it. A list that is showing stays on screen meanwhile.
    func reload() async {
        guard state != .unavailable else { return }
        let sequence = nextSequence()
        let before = state
        if state != .loaded { state = .loading }
        do {
            let page = try await loadMessages.execute(handle: handle)
            guard accepts(sequence) else { return }
            messages = page.items
            pollCursor = page.items.first?.id
            olderCursor = page.items.last?.id
            hasMore = page.hasMore
            canSend = page.canSend
            state = .loaded
            await markReadIfNeeded()
        } catch {
            guard isCurrent(sequence) else { return }
            // A load that was cancelled (SwiftUI cancels the task that started it when the scene phase changes or the
            // viewer leaves the screen) has not failed. The state goes back to what it was; a first load (idle or
            // loading before) goes back to waiting, so showing it again loads it. Only while it still says loading: an
            // answer of another load may have been applied meanwhile.
            if Task.isCancelled {
                if state == .loading { state = before == .loading ? .idle : before }
                return
            }
            if endsConversation(error) { return }
            AppLog.warning("chat", "load failed: \(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
    }

    /// Fetches the page before the oldest message fetched (`olderCursor`). A failure keeps the list, and the next call
    /// tries again.
    func loadOlder() async {
        guard state == .loaded, hasMore, !isLoadingOlder, let oldest = olderCursor else { return }
        let sequence = nextSequence()
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await loadMessages.execute(handle: handle, before: oldest)
            guard accepts(sequence) else { return }
            let added = merge(page.items)
            olderCursor = page.items.last?.id ?? olderCursor
            // A page that adds nothing would be asked for again, with the same message, for as long as it shows.
            hasMore = page.hasMore && added
            canSend = page.canSend
            await markReadIfNeeded()
        } catch {
            guard isCurrent(sequence) else { return }
            if endsConversation(error) { return }
            // A request that was cancelled has not failed.
            if Task.isCancelled { return }
            AppLog.warning("chat", "load older failed: \(error.localizedDescription)")
        }
    }

    /// Asks for the messages newer than the newest one fetched (`pollCursor`) and adds them. An answer that skipped some
    /// (`hasMore`) replaces the list instead, so it never has a hole; the skipped ones are then older pages. A failure
    /// changes nothing.
    func poll() async {
        guard state == .loaded else { return }
        let sequence = nextSequence()
        do {
            let page = try await loadMessages.execute(handle: handle, after: pollCursor)
            guard accepts(sequence) else { return }
            if page.hasMore {
                messages = page.items
                pollCursor = page.items.first?.id
                olderCursor = page.items.last?.id
                hasMore = true
            } else {
                merge(page.items)
                pollCursor = page.items.first?.id ?? pollCursor
            }
            canSend = page.canSend
            await markReadIfNeeded()
        } catch {
            guard isCurrent(sequence) else { return }
            if endsConversation(error) { return }
            if Task.isCancelled { return }
            AppLog.warning("chat", "poll failed: \(error.localizedDescription)")
        }
    }

    /// Polls every `pollInterval` until the task is cancelled or the conversation is no longer available.
    func runPolling() async {
        while !Task.isCancelled, state != .unavailable {
            do {
                try await sleep(pollInterval)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await poll()
        }
    }

    /// What the screen runs while it shows and the app is active: loads the conversation, takes the messages the outbox
    /// delivers and moves the read marker, and polls until the task is cancelled. A list loaded before this appearance
    /// is polled at once: while the screen was hidden nobody heard a delivery, and the other person may have written,
    /// so waiting for the first interval would leave both out for that long. Never straight after the first load.
    func stayCurrent() async {
        let wasLoaded = state == .loaded
        await loadIfNeeded()
        guard !Task.isCancelled else { return }
        setVisible(true)
        if wasLoaded {
            await poll()
            guard !Task.isCancelled else { return }
        }
        await runPolling()
    }

    /// Hands the draft to the outbox, which clears it and sends it.
    func send() {
        guard canPost, let body = ChatRules.normalized(draft) else { return }
        outbox.send(body, to: handle)
    }

    func retry(_ item: ChatOutbox.Item) {
        outbox.retry(item.clientID)
    }

    /// Removes the item, and a voice item's recording with it. A replay of that recording ends first, before the discard
    /// deletes the file: nothing may play on with no bubble to show it, as `endLocalReplay(ofDelivered:)` says of a
    /// delivery. Only the item's own replay: a message that plays under its own id is never cut.
    func remove(_ item: ChatOutbox.Item) {
        playback?.stop(ifEngagedBy: item.clientID)
        outbox.discard(item.clientID)
    }

    /// True while the screen is on screen and the app is active: delivered messages join the list and the read
    /// marker follows the other person's newest message.
    func setVisible(_ visible: Bool) {
        isVisible = visible
        guard visible else {
            outbox.setDeliveryHandler(nil, for: handle)
            return
        }
        outbox.setDeliveryHandler({ [weak self] message in self?.receive(message) }, for: handle)
        Task { [weak self] in await self?.markReadIfNeeded() }
    }

    // MARK: - Answers

    private func nextSequence() -> Int {
        lastSequence += 1
        return lastSequence
    }

    /// True when no newer answer was applied, and records this one as the newest applied.
    private func accepts(_ sequence: Int) -> Bool {
        guard isCurrent(sequence) else { return false }
        appliedSequence = sequence
        return true
    }

    private func isCurrent(_ sequence: Int) -> Bool {
        sequence > appliedSequence && state != .unavailable
    }

    /// A 404 ends the conversation: the other person is gone or a block hides them. The viewer's messages to them that
    /// were not sent go too: the screen closes, so nothing could offer to remove them, and the inbox would keep a row
    /// for them that opens a conversation which closes again. The banner the screen shows as it closes says why.
    private func endsConversation(_ error: Error) -> Bool {
        guard let error = error as? ChatError, error == .notFound else { return false }
        state = .unavailable
        outbox.discard(handle: handle)
        return true
    }

    /// A message the outbox delivered. It counts as an answer newer than every request still out; a poll dropped for
    /// that loses nothing, since the poll cursor does not move and the next poll asks from the same place.
    private func receive(_ message: ChatMessage) {
        guard state != .unavailable else { return }
        endLocalReplay(ofDelivered: message)
        if state == .loaded { appliedSequence = nextSequence() }
        merge([message])
    }

    /// The unsent bubble of a voice message replays its own file under the item's client id, and the delivered message
    /// is a new bubble under the server's id that is idle: a replay that is still going would play on with no bubble to
    /// show it. It ends here, but only when it belongs to this message: a delivered message must never cut another one
    /// that plays under its own id, nor the one that plays now after this one's replay failed.
    private func endLocalReplay(ofDelivered message: ChatMessage) {
        guard let playback, let clientID = message.clientID else { return }
        playback.stop(ifEngagedBy: clientID)
    }

    /// Adds the messages the list does not hold yet and keeps it newest first. Answers whether one was added.
    @discardableResult
    private func merge(_ incoming: [ChatMessage]) -> Bool {
        let held = Set(messages.map(\.id))
        let fresh = incoming.filter { !held.contains($0.id) }
        guard !fresh.isEmpty else { return false }
        // Sorted with the position as the tie-break, so messages stamped alike keep their order.
        messages = (fresh + messages).enumerated()
            .sorted { lhs, rhs in
                lhs.element.createdAt != rhs.element.createdAt
                    ? lhs.element.createdAt > rhs.element.createdAt : lhs.offset < rhs.offset
            }
            .map(\.element)
        return true
    }

    // MARK: - Read

    /// Moves the read marker to the other person's newest message shown, while the screen is visible and when that
    /// message changed since the last marker that went through. A failure is not recorded, so a later poll or showing
    /// the screen again tries again; it shows no error.
    private func markReadIfNeeded() async {
        guard isVisible, state == .loaded,
            let target = messages.first(where: { !$0.fromViewer })?.id,
            target != markedReadID, target != markingReadID
        else { return }
        markingReadID = target
        defer { if markingReadID == target { markingReadID = nil } }
        do {
            try await markRead.execute(handle: handle, throughMessageID: target)
            guard state != .unavailable else { return }
            markedReadID = target
            onUnreadChanged()
        } catch {
            if endsConversation(error) { return }
            AppLog.warning("chat", "mark read failed: \(error.localizedDescription)")
        }
    }
}
