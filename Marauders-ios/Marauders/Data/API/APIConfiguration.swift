//
//  APIConfiguration.swift
//  Marauders
//

import Foundation

enum APIConfiguration {
    private static let feedLimitDefault = 20
    private static let feedLimitMax = 50
    /// The Worker's `COMMENT_LIMIT_MAX`.
    private static let commentLimitMax = 50
    /// The Worker's `FEED_LIMIT_MAX`, which the follower and following lists share.
    private static let followListLimitMax = 50
    /// The Worker's `CHAT_PAGE_MAX`.
    private static let chatPageLimitMax = 50

    /// HTTPS origin of the Worker (no trailing slash), from `APIBaseURL`: the `MARAUDERS_API_BASE_URL` key of
    /// Info.plist (production in a Release build and, while there is one backend, in a Debug build too), or in a Debug
    /// build an environment variable of that name. Logs the host and the source on every use, which every request goes
    /// through.
    static func apiBaseURL() throws -> URL {
        do {
            let base = try APIBaseURL.resolved()
            AppLog.info("config", "api base host=\(base.summary)")
            return base.url
        } catch APIConfigurationError.missingBaseURL {
            AppLog.error("config", "\(APIBaseURL.configKey) missing (Info.plist)")
            throw APIConfigurationError.missingBaseURL
        } catch {
            AppLog.error("config", "\(APIBaseURL.configKey) is not an https URL without a path")
            throw error
        }
    }

    /// The feed's request. `seed` is the launch's ranking seed (the Worker shuffles the feed by it); it is sent on the
    /// feed only, because the map's pins stay newest first.
    static func feedRequestURL(
        limit: Int = feedLimitDefault,
        cursor: UUID? = nil,
        country: String? = nil,
        forMap: Bool = false,
        seed: UInt32? = nil
    ) throws -> URL {
        guard limit >= 1, limit <= feedLimitMax else {
            throw FeedAPIError.invalidLimit
        }

        let base = try apiBaseURL()
        var components = URLComponents(
            url: base.appending(path: forMap ? "v1/map/clips" : "v1/feed"), resolvingAgainstBaseURL: false)
        var queryItems = [URLQueryItem(name: "limit", value: String(limit))]
        if let cursor {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor.uuidString))
        }
        if let country, !country.isEmpty {
            queryItems.append(URLQueryItem(name: "country", value: country.uppercased()))
        }
        if let seed, !forMap {
            queryItems.append(URLQueryItem(name: "seed", value: String(seed)))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    static func videoUploadURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/videos", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    // The auth routes (`v1/auth/apple`, `/refresh`, `/signout`, `/dev`) are formed by the session module from
    // `apiBaseURL()`: see `AuthModuleBridge` and `Packages/MaraudersAuth`.

    static func userLocationURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/users/me/location", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    static func userProfileURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/users/me", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// Signed-in user's avatar upload/delete endpoint.
    static func userAvatarURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/users/me/avatar", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// Public profile for a `@handle` (no authentication required).
    static func publicUserProfileURL(handle: String) throws -> URL {
        let base = try apiBaseURL()
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard let url = URL(string: "v1/users/\(encoded)", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// Where the viewer's mutual followers who share their location were last (GET, Bearer).
    static func friendLocationsURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/users/me/friend-locations", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// Everyone who agreed that admins see their location (GET, Bearer; an admin's session only).
    static func adminUserLocationsURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/admin/user-locations", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The viewer's location sharing switch (PUT `{ enabled, adminConsent? }`, Bearer).
    static func locationSharingURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/users/me/location-sharing", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The viewer's iPhone for push notifications: PUT `{ token, environment }` registers its device token, DELETE
    /// `{ token }` removes it (Bearer).
    static func pushDeviceURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/users/me/push-device", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The viewer's follow of the account with `handle`: PUT follows it, DELETE stops following it.
    static func followURL(handle: String) throws -> URL {
        let base = try apiBaseURL()
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard let url = URL(string: "v1/users/\(encoded)/follow", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The accounts that follow `handle` (`.followers`) or that it follows (`.following`): GET, newest first (`limit`,
    /// `cursor`), signed-in viewers only.
    static func followListURL(handle: String, kind: FollowListKind, cursor: String? = nil, limit: Int? = nil) throws
        -> URL
    {
        let base = try apiBaseURL()
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard
            let pathURL = URL(string: "v1/users/\(encoded)/\(kind.rawValue)", relativeTo: base),
            var components = URLComponents(url: pathURL, resolvingAgainstBaseURL: true)
        else {
            throw APIConfigurationError.invalidBaseURL
        }
        var queryItems: [URLQueryItem] = []
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(min(max(limit, 1), followListLimitMax))))
        }
        if let cursor {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor))
        }
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components.url else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    static func deleteVideoURL(id: UUID) throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/videos/\(id.uuidString)", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// A clip's comments: GET lists them newest first (`limit`, `cursor`), POST adds one.
    static func commentsURL(videoID: UUID, limit: Int? = nil, cursor: UUID? = nil) throws -> URL {
        let base = try apiBaseURL()
        var components = URLComponents(
            url: base.appending(path: "v1/videos/\(videoID.uuidString)/comments"),
            resolvingAgainstBaseURL: false
        )
        var queryItems: [URLQueryItem] = []
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(min(max(limit, 1), commentLimitMax))))
        }
        if let cursor {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor.uuidString))
        }
        components?.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components?.url else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// One comment, for DELETE by its author or the clip's owner.
    static func commentURL(videoID: UUID, commentID: UUID) throws -> URL {
        let base = try apiBaseURL()
        guard
            let url = URL(
                string: "v1/videos/\(videoID.uuidString)/comments/\(commentID.uuidString)",
                relativeTo: base
            )
        else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The viewer's like on a clip: PUT adds it, DELETE takes it back.
    static func likeURL(videoID: UUID) throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/videos/\(videoID.uuidString)/like", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The viewer's conversations, newest first (GET, Bearer).
    static func chatsURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/chats", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// How many conversations are unread (GET, Bearer).
    static func chatUnreadURL() throws -> URL {
        let base = try apiBaseURL()
        guard let url = URL(string: "v1/chats/unread", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The messages of the conversation with `handle`: GET lists them newest first (`limit`, and `before` to page back to
    /// older ones or `after` to ask for newer ones, never both), POST adds one. Both need a session.
    static func chatMessagesURL(handle: String, limit: Int? = nil, before: UUID? = nil, after: UUID? = nil) throws
        -> URL
    {
        let base = try apiBaseURL()
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard
            let pathURL = URL(string: "v1/chats/\(encoded)/messages", relativeTo: base),
            var components = URLComponents(url: pathURL, resolvingAgainstBaseURL: true)
        else {
            throw APIConfigurationError.invalidBaseURL
        }
        var queryItems: [URLQueryItem] = []
        if let limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(min(max(limit, 1), chatPageLimitMax))))
        }
        if let before {
            queryItems.append(URLQueryItem(name: "before", value: before.uuidString))
        }
        if let after {
            queryItems.append(URLQueryItem(name: "after", value: after.uuidString))
        }
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components.url else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The viewer has read the conversation with `handle` (POST `{ throughMessageId }`, Bearer).
    static func chatReadURL(handle: String) throws -> URL {
        let base = try apiBaseURL()
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard let url = URL(string: "v1/chats/\(encoded)/read", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// A voice message to the conversation with `handle` (POST, multipart, Bearer).
    static func chatVoiceURL(handle: String) throws -> URL {
        let base = try apiBaseURL()
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard let url = URL(string: "v1/chats/\(encoded)/voice", relativeTo: base) else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }

    /// The audio of the voice message `messageID` of the conversation with `handle` (GET, Bearer).
    static func chatAudioURL(handle: String, messageID: UUID) throws -> URL {
        let base = try apiBaseURL()
        let encoded = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle
        guard let url = URL(string: "v1/chats/\(encoded)/messages/\(messageID.uuidString)/audio", relativeTo: base)
        else {
            throw APIConfigurationError.invalidBaseURL
        }
        return url
    }
}
