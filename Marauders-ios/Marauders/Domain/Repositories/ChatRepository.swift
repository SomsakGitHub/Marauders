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
    /// newer ones (the poll). At most one of them; the Worker answers 400 for both. `ChatMessagePage.hasMore` says
    /// whether the answer left older messages out.
    func fetchMessages(handle: String, before: UUID?, after: UUID?, limit: Int) async throws -> ChatMessagePage
    /// Sends `body` to the account `handle`. `clientID` is made by the app once per message and is the same on every
    /// retry of it: a repeat answers the message that was stored and writes nothing.
    func sendMessage(handle: String, body: String, clientID: UUID) async throws -> ChatMessage
    /// The viewer has seen the conversation up to the message `throughMessageID`. The marker never moves backward.
    func markRead(handle: String, throughMessageID: UUID) async throws
}
