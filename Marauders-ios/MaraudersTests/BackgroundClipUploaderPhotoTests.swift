//
//  BackgroundClipUploaderPhotoTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders
@testable import MaraudersAuth

/// How `BackgroundClipUploader` takes a post of photos on: the same slot, body, record, key and retry as a clip, with a
/// body of photo parts. Events are applied with `apply(_:)` directly, as in `BackgroundClipUploaderStartTests`.
///
/// The body of a photo post holds raw JPEG bytes, which are not UTF-8, so it is searched as bytes, never read as text.
struct BackgroundClipUploaderPhotoTests {
    /// The margin the stager keeps free beyond the media's own size: 50 MiB.
    private static let freeSpaceMargin: Int64 = 52_428_800

    /// How many times `needle` is in `body`.
    private static func count(of needle: String, in body: Data) -> Int {
        let bytes = Data(needle.utf8)
        var found = 0
        var from = body.startIndex
        while let range = body.range(of: bytes, in: from..<body.endIndex) {
            found += 1
            from = range.upperBound
        }
        return found
    }

    /// Where photo number `number` of `UploaderKit.photoRequest` starts in `body`: `FF D8 FF`, then the byte `number`.
    private static func offset(ofPhoto number: UInt8, in body: Data) -> Int? {
        body.range(of: Data([0xFF, 0xD8, 0xFF, number]))?.lowerBound
    }

    // MARK: start

    @Test func aPhotoPostIsStagedAsPhotoPartsInOrderAndNoFilePart() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }

        try await kit.uploader.start(kit.photoRequest(count: 3))

        let records = kit.store.records()
        #expect(records.count == 1)
        let record = try #require(records.first)
        #expect(record.state == .uploading(fraction: 0, refreshedOnce: false))
        #expect(kit.session.submissions.count == 1)
        let submission = try #require(kit.session.submissions.first)
        #expect(submission.recordID == record.id)
        #expect(submission.bodyFile == kit.store.bodyURL(id: record.id))
        #expect(submission.expectedBytes == record.byteCount)

        let body = try Data(contentsOf: submission.bodyFile)
        #expect(Int64(body.count) == record.byteCount)
        #expect(Self.count(of: "name=\"photo\"", in: body) == 3)
        #expect(Self.count(of: "Content-Type: image/jpeg", in: body) == 3)
        #expect(Self.count(of: "name=\"file\"", in: body) == 0)
        #expect(Self.count(of: "name=\"audioAssessment\"", in: body) == 0)
        #expect(Self.count(of: "name=\"latitude\"", in: body) == 1)
        #expect(Self.count(of: "name=\"longitude\"", in: body) == 1)
        #expect(Self.count(of: "name=\"caption\"", in: body) == 1)

        // The three photos are in the body, in the order they were given: each is found by its first four bytes.
        let offsets = [1, 2, 3].compactMap { Self.offset(ofPhoto: $0, in: body) }
        #expect(offsets.count == 3)
        #expect(zip(offsets, offsets.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test func theFreeSpaceCheckTakesThePhotosTotal() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        let request = try await kit.photoRequest(count: 3, byteCount: 1_000)
        let total: Int64 = 3 * 1_000

        // The three photos and the margin, less one byte.
        kit.freeBytes = total + Self.freeSpaceMargin - 1
        await #expect(throws: ClipUploadError.notEnoughSpace) {
            try await kit.uploader.start(request)
        }

        #expect(kit.storedFileNames.isEmpty)
        #expect(kit.store.records().isEmpty)
        #expect(kit.session.submissions.isEmpty)

        // One byte more is enough.
        kit.freeBytes = total + Self.freeSpaceMargin
        try await kit.uploader.start(request)

        #expect(kit.session.submissions.count == 1)
        #expect(kit.store.records().first?.state == .uploading(fraction: 0, refreshedOnce: false))
    }

    @Test func aBadPhotoRefusesThePostBeforeAnythingIsWritten() async throws {
        let refresher = ScriptedRefresher()
        // An expired token: the photos are judged before the token is even looked at.
        let kit = UploaderKit(token: UploaderKit.expiredToken(), refresher: refresher)
        defer { kit.cleanUp() }
        let request = try await kit.photoRequest(count: 3)
        let photos = try #require(request.photoFiles)
        // The middle one is a PNG, whatever its name says.
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: photos[1])

        await #expect(throws: VideoUploadAPIError.invalidPhotos) {
            try await kit.uploader.start(request)
        }

        #expect(kit.store.records().isEmpty)
        #expect(kit.storedFileNames.isEmpty)
        #expect(kit.session.submissions.isEmpty)
        #expect(refresher.asked.isEmpty)
    }

    // MARK: success

    @Test func aSuccessAnswerWithPhotoURLsFinishesWithThePost() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        try await kit.uploader.start(kit.photoRequest(count: 2))
        let record = try #require(kit.store.records().first)
        let probe = SnapshotProbe(await kit.uploader.snapshots())
        await probe.waitForCount(1)
        let postID = UUID()
        let urls = ["https://cdn.example.com/p/1.jpg", "https://cdn.example.com/p/2.jpg"]
        let answer = UploaderKit.answer(id: postID, streamURL: urls[0], photoURLs: urls)

        await kit.uploader.apply(.receivedBody(recordID: record.id, data: answer))
        await kit.uploader.apply(.completed(recordID: record.id, statusCode: 201, failure: nil, accessToken: "token"))

        guard case .finished(let post)? = kit.store.records().first?.state else {
            Issue.record("The record must be finished, but is \(String(describing: kit.store.records().first?.state))")
            return
        }
        #expect(post.id == postID)
        #expect(post.photoURLs == urls.compactMap { URL(string: $0) })
        #expect(post.isPhotoPost)
        #expect(await probe.waitForCount(2) == [.uploading(fraction: 0), .finished(post)])
        #expect(!kit.store.bodyExists(id: record.id))
        #expect(kit.storedFileNames == ["\(record.id.uuidString.lowercased()).json"])
    }

    // MARK: retry

    @Test func aFailedPhotoUploadIsSentAgainFromTheSameBodyAndKey() async throws {
        let kit = UploaderKit()
        defer { kit.cleanUp() }
        try await kit.uploader.start(kit.photoRequest(count: 3))
        let record = try #require(kit.store.records().first)
        let first = try #require(kit.session.submissions.first)
        let bodyBefore = try Data(contentsOf: first.bodyFile)

        // The task ends without an answer: the session no longer lists it, and the upload failed on the network.
        kit.session.pending = []
        await kit.uploader.apply(
            .completed(
                recordID: record.id, statusCode: nil, failure: .connection("The network connection was lost."),
                accessToken: UploaderKit.validToken()))
        #expect(kit.store.records().first?.state == .failed(.connection("The network connection was lost.")))

        await kit.uploader.retry()

        #expect(kit.session.submissions.count == 2)
        let second = try #require(kit.session.submissions.last)
        #expect(second.recordID == record.id)
        #expect(second.bodyFile == first.bodyFile)
        #expect(second.expectedBytes == first.expectedBytes)
        #expect(first.request.value(forHTTPHeaderField: "Idempotency-Key") == record.id.uuidString.lowercased())
        #expect(
            second.request.value(forHTTPHeaderField: "Idempotency-Key")
                == first.request.value(forHTTPHeaderField: "Idempotency-Key"))
        #expect(
            second.request.value(forHTTPHeaderField: "Content-Type")
                == first.request.value(forHTTPHeaderField: "Content-Type"))
        // The body that goes again is the one that went: nothing is staged a second time.
        #expect(try Data(contentsOf: second.bodyFile) == bodyBefore)
        #expect(kit.store.records().map(\.id) == [record.id])
        #expect(kit.store.records().first?.state == .uploading(fraction: 0, refreshedOnce: false))
    }
}
