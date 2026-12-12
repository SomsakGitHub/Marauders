//
//  CaptionDisplay.swift
//  Marauders
//

import Foundation

/// What one clip's caption shows: the text, translated or as written, and the small note under it that says what
/// translation did, with the one button that goes with it. Only a translation can be hidden by choosing the original;
/// a caption that is being translated, or was not, says so either way, since what it shows is already the original.
struct CaptionDisplay: Equatable {
    enum Note: Equatable {
        /// A spinner, no words.
        case translating
        /// A nil code: Apple Translation did not say which language it translated from. Offers "Show original".
        case translated(fromCode: String?)
        /// The original is showing by choice: only the way back, "Show translation", no sentence.
        case showTranslation
        /// A nil code: the language was found by the framework, so no pair is named. Offers "Download".
        case modelsNotInstalled(fromCode: String?)
        /// Offers "Try Again".
        case failed

        /// The words in the viewer's language; nil for a spinner and for the bare way back.
        var sentence: String? {
            switch self {
            case .translating, .showTranslation:
                return nil
            case .translated(let code):
                guard let code, !code.isEmpty else { return String(localized: "Translated on this iPhone") }
                return String(localized: "Translated on this iPhone from \(Self.languageName(code))")
            case .modelsNotInstalled:
                return String(localized: "Not translated: the language models aren't installed.")
            case .failed:
                return String(localized: "Couldn't translate this caption.")
            }
        }

        /// The title of the note's button; nil when it has none (the spinner).
        var buttonTitle: String? {
            switch self {
            case .translating:
                return nil
            case .translated:
                return String(localized: "Show original")
            case .showTranslation:
                return String(localized: "Show translation")
            case .modelsNotInstalled:
                return String(localized: "Download")
            case .failed:
                return String(localized: "Try Again")
            }
        }

        /// The language's name in the viewer's language, as a chat message's caption names it.
        private static func languageName(_ code: String) -> String {
            ListeningLanguage(identifier: code)?.displayName()
                ?? ListeningLanguage.interfaceLocale.localizedString(forIdentifier: code)
                ?? code
        }
    }

    let text: String
    let note: Note?

    /// A translation already kept wins over `isRunning`; a run in progress hides a missing model and a failure behind
    /// the spinner, so a retry shows it at once.
    static func make(
        caption: String, result: CaptionTranslationModel.Result, showsOriginal: Bool, isRunning: Bool
    ) -> CaptionDisplay {
        switch result {
        case .translated(let text, let fromCode):
            guard !showsOriginal else { return CaptionDisplay(text: caption, note: .showTranslation) }
            return CaptionDisplay(text: text, note: .translated(fromCode: fromCode))
        case _ where isRunning:
            return CaptionDisplay(text: caption, note: .translating)
        case .asWritten:
            return CaptionDisplay(text: caption, note: nil)
        case .notTranslated(.modelsNotInstalled(let fromCode)):
            return CaptionDisplay(text: caption, note: .modelsNotInstalled(fromCode: fromCode))
        case .notTranslated(.failed):
            return CaptionDisplay(text: caption, note: .failed)
        }
    }
}
