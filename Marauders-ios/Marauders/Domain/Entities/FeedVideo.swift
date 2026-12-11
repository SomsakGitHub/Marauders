//
//  FeedVideo.swift
//  Marauders
//

import Foundation

/// nonisolated, so the upload code that runs off the main actor can hold, compare and decode a clip. Only
/// `dubbingSourceLanguage`, which builds a main-actor dubbing type, stays on the main actor.
nonisolated struct FeedVideo: Identifiable, Hashable, Sendable, Codable {
    let id: UUID
    let streamURL: URL
    let latitude: Double?
    let longitude: Double?
    /// ISO 3166-1 alpha-2 country of the uploader, when known.
    let country: String?
    /// Display handle of the uploader, when known.
    let authorName: String?
    /// Avatar image URL of the uploader, when known.
    let authorAvatarURL: URL?
    /// Caption text shown with the clip, when known.
    let audioAssessment: ClipAudioAssessment?
    let caption: String?
    /// How many viewers like the clip; nil from a Worker or a cached feed that predates likes.
    let likeCount: Int?
    /// Whether the viewer who asked for the feed likes the clip; nil where it was not looked up.
    let likedByViewer: Bool?
    /// How many comments the clip has; nil from a Worker or a cached feed that predates comment counts.
    let commentCount: Int?
    /// Whether the viewer who asked for the feed posted the clip; nil from a Worker or a cached feed that predates follows.
    let postedByViewer: Bool?
    /// Whether the viewer who asked for the feed follows the clip's author; nil where the Worker predates follows.
    let authorFollowedByViewer: Bool?
    /// The photos of a photo post in display order, as `https` URLs; `streamURL` is the first of them.
    /// Nil for a clip, and from a Worker or a cached feed that predates photo posts.
    let photoURLs: [URL]?

    /// A post of photos, shown as a slideshow, not a video. An empty list is not one: the Worker never sends it.
    var isPhotoPost: Bool { photoURLs?.isEmpty == false }

    /// Whether `streamURL` and every photo are `https`. The feed refuses a page that holds anything else.
    var hasSecureMediaURLs: Bool {
        ([streamURL] + (photoURLs ?? [])).allSatisfy { $0.scheme?.lowercased() == "https" }
    }

    /// Music-only advisories keep original playback without an AI generation entry point; a photo post has no audio
    /// at all.
    var allowsAIAudio: Bool { !isPhotoPost && audioAssessment?.content != .music }

    /// The base language code an older clip declares (the uploader's choice, or an upload-time guess).
    /// Nil when nothing is declared, as on every new upload: the viewer's iPhone then works the language out itself.
    var declaredSourceCode: String? {
        audioAssessment?.spokenLanguage?.knownCode?.split(separator: "-").first.map { String($0).lowercased() }
    }

    /// The dubbing source for the declared language; nil when unknown or not supported yet.
    @MainActor var dubbingSourceLanguage: DubbingSourceLanguage? {
        declaredSourceCode.flatMap { DubbingSourceLanguage(code: $0) }
    }

    init(
        id: UUID = UUID(),
        streamURL: URL,
        latitude: Double? = nil,
        longitude: Double? = nil,
        country: String? = nil,
        authorName: String? = nil,
        authorAvatarURL: URL? = nil,
        caption: String? = nil,
        audioAssessment: ClipAudioAssessment? = nil,
        likeCount: Int? = nil,
        likedByViewer: Bool? = nil,
        commentCount: Int? = nil,
        postedByViewer: Bool? = nil,
        authorFollowedByViewer: Bool? = nil,
        photoURLs: [URL]? = nil
    ) {
        self.id = id
        self.streamURL = streamURL
        self.latitude = latitude
        self.longitude = longitude
        self.country = country
        self.authorName = authorName
        self.authorAvatarURL = authorAvatarURL
        self.caption = caption
        self.audioAssessment = audioAssessment
        self.likeCount = likeCount
        self.likedByViewer = likedByViewer
        self.commentCount = commentCount
        self.postedByViewer = postedByViewer
        self.authorFollowedByViewer = authorFollowedByViewer
        self.photoURLs = photoURLs
    }
}
