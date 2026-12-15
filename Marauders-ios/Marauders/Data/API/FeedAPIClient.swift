//
//  FeedAPIClient.swift
//  Marauders
//

import Foundation

struct FeedAPIResponse: Decodable, Sendable {
    let items: [FeedVideo]
}

enum FeedAPIError: LocalizedError, Equatable {
    case invalidLimit
    case invalidResponse
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .invalidLimit:
            return String(localized: "Invalid number of clips requested")
        case .invalidResponse:
            return String(localized: "Invalid API response format")
        case .serverError(let code):
            return String(localized: "Server responded with status \(code)")
        }
    }
}

struct FeedAPIClient: Sendable {
    static let defaultMaxAttempts = 3
    /// How long one attempt may go without an answer before it is given up on and asked for again. A healthy answer
    /// takes about a second. On 2026-11-29 a request sent at launch was never answered and `timeoutInterval` never fired,
    /// so the spinner turned for good. Three attempts and the pauses between them end in the failed state after about
    /// 38 s at the most, instead of never.
    static let defaultAttemptDeadline = Duration.seconds(12)

    private let authorization: any APIAuthorization
    private let client: HTTPClient
    private let maxAttempts: Int
    private let retryDelayNs: @Sendable (Int) -> UInt64
    private let attemptDeadline: Duration

    init(
        session: URLSession = .shared,
        maxAttempts: Int = FeedAPIClient.defaultMaxAttempts,
        authorization: any APIAuthorization = NoAPIAuthorization()
    ) {
        self.init(
            client: URLSessionHTTPClient(session: session), maxAttempts: maxAttempts, authorization: authorization)
    }

    init(
        client: HTTPClient,
        maxAttempts: Int = FeedAPIClient.defaultMaxAttempts,
        authorization: any APIAuthorization = NoAPIAuthorization()
    ) {
        self.authorization = authorization
        self.client = client
        self.maxAttempts = max(1, maxAttempts)
        self.retryDelayNs = feedAPIProductionRetryDelayNanoseconds
        self.attemptDeadline = FeedAPIClient.defaultAttemptDeadline
    }

    init(
        session: URLSession,
        maxAttempts: Int,
        retryDelayNs: @escaping @Sendable (Int) -> UInt64,
        attemptDeadline: Duration = FeedAPIClient.defaultAttemptDeadline,
        authorization: any APIAuthorization = NoAPIAuthorization()
    ) {
        self.init(
            client: URLSessionHTTPClient(session: session), maxAttempts: maxAttempts, retryDelayNs: retryDelayNs,
            attemptDeadline: attemptDeadline, authorization: authorization)
    }

    init(
        client: HTTPClient,
        maxAttempts: Int,
        retryDelayNs: @escaping @Sendable (Int) -> UInt64,
        attemptDeadline: Duration = FeedAPIClient.defaultAttemptDeadline,
        authorization: any APIAuthorization = NoAPIAuthorization()
    ) {
        self.authorization = authorization
        self.client = client
        self.maxAttempts = max(1, maxAttempts)
        self.retryDelayNs = retryDelayNs
        self.attemptDeadline = attemptDeadline
    }

    /// `seed` asks the Worker for the weighted shuffle of the launch (the same seed on every page of it). It is sent on
    /// the feed only: a request for the map never carries it.
    ///
    /// `position` is where the viewer was when the app opened: with a seed, the Worker puts the clips people like most
    /// near that place first. It travels in a header, never in the URL (which is logged), only with a seed and never to
    /// the map.
    ///
    /// `sex` keeps only the posts of authors of that sex. It travels in a header too (`X-Feed-Author-Sex`, the raw
    /// value of the sex), never in the URL, and never to the map.
    func fetchFeed(
        limit: Int = 20, cursor: UUID? = nil, country: String? = nil, sex: ProfileSex? = nil, forMap: Bool = false,
        seed: UInt32? = nil, position: ViewerPosition? = nil
    ) async throws -> FeedPage {
        var lastError: Error?

        for attempt in 0..<maxAttempts {
            do {
                return try await performFetchFeedWithinDeadline(
                    attempt: attempt, limit: limit, cursor: cursor, country: country, sex: sex, forMap: forMap,
                    seed: seed, position: position)
            } catch {
                lastError = error
                guard attempt < maxAttempts - 1, FeedAPIRetryPolicy.isRetryable(error) else {
                    throw error
                }
                let delay = retryDelayNs(attempt)
                if delay > 0 {
                    AppLog.warning(
                        "api.feed",
                        "transient failure attempt=\(attempt + 1)/\(maxAttempts) retryInMs=\(delay / 1_000_000)"
                    )
                    try await Task.sleep(nanoseconds: delay)
                } else {
                    AppLog.warning("api.feed", "transient failure attempt=\(attempt + 1)/\(maxAttempts) retry")
                }
            }
        }

        throw lastError ?? FeedAPIError.invalidResponse
    }

    /// One attempt, given up on when it has not answered within `attemptDeadline`. A request the system has lost
    /// neither answers nor fails, so without a limit of our own the screen would wait for it for good. It is read as a
    /// timeout, which is retried like any other.
    private func performFetchFeedWithinDeadline(
        attempt: Int, limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, forMap: Bool, seed: UInt32?,
        position: ViewerPosition?
    ) async throws -> FeedPage {
        do {
            return try await withDeadline(attemptDeadline) {
                try await performFetchFeed(
                    limit: limit, cursor: cursor, country: country, sex: sex, forMap: forMap, seed: seed,
                    position: position)
            }
        } catch is DeadlineExceededError {
            let milliseconds = Int(attemptDeadline / .milliseconds(1))
            AppLog.warning(
                "api.feed", "no answer in \(milliseconds) ms, gave up on attempt \(attempt + 1)/\(maxAttempts)")
            throw URLError(.timedOut)
        }
    }

    private func performFetchFeed(
        limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, forMap: Bool, seed: UInt32?,
        position: ViewerPosition?
    ) async throws -> FeedPage {
        let requestURL = try APIConfiguration.feedRequestURL(
            limit: limit, cursor: cursor, country: country, forMap: forMap, seed: seed)
        AppLog.info("api.feed", "GET \(requestURL.absoluteString)")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        if let bearer = authorization.bearerAuthorizationHeader() {
            request.setValue(bearer, forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The Worker reads it only on the ranked feed, so it is not sent without a seed or to the map. Nothing logs it.
        if let position, seed != nil, !forMap {
            request.setValue(position.headerValue, forHTTPHeaderField: "X-Viewer-Position")
        }
        // The Worker reads it on the feed only, so it is not sent to the map. A header and not a query item, because
        // the URL is logged and nothing may log which sex is chosen. The request is copied for the guest read, so the
        // filter stays on it.
        if let sex, !forMap {
            request.setValue(sex.rawValue, forHTTPHeaderField: "X-Feed-Author-Sex")
        }
        request.timeoutInterval = 30

        // The Worker rejects a bad session even on this public read, so it is read as a guest instead of failing.
        let response = try await client.dataFallingBackToGuest(request, logCategory: "api.feed")

        AppLog.info("api.feed", "status=\(response.statusCode) bytes=\(response.data.count)")

        guard response.isSuccess else {
            AppLog.error("api.feed", "server error status=\(response.statusCode)")
            throw FeedAPIError.serverError(response.statusCode)
        }

        do {
            let decoded = try JSONDecoder().decode(FeedAPIResponse.self, from: response.data)
            for item in decoded.items {
                guard item.hasSecureMediaURLs else {
                    AppLog.error("api.feed", "non-HTTPS media URL in item \(item.id.uuidString)")
                    throw FeedAPIError.invalidResponse
                }
            }
            AppLog.info("api.feed", "items=\(decoded.items.count)")
            let hasMore = decoded.items.count >= limit
            return FeedPage(items: decoded.items, hasMore: hasMore)
        } catch let error as FeedAPIError {
            throw error
        } catch {
            AppLog.error("api.feed", "decode failed: \(error.localizedDescription)")
            throw FeedAPIError.invalidResponse
        }
    }
}
