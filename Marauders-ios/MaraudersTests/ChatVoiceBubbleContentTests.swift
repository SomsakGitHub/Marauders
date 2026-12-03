//
//  ChatVoiceBubbleContentTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What a voice bubble says for each state of its message, as the pure value the view is drawn from: the symbol of its
/// button, its label, its length and state for VoiceOver, and the words under it when the audio did not load. The view is
/// proven by Task 17's UI tests; everything it decides is decided here.
@MainActor
struct ChatVoiceBubbleContentTests {
    private let voice = ChatVoice(durationMs: 12_000)

    private func content(_ state: ChatVoicePlayback.State, subject: ChatVoiceBubbleContent.Subject = .message)
        -> ChatVoiceBubbleContent
    {
        ChatVoiceBubbleContent(voice: voice, state: state, subject: subject)
    }

    // MARK: - Each state

    @Test func anIdleMessageOffersPlayAndNamesItsLength() {
        let idle = content(.idle)

        #expect(idle.phase == .idle)
        #expect(idle.durationText == "0:12")
        #expect(idle.playSymbol == "play.fill")
        #expect(idle.playLabel == String(localized: "Play"))
        #expect(idle.showsSpinner == false)
        #expect(idle.stateText == nil)
        #expect(idle.failureText == nil)
        #expect(idle.accessibilityLabel == String(localized: "Voice message"))
        #expect(idle.accessibilityValue == voice.spokenLength)
    }

    @Test func aPlayingMessageOffersPauseAndSaysPlaying() {
        let playing = content(.playing(progress: 0.4))

        #expect(playing.phase == .playing)
        #expect(playing.playSymbol == "pause.fill")
        #expect(playing.playLabel == String(localized: "Pause"))
        #expect(playing.showsSpinner == false)
        #expect(playing.stateText == String(localized: "Playing"))
        #expect(playing.failureText == nil)
        #expect(playing.accessibilityValue == "\(voice.spokenLength), \(String(localized: "Playing"))")
    }

    @Test func aPausedMessageOffersPlayAndSaysPaused() {
        let paused = content(.paused(progress: 0.4))

        #expect(paused.phase == .paused)
        #expect(paused.playSymbol == "play.fill")
        #expect(paused.playLabel == String(localized: "Play"))
        #expect(paused.stateText == String(localized: "Paused"))
        #expect(paused.accessibilityValue == "\(voice.spokenLength), \(String(localized: "Paused"))")
    }

    @Test func aLoadingMessageShowsASpinnerInPlaceOfItsSymbolAndKeepsItsLength() {
        let loading = content(.loading)

        #expect(loading.phase == .loading)
        #expect(loading.showsSpinner)
        #expect(loading.playLabel == String(localized: "Play"))
        #expect(loading.stateText == nil)
        #expect(loading.failureText == nil)
        #expect(loading.durationText == "0:12")
        #expect(loading.accessibilityValue == voice.spokenLength)
    }

    @Test func aMessageThatDidNotLoadSaysSoAndItsPlayButtonTriesAgain() {
        let failed = content(.failed)

        #expect(failed.phase == .failed)
        #expect(failed.failureText == String(localized: "Couldn't load this voice message. Tap to try again."))
        #expect(failed.playSymbol == "play.fill")
        #expect(failed.playLabel == String(localized: "Play"))
        #expect(failed.showsSpinner == false)
        #expect(failed.stateText == nil)
    }

    // MARK: - The progress is not part of it (R55)

    /// The playback publishes the progress about ten times a second. A bubble whose content did not change is not
    /// redrawn, so only the thin bar, which reads the progress itself, moves.
    @Test func theProgressIsNoPartOfWhatABubbleSays() {
        #expect(content(.playing(progress: 0.1)) == content(.playing(progress: 0.9)))
        #expect(content(.paused(progress: 0.2)) == content(.paused(progress: 0.7)))
        #expect(content(.playing(progress: 0.5)) != content(.paused(progress: 0.5)))
        #expect(content(.idle) != content(.playing(progress: 0)))
    }

    @Test func theBarReadsTheProgressOfAMessageThatPlaysOrIsPausedAndNoneOtherwise() {
        #expect(ChatVoiceBubbleContent.progress(of: .playing(progress: 0.25)) == 0.25)
        #expect(ChatVoiceBubbleContent.progress(of: .paused(progress: 0.75)) == 0.75)
        #expect(ChatVoiceBubbleContent.progress(of: .idle) == 0)
        #expect(ChatVoiceBubbleContent.progress(of: .loading) == 0)
        #expect(ChatVoiceBubbleContent.progress(of: .failed) == 0)
    }

    @Test func theBarNeverLeavesTheTrack() {
        #expect(ChatVoiceBubbleContent.progress(of: .playing(progress: -0.5)) == 0)
        #expect(ChatVoiceBubbleContent.progress(of: .playing(progress: 1.5)) == 1)
        #expect(ChatVoiceBubbleContent.progress(of: .paused(progress: .nan)) == 0)
    }

    // MARK: - A bubble that is not delivered yet (R52)

    /// The label of an unsent voice message is the line the rest of the app shows for it ("Voice message 0:12"), and never
    /// its text, which is empty for audio only. The length is in the label then, so the value says only the state.
    @Test func anUnsentBubbleIsNamedByThePreviewTextAndItsValueIsOnlyItsState() {
        let idle = content(.idle, subject: .unsent)
        #expect(idle.accessibilityLabel == voice.previewText)
        #expect(idle.accessibilityLabel.isEmpty == false)
        #expect(idle.accessibilityValue == "")

        let playing = content(.playing(progress: 0.3), subject: .unsent)
        #expect(playing.accessibilityLabel == voice.previewText)
        #expect(playing.accessibilityValue == String(localized: "Playing"))

        let paused = content(.paused(progress: 0.3), subject: .unsent)
        #expect(paused.accessibilityValue == String(localized: "Paused"))
    }

    @Test func aDeliveredBubbleAndAnUnsentOneDifferOnlyInHowTheyAreNamed() {
        let delivered = content(.playing(progress: 0.5))
        let unsent = content(.playing(progress: 0.5), subject: .unsent)

        #expect(delivered != unsent)
        #expect(delivered.playSymbol == unsent.playSymbol)
        #expect(delivered.durationText == unsent.durationText)
        #expect(delivered.stateText == unsent.stateText)
    }

    // MARK: - What the Play button says

    /// Every state a bubble can be in, with the words the state puts after the length (none for the states that put none).
    private var everyState: [(state: ChatVoicePlayback.State, stateWords: String?)] {
        [
            (.idle, nil),
            (.loading, nil),
            (.playing(progress: 0.4), String(localized: "Playing")),
            (.paused(progress: 0.4), String(localized: "Paused")),
            (.failed, nil),
        ]
    }

    private let everySubject: [ChatVoiceBubbleContent.Subject] = [.message, .unsent]

    /// The Play button is the element VoiceOver lands on, and "Play" alone says neither what it plays nor for how long. So
    /// its value is the length in every state of every bubble: a delivered message's, and the viewer's own that is not
    /// delivered yet (whose bubble carries the length in its label, which the button does not read).
    @Test func thePlayButtonSaysTheLengthInEveryStateOfEveryBubble() {
        for subject in everySubject {
            for (state, _) in everyState {
                let value = content(state, subject: subject).playValue
                #expect(value.contains(voice.spokenLength), "\(subject) \(state)")
            }
        }
    }

    /// "Playing" or "Paused" follows the length, after a comma, while the message is either; the other states add nothing.
    @Test func thePlayButtonAddsPlayingOrPausedAfterTheLengthAndNothingElse() {
        for subject in everySubject {
            for (state, stateWords) in everyState {
                let expected = stateWords.map { "\(voice.spokenLength), \($0)" } ?? voice.spokenLength
                #expect(content(state, subject: subject).playValue == expected, "\(subject) \(state)")
            }
        }
        // As the sentences VoiceOver says, a length that has a comma of its own included.
        #expect(content(.idle, subject: .unsent).playValue == "12 seconds")
        #expect(content(.playing(progress: 0.3), subject: .unsent).playValue == "12 seconds, Playing")
        #expect(content(.paused(progress: 0.3), subject: .unsent).playValue == "12 seconds, Paused")
        let long = ChatVoiceBubbleContent(
            voice: ChatVoice(durationMs: 65_000), state: .playing(progress: 0.2), subject: .unsent)
        #expect(long.playValue == "1 minute, 5 seconds, Playing")
    }

    /// The bubble of a delivered message already says "12 seconds, Playing", and its button says the same.
    @Test func thePlayButtonOfADeliveredMessageSaysWhatTheBubbleSays() {
        for (state, _) in everyState {
            let delivered = content(state)
            #expect(delivered.playValue == delivered.accessibilityValue, "\(state)")
        }
    }

    /// The bubble of an unsent message is named "Voice message 0:12" and says only the state, so as not to say the length
    /// twice. Its button has no such name, so its value is the bubble's with the length put in front.
    @Test func thePlayButtonOfAnUnsentBubbleDiffersFromItsBubbleOnlyByTheLength() {
        for (state, _) in everyState {
            let unsent = content(state, subject: .unsent)
            let bubbleSays = unsent.accessibilityValue
            let expected = bubbleSays.isEmpty ? voice.spokenLength : "\(voice.spokenLength), \(bubbleSays)"
            #expect(unsent.playValue == expected, "\(state)")
            #expect(unsent.playValue != bubbleSays, "\(state)")
        }
    }

    // MARK: - The words under an unsent bubble

    private func unsentItem(body: String, voice: ChatOutbox.Item.Voice? = nil) -> ChatOutbox.Item {
        ChatOutbox.Item(
            clientID: UUID(), handle: "@friend", body: body, voice: voice,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000), state: .sending)
    }

    /// An unsent voice message shows its transcript as a bubble under its voice bubble, and only when the transcript draws
    /// something: audio only (an empty body, or one of spaces, newlines or invisible characters) shows the voice bubble
    /// alone, never an empty text bubble.
    @Test func anUnsentVoiceItemShowsTextUnderItsBubbleOnlyWhenItHasSome() {
        let recording = ChatOutbox.Item.Voice(
            fileURL: URL(filePath: "/tmp/not-a-real-recording.m4a"), durationMs: 12_000, language: nil)

        #expect(unsentItem(body: "", voice: recording).hasVisibleText == false)
        #expect(unsentItem(body: " \n", voice: recording).hasVisibleText == false)
        #expect(unsentItem(body: "\u{200B}", voice: recording).hasVisibleText == false)
        #expect(unsentItem(body: "สวัสดีครับ", voice: recording).hasVisibleText)
        #expect(unsentItem(body: "😀", voice: recording).hasVisibleText)
        #expect(unsentItem(body: "On my way").hasVisibleText)
    }

    // MARK: - The words about the length

    @Test func theVoiceLineIsOneKeyWithTheShownLength() {
        #expect(ChatVoice(durationMs: 12_000).previewText == "Voice message 0:12")
        #expect(ChatVoice(durationMs: 5_000).previewText == "Voice message 0:05")
        #expect(ChatVoice(durationMs: 1).previewText == "Voice message 0:01")
        #expect(ChatVoice(durationMs: 59_600).previewText == "Voice message 1:00")
    }

    /// VoiceOver says "12 seconds", not "zero colon twelve"; the same whole seconds, rounded up, as the shown "0:12".
    @Test func theSpokenLengthIsTheShownLengthInWholeSecondsRoundedUp() {
        #expect(ChatVoice(durationMs: 12_000).spokenLength == "12 seconds")
        #expect(ChatVoice(durationMs: 1_000).spokenLength == "1 second")
        #expect(ChatVoice(durationMs: 65_000).spokenLength == "1 minute, 5 seconds")
        #expect(ChatVoice(durationMs: 1).spokenLength == ChatVoice(durationMs: 1_000).spokenLength)
        #expect(ChatVoice(durationMs: 1_001).spokenLength == ChatVoice(durationMs: 2_000).spokenLength)
        #expect(ChatVoice(durationMs: 59_600).spokenLength == ChatVoice(durationMs: 60_000).spokenLength)
        #expect(ChatVoice(durationMs: 60_000).spokenLength == "1 minute")
    }
}
