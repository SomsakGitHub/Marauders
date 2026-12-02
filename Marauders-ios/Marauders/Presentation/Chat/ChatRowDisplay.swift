//
//  ChatRowDisplay.swift
//  Marauders
//

import Foundation

/// What one chat message shows: the text, translated or as written, and the small caption under it that says what
/// translation did. The original is always shown when there is no translation to show.
struct ChatRowDisplay: Equatable {
    enum Caption: Equatable {
        case translating
        /// A nil code: Apple Translation did not say which language it translated from.
        case translatedFrom(code: String?)
        case modelsNotInstalled(fromCode: String)
        case unsupportedPair
        case failed

        /// The words under the message, in the viewer's language; nil while it is being translated, which shows a
        /// spinner instead.
        var text: String? {
            switch self {
            case .translating:
                return nil
            case .translatedFrom(let code):
                guard let code, !code.isEmpty else { return String(localized: "Translated on this iPhone") }
                return String(localized: "Translated on this iPhone from \(Self.languageName(code))")
            case .modelsNotInstalled:
                return String(localized: "Not translated: the language models aren't installed.")
            case .unsupportedPair:
                return String(localized: "This language pair can't be translated on this iPhone.")
            case .failed:
                return String(localized: "Couldn't translate this message.")
            }
        }

        /// The language's name in the viewer's language, as a comment's caption names it.
        private static func languageName(_ code: String) -> String {
            ListeningLanguage(identifier: code)?.displayName()
                ?? ListeningLanguage.interfaceLocale.localizedString(forIdentifier: code)
                ?? code
        }
    }

    let text: String
    let caption: Caption?

    /// Showing the originals hides a translation only; a message that is being translated, or was not, says so either
    /// way, since what it shows is already the original.
    static func make(message: ChatMessage, result: ChatTranslationModel.Result, showsOriginals: Bool) -> ChatRowDisplay
    {
        switch result {
        case .asWritten:
            return ChatRowDisplay(text: message.body, caption: nil)
        case .translating:
            return ChatRowDisplay(text: message.body, caption: .translating)
        case .translated(let text, let fromCode):
            guard !showsOriginals else { return ChatRowDisplay(text: message.body, caption: nil) }
            return ChatRowDisplay(text: text, caption: .translatedFrom(code: fromCode))
        case .notTranslated(.modelsNotInstalled(let fromCode)):
            return ChatRowDisplay(text: message.body, caption: .modelsNotInstalled(fromCode: fromCode))
        case .notTranslated(.unsupportedPair):
            return ChatRowDisplay(text: message.body, caption: .unsupportedPair)
        case .notTranslated(.failed):
            return ChatRowDisplay(text: message.body, caption: .failed)
        }
    }
}
