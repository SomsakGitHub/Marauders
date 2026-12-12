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
        return Self.pairStatus(status)
    }

    /// The framework detects the text's language itself; when it cannot, the text is not translated.
    func status(forText text: String, to targetCode: String) async -> ChatPairStatus {
        do {
            let status = try await LanguageAvailability().status(for: text, to: Locale.Language(identifier: targetCode))
            return Self.pairStatus(status)
        } catch {
            // A short text has no language the framework can name (a caption like "Hello" throws); the text is not logged.
            AppLog.info("caption", "language detection refused: \(error.localizedDescription)")
            return .unsupported
        }
    }

    private static func pairStatus(_ status: LanguageAvailability.Status) -> ChatPairStatus {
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
