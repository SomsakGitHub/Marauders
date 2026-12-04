//
//  UITestChatVoiceServices.swift
//  Marauders
//

import AVFoundation
import Foundation

// The doubles UI tests run voice chat on. The simulator has no microphone, cannot write speech down and has no voice
// for most languages, so under `UITEST` the composition root builds these in place of the recorder, the transcriber, the
// speaker and the voice chooser (`ChatVoiceComposition`). Each keeps the whole contract of the real one, so that a UI
// test that passes says something about the screens and not about a shortcut a double took.
//
// The launch arguments that change them (each is read where the doubles are built, and the doubles take plain Bool
// parameters so that a unit test can build every variant without one):
//
//   UITEST_VOICE_TRANSCRIBE_FAILS   the transcriber answers `.failed` to every call
//   UITEST_VOICE_PACK_MISSING       Russian needs its speech pack: `.packMissing` until the call may install it
//   UITEST_NO_SPEECH_VOICE          the iPhone has no voice for any language
//   UITEST_VOICE_LONG_TRANSCRIPT    the transcriber answers its text twenty times over: a card taller than the room

/// The audio of every voice message under UI tests: three seconds of silence in the format the real recorder writes
/// (AAC-LC, mono, 16,000 Hz) in an m4a file. It is made once, with the system's own encoder, so the real player and
/// `AVAudioFile` open it; a UI test plays it through the real player, and replays the card's file.
enum UITestVoiceAudio {
    /// How long the audio plays, and what the recorder double reports for a recording.
    static let durationMs = 3_000

    /// The bytes of the m4a file. Empty when the encoder failed, which the logs say.
    static let data = makeData()

    private static func makeData() -> Data {
        let sampleRate = 16_000
        let frames = AVAudioFrameCount(sampleRate * durationMs / 1_000)
        let file = FileManager.default.temporaryDirectory.appending(
            path: "uitest-voice-\(UUID().uuidString).m4a", directoryHint: .notDirectory)
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(sampleRate), channels: 1),
                let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
            else { return Data() }
            silence.frameLength = frames
            // Set to zero, not trusted to be: a UI test on a Mac must not play static through its speakers.
            silence.floatChannelData?[0].update(repeating: 0, count: Int(frames))
            do {
                // The file is finished when the writer is let go, which is the end of this block.
                let output = try AVAudioFile(forWriting: file, settings: ChatVoiceRecorder.settings)
                try output.write(from: silence)
            }
            return try Data(contentsOf: file)
        } catch {
            AppLog.error("voice", "the audio of the UI-test voice messages was not made")
            return Data()
        }
    }
}

/// A recorder that records nothing and keeps the contract of `VoiceRecording`: one recording at a time, started in a
/// file of the recordings folder, and stopped into a recording of `UITestVoiceAudio.durationMs`. It touches no audio
/// session and never asks for the microphone. The file is the audio of `UITestVoiceAudio`, so the card can replay it and
/// the outbox can move it into the voice cache.
///
/// It never ends a recording by itself, so `onEnded` is never called. Like the real recorder, one that is released while
/// it records deletes its file.
final class UITestVoiceRecorder: VoiceRecording {
    /// Where the recordings are made: the real recorder's folder unless a test says otherwise.
    let directory: URL
    var onEnded: (@MainActor (VoiceRecordingEnd, ChatVoiceRecording?) -> Void)?

    /// The file of the recording that runs now.
    private var runningFile: URL?

    init(directory: URL = ChatVoiceRecorder.recordingsDirectory) {
        self.directory = directory
    }

    isolated deinit {
        cancel()
    }

    var permission: VoiceRecordingPermission { .granted }

    func requestPermission() async -> Bool {
        true
    }

    func start() throws {
        guard runningFile == nil else { throw VoiceRecordingError.cannotStart }
        let url = directory.appending(path: "\(UUID().uuidString).m4a", directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try UITestVoiceAudio.data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw VoiceRecordingError.cannotStart
        }
        runningFile = url
    }

    /// The same length a stopped recording has: the running one is as long as it will be, so what a UI test reads on the
    /// screen does not change with the second it reads it in.
    var elapsedMs: Int {
        runningFile == nil ? 0 : UITestVoiceAudio.durationMs
    }

    func stop() -> ChatVoiceRecording? {
        guard let file = runningFile else { return nil }
        runningFile = nil
        return ChatVoiceRecording(fileURL: file, durationMs: UITestVoiceAudio.durationMs)
    }

    func cancel() {
        guard let file = runningFile else { return }
        runningFile = nil
        try? FileManager.default.removeItem(at: file)
    }

    func discard(_ recording: ChatVoiceRecording) {
        try? FileManager.default.removeItem(at: recording.fileURL)
    }
}

/// A transcriber that answers with a fixed text for each language of `VoiceTranscriptionPlan`: Thai and Russian. A
/// language that has no text here is not enabled, and a cancelled call answers `.failed`, as the real one's.
///
/// - `fails` makes every call answer `.failed` (`UITEST_VOICE_TRANSCRIBE_FAILS`).
/// - `packMissing` makes Russian need its speech pack (`UITEST_VOICE_PACK_MISSING`): a call that may not install it
///   answers `.packMissing`, and one that may reports progress 0.5 and then 1.0 and answers the Russian text. Thai is
///   always there. A transcriber that fails fails first.
/// - `longTranscript` answers the language's text `longTranscriptRepeats` times over, one minute of speech or so
///   (`UITEST_VOICE_LONG_TRANSCRIPT`): what makes the review card taller than the room at the largest text size.
nonisolated final class UITestVoiceTranscriber: VoiceTranscribing {
    /// The language whose pack `packMissing` takes away.
    private static let languageWithMissingPack = "ru"
    /// How many times `longTranscript` repeats the text: about 560 characters in Thai, under the transcript's limit.
    static let longTranscriptRepeats = 20

    private let fails: Bool
    private let packMissing: Bool
    private let longTranscript: Bool

    init(fails: Bool = false, packMissing: Bool = false, longTranscript: Bool = false) {
        self.fails = fails
        self.packMissing = packMissing
        self.longTranscript = longTranscript
    }

    func transcribe(
        _ recording: ChatVoiceRecording, languageCode: String, installingPack: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async -> VoiceTranscriptionOutcome {
        guard !Task.isCancelled, !fails else { return .failed }
        guard let text = Self.cannedText(forLanguage: languageCode) else { return .notEnabled }
        if packMissing, languageCode == Self.languageWithMissingPack {
            guard installingPack else { return .packMissing }
            progress(0.5)
            progress(1.0)
        }
        guard longTranscript else { return .text(text) }
        return .text(Array(repeating: text, count: Self.longTranscriptRepeats).joined(separator: " "))
    }

    private static func cannedText(forLanguage code: String) -> String? {
        switch code {
        case "th": "สวัสดี วันนี้เป็นอย่างไรบ้าง"
        case "ru": "Привет, как дела сегодня?"
        default: nil
        }
    }
}

/// A speaker that speaks nothing and keeps the contract of `SpeechSpeaking`, except that a text it was given never ends
/// on its own: it is spoken until `stop()` or another text replaces it, so a UI test can read what the Listen button was
/// asked to say for as long as it likes. A text with nothing to say is not spoken and ends at once, as the real
/// speaker's does. It draws nothing: the screen shows what was asked from the listen model.
final class UITestSpeaker: SpeechSpeaking {
    struct Utterance: Equatable {
        let text: String
        let languageTag: String
    }

    var onFinished: (@MainActor () -> Void)?

    /// Everything the speaker was asked to say, in order.
    private(set) var asked: [Utterance] = []
    /// The text that is being spoken now: the last one asked, until it is stopped or replaced.
    private(set) var speaking: Utterance?

    func speak(_ text: String, languageTag: String) {
        // What was spoken is replaced, and nobody is told about it.
        speaking = nil
        let utterance = Utterance(text: text, languageTag: languageTag)
        asked.append(utterance)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onFinished?()
            return
        }
        speaking = utterance
    }

    func stop() {
        speaking = nil
    }
}

/// The voices of an iPhone as UI tests have it: one for every language, in the language's usual region ("th-TH",
/// "en-US"), or none for any (`UITEST_NO_SPEECH_VOICE`).
struct UITestNarrationVoices: NarrationVoiceChoosing {
    let hasVoices: Bool

    func voiceLanguageTag(for language: ListeningLanguage) -> String? {
        guard hasVoices else { return nil }
        let likely = Locale.Language(identifier: language.code).maximalIdentifier
        guard let region = Locale(identifier: likely).region?.identifier else { return language.code }
        return "\(language.code)-\(region)"
    }
}
