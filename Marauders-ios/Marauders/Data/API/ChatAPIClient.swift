//
//  ChatAPIClient.swift
//  Marauders
//

import Foundation

/// What the Worker does for chat: the inbox, the unread count, a conversation's messages, sending a message (text or
/// voice), the audio of a voice message and marking a conversation read. Every call needs a session, as chat has no
/// guest: without one nothing is sent.
struct ChatAPIClient: Sendable {
    private let client: HTTPClient
    private let authorization: APIAuthorization?

    nonisolated init(session: URLSession = .shared, authorization: APIAuthorization? = nil) {
        self.init(client: URLSessionHTTPClient(session: session), authorization: authorization)
    }

    nonisolated init(client: HTTPClient, authorization: APIAuthorization? = nil) {
        self.client = client
        self.authorization = authorization
    }

    /// The viewer's conversations, newest first, with the unread count over all of them.
    func fetchInbox() async throws -> ChatInbox {
        let authHeader = try authorizationHeader()
        let requestURL = try APIConfiguration.chatsURL()
        AppLog.info("api.chat", "GET \(requestURL.host ?? "?")/v1/chats")

        let data = try await send(Self.request(url: requestURL, method: "GET", authHeader: authHeader))
        let decoded = try Self.decode(InboxResponse.self, from: data)
        return ChatInbox(items: try decoded.items.map { try $0.conversation() }, unreadCount: decoded.unreadCount)
    }

    /// How many conversations are unread.
    func fetchUnreadCount() async throws -> Int {
        let authHeader = try authorizationHeader()
        let requestURL = try APIConfiguration.chatUnreadURL()
        AppLog.info("api.chat", "GET \(requestURL.host ?? "?")/v1/chats/unread")

        let data = try await send(Self.request(url: requestURL, method: "GET", authHeader: authHeader))
        return try Self.decode(UnreadResponse.self, from: data).unreadCount
    }

    /// One page of the conversation with `handle`, newest first. `before` pages back to older messages, `after` asks for
    /// newer ones; pass at most one.
    func fetchMessages(
        handle: String,
        before: UUID? = nil,
        after: UUID? = nil,
        limit: Int = ChatRules.pageSize
    ) async throws -> ChatMessagePage {
        let authHeader = try authorizationHeader()
        let requestURL = try APIConfiguration.chatMessagesURL(
            handle: handle, limit: limit, before: before, after: after)
        AppLog.info("api.chat", "GET \(requestURL.host ?? "?")/v1/chats/<handle>/messages")

        let data = try await send(Self.request(url: requestURL, method: "GET", authHeader: authHeader))
        let decoded = try Self.decode(MessagesResponse.self, from: data)
        return ChatMessagePage(
            items: try decoded.items.map { try $0.message() },
            hasMore: decoded.nextCursor != nil,
            canSend: decoded.canSend
        )
    }

    /// Sends `body` as the signed-in user, with the base language code the sender's iPhone reports for it when it has
    /// one, and returns the message as the Worker stored it. The Worker answers 201 for a new message and 200 for a
    /// repeat of `clientID`; both carry the stored message.
    func sendMessage(handle: String, body: String, language: String?, clientID: UUID) async throws -> ChatMessage {
        let authHeader = try authorizationHeader()
        let requestURL = try APIConfiguration.chatMessagesURL(handle: handle)
        AppLog.info("api.chat", "POST \(requestURL.host ?? "?")/v1/chats/<handle>/messages")

        var request = Self.request(url: requestURL, method: "POST", authHeader: authHeader)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // A text with no words has no language to report, and the body then has no such key. A voice message sends the
        // language of its transcript the same way when it has one (`sendVoiceMessage`).
        request.httpBody = try JSONEncoder().encode(SendBody(body: body, language: language, clientId: clientID))

        let data = try await send(request)
        return try Self.decode(SendResponse.self, from: data).message.message()
    }

    /// Sends `draft` as a voice message from the signed-in user: the recording, its length and its transcript (`""` when
    /// the message is audio only) as one multipart form. The answers are the text route's: 201 for a new message and 200
    /// for a repeat of `clientID`, both carrying the stored message, which has `voice`. A refusal of the form (400, 413 or
    /// 422) is `invalidVoice`.
    func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        let authHeader = try authorizationHeader()
        let requestURL = try APIConfiguration.chatVoiceURL(handle: handle)
        AppLog.info("api.chat", "POST \(requestURL.host ?? "?")/v1/chats/<handle>/voice")

        var request = Self.request(url: requestURL, method: "POST", authHeader: authHeader)
        // The HTTP client adds the multipart `Content-Type`, with the boundary of the body it writes.
        request.timeoutInterval = 60

        let response = try await client.upload(request, multipart: Self.voiceParts(draft: draft, clientID: clientID))
        let data = try Self.successBody(of: response, refusedAs: .invalidVoice)
        return try Self.decode(SendResponse.self, from: data).message.message()
    }

    /// The audio of the voice message `messageID` of the conversation with `handle`: the bytes of an m4a file.
    func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data {
        let authHeader = try authorizationHeader()
        let requestURL = try APIConfiguration.chatAudioURL(handle: handle, messageID: messageID)
        AppLog.info("api.chat", "GET \(requestURL.host ?? "?")/v1/chats/<handle>/messages/<id>/audio")

        var request = Self.request(url: requestURL, method: "GET", authHeader: authHeader)
        // What comes back is audio, not the JSON the other calls ask for.
        request.setValue("audio/mp4", forHTTPHeaderField: "Accept")

        return try await send(request)
    }

    /// The viewer has seen the conversation with `handle` up to the message `throughMessageID`.
    func markRead(handle: String, throughMessageID: UUID) async throws {
        let authHeader = try authorizationHeader()
        let requestURL = try APIConfiguration.chatReadURL(handle: handle)
        AppLog.info("api.chat", "POST \(requestURL.host ?? "?")/v1/chats/<handle>/read")

        var request = Self.request(url: requestURL, method: "POST", authHeader: authHeader)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(ReadBody(throughMessageId: throughMessageID))

        // The answer says only that it was done, so nothing in it is read.
        _ = try await send(request)
    }

    private func authorizationHeader() throws -> String {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw ChatError.signInRequired
        }
        return authHeader
    }

    /// Sends `request` and gives back the body of a 2xx answer; any other status is the error the person is shown.
    private func send(_ request: URLRequest) async throws -> Data {
        let response = try await client.data(request)
        return try Self.successBody(of: response, refusedAs: .invalidBody)
    }

    /// The body of a 2xx answer; any other status is the error the person is shown. The one table serves every route,
    /// and only what 400, 413 and 422 mean differs: a message the Worker will not take is `invalidBody` for text and
    /// `invalidVoice` for a voice message.
    private static func successBody(of response: HTTPClientResponse, refusedAs refusal: ChatError) throws -> Data {
        switch response.statusCode {
        case 401:
            throw ChatError.signInRequired
        case 404:
            throw ChatError.notFound
        case 403:
            throw ChatError.notMutual
        case 400, 413, 422:
            throw refusal
        case 409:
            throw ChatError.tryAgain
        case 429:
            throw ChatError.rateLimited
        case 200...299:
            return response.data
        default:
            throw ChatError.serverError(response.statusCode)
        }
    }

    /// An answer that is not what the Worker sends, or has a date the app cannot read, is an invalid response.
    private static func decode<Response: Decodable>(_ type: Response.Type, from data: Data) throws -> Response {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            AppLog.error("api.chat", "decode failed: \(error.localizedDescription)")
            throw ChatError.invalidResponse
        }
    }

    private static func request(url: URL, method: String, authHeader: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        return request
    }

    /// The form of a voice message: the fields, then the recording, as `VideoUploadForm` orders its parts. `body` is always
    /// there (`""` for a message that is audio only), and `language` only with text. The recording is named by its URL
    /// and copied into the body when the body is written, never read into memory here; the Worker is told `voice.m4a`
    /// whatever the file is called on this iPhone.
    private static func voiceParts(draft: ChatVoiceDraft, clientID: UUID) -> [HTTPMultipartPart] {
        var parts: [HTTPMultipartPart] = [
            .field(name: "clientId", value: clientID.uuidString),
            .field(name: "durationMs", value: String(draft.recording.durationMs)),
            .field(name: "body", value: draft.transcript),
        ]
        if !draft.transcript.isEmpty, let language = draft.language {
            parts.append(.field(name: "language", value: language))
        }
        parts.append(.fileAt(name: "file", filename: "voice.m4a", mimeType: "audio/mp4", url: draft.recording.fileURL))
        return parts
    }

    private struct SendBody: Encodable {
        let body: String
        /// Left out of the JSON when nil.
        let language: String?
        let clientId: UUID
    }

    private struct ReadBody: Encodable {
        let throughMessageId: UUID
    }

    private struct InboxResponse: Decodable {
        let items: [ConversationPayload]
        let unreadCount: Int
    }

    private struct UnreadResponse: Decodable {
        let unreadCount: Int
    }

    private struct MessagesResponse: Decodable {
        let items: [MessagePayload]
        /// Only whether it is there matters: it means older messages exist.
        let nextCursor: String?
        let canSend: Bool
    }

    private struct SendResponse: Decodable {
        let message: MessagePayload
    }

    private struct ConversationPayload: Decodable {
        let handle: String
        let avatarURL: String?
        let unread: Bool
        let lastMessage: MessagePayload

        func conversation() throws -> ChatConversation {
            ChatConversation(
                handle: handle,
                avatarURL: Self.webAddress(avatarURL),
                lastMessage: try lastMessage.message(),
                isUnread: unread
            )
        }

        /// A picture address the app can load: http or https with a host. Anything else shows the placeholder instead of
        /// failing the inbox.
        private static func webAddress(_ raw: String?) -> URL? {
            guard
                let raw,
                let url = URL(string: raw),
                let scheme = url.scheme?.lowercased(),
                scheme == "http" || scheme == "https",
                url.host?.isEmpty == false
            else {
                return nil
            }
            return url
        }
    }

    private struct MessagePayload: Decodable {
        let id: UUID
        let body: String
        let language: String?
        let createdAt: String
        let fromViewer: Bool
        /// Only on the viewer's own messages, and not on the inbox's last message.
        let clientId: UUID?
        /// Only on a voice message: its length. A text message has no such key.
        let voice: VoicePayload?

        struct VoicePayload: Decodable {
            let durationMs: Int
        }

        func message() throws -> ChatMessage {
            guard let date = WorkerDateParser.date(from: createdAt) else {
                throw ChatError.invalidResponse
            }
            return ChatMessage(
                id: id,
                body: body,
                language: language,
                createdAt: date,
                fromViewer: fromViewer,
                clientID: clientId,
                voice: voice.map { ChatVoice(durationMs: $0.durationMs) }
            )
        }
    }
}
