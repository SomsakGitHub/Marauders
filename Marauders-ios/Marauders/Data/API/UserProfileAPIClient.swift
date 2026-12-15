//
//  UserProfileAPIClient.swift
//  Marauders
//

import Foundation

enum UserProfileAPIError: LocalizedError, Equatable {
    case notAuthenticated
    case notFound
    case handleTaken
    case invalidHandle
    case invalidResponse
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .notAuthenticated:
            return String(localized: "Sign in required")
        case .notFound:
            return String(localized: "Profile not found")
        case .handleTaken:
            return String(localized: "That handle is already taken")
        case .invalidHandle:
            return String(localized: "Handles may use letters, numbers, dots and underscores")
        case .invalidResponse:
            return String(localized: "Invalid server response")
        case .serverError(let code):
            return String(localized: "Server responded with status \(code)")
        }
    }
}

struct UserProfileAPIClient: Sendable {
    private let client: HTTPClient
    private let authorization: APIAuthorization?

    nonisolated init(session: URLSession = .shared, authorization: APIAuthorization? = nil) {
        self.init(client: URLSessionHTTPClient(session: session), authorization: authorization)
    }

    nonisolated init(client: HTTPClient, authorization: APIAuthorization? = nil) {
        self.client = client
        self.authorization = authorization
    }

    func fetchProfile() async throws -> UserProfile {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw UserProfileAPIError.notAuthenticated
        }

        let requestURL = try APIConfiguration.userProfileURL()
        AppLog.info("api.profile", "GET \(requestURL.host ?? "?")/v1/users/me")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        let response = try await client.data(request)
        if response.statusCode == 404 {
            throw UserProfileAPIError.notFound
        }
        guard response.isSuccess else {
            throw UserProfileAPIError.serverError(response.statusCode)
        }

        do {
            return try JSONDecoder().decode(Response.self, from: response.data).profile
        } catch {
            AppLog.error("api.profile", "decode failed: \(error.localizedDescription)")
            throw UserProfileAPIError.invalidResponse
        }
    }

    /// Fetches another user's public profile. No authentication required; a signed-in viewer's session goes along so
    /// the Worker can say whether they follow the account and whether it is their own.
    func fetchPublicProfile(handle: String) async throws -> PublicUserProfile {
        let requestURL = try APIConfiguration.publicUserProfileURL(handle: handle)
        AppLog.info("api.profile", "GET \(requestURL.host ?? "?")/v1/users/<handle>")

        // The Worker rejects a bad session even on this public read, so it is read as a guest instead of failing.
        let bearer = authorization?.bearerAuthorizationHeader()
        let response = try await client.dataFallingBackToGuest(
            Self.publicProfileRequest(url: requestURL, bearer: bearer), logCategory: "api.profile")
        if response.statusCode == 404 {
            throw UserProfileAPIError.notFound
        }
        if response.statusCode == 400 {
            throw UserProfileAPIError.invalidHandle
        }
        guard response.isSuccess else {
            throw UserProfileAPIError.serverError(response.statusCode)
        }

        do {
            return try JSONDecoder().decode(PublicResponse.self, from: response.data).profile
        } catch {
            AppLog.error("api.profile", "decode failed: \(error.localizedDescription)")
            throw UserProfileAPIError.invalidResponse
        }
    }

    private static func publicProfileRequest(url: URL, bearer: String?) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue(bearer, forHTTPHeaderField: "Authorization") }
        request.timeoutInterval = 15
        return request
    }

    /// Updates the signed-in user's public handle and returns the normalized value.
    @discardableResult
    func updateHandle(_ handle: String) async throws -> String {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw UserProfileAPIError.notAuthenticated
        }

        let requestURL = try APIConfiguration.userProfileURL()
        AppLog.info("api.profile", "PATCH \(requestURL.host ?? "?")/v1/users/me")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        request.httpBody = try JSONSerialization.data(withJSONObject: ["handle": handle])

        let response = try await client.data(request)
        switch response.statusCode {
        case 409:
            throw UserProfileAPIError.handleTaken
        case 400:
            throw UserProfileAPIError.invalidHandle
        case 401:
            throw UserProfileAPIError.notAuthenticated
        case 200...299:
            break
        default:
            throw UserProfileAPIError.serverError(response.statusCode)
        }

        struct UpdateResponse: Decodable { let handle: String }
        do {
            return try JSONDecoder().decode(UpdateResponse.self, from: response.data).handle
        } catch {
            throw UserProfileAPIError.invalidResponse
        }
    }

    /// Turns the signed-in user's "ready for sex" status on or off and returns it as the Worker has it afterwards. Only the
    /// status goes, so a handle changed on another device is not undone by an older copy of it. The log never says which
    /// way: the value is the user's own business.
    func setReadyForSex(_ isReady: Bool) async throws -> Bool {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw UserProfileAPIError.notAuthenticated
        }

        let requestURL = try APIConfiguration.userProfileURL()
        AppLog.info("api.profile", "PATCH \(requestURL.host ?? "?")/v1/users/me (status)")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        request.httpBody = try JSONSerialization.data(withJSONObject: ["readyForSex": isReady])

        let response = try await client.data(request)
        switch response.statusCode {
        case 401:
            throw UserProfileAPIError.notAuthenticated
        case 200...299:
            break
        default:
            throw UserProfileAPIError.serverError(response.statusCode)
        }

        struct UpdateResponse: Decodable { let readyForSex: Bool }
        do {
            return try JSONDecoder().decode(UpdateResponse.self, from: response.data).readyForSex
        } catch {
            throw UserProfileAPIError.invalidResponse
        }
    }

    /// Picks the sex the signed-in user's profile shows, or takes it off with nil, and returns it as the Worker has it
    /// afterwards. Only the sex goes, so a handle or a status changed on another device is not undone by an older copy
    /// of it, and nil is sent as a JSON null, because a key that is left out changes nothing. The log never says which
    /// sex: the value is the user's own business.
    func setSex(_ sex: ProfileSex?) async throws -> ProfileSex? {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw UserProfileAPIError.notAuthenticated
        }

        let requestURL = try APIConfiguration.userProfileURL()
        AppLog.info("api.profile", "PATCH \(requestURL.host ?? "?")/v1/users/me (sex)")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15
        let code: Any = sex?.rawValue ?? NSNull()
        request.httpBody = try JSONSerialization.data(withJSONObject: ["sex": code])

        let response = try await client.data(request)
        switch response.statusCode {
        case 401:
            throw UserProfileAPIError.notAuthenticated
        case 200...299:
            break
        default:
            throw UserProfileAPIError.serverError(response.statusCode)
        }

        // A null says the sex was taken off; a missing key says nothing, so it is refused like any answer that cannot
        // be read, and a save never reports a state the Worker did not confirm. (The profile reads still take a
        // missing key for "no sex": a profile with none must load.)
        struct UpdateResponse: Decodable {
            let sex: String?

            private enum CodingKeys: String, CodingKey { case sex }

            init(from decoder: Decoder) throws {
                sex = try decoder.container(keyedBy: CodingKeys.self).decode(String?.self, forKey: .sex)
            }
        }
        do {
            return ProfileSex.decoded(try JSONDecoder().decode(UpdateResponse.self, from: response.data).sex)
        } catch {
            throw UserProfileAPIError.invalidResponse
        }
    }

    func deleteClip(id: UUID) async throws {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw UserProfileAPIError.notAuthenticated
        }

        let requestURL = try APIConfiguration.deleteVideoURL(id: id)
        AppLog.info("api.profile", "DELETE \(requestURL.host ?? "?")/v1/videos/\(id.uuidString)")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        let response = try await client.data(request)
        if response.statusCode == 404 {
            throw UserProfileAPIError.notFound
        }
        guard response.isSuccess else {
            throw UserProfileAPIError.serverError(response.statusCode)
        }
    }

    /// Uploads (or replaces) the signed-in user's avatar; returns the new URL.
    func uploadAvatar(imageData: Data, mimeType: String, filename: String) async throws -> URL {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw UserProfileAPIError.notAuthenticated
        }

        let requestURL = try APIConfiguration.userAvatarURL()
        AppLog.info("api.profile", "POST \(requestURL.host ?? "?")/v1/users/me/avatar bytes=\(imageData.count)")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "POST"
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 60

        let parts: [HTTPMultipartPart] = [
            .file(name: "file", filename: filename, mimeType: mimeType, data: imageData)
        ]
        let response = try await client.upload(request, multipart: parts)
        switch response.statusCode {
        case 401:
            throw UserProfileAPIError.notAuthenticated
        case 400:
            throw UserProfileAPIError.invalidHandle
        case 200...299:
            break
        default:
            throw UserProfileAPIError.serverError(response.statusCode)
        }

        struct AvatarResponse: Decodable { let avatarURL: URL }
        do {
            return try JSONDecoder().decode(AvatarResponse.self, from: response.data).avatarURL
        } catch {
            throw UserProfileAPIError.invalidResponse
        }
    }

    /// Removes the signed-in user's avatar.
    func deleteAvatar() async throws {
        guard let authHeader = authorization?.bearerAuthorizationHeader() else {
            throw UserProfileAPIError.notAuthenticated
        }

        let requestURL = try APIConfiguration.userAvatarURL()
        AppLog.info("api.profile", "DELETE \(requestURL.host ?? "?")/v1/users/me/avatar")

        var request = URLRequest(url: requestURL)
        request.httpMethod = "DELETE"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(authHeader, forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 15

        let response = try await client.data(request)
        switch response.statusCode {
        case 401:
            throw UserProfileAPIError.notAuthenticated
        case 200...299:
            break
        default:
            throw UserProfileAPIError.serverError(response.statusCode)
        }
    }

    private struct Response: Decodable {
        let handle: String?
        let country: String?
        let avatarURL: URL?
        let latitude: Double?
        let longitude: Double?
        let videoCount: Int
        let videos: [FeedVideo]
        let followerCount: Int?
        let followingCount: Int?
        let readyForSex: Bool?
        let sex: String?

        var profile: UserProfile {
            UserProfile(
                handle: handle ?? "@marauders",
                country: country,
                avatarURL: avatarURL,
                latitude: latitude,
                longitude: longitude,
                videoCount: videoCount,
                videos: videos,
                followerCount: followerCount.map { max(0, $0) },
                followingCount: followingCount.map { max(0, $0) },
                readyForSex: readyForSex ?? false,
                sex: ProfileSex.decoded(sex)
            )
        }
    }

    private struct PublicResponse: Decodable {
        let handle: String
        let country: String?
        let avatarURL: URL?
        let videoCount: Int
        let videos: [FeedVideo]
        let followerCount: Int?
        let followingCount: Int?
        let followedByViewer: Bool?
        let followsViewer: Bool?
        let isViewer: Bool?
        let readyForSex: Bool?
        let sex: String?

        var profile: PublicUserProfile {
            PublicUserProfile(
                handle: handle,
                country: country,
                avatarURL: avatarURL,
                videoCount: videoCount,
                videos: videos,
                followerCount: followerCount.map { max(0, $0) },
                followingCount: followingCount.map { max(0, $0) },
                followedByViewer: followedByViewer,
                followsViewer: followsViewer,
                isViewer: isViewer,
                readyForSex: readyForSex ?? false,
                sex: ProfileSex.decoded(sex)
            )
        }
    }
}
