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
}

private struct UserProfileTestAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { "Bearer test-token" }
}
