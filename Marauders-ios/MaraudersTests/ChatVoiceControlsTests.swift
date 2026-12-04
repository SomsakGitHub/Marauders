//
//  ChatVoiceControlsTests.swift
//  MaraudersTests
//

import Testing

@testable import Marauders

/// The rule that decides what the voice controls of a message row do: Play, and the Listen slot under it. It is the ONLY
/// thing that keeps a tap on Play or Listen from starting while a recording runs, because neither the playback nor the
/// listen model refuses to start (R56 c). So every combination of its three inputs is pinned, not only the ones that
/// matter today.
@MainActor
struct ChatVoiceControlsTests {
    private let offer = ChatListenOffer(languageTag: "ru-RU", languageName: "Russian")

    @Test func playAndListenAreOffWhileARecordingRuns() {
        let offered = ChatVoiceControls(isRecording: true, isSpeaking: false, offer: offer)
        #expect(offered.isPlayEnabled == false)
        #expect(offered.listen == .listen(offer, isEnabled: false))

        let notOffered = ChatVoiceControls(isRecording: true, isSpeaking: false, offer: nil)
        #expect(notOffered.isPlayEnabled == false)
        #expect(notOffered.listen == .hidden)
    }

    @Test func playAndListenAreOnWhenNothingRecords() {
        let offered = ChatVoiceControls(isRecording: false, isSpeaking: false, offer: offer)
        #expect(offered.isPlayEnabled)
        #expect(offered.listen == .listen(offer, isEnabled: true))

        let notOffered = ChatVoiceControls(isRecording: false, isSpeaking: false, offer: nil)
        #expect(notOffered.isPlayEnabled)
        #expect(notOffered.listen == .hidden)
    }

    /// A speech must always have a button that ends it, also when the offer went away while it was spoken (the reading
    /// language changed, "Show originals", the voice was removed), and also if a recording were somehow running.
    @Test func aMessageThatSpeaksShowsStopWhateverTheOfferAndTheRecordingSay() {
        for offer in [offer, nil] {
            for isRecording in [false, true] {
                let controls = ChatVoiceControls(isRecording: isRecording, isSpeaking: true, offer: offer)

                #expect(controls.listen == .stop)
            }
        }
    }

    @Test func everyCombinationOfTheThreeInputsHasItsOwnAnswer() {
        // isRecording, isSpeaking, offered -> Play enabled, the Listen slot
        let table: [(Bool, Bool, Bool, Bool, ChatVoiceControls.Listen)] = [
            (false, false, false, true, .hidden),
            (false, false, true, true, .listen(offer, isEnabled: true)),
            (false, true, false, true, .stop),
            (false, true, true, true, .stop),
            (true, false, false, false, .hidden),
            (true, false, true, false, .listen(offer, isEnabled: false)),
            (true, true, false, false, .stop),
            (true, true, true, false, .stop),
        ]
        for (isRecording, isSpeaking, offered, playIsEnabled, listen) in table {
            let controls = ChatVoiceControls(
                isRecording: isRecording, isSpeaking: isSpeaking, offer: offered ? offer : nil)

            #expect(controls.isPlayEnabled == playIsEnabled)
            #expect(controls.listen == listen)
        }
    }
}
