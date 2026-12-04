//
//  ChatSpeechSpeakerTests.swift
//  Marauders
//

import AVFoundation
import Foundation
import Testing
import UIKit

@testable import Marauders

/// The speaker over a fake engine and a fake audio session, so that no test makes the Mac speak and none touches the real
/// audio session.
///
/// What these tests guard most is R41, a late word from an utterance that was stopped or replaced never touches the one
/// that speaks now (it is proven by delivering that word through the closure the speaker gave the old engine, which a
/// real delegate does as well); R40, the speaker's manners towards the audio session it shares with the feed, the
/// recorder and the voice player (the same policy as the player's, checked against the exact calls it made, in order);
/// and R44, no voice or no text means nothing is spoken and the owner is told once.
///
/// The real `AVSpeechSynthesizer` is proven on a phone. Here the system's engine is only asked for a language no voice
/// exists for, which speaks nothing, and its delegate is called by hand.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ChatSpeechSpeakerTests {
    // MARK: - Fakes

    /// What the audio session is set to.
    struct SessionState: Equatable, Sendable {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions

        /// What the feed sets (`VideoPlaybackConfigurator`): the speaker must leave all three alone.
        static let feed = SessionState(category: .playback, mode: .moviePlayback, options: [.defaultToSpeaker])
        /// What the speaker sets when the category is anything else.
        static let playback = SessionState(category: .playback, mode: .default, options: [])
        /// What a session holds before anything configures it.
        static let systemDefault = SessionState(category: .soloAmbient, mode: .default, options: [])
        static let ambientMixing = SessionState(category: .ambient, mode: .default, options: [.mixWithOthers])
        /// What a recording leaves behind it: speech through it would come out of the earpiece.
        static let recording = SessionState(category: .playAndRecord, mode: .default, options: [.defaultToSpeaker])
    }

    /// Everything that happens, in the order it happens: what the speaker asks of the session and of its engines, and
    /// what it tells its owner.
    enum Event: Equatable {
        case setCategory(AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)
        case setActive(Bool)
        /// An engine was made: its number, counted from 1 in the order they were made.
        case made(Int)
        /// An engine was asked to speak: its number, the text and the language tag.
        case speak(Int, String, String)
        case stop(Int)
        /// What the speaker told its owner.
        case finished
    }

    enum SessionFailure: CaseIterable, Sendable {
        case category
        case activation
    }

    struct Refused: Error {}

    @MainActor
    final class Log {
        private(set) var events: [Event] = []
        func add(_ event: Event) { events.append(event) }
        var count: Int { events.count }
        /// What happened since the log held `count` events.
        func events(since count: Int) -> [Event] { Array(events.dropFirst(count)) }
    }

    @MainActor
    final class FakeSession: VoicePlaybackSession {
        private let log: Log
        private(set) var state: SessionState
        private(set) var isActive = false
        /// What `setCategory` and `setActive(true)` throw, when a test sets one.
        var categoryError: (any Error)?
        var activationError: (any Error)?

        init(log: Log, state: SessionState = .feed) {
            self.log = log
            self.state = state
        }

        func start(from state: SessionState) { self.state = state }

        var category: AVAudioSession.Category { state.category }

        func setCategory(
            _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
        ) throws {
            log.add(.setCategory(category, mode, options))
            if let categoryError { throw categoryError }
            state = SessionState(category: category, mode: mode, options: options)
        }

        func setActive(_ active: Bool) throws {
            log.add(.setActive(active))
            if active, let activationError { throw activationError }
            isActive = active
        }
    }

    /// An engine that speaks nothing. The test says when its text ends, through the closure the speaker gave it, even
    /// after the speaker has stopped or replaced it.
    @MainActor
    final class FakeEngine: SpeechSynthesizerEngine {
        let number: Int
        private let log: Log
        private let hasVoice: Bool
        private let endsInsideSpeak: Bool
        private let endsInsideStop: Bool
        private let ended: @MainActor () -> Void

        init(
            number: Int, log: Log, hasVoice: Bool, endsInsideSpeak: Bool, endsInsideStop: Bool,
            ended: @escaping @MainActor () -> Void
        ) {
            self.number = number
            self.log = log
            self.hasVoice = hasVoice
            self.endsInsideSpeak = endsInsideSpeak
            self.endsInsideStop = endsInsideStop
            self.ended = ended
        }

        func speak(_ text: String, languageTag: String) -> Bool {
            log.add(.speak(number, text, languageTag))
            guard hasVoice else { return false }
            if endsInsideSpeak { ended() }
            return true
        }

        func stop() {
            log.add(.stop(number))
            if endsInsideStop { ended() }
        }

        /// The system says the text was spoken to its end.
        func finish() { ended() }

        /// The system says the text was cancelled: by the engine's own stop, or by the system taking the audio.
        func cancel() { ended() }
    }

    /// Makes the engines the speaker asks for, and keeps them so a test can drive each.
    @MainActor
    final class Engines {
        private let log: Log
        private(set) var made: [FakeEngine] = []
        /// What the engines made from now on answer when they are asked to speak: false is an iPhone with no voice.
        var hasVoice = true
        /// Whether they say their text ended before `speak` returns, or before `stop` does.
        var endsInsideSpeak = false
        var endsInsideStop = false

        init(log: Log) { self.log = log }

        func make(ended: @escaping @MainActor () -> Void) -> FakeEngine {
            let number = made.count + 1
            log.add(.made(number))
            let engine = FakeEngine(
                number: number, log: log, hasVoice: hasVoice, endsInsideSpeak: endsInsideSpeak,
                endsInsideStop: endsInsideStop, ended: ended)
            made.append(engine)
            return engine
        }
    }

    /// Counts how often something happened.
    @MainActor
    final class Counter {
        private(set) var value = 0
        func increment() { value += 1 }
    }

    // MARK: - The rig

    private let log: Log
    private let session: FakeSession
    private let engines: Engines
    private let center = ChatVoiceRecorderTests.RecordingNotificationCenter()
    private let speaker: ChatSpeechSpeaker
    private let tag = "th-TH"

    init() {
        let log = Log()
        let session = FakeSession(log: log)
        let engines = Engines(log: log)
        self.log = log
        self.session = session
        self.engines = engines
        // A nil queue runs a notification's observer where it is posted, so a test sees its effect at once.
        speaker = ChatSpeechSpeaker(
            audioSession: session, makeEngine: { engines.make(ended: $0) }, notificationCenter: center,
            notificationQueue: nil)
        speaker.onFinished = { log.add(.finished) }
    }

    private func engine(_ index: Int = 0) throws -> FakeEngine {
        try #require(engines.made.indices.contains(index) ? engines.made[index] : nil)
    }

    /// Lets the main actor run what is queued, a fixed number of times, so that a hop the system's delegate makes lands.
    private func settle() async {
        for _ in 0..<200 {
            await Task.yield()
        }
    }

    /// The entry of the app log with exactly this text. `AppLog` writes from a task of its own, so the entry shows up a
    /// moment after the call that logged it, and the log keeps only its newest 250 entries: it is read the moment the
    /// entry is there, never after a sleep.
    private func logEntry(_ message: String) async -> AppLogEntry? {
        for _ in 0..<2_000 {
            if let found = AppLogStore.shared.entries.last(where: { $0.message == message }) { return found }
            try? await Task.sleep(for: .milliseconds(1))
        }
        return nil
    }

    // MARK: - Speaking

    /// The text is spoken as it is, in the language it was asked in: nothing is trimmed, translated or defaulted.
    @Test func speakingMakesOneEngineAndAsksItForExactlyTheTextInExactlyTheLanguage() {
        speaker.speak("  สวัสดีครับ\n", languageTag: "th-TH")

        #expect(log.events == [.setActive(true), .made(1), .speak(1, "  สวัสดีครับ\n", "th-TH")])
    }

    @Test func aSecondSpeakStopsTheFirstEnginePutsNothingInItsPlaceAndNeverTellsAboutIt() throws {
        speaker.speak("one", languageTag: tag)

        speaker.speak("two", languageTag: "en-US")

        #expect(
            log.events == [
                .setActive(true), .made(1), .speak(1, "one", tag),
                .stop(1), .setActive(true), .made(2), .speak(2, "two", "en-US"),
            ])
        // The first text's own end is not a finish of the second.
        try engine(1).finish()
        #expect(log.events.filter { $0 == .finished }.count == 1)
    }

    @Test func aTextThatEndsOnItsOwnTellsItsOwnerOnceAndLeavesNothingToStop() throws {
        speaker.speak("one", languageTag: tag)
        let before = log.count

        try engine().finish()
        try engine().finish()
        try engine().cancel()
        speaker.stop()

        #expect(log.events(since: before) == [.finished])
    }

    /// The system can end a text that nobody asked to end: another app takes the audio, or the engine gives up. The
    /// owner must hear of it, or it would show "speaking" for ever.
    @Test func aTextTheSystemCancelsIsAnEndToo() throws {
        speaker.speak("one", languageTag: tag)
        let before = log.count

        try engine().cancel()

        #expect(log.events(since: before) == [.finished])
    }

    /// The speaker may be told the end before `speak` has returned. It must already know the utterance by then.
    @Test func anEndThatArrivesBeforeSpeakReturnsIsHeard() throws {
        engines.endsInsideSpeak = true

        speaker.speak("one", languageTag: tag)

        #expect(log.events == [.setActive(true), .made(1), .speak(1, "one", tag), .finished])
        // Nothing is left to stop.
        speaker.stop()
        #expect(log.events.last == .finished)
    }

    @Test func aSpeakerThatSpokeOnceCanSpeakAgain() throws {
        speaker.speak("one", languageTag: tag)
        try engine(0).finish()

        speaker.speak("two", languageTag: tag)

        #expect(log.events.suffix(3) == [.setActive(true), .made(2), .speak(2, "two", tag)])
        try engine(1).finish()
        #expect(log.events.filter { $0 == .finished }.count == 2)
    }

    // MARK: - Stopping

    /// R41: stopping ends the utterance, and nobody is waiting for it, so the owner is not told.
    @Test func stopEndsTheUtteranceAndDoesNotTellItsOwner() throws {
        speaker.speak("one", languageTag: tag)
        let before = log.count

        speaker.stop()
        try engine().cancel()
        try engine().finish()

        #expect(log.events(since: before) == [.stop(1)])
    }

    @Test func stopWithNothingSpeakingDoesNothing() {
        speaker.stop()
        speaker.stop()

        #expect(log.events.isEmpty)
    }

    @Test func aSecondStopDoesNothing() {
        speaker.speak("one", languageTag: tag)
        speaker.stop()
        let before = log.count

        speaker.stop()

        #expect(log.events(since: before).isEmpty)
    }

    /// An engine may report its text cancelled from inside its own `stop`: it is the stop that was asked for, and
    /// nobody is waiting for it. The same goes for the stop that a replacing `speak` makes.
    @Test func anEndThatArrivesInsideStopIsNotHeard() throws {
        engines.endsInsideStop = true
        speaker.speak("one", languageTag: tag)
        let before = log.count

        speaker.stop()

        #expect(log.events(since: before) == [.stop(1)])

        speaker.speak("two", languageTag: tag)
        speaker.speak("three", languageTag: tag)

        #expect(!log.events.contains(.finished))
        #expect(log.events.suffix(2) == [.made(3), .speak(3, "three", tag)])
        try engine(2).finish()
        #expect(log.events.last == .finished)
    }

    // MARK: - A late word from an old utterance (R41)

    /// speak, stop, speak again, then the FIRST utterance's finish and cancel arrive: the second is still speaking and
    /// the owner has not been told anything.
    @Test func theLateEndOfAStoppedUtteranceNeverEndsTheOneThatSpeaksNow() throws {
        speaker.speak("first", languageTag: tag)
        speaker.stop()
        speaker.speak("second", languageTag: tag)
        let before = log.count

        try engine(0).finish()
        try engine(0).cancel()

        #expect(log.events(since: before).isEmpty)
        // The second is still the speaker's: its stop reaches it, and its own end is heard.
        speaker.stop()
        #expect(log.events(since: before) == [.stop(2)])
    }

    @Test func theSecondUtterancesOwnEndIsHeardOnceAfterTheLateEndOfTheFirst() throws {
        speaker.speak("first", languageTag: tag)
        speaker.stop()
        speaker.speak("second", languageTag: tag)
        try engine(0).finish()
        try engine(0).cancel()
        let before = log.count

        try engine(1).finish()

        #expect(log.events(since: before) == [.finished])
    }

    /// The same text in the same language does not make the second utterance the first: only the turn tells them apart.
    @Test func anUtteranceOfTheSameTextIsNotConfusedWithTheOneBeforeIt() throws {
        speaker.speak("same", languageTag: tag)
        speaker.stop()
        speaker.speak("same", languageTag: tag)
        let before = log.count

        try engine(0).finish()
        try engine(0).cancel()

        #expect(log.events(since: before).isEmpty)
        speaker.stop()
        #expect(log.events(since: before) == [.stop(2)])
    }

    /// A replacing `speak` is not a finish of the old text, and the old text's late end does not end the new one.
    @Test func theLateEndOfAReplacedUtteranceNeverEndsTheOneThatReplacedIt() throws {
        speaker.speak("first", languageTag: tag)
        speaker.speak("second", languageTag: tag)
        let before = log.count

        try engine(0).finish()
        try engine(0).cancel()

        #expect(log.events(since: before).isEmpty)
        #expect(!log.events.contains(.finished))
        speaker.stop()
        #expect(log.events(since: before) == [.stop(2)])
    }

    @Test func theEndOfAnUtteranceThatAlreadyEndedDoesNotEndTheNextOne() throws {
        speaker.speak("first", languageTag: tag)
        try engine(0).finish()
        speaker.speak("second", languageTag: tag)
        let before = log.count

        try engine(0).finish()
        try engine(0).cancel()

        #expect(log.events(since: before).isEmpty)
        try engine(1).finish()
        #expect(log.events(since: before) == [.finished])
    }

    // MARK: - No voice, or no text (R44)

    /// The voice was removed after the offer was made: nothing is spoken, never another voice in its place, and the
    /// owner is told once, so a Listen button does not stay "speaking".
    @Test func noVoiceSpeaksNothingAndTellsItsOwnerOnce() throws {
        engines.hasVoice = false

        speaker.speak("hello", languageTag: tag)

        // One try with the voice that was asked for, and no second one with any other.
        #expect(log.events == [.setActive(true), .made(1), .speak(1, "hello", tag), .finished])
        // Nothing is left to stop, and the engine's late words are not heard.
        speaker.stop()
        try engine().finish()
        try engine().cancel()
        #expect(log.events.filter { $0 == .finished }.count == 1)
        #expect(!log.events.contains(.stop(1)))
    }

    @Test func aSpeakerThatFoundNoVoiceCanSpeakAgainOnceTheVoiceIsBack() throws {
        engines.hasVoice = false
        speaker.speak("hello", languageTag: tag)
        engines.hasVoice = true

        speaker.speak("hello", languageTag: tag)

        #expect(log.events.suffix(3) == [.setActive(true), .made(2), .speak(2, "hello", tag)])
        try engine(1).finish()
        #expect(log.events.filter { $0 == .finished }.count == 2)
    }

    /// An empty text is not a text: no engine is made, the audio session is not touched, and the owner is told once.
    @Test(arguments: ["", " ", "\n", " \t\n  "])
    func anEmptyTextSpeaksNothingTouchesNoSessionAndTellsItsOwnerOnce(_ text: String) {
        speaker.speak(text, languageTag: tag)

        #expect(log.events == [.finished])
        #expect(engines.made.isEmpty)
        speaker.stop()
        #expect(log.events == [.finished])
    }

    @Test func anEmptyTextStillReplacesTheUtteranceThatSpeaksWithoutTellingAboutIt() throws {
        speaker.speak("one", languageTag: tag)
        let before = log.count

        speaker.speak(" ", languageTag: tag)
        try engine().finish()

        #expect(log.events(since: before) == [.stop(1), .finished])
    }

    // MARK: - The session policy (R40)

    /// The feed's own setup: the category is already `.playback`, so the speaker changes nothing about it and only makes
    /// sure the session is active.
    @Test func aSessionThatIsAlreadyPlaybackIsLeftAloneAndOnlyActivated() {
        speaker.speak("hello", languageTag: "en-US")

        #expect(log.events == [.setActive(true), .made(1), .speak(1, "hello", "en-US")])
        // The feed's mode and its option are still there.
        #expect(session.state == .feed)
        #expect(session.isActive)
    }

    /// Including what a recording leaves behind it: `.playAndRecord` would send the speech to the earpiece.
    @Test(arguments: [
        SessionState.systemDefault, .ambientMixing, .recording,
        SessionState(category: .record, mode: .default, options: []),
        SessionState(category: .multiRoute, mode: .default, options: []),
    ])
    func anyOtherCategoryBecomesPlaybackWithTheDefaultModeAndNoOptionsThenIsActivated(_ before: SessionState) {
        session.start(from: before)

        speaker.speak("hello", languageTag: "en-US")

        #expect(
            log.events == [
                .setCategory(.playback, .default, []), .setActive(true), .made(1), .speak(1, "hello", "en-US"),
            ])
        #expect(session.state == .playback)
        #expect(session.isActive)
    }

    /// Speaking again finds `.playback` (its own, now) and does not set the category a second time.
    @Test func theCategoryIsSetOnceAndThenLeftAlone() {
        session.start(from: .systemDefault)
        speaker.speak("one", languageTag: tag)
        let before = log.count

        speaker.speak("two", languageTag: tag)

        #expect(log.events(since: before) == [.stop(1), .setActive(true), .made(2), .speak(2, "two", tag)])
        #expect(session.state == .playback)
    }

    /// The whole life of three texts with everything that touches the session picked out: it activates, and that is all.
    @Test func theSessionIsNeverDeactivatedNorPutBack() throws {
        session.start(from: .ambientMixing)

        speaker.speak("one", languageTag: tag)
        speaker.stop()
        speaker.speak("two", languageTag: tag)
        try engine(1).finish()
        engines.hasVoice = false
        speaker.speak("three", languageTag: tag)
        speaker.speak("four", languageTag: tag)

        let sessionEvents = log.events.filter {
            switch $0 {
            case .setCategory, .setActive: true
            default: false
            }
        }
        #expect(
            sessionEvents == [
                .setCategory(.playback, .default, []),
                .setActive(true),  // one
                .setActive(true),  // two
                .setActive(true),  // three
                .setActive(true),  // four
            ])
        #expect(!sessionEvents.contains(.setActive(false)))
        // Nothing restored the ambient session it found: the feed expects `.playback`.
        #expect(session.state == .playback)
        #expect(session.isActive)
    }

    @Test func stoppingAndFinishingTouchNoSession() throws {
        speaker.speak("one", languageTag: tag)
        let before = log.count

        speaker.stop()

        #expect(log.events(since: before) == [.stop(1)])
        speaker.speak("two", languageTag: tag)
        let beforeFinish = log.count

        try engine(1).finish()

        #expect(log.events(since: beforeFinish) == [.finished])
    }

    /// A session that will not be made ready is not the end of it, as for a voice message that resumes: another app may
    /// hold the session already active, and the speech's own answer decides.
    @Test(arguments: SessionFailure.allCases)
    func aSessionThatCannotBePreparedIsNotTheEndOfTheSpeech(_ failure: SessionFailure) throws {
        session.start(from: .systemDefault)
        switch failure {
        case .category: session.categoryError = Refused()
        case .activation: session.activationError = Refused()
        }

        speaker.speak("hello", languageTag: "en-US")

        #expect(log.events.contains(.made(1)))
        #expect(log.events.contains(.speak(1, "hello", "en-US")))
        // Still speaking: the engine has not ended, so the owner has not been told anything.
        #expect(!log.events.contains(.finished))
        speaker.stop()
        #expect(log.events.last == .stop(1))
    }

    /// The log line says what went wrong and nothing else: no text that is being spoken, no description of the error.
    @Test func aSessionThatCannotBePreparedIsLoggedWithTheDomainAndCodeOfTheErrorOnly() async throws {
        let domain = "ChatSpeechSpeakerTests-\(UUID().uuidString)"
        session.activationError = NSError(
            domain: domain, code: 561, userInfo: [NSLocalizedDescriptionKey: "a description with secrets"])

        speaker.speak("a private translation", languageTag: "en-US")

        let expected = "audio session not made ready to speak: \(domain) 561"
        let entry = await logEntry(expected)
        #expect(entry?.level == .error)
        #expect(entry?.category == "voice")
        #expect(entry?.message == expected)
    }

    // MARK: - Letting go

    @Test func aSpeakerThatIsReleasedWhileSpeakingStopsItsUtteranceAndTellsNobody() throws {
        let log = Log()
        let engines = Engines(log: log)
        var speaker: ChatSpeechSpeaker? = ChatSpeechSpeaker(
            audioSession: FakeSession(log: log), makeEngine: { engines.make(ended: $0) })
        speaker?.onFinished = { log.add(.finished) }
        weak let released = speaker
        speaker?.speak("hello", languageTag: tag)
        let before = log.count

        speaker = nil

        #expect(released == nil)
        #expect(log.events(since: before) == [.stop(1)])
        // The released speaker's engine may still tell its end: nobody is left to hear it.
        try #require(engines.made.first).finish()
        #expect(log.events(since: before) == [.stop(1)])
    }

    @Test func aSpeakerThatIsReleasedWhileIdleAsksNothingOfAnEngine() {
        let log = Log()
        let engines = Engines(log: log)
        var speaker: ChatSpeechSpeaker? = ChatSpeechSpeaker(
            audioSession: FakeSession(log: log), makeEngine: { engines.make(ended: $0) })
        weak let released = speaker
        speaker?.speak("hello", languageTag: tag)
        speaker?.stop()
        let before = log.count

        speaker = nil

        #expect(released == nil)
        #expect(log.events(since: before).isEmpty)
    }

    // MARK: - The system takes the sound away (R97)

    /// A call or Siri (the session became inactive), the app leaving the screen, or the headphones being taken away.
    typealias SystemEnd = ChatVoicePlayerTests.SystemEnd

    private func post(_ end: SystemEnd) { end.post(on: center) }

    private func postRouteChange(_ reason: AVAudioSession.RouteChangeReason) {
        SystemEnd.postRouteChange(reason, on: center)
    }

    @Test(arguments: SystemEnd.allCases)
    func aSystemEndStopsTheTextAndTellsItOnce(_ end: SystemEnd) throws {
        speaker.speak("one", languageTag: tag)
        let before = log.count

        post(end)
        #expect(log.events(since: before) == [.stop(1), .finished])

        // A second word changes nothing, and the engine's own late word (the cancel of its stop) is not heard either.
        post(end)
        post(.background)
        try engine().cancel()
        #expect(log.events(since: before) == [.stop(1), .finished])
        #expect(center.observerCount == 0)
    }

    @Test(arguments: [
        AVAudioSession.RouteChangeReason.categoryChange, .newDeviceAvailable, .override, .unknown,
    ])
    func anyOtherRouteChangeLeavesTheTextSpoken(_ reason: AVAudioSession.RouteChangeReason) {
        speaker.speak("one", languageTag: tag)
        let before = log.count

        postRouteChange(reason)

        #expect(log.events(since: before).isEmpty)
        #expect(center.observerCount == 3)
    }

    @Test(arguments: SystemEnd.allCases)
    func aSystemEndWithNothingSpokenDoesNothing(_ end: SystemEnd) throws {
        post(end)
        #expect(log.events.isEmpty)

        speaker.speak("one", languageTag: tag)
        speaker.stop()
        let afterStop = log.count
        post(end)
        #expect(log.events(since: afterStop).isEmpty)

        speaker.speak("two", languageTag: tag)
        try engine(1).finish()
        let afterEnd = log.count
        post(end)
        #expect(log.events(since: afterEnd).isEmpty)

        // A text that is never spoken (no voice) registers nothing.
        engines.hasVoice = false
        speaker.speak("three", languageTag: tag)
        #expect(center.observerCount == 0)
    }

    /// One set of observers for the text that is spoken: a second text replaces the first's, and a word that was on its
    /// way for the first (the production queue is the main queue) leaves the second spoken.
    @Test func aSecondTextKeepsOneSetOfObserversAndALateWordOfTheFirstChangesNothing() {
        speaker.speak("one", languageTag: tag)
        let oldBlocks = center.blocks(for: UIApplication.didEnterBackgroundNotification)
        speaker.speak("two", languageTag: tag)
        #expect(center.observerCount == 3)
        let before = log.count

        for block in oldBlocks { block(Notification(name: UIApplication.didEnterBackgroundNotification)) }
        #expect(log.events(since: before).isEmpty)

        post(.inactive)
        #expect(log.events(since: before) == [.stop(2), .finished])
        #expect(center.observerCount == 0)
    }

    // MARK: - The system's engine

    /// The voice is the one for the tag the speaker was asked for, and when the iPhone has none there is no fallback to
    /// the system's default voice, which would read the text in the wrong language: it answers false and speaks nothing.
    /// A language no voice exists for stands in for a voice that was removed, so the Mac stays silent.
    @Test func theSystemEngineSpeaksNothingForALanguageItHasNoVoiceFor() throws {
        for tag in ["zz-ZZ", ""] {
            try #require(AVSpeechSynthesisVoice(language: tag) == nil, "this test needs tags no voice exists for")
        }
        let ended = Counter()
        let engine = SystemSpeechSynthesizerEngine(ended: { ended.increment() })

        #expect(!engine.speak("not spoken", languageTag: "zz-ZZ"))
        #expect(!engine.speak("not spoken", languageTag: ""))
        // Nothing was started, so a stop has nothing to stop and nothing is told.
        engine.stop()
        #expect(ended.value == 0)
    }

    /// The system calls its delegate on a thread of its choosing: each end hops to the main actor and tells the speaker,
    /// for a text that finished and for one that was cancelled, and for nothing else. The delegate is called by hand
    /// with an utterance that was never spoken.
    @Test func theSystemEnginesDelegateTellsTheEndOfAFinishedAndOfACancelledUtterance() async {
        let ended = Counter()
        let engine = SystemSpeechSynthesizerEngine(ended: { ended.increment() })
        let utterance = AVSpeechUtterance(string: " ")

        engine.speechSynthesizer(AVSpeechSynthesizer(), didFinish: utterance)
        await settle()
        #expect(ended.value == 1)

        engine.speechSynthesizer(AVSpeechSynthesizer(), didCancel: utterance)
        await settle()
        #expect(ended.value == 2)
    }

    /// An end that is still on its way to the main actor when the engine is let go finds nobody: the hop holds the
    /// engine weakly.
    @Test func anEndOnItsWayWhenTheSystemEngineIsReleasedTellsNobody() async {
        let ended = Counter()
        var engine: SystemSpeechSynthesizerEngine? = SystemSpeechSynthesizerEngine(ended: { ended.increment() })
        engine?.speechSynthesizer(AVSpeechSynthesizer(), didFinish: AVSpeechUtterance(string: " "))

        engine = nil
        await settle()

        #expect(ended.value == 0)
    }
}
