//
//  UITestChatVoiceServicesTests.swift
//  MaraudersTests
//

import AVFoundation
import Foundation
import Synchronization
import Testing

@testable import Marauders

/// The doubles UI tests run voice chat on, because the simulator has no microphone, no Dictation and no voice for most
/// languages. Each double keeps the contract of the real one (the doc comments of `VoiceRecording`, `VoiceTranscribing`,
/// `SpeechSpeaking` and `NarrationVoiceChoosing`), so a UI test that passes against it says something about the screens
/// and not about a shortcut the double took. The audio they make is a real m4a, because a UI test replays a card's file
/// and plays the seeded messages through the real player.
///
/// Every test works in a folder of its own and removes it afterwards, so this is a class.
@MainActor
@Suite(.timeLimit(.minutes(1)))
final class UITestChatVoiceServicesTests {
    private let root = FileManager.default.temporaryDirectory.appending(
        path: "UITestChatVoiceServicesTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    private var recordings: URL { root.appending(path: "recordings", directoryHint: .isDirectory) }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private func makeRecorder() -> UITestVoiceRecorder {
        UITestVoiceRecorder(directory: recordings)
    }

    /// The names of the files in `directory`; none when it does not exist.
    private func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// A recording made and stopped.
    private func record(with recorder: UITestVoiceRecorder) throws -> ChatVoiceRecording {
        try recorder.start()
        return try #require(recorder.stop())
    }

    /// Every progress report of a call, in the order they came, from whatever thread the call runs on.
    private final class Reports: Sendable {
        private let values = Mutex<[Double]>([])

        func add(_ fraction: Double) {
            values.withLock { $0.append(fraction) }
        }

        var all: [Double] { values.withLock { $0 } }
    }

    private let recording = ChatVoiceRecording(
        fileURL: URL(fileURLWithPath: "/chat-voice/take-1.m4a"), durationMs: 3_000)

    // MARK: - The audio

    @Test func theAudioIsAnM4AThatTheSystemOpensAndThatPlaysForThreeSecondsInSilence() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "audio.m4a")
        try UITestVoiceAudio.data.write(to: file)

        let opened = try AVAudioFile(forReading: file)

        // What the real recorder writes: mono AAC at 16,000 Hz.
        #expect(opened.fileFormat.channelCount == 1)
        #expect(opened.fileFormat.sampleRate == 16_000)
        let formatID = (opened.fileFormat.settings[AVFormatIDKey] as? NSNumber)?.uint32Value
        #expect(formatID == kAudioFormatMPEG4AAC)
        #expect(opened.length == 48_000)
        #expect(UITestVoiceAudio.durationMs == 3_000)

        // Nothing is heard: a UI test on a Mac must not play static through its speakers.
        let format = opened.processingFormat
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000))
        try opened.read(into: buffer)
        let samples = try #require(buffer.floatChannelData)
        let loudest = (0..<Int(buffer.frameLength)).map { abs(samples[0][$0]) }.max() ?? 1
        #expect(buffer.frameLength == 48_000)
        #expect(loudest < 0.001)
    }

    // MARK: - The recorder

    @Test func theRecorderNeverAsksForTheMicrophone() async {
        let recorder = makeRecorder()

        #expect(recorder.permission == .granted)
        #expect(await recorder.requestPermission())
        #expect(recorder.permission == .granted)
    }

    @Test func aRecordingIsAFileOfTheFolderItWasGivenAndLastsThreeSeconds() throws {
        let recorder = makeRecorder()
        #expect(recorder.elapsedMs == 0)

        try recorder.start()
        #expect(recorder.elapsedMs == 3_000)
        #expect(names(in: recordings).count == 1)
        let recording = try #require(recorder.stop())

        #expect(recording.durationMs == 3_000)
        #expect(recording.fileURL.deletingLastPathComponent().path == recordings.path)
        #expect(recording.fileURL.pathExtension == "m4a")
        // The file the card shows is one the real player can open, and it is the audio of the double, whole.
        #expect(try Data(contentsOf: recording.fileURL) == UITestVoiceAudio.data)
        #expect(try AVAudioFile(forReading: recording.fileURL).length == 48_000)
        // Stopped: nothing runs, and the file is the caller's now.
        #expect(recorder.elapsedMs == 0)
        #expect(names(in: recordings) == [recording.fileURL.lastPathComponent])
    }

    @Test func theRecordingsFolderIsTheRealRecordersByDefault() {
        #expect(UITestVoiceRecorder().directory == ChatVoiceRecorder.recordingsDirectory)
    }

    @Test func aSecondStartWhileOneRunsThrowsAndLeavesNothingBehind() throws {
        let recorder = makeRecorder()
        try recorder.start()

        #expect(throws: VoiceRecordingError.cannotStart) { try recorder.start() }

        #expect(names(in: recordings).count == 1)
        // The running recording is the same one, still whole.
        #expect(try #require(recorder.stop()).durationMs == 3_000)
    }

    @Test func aStopWithNothingRunningAnswersNil() throws {
        let recorder = makeRecorder()
        #expect(recorder.stop() == nil)

        _ = try record(with: recorder)

        // The recording was handed over: there is nothing to stop any more.
        #expect(recorder.stop() == nil)
    }

    @Test func cancellingDeletesTheRunningFileAndDoesNothingWhenNothingRuns() throws {
        let recorder = makeRecorder()
        recorder.cancel()
        try recorder.start()
        #expect(names(in: recordings).count == 1)

        recorder.cancel()

        #expect(names(in: recordings).isEmpty)
        #expect(recorder.elapsedMs == 0)
        #expect(recorder.stop() == nil)
    }

    @Test func aRecordingThatWasHandedOverIsDeletedOnlyByDiscard() throws {
        let recorder = makeRecorder()
        let recording = try record(with: recorder)

        recorder.cancel()
        #expect(exists(recording.fileURL))

        recorder.discard(recording)
        #expect(!exists(recording.fileURL))
        // A second discard of the same file, or of one that is not there, is harmless.
        recorder.discard(recording)
    }

    @Test func eachRecordingIsAFileOfItsOwn() throws {
        let recorder = makeRecorder()

        let first = try record(with: recorder)
        let second = try record(with: recorder)

        #expect(first.fileURL != second.fileURL)
        #expect(names(in: recordings).count == 2)
    }

    @Test func aRecorderThatIsReleasedWhileItRecordsDeletesItsFile() throws {
        var recorder: UITestVoiceRecorder? = makeRecorder()
        try recorder?.start()
        #expect(names(in: recordings).count == 1)

        recorder = nil

        #expect(names(in: recordings).isEmpty)
    }

    // MARK: - The transcriber

    @Test func thaiIsWrittenDownAsTheCannedThaiText() async {
        let outcome = await UITestVoiceTranscriber().transcribe(
            recording, languageCode: "th", installingPack: false, progress: { _ in })

        #expect(outcome == .text("สวัสดี วันนี้เป็นอย่างไรบ้าง"))
    }

    @Test func russianIsWrittenDownAsTheCannedRussianText() async {
        let outcome = await UITestVoiceTranscriber().transcribe(
            recording, languageCode: "ru", installingPack: false, progress: { _ in })

        #expect(outcome == .text("Привет, как дела сегодня?"))
    }

    @Test func aLanguageThatHasNoRowInThePlanIsNotEnabled() async {
        let outcome = await UITestVoiceTranscriber().transcribe(
            recording, languageCode: "en", installingPack: false, progress: { _ in })

        #expect(outcome == .notEnabled)
    }

    @Test func aTranscriberToldToFailFailsEveryCallInEveryLanguage() async {
        let transcriber = UITestVoiceTranscriber(fails: true)

        for code in ["th", "ru"] {
            for installing in [false, true] {
                let outcome = await transcriber.transcribe(
                    recording, languageCode: code, installingPack: installing, progress: { _ in })
                #expect(outcome == .failed, "\(code), installing: \(installing)")
            }
        }
    }

    @Test func russianNeedsItsPackUntilTheCallMayInstallItAndThenReportsHalfAndWholeBeforeItsText() async {
        let transcriber = UITestVoiceTranscriber(packMissing: true)
        let withoutInstalling = Reports()
        let installing = Reports()

        let missing = await transcriber.transcribe(
            recording, languageCode: "ru", installingPack: false, progress: { withoutInstalling.add($0) })
        let installed = await transcriber.transcribe(
            recording, languageCode: "ru", installingPack: true, progress: { installing.add($0) })

        #expect(missing == .packMissing)
        #expect(withoutInstalling.all.isEmpty)
        #expect(installed == .text("Привет, как дела сегодня?"))
        #expect(installing.all == [0.5, 1.0])
    }

    @Test func aMissingRussianPackLeavesThaiAlone() async {
        let reports = Reports()

        let outcome = await UITestVoiceTranscriber(packMissing: true).transcribe(
            recording, languageCode: "th", installingPack: false, progress: { reports.add($0) })

        #expect(outcome == .text("สวัสดี วันนี้เป็นอย่างไรบ้าง"))
        #expect(reports.all.isEmpty)
    }

    @Test func aTranscriberThatWasToldBothFailsBeforeItMissesAnything() async {
        let transcriber = UITestVoiceTranscriber(fails: true, packMissing: true)

        let outcome = await transcriber.transcribe(
            recording, languageCode: "ru", installingPack: false, progress: { _ in })

        #expect(outcome == .failed)
    }

    @Test func aCancelledCallAnswersFailed() async {
        let transcriber = UITestVoiceTranscriber()
        let call = Task {
            await transcriber.transcribe(recording, languageCode: "th", installingPack: false, progress: { _ in })
        }

        call.cancel()

        #expect(await call.value == .failed)
    }

    // MARK: - The speaker

    @Test func theSpeakerRemembersWhatItWasAskedToSayAndNeverFinishesOnItsOwn() async {
        let speaker = UITestSpeaker()
        var finished = 0
        speaker.onFinished = { finished += 1 }

        speaker.speak("Hello", languageTag: "en-US")
        // Time for a speaker that ends its text by itself to do so.
        await UploaderKit.settle()

        #expect(speaker.asked == [UITestSpeaker.Utterance(text: "Hello", languageTag: "en-US")])
        #expect(speaker.speaking == UITestSpeaker.Utterance(text: "Hello", languageTag: "en-US"))
        #expect(finished == 0)
    }

    @Test func aNewTextReplacesTheOneThatWasSpokenAndNobodyIsToldAboutIt() {
        let speaker = UITestSpeaker()
        var finished = 0
        speaker.onFinished = { finished += 1 }

        speaker.speak("First", languageTag: "en-US")
        speaker.speak("Second", languageTag: "ru-RU")

        #expect(speaker.speaking == UITestSpeaker.Utterance(text: "Second", languageTag: "ru-RU"))
        #expect(speaker.asked.map(\.text) == ["First", "Second"])
        #expect(finished == 0)
    }

    @Test func stoppingForgetsTheTextAndNobodyIsToldAboutIt() {
        let speaker = UITestSpeaker()
        var finished = 0
        speaker.onFinished = { finished += 1 }
        speaker.speak("Hello", languageTag: "en-US")

        speaker.stop()

        #expect(speaker.speaking == nil)
        #expect(finished == 0)
        // Nothing is spoken: stopping again is harmless.
        speaker.stop()
        #expect(speaker.speaking == nil)
    }

    @Test func aTextWithNothingToSayIsNotSpokenAndEndsAtOnce() {
        let speaker = UITestSpeaker()
        var finished = 0
        speaker.onFinished = { finished += 1 }

        speaker.speak(" \n ", languageTag: "en-US")

        #expect(speaker.speaking == nil)
        #expect(finished == 1)
    }

    // MARK: - The voices

    @Test func eachLanguageHasTheVoiceOfItsUsualRegion() throws {
        let voices = UITestNarrationVoices(hasVoices: true)
        let russian = try #require(ListeningLanguage(identifier: "ru"))
        let ukrainian = try #require(ListeningLanguage(identifier: "uk"))
        let japanese = try #require(ListeningLanguage(identifier: "ja"))

        #expect(voices.voiceLanguageTag(for: .thai) == "th-TH")
        #expect(voices.voiceLanguageTag(for: .english) == "en-US")
        #expect(voices.voiceLanguageTag(for: .spanish) == "es-ES")
        #expect(voices.voiceLanguageTag(for: russian) == "ru-RU")
        #expect(voices.voiceLanguageTag(for: ukrainian) == "uk-UA")
        #expect(voices.voiceLanguageTag(for: japanese) == "ja-JP")
    }

    @Test func aiPhoneWithoutVoicesHasNoVoiceForAnyLanguage() {
        let voices = UITestNarrationVoices(hasVoices: false)

        for language in ListeningLanguage.all {
            #expect(voices.voiceLanguageTag(for: language) == nil, "\(language.code)")
        }
    }
}
