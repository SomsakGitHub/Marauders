//
//  ChatVoiceComposerContentTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What the recording bar and the review card say and offer, as the plain values their views are drawn from: the timer,
/// the replay's label and value, the language chip, the words of the text area, Download and Try again. The views are
/// proven by Task 17's UI tests; everything they decide is decided here.
@MainActor
struct ChatVoiceComposerContentTests {
    private typealias TextState = ChatVoiceComposer.TextState

    private let english = Locale(identifier: "en")
    private let thaiLocale = Locale(identifier: "th")

    private func card(
        language: String? = "th", text: TextState = .writing, replay: ChatVoicePlayback.State = .idle,
        enabled: [String] = ["th", "ru"], locale: Locale? = nil, durationMs: Int = 12_000, sendPending: Bool = false
    ) -> ChatVoiceCardContent {
        ChatVoiceCardContent(
            durationMs: durationMs, languageCode: language, textState: text, replay: replay,
            isSendPending: sendPending, enabledLanguageCodes: enabled, locale: locale ?? english)
    }

    /// One of every state of the text area, the pack in both of its forms.
    private let everyText: [TextState] = [
        .writing, .ready("สวัสดี"), .nothingHeard, .languageNotEnabled, .packMissing(progress: nil),
        .packMissing(progress: 0.5), .failed, .noLanguageChosen,
    ]

    // MARK: - The recording bar

    @Test func theTimerReadsTheElapsedTimeOverTheLimit() {
        #expect(ChatVoiceRecordingContent(elapsedMs: 0).timerText == "0:00 / 1:00")
        #expect(ChatVoiceRecordingContent(elapsedMs: 12_000).timerText == "0:12 / 1:00")
        #expect(ChatVoiceRecordingContent(elapsedMs: 59_000).timerText == "0:59 / 1:00")
        #expect(ChatVoiceRecordingContent(elapsedMs: 60_000).timerText == "1:00 / 1:00")
    }

    @Test func theTimerRoundsUpAsTheLengthOfTheCardDoesSoStoppingKeepsWhatItSaid() {
        for elapsed in [1, 250, 11_999, 12_000, 12_001, 59_999, 60_000] {
            let shown = ChatVoiceRecordingContent(elapsedMs: elapsed).elapsedText

            #expect(shown == ChatVoice(durationMs: elapsed).durationText, "\(elapsed) ms")
        }
        #expect(ChatVoiceRecordingContent(elapsedMs: 12_001).elapsedText == "0:13")
    }

    @Test func theTimerNeverReadsPastTheLimitOrBeforeZero() {
        for elapsed in [60_001, 75_000, Int.max] {
            let content = ChatVoiceRecordingContent(elapsedMs: elapsed)

            #expect(content.timerText == "1:00 / 1:00", "\(elapsed) ms")
            #expect(content.elapsedMs == ChatRules.maxVoiceMilliseconds, "\(elapsed) ms")
        }
        for elapsed in [-1, -60_000, Int.min] {
            let content = ChatVoiceRecordingContent(elapsedMs: elapsed)

            #expect(content.timerText == "0:00 / 1:00", "\(elapsed) ms")
            // The length itself stays at zero or above, whatever the text made of a negative one says.
            #expect(content.elapsedMs == 0, "\(elapsed) ms")
        }
    }

    @Test func theTimersLabelIsTheSentenceOfTheBrief() {
        #expect(ChatVoiceRecordingContent(elapsedMs: 12_000).timerLabel == "Recording, 0:12 of 1:00")
        #expect(ChatVoiceRecordingContent(elapsedMs: 0).timerLabel == "Recording, 0:00 of 1:00")
        #expect(ChatVoiceRecordingContent(elapsedMs: 60_000).timerLabel == "Recording, 1:00 of 1:00")
    }

    @Test func theSentencesFixedLimitIsTheLimitOfARecording() {
        // The catalog key is "Recording, %@ of 1:00": if the limit ever changes, so must the key and this test.
        #expect(ChatRules.maxVoiceMilliseconds == 60_000)
        #expect(ChatVoiceRecordingContent(elapsedMs: 0).limitText == "1:00")
    }

    @Test func theStopButtonCarriesTheElapsedTimeAsItsValue() {
        #expect(ChatVoiceRecordingContent(elapsedMs: 12_000).stopValue == "0:12")
        #expect(ChatVoiceRecordingContent(elapsedMs: 0).stopValue == "0:00")
        #expect(ChatVoiceRecordingContent(elapsedMs: 75_000).stopValue == "1:00")
    }

    @Test func whatVoiceOverIsToldChangesOnlyWhenTheShownTextChanges() {
        // The recorder is read every 250 ms; the text shows whole seconds, so four reads say the same thing.
        let shown = ChatVoiceRecordingContent(elapsedMs: 12_001)
        for elapsed in stride(from: 12_001, through: 13_000, by: 250) {
            let content = ChatVoiceRecordingContent(elapsedMs: elapsed)

            #expect(content.timerText == shown.timerText, "\(elapsed) ms")
            #expect(content.timerLabel == shown.timerLabel, "\(elapsed) ms")
            #expect(content.stopValue == shown.stopValue, "\(elapsed) ms")
        }
        for elapsed in [12_000, 13_001] {
            let content = ChatVoiceRecordingContent(elapsedMs: elapsed)

            #expect(content.timerText != shown.timerText, "\(elapsed) ms")
            #expect(content.timerLabel != shown.timerLabel, "\(elapsed) ms")
            #expect(content.stopValue != shown.stopValue, "\(elapsed) ms")
        }
    }

    // MARK: - The replay

    @Test func theReplayIsCalledReplayInEveryState() {
        let states: [ChatVoicePlayback.State] = [
            .idle, .loading, .playing(progress: 0.5), .paused(progress: 0.5), .failed,
        ]

        for state in states {
            #expect(card(replay: state).replayLabel == "Replay", "\(state)")
        }
    }

    @Test func theReplaySaysTheLengthAndWhileItPlaysOrPausesTheState() {
        #expect(card(replay: .idle).replayValue == "12 seconds")
        #expect(card(replay: .playing(progress: 0.3)).replayValue == "12 seconds, Playing")
        #expect(card(replay: .paused(progress: 0.3)).replayValue == "12 seconds, Paused")
        // A message that did not play is played again by the same button, and says its length as before.
        #expect(card(replay: .failed).replayValue == "12 seconds")
        #expect(card(replay: .loading).replayValue == "12 seconds")
    }

    @Test func theReplaysValueIsTheOneTheBubbleOfTheSameRecordingHasAfterItIsSent() {
        // One formatting of a length and of a state, not a second one: the card and the unsent bubble agree.
        let states: [ChatVoicePlayback.State] = [.idle, .playing(progress: 0.2), .paused(progress: 0.2), .failed]
        for state in states {
            let bubble = ChatVoiceBubbleContent(voice: ChatVoice(durationMs: 65_000), state: state, subject: .unsent)

            #expect(card(replay: state, durationMs: 65_000).replayValue == bubble.playValue, "\(state)")
        }
        #expect(card(durationMs: 65_000).replayValue == "1 minute, 5 seconds")
    }

    @Test func theCardShowsTheLengthLikeTheBubbleDoes() {
        #expect(card(durationMs: 12_000).lengthText == "0:12")
        #expect(card(durationMs: 1_001).lengthText == "0:02")
        #expect(card(durationMs: 60_000).lengthText == "1:00")
    }

    @Test func theReplayShowsPauseWhilePlayingAndPlayOtherwise() {
        #expect(card(replay: .idle).replaySymbol == "play.fill")
        #expect(card(replay: .playing(progress: 0)).replaySymbol == "pause.fill")
        #expect(card(replay: .paused(progress: 0.5)).replaySymbol == "play.fill")
        #expect(card(replay: .failed).replaySymbol == "play.fill")
    }

    @Test func theProgressIsNoPartOfWhatACardSays() {
        #expect(card(replay: .playing(progress: 0.1)) == card(replay: .playing(progress: 0.9)))
        #expect(card(replay: .paused(progress: 0.1)) == card(replay: .paused(progress: 0.9)))
        #expect(card(replay: .idle) != card(replay: .playing(progress: 0.1)))
    }

    // MARK: - The language chip

    @Test func theChipNamesTheLanguageOfTheCardAndAsksForNothingMore() {
        let thai = card(language: "th", text: .ready("สวัสดี"))

        #expect(thai.chipLabel == "Spoken language")
        #expect(thai.chipTitle == "Thai")
        #expect(thai.chipValue == "Thai")
        #expect(!thai.chipNeedsChoice)
        #expect(card(language: "ru").chipTitle == "Russian")
        #expect(card(language: "ru").chipValue == "Russian")
    }

    @Test func aCardWithNoLanguageShowsThePlaceholderAndSaysNothingIsSet() {
        let none = card(language: nil, text: .noLanguageChosen)

        #expect(none.chipLabel == "Spoken language")
        #expect(none.chipTitle == "Spoken language")
        #expect(none.chipValue == "Not set")
        #expect(none.chipNeedsChoice)
        #expect(none.words == "Choose the language you spoke.")
    }

    @Test func theChipIsStrongerOnlyWhenNoLanguageIsChosen() {
        for state in everyText {
            #expect(card(text: state).chipNeedsChoice == (state == .noLanguageChosen), "\(state)")
        }
    }

    @Test func theChipListsTheEnabledLanguagesInTheTablesOrderByNameAndMarksTheCurrentOne() {
        let choices = card(language: "ru").choices

        #expect(choices.map(\.code) == ["th", "ru"])
        #expect(choices.map(\.name) == ["Thai", "Russian"])
        #expect(choices.map(\.isCurrent) == [false, true])
        #expect(card(language: "th").choices.map(\.isCurrent) == [true, false])
        #expect(card(language: nil).choices.map(\.isCurrent) == [false, false])
    }

    @Test func theChipListsEveryRowOfTheTranscriptionPlan() {
        let content = ChatVoiceCardContent(
            durationMs: 5_000, languageCode: nil, textState: .noLanguageChosen, replay: .idle, locale: english)

        #expect(content.choices.map(\.code) == VoiceTranscriptionPlan.enabledLanguageCodes)
    }

    @Test func aCodeThatIsNotAListeningLanguageIsSkippedAndNeverShownAsARawCode() {
        let content = card(language: "th", enabled: ["th", "xx", "ru"])

        #expect(content.choices.map(\.code) == ["th", "ru"])
        #expect(!content.choices.map(\.name).contains("xx"))
        // A card that somehow holds such a language does not show the raw code on its chip either.
        let odd = card(language: "xx")
        #expect(odd.chipTitle == "Spoken language")
        #expect(odd.chipValue == "Not set")
    }

    @Test func theNamesAreInTheLanguageOfTheViewer() {
        let thai = card(language: "ru", locale: thaiLocale)

        #expect(thai.choices.map(\.name) == ["ไทย", "รัสเซีย"])
        #expect(thai.chipTitle == "รัสเซีย")
        #expect(thai.chipValue == "รัสเซีย")
    }

    @Test func aLanguageThatIsNotInTheTableIsStillNamedWhenItIsTheCardsOwn() {
        #expect(card(language: "en").chipTitle == "English")
        #expect(card(language: "en").choices.map(\.isCurrent) == [false, false])
    }

    // MARK: - The text area

    @Test func aWritingCardShowsASpinnerAndItsWordsAndOffersNothing() {
        let writing = card(text: .writing)

        #expect(writing.words == "Writing it down…")
        #expect(writing.showsSpinner)
        #expect(!writing.isTranscript)
        #expect(!writing.offersDownload)
        #expect(!writing.offersTryAgain)
    }

    @Test func aReadyCardShowsTheTranscriptAsItIs() {
        let ready = card(text: .ready("สวัสดี วันนี้เป็นอย่างไรบ้าง"))

        #expect(ready.words == "สวัสดี วันนี้เป็นอย่างไรบ้าง")
        #expect(ready.isTranscript)
        #expect(!ready.showsSpinner)
        #expect(!ready.offersDownload)
        #expect(!ready.offersTryAgain)
    }

    @Test func theSpinnerIsWhileItWritesAndTheTranscriptIsOnlyWhenReady() {
        for state in everyText {
            let content = card(text: state)

            #expect(content.showsSpinner == (state == .writing), "\(state)")
            if case .ready = state {
                #expect(content.isTranscript)
            } else {
                #expect(!content.isTranscript, "\(state)")
            }
        }
    }

    // MARK: - A Send that waits for the text (R95)

    /// Send can be pressed while the text is being written: it then waits for the text, and the message goes with it.
    @Test func sendIsEnabledWhileTheTextIsBeingWritten() {
        let writing = card(text: .writing)

        #expect(writing.sendIsEnabled)
        #expect(writing.recordAgainIsEnabled)
        #expect(writing.chipIsEnabled)
        #expect(writing.tryAgainIsEnabled)
        #expect(writing.showsSpinner)
    }

    /// While a Send waits, the four controls that could change what it sends are disabled; the spinner beside "Writing
    /// it down…" stays, and no new words are shown.
    @Test func whileASendWaitsSendRecordAgainTheChipAndTryAgainAreDisabled() {
        for state in everyText {
            let pending = card(text: state, sendPending: true)
            #expect(!pending.sendIsEnabled, "\(state)")
            #expect(!pending.recordAgainIsEnabled, "\(state)")
            #expect(!pending.chipIsEnabled, "\(state)")
            #expect(!pending.tryAgainIsEnabled, "\(state)")

            let idle = card(text: state)
            #expect(idle.sendIsEnabled, "\(state)")
            #expect(idle.recordAgainIsEnabled, "\(state)")
            #expect(idle.chipIsEnabled, "\(state)")
            #expect(idle.tryAgainIsEnabled, "\(state)")
        }
        #expect(card(text: .writing, sendPending: true).words == "Writing it down…")
        #expect(card(text: .writing, sendPending: true).showsSpinner)
    }

    @Test func onlyAFailedCardOffersTryAgain() {
        for state in everyText {
            #expect(card(text: state).offersTryAgain == (state == .failed), "\(state)")
        }
        // The spec's table: nothing heard and a language that is not enabled offer no retry.
        #expect(!card(text: .nothingHeard).offersTryAgain)
        #expect(!card(text: .languageNotEnabled).offersTryAgain)
    }

    @Test func everyStateButReadyWritesTheCopyOfItsState() {
        for state in everyText {
            if case .ready = state { continue }

            #expect(card(language: "th", text: state).words == state.copy(languageName: "Thai"), "\(state)")
            #expect(!card(language: "th", text: state).words.isEmpty, "\(state)")
        }
    }

    @Test func onlyAMissingPackOffersDownloadAndOnlyTheOfferIsEnabled() {
        for state in everyText {
            let content = card(text: state)
            let isPack = state == .packMissing(progress: nil) || state == .packMissing(progress: 0.5)

            #expect(content.offersDownload == isPack, "\(state)")
            #expect(content.downloadIsEnabled == (state == .packMissing(progress: nil)), "\(state)")
        }
    }

    @Test func theOfferOfThePackShowsNoBarAndNoPercent() {
        let offer = card(language: "ru", text: .packMissing(progress: nil))

        #expect(offer.downloadProgress == nil)
        #expect(offer.downloadValue == nil)
        #expect(offer.downloadIsEnabled)
    }

    @Test func aRunningInstallShowsItsBarAndSaysItsPercentAsTheValueOfDownload() {
        #expect(card(text: .packMissing(progress: 0)).downloadProgress == 0)
        #expect(card(text: .packMissing(progress: 0)).downloadValue == "0%")
        #expect(card(text: .packMissing(progress: 0.5)).downloadProgress == 0.5)
        #expect(card(text: .packMissing(progress: 0.5)).downloadValue == "50%")
        #expect(card(text: .packMissing(progress: 1)).downloadValue == "100%")
        #expect(card(text: .packMissing(progress: 0.333)).downloadValue == "33%")
        #expect(!card(text: .packMissing(progress: 0.5)).downloadIsEnabled)
    }

    @Test func aProgressOutsideZeroToOneStaysOnTheBar() {
        #expect(card(text: .packMissing(progress: 1.7)).downloadProgress == 1)
        #expect(card(text: .packMissing(progress: 1.7)).downloadValue == "100%")
        #expect(card(text: .packMissing(progress: -0.3)).downloadProgress == 0)
        #expect(card(text: .packMissing(progress: -0.3)).downloadValue == "0%")
    }

    @Test func noOtherStateHasABarOrAPercent() {
        for state in everyText {
            if case .packMissing = state { continue }

            #expect(card(text: state).downloadProgress == nil, "\(state)")
            #expect(card(text: state).downloadValue == nil, "\(state)")
        }
    }

    @Test func thePackSentenceNamesTheLanguageOfTheCardInTheLanguageOfTheViewer() {
        #expect(
            card(language: "ru", text: .packMissing(progress: nil)).words
                == "To write down Russian, this iPhone needs a speech pack from Apple.")
        #expect(card(language: "th", text: .packMissing(progress: nil)).words.contains("Thai"))
        #expect(card(language: "ru", text: .packMissing(progress: 0.5), locale: thaiLocale).words.contains("รัสเซีย"))
    }

    @Test func thePackSentenceIsTheSameWhileTheInstallRuns() {
        let offer = card(language: "ru", text: .packMissing(progress: nil)).words

        #expect(card(language: "ru", text: .packMissing(progress: 0.5)).words == offer)
        #expect(card(language: "ru", text: .packMissing(progress: 1)).words == offer)
    }
}
