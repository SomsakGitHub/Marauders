//
//  ModerationAPIClientTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@Suite(.serialized)
@MainActor
struct ModerationAPIClientTests {
    private static let authorization = ModerationTestAuthorization()
    private static let clipID = UUID(uuidString: "AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE")!
    private static let commentID = UUID(uuidString: "66666666-7777-4888-9999-000000000000")!

    private static let reportedBody = #"{"reported":true,"blocked":true}"#

    private static func session(
        status: Int = 200,
        body: String,
        capture: ((URLRequest) -> Void)? = nil
    ) -> URLSession {
        StubURLSessionFactory.make { request in
            capture?(request)
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: status), Data(body.utf8))
        }
    }

    /// Sends `submission` and gives back the request the Worker would have received and its JSON body.
    private static func sent(_ submission: ReportSubmission) async throws -> (URLRequest, [String: Any]) {
        var captured: URLRequest?
        var sentBody: Data?
        let session = Self.session(status: 201, body: reportedBody) {
            captured = $0
            sentBody = $0.readBody()
        }
        defer { StubURLSessionFactory.reset(session) }

        _ = try await ModerationAPIClient(session: session, authorization: authorization).report(submission)

        let request = try #require(captured)
        let body = try JSONSerialization.jsonObject(with: try #require(sentBody)) as? [String: Any]
        return (request, try #require(body))
    }

    // MARK: - report

    @Test func reportingAClipSendsAPostWithTheSessionAndAJSONBody() async throws {
        let (request, body) = try await Self.sent(
            ReportSubmission(
                target: .clip(Self.clipID), reason: .privateInfo, note: "Shows my address", alsoBlock: true))

        #expect(request.httpMethod == "POST")
        #expect(request.url?.path().hasSuffix("/v1/reports") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(Set(body.keys) == ["kind", "target", "reason", "note", "alsoBlock"])
        #expect(body["kind"] as? String == "clip")
        // The id is written as the comments client writes a clip id.
        #expect(body["target"] as? String == Self.clipID.uuidString)
        #expect(body["reason"] as? String == "private_info")
        #expect(body["note"] as? String == "Shows my address")
        #expect(body["alsoBlock"] as? Bool == true)
    }

    @Test func reportingACommentNamesItByItsId() async throws {
        let (_, body) = try await Self.sent(
            ReportSubmission(target: .comment(Self.commentID), reason: .harassment, note: nil, alsoBlock: false))

        #expect(body["kind"] as? String == "comment")
        #expect(body["target"] as? String == Self.commentID.uuidString)
        #expect(body["reason"] as? String == "harassment")
        #expect(body["alsoBlock"] as? Bool == false)
    }

    @Test func reportingAPersonSendsTheHandleAsGiven() async throws {
        let (_, body) = try await Self.sent(
            ReportSubmission(target: .user(handle: "@Alice"), reason: .hate, note: nil, alsoBlock: true))

        #expect(body["kind"] as? String == "user")
        #expect(body["target"] as? String == "@Alice")
        #expect(body["reason"] as? String == "hate")
        #expect(body["alsoBlock"] as? Bool == true)
    }

    @Test func aReportWithoutANoteSendsNoNoteKey() async throws {
        let (_, body) = try await Self.sent(
            ReportSubmission(target: .clip(Self.clipID), reason: .spam, note: nil, alsoBlock: false))

        #expect(Set(body.keys) == ["kind", "target", "reason", "alsoBlock"])
    }

    @Test func aNoteInThaiAndEmojiTravelsAsItIs() async throws {
        let note = "ที่นี่ 😀 e\u{301}"
        let (_, body) = try await Self.sent(
            ReportSubmission(target: .clip(Self.clipID), reason: .other, note: note, alsoBlock: false))

        #expect(body["note"] as? String == note)
    }

    @Test(arguments: [(201, true), (200, true), (201, false), (200, false)])
    func aNewReportAndARepeatBothAnswerWithTheReceipt(statusCode: Int, blocked: Bool) async throws {
        let session = Self.session(status: statusCode, body: #"{"reported":true,"blocked":\#(blocked)}"#)
        defer { StubURLSessionFactory.reset(session) }

        let receipt = try await ModerationAPIClient(session: session, authorization: Self.authorization)
            .report(ReportSubmission(target: .clip(Self.clipID), reason: .spam, note: nil, alsoBlock: true))

        #expect(receipt == ReportReceipt(blocked: blocked))
    }

    // MARK: - setBlocked

    @Test(arguments: [(true, "PUT"), (false, "DELETE")])
    func blockingIsAPutAndUnblockingIsADelete(blocked: Bool, method: String) async throws {
        var captured: URLRequest?
        var sentBody: Data?
        let session = Self.session(body: #"{"blocked":\#(blocked)}"#) {
            captured = $0
            sentBody = $0.readBody()
        }
        defer { StubURLSessionFactory.reset(session) }

        try await ModerationAPIClient(session: session, authorization: Self.authorization)
            .setBlocked(blocked, handle: "@alice")

        #expect(captured?.httpMethod == method)
        // The handle is written as the follows client writes it.
        #expect(captured?.url?.path().hasSuffix("/v1/users/@alice/block") == true)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(sentBody == nil)
    }

    // MARK: - blockedAccounts

    @Test func theBlockedAccountsComeBackInTheOrderTheWorkerGivesThem() async throws {
        var captured: URLRequest?
        let body = """
            {"items":[
              {"handle":"@newest","avatarURL":"https://example.com/n.jpg"},
              {"handle":"@middle","avatarURL":null},
              {"handle":"@oldest","avatarURL":"https://example.com/o.jpg"}
            ]}
            """
        let session = Self.session(body: body) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        let accounts = try await ModerationAPIClient(session: session, authorization: Self.authorization)
            .blockedAccounts()

        #expect(captured?.httpMethod == "GET")
        #expect(captured?.url?.path().hasSuffix("/v1/users/me/blocks") == true)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(
            accounts == [
                BlockedAccount(handle: "@newest", avatarURL: URL(string: "https://example.com/n.jpg")),
                BlockedAccount(handle: "@middle", avatarURL: nil),
                BlockedAccount(handle: "@oldest", avatarURL: URL(string: "https://example.com/o.jpg")),
            ])
    }

    @Test func noBlocksIsAnEmptyList() async throws {
        let session = Self.session(body: #"{"items":[]}"#)
        defer { StubURLSessionFactory.reset(session) }

        let accounts = try await ModerationAPIClient(session: session, authorization: Self.authorization)
            .blockedAccounts()

        #expect(accounts.isEmpty)
    }

    /// A picture address the app cannot load shows the placeholder: it must not stop the viewer from unblocking anyone.
    @Test(arguments: ["not a web address", "ftp://example.com/a.jpg", "https://", ""])
    func anAvatarThatIsNotAWebAddressIsLeftOut(avatar: String) async throws {
        let session = Self.session(body: #"{"items":[{"handle":"@alice","avatarURL":"\#(avatar)"}]}"#)
        defer { StubURLSessionFactory.reset(session) }

        let accounts = try await ModerationAPIClient(session: session, authorization: Self.authorization)
            .blockedAccounts()

        #expect(accounts == [BlockedAccount(handle: "@alice", avatarURL: nil)])
    }

    // MARK: - All the calls

    @Test(arguments: ModerationCall.allCases)
    func aGuestNeverSendsARequest(call: ModerationCall) async {
        var requestCount = 0
        let session = Self.session(body: Self.reportedBody) { _ in requestCount += 1 }
        defer { StubURLSessionFactory.reset(session) }

        let client = ModerationAPIClient(session: session, authorization: nil)
        await #expect(throws: ModerationError.signInRequired) {
            try await call.perform(with: client)
        }
        #expect(requestCount == 0)
    }

    @Test(arguments: ModerationCall.allCases, ModerationExpectation.statuses)
    func mapsStatusCodes(call: ModerationCall, expectation: ModerationExpectation) async {
        let session = Self.session(status: expectation.status, body: "")
        defer { StubURLSessionFactory.reset(session) }

        let client = ModerationAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: expectation.error) {
            try await call.perform(with: client)
        }
    }

    @Test(arguments: ModerationCall.allCases, ["", "not json", "[]", "{}", "<html>Sign in to the Wi-Fi</html>"])
    func anAnswerThatIsNotUnderstoodIsInvalid(call: ModerationCall, body: String) async {
        let session = Self.session(body: body)
        defer { StubURLSessionFactory.reset(session) }

        let client = ModerationAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: ModerationError.invalidResponse) {
            try await call.perform(with: client)
        }
    }

    @Test func aReportAnswerWithoutBlockedAndAListedAccountWithoutAHandleAreInvalid() async {
        let reportSession = Self.session(status: 201, body: #"{"reported":true}"#)
        let listSession = Self.session(body: #"{"items":[{"avatarURL":null}]}"#)
        defer {
            StubURLSessionFactory.reset(reportSession)
            StubURLSessionFactory.reset(listSession)
        }

        let reporting = ModerationAPIClient(session: reportSession, authorization: Self.authorization)
        await #expect(throws: ModerationError.invalidResponse) {
            _ = try await reporting.report(
                ReportSubmission(target: .clip(Self.clipID), reason: .spam, note: nil, alsoBlock: false))
        }
        let listing = ModerationAPIClient(session: listSession, authorization: Self.authorization)
        await #expect(throws: ModerationError.invalidResponse) {
            _ = try await listing.blockedAccounts()
        }
    }
}

/// The calls of the client, so that one test can hold each of them to the same rule.
nonisolated enum ModerationCall: CaseIterable, Sendable {
    case report
    case block
    case unblock
    case blocks

    @MainActor
    func perform(with client: ModerationAPIClient) async throws {
        switch self {
        case .report:
            _ = try await client.report(
                ReportSubmission(target: .user(handle: "@alice"), reason: .spam, note: nil, alsoBlock: false))
        case .block:
            try await client.setBlocked(true, handle: "@alice")
        case .unblock:
            try await client.setBlocked(false, handle: "@alice")
        case .blocks:
            _ = try await client.blockedAccounts()
        }
    }
}

/// What the Worker answers with, and the error the app turns it into. The same for every call.
nonisolated struct ModerationExpectation: Sendable {
    let status: Int
    let error: ModerationError

    static let statuses = [
        ModerationExpectation(status: 401, error: .signInRequired),
        ModerationExpectation(status: 404, error: .notFound),
        ModerationExpectation(status: 422, error: .refused),
        ModerationExpectation(status: 429, error: .rateLimited),
        ModerationExpectation(status: 503, error: .serverError(503)),
        ModerationExpectation(status: 500, error: .serverError(500)),
        // The app writes every field itself, so a 400 is a bug or an older Worker: it is no more than a server error.
        ModerationExpectation(status: 400, error: .serverError(400)),
    ]
}

private struct ModerationTestAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { "Bearer test-token" }
}
