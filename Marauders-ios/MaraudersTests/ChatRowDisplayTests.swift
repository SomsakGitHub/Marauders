//
//  ChatRowDisplayTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatRowDisplayTests {
    private let thaiMessage = ChatMessage(body: "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง")

    private func display(
        _ result: ChatTranslationModel.Result, message: ChatMessage? = nil, showsOriginals: Bool = false
    ) -> ChatRowDisplay {
        ChatRowDisplay.make(message: message ?? thaiMessage, result: result, showsOriginals: showsOriginals)
    }

    // MARK: - Translated

    @Test func aTranslatedMessageShowsTheTranslationWithWhereItCameFrom() {
        let shown = display(.translated(text: "Hello, how are you today?", fromCode: "th"))

        #expect(shown == ChatRowDisplay(text: "Hello, how are you today?", caption: .translatedFrom(code: "th")))
    }

    @Test func aTranslationWithNoKnownSourceKeepsANilCode() {
        let shown = display(.translated(text: "Hello", fromCode: nil))

        #expect(shown == ChatRowDisplay(text: "Hello", caption: .translatedFrom(code: nil)))
    }

    @Test func showingOriginalsShowsATranslatedMessageAsWrittenWithNoCaption() {
        let shown = display(.translated(text: "Hello, how are you today?", fromCode: "th"), showsOriginals: true)

        #expect(shown == ChatRowDisplay(text: thaiMessage.body, caption: nil))
    }

    // MARK: - As written

    @Test func aMessageAsWrittenShowsTheOriginalWithNoCaption() {
        #expect(display(.asWritten) == ChatRowDisplay(text: thaiMessage.body, caption: nil))
        #expect(display(.asWritten, showsOriginals: true) == ChatRowDisplay(text: thaiMessage.body, caption: nil))
    }

    @Test func anEmojiOnlyMessageShowsAsWrittenWithNoCaption() {
        let emoji = ChatMessage(body: "😀👍")

        #expect(display(.asWritten, message: emoji) == ChatRowDisplay(text: "😀👍", caption: nil))
    }

    // MARK: - Not translated

    @Test func missingModelsShowTheOriginalWithTheirCaption() {
        let shown = display(.notTranslated(.modelsNotInstalled(fromCode: "uk")))

        #expect(shown == ChatRowDisplay(text: thaiMessage.body, caption: .modelsNotInstalled(fromCode: "uk")))
    }

    @Test func missingModelsForAMessageWhoseLanguageIsUnknownShowTheSameNoteAsAnyOther() {
        let shown = display(.notTranslated(.modelsNotInstalled(fromCode: nil)))

        #expect(shown == ChatRowDisplay(text: thaiMessage.body, caption: .modelsNotInstalled(fromCode: nil)))
        #expect(
            ChatRowDisplay.Caption.modelsNotInstalled(fromCode: nil).text
                == String(localized: "Not translated: the language models aren't installed."))
    }

    @Test func anUnsupportedPairShowsTheOriginalWithItsCaption() {
        let shown = display(.notTranslated(.unsupportedPair))

        #expect(shown == ChatRowDisplay(text: thaiMessage.body, caption: .unsupportedPair))
    }

    @Test func aFailedTranslationShowsTheOriginalWithItsCaption() {
        let shown = display(.notTranslated(.failed))

        #expect(shown == ChatRowDisplay(text: thaiMessage.body, caption: .failed))
    }

    @Test func showingOriginalsKeepsTheReasonAMessageWasNotTranslated() {
        let shown = display(.notTranslated(.failed), showsOriginals: true)

        #expect(shown == ChatRowDisplay(text: thaiMessage.body, caption: .failed))
    }

    // MARK: - Translating

    @Test func aMessageBeingTranslatedShowsTheOriginalWhileItWaits() {
        let shown = display(.translating)

        #expect(shown == ChatRowDisplay(text: thaiMessage.body, caption: .translating))
    }

    // MARK: - A voice message

    private let audioOnly = ChatMessage(body: "", voice: ChatVoice(durationMs: 12_000))
    private let noText = ChatRowDisplay(
        text: String(localized: "No text for this message."), caption: nil, isPlaceholder: true)

    private var everyResult: [ChatTranslationModel.Result] {
        [
            .asWritten, .translating, .translated(text: "Hello", fromCode: "th"),
            .translated(text: "Hello", fromCode: nil), .translated(text: "", fromCode: "th"),
            .notTranslated(.modelsNotInstalled(fromCode: "th")), .notTranslated(.modelsNotInstalled(fromCode: nil)),
            .notTranslated(.unsupportedPair), .notTranslated(.failed),
        ]
    }

    @Test func aVoiceMessageWithNoTextShowsThePlaceholderAndNoCaptionInEveryResult() {
        for result in everyResult {
            for showsOriginals in [false, true] {
                #expect(display(result, message: audioOnly, showsOriginals: showsOriginals) == noText)
            }
        }
        #expect(noText.text == "No text for this message.")
        #expect(noText.caption == nil)
    }

    @Test func aVoiceMessageWhoseTextDrawsNothingShowsThePlaceholderToo() {
        for body in [" ", "\n\t ", "\u{200B}", "\u{2800}", "\u{FFFC}"] {
            let silent = ChatMessage(body: body, voice: ChatVoice(durationMs: 3_000))

            #expect(display(.asWritten, message: silent) == noText)
            #expect(display(.translating, message: silent) == noText)
        }
    }

    @Test func aVoiceMessageWithTextBehavesAsText() {
        let spoken = ChatMessage(body: thaiMessage.body, language: "th", voice: ChatVoice(durationMs: 12_000))

        #expect(display(.asWritten, message: spoken) == ChatRowDisplay(text: spoken.body, caption: nil))
        #expect(
            display(.translating, message: spoken) == ChatRowDisplay(text: spoken.body, caption: .translating))
        #expect(
            display(.translated(text: "Hello", fromCode: "th"), message: spoken)
                == ChatRowDisplay(text: "Hello", caption: .translatedFrom(code: "th")))
        #expect(
            display(.translated(text: "Hello", fromCode: "th"), message: spoken, showsOriginals: true)
                == ChatRowDisplay(text: spoken.body, caption: nil))
        #expect(
            display(.notTranslated(.failed), message: spoken) == ChatRowDisplay(text: spoken.body, caption: .failed))
        for result in everyResult {
            #expect(display(result, message: spoken).isPlaceholder == false)
        }
    }

    @Test func onlyAVoiceMessageGetsThePlaceholder() {
        let blankText = ChatMessage(body: " ")

        #expect(display(.asWritten, message: blankText) == ChatRowDisplay(text: " ", caption: nil))
        #expect(display(.asWritten, message: blankText).isPlaceholder == false)
        #expect(ChatRowDisplay(text: "x", caption: nil).isPlaceholder == false)
    }

    @Test func aMessageHasVisibleTextWhenItsBodyDrawsSomething() {
        #expect(ChatMessage(body: "").hasVisibleText == false)
        #expect(ChatMessage(body: " \n").hasVisibleText == false)
        #expect(ChatMessage(body: "\u{200B}").hasVisibleText == false)
        #expect(ChatMessage(body: "😀").hasVisibleText)
        #expect(ChatMessage(body: " ok ").hasVisibleText)
        #expect(ChatMessage(body: "", voice: ChatVoice(durationMs: 1_000)).hasVisibleText == false)
    }

    // MARK: - Caption text

    @Test func aTranslationFromAnUnknownLanguageNeverNamesAnEmptyLanguage() {
        let text = ChatRowDisplay.Caption.translatedFrom(code: nil).text

        #expect(text == String(localized: "Translated on this iPhone"))
    }

    @Test func aTranslationFromAKnownLanguageNamesIt() {
        let text = ChatRowDisplay.Caption.translatedFrom(code: "th").text

        #expect(text == String(localized: "Translated on this iPhone from \(ListeningLanguage.thai.displayName())"))
    }

    @Test func eachReasonHasItsOwnWordsAndTranslatingHasNone() {
        #expect(
            ChatRowDisplay.Caption.modelsNotInstalled(fromCode: "uk").text
                == String(localized: "Not translated: the language models aren't installed."))
        #expect(
            ChatRowDisplay.Caption.unsupportedPair.text
                == String(localized: "This language pair can't be translated on this iPhone."))
        #expect(ChatRowDisplay.Caption.failed.text == String(localized: "Couldn't translate this message."))
        #expect(ChatRowDisplay.Caption.translating.text == nil)
    }
}
