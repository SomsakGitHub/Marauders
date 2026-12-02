//
//  AppleChatTranslationEngine.swift
//  Marauders
//

import Foundation
@preconcurrency import Translation

/// Apple Translation behind the chat's translation seam. It answers whether a pair is installed, downloadable or
/// unsupported, and never translates by itself: a view-less session was never proven on a phone for chat, so every
/// translation goes through a session a screen hosts (`needsHostedSession`), one per message, as comments do.
struct AppleChatTranslationEngine: ChatTranslationEngine {
    func status(from sourceCode: String, to targetCode: String) async -> ChatPairStatus {
        let status = await LanguageAvailability().status(
            from: Locale.Language(identifier: sourceCode),
            to: Locale.Language(identifier: targetCode)
        )
        switch status {
        case .installed:
            return .installed
        case .supported:
            return .downloadable
        case .unsupported:
            return .unsupported
        @unknown default:
            return .unsupported
        }
    }

    func translate(_ items: [ChatTranslationItem], from sourceCode: String?, to targetCode: String) async throws
        -> [ChatTranslationOutcome]
    {
        throw ChatTranslationEngineError.needsHostedSession
    }
}
