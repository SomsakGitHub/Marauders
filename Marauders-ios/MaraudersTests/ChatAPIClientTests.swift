//
//  ChatAPIClientTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@Suite(.serialized)
@MainActor
struct ChatAPIClientTests {
    private static let authorization = ChatTestAuthorization()
    private static let friendMessageID = UUID(uuidString: "11111111-2222-4333-8444-555555555555")!
    private static let ownMessageID = UUID(uuidString: "66666666-7777-4888-9999-000000000000")!
    private static let clientID = UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!
    private static let cursor = UUID(uuidString: "99999999-8888-4777-8666-555555555555")!

    private static let inboxPayload = """
        {
          "items": [
            {
              "handle": "@friend",
              "avatarURL": "https://example.com/friend.jpg",
              "unread": true,
              "lastMessage": {
                "id": "11111111-2222-4333-8444-555555555555",
                "body": "ดีใจที่ได้คุยกัน",
                "language": null,
                "createdAt": "2026-12-01T12:34:56.789Z",
                "fromViewer": false
              }
            },
            {
              "handle": "@olena",
              "avatarURL": null,
              "unread": false,
              "lastMessage": {
                "id": "66666666-7777-4888-9999-000000000000",
                "body": "Hi! I'm good, thanks.",
                "language": "en",
                "createdAt": "2026-12-01T12:00:00.000Z",
                "fromViewer": true
              }
            }
          ],
          "unreadCount": 1
        }
        """

    private static let pagePayload = """
        {
          "items": [
            {
              "id": "66666666-7777-4888-9999-000000000000",
              "body": "Hi! I'm good, thanks.",
              "language": null,
              "createdAt": "2026-12-01T12:34:56.789Z",
              "fromViewer": true,
              "clientId": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
            },
            {
              "id": "11111111-2222-4333-8444-555555555555",
              "body": "สวัสดีครับ",
              "language": "th",
              "createdAt": "2026-12-01T12:00:00.000Z",
              "fromViewer": false
            }
          ],
          "nextCursor": "11111111-2222-4333-8444-555555555555",
          "canSend": true
        }
        """

    private static let sentPayload = """
        {
          "message": {
            "id": "66666666-7777-4888-9999-000000000000",
            "body": "Hello",
            "language": null,
            "createdAt": "2026-12-01T12:34:56.789Z",
            "fromViewer": true,
            "clientId": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"
          }
        }
        """

    /// The fields of one message as the Worker writes them, each as the JSON of its value.
    private static let messageFields: [String: String] = [
        "id": #""11111111-2222-4333-8444-555555555555""#,
        "body": #""x""#,
        "language": "null",
        "createdAt": #""2026-12-01T12:00:00.000Z""#,
        "fromViewer": "false",
    ]

    /// One message, without the fields named in `omitted` and with the JSON in `changes` in place of a field's own.
    private static func messageJSON(omitted: Set<String> = [], changes: [String: String] = [:]) -> String {
        let fields = messageFields.merging(changes) { _, new in new }
        let kept = fields.filter { !omitted.contains($0.key) }.sorted { $0.key < $1.key }
        return "{" + kept.map { #""\#($0.key)":\#($0.value)"# }.joined(separator: ",") + "}"
    }

    private static func pageJSON(_ message: String, canSend: String = "true") -> String {
        #"{"items":[\#(message)],"nextCursor":null,"canSend":\#(canSend)}"#
    }

    private static func date(hour: Int, minute: Int, second: Int, millisecond: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(
            from: DateComponents(
                year: 2026, month: 12, day: 1, hour: hour, minute: minute, second: second,
                nanosecond: millisecond * 1_000_000
            ))!
    }

    private static func isSameInstant(_ lhs: Date, _ rhs: Date) -> Bool {
        abs(lhs.timeIntervalSince(rhs)) < 0.001
    }

    private static func session(
        status: Int = 200,
        body: String = "",
        capture: ((URLRequest) -> Void)? = nil
    ) -> URLSession {
        StubURLSessionFactory.make { request in
            capture?(request)
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: status), Data(body.utf8))
        }
    }

    /// The query of a captured request as the Worker reads it: name to value.
    private static func query(of request: URLRequest?) -> [String: String?] {
        guard let url = request?.url, let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        else {
            return [:]
        }
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value) })
    }

    private typealias Call = (name: String, run: @MainActor (ChatAPIClient) async throws -> Void)

    /// The three reads and the send: the calls that answer with a body the client decodes.
    private static var decodingCalls: [Call] {
        [
            ("fetchInbox", { _ = try await $0.fetchInbox() }),
            ("fetchUnreadCount", { _ = try await $0.fetchUnreadCount() }),
            ("fetchMessages", { _ = try await $0.fetchMessages(handle: "@alice") }),
            (
                "sendMessage",
                {
                    _ = try await $0.sendMessage(
                        handle: "@alice", body: "Hello", language: nil, clientID: Self.clientID)
                }
            ),
        ]
    }

    /// Every call of the client, each as a closure that makes it.
    private static var calls: [Call] {
        var all = decodingCalls
        all.append(("markRead", { try await $0.markRead(handle: "@alice", throughMessageID: Self.ownMessageID) }))
        return all
    }

    // MARK: - The inbox and the unread count

    @Test func theInboxDecodesItsConversationsAndTheUnreadCount() async throws {
        var captured: URLRequest?
        let session = Self.session(body: Self.inboxPayload) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        let inbox = try await ChatAPIClient(session: session, authorization: Self.authorization).fetchInbox()

        #expect(captured?.httpMethod == "GET")
        #expect(captured?.url?.path().hasSuffix("/v1/chats") == true)
        #expect(captured?.url?.query == nil)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(captured?.timeoutInterval == 15)

        #expect(inbox.unreadCount == 1)
        #expect(inbox.items.map(\.handle) == ["@friend", "@olena"])
        #expect(inbox.items.map(\.isUnread) == [true, false])
        #expect(inbox.items.map(\.avatarURL) == [URL(string: "https://example.com/friend.jpg"), nil])

        let friend = try #require(inbox.items.first).lastMessage
        #expect(friend.id == Self.friendMessageID)
        #expect(friend.body == "ดีใจที่ได้คุยกัน")
        #expect(friend.language == nil)
        #expect(friend.fromViewer == false)
        #expect(friend.clientID == nil)
        #expect(Self.isSameInstant(friend.createdAt, Self.date(hour: 12, minute: 34, second: 56, millisecond: 789)))

        // The inbox never carries a client id, not even on the viewer's own last message.
        let olena = try #require(inbox.items.last).lastMessage
        #expect(olena.id == Self.ownMessageID)
        #expect(olena.language == "en")
        #expect(olena.fromViewer == true)
        #expect(olena.clientID == nil)
        #expect(Self.isSameInstant(olena.createdAt, Self.date(hour: 12, minute: 0, second: 0)))
    }

    @Test func anEmptyInboxDecodes() async throws {
        let session = Self.session(body: #"{"items":[],"unreadCount":0}"#)
        defer { StubURLSessionFactory.reset(session) }

        let inbox = try await ChatAPIClient(session: session, authorization: Self.authorization).fetchInbox()

        #expect(inbox == ChatInbox(items: [], unreadCount: 0))
    }

    @Test(
        arguments: [
            ("null", nil),
            (#""""#, nil),
            (#""not a url""#, nil),
            (#""/relative.jpg""#, nil),
            (#""ftp://example.com/a.jpg""#, nil),
            (#""https://example.com/a.jpg""#, "https://example.com/a.jpg"),
        ] as [(String, String?)])
    func anAvatarThatIsMissingOrNotAnAddressShowsThePlaceholder(avatar: String, expected: String?) async throws {
        let message = Self.messageJSON()
        let body = """
            {"items": [
              {"handle": "@bob", "avatarURL": \(avatar), "unread": false, "lastMessage": \(message)},
              {"handle": "@carol", "avatarURL": "https://example.com/c.jpg", "unread": true, "lastMessage": \(message)}
            ], "unreadCount": 1}
            """
        let session = Self.session(body: body)
        defer { StubURLSessionFactory.reset(session) }

        let inbox = try await ChatAPIClient(session: session, authorization: Self.authorization).fetchInbox()

        // One bad address costs that row its picture, never the inbox.
        #expect(inbox.items.map(\.handle) == ["@bob", "@carol"])
        #expect(inbox.items.first?.avatarURL == expected.flatMap { URL(string: $0) })
        #expect(inbox.items.last?.avatarURL == URL(string: "https://example.com/c.jpg"))
    }

    @Test func theUnreadCountDecodes() async throws {
        var captured: URLRequest?
        let session = Self.session(body: #"{"unreadCount":3}"#) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        let count = try await ChatAPIClient(session: session, authorization: Self.authorization).fetchUnreadCount()

        #expect(count == 3)
        #expect(captured?.httpMethod == "GET")
        #expect(captured?.url?.path().hasSuffix("/v1/chats/unread") == true)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(captured?.timeoutInterval == 15)
    }

    // MARK: - A conversation's messages

    @Test func aPageDecodesItsMessagesNewestFirstWithTheClientIDOfTheViewersOwn() async throws {
        let session = Self.session(body: Self.pagePayload)
        defer { StubURLSessionFactory.reset(session) }

        let page = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .fetchMessages(handle: "@alice")

        // `hasMore` is whether the Worker handed back a cursor.
        #expect(page.hasMore == true)
        #expect(page.canSend == true)
        #expect(page.items.map(\.id) == [Self.ownMessageID, Self.friendMessageID])
        #expect(page.items.map(\.body) == ["Hi! I'm good, thanks.", "สวัสดีครับ"])
        #expect(page.items.map(\.language) == [nil, "th"])
        #expect(page.items.map(\.fromViewer) == [true, false])
        #expect(page.items.map(\.clientID) == [Self.clientID, nil])
        let newest = try #require(page.items.first)
        let oldest = try #require(page.items.last)
        #expect(Self.isSameInstant(newest.createdAt, Self.date(hour: 12, minute: 34, second: 56, millisecond: 789)))
        #expect(Self.isSameInstant(oldest.createdAt, Self.date(hour: 12, minute: 0, second: 0)))
    }

    @Test func theLastPageHasNoMoreAndTheComposerCanBeOff() async throws {
        let session = Self.session(body: #"{"items":[],"nextCursor":null,"canSend":false}"#)
        defer { StubURLSessionFactory.reset(session) }

        let page = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .fetchMessages(handle: "@alice")

        #expect(page == ChatMessagePage(items: [], hasMore: false, canSend: false))
    }

    @Test func theMessagesRequestIsAGetWithTheLimitTheCursorAndTheSession() async throws {
        var captured: URLRequest?
        let session = Self.session(body: Self.pagePayload) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        _ = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .fetchMessages(handle: "@alice", before: Self.cursor, limit: 30)

        #expect(captured?.httpMethod == "GET")
        #expect(captured?.url?.path().hasSuffix("/v1/chats/@alice/messages") == true)
        #expect(captured?.url?.query == "limit=30&before=\(Self.cursor.uuidString)")
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(captured?.timeoutInterval == 15)
    }

    @Test func theNewerFormOfTheRequestAsksAfterTheCursor() async throws {
        var captured: URLRequest?
        let session = Self.session(body: Self.pagePayload) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        _ = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .fetchMessages(handle: "@alice", after: Self.cursor, limit: 30)

        #expect(captured?.url?.query == "limit=30&after=\(Self.cursor.uuidString)")
    }

    /// The repository hands the client two cursors of the same type by hand: each must reach its own query item.
    @Test func theRepositoryForwardsEachCursorToItsOwnQueryItem() async throws {
        var captured: URLRequest?
        let session = Self.session(body: Self.pagePayload) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }
        let repository = DefaultChatRepository(
            apiClient: ChatAPIClient(session: session, authorization: Self.authorization))

        _ = try await repository.fetchMessages(handle: "@alice", before: Self.cursor, after: nil, limit: 30)
        #expect(Self.query(of: captured) == ["limit": "30", "before": Self.cursor.uuidString])

        _ = try await repository.fetchMessages(handle: "@alice", before: nil, after: Self.cursor, limit: 30)
        #expect(Self.query(of: captured) == ["limit": "30", "after": Self.cursor.uuidString])
    }

    @Test func theFirstPageHasNoCursorInTheQuery() async throws {
        var captured: URLRequest?
        let session = Self.session(body: Self.pagePayload) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        _ = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .fetchMessages(handle: "@alice")

        #expect(Self.query(of: captured) == ["limit": "30"])
    }

    @Test(arguments: [(0, "1"), (1, "1"), (50, "50"), (500, "50")])
    func theLimitStaysBetweenOneAndFifty(asked: Int, sent: String) async throws {
        var captured: URLRequest?
        let session = Self.session(body: Self.pagePayload) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        _ = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .fetchMessages(handle: "@alice", limit: asked)

        #expect(Self.query(of: captured)["limit"] == sent)
    }

    @Test func aDateWithoutFractionalSecondsIsAccepted() async throws {
        let message = Self.messageJSON(changes: ["createdAt": #""2026-12-01T12:34:56Z""#])
        let session = Self.session(body: Self.pageJSON(message))
        defer { StubURLSessionFactory.reset(session) }

        let page = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .fetchMessages(handle: "@alice")

        #expect(page.items.first?.createdAt == Self.date(hour: 12, minute: 34, second: 56))
    }

    // MARK: - Sending

    @Test func sendPostsTheBodyAndTheClientIDAndDecodesTheStoredMessage() async throws {
        var captured: URLRequest?
        var capturedBody: Data?
        let session = Self.session(status: 201, body: Self.sentPayload) { request in
            captured = request
            capturedBody = request.readBody()
        }
        defer { StubURLSessionFactory.reset(session) }
        let text = "สวัสดี 😀\n\"ok\""

        let message = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .sendMessage(handle: "@alice", body: text, language: nil, clientID: Self.clientID)

        #expect(captured?.httpMethod == "POST")
        #expect(captured?.url?.path().hasSuffix("/v1/chats/@alice/messages") == true)
        #expect(captured?.url?.query == nil)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(captured?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(captured?.timeoutInterval == 15)

        // With no language to report the key is not there at all.
        let sent = try JSONSerialization.jsonObject(with: try #require(capturedBody)) as? [String: Any]
        #expect(sent?["body"] as? String == text)
        #expect(sent?["clientId"] as? String == Self.clientID.uuidString)
        #expect(sent?.keys.sorted() == ["body", "clientId"])

        #expect(message.id == Self.ownMessageID)
        #expect(message.body == "Hello")
        #expect(message.language == nil)
        #expect(message.fromViewer == true)
        #expect(message.clientID == Self.clientID)
        #expect(Self.isSameInstant(message.createdAt, Self.date(hour: 12, minute: 34, second: 56, millisecond: 789)))
    }

    /// The Worker keeps the language beside the text, and the reader's iPhone starts its translation from it.
    @Test func sendPostsTheLanguageTheSendersIPhoneReports() async throws {
        var capturedBody: Data?
        let session = Self.session(status: 201, body: Self.sentPayload) { request in
            capturedBody = request.readBody()
        }
        defer { StubURLSessionFactory.reset(session) }

        _ = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .sendMessage(handle: "@alice", body: "Hi", language: "en", clientID: Self.clientID)

        let sent = try JSONSerialization.jsonObject(with: try #require(capturedBody)) as? [String: Any]
        #expect(sent?["body"] as? String == "Hi")
        #expect(sent?["language"] as? String == "en")
        #expect(sent?["clientId"] as? String == Self.clientID.uuidString)
        #expect(sent?.keys.sorted() == ["body", "clientId", "language"])
    }

    /// A repeat of a client id answers the stored message with 200 instead of 201, and the app reads it the same.
    @Test func aReplayOfASendAnswersTheStoredMessageToo() async throws {
        let session = Self.session(status: 200, body: Self.sentPayload)
        defer { StubURLSessionFactory.reset(session) }

        let message = try await ChatAPIClient(session: session, authorization: Self.authorization)
            .sendMessage(handle: "@alice", body: "Hello", language: nil, clientID: Self.clientID)

        #expect(message.id == Self.ownMessageID)
        #expect(message.clientID == Self.clientID)
    }

    // MARK: - Marking read

    @Test func readPostsTheMessageTheViewerHasSeenThrough() async throws {
        var captured: URLRequest?
        var capturedBody: Data?
        let session = Self.session(body: #"{"status":"read"}"#) { request in
            captured = request
            capturedBody = request.readBody()
        }
        defer { StubURLSessionFactory.reset(session) }

        try await ChatAPIClient(session: session, authorization: Self.authorization)
            .markRead(handle: "@alice", throughMessageID: Self.ownMessageID)

        #expect(captured?.httpMethod == "POST")
        #expect(captured?.url?.path().hasSuffix("/v1/chats/@alice/read") == true)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(captured?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(captured?.timeoutInterval == 15)

        let sent = try JSONSerialization.jsonObject(with: try #require(capturedBody)) as? [String: Any]
        #expect(sent?["throughMessageId"] as? String == Self.ownMessageID.uuidString)
        #expect(sent?.keys.sorted() == ["throughMessageId"])
    }

    /// The answer says nothing the app reads, so a 2xx with any body is a read that was taken.
    @Test func markReadDoesNotNeedAnAnswerBody() async throws {
        let session = Self.session(status: 200, body: "")
        defer { StubURLSessionFactory.reset(session) }

        try await ChatAPIClient(session: session, authorization: Self.authorization)
            .markRead(handle: "@alice", throughMessageID: Self.ownMessageID)
    }

    // MARK: - No session

    @Test func withoutASessionNothingIsSentAndEveryCallNeedsASignIn() async {
        let authorizations: [APIAuthorization?] = [nil, NoAPIAuthorization()]
        for authorization in authorizations {
            var requestCount = 0
            let session = Self.session { _ in requestCount += 1 }
            defer { StubURLSessionFactory.reset(session) }
            let client = ChatAPIClient(session: session, authorization: authorization)

            for call in Self.calls {
                await #expect(throws: ChatError.signInRequired, "\(call.name)") {
                    try await call.run(client)
                }
            }

            #expect(requestCount == 0)
        }
    }

    /// Chat has no guest to read as: a session that cannot be used right now is the service being unavailable, which
    /// the person is told as it is, and the call is made once.
    @Test func anUnavailableSessionSurfacesTheServiceErrorOfEveryCall() async {
        for call in Self.calls {
            let transport = RecordingTransport([.failure(SessionRefreshUnavailableError())])
            let client = ChatAPIClient(client: transport, authorization: Self.authorization)

            await #expect(throws: SessionRefreshUnavailableError.self, "\(call.name)") {
                try await call.run(client)
            }

            #expect(transport.requests.count == 1, "\(call.name)")
        }
    }

    // MARK: - What the Worker answers

    @Test(arguments: [
        (401, ChatError.signInRequired),
        (404, ChatError.notFound),
        (403, ChatError.notMutual),
        (400, ChatError.invalidBody),
        (413, ChatError.invalidBody),
        (422, ChatError.invalidBody),
        (409, ChatError.tryAgain),
        (429, ChatError.rateLimited),
        (405, ChatError.serverError(405)),
        (500, ChatError.serverError(500)),
        (503, ChatError.serverError(503)),
    ])
    func everyCallMapsEveryStatus(statusCode: Int, expected: ChatError) async {
        let session = Self.session(status: statusCode)
        defer { StubURLSessionFactory.reset(session) }
        let client = ChatAPIClient(session: session, authorization: Self.authorization)

        for call in Self.calls {
            await #expect(throws: expected, "\(call.name)") {
                try await call.run(client)
            }
        }
    }

    @Test(arguments: [
        "",
        "not json",
        "null",
        "[]",
        "{}",
        #"{"items":"nope"}"#,
        #"{"unreadCount":"many"}"#,
        #"{"message":{}}"#,
    ])
    func anAnswerThatIsNotWhatTheWorkerSendsIsInvalid(body: String) async {
        let session = Self.session(status: 200, body: body)
        defer { StubURLSessionFactory.reset(session) }
        let client = ChatAPIClient(session: session, authorization: Self.authorization)

        for call in Self.decodingCalls {
            await #expect(throws: ChatError.invalidResponse, "\(call.name)") {
                try await call.run(client)
            }
        }
    }

    /// A field left out (`nil`), or given a value of the wrong kind or an unreadable one.
    @Test(
        arguments: [
            ("id", nil),
            ("body", nil),
            ("createdAt", nil),
            ("fromViewer", nil),
            ("createdAt", #""yesterday""#),
            ("fromViewer", #""yes""#),
            ("clientId", #""nope""#),
        ] as [(String, String?)])
    func aMessageThatIsNotOneIsInvalidWhereverItComes(field: String, json: String?) async throws {
        let message =
            json.map { Self.messageJSON(changes: [field: $0]) } ?? Self.messageJSON(omitted: [field])
        let answers: [(call: String, body: String)] = [
            ("fetchMessages", Self.pageJSON(message)),
            ("fetchInbox", #"{"items":[{"handle":"@a","unread":false,"lastMessage":\#(message)}],"unreadCount":0}"#),
            ("sendMessage", #"{"message":\#(message)}"#),
        ]

        for answer in answers {
            let call = try #require(Self.decodingCalls.first { $0.name == answer.call })
            let session = Self.session(body: answer.body)
            defer { StubURLSessionFactory.reset(session) }
            let client = ChatAPIClient(session: session, authorization: Self.authorization)

            await #expect(throws: ChatError.invalidResponse, "\(answer.call)") {
                try await call.run(client)
            }
        }
    }

    @Test func aPageWithoutCanSendIsInvalid() async {
        let session = Self.session(body: #"{"items":[],"nextCursor":null}"#)
        defer { StubURLSessionFactory.reset(session) }

        await #expect(throws: ChatError.invalidResponse) {
            _ = try await ChatAPIClient(session: session, authorization: Self.authorization)
                .fetchMessages(handle: "@alice")
        }
    }

    // MARK: - URLs

    @Test func theUrlsHaveTheWorkersPaths() throws {
        #expect(try APIConfiguration.chatsURL().path().hasSuffix("/v1/chats"))
        #expect(try APIConfiguration.chatUnreadURL().path().hasSuffix("/v1/chats/unread"))
        #expect(try APIConfiguration.chatMessagesURL(handle: "@alice").path().hasSuffix("/v1/chats/@alice/messages"))
        #expect(try APIConfiguration.chatReadURL(handle: "@alice").path().hasSuffix("/v1/chats/@alice/read"))
    }

    @Test func theUrlsHaveNoQueryWhenNothingIsAsked() throws {
        #expect(try APIConfiguration.chatsURL().query == nil)
        #expect(try APIConfiguration.chatUnreadURL().query == nil)
        #expect(try APIConfiguration.chatMessagesURL(handle: "@alice").query == nil)
        #expect(try APIConfiguration.chatReadURL(handle: "@alice").query == nil)
    }

    /// As for a follow: a handle is one path segment, and what a path does not allow is percent-encoded, so no handle
    /// can start a query.
    @Test func aHandleIsPercentEncodedInThePath() throws {
        let messages = try APIConfiguration.chatMessagesURL(handle: "@a b?c")
        #expect(messages.absoluteString.hasSuffix("/v1/chats/@a%20b%3Fc/messages"))
        #expect(messages.query == nil)

        let read = try APIConfiguration.chatReadURL(handle: "@a b?c")
        #expect(read.absoluteString.hasSuffix("/v1/chats/@a%20b%3Fc/read"))
        #expect(read.query == nil)
    }
}

private struct ChatTestAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { "Bearer test-token" }
}
