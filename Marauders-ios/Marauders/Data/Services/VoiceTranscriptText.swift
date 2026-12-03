//
//  VoiceTranscriptText.swift
//  Marauders
//

import Foundation
import NaturalLanguage

/// Shapes the text Dictation writes before the sender sees it.
nonisolated enum VoiceTranscriptText {
    /// Dictation writes Thai with no spaces between words, and Apple Translation then misreads it ("เริ่มงานตอนเที่ยง",
    /// "start work at noon", came out as "evening"). For `th` the text is cut into words with `NLTokenizer` and a space
    /// goes between two words that touch. Nothing else changes: whatever already stood between two words (a space,
    /// punctuation) stays where it is, a run of spaces becomes one, and there is no space at either end, so removing
    /// every space gives what removing every space of the input gives. Any other language comes back as it was given.
    static func spaced(_ text: String, languageCode: String) -> String {
        guard languageCode == "th", !text.isEmpty else { return text }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.thai)
        tokenizer.string = text
        var written = ""
        var cursor = text.startIndex
        for word in tokenizer.tokens(for: text.startIndex..<text.endIndex) {
            if cursor < word.lowerBound {
                written += text[cursor..<word.lowerBound]
            } else if !written.isEmpty {
                written += " "
            }
            written += text[word]
            cursor = word.upperBound
        }
        written += text[cursor...]
        return written.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }
}
