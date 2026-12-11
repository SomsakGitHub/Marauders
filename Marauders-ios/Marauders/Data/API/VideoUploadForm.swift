//
//  VideoUploadForm.swift
//  Marauders
//

import Foundation

/// The form of `POST /v1/videos`. The background uploader is how the app sends a clip; the foreground
/// `VideoUploadAPIClient` uses the same form but is wired to nothing, and stays in the code until the owner removes it.
/// What a clip, or the photos of a post, must be to go out, the parts of the form, the request that carries them, and
/// how the Worker's answer is read are written once, here.
///
/// nonisolated, so the background uploader can use the form off the main actor. Only `request` stays on the main actor:
/// it reads `APIConfiguration`, which logs through the main-actor `AppLog`.
nonisolated enum VideoUploadForm {
    /// The Worker's limit for one clip: 100 MiB.
    static let maxUploadBytes: Int64 = 100 * 1024 * 1024
    /// The Worker's limit for one photo: 8 MiB.
    static let maxPhotoBytes: Int64 = 8 * 1024 * 1024
    /// The Worker's limit for all the photos of one post together: 40 MiB.
    static let maxPhotoPostBytes: Int64 = 40 * 1024 * 1024

    /// The size of the clip at `fileURL` in bytes, once the clip is known to be fit to upload: an MP4 or a QuickTime
    /// movie that is not empty and not over `maxUploadBytes`. The type is judged first, before the file is looked at.
    ///
    /// - Throws: `VideoUploadAPIError.unsupportedFormat`, `VideoUploadAPIError.fileTooLarge` (also for an empty file), or
    ///   the file system's own error when the file cannot be read.
    static func validatedSize(of fileURL: URL, mimeType: String) throws -> Int64 {
        guard mimeType == "video/mp4" || mimeType == "video/quicktime" else {
            throw VideoUploadAPIError.unsupportedFormat
        }

        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        guard fileSize > 0, fileSize <= maxUploadBytes else {
            throw VideoUploadAPIError.fileTooLarge
        }
        return fileSize
    }

    /// The size in bytes of what `request` carries, once it is known to be fit to upload: a clip's is what
    /// `validatedSize(of:mimeType:)` says, and a post of photos' is what `validatedSize(ofPhotos:)` says, their total.
    static func validatedSize(of request: ClipUploadRequest) throws -> Int64 {
        switch request.media {
        case .clip(let fileURL, let mimeType):
            return try validatedSize(of: fileURL, mimeType: mimeType)
        case .photos(let photoFiles):
            return try validatedSize(ofPhotos: photoFiles)
        }
    }

    /// The total size in bytes of the photos at `files`, once they are known to be fit to upload: from one to
    /// `ClipUploadRequest.maxPhotos` files, each not empty and not over `maxPhotoBytes`, each beginning with the three
    /// bytes of a JPEG (`FF D8 FF`, whatever the file is named or says it is), and together not over
    /// `maxPhotoPostBytes`.
    ///
    /// - Throws: `VideoUploadAPIError.invalidPhotos`, or the file system's own error when a file cannot be read.
    static func validatedSize(ofPhotos files: [URL]) throws -> Int64 {
        guard (1...ClipUploadRequest.maxPhotos).contains(files.count) else {
            throw VideoUploadAPIError.invalidPhotos
        }

        var total: Int64 = 0
        for file in files {
            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            let fileSize = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            guard fileSize > 0, fileSize <= maxPhotoBytes, try beginsLikeAJPEG(file) else {
                throw VideoUploadAPIError.invalidPhotos
            }
            total += fileSize
        }
        guard total <= maxPhotoPostBytes else {
            throw VideoUploadAPIError.invalidPhotos
        }
        return total
    }

    /// Whether the file at `url` begins with the three bytes every JPEG begins with: `FF D8 FF`.
    private static func beginsLikeAJPEG(_ url: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: 3) == Data([0xFF, 0xD8, 0xFF])
    }

    /// The parts of the form, in the order the Worker is sent them: the clip's latitude and longitude, the speech check
    /// when there is one, the trimmed caption when it is not empty, and the clip itself last.
    static func parts(
        fileURL: URL,
        mimeType: String,
        clipLocation: ClipLocation,
        caption: String,
        audioAssessment: ClipAudioAssessment?
    ) -> [HTTPMultipartPart] {
        var parts: [HTTPMultipartPart] = [
            .field(name: "latitude", value: String(clipLocation.latitude)),
            .field(name: "longitude", value: String(clipLocation.longitude)),
        ]
        if let audioAssessment, let data = try? JSONEncoder().encode(audioAssessment),
            let json = String(data: data, encoding: .utf8)
        {
            parts.append(.field(name: "audioAssessment", value: json))
        }
        let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCaption.isEmpty {
            parts.append(.field(name: "caption", value: trimmedCaption))
        }
        // The clip is copied from disk into the body when the body is written, never read into memory here.
        parts.append(.fileAt(name: "file", filename: fileURL.lastPathComponent, mimeType: mimeType, url: fileURL))
        return parts
    }

    /// The parts of the form for `request`: the clip's, as `parts(fileURL:…)` writes them, or the photos', as
    /// `photoParts` writes them.
    static func parts(for request: ClipUploadRequest) -> [HTTPMultipartPart] {
        switch request.media {
        case .clip(let fileURL, let mimeType):
            return parts(
                fileURL: fileURL, mimeType: mimeType, clipLocation: request.clipLocation, caption: request.caption,
                audioAssessment: request.audioAssessment)
        case .photos(let photoFiles):
            return photoParts(photoFiles: photoFiles, clipLocation: request.clipLocation, caption: request.caption)
        }
    }

    /// The parts of the form of a post of photos, in the order the Worker is sent them: the latitude and longitude, the
    /// trimmed caption when it is not empty, and then each photo, named `photo`, in display order. A post holds photos
    /// or a clip, so there is no `file` and no speech check.
    static func photoParts(photoFiles: [URL], clipLocation: ClipLocation, caption: String) -> [HTTPMultipartPart] {
        var parts: [HTTPMultipartPart] = [
            .field(name: "latitude", value: String(clipLocation.latitude)),
            .field(name: "longitude", value: String(clipLocation.longitude)),
        ]
        let trimmedCaption = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCaption.isEmpty {
            parts.append(.field(name: "caption", value: trimmedCaption))
        }
        // Each photo is copied from disk into the body when the body is written, never read into memory here.
        for photo in photoFiles {
            parts.append(.fileAt(name: "photo", filename: photo.lastPathComponent, mimeType: "image/jpeg", url: photo))
        }
        return parts
    }

    /// The request that carries the form: a POST to the Worker's upload URL with the bearer and a timeout of 300 seconds.
    ///
    /// - Parameters:
    ///   - boundary: The boundary of a multipart body that is written ahead of the request, as the background uploader
    ///     does. Without one the request has no `Content-Type`, because the HTTP client sets it, with a boundary of its
    ///     own, when it writes the body.
    ///   - idempotencyKey: Lets the Worker know a repeat of an upload from the first one, so it answers with the clip it
    ///     already stored instead of making a second one. Sent in lower case, as the Worker keeps it.
    @MainActor
    static func request(
        authorizationHeader: String,
        boundary: String? = nil,
        idempotencyKey: UUID? = nil
    ) throws -> URLRequest {
        var request = URLRequest(url: try APIConfiguration.videoUploadURL())
        request.httpMethod = "POST"
        request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
        if let boundary {
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        }
        if let idempotencyKey {
            request.setValue(idempotencyKey.uuidString.lowercased(), forHTTPHeaderField: "Idempotency-Key")
        }
        request.timeoutInterval = 300
        return request
    }

    /// The clip, or the post of photos, a successful answer holds.
    ///
    /// - Throws: `VideoUploadAPIError.invalidResponse` when the body is not an upload answer, or its stream URL or any
    ///   of its photos is not HTTPS.
    static func decodeItem(from data: Data) throws -> FeedVideo {
        do {
            let decoded = try JSONDecoder().decode(VideoUploadAPIResponse.self, from: data)
            guard decoded.item.hasSecureMediaURLs else {
                throw VideoUploadAPIError.invalidResponse
            }
            return decoded.item
        } catch {
            throw VideoUploadAPIError.invalidResponse
        }
    }

    /// The text of the `error` field of the Worker's answer to a refused upload; nil when the body has none.
    static func serverMessage(from data: Data) -> String? {
        struct ErrorBody: Decodable {
            let error: String
        }
        return (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
    }
}
