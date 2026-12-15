//
//  UserProfileAPIClientTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@Suite(.serialized)
@MainActor
struct UserProfileAPIClientTests {
    private static let authorization = UserProfileTestAuthorization()

    private static let payload = """
        {
          "id": "11111111-2222-3333-4444-555555555555",
          "country": "TH",
          "latitude": 13.7563,
          "longitude": 100.5018,
          "locationUpdatedAt": null,
          "videoCount": 1,
          "videos": [
            {
              "id": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
              "streamURL": "https://example.com/clip.mp4",
              "latitude": 13.7563,
              "longitude": 100.5018,
              "country": "TH",
              "authorName": "@marauders",
              "caption": "Sunset"
            }
          ]
        }
        """

    @Test func fetchProfileDecodesProfileAndClips() async throws {
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            return (
                StubURLSessionFactory.httpResponse(for: request, statusCode: 200),
                Data(Self.payload.utf8)
            )
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        let profile = try await client.fetchProfile()

        #expect(capturedRequest?.httpMethod == "GET")
        #expect(capturedRequest?.url?.path().hasSuffix("/v1/users/me") == true)
        #expect(
            capturedRequest?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true
        )
        #expect(profile.country == "TH")
        #expect(profile.videoCount == 1)
        #expect(profile.videos.count == 1)
        #expect(profile.videos.first?.caption == "Sunset")
    }

    @Test func fetchProfileThrowsWhenUnauthenticated() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: nil)
        await #expect(throws: UserProfileAPIError.notAuthenticated) {
            _ = try await client.fetchProfile()
        }
    }

    @Test func fetchProfileMapsNotFound() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 404), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: UserProfileAPIError.notFound) {
            _ = try await client.fetchProfile()
        }
    }

    @Test func fetchProfileMapsServerError() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 500), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: UserProfileAPIError.serverError(500)) {
            _ = try await client.fetchProfile()
        }
    }

    @Test func deleteClipSendsDeleteWithBearerToken() async throws {
        let id = UUID()
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 204), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        try await client.deleteClip(id: id)

        #expect(capturedRequest?.httpMethod == "DELETE")
        #expect(capturedRequest?.url?.path().hasSuffix("/v1/videos/\(id.uuidString)") == true)
        #expect(
            capturedRequest?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true
        )
    }

    @Test func deleteClipThrowsWhenUnauthenticated() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 204), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: nil)
        await #expect(throws: UserProfileAPIError.notAuthenticated) {
            try await client.deleteClip(id: UUID())
        }
    }

    @Test func deleteClipMapsNotFound() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 404), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: UserProfileAPIError.notFound) {
            try await client.deleteClip(id: UUID())
        }
    }

    @Test func fetchPublicProfileDecodesWithoutAuth() async throws {
        let payload = """
            {
              "handle": "@friend",
              "country": "TH",
              "videoCount": 1,
              "videos": [
                {
                  "id": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
                  "streamURL": "https://example.com/clip.mp4",
                  "latitude": null,
                  "longitude": null,
                  "country": "TH",
                  "authorName": "@friend",
                  "caption": "Hi"
                }
              ]
            }
            """
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            return (
                StubURLSessionFactory.httpResponse(for: request, statusCode: 200),
                Data(payload.utf8)
            )
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: nil)
        let profile = try await client.fetchPublicProfile(handle: "@friend")

        #expect(capturedRequest?.httpMethod == "GET")
        #expect(capturedRequest?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(profile.handle == "@friend")
        #expect(profile.videoCount == 1)
        #expect(profile.videos.first?.caption == "Hi")
    }

    @Test func fetchPublicProfileSendsTheSessionAndDecodesTheFollowFields() async throws {
        let payload = """
            {
              "handle": "@friend",
              "country": "TH",
              "videoCount": 0,
              "followerCount": 12,
              "followingCount": 3,
              "followedByViewer": true,
              "isViewer": false,
              "videos": []
            }
            """
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data(payload.utf8))
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        let profile = try await client.fetchPublicProfile(handle: "@friend")

        // The Worker can only say whether the viewer follows the account when it knows who is asking.
        #expect(capturedRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(profile.followerCount == 12)
        #expect(profile.followingCount == 3)
        #expect(profile.followedByViewer == true)
        #expect(profile.isViewer == false)
    }

    /// Whether the account follows the viewer back is what lets the profile offer Message. A Worker that predates the
    /// field sends nothing, which is not the same as false.
    @Test func fetchPublicProfileDecodesWhetherTheAccountFollowsTheViewerBack() async throws {
        let cases: [(payload: String, expected: Bool?)] = [
            (#"{"handle":"@friend","videoCount":0,"videos":[],"followedByViewer":true,"followsViewer":true}"#, true),
            (#"{"handle":"@friend","videoCount":0,"videos":[],"followedByViewer":true,"followsViewer":false}"#, false),
            (#"{"handle":"@friend","videoCount":0,"videos":[],"followedByViewer":true}"#, nil),
        ]
        for (payload, expected) in cases {
            let session = StubURLSessionFactory.make { request in
                (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data(payload.utf8))
            }
            defer { StubURLSessionFactory.reset(session) }

            let profile = try await UserProfileAPIClient(session: session, authorization: Self.authorization)
                .fetchPublicProfile(handle: "@friend")

            #expect(profile.followsViewer == expected, "\(payload)")
            #expect(profile.followedByViewer == true, "the other follow field is read on its own: \(payload)")
        }
    }

    /// The Worker refuses a bad session even on this public read; the profile is still shown, as a guest sees it.
    @Test func aRejectedSessionReadsThePublicProfileAsAGuest() async throws {
        let payload =
            #"{"handle":"@friend","videoCount":0,"videos":[],"followerCount":1,"followingCount":0,"followedByViewer":false,"isViewer":false}"#
        var sentAuthorizations: [String?] = []
        let session = StubURLSessionFactory.make { request in
            let authorization = request.value(forHTTPHeaderField: "Authorization")
            sentAuthorizations.append(authorization)
            return authorization == nil
                ? (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data(payload.utf8))
                : (
                    StubURLSessionFactory.httpResponse(for: request, statusCode: 401),
                    Data(#"{"error":"invalid session"}"#.utf8)
                )
        }
        defer { StubURLSessionFactory.reset(session) }

        let profile = try await UserProfileAPIClient(session: session, authorization: Self.authorization)
            .fetchPublicProfile(handle: "@friend")

        #expect(sentAuthorizations == ["Bearer test-token", nil])
        #expect(profile.handle == "@friend")
        #expect(profile.followedByViewer == false)
    }

    /// The refresh behind a 401 could not be made, so nothing is known about the session: the profile is still shown,
    /// as a guest sees it, and nobody is signed out.
    @Test func anUnavailableSessionStillLoadsAPublicProfile() async throws {
        let payload =
            #"{"handle":"@friend","videoCount":0,"videos":[],"followerCount":1,"followingCount":0,"followedByViewer":false,"isViewer":false}"#
        let transport = RecordingTransport([
            .failure(SessionRefreshUnavailableError()),
            .success(HTTPClientResponse(data: Data(payload.utf8), statusCode: 200)),
        ])

        let profile = try await UserProfileAPIClient(client: transport, authorization: Self.authorization)
            .fetchPublicProfile(handle: "@friend")

        #expect(transport.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer test-token", nil])
        #expect(profile.handle == "@friend")
        #expect(profile.followedByViewer == false)
    }

    /// A Worker that predates follows sends none of the fields.
    @Test func fetchPublicProfileWithoutFollowFieldsStillDecodes() async throws {
        let payload = #"{"handle":"@friend","country":null,"videoCount":0,"videos":[]}"#
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data(payload.utf8))
        }
        defer { StubURLSessionFactory.reset(session) }

        let profile = try await UserProfileAPIClient(session: session, authorization: nil).fetchPublicProfile(
            handle: "@friend")

        #expect(profile.followerCount == nil)
        #expect(profile.followingCount == nil)
        #expect(profile.followedByViewer == nil)
        #expect(profile.isViewer == nil)
    }

    @Test func fetchProfileDecodesTheFollowCounts() async throws {
        let payload =
            #"{"handle":"@me","country":"TH","videoCount":0,"videos":[],"followerCount":7,"followingCount":2}"#
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data(payload.utf8))
        }
        defer { StubURLSessionFactory.reset(session) }

        let profile = try await UserProfileAPIClient(session: session, authorization: Self.authorization).fetchProfile()

        #expect(profile.followerCount == 7)
        #expect(profile.followingCount == 2)
    }

    @Test func fetchPublicProfileMapsNotFound() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 404), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: nil)
        await #expect(throws: UserProfileAPIError.notFound) {
            _ = try await client.fetchPublicProfile(handle: "@nobody")
        }
    }

    @Test func updateHandleSendsPatchWithBearerToken() async throws {
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            return (
                StubURLSessionFactory.httpResponse(for: request, statusCode: 200),
                Data(#"{"handle":"@new"}"#.utf8)
            )
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        let saved = try await client.updateHandle("@NEW")

        #expect(saved == "@new")
        #expect(capturedRequest?.httpMethod == "PATCH")
        #expect(capturedRequest?.url?.path().hasSuffix("/v1/users/me") == true)
        #expect(
            capturedRequest?.value(forHTTPHeaderField: "Authorization")?.hasPrefix("Bearer ") == true
        )
        #expect(capturedRequest?.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }

    @Test func updateHandleMapsHandleTaken() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 409), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: UserProfileAPIError.handleTaken) {
            _ = try await client.updateHandle("@taken")
        }
    }

    @Test func updateHandleMapsInvalidHandle() async {
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 400), Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = UserProfileAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: UserProfileAPIError.invalidHandle) {
            _ = try await client.updateHandle("bad handle")
        }
    }

    // MARK: - Ready for sex

    private func scripted(_ payload: String, statusCode: Int = 200) -> RecordingTransport {
        RecordingTransport([.success(HTTPClientResponse(data: Data(payload.utf8), statusCode: statusCode))])
    }

    @Test func fetchProfileDecodesReadyForSex() async throws {
        let payload = #"{"handle":"@me","readyForSex":true,"videoCount":0,"videos":[]}"#

        let profile = try await UserProfileAPIClient(
            client: scripted(payload), authorization: Self.authorization
        ).fetchProfile()

        #expect(profile.readyForSex)
    }

    /// A Worker that predates the status sends no key, and a user who never turned it on gets false: both are off.
    @Test func aProfileWithoutTheStatusIsOff() async throws {
        for payload in [
            #"{"handle":"@me","videoCount":0,"videos":[]}"#,
            #"{"handle":"@me","readyForSex":false,"videoCount":0,"videos":[]}"#,
        ] {
            let profile = try await UserProfileAPIClient(
                client: scripted(payload), authorization: Self.authorization
            ).fetchProfile()

            #expect(!profile.readyForSex, "\(payload)")
        }
    }

    @Test func fetchPublicProfileDecodesReadyForSex() async throws {
        let payload = #"{"handle":"@friend","readyForSex":true,"videoCount":0,"videos":[]}"#

        let profile = try await UserProfileAPIClient(client: scripted(payload), authorization: nil)
            .fetchPublicProfile(handle: "@friend")

        #expect(profile.readyForSex)
    }

    @Test func aPublicProfileWithoutTheStatusIsOff() async throws {
        for payload in [
            #"{"handle":"@friend","videoCount":0,"videos":[]}"#,
            #"{"handle":"@friend","readyForSex":false,"videoCount":0,"videos":[]}"#,
        ] {
            let profile = try await UserProfileAPIClient(client: scripted(payload), authorization: nil)
                .fetchPublicProfile(handle: "@friend")

            #expect(!profile.readyForSex, "\(payload)")
        }
    }

    /// Only the status goes, so a handle changed on another device is not undone by a stale copy of it.
    @Test func setReadyForSexSendsOnlyTheStatusAndAnswersTheSavedOne() async throws {
        let transport = scripted(#"{"handle":"@me","readyForSex":true}"#)
        let client = UserProfileAPIClient(client: transport, authorization: Self.authorization)

        let saved = try await client.setReadyForSex(true)

        #expect(saved)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.path().hasSuffix("/v1/users/me") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let sent = try sentBody(of: request)
        #expect(sent.count == 1)
        #expect(sent["readyForSex"] as? Bool == true)
    }

    /// Turning it off sends a false that is there, which is not the same as a key that is left out.
    @Test func setReadyForSexSendsFalseToTurnItOff() async throws {
        let transport = scripted(#"{"handle":"@me","readyForSex":false}"#)
        let client = UserProfileAPIClient(client: transport, authorization: Self.authorization)

        let saved = try await client.setReadyForSex(false)

        #expect(!saved)
        let sent = try sentBody(of: try #require(transport.requests.first))
        #expect(sent.count == 1)
        #expect(sent["readyForSex"] as? Bool == false)
    }

    @Test func setReadyForSexThrowsWhenUnauthenticated() async {
        let transport = scripted("{}")
        let client = UserProfileAPIClient(client: transport, authorization: nil)

        await #expect(throws: UserProfileAPIError.notAuthenticated) {
            _ = try await client.setReadyForSex(true)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func setReadyForSexMapsAnExpiredSession() async {
        let client = UserProfileAPIClient(
            client: scripted("{}", statusCode: 401), authorization: Self.authorization)

        await #expect(throws: UserProfileAPIError.notAuthenticated) {
            _ = try await client.setReadyForSex(true)
        }
    }

    @Test func setReadyForSexMapsAnyOtherFailureToItsStatus() async {
        for status in [400, 500] {
            let client = UserProfileAPIClient(
                client: scripted("{}", statusCode: status), authorization: Self.authorization)

            await #expect(throws: UserProfileAPIError.serverError(status)) {
                _ = try await client.setReadyForSex(true)
            }
        }
    }

    /// An answer that is not JSON, or that has no status in it, is never taken for "off".
    @Test func setReadyForSexRejectsAnAnswerItCannotRead() async {
        for payload in ["not json", #"{"handle":"@me"}"#] {
            let client = UserProfileAPIClient(client: scripted(payload), authorization: Self.authorization)

            await #expect(throws: UserProfileAPIError.invalidResponse) {
                _ = try await client.setReadyForSex(true)
            }
        }
    }

    // MARK: - Sex

    @Test func fetchProfileDecodesTheSex() async throws {
        let payload = #"{"handle":"@me","sex":"female","videoCount":0,"videos":[]}"#

        let profile = try await UserProfileAPIClient(
            client: scripted(payload), authorization: Self.authorization
        ).fetchProfile()

        #expect(profile.sex == .female)
    }

    /// A person who never picked one, a Worker that predates the sex and a code this app does not know all read as
    /// none, and the profile still loads.
    @Test func aProfileWithoutASexOrWithACodeTheAppDoesNotKnowHasNone() async throws {
        for payload in [
            #"{"handle":"@me","videoCount":0,"videos":[]}"#,
            #"{"handle":"@me","sex":null,"videoCount":0,"videos":[]}"#,
            #"{"handle":"@me","sex":"nonbinary","videoCount":0,"videos":[]}"#,
            #"{"handle":"@me","sex":"Female","videoCount":0,"videos":[]}"#,
            #"{"handle":"@me","sex":"","videoCount":0,"videos":[]}"#,
        ] {
            let profile = try await UserProfileAPIClient(
                client: scripted(payload), authorization: Self.authorization
            ).fetchProfile()

            #expect(profile.sex == nil, "\(payload)")
            #expect(profile.handle == "@me", "the rest of the profile still decodes: \(payload)")
        }
    }

    @Test func aPublicProfileDecodesTheSexAndReadsAnUnknownCodeAsNone() async throws {
        let known = #"{"handle":"@friend","sex":"male","videoCount":0,"videos":[]}"#
        let unknown = #"{"handle":"@friend","sex":"x","videoCount":0,"videos":[]}"#

        let decoded = try await UserProfileAPIClient(client: scripted(known), authorization: nil)
            .fetchPublicProfile(handle: "@friend")
        let ignored = try await UserProfileAPIClient(client: scripted(unknown), authorization: nil)
            .fetchPublicProfile(handle: "@friend")

        #expect(decoded.sex == .male)
        #expect(ignored.sex == nil)
        #expect(ignored.handle == "@friend", "the rest of the profile still decodes")
    }

    /// Only the sex goes, so a handle or a status changed on another device is not undone by a stale copy of it.
    @Test func setSexSendsOnlyTheSexAndAnswersTheSavedOne() async throws {
        let transport = scripted(#"{"handle":"@me","readyForSex":false,"sex":"female"}"#)
        let client = UserProfileAPIClient(client: transport, authorization: Self.authorization)

        let saved = try await client.setSex(.female)

        #expect(saved == .female)
        let request = try #require(transport.requests.first)
        #expect(request.httpMethod == "PATCH")
        #expect(request.url?.path().hasSuffix("/v1/users/me") == true)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let sent = try sentBody(of: request)
        #expect(sent.count == 1)
        #expect(sent["sex"] as? String == "female")
    }

    /// Taking it off sends a null that is there, which is not the same as a key that is left out: that changes nothing.
    @Test func setSexSendsANullToTakeItOff() async throws {
        let transport = scripted(#"{"handle":"@me","readyForSex":false,"sex":null}"#)
        let client = UserProfileAPIClient(client: transport, authorization: Self.authorization)

        let saved = try await client.setSex(nil)

        #expect(saved == nil)
        let sent = try sentBody(of: try #require(transport.requests.first))
        #expect(sent.count == 1)
        #expect(sent["sex"] is NSNull)
    }

    /// The answer is what the Worker has afterwards, not an echo of the request: another code comes back as it is, and
    /// a code this app does not know reads as none.
    @Test func setSexAnswersWhatTheWorkerSavedNotWhatWasAsked() async throws {
        let anotherCode = scripted(#"{"handle":"@me","readyForSex":false,"sex":"male"}"#)
        let futureCode = scripted(#"{"handle":"@me","readyForSex":false,"sex":"nonbinary"}"#)

        let answered = try await UserProfileAPIClient(client: anotherCode, authorization: Self.authorization)
            .setSex(.female)
        let unreadable = try await UserProfileAPIClient(client: futureCode, authorization: Self.authorization)
            .setSex(.female)

        #expect(answered == .male)
        #expect(unreadable == nil)
    }

    @Test func setSexThrowsWhenUnauthenticated() async {
        let transport = scripted("{}")
        let client = UserProfileAPIClient(client: transport, authorization: nil)

        await #expect(throws: UserProfileAPIError.notAuthenticated) {
            _ = try await client.setSex(.other)
        }
        #expect(transport.requests.isEmpty)
    }

    @Test func setSexMapsAnExpiredSession() async {
        let client = UserProfileAPIClient(
            client: scripted("{}", statusCode: 401), authorization: Self.authorization)

        await #expect(throws: UserProfileAPIError.notAuthenticated) {
            _ = try await client.setSex(.other)
        }
    }

    /// 400 is what a Worker that predates the sex answers to a body it has nothing to do with.
    @Test func setSexMapsAnyOtherFailureToItsStatus() async {
        for status in [400, 500] {
            let client = UserProfileAPIClient(
                client: scripted("{}", statusCode: status), authorization: Self.authorization)

            await #expect(throws: UserProfileAPIError.serverError(status)) {
                _ = try await client.setSex(.other)
            }
        }
    }

    /// An answer that is not JSON, that has no sex in it, or whose sex is neither text nor null is never taken for "no
    /// sex": a null says it was taken off, and a missing key says nothing.
    @Test func setSexRejectsAnAnswerItCannotRead() async {
        for payload in ["not json", #"{"handle":"@me"}"#, #"{"sex":5}"#] {
            let client = UserProfileAPIClient(client: scripted(payload), authorization: Self.authorization)

            await #expect(throws: UserProfileAPIError.invalidResponse, "\(payload)") {
                _ = try await client.setSex(.female)
            }
        }
    }

    private func sentBody(of request: URLRequest) throws -> [String: Any] {
        let body = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    }
}

private struct UserProfileTestAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { "Bearer test-token" }
}
