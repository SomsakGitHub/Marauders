//
//  VoiceTranscriptionPlan.swift
//  Marauders
//

import Foundation

/// The languages a voice message can be written down in on the sender's iPhone, and the speech locale each one uses.
///
/// Every row goes through Apple's Dictation recognizer (`DictationTranscriber`, preset `.longDictation`), on the iPhone,
/// with no Speech Recognition permission. The rows were measured on real voices before they were switched on (Task 0 of
/// the voice-message plan). A language leaves the card's chip by deleting its row; nothing else changes.
nonisolated struct VoiceTranscriptionPlan {
    /// One language that can be written down: its base code ("th") and the speech locale that writes it ("th-TH").
    struct Entry: Equatable, Sendable {
        let languageCode: String
        let localeIdentifier: String
    }

    /// The rows, in the order the chip offers them.
    static let entries: [Entry] = [
        Entry(languageCode: "th", localeIdentifier: "th-TH"),
        Entry(languageCode: "ru", localeIdentifier: "ru-RU"),
    ]

    /// The row of a base language code, or nil when the language cannot be written down.
    static func entry(forLanguage code: String) -> Entry? {
        entries.first { $0.languageCode == code }
    }

    /// The base codes that can be written down, in the table's order.
    static var enabledLanguageCodes: [String] {
        entries.map(\.languageCode)
    }
}
