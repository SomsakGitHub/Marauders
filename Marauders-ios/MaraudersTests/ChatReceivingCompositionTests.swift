//
//  ChatReceivingCompositionTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// What the composition root hands the screens that show voice messages: the conversation a screen gets is built over the
/// container's own playback, and the profile stack hands the same voice services to every conversation it pushes. Both
/// are read from the container the app builds, because a screen cannot be unit-tested and a wire left out here would only
/// show as a bubble that plays on after it was replaced.
///
/// The container is built over devices of the test's own (a player that plays nothing and the doubles of the UI tests),
/// in a folder of the test's own, which is removed afterwards, so this is a class.
@MainActor
@Suite(.timeLimit(.minutes(1)))
final class ChatReceivingCompositionTests {
    private let root = FileManager.default.temporaryDirectory.appending(
        path: "ChatReceivingCompositionTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let defaults = ThrowawayDefaults()
    private let repository = StubChatRepository()
    private let player = FakeVoicePlayer()
    private let container: AppDependencyContainer

    private static let handle = "@alice"

    init() {
        let recordings = root.appending(path: "recordings", directoryHint: .isDirectory)
        let devices = ChatVoiceDevices(
            makeRecorder: { UITestVoiceRecorder(directory: recordings) },
            transcriber: FakeTranscriber(), player: player, speaker: UITestSpeaker(),
            voices: UITestNarrationVoices(hasVoices: true))
        container = AppDependencyContainer(
            chatRepository: repository, chatVoiceDevices: devices,
            chatVoiceCache: ChatVoiceCache(directory: root.appending(path: "chat-voice", directoryHint: .isDirectory)),
            viewerDefaults: defaults.defaults)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private var voice: ChatVoiceServices { container.chat.voice }

    private func makeRecording() throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appending(path: "recording-\(UUID().uuidString).m4a")
        try Data("a recording".utf8).write(to: file)
        return file
    }

    // MARK: - The conversation

    /// The replay of an unsent bubble is the container's playback's, so the conversation the container builds must end it
    /// through that same playback when the message is delivered. A conversation built with another one, or none, would
    /// leave it playing.
    @Test func theConversationTheContainerBuildsEndsTheReplayOfAMessageWhenItIsDelivered() async throws {
        let gate = SignOutGate()
        repository.beforeVoiceSendReturns = { _ in await gate.wait() }
        let conversation = container.makeChatConversationViewModel(handle: Self.handle)
        await conversation.loadIfNeeded()
        conversation.setVisible(true)
        let recording = try makeRecording()
        container.chat.outbox.sendVoice(
            ChatVoiceDraft(
                recording: ChatVoiceRecording(fileURL: recording, durationMs: 3_000), transcript: "", language: nil),
            to: Self.handle)
        await UploaderKit.waitUntil { self.repository.voiceSends.count == 1 }
        let item = try #require(container.chat.outbox.items(for: Self.handle).first)
        voice.playback.toggleLocal(file: recording, key: item.clientID, durationMs: 3_000)
        #expect(voice.playback.state(for: item.clientID) == .playing(progress: 0))

        await gate.open()
        await UploaderKit.waitUntil { !conversation.messages.isEmpty }

        let delivered = try #require(conversation.messages.first)
        #expect(delivered.clientID == item.clientID)
        #expect(voice.playback.state(for: item.clientID) == .idle)
        #expect(player.calls == [.play(recording), .stop])
        #expect(voice.coordinator.current == nil)
    }

    // MARK: - The profile stack

    @Test func theProfileStackHandsEveryChatScreenTheContainersVoiceServices() {
        let handed = container.profileNavigation.chat.voice

        #expect(handed.playback === voice.playback)
        #expect(handed.listen === voice.listen)
        #expect(handed.coordinator === voice.coordinator)
        #expect(handed.composers === voice.composers)
    }
}
