//
//  ChatVoiceUseCaseTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

/// The voice use cases, and the Domain types they stand on: a voice message's length as people read it, the limits, and
/// the rule for its transcript.
@MainActor
struct ChatVoiceUseCaseTests {
    private static let clientID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private static let messageID = UUID(uuidString: "66666666-7777-4888-9999-000000000000")!
    private static let file = URL(fileURLWithPath: "/chat-voice/take-1.m4a")

    private static func draft(durationMs: Int = 12_000, transcript: String = "hello", language: String? = "en")
        -> ChatVoiceDraft
    {
        ChatVoiceDraft(
            recording: ChatVoiceRecording(fileURL: file, durationMs: durationMs), transcript: transcript,
            language: language)
    }

    // MARK: - Sending

    @Test func sendPassesTheHandleTheClientIDTheRecordingAndTheLanguageOn() async throws {
        let repository = RecordingVoiceRepository()

        _ = try await SendChatVoiceMessageUseCase(repository: repository)
            .execute(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)

        #expect(repository.sends.map(\.handle) == ["@alice"])
        #expect(repository.sends.map(\.clientID) == [Self.clientID])
        #expect(repository.sends.map(\.draft) == [Self.draft()])
    }

    @Test func sendReturnsTheMessageTheRepositoryStored() async throws {
        let stored = ChatMessage(
            id: Self.messageID, body: "stored", fromViewer: true, clientID: Self.clientID,
            voice: ChatVoice(durationMs: 12_000))
        let repository = RecordingVoiceRepository()
        repository.sendResult = .success(stored)

        let sent = try await SendChatVoiceMessageUseCase(repository: repository)
            .execute(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)

        #expect(sent == stored)
    }

    /// The text that goes out is the normalized one: trimmed, and `""` for text with nothing in it (audio only).
    @Test(arguments: [
        ("  hi\nthere \n", "hi\nthere"),
        ("hello", "hello"),
        ("", ""),
        ("   \n\t ", ""),
    ])
    func theTranscriptThatGoesOutIsTheNormalizedOne(transcript: String, sent: String) async throws {
        let repository = RecordingVoiceRepository()

        _ = try await SendChatVoiceMessageUseCase(repository: repository)
            .execute(handle: "@alice", draft: Self.draft(transcript: transcript), clientID: Self.clientID)

        #expect(repository.sends.map(\.draft.transcript) == [sent])
        // Nothing but the text changed.
        #expect(repository.sends.map(\.draft.recording) == [Self.draft().recording])
        #expect(repository.sends.map(\.draft.language) == ["en"])
    }

    /// The Worker takes 1 ms to 60,000 ms. The one second the recorder keeps at least is the recorder's rule, not this
    /// one's.
    @Test(arguments: [1, 999, 1_000, 12_000, 59_999, 60_000])
    func aLengthTheWorkerTakesIsSent(durationMs: Int) async throws {
        let repository = RecordingVoiceRepository()

        _ = try await SendChatVoiceMessageUseCase(repository: repository)
            .execute(handle: "@alice", draft: Self.draft(durationMs: durationMs), clientID: Self.clientID)

        #expect(repository.sends.map(\.draft.recording.durationMs) == [durationMs])
    }

    @Test(arguments: [0, -1, 60_001, 120_000, Int.max])
    func aLengthOutsideWhatTheWorkerTakesIsRefusedWithoutARequest(durationMs: Int) async {
        let repository = RecordingVoiceRepository()

        await #expect(throws: ChatError.invalidVoice) {
            _ = try await SendChatVoiceMessageUseCase(repository: repository)
                .execute(handle: "@alice", draft: Self.draft(durationMs: durationMs), clientID: Self.clientID)
        }

        #expect(repository.sends.isEmpty)
    }

    /// The limit is counted in code points, as the Worker and Postgres count: 3,001 are refused however they are
    /// written, and text a reader can see nothing of is refused rather than sent as an empty transcript.
    @Test func aTranscriptTheRuleRefusesIsRefusedWithoutARequest() async {
        let refused = [
            String(repeating: "x", count: 3001),
            String(repeating: "😀", count: 3001),
            String(repeating: "ที่", count: 1001),
            "\u{200C}\u{200D}",
            "\u{FE0F}",
            "\u{2800}",
            "\u{FFFC}",
            " \u{2060} \n",
        ]
        for transcript in refused {
            let repository = RecordingVoiceRepository()

            await #expect(throws: ChatError.invalidVoice, "\(transcript.unicodeScalars.count) scalars") {
                _ = try await SendChatVoiceMessageUseCase(repository: repository)
                    .execute(handle: "@alice", draft: Self.draft(transcript: transcript), clientID: Self.clientID)
            }

            #expect(repository.sends.isEmpty)
        }
    }

    @Test func aTranscriptOfExactlyTheLimitIsSent() async throws {
        let repository = RecordingVoiceRepository()
        let atLimit = String(repeating: "😀", count: 3000)

        _ = try await SendChatVoiceMessageUseCase(repository: repository)
            .execute(handle: "@alice", draft: Self.draft(transcript: atLimit), clientID: Self.clientID)

        #expect(repository.sends.map(\.draft.transcript) == [atLimit])
    }

    @Test func aRefusalOfTheRepositoryIsPassedOnAsItIs() async {
        let repository = RecordingVoiceRepository()
        repository.sendResult = .failure(ChatError.notMutual)

        await #expect(throws: ChatError.notMutual) {
            _ = try await SendChatVoiceMessageUseCase(repository: repository)
                .execute(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
        }

        #expect(repository.sends.count == 1)
    }

    // MARK: - The audio of a voice message

    @Test func theAudioComesFromTheRepositoryForTheMessageAsked() async throws {
        let audio = Data([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70])
        let repository = RecordingVoiceRepository()
        repository.downloadResult = .success(audio)

        let loaded = try await FetchChatVoiceAudioUseCase(repository: repository)
            .execute(handle: "@alice", messageID: Self.messageID)

        #expect(loaded == audio)
        #expect(repository.downloads.map(\.handle) == ["@alice"])
        #expect(repository.downloads.map(\.messageID) == [Self.messageID])
    }

    @Test func aFailedDownloadIsPassedOnAsItIs() async {
        let repository = RecordingVoiceRepository()
        repository.downloadResult = .failure(ChatError.notFound)

        await #expect(throws: ChatError.notFound) {
            _ = try await FetchChatVoiceAudioUseCase(repository: repository)
                .execute(handle: "@alice", messageID: Self.messageID)
        }
    }

    // MARK: - A voice message's length as people read it

    /// Whole seconds, rounded up, as minutes and seconds: a message never reads shorter than it plays.
    @Test(arguments: [
        (0, "0:00"),
        (1, "0:01"),
        (999, "0:01"),
        (1_000, "0:01"),
        (1_001, "0:02"),
        (5_000, "0:05"),
        (12_000, "0:12"),
        (59_000, "0:59"),
        (59_001, "1:00"),
        (59_600, "1:00"),
        (60_000, "1:00"),
        (60_001, "1:01"),
        (125_000, "2:05"),
    ])
    func theLengthReadsAsMinutesAndWholeSecondsRoundedUp(durationMs: Int, text: String) {
        #expect(ChatVoice(durationMs: durationMs).durationText == text)
    }

    /// A length the Worker never sends still reads, and never traps on the way: nothing below 0 reads below `0:00`, and
    /// the largest `Int` rounds up without overflowing.
    @Test func aLengthOutsideWhatTheWorkerSendsStillReads() {
        #expect(ChatVoice(durationMs: -1).durationText == "0:00")
        #expect(ChatVoice(durationMs: Int.min).durationText == "0:00")
        #expect(ChatVoice(durationMs: Int.max).durationText == "153722867280912:56")
    }

    // MARK: - The message that carries it

    @Test func aTextMessageHasNoVoiceAndTheVoiceIsPartOfWhatMakesMessagesEqual() {
        let id = UUID()
        let created = Date()

        let text = ChatMessage(id: id, body: "", createdAt: created)
        let voice = ChatMessage(id: id, body: "", createdAt: created, voice: ChatVoice(durationMs: 1_000))

        #expect(text.voice == nil)
        #expect(voice.voice == ChatVoice(durationMs: 1_000))
        #expect(text != voice)
        #expect(Set([text, voice]).count == 2)
    }

    // MARK: - The limits and the transcript rule

    @Test func theVoiceLimitsAreTheWorkers() {
        #expect(ChatRules.maxVoiceMilliseconds == 60_000)
        #expect(ChatRules.minVoiceMilliseconds == 1_000)
        #expect(ChatRules.maxVoiceTranscriptCharacters == 3000)
    }

    /// Text with nothing in it but whitespace is a message that is audio only: `""`, which the Worker takes.
    @Test func aBlankTranscriptIsEmpty() {
        for blank in ["", " ", "   \n\t ", "\u{00A0}\u{2003}\n"] {
            #expect(ChatRules.normalizedVoiceTranscript(blank) == "", "\(blank.unicodeScalars.map(\.value))")
        }
    }

    @Test func aPaddedTranscriptIsTrimmedAndKeepsItsInnerLineBreaks() {
        #expect(ChatRules.normalizedVoiceTranscript("  สวัสดี วันนี้\n\nเป็นอย่างไรบ้าง \n") == "สวัสดี วันนี้\n\nเป็นอย่างไรบ้าง")
        #expect(ChatRules.normalizedVoiceTranscript("\nhello") == "hello")
    }

    @Test func threeThousandCodePointsFitAndOneMoreDoesNot() {
        let letters = String(repeating: "x", count: 3000)
        #expect(ChatRules.normalizedVoiceTranscript(letters) == letters)
        #expect(ChatRules.normalizedVoiceTranscript(letters + "x") == nil)

        // Padding is not counted: the limit is on the text that is sent.
        #expect(ChatRules.normalizedVoiceTranscript("  " + letters + " \n") == letters)

        let faces = String(repeating: "😀", count: 3000)
        #expect(ChatRules.normalizedVoiceTranscript(faces) == faces)
        #expect(ChatRules.normalizedVoiceTranscript(faces + "😀") == nil)

        // `ที่` is three code points: 1,000 of them are exactly 3,000.
        let thai = String(repeating: "ที่", count: 1000)
        #expect(ChatRules.normalizedVoiceTranscript(thai) == thai)
        #expect(ChatRules.normalizedVoiceTranscript(thai + "ก") == nil)
    }

    /// Not blank, but nothing a reader can see: refused (`nil`), not turned into an empty transcript.
    @Test func textNobodyCanSeeIsRefusedAndNotTakenForNoText() {
        for invisible in ["\u{200C}\u{200D}", "\u{2060}", "\u{FE0F}", "\u{2800}", "\u{3164}", "\u{FFFC}", "\u{0000}"] {
            #expect(
                ChatRules.normalizedVoiceTranscript(invisible) == nil, "\(invisible.unicodeScalars.map(\.value))")
        }
        // The same characters inside real text are kept.
        #expect(ChatRules.normalizedVoiceTranscript("a\u{200B}b") == "a\u{200B}b")
    }
}

/// A `ChatVoiceRepository` that answers from what it was given and remembers what it was asked.
private final class RecordingVoiceRepository: ChatVoiceRepository, @unchecked Sendable {
    /// With nothing set a send answers the message it was asked to store, as the viewer's own.
    var sendResult: Result<ChatMessage, Error>?
    var downloadResult: Result<Data, Error> = .success(Data())
    private(set) var sends: [(handle: String, draft: ChatVoiceDraft, clientID: UUID)] = []
    private(set) var downloads: [(handle: String, messageID: UUID)] = []

    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        sends.append((handle, draft, clientID))
        if let sendResult {
            return try sendResult.get()
        }
        return ChatMessage(
            body: draft.transcript, fromViewer: true, clientID: clientID,
            voice: ChatVoice(durationMs: draft.recording.durationMs))
    }

    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data {
        downloads.append((handle, messageID))
        return try downloadResult.get()
    }
}
