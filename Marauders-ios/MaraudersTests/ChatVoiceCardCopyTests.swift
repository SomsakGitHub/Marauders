//
//  ChatVoiceCardCopyTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The words of the review card for each state of its text area, and the rules that decide what the composer region
/// shows: the microphone or the send arrow, and the recording bar, the card or the text composer. The views are proven by
/// Task 17's UI tests; everything they decide is decided here.
@MainActor
struct ChatVoiceCardCopyTests {
    private typealias TextState = ChatVoiceComposer.TextState

    /// One of every state of the text area, the pack in both of its forms (the offer and a running install).
    private let everyState: [TextState] = [
        .writing, .ready("สวัสดี วันนี้เป็นอย่างไรบ้าง"), .nothingHeard, .languageNotEnabled,
        .packMissing(progress: nil), .packMissing(progress: 0), .packMissing(progress: 0.5),
        .packMissing(progress: 1), .failed, .noLanguageChosen,
    ]

    // MARK: - The words of each state

    @Test func everyStateButReadyHasTheWordsOfTheSpecsTable() {
        #expect(TextState.writing.copy(languageName: "Thai") == "Writing it down…")
        #expect(TextState.nothingHeard.copy(languageName: "Thai") == "No words heard.")
        #expect(TextState.languageNotEnabled.copy(languageName: "Thai") == "Can't write down this language yet.")
        #expect(
            TextState.packMissing(progress: nil).copy(languageName: "Russian")
                == "To write down Russian, this iPhone needs a speech pack from Apple.")
        #expect(TextState.failed.copy(languageName: "Thai") == "Couldn't write this down.")
        #expect(TextState.noLanguageChosen.copy(languageName: "Thai") == "Choose the language you spoke.")
    }

    @Test func aReadyCardHasNoCopyBecauseItShowsTheTranscript() {
        #expect(TextState.ready("สวัสดี").copy(languageName: "Thai") == nil)
        // Not even for a transcript that has nothing in it: the composer never makes one, and the card does not invent
        // words for it.
        #expect(TextState.ready("").copy(languageName: "Thai") == nil)
    }

    @Test func thePackTextCarriesTheNameOfTheLanguageAndNoNumber() throws {
        for name in ["Russian", "รัสเซีย", "русский"] {
            for progress in [nil, 0, 0.5, 1] as [Double?] {
                let text = try #require(TextState.packMissing(progress: progress).copy(languageName: name))

                #expect(text.contains(name), "\(name) \(String(describing: progress)): \(text)")
                // The system reports no size and no number: nothing here may look like one, whatever the install says.
                #expect(!text.contains { $0.isNumber }, "\(text)")
                #expect(!text.contains("%"), "\(text)")
            }
        }
    }

    @Test func thePackTextIsTheSameWhateverTheProgressIs() {
        let offer = TextState.packMissing(progress: nil).copy(languageName: "Russian")

        for progress in [0, 0.25, 0.5, 0.999, 1] as [Double] {
            #expect(TextState.packMissing(progress: progress).copy(languageName: "Russian") == offer)
        }
    }

    @Test func theLanguageNameAppearsInTheTextOfThePackOnly() {
        for state in everyState {
            let mentionsIt = state.copy(languageName: "Russian")?.contains("Russian") == true

            if case .packMissing = state {
                #expect(mentionsIt, "\(state)")
            } else {
                #expect(!mentionsIt, "\(state)")
            }
        }
    }

    @Test func noStateShowsEmptyCopyAndOnlyReadyShowsNone() {
        for state in everyState {
            let copy = state.copy(languageName: "Thai")
            if case .ready = state {
                #expect(copy == nil, "\(state)")
            } else {
                #expect(copy?.isEmpty == false, "\(state)")
            }
        }
    }

    @Test func eachStateSaysSomethingOfItsOwn() {
        let texts = [
            TextState.writing, .nothingHeard, .languageNotEnabled, .packMissing(progress: nil), .failed,
            .noLanguageChosen,
        ].map { $0.copy(languageName: "Thai") }

        #expect(Set(texts.compactMap { $0 }).count == texts.count)
    }

    // MARK: - The microphone

    @Test func theMicrophoneShowsOnlyWhileTheFieldIsEmptyAndTheTwoStillFollowEachOther() {
        #expect(ChatVoiceComposer.showsMicrophone(fieldIsEmpty: true, canSend: true))
        #expect(!ChatVoiceComposer.showsMicrophone(fieldIsEmpty: true, canSend: false))
        #expect(!ChatVoiceComposer.showsMicrophone(fieldIsEmpty: false, canSend: true))
        #expect(!ChatVoiceComposer.showsMicrophone(fieldIsEmpty: false, canSend: false))
    }

    @Test func aFieldIsEmptyWhenNothingInItCanBeRead() {
        for draft in ["", " ", "   ", "\n", " \n\t ", "\u{200B}", "\u{2800}"] {
            #expect(ChatVoiceComposer.fieldIsEmpty(draft), "\(draft.unicodeScalars.map(\.value))")
        }
        for draft in ["a", " a ", "สวัสดี", "😀", "\nhi", "x\u{200B}"] {
            #expect(!ChatVoiceComposer.fieldIsEmpty(draft), "\(draft.unicodeScalars.map(\.value))")
        }
    }

    @Test func aDraftThatIsTooLongIsNotEmptyAndKeepsTheSendArrow() {
        let tooLong = String(repeating: "a", count: ChatRules.maxCharacters + 500)

        #expect(!ChatVoiceComposer.fieldIsEmpty(tooLong))
        #expect(
            !ChatVoiceComposer.showsMicrophone(fieldIsEmpty: ChatVoiceComposer.fieldIsEmpty(tooLong), canSend: true))
    }

    // MARK: - What the region shows

    @Test func aRecordingThatRunsIsAlwaysShownWhateverCanSendSays() {
        // The other person may stop following mid-recording: the person must still be able to stop or cancel it.
        #expect(ChatVoiceComposer.region(phase: .recording, canSend: true) == .recording)
        #expect(ChatVoiceComposer.region(phase: .recording, canSend: false) == .recording)
    }

    @Test func aCardIsShownOnlyWhileTheTwoFollowEachOtherAndWaitsOtherwise() {
        #expect(ChatVoiceComposer.region(phase: .review, canSend: true) == .card)
        #expect(ChatVoiceComposer.region(phase: .review, canSend: false) == .text)
    }

    @Test func withNothingToShowTheTextComposerIsShown() {
        #expect(ChatVoiceComposer.region(phase: .idle, canSend: true) == .text)
        #expect(ChatVoiceComposer.region(phase: .idle, canSend: false) == .text)
    }
}
