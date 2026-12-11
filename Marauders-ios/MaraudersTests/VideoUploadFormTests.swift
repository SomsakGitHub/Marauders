//
//  VideoUploadFormTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct VideoUploadFormTests {
    private static let bangkok = ClipLocation(latitude: 13.7563, longitude: 100.5018)!
    private static let speechCheck = ClipAudioAssessment(
        content: .mixed, speechConfidence: 0.8, musicConfidence: 0.7, signal: .detected,
        spokenLanguage: .init(status: "likely", code: "en", confidence: 0.9), sampledSeconds: 3)

    // MARK: parts

    @Test func partsAreLatitudeLongitudeSpeechCheckTrimmedCaptionThenTheFile() throws {
        let clip = URL(fileURLWithPath: "/clips/sunset.mov")

        let parts = Self.recorded(
            VideoUploadForm.parts(
                fileURL: clip,
                mimeType: "video/quicktime",
                clipLocation: Self.bangkok,
                caption: "  Sunset over Bangkok \n",
                audioAssessment: Self.speechCheck
            ))

        #expect(parts.count == 5)
        #expect(parts.first == .field(name: "latitude", value: "13.7563"))
        #expect(parts.dropFirst().first == .field(name: "longitude", value: "100.5018"))
        // The speech check travels as JSON text; its key order is the encoder's, so it is read back, not compared.
        guard parts.count == 5, case .field(name: "audioAssessment", value: let json) = parts[2] else {
            Issue.record("The third part must be the speech check")
            return
        }
        let sent = try JSONDecoder().decode(ClipAudioAssessment.self, from: Data(json.utf8))
        #expect(sent == Self.speechCheck)
        #expect(parts[3] == .field(name: "caption", value: "Sunset over Bangkok"))
        // The clip is named by its URL, never read into the part, and it comes last.
        #expect(parts[4] == .fileAt(name: "file", filename: "sunset.mov", mimeType: "video/quicktime", url: clip))
    }

    @Test func anEmptyCaptionAndNoSpeechCheckAddNoPart() {
        let clip = URL(fileURLWithPath: "/clips/sunset.mp4")

        let parts = Self.recorded(
            VideoUploadForm.parts(
                fileURL: clip,
                mimeType: "video/mp4",
                clipLocation: Self.bangkok,
                caption: " \n\t ",
                audioAssessment: nil
            ))

        #expect(
            parts == [
                .field(name: "latitude", value: "13.7563"),
                .field(name: "longitude", value: "100.5018"),
                .fileAt(name: "file", filename: "sunset.mp4", mimeType: "video/mp4", url: clip),
            ])
    }

    // MARK: validatedSize

    @Test func validatedSizeRefusesAnUnsupportedTypeAnEmptyFileAndAFileOverTheLimit() throws {
        let clip = try TestFixtureFiles.temporaryVideoFile(byteCount: 64)
        let empty = try TestFixtureFiles.temporaryVideoFile(byteCount: 0)
        let atTheLimit = try Self.sparseFile(byteCount: VideoUploadForm.maxUploadBytes)
        let overTheLimit = try Self.sparseFile(byteCount: VideoUploadForm.maxUploadBytes + 1)
        defer { for url in [clip, empty, atTheLimit, overTheLimit] { try? FileManager.default.removeItem(at: url) } }

        // The cap is 100 MiB, and the client that used to own it still reads it from the form.
        #expect(VideoUploadForm.maxUploadBytes == 100 * 1024 * 1024)
        #expect(VideoUploadAPIClient.maxUploadBytes == VideoUploadForm.maxUploadBytes)

        // What passes: both video types, and the answer is the clip's size (the cap itself is not over it).
        #expect(try VideoUploadForm.validatedSize(of: clip, mimeType: "video/mp4") == 64)
        #expect(try VideoUploadForm.validatedSize(of: clip, mimeType: "video/quicktime") == 64)
        #expect(
            try VideoUploadForm.validatedSize(of: atTheLimit, mimeType: "video/mp4") == VideoUploadForm.maxUploadBytes)

        // What does not: any other type (decided before the file is even looked at), an empty file, one byte too many.
        #expect(throws: VideoUploadAPIError.unsupportedFormat) {
            try VideoUploadForm.validatedSize(of: clip, mimeType: "image/jpeg")
        }
        #expect(throws: VideoUploadAPIError.unsupportedFormat) {
            try VideoUploadForm.validatedSize(of: URL(fileURLWithPath: "/clips/gone.mp4"), mimeType: "image/jpeg")
        }
        #expect(throws: VideoUploadAPIError.fileTooLarge) {
            try VideoUploadForm.validatedSize(of: empty, mimeType: "video/mp4")
        }
        #expect(throws: VideoUploadAPIError.fileTooLarge) {
            try VideoUploadForm.validatedSize(of: overTheLimit, mimeType: "video/mp4")
        }
    }

    // MARK: request

    @Test func theRequestCarriesTheBearerTheBoundaryAndALowerCaseKey() throws {
        let key = try #require(UUID(uuidString: "5F3A9C1E-7B2D-4E86-A0C4-D81E92B7F3A6"))

        let uploadURL = try APIConfiguration.videoUploadURL()

        let request = try VideoUploadForm.request(
            authorizationHeader: "Bearer abc.def", boundary: "marauders.boundary.TEST", idempotencyKey: key)

        #expect(request.httpMethod == "POST")
        // Compared as text: `videoUploadURL()` is relative to the base URL, and a request hands back the absolute one.
        #expect(request.url?.absoluteString == uploadURL.absoluteString)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc.def")
        #expect(
            request.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=marauders.boundary.TEST"
        )
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == "5f3a9c1e-7b2d-4e86-a0c4-d81e92b7f3a6")
        #expect(request.timeoutInterval == 300)
    }

    @Test func aRequestWithoutBoundaryOrKeyCarriesNeither() throws {
        let uploadURL = try APIConfiguration.videoUploadURL()

        let request = try VideoUploadForm.request(authorizationHeader: "Bearer abc.def")

        #expect(request.httpMethod == "POST")
        #expect(request.url?.absoluteString == uploadURL.absoluteString)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc.def")
        // The HTTP client adds the multipart type and its own boundary when it sends the parts.
        #expect(request.value(forHTTPHeaderField: "Content-Type") == nil)
        #expect(request.value(forHTTPHeaderField: "Idempotency-Key") == nil)
        #expect(request.timeoutInterval == 300)
    }

    // MARK: decodeItem

    @Test func decodeItemRefusesAStreamUrlThatIsNotHttpsAndABodyThatIsNotAClip() throws {
        let id = try #require(UUID(uuidString: "22222222-2222-2222-2222-222222222222"))

        // What it accepts: the item of an HTTPS answer.
        let item = try VideoUploadForm.decodeItem(
            from: Self.answer(id: id, streamURL: "https://cdn.example.com/v/new.mp4"))
        #expect(item.id == id)
        #expect(item.streamURL.absoluteString == "https://cdn.example.com/v/new.mp4")

        // What it refuses: a stream URL that is not HTTPS, and anything that is not an upload answer.
        let refused = [
            Self.answer(id: id, streamURL: "http://insecure.example.com/v.mp4"),
            Self.answer(id: id, streamURL: "cdn.example.com/v.mp4"),
            Data(#"{"item":{"id":"22222222-2222-2222-2222-222222222222"}}"#.utf8),
            Data(#"{"error":"Upload failed"}"#.utf8),
            Data("not json".utf8),
            Data(),
        ]
        for body in refused {
            #expect(throws: VideoUploadAPIError.invalidResponse) {
                try VideoUploadForm.decodeItem(from: body)
            }
        }
    }

    // MARK: serverMessage

    @Test func serverMessageReadsTheErrorField() {
        #expect(
            VideoUploadForm.serverMessage(from: Data(#"{"error":"File exceeds allowed size"}"#.utf8))
                == "File exceeds allowed size")
        #expect(VideoUploadForm.serverMessage(from: Data(#"{"message":"File exceeds allowed size"}"#.utf8)) == nil)
        #expect(VideoUploadForm.serverMessage(from: Data(#"{"error":413}"#.utf8)) == nil)
        #expect(VideoUploadForm.serverMessage(from: Data("not json".utf8)) == nil)
        #expect(VideoUploadForm.serverMessage(from: Data()) == nil)
    }

    // MARK: photo parts

    /// The photos are given out of order and out of their folders, so a form that sorted them, or named them by
    /// anything but their own file name, would show.
    @Test func photoPartsAreLatitudeLongitudeTrimmedCaptionThenEachPhotoInOrder() {
        let photos = [
            URL(fileURLWithPath: "/photos/b/IMG_0002.jpg"),
            URL(fileURLWithPath: "/photos/a/IMG_0001.jpg"),
            URL(fileURLWithPath: "/photos/c/IMG_0003.jpg"),
        ]

        let parts = Self.recorded(
            VideoUploadForm.photoParts(
                photoFiles: photos, clipLocation: Self.bangkok, caption: "  Sunset over Bangkok \n"))

        #expect(
            parts == [
                .field(name: "latitude", value: "13.7563"),
                .field(name: "longitude", value: "100.5018"),
                .field(name: "caption", value: "Sunset over Bangkok"),
                .fileAt(name: "photo", filename: "IMG_0002.jpg", mimeType: "image/jpeg", url: photos[0]),
                .fileAt(name: "photo", filename: "IMG_0001.jpg", mimeType: "image/jpeg", url: photos[1]),
                .fileAt(name: "photo", filename: "IMG_0003.jpg", mimeType: "image/jpeg", url: photos[2]),
            ])

        // A caption that is only blank is empty once trimmed, and adds no part.
        let uncaptioned = Self.recorded(
            VideoUploadForm.photoParts(photoFiles: photos, clipLocation: Self.bangkok, caption: " \n\t "))
        #expect(
            uncaptioned == [
                .field(name: "latitude", value: "13.7563"),
                .field(name: "longitude", value: "100.5018"),
                .fileAt(name: "photo", filename: "IMG_0002.jpg", mimeType: "image/jpeg", url: photos[0]),
                .fileAt(name: "photo", filename: "IMG_0001.jpg", mimeType: "image/jpeg", url: photos[1]),
                .fileAt(name: "photo", filename: "IMG_0003.jpg", mimeType: "image/jpeg", url: photos[2]),
            ])

        // A post of photos has no clip and no speech check to send.
        for sent in [parts, uncaptioned] {
            #expect(!Self.names(of: sent).contains("file"))
            #expect(!Self.names(of: sent).contains("audioAssessment"))
        }
    }

    @Test func partsForARequestAreTheClipPartsForAClip() throws {
        let clip = URL(fileURLWithPath: "/clips/sunset.mov")
        let caption = "  Sunset over Bangkok \n"

        // Without a speech check the two are the same, part for part.
        let plain = ClipUploadRequest(
            fileURL: clip, mimeType: "video/quicktime", clipLocation: Self.bangkok, caption: caption,
            audioAssessment: nil)
        #expect(
            Self.recorded(VideoUploadForm.parts(for: plain))
                == Self.recorded(
                    VideoUploadForm.parts(
                        fileURL: clip, mimeType: "video/quicktime", clipLocation: Self.bangkok, caption: caption,
                        audioAssessment: nil)))

        // With one, the request hands it on: the form writes it as JSON text, which is read back, not compared.
        let checked = ClipUploadRequest(
            fileURL: clip, mimeType: "video/quicktime", clipLocation: Self.bangkok, caption: caption,
            audioAssessment: Self.speechCheck)
        let parts = Self.recorded(VideoUploadForm.parts(for: checked))
        #expect(Self.names(of: parts) == ["latitude", "longitude", "audioAssessment", "caption", "file"])
        guard case .field(name: "audioAssessment", value: let json) = parts[2] else {
            Issue.record("The third part must be the speech check")
            return
        }
        #expect(try JSONDecoder().decode(ClipAudioAssessment.self, from: Data(json.utf8)) == Self.speechCheck)
        #expect(parts[4] == .fileAt(name: "file", filename: "sunset.mov", mimeType: "video/quicktime", url: clip))
    }

    @Test func partsForAPhotoRequestAreThePhotoParts() {
        let photos = [URL(fileURLWithPath: "/photos/IMG_0002.jpg"), URL(fileURLWithPath: "/photos/IMG_0001.jpg")]
        let request = ClipUploadRequest(photoFiles: photos, clipLocation: Self.bangkok, caption: "Sunset over Bangkok")

        #expect(
            Self.recorded(VideoUploadForm.parts(for: request))
                == Self.recorded(
                    VideoUploadForm.photoParts(
                        photoFiles: photos, clipLocation: Self.bangkok, caption: "Sunset over Bangkok")))
    }

    // MARK: validatedSize of photos

    @Test(arguments: 1...10)
    func oneToTenJpegsWithinTheLimitsAreValidAndTheSizeIsTheSum(count: Int) throws {
        // A different size for each, so a total that counted one of them twice, or left one out, would show.
        let photos = try (1...count).map { try Self.sparseJPEG(byteCount: Int64(1_000 * $0)) }
        defer { for url in photos { try? FileManager.default.removeItem(at: url) } }
        let total = Int64(1_000 * (1...count).reduce(0, +))

        #expect(try VideoUploadForm.validatedSize(ofPhotos: photos) == total)
        #expect(
            try VideoUploadForm.validatedSize(
                of: ClipUploadRequest(photoFiles: photos, clipLocation: Self.bangkok, caption: "")) == total)
    }

    @Test func noPhotosAndElevenPhotosAreRefused() throws {
        // Eleven photos that are each fine: it is their number that is refused, and ten of them are not.
        let eleven = try (1...11).map { _ in try Self.sparseJPEG(byteCount: 1_000) }
        defer { for url in eleven { try? FileManager.default.removeItem(at: url) } }

        #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try VideoUploadForm.validatedSize(ofPhotos: [])
        }
        #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try VideoUploadForm.validatedSize(ofPhotos: eleven)
        }
        #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try VideoUploadForm.validatedSize(
                of: ClipUploadRequest(photoFiles: eleven, clipLocation: Self.bangkok, caption: ""))
        }
        #expect(try VideoUploadForm.validatedSize(ofPhotos: Array(eleven.prefix(10))) == 10_000)
    }

    @Test func theBytesDecideWhetherAFileIsAJpeg() throws {
        let pngNamedJpg = try Self.file(
            holding: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] + [UInt8](repeating: 0, count: 92),
            fileExtension: "jpg")
        let jpegNamedPng = try Self.sparseJPEG(byteCount: 100, fileExtension: "png")
        let empty = try Self.file(holding: [], fileExtension: "jpg")
        // Two of the three bytes are not enough, and neither is a third byte that is wrong.
        let tooShort = try Self.file(holding: [0xFF, 0xD8], fileExtension: "jpg")
        let wrongThird = try Self.file(holding: [0xFF, 0xD8, 0xFE, 0x00], fileExtension: "jpg")
        let files = [pngNamedJpg, jpegNamedPng, empty, tooShort, wrongThird]
        defer { for url in files { try? FileManager.default.removeItem(at: url) } }

        #expect(try VideoUploadForm.validatedSize(ofPhotos: [jpegNamedPng]) == 100)
        for refused in [pngNamedJpg, empty, tooShort, wrongThird] {
            #expect(throws: VideoUploadAPIError.invalidPhotos, "\(refused.lastPathComponent)") {
                try VideoUploadForm.validatedSize(ofPhotos: [refused])
            }
        }
        // One file that is not a JPEG refuses the whole post, wherever it stands among good ones.
        #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try VideoUploadForm.validatedSize(ofPhotos: [jpegNamedPng, pngNamedJpg, jpegNamedPng])
        }
    }

    @Test func theLimitsAreExactlyEightMegabytesAPhotoAndFortyAPost() throws {
        let mebibyte: Int64 = 1_024 * 1_024
        #expect(VideoUploadForm.maxPhotoBytes == 8 * 1024 * 1024)
        #expect(VideoUploadForm.maxPhotoPostBytes == 40 * 1024 * 1024)

        var made: [URL] = []
        defer { for url in made { try? FileManager.default.removeItem(at: url) } }
        /// A post of photos of these sizes, each of them a sparse file that begins like a JPEG.
        func post(_ sizes: [Int64]) throws -> [URL] {
            let photos = try sizes.map { try Self.sparseJPEG(byteCount: $0) }
            made += photos
            return photos
        }

        // One photo: 8 MiB is the most.
        let atTheLimit = try post([8 * mebibyte])
        let overTheLimit = try post([8 * mebibyte + 1])
        #expect(try VideoUploadForm.validatedSize(ofPhotos: atTheLimit) == 8 * mebibyte)
        #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try VideoUploadForm.validatedSize(ofPhotos: overTheLimit)
        }

        // One post: 40 MiB is the most, however many photos make it, and every photo is within its own limit.
        let exactlyFortyMebibytes = [8, 8, 8, 8, 4, 4].map { $0 * mebibyte }
        let oneByteMore = Array(exactlyFortyMebibytes.dropLast()) + [4 * mebibyte + 1]
        let five = try post([Int64](repeating: 8 * mebibyte, count: 5))
        let six = try post(exactlyFortyMebibytes)
        let sixAndOneByte = try post(oneByteMore)
        let sixOfSeven = try post([Int64](repeating: 7 * mebibyte, count: 6))
        #expect(try VideoUploadForm.validatedSize(ofPhotos: five) == 40 * mebibyte)
        #expect(try VideoUploadForm.validatedSize(ofPhotos: six) == 40 * mebibyte)
        #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try VideoUploadForm.validatedSize(ofPhotos: sixAndOneByte)
        }
        #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try VideoUploadForm.validatedSize(ofPhotos: sixOfSeven)
        }
    }

    /// Not a refusal of the post: the file system's own error, which the viewer is shown as it is.
    @Test func aPhotoThatCannotBeReadThrowsTheFileSystemsOwnError() {
        let gone = URL(fileURLWithPath: "/photos/gone.jpg")

        do {
            _ = try VideoUploadForm.validatedSize(ofPhotos: [gone])
            Issue.record("A photo that is not there must throw")
        } catch let refused as VideoUploadAPIError {
            Issue.record("Expected the file system's error, not \(refused)")
        } catch {
            #expect((error as NSError).domain == NSCocoaErrorDomain)
        }
    }

    @Test func theSizeOfAClipRequestIsTheClipsOwn() throws {
        let clip = try TestFixtureFiles.temporaryVideoFile(byteCount: 64)
        defer { try? FileManager.default.removeItem(at: clip) }

        let mp4 = ClipUploadRequest(
            fileURL: clip, mimeType: "video/mp4", clipLocation: Self.bangkok, caption: "", audioAssessment: nil)
        let jpeg = ClipUploadRequest(
            fileURL: clip, mimeType: "image/jpeg", clipLocation: Self.bangkok, caption: "", audioAssessment: nil)

        #expect(try VideoUploadForm.validatedSize(of: mp4) == 64)
        #expect(throws: VideoUploadAPIError.unsupportedFormat) {
            try VideoUploadForm.validatedSize(of: jpeg)
        }
    }

    @Test func theRefusalOfAPhotoPostSaysWhatAPostMayHold() {
        #expect(
            VideoUploadAPIError.invalidPhotos.errorDescription
                == "Photos must be JPEG files, at most 10, 8 MB each and 40 MB in all")
    }

    // MARK: decodeItem of a photo post

    @Test func anAnswerWithAnInsecurePhotoIsRefused() throws {
        let id = try #require(UUID(uuidString: "33333333-3333-3333-3333-333333333333"))
        let first = "https://cdn.example.com/p/1.jpg"
        let second = "https://cdn.example.com/p/2.jpg"

        // What it accepts: every photo, and the stream URL, over HTTPS; the photos come back in order.
        let post = try VideoUploadForm.decodeItem(
            from: UploaderKit.answer(id: id, streamURL: first, photoURLs: [first, second]))
        #expect(post.id == id)
        #expect(post.photoURLs == [URL(string: first), URL(string: second)].compactMap { $0 })
        #expect(post.isPhotoPost)

        // What it refuses: one photo that is not HTTPS, wherever it stands, or a stream URL that is not.
        let refused = [
            UploaderKit.answer(id: id, streamURL: first, photoURLs: [first, "http://cdn.example.com/p/2.jpg"]),
            UploaderKit.answer(id: id, streamURL: first, photoURLs: ["http://cdn.example.com/p/1.jpg", second]),
            UploaderKit.answer(id: id, streamURL: "http://cdn.example.com/p/1.jpg", photoURLs: [first, second]),
        ]
        for body in refused {
            #expect(throws: VideoUploadAPIError.invalidResponse) {
                try VideoUploadForm.decodeItem(from: body)
            }
        }

        // The answer of a clip still decodes, and still holds no photos.
        let clip = try VideoUploadForm.decodeItem(from: UploaderKit.answer(id: id))
        #expect(clip.id == id)
        #expect(clip.photoURLs == nil)
        #expect(!clip.isPhotoPost)
    }
}

// MARK: - Helpers

extension VideoUploadFormTests {
    /// `HTTPMultipartPart` cannot be compared, so a test reads it through `RecordingTransport.RecordedPart`, its twin.
    fileprivate static func recorded(_ parts: [HTTPMultipartPart]) -> [RecordingTransport.RecordedPart] {
        parts.map { part in
            switch part {
            case .field(let name, let value):
                return .field(name: name, value: value)
            case .file(let name, let filename, let mimeType, let data):
                return .file(name: name, filename: filename, mimeType: mimeType, data: data)
            case .fileAt(let name, let filename, let mimeType, let url):
                return .fileAt(name: name, filename: filename, mimeType: mimeType, url: url)
            }
        }
    }

    /// A file that reads as `byteCount` bytes and takes no disk space: the file system fills the gap with zeros.
    fileprivate static func sparseFile(byteCount: Int64) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: UUID().uuidString)
            .appendingPathExtension("mp4")
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(byteCount))
        return url
    }

    /// What the Worker answers to an upload: `{"item": {"id": ..., "streamURL": ...}}`.
    fileprivate static func answer(id: UUID, streamURL: String) -> Data {
        let payload: [String: Any] = ["item": ["id": id.uuidString, "streamURL": streamURL]]
        return try! JSONSerialization.data(withJSONObject: payload)
    }

    /// A file that begins with the three bytes every JPEG begins with and reads as `byteCount` bytes in all, taking no
    /// disk space beyond them: the three bytes are written first, and the file is then stretched, so the file system
    /// fills the gap with zeros. (A `byteCount` below 3 cuts the three bytes short, as it cuts any file.)
    fileprivate static func sparseJPEG(byteCount: Int64, fileExtension: String = "jpg") throws -> URL {
        let url = try file(holding: [0xFF, 0xD8, 0xFF], fileExtension: fileExtension)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(byteCount))
        return url
    }

    /// A new file in the temporary folder that holds exactly `bytes`.
    fileprivate static func file(holding bytes: [UInt8], fileExtension: String) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: UUID().uuidString)
            .appendingPathExtension(fileExtension)
        try Data(bytes).write(to: url)
        return url
    }

    /// The name of each part, in order.
    fileprivate static func names(of parts: [RecordingTransport.RecordedPart]) -> [String] {
        parts.map { part in
            switch part {
            case .field(let name, _), .file(let name, _, _, _), .fileAt(let name, _, _, _):
                return name
            }
        }
    }
}
