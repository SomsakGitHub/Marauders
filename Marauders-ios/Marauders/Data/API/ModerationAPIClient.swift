//
//  ModerationAPIClient.swift
//  Marauders
//

import Foundation

/// The three things the Worker does for report and block: take a report, block or unblock an account, and list the
/// accounts the viewer has blocked. All three need a session; without one nothing is sent.
struct ModerationAPIClient: Sendable {
    private let client: HTTPClient
    private let authorization: APIAuthorization?

    nonisolated init(session: URLSession = .shared, authorization: APIAuthorization? = nil) {
        self.init(client: URLSessionHTTPClient(session: session), authorization: authorization)
    }

    nonisolated init(client: HTTPClient, authorization: APIAuthorization? = nil) {
        self.client = client
        self.authorization = authorization
    }

    /// Reports a clip, a comment or a person. The Worker answers 201 for a new report and 200 for a repeat of one the
    /// viewer already made: both mean the report is taken.
    func report(_ submission: ReportSubmission) async throws -> ReportReceipt {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw ModerationError.signInRequired
        }

        let requestURL = try Self.url(path: "v1/reports")
        AppLog.info("api.moderation", "POST \(requestURL.host ?? "?")/v1/reports")

        var request = Self.request(url: requestURL, method: "POST", authHeader: authHeader)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(ReportBody(submission))

        let data = try await send(request)
        return ReportReceipt(blocked: try Self.decodeBlocked(data))
    }

    /// PUT blocks the account, which also ends the follows between the two; DELETE takes the block back. Both are safe to
    /// repeat.
    func setBlocked(_ blocked: Bool, handle: String) async throws {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw ModerationError.signInRequired
        }

        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        let requestURL = try Self.url(path: "v1/users/\(encoded)/block")
        let method = blocked ? "PUT" : "DELETE"
        AppLog.info("api.moderation", "\(method) \(requestURL.host ?? "?")/v1/users/<handle>/block")

        let data = try await send(Self.request(url: requestURL, method: method, authHeader: authHeader))
        // The answer repeats what was asked, so nothing in it is kept; but one that is not the Worker's is not a success.
        _ = try Self.decodeBlocked(data)
    }

    /// The accounts the viewer has blocked, newest block first, in the order the Worker gives them.
    func blockedAccounts() async throws -> [BlockedAccount] {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw ModerationError.signInRequired
        }

        let requestURL = try Self.url(path: "v1/users/me/blocks")
        AppLog.info("api.moderation", "GET \(requestURL.host ?? "?")/v1/users/me/blocks")

        let data = try await send(Self.request(url: requestURL, method: "GET", authHeader: authHeader))
        do {
            return try JSONDecoder().decode(ListResponse.self, from: data).items.map(\.account)
        } catch {
            AppLog.error("api.moderation", "decode failed: \(error.localizedDescription)")
            throw ModerationError.invalidResponse
        }
    }

    /// Sends `request` and gives back the body of a 2xx answer; any other status is the error the person is shown.
    private func send(_ request: URLRequest) async throws -> Data {
        let response = try await client.data(request)
        switch response.statusCode {
        case 401:
            throw ModerationError.signInRequired
        case 404:
            throw ModerationError.notFound
        case 422:
            throw ModerationError.refused
        case 429:
            throw ModerationError.rateLimited
        case 200...299:
            return response.data
        default:
            // A 400 lands here too: the app writes every field itself, so it is a bug or an older Worker.
            throw ModerationError.serverError(response.statusCode)
        }
    }

    /// The answers to a report (`{ reported, blocked }`) and to a block (`{ blocked }`) both say whether a block exists.
    private static func decodeBlocked(_ data: Data) throws -> Bool {
        do {
            return try JSONDecoder().decode(BlockedAnswer.self, from: data).blocked
        } catch {
            AppLog.error("api.moderation", "decode failed: \(error.localizedDescription)")
            throw ModerationError.invalidResponse
        }
    }

    /// `path` is relative to the Worker's origin, formed as `APIConfiguration` forms the other routes.
    private static func url(path: String) throws -> URL {
        let base = try APIConfiguration.apiBaseURL()
        guard let url = URL(string: path, relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    private static func request(url: URL, method: String, authHeader: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        return request
    }

    /// The body of a report, in the Worker's words: `kind` is `clip`, `comment` or `user`, `target` is the id (written
    /// as the comments client writes a clip id) or the handle as given, and `reason` is the Worker's code. A missing
    /// note leaves the key out.
    private struct ReportBody: Encodable {
        let kind: String
        let target: String
        let reason: String
        let note: String?
        let alsoBlock: Bool

        init(_ submission: ReportSubmission) {
            switch submission.target {
            case .clip(let id):
                kind = "clip"
                target = id.uuidString
            case .comment(let id):
                kind = "comment"
                target = id.uuidString
            case .user(let handle):
                kind = "user"
                target = handle
            }
            reason = submission.reason.rawValue
            note = submission.note
            alsoBlock = submission.alsoBlock
        }
    }

    private struct BlockedAnswer: Decodable {
        let blocked: Bool
    }

    private struct ListResponse: Decodable {
        let items: [Item]
    }

    private struct Item: Decodable {
        let handle: String
        let avatarURL: String?

        var account: BlockedAccount {
            BlockedAccount(handle: handle, avatarURL: Self.webAddress(avatarURL))
        }

        /// A picture address the app can load: http or https with a host. Anything else shows the placeholder instead of
        /// failing the list, which would leave the viewer unable to unblock anyone.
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
}
