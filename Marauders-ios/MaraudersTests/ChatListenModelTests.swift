//
//  ChatListenModelTests.swift
//  Marauders
//

import Foundation
import Observation
import Testing
import os

@testable import Marauders

/// The Listen button's model over a fake speaker, a fake voice chooser and the REAL audio coordinator.
///
/// What these tests guard most is the offer (R42: only a translation, of someone else's message, that has text to say and
/// a voice to say it with) and the model's order and states (R43). Each is read as the FINAL state: `isSpeaking` of each
/// message, `spokenText`, the output the coordinator calls current, and the exact list of everything that happened to the
/// sound (what the speaker was asked, which other outputs were stopped, and in which order), not only that something
/// was called.
///
/// Nothing here speaks: the speaker is a fake, so the Mac stays silent.
@MainActor
struct ChatListenModelTests {
    typealias Output = ChatAudioCoordinator.Output

    // MARK: - Fakes

    /// Everything that happens to the sound, in the order it happens.
    @MainActor
    final class SoundLog {
        /// Main-actor isolated like `Output`, whose `Equatable` conformance it uses.
        @MainActor
        enum Event: Equatable {
            case speak(String, languageTag: String)
            case speakerStop
            /// The coordinator stopped another output because speech was starting.
            case stopped(Output)
            /// What the model said about itself at the moment the speaker was asked to speak.
            case modelWas(isSpeaking: Bool, spokenText: String?, current: Output?)
        }

        private(set) var events: [Event] = []
        func add(_ event: Event) { events.append(event) }
    }

    /// A speaker that remembers what it was asked and speaks nothing.
    @MainActor
    final class FakeSpeaker: SpeechSpeaking {
        private let log: SoundLog
        var onFinished: (@MainActor () -> Void)?
        /// Run at the start of `speak`, before the call is written down.
        var whenAsked: (@MainActor () -> Void)?
        /// The text ends before `speak` returns, as it does when the iPhone has no voice for the language (R44).
        var finishesInsideSpeak = false

        init(log: SoundLog) { self.log = log }

        func speak(_ text: String, languageTag: String) {
            whenAsked?()
            log.add(.speak(text, languageTag: languageTag))
            if finishesInsideSpeak { onFinished?() }
        }

        func stop() { log.add(.speakerStop) }

        /// The text that is being spoken ends on its own.
        func finish() { onFinished?() }
    }

    /// The voices installed on the iPhone: a tag per language code, and the languages it was asked about.
    @MainActor
    final class FakeVoices: NarrationVoiceChoosing {
        private var tags: [String: String]
        private(set) var asked: [ListeningLanguage] = []

        init(_ tags: [String: String]) { self.tags = tags }

        func voiceLanguageTag(for language: ListeningLanguage) -> String? {
            asked.append(language)
            return tags[language.code]
        }

        func remove(_ code: String) { tags[code] = nil }
    }

    // MARK: - The rig

    private let log: SoundLog
    private let speaker: FakeSpeaker
    private let voices = FakeVoices(["en": "en-GB", "th": "th-TH", "es": "es-MX"])
    private let coordinator = ChatAudioCoordinator()
    private let model: ChatListenModel
    private let a = UUID()
    private let b = UUID()
    private let hello = "Hello, how are you today?"
    private let wave = ChatListenOffer(languageTag: "en-GB", languageName: "English")

    init() {
        let log = SoundLog()
        let speaker = FakeSpeaker(log: log)
        self.log = log
        self.speaker = speaker
        model = ChatListenModel(speaker: speaker, voices: voices, coordinator: coordinator)
    }

    private func theirs(_ body: String = "สวัสดี วันนี้เป็นอย่างไรบ้าง") -> ChatMessage {
        ChatMessage(body: body, fromViewer: false)
    }

    private func translated(_ text: String? = nil, from code: String? = "th") -> ChatRowDisplay {
        ChatRowDisplay(text: text ?? hello, caption: .translatedFrom(code: code))
    }

    /// The offer for a message that passes every rule, unless a test changes one thing about it.
    private func offer(
        message: ChatMessage? = nil, display: ChatRowDisplay? = nil, reading: ListeningLanguage? = .english
    ) -> ChatListenOffer? {
        model.offer(for: message ?? theirs(), display: display ?? translated(), readingLanguage: reading)
    }

    // MARK: - The offer

    @Test func aTranslatedMessageOfSomeoneElseIsOfferedInTheVoiceTheChooserGaveForTheReadingLanguage() {
        let shown = offer(reading: .spanish)

        #expect(shown == ChatListenOffer(languageTag: "es-MX", languageName: ListeningLanguage.spanish.displayName()))
        // The voice is the reading language's, whatever language the message was written in.
        #expect(voices.asked == [.spanish])
    }

    @Test func aTranslationWithNoKnownSourceLanguageIsOfferedToo() {
        #expect(offer(display: translated(from: nil)) != nil)
    }

    @Test func theViewersOwnMessageIsNeverOffered() {
        let mine = ChatMessage(body: "สวัสดี", fromViewer: true)

        #expect(offer(message: mine) == nil)
    }

    @Test func nothingIsOfferedWhenTheIPhoneHasNoVoiceForTheReadingLanguage() {
        voices.remove("en")

        #expect(offer(reading: .english) == nil)
        #expect(voices.asked == [.english])
        // A voice for another language does not stand in for it.
        #expect(
            offer(reading: .thai)
                == ChatListenOffer(languageTag: "th-TH", languageName: ListeningLanguage.thai.displayName()))
    }

    @Test func nothingIsOfferedWhenThereIsNoReadingLanguage() {
        #expect(offer(reading: nil) == nil)
    }

    /// Only a text that is shown translated can be listened to as the translation: a message as written, one that is
    /// being translated, and each way a message was not translated show the sender's own words under no translation.
    @Test func nothingIsOfferedForATextThatIsNotShownTranslated() {
        let message = theirs()
        let results: [ChatTranslationModel.Result] = [
            .asWritten,
            .translating,
            .notTranslated(.failed),
            .notTranslated(.unsupportedPair),
            .notTranslated(.modelsNotInstalled(fromCode: "th")),
        ]

        for result in results {
            let shown = ChatRowDisplay.make(message: message, result: result, showsOriginals: false)
            #expect(model.offer(for: message, display: shown, readingLanguage: .english) == nil, "\(result)")
        }
    }

    @Test func showingOriginalsOffersNothingAndShowingTheTranslationAgainOffersItAgain() {
        let message = theirs()
        let result = ChatTranslationModel.Result.translated(text: hello, fromCode: "th")

        let originals = ChatRowDisplay.make(message: message, result: result, showsOriginals: true)
        #expect(model.offer(for: message, display: originals, readingLanguage: .english) == nil)

        let translation = ChatRowDisplay.make(message: message, result: result, showsOriginals: false)
        #expect(model.offer(for: message, display: translation, readingLanguage: .english) != nil)
    }

    /// Review Focus 2 (R42): a message with no text, and a translation that came back empty, must not offer to speak
    /// nothing.
    @Test func aTranslationWithNothingToSayIsNeverOffered() {
        for text in ["", " ", "\n", " \t\n  "] {
            #expect(offer(display: translated(text)) == nil, "\(text.debugDescription)")
        }
    }

    @Test func aMessageWithNoTextIsNeverOffered() {
        let audioOnly = ChatMessage(body: "", voice: ChatVoice(durationMs: 5_000))
        let results: [ChatTranslationModel.Result] = [.asWritten, .translated(text: "", fromCode: "th")]

        for result in results {
            let shown = ChatRowDisplay.make(message: audioOnly, result: result, showsOriginals: false)
            #expect(model.offer(for: audioOnly, display: shown, readingLanguage: .english) == nil, "\(result)")
        }
    }

    @Test func aTranslationWithTextAroundItsWordsIsOfferedAsItIs() {
        #expect(offer(display: translated("  Hello.\n")) != nil)
    }

    /// The voice chooser scans the voices installed on the iPhone, and a row asks for its offer every time it is drawn,
    /// so a message that fails any cheaper rule never reaches it.
    @Test func theVoiceChooserIsAskedOnlyForAMessageThatPassesEveryOtherRule() {
        let mine = ChatMessage(body: "x", fromViewer: true)
        _ = offer(message: mine)
        _ = offer(display: ChatRowDisplay(text: hello, caption: nil))
        _ = offer(display: translated(""))
        _ = offer(reading: nil)
        #expect(voices.asked.isEmpty)

        _ = offer()
        #expect(voices.asked == [.english])
    }

    // MARK: - Speaking

    @Test func aToggleSpeaksExactlyTheTextWithTheOffersTagAndOnlyThatMessageIsSpeaking() {
        model.toggle(messageID: a, text: hello, offer: wave)

        #expect(log.events == [.speak(hello, languageTag: "en-GB")])
        #expect(model.isSpeaking(a))
        #expect(!model.isSpeaking(b))
        #expect(model.spokenText == hello)
        #expect(coordinator.current == .speech)
    }

    @Test func aMessageThatWasNeverToggledIsNotSpeaking() {
        #expect(!model.isSpeaking(a))
        #expect(model.spokenText == nil)
        #expect(coordinator.current == nil)
    }

    @Test func aToggleOfTheMessageThatSpeaksStopsItAndTheNextOneSpeaksItAgain() {
        model.toggle(messageID: a, text: hello, offer: wave)

        model.toggle(messageID: a, text: hello, offer: wave)

        #expect(log.events == [.speak(hello, languageTag: "en-GB"), .speakerStop])
        #expect(!model.isSpeaking(a))
        #expect(model.spokenText == nil)
        #expect(coordinator.current == nil)

        model.toggle(messageID: a, text: hello, offer: wave)

        #expect(log.events.suffix(1) == [.speak(hello, languageTag: "en-GB")])
        #expect(model.isSpeaking(a))
    }

    @Test func whenTheTextEndsTheMessageIsNotSpeakingAndTheSpeakerIsNotAskedToStop() {
        model.toggle(messageID: a, text: hello, offer: wave)

        speaker.finish()

        #expect(log.events == [.speak(hello, languageTag: "en-GB")])
        #expect(!model.isSpeaking(a))
        #expect(model.spokenText == nil)
        #expect(coordinator.current == nil)
        // It can be listened to again.
        model.toggle(messageID: a, text: hello, offer: wave)
        #expect(model.isSpeaking(a))
    }

    @Test func aFinishWithNothingSpeakingChangesNothing() {
        coordinator.willStart(.voiceMessage)

        speaker.finish()

        #expect(log.events.isEmpty)
        #expect(coordinator.current == .voiceMessage)
    }

    /// R43 (3): a different message replaces the one that speaks with one `speak` call and no `stop` call, because the
    /// speaker replaces what it says without telling the model about the old text.
    @Test func aDifferentMessageReplacesTheOneThatSpeaks() {
        let other = "Good morning."
        model.toggle(messageID: a, text: hello, offer: wave)

        model.toggle(messageID: b, text: other, offer: wave)

        #expect(log.events == [.speak(hello, languageTag: "en-GB"), .speak(other, languageTag: "en-GB")])
        #expect(!model.isSpeaking(a))
        #expect(model.isSpeaking(b))
        #expect(model.spokenText == other)
        #expect(coordinator.current == .speech)

        speaker.finish()
        #expect(!model.isSpeaking(a))
        #expect(!model.isSpeaking(b))
        #expect(model.spokenText == nil)
        #expect(coordinator.current == nil)
    }

    @Test func theOffersTagIsTheOneTheSpeakerIsToldAndNotTheTagOfAnEarlierOffer() {
        model.toggle(messageID: a, text: hello, offer: wave)
        model.toggle(messageID: b, text: "ขอบคุณ", offer: ChatListenOffer(languageTag: "th-TH", languageName: "ไทย"))

        #expect(log.events.last == .speak("ขอบคุณ", languageTag: "th-TH"))
    }

    /// R44: a speaker with no voice finishes before `speak` returns. The state is set before the speaker is asked, so
    /// the finish finds a message that speaks, ends it, and the model is not stuck "speaking".
    @Test func aSpeakerThatFinishesAtOnceLeavesTheMessageNotSpeaking() {
        speaker.finishesInsideSpeak = true

        model.toggle(messageID: a, text: hello, offer: wave)

        #expect(log.events == [.speak(hello, languageTag: "en-GB")])
        #expect(!model.isSpeaking(a))
        #expect(model.spokenText == nil)
        #expect(coordinator.current == nil)
        // The next tap speaks again: it is not read as a tap on a message that speaks.
        model.toggle(messageID: a, text: hello, offer: wave)
        #expect(log.events.count == 2)
        #expect(log.events.last == .speak(hello, languageTag: "en-GB"))
    }

    // MARK: - The order (R43)

    /// The state is set first, then the coordinator stops the other outputs, then the speaker is asked: so a playback
    /// or a recording is already stopped when the voice starts, and a speaker that finishes at once finds the state.
    @Test func theStateIsSetThenTheOtherOutputsAreStoppedThenTheSpeakerIsAsked() {
        let log = log
        let model = model
        let coordinator = coordinator
        let id = a
        let text = hello
        coordinator.register(.voiceMessage) { log.add(.stopped(.voiceMessage)) }
        coordinator.register(.recording) { log.add(.stopped(.recording)) }
        speaker.whenAsked = {
            log.add(
                .modelWas(isSpeaking: model.isSpeaking(id), spokenText: model.spokenText, current: coordinator.current))
        }

        model.toggle(messageID: a, text: hello, offer: wave)

        #expect(
            log.events == [
                .stopped(.voiceMessage),
                .stopped(.recording),
                .modelWas(isSpeaking: true, spokenText: text, current: .speech),
                .speak(hello, languageTag: "en-GB"),
            ])
        #expect(coordinator.current == .speech)
    }

    // MARK: - stop()

    @Test func stopWhileSpeakingStopsTheSpeakerOnceClearsTheStateAndGivesTheOutputBack() {
        model.toggle(messageID: a, text: hello, offer: wave)

        model.stop()
        model.stop()

        #expect(log.events == [.speak(hello, languageTag: "en-GB"), .speakerStop])
        #expect(!model.isSpeaking(a))
        #expect(model.spokenText == nil)
        #expect(coordinator.current == nil)
    }

    /// Nothing speaks, so nothing is asked of the speaker and nothing is given back: the output another feature holds
    /// stays current.
    @Test func stopWithNothingSpeakingDoesNothingAtAll() {
        coordinator.willStart(.voiceMessage)

        model.stop()

        #expect(log.events.isEmpty)
        #expect(coordinator.current == .voiceMessage)
    }

    @Test func stopAfterTheTextEndedDoesNothing() {
        model.toggle(messageID: a, text: hello, offer: wave)
        speaker.finish()

        model.stop()

        #expect(log.events == [.speak(hello, languageTag: "en-GB")])
    }

    // MARK: - One thing at a time (call 15)

    @Test func startingAVoiceMessageStopsTheSpeechAndTheNewOutputStaysCurrent() {
        model.toggle(messageID: a, text: hello, offer: wave)

        coordinator.willStart(.voiceMessage)

        #expect(log.events == [.speak(hello, languageTag: "en-GB"), .speakerStop])
        #expect(!model.isSpeaking(a))
        #expect(model.spokenText == nil)
        // The speech reported that it stopped, a moment after the voice message took over: that changes nothing.
        #expect(coordinator.current == .voiceMessage)
    }

    @Test func startingARecordingStopsTheSpeechAndTheRecordingStaysCurrent() {
        model.toggle(messageID: a, text: hello, offer: wave)

        coordinator.willStart(.recording)

        #expect(log.events == [.speak(hello, languageTag: "en-GB"), .speakerStop])
        #expect(!model.isSpeaking(a))
        #expect(coordinator.current == .recording)
        #expect(coordinator.isRecording)
    }

    @Test func leavingTheConversationStopsTheSpeech() {
        model.toggle(messageID: a, text: hello, offer: wave)

        coordinator.stopAll()

        #expect(log.events == [.speak(hello, languageTag: "en-GB"), .speakerStop])
        #expect(!model.isSpeaking(a))
        #expect(coordinator.current == nil)
    }

    @Test func leavingTheConversationWithNothingSpeakingAsksNothingOfTheSpeaker() {
        coordinator.stopAll()

        #expect(log.events.isEmpty)
    }

    // MARK: - The system takes the sound away (R97)

    /// A call, Siri, the app leaving the screen or the headphones taken away end the text through the REAL speaker (over
    /// a fake engine and session): the Listen returns to idle and the output is free.
    @Test(arguments: ChatVoicePlayerTests.SystemEnd.allCases)
    func aSystemEndOfTheSpeakerReturnsTheListenToIdleAndFreesTheOutput(_ end: ChatVoicePlayerTests.SystemEnd) {
        let log = ChatSpeechSpeakerTests.Log()
        let engines = ChatSpeechSpeakerTests.Engines(log: log)
        let center = ChatVoiceRecorderTests.RecordingNotificationCenter()
        let speaker = ChatSpeechSpeaker(
            audioSession: ChatSpeechSpeakerTests.FakeSession(log: log), makeEngine: { engines.make(ended: $0) },
            notificationCenter: center, notificationQueue: nil)
        let coordinator = ChatAudioCoordinator()
        let model = ChatListenModel(speaker: speaker, voices: voices, coordinator: coordinator)
        model.toggle(messageID: a, text: hello, offer: wave)
        #expect(model.isSpeaking(a))
        #expect(coordinator.current == .speech)

        end.post(on: center)

        #expect(!model.isSpeaking(a))
        #expect(model.spokenText == nil)
        #expect(coordinator.current == nil)
        #expect(center.observerCount == 0)
    }

    // MARK: - Lifetime

    /// The coordinator outlives the model, and it must not keep the model alive: a model that was released leaves a
    /// closure behind that finds nobody.
    @Test func theCoordinatorDoesNotKeepTheModelAlive() {
        let coordinator = ChatAudioCoordinator()
        let speaker = FakeSpeaker(log: SoundLog())
        var model: ChatListenModel? = ChatListenModel(speaker: speaker, voices: voices, coordinator: coordinator)
        weak let released = model

        model = nil

        #expect(released == nil)
        coordinator.willStart(.recording)
        coordinator.willStart(.voiceMessage)
        coordinator.stopAll()
        #expect(coordinator.current == nil)
    }

    /// A model that is let go while its text is being spoken does not leave the voice running with nobody to stop it,
    /// and gives the output back.
    @Test func aModelThatIsReleasedWhileSpeakingStopsTheSpeakerAndGivesTheOutputBack() {
        let log = SoundLog()
        let coordinator = ChatAudioCoordinator()
        let speaker = FakeSpeaker(log: log)
        var model: ChatListenModel? = ChatListenModel(speaker: speaker, voices: voices, coordinator: coordinator)
        weak let released = model
        model?.toggle(messageID: a, text: hello, offer: wave)
        #expect(coordinator.current == .speech)

        model = nil

        #expect(released == nil)
        #expect(log.events == [.speak(hello, languageTag: "en-GB"), .speakerStop])
        #expect(coordinator.current == nil)
    }

    @Test func aModelThatIsReleasedWhileIdleAsksNothingOfTheSpeakerAndKeepsTheOutputOfAnother() {
        let log = SoundLog()
        let coordinator = ChatAudioCoordinator()
        var model: ChatListenModel? = ChatListenModel(
            speaker: FakeSpeaker(log: log), voices: voices, coordinator: coordinator)
        weak let released = model
        coordinator.willStart(.voiceMessage)

        model = nil

        #expect(released == nil)
        #expect(log.events.isEmpty)
        #expect(coordinator.current == .voiceMessage)
    }

    // MARK: - Observation

    /// The Listen button reads `isSpeaking` and the hidden element of the UI tests reads `spokenText`, so a change of
    /// either must reach them.
    @Test func aViewThatReadsTheStateIsToldWhenTheMessageStartsAndWhenItStops() {
        let started = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = model.isSpeaking(a)
        } onChange: {
            started.withLock { $0 = true }
        }
        model.toggle(messageID: a, text: hello, offer: wave)
        #expect(started.withLock { $0 })

        let spokenChanged = OSAllocatedUnfairLock(initialState: false)
        let speakingChanged = OSAllocatedUnfairLock(initialState: false)
        withObservationTracking {
            _ = model.spokenText
        } onChange: {
            spokenChanged.withLock { $0 = true }
        }
        withObservationTracking {
            _ = model.isSpeaking(a)
        } onChange: {
            speakingChanged.withLock { $0 = true }
        }
        speaker.finish()

        #expect(spokenChanged.withLock { $0 })
        #expect(speakingChanged.withLock { $0 })
    }
}
