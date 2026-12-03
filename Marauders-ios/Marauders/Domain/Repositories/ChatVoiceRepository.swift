//
//  ChatVoiceRepository.swift
//  Marauders
//

import Foundation

/// The voice half of chat. It stands beside `ChatRepository` and does not extend it, so a double that only knows text
/// messages stays as it is; what serves chat conforms to both. Every call needs a session: chat has no guest.
protocol ChatVoiceRepository: Sendable {
    /// Sends the voice message `draft` to the account `handle` and answers the message as it was stored, which carries
    /// `voice`. `clientID` is made by the app once per message and is the same on every retry of it: a repeat answers the
    /// message that was stored and writes nothing.
    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage
    /// The audio (an m4a file) of the voice message `messageID` of the conversation with `handle`.
    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data
}
