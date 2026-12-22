//
//  LocationSharingAPIClientTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@Suite(.serialized)
@MainActor
struct LocationSharingAPIClientTests {
    private static let authorization = SharingTestAuthorization()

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

    @Test func friendLocationsAreReadWithTheSessionAndDecoded() async throws {
        let body = """
            {"sharing":true,"items":[
              {"handle":"@alice","avatarURL":"https://media.test/a.jpg","latitude":13.75,"longitude":100.5,"locationUpdatedAt":"2026-11-01T10:00:00.123Z"},
              {"handle":"@bob","avatarURL":null,"latitude":-33.86,"longitude":151.2,"locationUpdatedAt":null}
            ]}
            """
        var captured: URLRequest?
        let session = Self.session(body: body) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        let result = try await LocationSharingAPIClient(session: session, authorization: Self.authorization)
            .friendLocations()

        #expect(captured?.httpMethod == "GET")
        #expect(captured?.url?.path().hasSuffix("/v1/users/me/friend-locations") == true)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(result.sharing)
        #expect(result.friends.map(\.handle) == ["@alice", "@bob"])
        #expect(result.friends[0].avatarURL == URL(string: "https://media.test/a.jpg"))
        let updatedAt = try #require(result.friends[0].updatedAt)
        #expect(abs(updatedAt.timeIntervalSince1970 - 1_793_527_200.123) < 0.000_5, "milliseconds included")
        #expect(result.friends[1].updatedAt == nil)
        #expect(result.friends[1].latitude == -33.86)
    }

    /// The map could not place such a point; the rest of the list still shows.
    @Test func aPointOffTheEarthIsLeftOut() async throws {
        let body = """
            {"sharing":true,"items":[
              {"handle":"@alice","latitude":91,"longitude":100.5,"locationUpdatedAt":null},
              {"handle":"@bob","latitude":13.7,"longitude":181,"locationUpdatedAt":null},
              {"handle":"@carol","latitude":13.7,"longitude":100.5,"locationUpdatedAt":null}
            ]}
            """
        let session = Self.session(body: body)
        defer { StubURLSessionFactory.reset(session) }

        let result = try await LocationSharingAPIClient(session: session, authorization: Self.authorization)
            .friendLocations()

        #expect(result.friends.map(\.handle) == ["@carol"])
    }

    /// The Map filters on it. A friend with none, or with a code this app does not know, still has a pin.
    @Test func aFriendCarriesTheirSexAndAnUnknownCodeNeverDropsAPin() async throws {
        let body = """
            {"sharing":true,"items":[
              {"handle":"@alice","latitude":13.75,"longitude":100.5,"locationUpdatedAt":null,"sex":"female"},
              {"handle":"@bob","latitude":13.76,"longitude":100.51,"locationUpdatedAt":null,"sex":null},
              {"handle":"@carol","latitude":13.77,"longitude":100.52,"locationUpdatedAt":null},
              {"handle":"@dave","latitude":13.78,"longitude":100.53,"locationUpdatedAt":null,"sex":"nonbinary"}
            ]}
            """
        let session = Self.session(body: body)
        defer { StubURLSessionFactory.reset(session) }

        let result = try await LocationSharingAPIClient(session: session, authorization: Self.authorization)
            .friendLocations()

        #expect(result.friends.map(\.handle) == ["@alice", "@bob", "@carol", "@dave"])
        #expect(result.friends.map(\.sex) == [.female, nil, nil, nil])
    }

    /// Every screen that turns sharing on says first that admins see the location too, so turning it on records that yes.
    @Test(arguments: [(true, ["enabled": true, "adminConsent": true]), (false, ["enabled": false])])
    func turningSharingOnRecordsTheYesAndOffDoesNot(enabled: Bool, expected: [String: Bool]) async throws {
        var captured: URLRequest?
        let session = Self.session(body: #"{"sharesLocation":\#(enabled)}"#) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        let stored = try await LocationSharingAPIClient(session: session, authorization: Self.authorization).setSharing(
            enabled)

        #expect(stored == enabled)
        #expect(captured?.httpMethod == "PUT")
        #expect(captured?.url?.path().hasSuffix("/v1/users/me/location-sharing") == true)
        #expect(captured?.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let sent = try JSONSerialization.jsonObject(with: captured?.readBody() ?? Data()) as? [String: Bool]
        #expect(sent == expected)
    }

    @Test func theViewerIsToldWhetherTheyAreAnAdminAndAgreed() async throws {
        let body = #"{"sharing":true,"items":[],"isAdmin":true,"adminConsent":false}"#
        let session = Self.session(body: body)
        defer { StubURLSessionFactory.reset(session) }

        let result = try await LocationSharingAPIClient(session: session, authorization: Self.authorization)
            .friendLocations()

        #expect(result.isAdmin)
        #expect(result.adminConsent == false)
    }

    /// A Worker from before the admin view says neither: nobody is an admin, and nobody is asked.
    @Test func anOlderWorkerSaysNeither() async throws {
        let session = Self.session(body: #"{"sharing":true,"items":[]}"#)
        defer { StubURLSessionFactory.reset(session) }

        let result = try await LocationSharingAPIClient(session: session, authorization: Self.authorization)
            .friendLocations()

        #expect(!result.isAdmin)
        #expect(result.adminConsent == nil)
    }

    @Test func everyoneIsReadFromTheAdminRoute() async throws {
        let body = """
            {"items":[
              {"handle":"@alice","avatarURL":null,"latitude":13.75,"longitude":100.5,"locationUpdatedAt":"2026-12-22T10:00:00.000Z","sex":"female"},
              {"handle":"@lost","latitude":91,"longitude":100.5,"locationUpdatedAt":null}
            ],"truncated":true}
            """
        var captured: URLRequest?
        let session = Self.session(body: body) { captured = $0 }
        defer { StubURLSessionFactory.reset(session) }

        let result = try await LocationSharingAPIClient(session: session, authorization: Self.authorization)
            .everyoneLocations()

        #expect(captured?.httpMethod == "GET")
        #expect(captured?.url?.path().hasSuffix("/v1/admin/user-locations") == true)
        #expect(captured?.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
        #expect(result.people.map(\.handle) == ["@alice"], "a point off the Earth is left out")
        #expect(result.people.first?.sex == .female)
        #expect(result.people.first?.updatedAt != nil)
        #expect(result.truncated)
    }

    @Test(arguments: [
        (401, LocationSharingError.signInRequired),
        (403, LocationSharingError.serverError(403)),
        (429, LocationSharingError.rateLimited),
    ])
    func everyoneFailsLikeTheOtherRequests(statusCode: Int, expected: LocationSharingError) async {
        let session = Self.session(status: statusCode, body: "")
        defer { StubURLSessionFactory.reset(session) }

        let client = LocationSharingAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: expected) { try await client.everyoneLocations() }
    }

    @Test func aGuestNeverSendsARequest() async {
        var requestCount = 0
        let session = Self.session(body: "{}") { _ in requestCount += 1 }
        defer { StubURLSessionFactory.reset(session) }

        let client = LocationSharingAPIClient(session: session, authorization: nil)
        await #expect(throws: LocationSharingError.signInRequired) { try await client.friendLocations() }
        await #expect(throws: LocationSharingError.signInRequired) { try await client.setSharing(true) }
        await #expect(throws: LocationSharingError.signInRequired) { try await client.everyoneLocations() }
        #expect(requestCount == 0)
    }

    @Test(arguments: [
        (401, LocationSharingError.signInRequired),
        (429, LocationSharingError.rateLimited),
        (400, LocationSharingError.serverError(400)),
        (500, LocationSharingError.serverError(500)),
    ])
    func mapsStatusCodes(statusCode: Int, expected: LocationSharingError) async {
        let session = Self.session(status: statusCode, body: "")
        defer { StubURLSessionFactory.reset(session) }

        let client = LocationSharingAPIClient(session: session, authorization: Self.authorization)
        await #expect(throws: expected) { try await client.setSharing(false) }
        await #expect(throws: expected) { try await client.friendLocations() }
    }

    @Test(arguments: ["", "not json", #"{"items":[]}"#, #"{"sharing":true}"#])
    func anAnswerThatIsNotAListIsInvalid(body: String) async {
        let session = Self.session(body: body)
        defer { StubURLSessionFactory.reset(session) }

        await #expect(throws: LocationSharingError.invalidResponse) {
            try await LocationSharingAPIClient(session: session, authorization: Self.authorization).friendLocations()
        }
    }
}

private struct SharingTestAuthorization: APIAuthorization {
    func bearerAuthorizationHeader() -> String? { "Bearer test-token" }
}
