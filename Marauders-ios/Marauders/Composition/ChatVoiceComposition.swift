//
//  ChatVoiceComposition.swift
//  Marauders
//

import Foundation

/// What voice chat runs on: the pieces that touch the iPhone itself, in one value, so the composition root can be handed
/// the real ones or, under UI tests and in tests, the doubles. Nothing here is built until the person uses it: a recorder
/// does not touch the microphone until a recording starts, and a speaker makes no voice until it speaks.
@MainActor
struct ChatVoiceDevices {
    /// Makes the recorder of one conversation's composer. A composer sets the recorder's `onEnded`, so a recorder that two
    /// conversations shared would tell one that the other's recording had ended: each composer has a recorder of its own.
    let makeRecorder: @MainActor () -> any VoiceRecording
    /// The one that writes recordings down for the whole app session. Its gate lets one writing-down span run at a time,
    /// which two of them could not do between them.
    let transcriber: any VoiceTranscribing
    /// The one player of voice messages: it plays one file at a time.
    let player: any VoicePlaying
    /// The one speaker of translations: it speaks one text at a time.
    let speaker: any SpeechSpeaking
    /// Which languages this iPhone has a voice for.
    let voices: any NarrationVoiceChoosing
    /// What keeps the screen awake while a chat output is active: the idle timer of the iPhone, or nothing under UI tests and
    /// in tests that give none.
    var screenAwake: any ScreenAwakeKeeping = NoScreenAwakeKeeper()
}

/// Builds voice chat for the composition root. A namespace of factories, like `UpdateGateComposition`: the pieces it
/// builds are the ones the whole app session shares (one of each), and the root wires them into `ChatServices`.
@MainActor
enum ChatVoiceComposition {
    private static let transcribeFailsArgument = "UITEST_VOICE_TRANSCRIBE_FAILS"
    private static let packMissingArgument = "UITEST_VOICE_PACK_MISSING"
    private static let noSpeechVoiceArgument = "UITEST_NO_SPEECH_VOICE"
    private static let longTranscriptArgument = "UITEST_VOICE_LONG_TRANSCRIPT"
    /// The defaults suite under UI tests keep the language the sender spoke in, apart from the app's own defaults.
    static let uiTestSpokenLanguageSuite = "marauders.uitest.chatspoken"

    /// The devices of this run.
    ///
    /// Outside UI tests they are the iPhone's own (the microphone, Apple's Dictation, the iPhone's voices), and no launch
    /// argument changes that. Under UI tests the recorder, the transcriber, the speaker and the voices are the doubles of
    /// `UITestChatVoiceServices.swift`, which the launch arguments `UITEST_VOICE_TRANSCRIBE_FAILS`,
    /// `UITEST_VOICE_PACK_MISSING`, `UITEST_NO_SPEECH_VOICE` and `UITEST_VOICE_LONG_TRANSCRIPT` change; the player stays the real one, which plays the
    /// silent m4a files the doubles make; and nothing holds the screen awake.
    ///
    /// - Parameters:
    ///   - isUITesting: Whether the run is a UI test. A test passes it, because a unit test cannot launch with arguments.
    ///   - arguments: The launch arguments.
    static func makeDevices(
        isUITesting: Bool = AppRuntimeConfiguration.isUITesting,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> ChatVoiceDevices {
        guard isUITesting else {
            return ChatVoiceDevices(
                makeRecorder: { ChatVoiceRecorder() }, transcriber: ChatVoiceTranscriber(), player: ChatVoicePlayer(),
                speaker: ChatSpeechSpeaker(), voices: SystemNarrationVoices(),
                screenAwake: IdleTimerScreenAwakeKeeper())
        }
        return ChatVoiceDevices(
            makeRecorder: { UITestVoiceRecorder() },
            transcriber: UITestVoiceTranscriber(
                fails: arguments.contains(transcribeFailsArgument),
                packMissing: arguments.contains(packMissingArgument),
                longTranscript: arguments.contains(longTranscriptArgument)
            ),
            player: ChatVoicePlayer(), speaker: UITestSpeaker(),
            voices: UITestNarrationVoices(hasVoices: !arguments.contains(noSpeechVoiceArgument)))
    }

    /// The voice half of the chat services, over `devices`. There is one of each for the whole app session: one audio
    /// coordinator, which is what lets one output sound at a time; the one `cache`, which the playback reads and the
    /// outbox moves a sent recording into; one transcriber, one player and one speaker (all in `devices`); and one memory
    /// of the language the sender spoke. Every conversation has a composer of its own over a recorder of its own, and
    /// each one's `submit` hands the message to the outbox with the conversation's handle.
    static func makeServices(
        devices: ChatVoiceDevices,
        cache: ChatVoiceCache,
        repository: any ChatVoiceRepository,
        outbox: ChatOutbox,
        reading: ChatReadingLanguageStore,
        spokenLanguage: ChatSpokenLanguageStore
    ) -> ChatVoiceServices {
        let coordinator = ChatAudioCoordinator(screenAwake: devices.screenAwake)
        let composers = ChatVoiceComposerRegistry { handle in
            ChatVoiceComposer(
                recorder: devices.makeRecorder(), transcriber: devices.transcriber, languages: spokenLanguage,
                // A card that has no remembered language starts in the language the chat is read in.
                readingLanguageCode: { reading.language?.code }, coordinator: coordinator,
                submit: { outbox.sendVoice($0, to: handle) })
        }
        return ChatVoiceServices(
            composers: composers,
            playback: ChatVoicePlayback(
                player: devices.player, cache: cache, fetch: FetchChatVoiceAudioUseCase(repository: repository),
                coordinator: coordinator),
            listen: ChatListenModel(speaker: devices.speaker, voices: devices.voices, coordinator: coordinator),
            coordinator: coordinator)
    }

    /// The memory of the language the sender last spoke, which every conversation's card shares. It is the iPhone's, so it
    /// is kept in the same defaults as the reading language. UI tests get a store on a suite of their own, cleared first,
    /// as the reading language's store does, so a choice one UI test makes never reaches the next test's first card.
    static func makeSpokenLanguageStore(
        defaults: UserDefaults = .standard, isUITesting: Bool = AppRuntimeConfiguration.isUITesting
    ) -> ChatSpokenLanguageStore {
        guard isUITesting else { return ChatSpokenLanguageStore(defaults: defaults) }
        let uiTestDefaults = UserDefaults(suiteName: uiTestSpokenLanguageSuite) ?? .standard
        uiTestDefaults.removePersistentDomain(forName: uiTestSpokenLanguageSuite)
        return ChatSpokenLanguageStore(defaults: uiTestDefaults)
    }

    /// Deletes what an earlier run left in the folder voice recordings are made in: a recording that a review card held
    /// when the app ended. `MaraudersApp` calls it once, at launch, off the main thread (it only lists and deletes files).
    /// Never under UI tests, whose recorder double makes its files in the same folder.
    ///
    /// It is safe ONLY because nothing that owns a recording survives a launch: a review card and the outbox keep their
    /// recordings in memory, and a folder with a file in it at launch holds a file nobody owns. If the outbox ever keeps
    /// its items on disk, this deletes their recordings, and has to change first.
    ///
    /// It is a function of the app's launch and not of the container's `init` on purpose: SwiftUI builds a container for
    /// every new root view and drops all but the first (see `connectUploaderRejections`), so a sweep in `init` would run
    /// again in the middle of a session and delete the recording of a card that is open.
    nonisolated static func sweepLeftoverRecordings(
        isUITesting: Bool, in directory: URL = ChatVoiceRecorder.recordingsDirectory
    ) {
        guard !isUITesting else { return }
        ChatVoiceRecorder.sweepLeftovers(in: directory)
    }
}
