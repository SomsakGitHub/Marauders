//
//  CaptionDisplayTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct CaptionDisplayTests {
    private let caption = "สวัสดีครับ"

    private func make(
        _ result: CaptionTranslationModel.Result, showsOriginal: Bool = false, isRunning: Bool = false
    ) -> CaptionDisplay {
        CaptionDisplay.make(caption: caption, result: result, showsOriginal: showsOriginal, isRunning: isRunning)
    }

    // MARK: - What is shown

    @Test func aCaptionAsWrittenShowsItsTextAndNoNote() {
        #expect(make(.asWritten) == CaptionDisplay(text: caption, note: nil))
    }

    @Test func aTranslationShowsTheTranslatedTextAndSaysFromWhere() {
        let shown = make(.translated(text: "Hello", fromCode: "th"))

        #expect(shown == CaptionDisplay(text: "Hello", note: .translated(fromCode: "th")))
    }

    @Test func showingTheOriginalKeepsOnlyTheWayBack() {
        let shown = make(.translated(text: "Hello", fromCode: "th"), showsOriginal: true)

        #expect(shown == CaptionDisplay(text: caption, note: .showTranslation))
    }

    @Test func whileItTranslatesTheOriginalShowsWithASpinner() {
        #expect(make(.asWritten, isRunning: true) == CaptionDisplay(text: caption, note: .translating))
    }

    @Test func aTranslationAlreadyKeptWinsOverTheRunningFlag() {
        let shown = make(.translated(text: "Hello", fromCode: "th"), isRunning: true)

        #expect(shown == CaptionDisplay(text: "Hello", note: .translated(fromCode: "th")))
    }

    @Test func aMissingModelShowsTheOriginalAndTheDownload() {
        let shown = make(.notTranslated(.modelsNotInstalled(fromCode: "th")))

        #expect(shown == CaptionDisplay(text: caption, note: .modelsNotInstalled(fromCode: "th")))
    }

    @Test func aFailureShowsTheOriginalAndTryAgain() {
        #expect(make(.notTranslated(.failed)) == CaptionDisplay(text: caption, note: .failed))
    }

    @Test func aRetryRunningReplacesTheFailureWithTheSpinner() {
        let shown = make(.notTranslated(.failed), isRunning: true)

        #expect(shown == CaptionDisplay(text: caption, note: .translating))
    }

    @Test func choosingTheOriginalChangesNothingWhenThereIsNoTranslation() {
        #expect(make(.asWritten, showsOriginal: true) == CaptionDisplay(text: caption, note: nil))
        #expect(
            make(.notTranslated(.failed), showsOriginal: true) == CaptionDisplay(text: caption, note: .failed))
        #expect(
            make(.notTranslated(.modelsNotInstalled(fromCode: nil)), showsOriginal: true)
                == CaptionDisplay(text: caption, note: .modelsNotInstalled(fromCode: nil)))
        #expect(
            make(.asWritten, showsOriginal: true, isRunning: true) == CaptionDisplay(text: caption, note: .translating))
    }

    // MARK: - The words of the note

    @Test func theNoteSentences() {
        #expect(
            CaptionDisplay.Note.translated(fromCode: "th").sentence
                == String(localized: "Translated on this iPhone from \(ListeningLanguage.thai.displayName())"))
        #expect(
            CaptionDisplay.Note.translated(fromCode: nil).sentence == String(localized: "Translated on this iPhone"))
        #expect(
            CaptionDisplay.Note.modelsNotInstalled(fromCode: nil).sentence
                == String(localized: "Not translated: the language models aren't installed."))
        #expect(CaptionDisplay.Note.failed.sentence == String(localized: "Couldn't translate this caption."))
        #expect(CaptionDisplay.Note.translating.sentence == nil)
        #expect(CaptionDisplay.Note.showTranslation.sentence == nil)
    }

    @Test func theNoteButtons() {
        #expect(CaptionDisplay.Note.translated(fromCode: nil).buttonTitle == String(localized: "Show original"))
        #expect(CaptionDisplay.Note.showTranslation.buttonTitle == String(localized: "Show translation"))
        #expect(CaptionDisplay.Note.modelsNotInstalled(fromCode: nil).buttonTitle == String(localized: "Download"))
        #expect(CaptionDisplay.Note.failed.buttonTitle == String(localized: "Try Again"))
        #expect(CaptionDisplay.Note.translating.buttonTitle == nil)
    }
}
