//
//  UITestChatTranslationEngine.swift
//  Marauders
//

import Foundation

/// The chat's translation under UI tests, where the simulator cannot translate: every pair is installed, the seeded
/// messages of the mock chat have fixed English translations, and any other text comes back marked as translated. It
/// detects the language itself, so a nil source never needs a hosted session.
struct UITestChatTranslationEngine: ChatTranslationEngine {
    private static let seeded: [String: (text: String, sourceCode: String)] = [
        "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง": ("Hello! How are you today?", "th"),
        "ดีใจที่ได้คุยกัน": ("Glad to talk with you.", "th"),
        "Привіт! Дякую за підписку.": ("Hi! Thanks for following.", "uk"),
        // The text of the Thai voice message that `UITEST_CHAT_VOICE_SEED` adds (`UITestChatRepository`).
        "ขอบคุณที่ติดตามนะครับ ไว้เจอกัน": ("Thanks for following! See you around.", "th"),
        // The caption that `UITEST_FOREIGN_CAPTION` gives the clips of the mock feed (`UITestFeedRepository`).
        UITestFeedRepository.foreignCaption: ("Morning market in Chiang Mai, so delicious.", "th"),
    ]

    func status(from sourceCode: String, to targetCode: String) async -> ChatPairStatus {
        .installed
    }

    func status(forText text: String, to targetCode: String) async -> ChatPairStatus {
        .installed
    }

    func translate(_ items: [ChatTranslationItem], from sourceCode: String?, to targetCode: String) async throws
        -> [ChatTranslationOutcome]
    {
        items.map { item in
            let seeded = Self.seeded[item.text]
            return ChatTranslationOutcome(
                id: item.id,
                text: seeded?.text ?? "Translated: \(item.text)",
                sourceCode: sourceCode ?? seeded?.sourceCode)
        }
    }
}
