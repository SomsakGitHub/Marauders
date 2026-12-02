//
//  CommentTranslation.swift
//  Marauders
//

import Foundation
import NaturalLanguage

/// Decides whether a comment, or a chat message, offers a translation, and from which language. The translation itself
/// runs on the reader's iPhone (Apple Translation); the Worker only stores the original text.
enum CommentTranslation {
    /// Where a translation starts from.
    enum Source: Equatable {
        /// The text declares this language, or the iPhone recognised it with confidence.
        case known(String)
        /// Too short or too mixed to be sure ("ok", "nice"): Apple Translation works out the language itself.
        case detectedByTranslation
    }

    /// How sure the on-device recognizer must be before its guess is handed to Apple Translation as the source.
    static let minimumConfidence = 0.6

    /// What the Translate button translates from, or nil when there is nothing to offer: the comment is in the
    /// viewer's language (declared, or the recognizer's best guess even when unsure), or it has no words at all.
    static func source(for comment: Comment, target: ListeningLanguage?) -> Source? {
        source(forText: comment.body, declaredLanguage: comment.language, target: target)
    }

    /// The same rule for any text, a chat message's included. `declaredLanguage` is the language the sender's iPhone
    /// reported for the text, when it did, and `target` the language the reader reads in. Nil when there is nothing to
    /// translate: the reader has no language, the text is in it (declared, or the recognizer's best guess even when
    /// unsure), or the text has no words at all.
    static func source(forText text: String, declaredLanguage: String?, target: ListeningLanguage?) -> Source? {
        guard let target else { return nil }
        if let declared = declaredLanguage, ListeningLanguage(identifier: declared) != nil {
            return baseCode(of: declared) == target.code ? nil : .known(declared)
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text.trimmingCharacters(in: .whitespacesAndNewlines))
        // Emoji, numbers ("555") and punctuation give no hypothesis: there is nothing to translate.
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first else { return nil }
        let guess = best.key.rawValue
        // A short text in the reader's own language often gets an unsure guess of that language ("nice" is 20%
        // English); it is left as it is rather than offering a translation into itself.
        guard baseCode(of: guess) != target.code else { return nil }
        if best.value >= minimumConfidence, ListeningLanguage(identifier: guess) != nil { return .known(guess) }
        return .detectedByTranslation
    }

    /// The language `text` is surely in, as the app's base code: the declared one, else the recognizer's guess when it
    /// is at least `minimumConfidence` sure of it. Nil for text with no words and for an unsure guess. The chat uses it
    /// to tell a sender who switched to the reader's language from a short or wordless message.
    static func confidentLanguage(ofText text: String, declaredLanguage: String?) -> String? {
        if let declared = declaredLanguage, ListeningLanguage(identifier: declared) != nil {
            return baseCode(of: declared)
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= minimumConfidence,
            ListeningLanguage(identifier: best.key.rawValue) != nil
        else { return nil }
        return baseCode(of: best.key.rawValue)
    }

    /// The language comments open in for a viewer in this country (ISO 3166-1 code): its main language, "TH" is
    /// Thai and "US" English. Nil for an unknown country or one whose language the app cannot translate into.
    static func language(forCountry country: String?) -> ListeningLanguage? {
        guard let country, country.count == 2 else { return nil }
        return ListeningLanguage(
            identifier: Locale.Language(identifier: "und-\(country.uppercased())").maximalIdentifier)
    }

    /// "zh-Hans" and "es-MX" compare as "zh" and "es"; Norwegian variants share the Bokmål code the app uses.
    private static func baseCode(of code: String) -> String {
        ListeningLanguage(identifier: code)?.code ?? code
    }
}
