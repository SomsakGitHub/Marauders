//
//  ChatTranslating.swift
//  Marauders
//

import Foundation

/// Whether this iPhone can translate from one language into another (BCP-47 base codes) without asking anything first.
nonisolated enum ChatPairStatus: Equatable, Sendable {
    /// The language models are on the iPhone: a translation can start at once.
    case installed
    /// The pair is offered, but its models must be downloaded first.
    case downloadable
    /// The iPhone cannot translate this pair.
    case unsupported
}

/// One text to translate, named by the id of the message it belongs to so the answer finds its way back.
nonisolated struct ChatTranslationItem: Equatable, Sendable {
    let id: UUID
    let text: String
}

/// The translation of one item, and the language it was translated from when the engine says so.
nonisolated struct ChatTranslationOutcome: Equatable, Sendable {
    let id: UUID
    let text: String
    let sourceCode: String?
}

nonisolated enum ChatTranslationEngineError: Error, Equatable {
    /// The engine cannot translate without a session a screen hosts: a nil source to detect, or no view-less session.
    case needsHostedSession
    case failed
}

/// Translates chat messages on the reader's iPhone. Codes are BCP-47 base codes ("th", "uk", "zh").
protocol ChatTranslationEngine: Sendable {
    func status(from sourceCode: String, to targetCode: String) async -> ChatPairStatus
    /// The same question for a text whose language the recognizer is unsure of: whether `text` can be translated into
    /// the target now, the engine working out the text's language itself. `.unsupported` when it cannot place the text.
    func status(forText text: String, to targetCode: String) async -> ChatPairStatus
    /// Only for an installed pair. A nil source asks the engine to detect each text; an engine that cannot throws
    /// `needsHostedSession`.
    func translate(_ items: [ChatTranslationItem], from sourceCode: String?, to targetCode: String) async throws
        -> [ChatTranslationOutcome]
}
