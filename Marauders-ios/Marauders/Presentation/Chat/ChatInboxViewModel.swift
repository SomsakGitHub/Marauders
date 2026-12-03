//
//  ChatInboxViewModel.swift
//  Marauders
//

import Foundation
import Observation

/// One line of the inbox: the other person, the last message of the conversation with them, and the newest message the
/// viewer wrote to them that was not sent.
struct ChatInboxRow: Identifiable, Equatable {
    let handle: String
    /// Nil for a person with no avatar, and for a conversation that exists only as unsent messages.
    let avatarURL: URL?
    /// Nil for a conversation that exists only as unsent messages.
    let lastMessage: ChatMessage?
    /// What the newest unsent message of the conversation says about itself, when there is one: its text, or "Voice
    /// message 0:12" for a voice message, which never reads as an empty line however little text it has.
    let unsentPreview: String?
    let isUnread: Bool

    /// The same key every other place that shows the account uses, so a row and the account agree.
    var id: String { UserHandle.normalized(handle) }
}

/// The inbox: the viewer's conversations, newest first, and a row for every person the viewer wrote to without the
/// message being sent, so an unsent message never vanishes. Its answer also sets the unread count.
@MainActor
@Observable
final class ChatInboxViewModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private(set) var state: LoadState = .idle

    /// The Worker's conversations, plus a row for each handle that has only unsent messages (the outbox's failed ones;
    /// a message still going out marks nothing), without any handle the viewer blocked. Newest first by the later of
    /// the last message and the newest unsent one. A tie lists the Worker's rows first, in the Worker's order, then the
    /// unsent-only ones by handle.
    ///
    /// Worked out on every read from the last answer, the outbox and the blocked handles, which are all observed, so a
    /// block or a message that just failed shows at once and not at the next reload.
    var rows: [ChatInboxRow] {
        // `unsentItems` lists the newest first, so the first one of a handle is its newest.
        let newestUnsent = Dictionary(
            outbox.unsentItems.map { (UserHandle.normalized($0.handle), $0) },
            uniquingKeysWith: { newest, _ in newest })
        var entries: [Entry] = []
        for conversation in answer?.items ?? [] where !blocked.isHidden(conversation.handle) {
            let unsent = newestUnsent[conversation.id]
            entries.append(
                Entry(
                    row: ChatInboxRow(
                        handle: conversation.handle, avatarURL: conversation.avatarURL,
                        lastMessage: conversation.lastMessage, unsentPreview: unsent?.previewText,
                        isUnread: conversation.isUnread),
                    activity: max(conversation.lastMessage.createdAt, unsent?.createdAt ?? .distantPast)))
        }
        let listed = Set(entries.map(\.row.id))
        let unsentOnly =
            newestUnsent
            .filter { !listed.contains($0.key) && !blocked.isHidden($0.value.handle) }
            .sorted { $0.key < $1.key }
        for (_, item) in unsentOnly {
            entries.append(
                Entry(
                    row: ChatInboxRow(
                        handle: item.handle, avatarURL: nil, lastMessage: nil, unsentPreview: item.previewText,
                        isUnread: false),
                    activity: item.createdAt))
        }
        // Sorted with the position as the tie-break, so rows stamped alike keep the order they were added in.
        return entries.enumerated()
            .sorted { lhs, rhs in
                lhs.element.activity != rhs.element.activity
                    ? lhs.element.activity > rhs.element.activity : lhs.offset < rhs.offset
            }
            .map(\.element.row)
    }

    /// A row, and when its conversation last moved: what the order is made from.
    private struct Entry {
        let row: ChatInboxRow
        let activity: Date
    }

    /// The last answer that was applied, nil until one is.
    private var answer: ChatInbox?

    /// Given to every request as it goes out. An answer older than the newest one applied is dropped.
    @ObservationIgnored private var lastSequence = 0
    @ObservationIgnored private var appliedSequence = 0

    private let load: LoadChatInboxUseCase
    private let outbox: ChatOutbox
    private let blocked: BlockedHandles
    private let unread: ChatUnreadViewModel

    init(load: LoadChatInboxUseCase, outbox: ChatOutbox, blocked: BlockedHandles, unread: ChatUnreadViewModel) {
        self.load = load
        self.outbox = outbox
        self.blocked = blocked
        self.unread = unread
    }

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await reload()
    }

    /// Asks for the inbox again and sets the unread count from the answer. Rows that are showing stay on screen while
    /// it refreshes, and stay when it fails; the state says so. Only a screen with no answer yet shows `loading`. A
    /// load that was cancelled has not failed: it changes neither the rows nor the state, except that a screen that was
    /// loading for the first time goes back to waiting.
    func reload() async {
        let sequence = nextSequence()
        if answer == nil { state = .loading }
        do {
            let inbox = try await load.execute()
            guard accepts(sequence) else { return }
            answer = inbox
            unread.set(inbox.unreadCount)
            state = .loaded
        } catch {
            guard isCurrent(sequence) else { return }
            // A load that was cancelled (SwiftUI cancels the task that started it when the viewer leaves the screen)
            // has not failed. A screen with no answer yet goes back to waiting, so showing it again loads it.
            if Task.isCancelled {
                if state == .loading { state = .idle }
                return
            }
            AppLog.warning("chat", "inbox load failed: \(error.localizedDescription)")
            state = .failed(error.localizedDescription)
        }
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
        sequence > appliedSequence
    }
}
