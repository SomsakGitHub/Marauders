//
//  ChatRepository.swift
//  Marauders
//

import Foundation

/// The viewer's conversations. Every call needs a session: chat has no guest.
protocol ChatRepository: Sendable {
    /// The viewer's conversations, newest first, with the unread count over all of them.
    func fetchInbox() async throws -> ChatInbox
    /// How many conversations are unread.
    func fetchUnreadCount() async throws -> Int
    /// Newest first. `before` is the id of a message the app shows: the page holds older ones. `after` is the same for
    /// newer ones (the poll), and the page holds the newest `limit` of them. At most one of them; the Worker answers 400
    /// for both. For a first or `before` answer `ChatMessagePage.hasMore` says older messages exist; for an `after`
    /// answer it says newer messages were skipped between `after` and the page, not whether older pages exist.
    func fetchMessages(handle: String, before: UUID?, after: UUID?, limit: Int) async throws -> ChatMessagePage
    /// Sends `body` to the account `handle`. `language` is the base language code the sender's iPhone reports for the
    /// text, when it has one: the reader's iPhone starts its translation from it. `clientID` is made by the app once per
    /// message and is the same on every retry of it: a repeat answers the message that was stored and writes nothing.
    func sendMessage(handle: String, body: String, language: String?, clientID: UUID) async throws -> ChatMessage
    /// The viewer has seen the conversation up to the message `throughMessageID`. The marker never moves backward.
    func markRead(handle: String, throughMessageID: UUID) async throws
}
