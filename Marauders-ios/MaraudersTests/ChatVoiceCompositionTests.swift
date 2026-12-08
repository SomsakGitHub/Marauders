//
//  ChatVoiceCompositionTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What the composition root builds for voice chat: the composers, the playback and the listen model over the devices
/// the container was given, the one cache, the one coordinator, the one transcriber and the one memory of the language
/// the sender spoke, and what a session change leaves of them.
///
/// The container is built over devices of the test's own (the UI-test doubles over real files in a folder of the test,
/// a fake transcriber whose answers the test holds, and a player that plays nothing), so each of these is read as a
/// FINAL state: which files are left in which folder, what plays, what speaks, which output the coordinator calls
/// current, and what each composer holds. A test that built the real devices would touch the microphone.
///
/// Every test works in a folder of its own and removes it afterwards, so this is a class.
@MainActor
@Suite(.timeLimit(.minutes(1)))
final class ChatVoiceCompositionTests {
    private let root = FileManager.default.temporaryDirectory.appending(
        path: "ChatVoiceCompositionTests-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// The recorder double's folder, where every recording of these tests is made.
    private var recordingsDirectory: URL { root.appending(path: "recordings", directoryHint: .isDirectory) }
    /// The voice cache's folder.
    private var cacheDirectory: URL { root.appending(path: "chat-voice", directoryHint: .isDirectory) }

    private let defaults = ThrowawayDefaults()
    private let repository = StubChatRepository()
    private let transcriber = FakeTranscriber()
    private let player = PlayerSpy()
    private let speaker = UITestSpeaker()
    private let made = MadeRecorders()
    private let screenAwake = ChatAudioCoordinatorTests.KeeperSpy()
    private let cache: ChatVoiceCache
    private let devices: ChatVoiceDevices
    private let container: AppDependencyContainer

    init() {
        let recordings = root.appending(path: "recordings", directoryHint: .isDirectory)
        let made = made
        let cache = ChatVoiceCache(directory: root.appending(path: "chat-voice", directoryHint: .isDirectory))
        let devices = ChatVoiceDevices(
            makeRecorder: { made.make(in: recordings) },
            transcriber: transcriber, player: player, speaker: speaker,
            voices: UITestNarrationVoices(hasVoices: true), screenAwake: screenAwake)
        self.cache = cache
        self.devices = devices
        container = AppDependencyContainer(
            chatRepository: repository, chatVoiceDevices: devices, chatVoiceCache: cache,
            viewerDefaults: defaults.defaults)
        // Chat is read in Thai, a language the iPhone can write down, so a card starts in it until the sender says more.
        container.chat.reading.choose(.thai)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    private var voice: ChatVoiceServices { container.chat.voice }

    private func composer(_ handle: String) -> ChatVoiceComposer {
        voice.composers.composer(for: handle)
    }

    /// A recording of the conversation, stopped into its card.
    private func recordAndStop(_ composer: ChatVoiceComposer) async {
        await composer.startRecording()
        composer.stopRecording()
    }

    /// The names of the files in `directory`; none when it does not exist.
    private func names(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    private func waitUntil(_ condition: () -> Bool) async {
        await UploaderKit.waitUntil(condition)
    }

    private let anOffer = ChatListenOffer(languageTag: "en-US", languageName: "English")

    // MARK: - One of each

    @Test func everyConversationRecordsWithARecorderOfItsOwn() async throws {
        let alice = composer("@alice")
        let bob = composer("@bob")

        await alice.startRecording()
        await bob.startRecording()

        // A recorder that two conversations shared would refuse the second recording, and would tell one conversation
        // that the other's recording had ended.
        #expect(alice.phase == .recording)
        #expect(bob.phase == .recording)
        #expect(made.recorders.count == 2)
        #expect(made.recorders[0] !== made.recorders[1])
        alice.stopRecording()
        bob.stopRecording()
        #expect(alice.recording?.fileURL != bob.recording?.fileURL)
        #expect(names(in: recordingsDirectory).count == 2)
    }

    @Test func everyComposerWritesItsRecordingDownThroughTheOneTranscriberAndStartsInTheReadingLanguage() async throws {
        let alice = composer("@alice")
        let bob = composer("@bob")

        await recordAndStop(alice)
        await recordAndStop(bob)
        // The card asks the transcriber from a task of its own, which the main actor runs after the stop.
        await waitUntil { transcriber.calls.count == 2 }

        #expect(transcriber.calls.count == 2)
        #expect(transcriber.calls.map(\.languageCode) == ["th", "th"])
        let recordings = try [#require(alice.recording), #require(bob.recording)]
        #expect(transcriber.calls.map(\.recording) == recordings)
        #expect(transcriber.calls.map(\.installingPack) == [false, false])
    }

    @Test func theLanguageASenderChoosesIsRememberedForEveryConversationAndForTheNextLaunch() async {
        let alice = composer("@alice")
        let bob = composer("@bob")
        await recordAndStop(alice)
        #expect(alice.languageCode == "th")

        alice.chooseLanguage("ru")
        await recordAndStop(bob)

        // One memory for the iPhone: not one for each conversation.
        #expect(bob.languageCode == "ru")
        // And it is kept in the container's own defaults (not in the app's standard ones, which a test must not touch),
        // so a container built later over them starts in it.
        #expect(ChatSpokenLanguageStore(defaults: defaults.defaults).last == "ru")
        let later = AppDependencyContainer(
            chatRepository: repository, chatVoiceDevices: devices, chatVoiceCache: cache,
            viewerDefaults: defaults.defaults)
        let carol = later.chat.voice.composers.composer(for: "@carol")
        await recordAndStop(carol)
        #expect(carol.languageCode == "ru")
    }

    @Test func oneOutputSoundsAtATimeAcrossPlaybackSpeechAndRecording() async throws {
        let message = UUID()
        let file = root.appending(path: "own.m4a")

        voice.playback.toggleLocal(file: file, key: message, durationMs: 3_000)
        #expect(player.playing == file)
        #expect(voice.coordinator.current == .voiceMessage)

        // Speech takes the output: the playback is stopped, through the coordinator they share.
        voice.listen.toggle(messageID: UUID(), text: "Hello", offer: anOffer)
        #expect(player.playing == nil)
        #expect(voice.playback.state(for: message) == .idle)
        #expect(speaker.speaking?.text == "Hello")
        #expect(voice.coordinator.current == .speech)

        // A recording takes it from the speech.
        await composer("@alice").startRecording()
        #expect(speaker.speaking == nil)
        #expect(voice.listen.spokenText == nil)
        #expect(voice.coordinator.current == .recording)
        #expect(voice.coordinator.isRecording)
    }

    @Test func theListenModelSpeaksOnTheSpeakerAndAsksTheVoicesOfTheDevices() throws {
        let message = ChatMessage(body: "สวัสดี")
        let shown = ChatRowDisplay(text: "Hello", caption: .translatedFrom(code: "th"))

        let offer = try #require(voice.listen.offer(for: message, display: shown, readingLanguage: .thai))
        voice.listen.toggle(messageID: message.id, text: "Hello", offer: offer)

        #expect(offer == ChatListenOffer(languageTag: "th-TH", languageName: ListeningLanguage.thai.displayName()))
        #expect(speaker.speaking == UITestSpeaker.Utterance(text: "Hello", languageTag: "th-TH"))
        #expect(voice.listen.isSpeaking(message.id))
    }

    // MARK: - The cache

    @Test func aRecordingThatWasSentIsFoundInTheFolderThePlaybackReadsFrom() async throws {
        transcriber.script(.answers(.text("สวัสดี")))
        let heard = DeliveredMessages()
        container.chat.outbox.setDeliveryHandler({ heard.messages.append($0) }, for: "@alice")
        let alice = composer("@alice")
        await recordAndStop(alice)
        await waitUntil { alice.textState == .ready("สวัสดี") }
        let recorded = try #require(alice.recording?.fileURL)

        alice.send()
        await waitUntil { !heard.messages.isEmpty }
        let delivered = try #require(heard.messages.first)

        // The voice message went to the conversation it was written in, with its text and the file of the recording.
        #expect(repository.voiceSends.map(\.handle) == ["@alice"])
        #expect(repository.voiceSends.first?.draft.transcript == "สวัสดี")
        #expect(repository.voiceSends.first?.draft.language == "th")
        #expect(repository.voiceSends.first?.draft.recording.fileURL == recorded)
        // The recording moved into the cache of the playback, under the message's id, and is nowhere else.
        #expect(cache.contains(delivered.id))
        #expect(try Data(contentsOf: cache.url(forMessage: delivered.id)) == UITestVoiceAudio.data)
        #expect(names(in: recordingsDirectory).isEmpty)

        // So the sender's own message plays at once, with no download.
        await voice.playback.toggle(messageID: delivered.id, handle: "@alice", durationMs: 3_000)
        #expect(player.playing == cache.url(forMessage: delivered.id))
        #expect(repository.audioRequests.isEmpty)
    }

    @Test func eachConversationSendsToItsOwnHandle() async {
        transcriber.script(.answers(.text("one")), .answers(.text("two")))
        let alice = composer("@alice")
        let bob = composer("@bob")
        await recordAndStop(alice)
        await recordAndStop(bob)
        await waitUntil { alice.textState == .ready("one") && bob.textState == .ready("two") }

        bob.send()
        alice.send()
        await waitUntil { repository.voiceSends.count == 2 }

        #expect(Set(repository.voiceSends.map(\.handle)) == ["@alice", "@bob"])
        let toBob = repository.voiceSends.first { $0.handle == "@bob" }
        #expect(toBob?.draft.transcript == "two")
    }

    // MARK: - A session change

    @Test func aSessionChangeStopsWhatPlaysAndEmptiesTheCache() async throws {
        let playing = UUID()
        try cache.store(Data("a".utf8), forMessage: playing)
        try cache.store(Data("b".utf8), forMessage: UUID())
        await voice.playback.toggle(messageID: playing, handle: "@alice", durationMs: 3_000)
        try #require(player.playing == cache.url(forMessage: playing))
        try #require(voice.coordinator.current == .voiceMessage)

        container.chat.resetForSessionChange()

        #expect(player.playing == nil)
        #expect(voice.coordinator.current == nil)
        #expect(voice.playback.state(for: playing) == .idle)
        #expect(names(in: cacheDirectory).isEmpty)
    }

    /// The screen was held while the message played; a sign-out stops it, and the screen may lock again.
    @Test func aSessionChangeReleasesTheScreen() async throws {
        let playing = UUID()
        try cache.store(Data("a".utf8), forMessage: playing)
        await voice.playback.toggle(messageID: playing, handle: "@alice", durationMs: 3_000)
        try #require(screenAwake.values == [true])

        container.chat.resetForSessionChange()

        #expect(screenAwake.values == [true, false])
    }

    @Test func aSessionChangeStopsWhatIsSpoken() throws {
        voice.listen.toggle(messageID: UUID(), text: "Hello", offer: anOffer)
        try #require(speaker.speaking != nil)
        try #require(voice.coordinator.current == .speech)

        container.chat.resetForSessionChange()

        #expect(speaker.speaking == nil)
        #expect(voice.listen.spokenText == nil)
        #expect(voice.coordinator.current == nil)
    }

    @Test func aSessionChangeCancelsARecordingDropsACardAndIgnoresTheAnswerThatComesLate() async throws {
        let alice = composer("@alice")
        await recordAndStop(alice)
        let bob = composer("@bob")
        await bob.startRecording()
        try #require(alice.phase == .review)
        try #require(bob.phase == .recording)
        try #require(names(in: recordingsDirectory).count == 2)

        container.chat.resetForSessionChange()

        #expect(alice.phase == .idle)
        #expect(alice.recording == nil)
        #expect(bob.phase == .idle)
        #expect(names(in: recordingsDirectory).isEmpty)
        #expect(voice.coordinator.current == nil)
        #expect(!voice.coordinator.isRecording)
        // No composer of the viewer who left is kept: the conversation gets a new one.
        #expect(composer("@alice") !== alice)
        #expect(composer("@bob") !== bob)

        // The writing down that was still out answers after the viewer has gone, and changes nothing.
        transcriber.release(call: 0, with: .text("late"))
        await UploaderKit.settle()
        #expect(alice.phase == .idle)
        #expect(alice.recording == nil)
        #expect(alice.textState == .writing)
    }

    @Test func aSessionRestartEmptiesTheVoiceServicesInATaskOfItsOwn() async {
        let alice = composer("@alice")
        await recordAndStop(alice)
        let bob = composer("@bob")
        await bob.startRecording()

        let restart = container.chat.restartForSessionChange(signedIn: false)

        // Nothing changed inside the caller's statement: SwiftUI calls this from inside an observed write.
        #expect(alice.phase == .review)
        #expect(bob.phase == .recording)
        await restart.value
        #expect(alice.phase == .idle)
        #expect(bob.phase == .idle)
        #expect(names(in: recordingsDirectory).isEmpty)
    }

    // MARK: - The devices by launch argument

    private func transcribe(_ devices: ChatVoiceDevices, _ code: String, installing: Bool = false) async
        -> VoiceTranscriptionOutcome
    {
        let recording = ChatVoiceRecording(fileURL: URL(fileURLWithPath: "/chat-voice/take-1.m4a"), durationMs: 3_000)
        return await devices.transcriber.transcribe(
            recording, languageCode: code, installingPack: installing, progress: { _ in })
    }

    @Test func outsideUITestsTheDevicesAreTheIPhonesOwnWhateverTheArgumentsSay() {
        let devices = ChatVoiceComposition.makeDevices(
            isUITesting: false,
            arguments: ["UITEST_VOICE_TRANSCRIBE_FAILS", "UITEST_VOICE_PACK_MISSING", "UITEST_NO_SPEECH_VOICE"])

        #expect(devices.makeRecorder() is ChatVoiceRecorder)
        #expect(devices.transcriber is ChatVoiceTranscriber)
        #expect(devices.player is ChatVoicePlayer)
        #expect(devices.speaker is ChatSpeechSpeaker)
        #expect(devices.voices is SystemNarrationVoices)
        #expect(devices.screenAwake is IdleTimerScreenAwakeKeeper)
    }

    @Test func inUITestsTheDevicesAreTheDoublesAndTheRealPlayerOfTheFilesTheyMake() {
        let devices = ChatVoiceComposition.makeDevices(isUITesting: true, arguments: ["UITEST"])

        #expect(devices.makeRecorder() is UITestVoiceRecorder)
        #expect(devices.transcriber is UITestVoiceTranscriber)
        #expect(devices.player is ChatVoicePlayer)
        #expect(devices.speaker is UITestSpeaker)
        #expect(devices.voices is UITestNarrationVoices)
        #expect(devices.screenAwake is NoScreenAwakeKeeper)
    }

    @Test func everyConversationOfAUITestGetsARecorderOfItsOwn() {
        let devices = ChatVoiceComposition.makeDevices(isUITesting: true, arguments: ["UITEST"])
        let first = devices.makeRecorder()
        let second = devices.makeRecorder()

        #expect(first !== second)
    }

    @Test func withNoVoiceArgumentTheDoublesAnswerAsTheyDoByDefault() async {
        let devices = ChatVoiceComposition.makeDevices(isUITesting: true, arguments: ["UITEST"])

        #expect(await transcribe(devices, "th") == .text("สวัสดี วันนี้เป็นอย่างไรบ้าง"))
        #expect(await transcribe(devices, "ru") == .text("Привет, как дела сегодня?"))
        #expect(devices.voices.voiceLanguageTag(for: .thai) == "th-TH")
    }

    @Test func theTranscribeFailsArgumentMakesWritingDownFailAndNothingElse() async {
        let devices = ChatVoiceComposition.makeDevices(
            isUITesting: true, arguments: ["UITEST", "UITEST_VOICE_TRANSCRIBE_FAILS"])

        #expect(await transcribe(devices, "th") == .failed)
        #expect(await transcribe(devices, "ru") == .failed)
        #expect(devices.voices.voiceLanguageTag(for: .thai) == "th-TH")
    }

    @Test func thePackMissingArgumentMakesRussianNeedItsPackAndNothingElse() async {
        let devices = ChatVoiceComposition.makeDevices(
            isUITesting: true, arguments: ["UITEST", "UITEST_VOICE_PACK_MISSING"])

        #expect(await transcribe(devices, "ru") == .packMissing)
        #expect(await transcribe(devices, "ru", installing: true) == .text("Привет, как дела сегодня?"))
        #expect(await transcribe(devices, "th") == .text("สวัสดี วันนี้เป็นอย่างไรบ้าง"))
        #expect(devices.voices.voiceLanguageTag(for: .thai) == "th-TH")
    }

    @Test func theNoSpeechVoiceArgumentTakesTheVoicesAwayAndNothingElse() async {
        let devices = ChatVoiceComposition.makeDevices(
            isUITesting: true, arguments: ["UITEST", "UITEST_NO_SPEECH_VOICE"])

        #expect(devices.voices.voiceLanguageTag(for: .thai) == nil)
        #expect(devices.voices.voiceLanguageTag(for: .english) == nil)
        #expect(await transcribe(devices, "th") == .text("สวัสดี วันนี้เป็นอย่างไรบ้าง"))
        #expect(await transcribe(devices, "ru") == .text("Привет, как дела сегодня?"))
    }

    @Test func theLongTranscriptArgumentRepeatsTheTextAndNothingElse() async {
        let devices = ChatVoiceComposition.makeDevices(
            isUITesting: true, arguments: ["UITEST", "UITEST_VOICE_LONG_TRANSCRIPT"])
        let thai = "สวัสดี วันนี้เป็นอย่างไรบ้าง"

        let long = Array(repeating: thai, count: UITestVoiceTranscriber.longTranscriptRepeats).joined(separator: " ")
        #expect(await transcribe(devices, "th") == .text(long))
        #expect(long.count <= ChatRules.maxVoiceTranscriptCharacters)
        #expect(devices.voices.voiceLanguageTag(for: .thai) == "th-TH")
        // Outside UI tests the argument changes nothing.
        let real = ChatVoiceComposition.makeDevices(isUITesting: false, arguments: ["UITEST_VOICE_LONG_TRANSCRIPT"])
        #expect(real.transcriber is ChatVoiceTranscriber)
    }

    // MARK: - The language the sender spoke

    @Test func theAppsSpokenLanguageStoreKeepsTheChoiceInTheDefaultsItIsGiven() {
        let store = ChatVoiceComposition.makeSpokenLanguageStore(defaults: defaults.defaults, isUITesting: false)

        store.last = "ru"

        #expect(ChatSpokenLanguageStore(defaults: defaults.defaults).last == "ru")
    }

    @Test func underUITestsTheSpokenLanguageStartsEmptyAndTheChoiceStaysWithTheLaunch() throws {
        // What an earlier launch of the UI tests left in the suite they keep it in, and what the given defaults hold.
        let suite = try #require(UserDefaults(suiteName: ChatVoiceComposition.uiTestSpokenLanguageSuite))
        ChatSpokenLanguageStore(defaults: suite).last = "ru"
        ChatSpokenLanguageStore(defaults: defaults.defaults).last = "ru"

        let store = ChatVoiceComposition.makeSpokenLanguageStore(defaults: defaults.defaults, isUITesting: true)
        defer { store.last = nil }

        // A choice an earlier launch kept is not met, and this launch's choice reaches nobody else.
        #expect(store.last == nil)
        store.last = "th"
        #expect(ChatSpokenLanguageStore(defaults: defaults.defaults).last == "ru")
    }

    // MARK: - The launch sweep

    @Test func theLaunchSweepDeletesWhatAnEarlierRunLeftInTheRecordingsFolderAndNothingElse() throws {
        try FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: recordingsDirectory.appending(path: "a.m4a"))
        try Data("b".utf8).write(to: recordingsDirectory.appending(path: "b.m4a"))
        let elsewhere = root.appending(path: "keep.m4a")
        try Data("c".utf8).write(to: elsewhere)

        ChatVoiceComposition.sweepLeftoverRecordings(isUITesting: false, in: recordingsDirectory)

        #expect(names(in: recordingsDirectory).isEmpty)
        #expect(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    @Test func theLaunchSweepDoesNotRunUnderUITests() throws {
        try FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: recordingsDirectory.appending(path: "a.m4a"))

        ChatVoiceComposition.sweepLeftoverRecordings(isUITesting: true, in: recordingsDirectory)

        #expect(names(in: recordingsDirectory) == ["a.m4a"])
    }
}

// MARK: - Doubles

/// A player that remembers which file plays and plays nothing.
@MainActor
private final class PlayerSpy: VoicePlaying {
    private(set) var playing: URL?
    var currentTimeMs = 0
    var onFinished: (@MainActor () -> Void)?

    func play(fileURL: URL) throws { playing = fileURL }
    func pause() {}
    func resume() {}
    func stop() { playing = nil }
}

/// The recorders the container's composers were given, in the order they were made.
@MainActor
private final class MadeRecorders {
    private(set) var recorders: [UITestVoiceRecorder] = []

    func make(in directory: URL) -> UITestVoiceRecorder {
        let recorder = UITestVoiceRecorder(directory: directory)
        recorders.append(recorder)
        return recorder
    }
}

/// The messages a conversation was told were delivered.
@MainActor
private final class DeliveredMessages {
    var messages: [ChatMessage] = []
}
