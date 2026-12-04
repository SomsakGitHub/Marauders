//
//  ChatVoiceAPITests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

/// The voice half of the chat client: the form it sends, what the Worker's statuses mean on each of the two routes, and
/// the `voice` of a message in any answer. The transport is a `RecordingTransport`, which keeps the parts of an upload
/// as they were handed to it.
@MainActor
struct ChatVoiceAPITests {
    private static let authorization = VoiceTestAuthorization()
    private static let clientID = UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!
    private static let messageID = UUID(uuidString: "66666666-7777-4888-9999-000000000000")!
    /// Named like nothing the form sends, so a part that took its name from the file would show.
    private static let recording = ChatVoiceRecording(
        fileURL: URL(fileURLWithPath: "/chat-voice/take-1.m4a"), durationMs: 12_000)
    /// What a recording of an iPhone starts with: the `ftyp` box of an MP4 container.
    private static let audio = Data([0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20])

    private static let sentVoicePayload = """
        {
          "message": {
            "id": "66666666-7777-4888-9999-000000000000",
            "body": "สวัสดี วันนี้เป็นอย่างไรบ้าง",
            "language": "th",
            "createdAt": "2026-12-01T12:34:56.789Z",
            "fromViewer": true,
            "clientId": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
            "voice": { "durationMs": 12000 }
          }
        }
        """

    /// A voice message with no text, then a text message: the second has no `voice` key at all.
    private static let mixedPagePayload = """
        {
          "items": [
            {
              "id": "66666666-7777-4888-9999-000000000000",
              "body": "",
              "language": null,
              "createdAt": "2026-12-01T12:34:56.789Z",
              "fromViewer": false,
              "voice": { "durationMs": 5000 }
            },
            {
              "id": "11111111-2222-4333-8444-555555555555",
              "body": "สวัสดีครับ",
              "language": "th",
              "createdAt": "2026-12-01T12:00:00.000Z",
              "fromViewer": false
            }
          ],
          "nextCursor": null,
          "canSend": true
        }
        """

    private static let voiceInboxPayload = """
        {
          "items": [
            {
              "handle": "@friend",
              "avatarURL": null,
              "unread": true,
              "lastMessage": {
                "id": "66666666-7777-4888-9999-000000000000",
                "body": "",
                "language": null,
                "createdAt": "2026-12-01T12:34:56.789Z",
                "fromViewer": false,
                "voice": { "durationMs": 59600 }
              }
            }
          ],
          "unreadCount": 1
        }
        """

    private static func draft(transcript: String = "สวัสดี", language: String? = "th") -> ChatVoiceDraft {
        ChatVoiceDraft(recording: recording, transcript: transcript, language: language)
    }

    private static func reply(_ status: Int, _ body: String = "") -> Result<HTTPClientResponse, any Error> {
        .success(HTTPClientResponse(data: Data(body.utf8), statusCode: status))
    }

    private static func client(on transport: RecordingTransport) -> ChatAPIClient {
        ChatAPIClient(client: transport, authorization: authorization)
    }

    // MARK: - The form

    @Test func theFormHasTheFieldsThenTheRecordingNamedByItsURL() async throws {
        let transport = RecordingTransport([Self.reply(201, Self.sentVoicePayload)])

        _ = try await Self.client(on: transport)
            .sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)

        // Whatever the recording is called on disk, the Worker is told `voice.m4a`; the file is named by its URL, never
        // read into a part, and comes last (as the clip of an upload does).
        #expect(
            transport.uploadedParts == [
                [
                    .field(name: "clientId", value: Self.clientID.uuidString),
                    .field(name: "durationMs", value: "12000"),
                    .field(name: "body", value: "สวัสดี"),
                    .field(name: "language", value: "th"),
                    .fileAt(name: "file", filename: "voice.m4a", mimeType: "audio/mp4", url: Self.recording.fileURL),
                ]
            ])
    }

    @Test func aMessageWithNoTextSendsAnEmptyBodyAndNoLanguage() async throws {
        let transport = RecordingTransport([Self.reply(201, Self.sentVoicePayload)])

        // A language with no text to say it of is not sent.
        _ = try await Self.client(on: transport)
            .sendVoiceMessage(
                handle: "@alice", draft: Self.draft(transcript: "", language: "th"), clientID: Self.clientID)

        #expect(
            transport.uploadedParts == [
                [
                    .field(name: "clientId", value: Self.clientID.uuidString),
                    .field(name: "durationMs", value: "12000"),
                    .field(name: "body", value: ""),
                    .fileAt(name: "file", filename: "voice.m4a", mimeType: "audio/mp4", url: Self.recording.fileURL),
                ]
            ])
    }

    @Test func textWithNoLanguageSendsNoLanguageEither() async throws {
        let transport = RecordingTransport([Self.reply(201, Self.sentVoicePayload)])

        _ = try await Self.client(on: transport)
            .sendVoiceMessage(
                handle: "@alice", draft: Self.draft(transcript: "สวัสดี", language: nil), clientID: Self.clientID)

        #expect(
            transport.uploadedParts == [
                [
                    .field(name: "clientId", value: Self.clientID.uuidString),
                    .field(name: "durationMs", value: "12000"),
                    .field(name: "body", value: "สวัสดี"),
                    .fileAt(name: "file", filename: "voice.m4a", mimeType: "audio/mp4", url: Self.recording.fileURL),
                ]
            ])
    }

    @Test func theRequestIsAPostToTheVoiceRouteWithTheSession() async throws {
        let transport = RecordingTransport([Self.reply(201, Self.sentVoicePayload)])

        _ = try await Self.client(on: transport)
            .sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)

        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path().hasSuffix("/v1/chats/@alice/voice") == true)
        #expect(request.url?.query == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        // The HTTP client adds the multipart type with the boundary of the body it writes.
        #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
        #expect(request.timeoutInterval == 60)
    }

    /// 201 is a new message and 200 a repeat of the client id; the app reads them the same, and the message has `voice`.
    @Test(arguments: [201, 200])
    func theStoredVoiceMessageIsDecodedWhetherItIsNewOrARepeat(status: Int) async throws {
        let transport = RecordingTransport([Self.reply(status, Self.sentVoicePayload)])

        let message = try await Self.client(on: transport)
            .sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)

        #expect(message.id == Self.messageID)
        #expect(message.body == "สวัสดี วันนี้เป็นอย่างไรบ้าง")
        #expect(message.language == "th")
        #expect(message.fromViewer == true)
        #expect(message.clientID == Self.clientID)
        #expect(message.voice == ChatVoice(durationMs: 12_000))
    }

    // MARK: - What the Worker answers to a voice message

    @Test(arguments: [
        (400, ChatError.invalidVoice),
        (413, ChatError.invalidVoice),
        (422, ChatError.invalidVoice),
        (401, ChatError.signInRequired),
        (403, ChatError.notMutual),
        (404, ChatError.notFound),
        (409, ChatError.tryAgain),
        (429, ChatError.rateLimited),
        (405, ChatError.serverError(405)),
        (500, ChatError.serverError(500)),
        (503, ChatError.serverError(503)),
    ])
    func theVoiceRouteMapsEveryStatus(statusCode: Int, expected: ChatError) async {
        let transport = RecordingTransport([Self.reply(statusCode)])

        await #expect(throws: expected) {
            _ = try await Self.client(on: transport)
                .sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
        }

        #expect(transport.requests.count == 1)
    }

    @Test(arguments: ["", "not json", "null", "{}", #"{"message":{}}"#])
    func anAnswerThatIsNotAMessageIsInvalid(body: String) async {
        let transport = RecordingTransport([Self.reply(201, body)])

        await #expect(throws: ChatError.invalidResponse) {
            _ = try await Self.client(on: transport)
                .sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
        }
    }

    /// An upload that did not get an answer is no refusal: the error of the transport reaches the caller as it is, so
    /// the message can be sent again.
    @Test func aFailureOfTheTransportIsPassedOnAsItIs() async {
        let timedOut = RecordingTransport([.failure(URLError(.timedOut))])
        await #expect(throws: URLError.self) {
            _ = try await Self.client(on: timedOut)
                .sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
        }
        #expect(timedOut.requests.count == 1)

        let unavailable = RecordingTransport([.failure(SessionRefreshUnavailableError())])
        await #expect(throws: SessionRefreshUnavailableError.self) {
            _ = try await Self.client(on: unavailable)
                .sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
        }
        #expect(unavailable.requests.count == 1)
    }

    // MARK: - The audio of a voice message

    @Test func theAudioIsAGetOfTheMessageOfTheConversationAndAnswersItsBytes() async throws {
        let transport = RecordingTransport([.success(HTTPClientResponse(data: Self.audio, statusCode: 200))])

        let data = try await Self.client(on: transport)
            .downloadVoiceAudio(handle: "@alice", messageID: Self.messageID)

        #expect(data == Self.audio)
        #expect(transport.requests.count == 1)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "GET")
        #expect(
            request.url?.path().hasSuffix("/v1/chats/@alice/messages/\(Self.messageID.uuidString)/audio") == true)
        #expect(request.url?.query == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        // What comes back is audio, not the JSON every other call asks for.
        #expect(request.value(forHTTPHeaderField: "Accept") == "audio/mp4")
        #expect(request.timeoutInterval == 15)
        #expect(transport.uploadedParts.isEmpty)
    }

    @Test(arguments: [
        (401, ChatError.signInRequired),
        (404, ChatError.notFound),
        (429, ChatError.rateLimited),
        (500, ChatError.serverError(500)),
        (503, ChatError.serverError(503)),
    ])
    func theAudioRouteMapsTheStatusesThatCanHappenToIt(statusCode: Int, expected: ChatError) async {
        let transport = RecordingTransport([Self.reply(statusCode)])

        await #expect(throws: expected) {
            _ = try await Self.client(on: transport).downloadVoiceAudio(handle: "@alice", messageID: Self.messageID)
        }
    }

    @Test func aFailedDownloadOfTheTransportIsPassedOnAsItIs() async {
        let transport = RecordingTransport([.failure(URLError(.notConnectedToInternet))])

        await #expect(throws: URLError.self) {
            _ = try await Self.client(on: transport).downloadVoiceAudio(handle: "@alice", messageID: Self.messageID)
        }
    }

    // MARK: - The voice of a message in any answer

    @Test func aPageDecodesTheVoiceOfOneMessageAndNothingForTheTextMessage() async throws {
        let transport = RecordingTransport([Self.reply(200, Self.mixedPagePayload)])

        let page = try await Self.client(on: transport).fetchMessages(handle: "@alice")

        #expect(page.items.map(\.voice) == [ChatVoice(durationMs: 5_000), nil])
        // The voice message with no text keeps its empty body: it is not a message with nothing in it.
        #expect(page.items.map(\.body) == ["", "สวัสดีครับ"])
    }

    @Test func theInboxCarriesTheVoiceOfALastMessageToo() async throws {
        let transport = RecordingTransport([Self.reply(200, Self.voiceInboxPayload)])

        let inbox = try await Self.client(on: transport).fetchInbox()

        #expect(inbox.items.first?.lastMessage.voice == ChatVoice(durationMs: 59_600))
    }

    /// `voice` is there or it is not; one that is not a length is an answer the app cannot read, not a text message.
    @Test(arguments: ["{}", #"{"durationMs":"long"}"#, #"{"durationMs":1.5}"#, #""text""#, "[]"])
    func aVoiceThatIsNotALengthIsInvalidWhereverItComes(voice: String) async {
        let message = """
            {"id":"11111111-2222-4333-8444-555555555555","body":"","language":null,\
            "createdAt":"2026-12-01T12:00:00.000Z","fromViewer":false,"voice":\(voice)}
            """
        let answers: [(call: String, body: String)] = [
            ("fetchMessages", #"{"items":[\#(message)],"nextCursor":null,"canSend":true}"#),
            ("fetchInbox", #"{"items":[{"handle":"@a","unread":false,"lastMessage":\#(message)}],"unreadCount":0}"#),
            ("sendVoiceMessage", #"{"message":\#(message)}"#),
        ]

        for answer in answers {
            let transport = RecordingTransport([Self.reply(200, answer.body)])
            let client = Self.client(on: transport)

            await #expect(throws: ChatError.invalidResponse, "\(answer.call)") {
                switch answer.call {
                case "fetchMessages":
                    _ = try await client.fetchMessages(handle: "@alice")
                case "fetchInbox":
                    _ = try await client.fetchInbox()
                default:
                    _ = try await client.sendVoiceMessage(
                        handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
                }
            }
        }
    }

    // MARK: - No session

    @Test func withoutASessionNothingIsSentAndBothCallsNeedASignIn() async {
        let authorizations: [APIAuthorization?] = [nil, NoAPIAuthorization()]
        for authorization in authorizations {
            let transport = RecordingTransport([])
            let client = ChatAPIClient(client: transport, authorization: authorization)

            await #expect(throws: ChatError.signInRequired) {
                _ = try await client.sendVoiceMessage(handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
            }
            await #expect(throws: ChatError.signInRequired) {
                _ = try await client.downloadVoiceAudio(handle: "@alice", messageID: Self.messageID)
            }

            #expect(transport.requests.isEmpty)
        }
    }

    // MARK: - The repository

    @Test func theRepositoryPassesBothCallsToTheClient() async throws {
        let transport = RecordingTransport([
            Self.reply(201, Self.sentVoicePayload),
            .success(HTTPClientResponse(data: Self.audio, statusCode: 200)),
        ])
        let repository: any ChatVoiceRepository = DefaultChatRepository(apiClient: Self.client(on: transport))

        let sent = try await repository.sendVoiceMessage(
            handle: "@alice", draft: Self.draft(), clientID: Self.clientID)
        let data = try await repository.downloadVoiceAudio(handle: "@alice", messageID: Self.messageID)

        #expect(sent.voice == ChatVoice(durationMs: 12_000))
        #expect(data == Self.audio)
        #expect(transport.requests.map { $0.httpMethod } == ["POST", "GET"])
        #expect(transport.requests.first?.url?.path().hasSuffix("/v1/chats/@alice/voice") == true)
        #expect(transport.requests.last?.url?.path().hasSuffix("/audio") == true)
        #expect(transport.uploadedParts.count == 1)
    }

    // MARK: - URLs

    @Test func theUrlsHaveTheWorkersPaths() throws {
        #expect(try APIConfiguration.chatVoiceURL(handle: "@alice").path().hasSuffix("/v1/chats/@alice/voice"))
        #expect(
            try APIConfiguration.chatAudioURL(handle: "@alice", messageID: Self.messageID).path()
                .hasSuffix("/v1/chats/@alice/messages/\(Self.messageID.uuidString)/audio"))
    }

    @Test func theUrlsHaveNoQuery() throws {
        #expect(try APIConfiguration.chatVoiceURL(handle: "@alice").query == nil)
        #expect(try APIConfiguration.chatAudioURL(handle: "@alice", messageID: Self.messageID).query == nil)
    }

    /// As for a read and a follow: a handle is one path segment, and what a path does not allow is percent-encoded, so no
    /// handle can start a query.
    @Test func aHandleIsPercentEncodedInThePath() throws {
        let voice = try APIConfiguration.chatVoiceURL(handle: "@a b?c")
        #expect(voice.absoluteString.hasSuffix("/v1/chats/@a%20b%3Fc/voice"))
        #expect(voice.query == nil)

        let audio = try APIConfiguration.chatAudioURL(handle: "@a b?c", messageID: Self.messageID)
        #expect(audio.absoluteString.hasSuffix("/v1/chats/@a%20b%3Fc/messages/\(Self.messageID.uuidString)/audio"))
        #expect(audio.query == nil)
    }
}

private struct VoiceTestAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { "Bearer test-token" }
}
