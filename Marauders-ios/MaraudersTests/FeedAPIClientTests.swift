//
//  FeedAPIClientTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@Suite(.serialized)
@MainActor
struct FeedAPIClientTests {
    private struct SignedInAuthorization: APIAuthorization {
        func bearerAuthorizationHeader() -> String? { "Bearer test-session-token-1234567890" }
    }

    @Test func signedInFeedSendsTheSession() async throws {
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            let body = Data("{\"items\":[],\"viewerID\":\"viewer-123\"}".utf8)
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), body)
        }
        defer { StubURLSessionFactory.reset(session) }
        let client = FeedAPIClient(session: session, authorization: SignedInAuthorization())
        let page = try await client.fetchFeed()
        #expect(page.items.isEmpty)
        #expect(capturedRequest?.value(forHTTPHeaderField: "Authorization") == "Bearer test-session-token-1234567890")
    }

    /// The viewer's own clips are part of the feed, so a response without a viewer ID is as good as one with it.
    @Test func signedInFeedAcceptsAResponseWithoutAViewerID() async throws {
        let videoID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let body = FeedAPIClientTests.feedResponseJSON(items: [
            (id: videoID, streamURL: "https://cdn.example.com/v/own.mp4")
        ])
        let session = StubURLSessionFactory.make { request in
            (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), body)
        }
        defer { StubURLSessionFactory.reset(session) }
        let client = FeedAPIClient(session: session, maxAttempts: 1, authorization: SignedInAuthorization())
        let page = try await client.fetchFeed()
        #expect(page.items.map(\.id) == [videoID])
    }

    @Test func mapUsesSeparateEndpoint() async throws {
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data("{\"items\":[]}".utf8))
        }
        defer { StubURLSessionFactory.reset(session) }
        let client = FeedAPIClient(session: session, authorization: SignedInAuthorization())
        _ = try await client.fetchFeed(country: "th", forMap: true)
        #expect(capturedRequest?.url?.path == "/v1/map/clips")
    }

    @Test func fetchFeedSuccessDecodesHTTPSItems() async throws {
        let videoID = UUID(uuidString: "11111111-1111-1111-1111-111111111111")!
        let body = FeedAPIClientTests.feedResponseJSON(
            items: [(id: videoID, streamURL: "https://cdn.example.com/v/1.mp4")]
        )

        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, body)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)
        let page = try await client.fetchFeed(limit: 20)

        #expect(page.items.count == 1)
        #expect(page.items[0].id == videoID)
        #expect(page.items[0].streamURL.absoluteString == "https://cdn.example.com/v/1.mp4")
        #expect(page.hasMore == false)

        #expect(capturedRequest?.httpMethod == "GET")
        #expect(capturedRequest?.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(capturedRequest?.url?.path().hasSuffix("/v1/feed") == true)
        let limit = URLComponents(url: capturedRequest!.url!, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "limit" })?
            .value
        #expect(limit == "20")
    }

    @Test func fetchFeedPassesCursorQueryParam() async throws {
        let cursor = UUID(uuidString: "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee")!
        let body = FeedAPIClientTests.feedResponseJSON(items: [])

        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, body)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)
        _ = try await client.fetchFeed(limit: 10, cursor: cursor)

        let cursorValue = URLComponents(url: capturedRequest!.url!, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "cursor" })?
            .value
        #expect(cursorValue?.lowercased() == cursor.uuidString.lowercased())
    }

    @Test func fetchFeedPassesUppercasedCountryQueryParam() async throws {
        let body = FeedAPIClientTests.feedResponseJSON(items: [])

        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, body)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)
        _ = try await client.fetchFeed(limit: 10, country: "th")

        let countryValue = URLComponents(url: capturedRequest!.url!, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == "country" })?
            .value
        #expect(countryValue == "TH")
    }

    @Test func fetchFeedDecodesUploaderCountry() async throws {
        let videoID = UUID(uuidString: "22222222-2222-2222-2222-222222222222")!
        let payload: [String: Any] = [
            "items": [
                [
                    "id": videoID.uuidString,
                    "streamURL": "https://cdn.example.com/v/1.mp4",
                    "country": "TH",
                ]
            ]
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)

        let session = StubURLSessionFactory.make { request in
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, body)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)
        let page = try await client.fetchFeed(limit: 20)

        #expect(page.items.first?.country == "TH")
    }

    @Test func fetchFeedRejectsInvalidLimitBeforeNetwork() async {
        let client = FeedAPIClient(session: URLSession(configuration: .ephemeral))

        await #expect(throws: FeedAPIError.invalidLimit) {
            try await client.fetchFeed(limit: 0)
        }
    }

    @Test func fetchFeedMapsServerErrorStatusAfterRetriesExhausted() async {
        nonisolated(unsafe) var attemptCount = 0
        let session = StubURLSessionFactory.make { request in
            attemptCount += 1
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 503)
            return (response, Data("{}".utf8))
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(
            session: session,
            maxAttempts: FeedAPIClient.defaultMaxAttempts,
            retryDelayNs: { _ in 0 }
        )

        await #expect(throws: FeedAPIError.serverError(503)) {
            try await client.fetchFeed()
        }
        #expect(attemptCount == FeedAPIClient.defaultMaxAttempts)
    }

    @Test func fetchFeedRetriesTransient503ThenSucceeds() async throws {
        let videoID = UUID(uuidString: "33333333-3333-3333-3333-333333333333")!
        let successBody = FeedAPIClientTests.feedResponseJSON(
            items: [(id: videoID, streamURL: "https://cdn.example.com/v/ok.mp4")]
        )

        nonisolated(unsafe) var attemptCount = 0
        let session = StubURLSessionFactory.make { request in
            attemptCount += 1
            if attemptCount < 2 {
                let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 503)
                return (response, Data())
            }
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, successBody)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(
            session: session,
            maxAttempts: FeedAPIClient.defaultMaxAttempts,
            retryDelayNs: { _ in 0 }
        )
        let page = try await client.fetchFeed()

        #expect(attemptCount == 2)
        #expect(page.items.count == 1)
        #expect(page.items[0].id == videoID)
    }

    @Test func fetchFeedDoesNotRetryClientError() async {
        nonisolated(unsafe) var attemptCount = 0
        let session = StubURLSessionFactory.make { request in
            attemptCount += 1
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 400)
            return (response, Data())
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(
            session: session,
            maxAttempts: FeedAPIClient.defaultMaxAttempts,
            retryDelayNs: { _ in 0 }
        )

        await #expect(throws: FeedAPIError.serverError(400)) {
            try await client.fetchFeed()
        }
        #expect(attemptCount == 1)
    }

    /// The Worker rejects a bad session even on this public read, so the clips are read again as a guest.
    @Test(arguments: [false, true])
    func aRejectedSessionReadsTheFeedAsAGuest(forMap: Bool) async throws {
        let videoID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
        let body = FeedAPIClientTests.feedResponseJSON(items: [
            (id: videoID, streamURL: "https://cdn.example.com/v/guest.mp4")
        ])
        nonisolated(unsafe) var sentAuthorizations: [String?] = []
        let session = StubURLSessionFactory.make { request in
            let authorization = request.value(forHTTPHeaderField: "Authorization")
            sentAuthorizations.append(authorization)
            if authorization != nil {
                return (
                    StubURLSessionFactory.httpResponse(for: request, statusCode: 401),
                    Data(#"{"error":"invalid session"}"#.utf8)
                )
            }
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), body)
        }
        defer { StubURLSessionFactory.reset(session) }
        let client = FeedAPIClient(session: session, authorization: SignedInAuthorization())

        let page = try await client.fetchFeed(forMap: forMap)

        #expect(page.items.map(\.id) == [videoID])
        #expect(sentAuthorizations == ["Bearer test-session-token-1234567890", nil])
    }

    /// The refresh behind the 401 could not be made, so nothing is known about the session: it is not signed out, and
    /// the clips still load, as a guest sees them.
    @Test(arguments: [false, true])
    func anUnavailableSessionStillLoadsTheFeed(forMap: Bool) async throws {
        let videoID = UUID(uuidString: "55555555-5555-5555-5555-555555555555")!
        let body = FeedAPIClientTests.feedResponseJSON(items: [
            (id: videoID, streamURL: "https://cdn.example.com/v/guest.mp4")
        ])
        let transport = RecordingTransport([
            .failure(SessionRefreshUnavailableError()),
            .success(HTTPClientResponse(data: body, statusCode: 200)),
        ])
        let client = FeedAPIClient(
            client: transport, maxAttempts: 1, retryDelayNs: { _ in 0 }, authorization: SignedInAuthorization())

        let page = try await client.fetchFeed(forMap: forMap)

        #expect(page.items.map(\.id) == [videoID])
        #expect(
            transport.requests.map { $0.value(forHTTPHeaderField: "Authorization") }
                == ["Bearer test-session-token-1234567890", nil])
    }

    @Test func theGuestReadIsAskedOnlyOnce() async {
        nonisolated(unsafe) var sentAuthorizations: [String?] = []
        let session = StubURLSessionFactory.make { request in
            sentAuthorizations.append(request.value(forHTTPHeaderField: "Authorization"))
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 401), Data())
        }
        defer { StubURLSessionFactory.reset(session) }
        let client = FeedAPIClient(
            session: session,
            maxAttempts: FeedAPIClient.defaultMaxAttempts,
            retryDelayNs: { _ in 0 },
            authorization: SignedInAuthorization()
        )

        await #expect(throws: FeedAPIError.serverError(401)) {
            try await client.fetchFeed()
        }
        // One request with the session and one as a guest; a 401 is not a transient failure, so no more.
        #expect(sentAuthorizations == ["Bearer test-session-token-1234567890", nil])
    }

    @Test func aGuestRequestThatIsRejectedIsNotRetried() async {
        nonisolated(unsafe) var attemptCount = 0
        let session = StubURLSessionFactory.make { request in
            attemptCount += 1
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 401), Data())
        }
        defer { StubURLSessionFactory.reset(session) }
        let client = FeedAPIClient(session: session)

        await #expect(throws: FeedAPIError.serverError(401)) {
            try await client.fetchFeed()
        }
        #expect(attemptCount == 1)
    }

    @Test func fetchFeedRejectsMalformedJSON() async {
        let session = StubURLSessionFactory.make { request in
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, Data("{not-json".utf8))
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)

        await #expect(throws: FeedAPIError.invalidResponse) {
            try await client.fetchFeed()
        }
    }

    @Test func fetchFeedRejectsNonHTTPSStreamURLInPayload() async {
        let body = FeedAPIClientTests.feedResponseJSON(
            items: [(id: UUID(), streamURL: "http://insecure.example.com/v.mp4")]
        )
        let session = StubURLSessionFactory.make { request in
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, body)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)

        await #expect(throws: FeedAPIError.invalidResponse) {
            try await client.fetchFeed()
        }
    }

    @Test func aPhotoPostDecodesWithItsPhotos() async throws {
        let postID = UUID(uuidString: "44444444-4444-4444-4444-444444444444")!
        let photos = ["https://cdn.example.com/photos/a/01.jpg", "https://cdn.example.com/photos/a/02.jpg"]
        let body = FeedAPIClientTests.photoPostResponseJSON(id: postID, photoURLs: photos)
        let session = StubURLSessionFactory.make { request in
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, body)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)
        let page = try await client.fetchFeed()

        #expect(page.items.count == 1)
        #expect(page.items.first?.id == postID)
        #expect(page.items.first?.photoURLs?.map(\.absoluteString) == photos)
        #expect(page.items.first?.isPhotoPost == true)
    }

    /// The stream URL of a photo post is its first photo, so a second photo is the one an old check would not see.
    @Test func aPhotoPostWithAnInsecurePhotoIsRefusedLikeAnInsecureStream() async {
        let body = FeedAPIClientTests.photoPostResponseJSON(
            id: UUID(),
            photoURLs: ["https://cdn.example.com/photos/a/01.jpg", "http://insecure.example.com/photos/a/02.jpg"]
        )
        let session = StubURLSessionFactory.make { request in
            let response = StubURLSessionFactory.httpResponse(for: request, statusCode: 200)
            return (response, body)
        }
        defer { StubURLSessionFactory.reset(session) }

        let client = FeedAPIClient(session: session)

        await #expect(throws: FeedAPIError.invalidResponse) {
            try await client.fetchFeed()
        }
    }

    // MARK: A request that nobody answers

    /// What a phone Run showed on 2026-11-29: the feed asked for at launch was never answered, nothing timed out, and
    /// the spinner went on for good. The request is abandoned after its deadline and asked for again.
    @Test func aRequestThatIsNeverAnsweredIsAbandonedAndAskedAgain() async throws {
        let videoID = UUID(uuidString: "66666666-6666-6666-6666-666666666666")!
        let body = FeedAPIClientTests.feedResponseJSON(items: [
            (id: videoID, streamURL: "https://cdn.example.com/v/after-the-stall.mp4")
        ])
        let stuck = StuckCall()
        let calls = CallCounter()
        let transport = RecordingTransport(responder: { _ in
            guard calls.next() == 1 else { return HTTPClientResponse(data: body, statusCode: 200) }
            await stuck.hold()
            return HTTPClientResponse(data: Data(#"{"items":[]}"#.utf8), statusCode: 200)
        })
        let client = FeedAPIClient(
            client: transport, maxAttempts: 2, retryDelayNs: { _ in 0 }, attemptDeadline: .milliseconds(120))
        let started = ContinuousClock.now

        let page = try await client.fetchFeed()

        #expect(page.items.map(\.id) == [videoID])
        #expect(transport.requests.count == 2, "the lost request is asked for again")
        #expect(started.duration(to: .now) < .seconds(2), "the load went on waiting for the request that was stuck")
        await stuck.release()
        let line = await Self.logEntry("no answer in 120 ms, gave up on attempt 1/2")
        #expect(line?.level == .warning)
        #expect(line?.category == "api.feed")
    }

    @Test func whenEveryAttemptGoesUnansweredTheFeedEndsInATimeout() async {
        let stuck = StuckCall()
        let transport = RecordingTransport(responder: { _ in
            await stuck.hold()
            return HTTPClientResponse(data: Data(#"{"items":[]}"#.utf8), statusCode: 200)
        })
        let client = FeedAPIClient(
            client: transport, maxAttempts: 2, retryDelayNs: { _ in 0 }, attemptDeadline: .milliseconds(110))
        let started = ContinuousClock.now

        await #expect(throws: URLError(.timedOut)) {
            try await client.fetchFeed()
        }

        #expect(transport.requests.count == 2, "every attempt asks again")
        #expect(started.duration(to: .now) < .seconds(2), "the load went on waiting for the requests that were stuck")
        await stuck.release()
    }

    /// The closest a test gets to the stall with the real `URLSession`: the request goes out and nothing ever comes
    /// back. An abandoned attempt is cancelled at the session too, so a lost request does not stay behind.
    @Test func everyAbandonedRequestIsCancelledAtTheSession() async {
        LostRequestProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [LostRequestProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = FeedAPIClient(
            session: session, maxAttempts: 2, retryDelayNs: { _ in 0 }, attemptDeadline: .milliseconds(100))

        await #expect(throws: URLError(.timedOut)) {
            try await client.fetchFeed()
        }

        // The session tells the request to stop a moment after it is cancelled.
        for _ in 0..<200 {
            if LostRequestProtocol.counts.stopped == 2 { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        #expect(LostRequestProtocol.counts.started == 2, "every attempt sends its own request")
        #expect(LostRequestProtocol.counts.stopped == 2, "an abandoned request was left running at the session")
    }

    // MARK: The seed of the ranked feed

    /// The request one call of the client sends, answered with an empty page.
    private func requestSent(by call: (FeedAPIClient) async throws -> FeedPage) async throws -> URLRequest? {
        var capturedRequest: URLRequest?
        let session = StubURLSessionFactory.make { request in
            capturedRequest = request
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data("{\"items\":[]}".utf8))
        }
        defer { StubURLSessionFactory.reset(session) }
        _ = try await call(FeedAPIClient(session: session, authorization: SignedInAuthorization()))
        return capturedRequest
    }

    private static func queryValue(_ name: String, in request: URLRequest?) -> String? {
        guard let url = request?.url else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    @Test func fetchFeedSendsTheSeedWhenGiven() async throws {
        let request = try await requestSent { try await $0.fetchFeed(seed: 4_000_000_000) }
        #expect(request?.url?.path == "/v1/feed")
        #expect(Self.queryValue("seed", in: request) == "4000000000")
    }

    @Test func fetchFeedSendsNoSeedUnlessItIsGiven() async throws {
        let request = try await requestSent { try await $0.fetchFeed() }
        #expect(Self.queryValue("seed", in: request) == nil)
    }

    @Test func theMapNeverSendsASeed() async throws {
        let request = try await requestSent { try await $0.fetchFeed(country: "th", forMap: true, seed: 7) }
        #expect(request?.url?.path == "/v1/map/clips")
        #expect(Self.queryValue("seed", in: request) == nil)
    }

    /// The repository is the way the seed gets from the view model to the client; a default that dropped it would
    /// leave every test above green and the feed unshuffled.
    @Test func theRepositoryPassesTheSeedOnToTheWorker() async throws {
        let request = try await requestSent {
            try await DefaultFeedRepository(apiClient: $0).fetchFeed(limit: 20, cursor: nil, country: "th", seed: 123)
        }
        #expect(request?.url?.path == "/v1/feed")
        #expect(Self.queryValue("seed", in: request) == "123")
        #expect(Self.queryValue("country", in: request) == "TH")
    }

    // MARK: The position of the launch gate

    @Test func fetchFeedSendsThePositionAsAHeaderWithASeed() async throws {
        let position = ViewerPosition(latitude: 13.756331, longitude: 100.501762)
        let request = try await requestSent { try await $0.fetchFeed(seed: 7, position: position) }
        #expect(request?.value(forHTTPHeaderField: "X-Viewer-Position") == "13.76,100.50")
        #expect(request?.url?.absoluteString.contains("13.7") == false)
    }

    @Test func fetchFeedSendsNoPositionWithoutASeedOrOnTheMap() async throws {
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let noSeed = try await requestSent { try await $0.fetchFeed(position: position) }
        #expect(noSeed?.value(forHTTPHeaderField: "X-Viewer-Position") == nil)
        let map = try await requestSent {
            try await $0.fetchFeed(country: "th", forMap: true, seed: 7, position: position)
        }
        #expect(map?.url?.path == "/v1/map/clips")
        #expect(map?.value(forHTTPHeaderField: "X-Viewer-Position") == nil)
    }

    @Test func fetchFeedSendsNoPositionUnlessItIsGiven() async throws {
        let request = try await requestSent { try await $0.fetchFeed(seed: 7) }
        #expect(request?.value(forHTTPHeaderField: "X-Viewer-Position") == nil)
    }

    /// The repository is the way the position gets from the view model to the client, as for the seed.
    @Test func theRepositoryPassesThePositionOnToTheWorker() async throws {
        let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
        let request = try await requestSent {
            try await DefaultFeedRepository(apiClient: $0)
                .fetchFeed(limit: 20, cursor: nil, country: nil, seed: 123, position: position)
        }
        #expect(request?.url?.path == "/v1/feed")
        #expect(Self.queryValue("seed", in: request) == "123")
        #expect(request?.value(forHTTPHeaderField: "X-Viewer-Position") == "13.76,100.50")
    }

    /// The shorter repository methods are the ones every double and the UI tests' repository know: they ask without a
    /// position.
    @Test func theRepositoryMethodWithoutAPositionSendsNone() async throws {
        let request = try await requestSent {
            try await DefaultFeedRepository(apiClient: $0).fetchFeed(limit: 20, cursor: nil, country: nil, seed: 123)
        }
        #expect(Self.queryValue("seed", in: request) == "123")
        #expect(request?.value(forHTTPHeaderField: "X-Viewer-Position") == nil)
    }

    // MARK: The author's sex filter

    /// The sex travels in a header, like the position: the URL is logged, and no log line says which sex was chosen.
    @Test func fetchFeedSendsTheAuthorSexAsAHeaderAndNeverInTheURL() async throws {
        let request = try await requestSent { try await $0.fetchFeed(sex: .female) }
        #expect(request?.url?.path == "/v1/feed")
        #expect(request?.value(forHTTPHeaderField: "X-Feed-Author-Sex") == "female")
        #expect(request?.url?.absoluteString.contains("sex") == false)
        #expect(request?.url?.absoluteString.contains("female") == false)
    }

    @Test func fetchFeedSendsNoSexHeaderUnlessItIsGiven() async throws {
        let plain = try await requestSent { try await $0.fetchFeed() }
        #expect(plain?.url?.path == "/v1/feed")
        #expect(plain?.value(forHTTPHeaderField: "X-Feed-Author-Sex") == nil)
        // The other filters of the feed do not bring it along.
        let others = try await requestSent {
            try await $0.fetchFeed(country: "th", seed: 7, position: ViewerPosition(latitude: 13.76, longitude: 100.5))
        }
        #expect(others?.url?.path == "/v1/feed")
        #expect(others?.value(forHTTPHeaderField: "X-Feed-Author-Sex") == nil)
    }

    @Test func theMapNeverSendsTheSexHeader() async throws {
        let request = try await requestSent { try await $0.fetchFeed(country: "th", sex: .female, forMap: true) }
        #expect(request?.url?.path == "/v1/map/clips")
        #expect(request?.value(forHTTPHeaderField: "X-Feed-Author-Sex") == nil)
    }

    @Test func aSexAndACountryTravelTogether() async throws {
        let request = try await requestSent { try await $0.fetchFeed(country: "th", sex: .male) }
        #expect(request?.url?.path == "/v1/feed")
        #expect(Self.queryValue("country", in: request) == "TH")
        #expect(request?.value(forHTTPHeaderField: "X-Feed-Author-Sex") == "male")
    }

    /// The repository is the way the sex gets from the view model to the client; a default that dropped it would leave
    /// every test above green and the feed unfiltered.
    @Test func theRepositoryPassesTheSexOnToTheWorker() async throws {
        let request = try await requestSent {
            try await DefaultFeedRepository(apiClient: $0)
                .fetchFeed(limit: 20, cursor: nil, country: "th", sex: .other, seed: 123, position: nil)
        }
        #expect(request?.url?.path == "/v1/feed")
        #expect(request?.value(forHTTPHeaderField: "X-Feed-Author-Sex") == "other")
        #expect(Self.queryValue("country", in: request) == "TH")
        #expect(Self.queryValue("seed", in: request) == "123")
    }

    /// What the view model holds is a `FetchFeedUseCase` over `any FeedRepository`: the sex has to survive that seam too.
    /// A witness that drifted from the protocol requirement would take the extension's default, which drops it, and the
    /// tests above, which call the concrete client and repository, would stay green while the real feed went unfiltered.
    @Test func theUseCaseReachesTheWireThroughTheRepositoryProtocol() async throws {
        let request = try await requestSent {
            try await FetchFeedUseCase(repository: DefaultFeedRepository(apiClient: $0))
                .execute(country: "th", sex: .other, seed: 5)
        }
        #expect(request?.url?.path == "/v1/feed")
        #expect(request?.value(forHTTPHeaderField: "X-Feed-Author-Sex") == "other")
        #expect(Self.queryValue("country", in: request) == "TH")
        #expect(Self.queryValue("seed", in: request) == "5")
    }

    /// The Worker rejects a bad session even on this public read, so the clips are read again as a guest: the same
    /// request without the token, which must still carry the filter, or the viewer would see every sex under a button
    /// that names one.
    @Test func theGuestRetryKeepsTheSexHeader() async throws {
        let videoID = UUID(uuidString: "77777777-7777-7777-7777-777777777777")!
        let body = FeedAPIClientTests.feedResponseJSON(items: [
            (id: videoID, streamURL: "https://cdn.example.com/v/guest.mp4")
        ])
        nonisolated(unsafe) var sent: [(authorization: String?, sex: String?)] = []
        let session = StubURLSessionFactory.make { request in
            let authorization = request.value(forHTTPHeaderField: "Authorization")
            sent.append((authorization, request.value(forHTTPHeaderField: "X-Feed-Author-Sex")))
            if authorization != nil {
                return (
                    StubURLSessionFactory.httpResponse(for: request, statusCode: 401),
                    Data(#"{"error":"invalid session"}"#.utf8)
                )
            }
            return (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), body)
        }
        defer { StubURLSessionFactory.reset(session) }
        let client = FeedAPIClient(session: session, authorization: SignedInAuthorization())

        let page = try await client.fetchFeed(sex: .female)

        #expect(page.items.map(\.id) == [videoID])
        #expect(sent.map { $0.authorization } == ["Bearer test-session-token-1234567890", nil])
        #expect(sent.map { $0.sex } == ["female", "female"])
    }
}

/// A `URLProtocol` that takes every request and never answers it, like a request the system has lost. It counts the
/// requests it started and the ones it was told to stop.
private final class LostRequestProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var started = 0
    nonisolated(unsafe) private static var stopped = 0

    static var counts: (started: Int, stopped: Int) { lock.withLock { (started, stopped) } }

    static func reset() {
        lock.withLock {
            started = 0
            stopped = 0
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.withLock { Self.started += 1 }
    }

    override func stopLoading() {
        Self.lock.withLock { Self.stopped += 1 }
    }
}

/// Numbers the calls of a responder that is called from many tasks.
private final class CallCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    /// The number of this call: 1 for the first.
    func next() -> Int {
        lock.withLock {
            count += 1
            return count
        }
    }
}

private extension FeedAPIClientTests {
    /// `AppLog` writes from a task of its own, so an entry shows up a moment after the call that logged it.
    static func logEntry(_ message: String) async -> AppLogEntry? {
        for _ in 0..<200 {
            if let found = AppLogStore.shared.entries.last(where: { $0.message == message }) { return found }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    static func feedResponseJSON(items: [(id: UUID, streamURL: String)]) -> Data {
        let payload: [String: Any] = [
            "items": items.map { item in
                ["id": item.id.uuidString, "streamURL": item.streamURL]
            }
        ]
        return try! JSONSerialization.data(withJSONObject: payload)
    }

    /// A page with one photo post, the way the Worker answers: `streamURL` is the first photo.
    static func photoPostResponseJSON(id: UUID, photoURLs: [String]) -> Data {
        let payload: [String: Any] = [
            "items": [
                ["id": id.uuidString, "streamURL": photoURLs[0], "photoURLs": photoURLs]
            ]
        ]
        return try! JSONSerialization.data(withJSONObject: payload)
    }
}
