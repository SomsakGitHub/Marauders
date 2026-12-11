//
//  UploadVideoViewModelPhotoTests.swift
//  MaraudersTests
//

import CoreLocation
import Foundation
import Testing

@testable import Marauders

/// Prepares every source as a new one-byte `<uuid>.jpg` in its folder, so no two sources ever share a prepared file,
/// with the position the test gave for the source's name (its file name up to the first `-`). A source whose name
/// starts with `bad` cannot be read. With a gate, each call writes its file and then waits there until the test
/// opens it.
nonisolated private final class StubPhotoPreparer: PhotoPreparing, @unchecked Sendable {
    private let lock = NSLock()
    private let folder: URL
    private let positions: [String: ClipLocation]
    private let gate: SignOutGate?
    private var askedSources: [URL] = []
    private var preparedFiles: [URL] = []

    init(folder: URL, positions: [String: ClipLocation] = [:], gate: SignOutGate? = nil) {
        self.folder = folder
        self.positions = positions
        self.gate = gate
    }

    /// Every source the preparer was asked for, in order.
    var asked: [URL] { lock.withLock { askedSources } }
    /// Every file it wrote, in order.
    var prepared: [URL] { lock.withLock { preparedFiles } }

    func preparedPhoto(from sourceURL: URL) async throws -> PreparedPhoto {
        lock.withLock { askedSources.append(sourceURL) }
        let name = String(sourceURL.lastPathComponent.split(separator: "-").first ?? "")
        if name.hasPrefix("bad") { throw PhotoPreparationError.unreadable }
        let output = folder.appending(path: "\(UUID().uuidString).jpg")
        try Data([0xFF]).write(to: output)
        lock.withLock { preparedFiles.append(output) }
        await gate?.wait()
        return PreparedPhoto(fileURL: output, location: positions[name])
    }
}

/// A class, not an actor: Swift does not let an actor conform to this MainActor-isolated protocol.
private final class GatedAudioInspector: ClipAudioInspecting, @unchecked Sendable {
    var continuation: CheckedContinuation<ClipAudioAssessment, Never>?
    var waiter: CheckedContinuation<Void, Never>?
    func inspect(fileURL: URL) async -> ClipAudioAssessment {
        await withCheckedContinuation {
            continuation = $0; waiter?.resume(); waiter = nil
        }
    }
    func waitUntilInspecting() async {
        if continuation != nil { return }; await withCheckedContinuation { waiter = $0 }
    }
    func finish() { continuation?.resume(returning: .init(signal: .detected)); continuation = nil }
}

/// The Upload tab with photos: adding, the room left, a photo that cannot be read, switching between a video and
/// photos, starting over while photos are being prepared, and the hand-over.
@MainActor
struct UploadVideoViewModelPhotoTests {
    private static let bangkok = ClipLocation(latitude: 13.7563, longitude: 100.5018)!
    private static let sydney = ClipLocation(latitude: -33.8688, longitude: 151.2093)!
    private static let lima = ClipLocation(latitude: -12.0464, longitude: -77.0428)!
    private static let unreadableMessage = "Some photos couldn’t be read and were left out"

    /// A private folder under the temporary directory, so `TemporaryFileCleanup` may delete what is in it.
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "photo-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func removeFolder() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A picked file as the picker leaves it: one byte, in the private folder.
    private func source(_ name: String) throws -> URL {
        let url = folder.appending(path: "\(name)-\(UUID().uuidString).heic")
        try Data([0x01]).write(to: url)
        return url
    }

    private func sources(_ names: [String]) throws -> [URL] {
        try names.map(source)
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func makeViewModel(
        exporter: VideoExporting = StubVideoExporter(result: .failure(StubError.exportFailed)),
        uploader: FakeClipUploader = FakeClipUploader(),
        locationManager: LocationManaging = CLLocationManager(),
        videoLocationReader: VideoLocationReading = NoopVideoLocationReader(),
        audioInspector: any ClipAudioInspecting = NoopClipAudioInspector(),
        preparePhotos: PreparePhotosForUploadUseCase = PreparePhotosForUploadUseCase(
            preparer: UnavailablePhotoPreparer()),
        holdAwake: @escaping @MainActor (String) -> @MainActor () -> Void = { _ in {} }
    ) -> UploadVideoViewModel {
        UploadVideoViewModel(
            prepareVideo: PrepareVideoForUploadUseCase(exporter: exporter),
            uploads: ClipUploadUseCases(uploader: uploader),
            locationManager: locationManager,
            videoLocationReader: videoLocationReader,
            audioInspector: audioInspector,
            preparePhotos: preparePhotos,
            holdAwake: holdAwake
        )
    }

    private func observing(_ model: UploadVideoViewModel) -> Task<Void, Never> {
        Task { await model.observeUploads() }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func add(_ urls: [URL], unreadable: Int = 0, to model: UploadVideoViewModel) async {
        await model.addPhotos(sources: { UploadVideoViewModel.PhotoSources(urls: urls, unreadableCount: unreadable) })
    }

    // MARK: - Adding

    @Test(.timeLimit(.minutes(1)))
    func photosAreAppendedInTheOrderTheyAreGiven() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder)
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))

        let first = try sources(["a", "b"])
        await add(first, to: model)
        let second = try sources(["c"])
        await add(second, to: model)

        #expect(preparer.asked == first + second)
        #expect(Set(preparer.prepared).count == 3)
        #expect(model.photoFileURLs == preparer.prepared)
        #expect(model.photoFileURLs.allSatisfy(exists))
        #expect(model.photoRoom == 7)
        #expect(!model.canUpload)
        model.applyClipLocation(Self.bangkok)
        #expect(model.canUpload)
        #expect(model.statusMessage == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func aPickBeyondTheRoomLeftKeepsTheFirstOnesAndNothingMore() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder)
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        await add(try sources((1...8).map { "held\($0)" }), to: model)
        #expect(model.photoRoom == 2)

        let five = try sources(["p1", "p2", "p3", "p4", "p5"])
        #expect(five.allSatisfy(exists))
        await add(five, to: model)

        #expect(Array(preparer.asked.suffix(2)) == Array(five.prefix(2)))
        #expect(preparer.asked.count == 10)
        #expect(model.photoFileURLs.count == 10)
        #expect(model.photoFileURLs == preparer.prepared)
        #expect(model.photoRoom == 0)
        #expect(!five.contains(where: exists))
    }

    @Test(.timeLimit(.minutes(1)))
    func aPhotoThatCannotBeReadIsLeftOutAndSaid() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder)
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))

        await add(try sources(["good1", "bad", "good2"]), unreadable: 1, to: model)

        #expect(model.photoFileURLs.count == 2)
        #expect(model.photoFileURLs == preparer.prepared)
        #expect(model.statusMessage == Self.unreadableMessage)
        #expect(!model.isPreparing)

        // The loader's count alone is enough to say so.
        await add(try sources(["good3"]), unreadable: 1, to: model)
        #expect(model.photoFileURLs.count == 3)
        #expect(model.statusMessage == Self.unreadableMessage)

        // A pick that reads in full clears the line.
        await add(try sources(["good4"]), to: model)
        #expect(model.statusMessage == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func ifNoPhotoCanBeReadNothingChangesAndAVideoStays() async throws {
        defer { removeFolder() }
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        defer { try? FileManager.default.removeItem(at: mp4) }
        let model = makeViewModel(
            exporter: RecordingVideoExporter(result: .success(mp4)),
            audioInspector: ImmediateInspector(result: .init(signal: .detected)),
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        await model.prepare(sourceURL: video)
        try #require(model.uploadFileURL == mp4)

        await add(try sources(["bad1", "bad2"]), unreadable: 1, to: model)

        #expect(model.uploadFileURL == mp4)
        #expect(exists(mp4))
        #expect(model.audioAssessment?.signal == .detected)
        #expect(model.photoFileURLs.isEmpty)
        #expect(model.statusMessage == Self.unreadableMessage)
        #expect(model.canUpload)
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)
    }

    @Test(.timeLimit(.minutes(1)))
    func theSourceFilesAreDeletedOnceRead() async throws {
        defer { removeFolder() }
        let model = makeViewModel(
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        let picked = try sources(["a", "bad", "b"])
        #expect(picked.allSatisfy(exists))

        await add(picked, to: model)

        #expect(model.photoFileURLs.count == 2)
        #expect(!picked.contains(where: exists))
    }

    @Test(.timeLimit(.minutes(1)))
    func aCancelledCallPreparesNothingAndDeletesTheSources() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder)
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        let picked = try sources(["a", "b"])
        #expect(picked.allSatisfy(exists))

        await model.addPhotos(sources: {
            withUnsafeCurrentTask { $0?.cancel() }
            return UploadVideoViewModel.PhotoSources(urls: picked, unreadableCount: 1)
        })

        #expect(preparer.asked.isEmpty)
        #expect(model.photoFileURLs.isEmpty)
        #expect(!picked.contains(where: exists))
        #expect(model.statusMessage == nil)
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)
    }

    // MARK: - Removing

    @Test(.timeLimit(.minutes(1)))
    func removingAPhotoDeletesItsFileAndKeepsTheOrder() async throws {
        defer { removeFolder() }
        let model = makeViewModel(
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        await add(try sources(["a", "b", "c"]), to: model)
        let three = model.photoFileURLs
        try #require(three.count == 3)

        model.removePhoto(at: 1)
        #expect(model.photoFileURLs == [three[0], three[2]])
        #expect(!exists(three[1]))
        #expect(exists(three[0]) && exists(three[2]))

        model.removePhoto(at: 2)
        model.removePhoto(at: -1)
        #expect(model.photoFileURLs == [three[0], three[2]])

        // Ignored while photos are being prepared.
        await model.addPhotos(sources: {
            model.removePhoto(at: 0)
            return UploadVideoViewModel.PhotoSources(urls: [], unreadableCount: 0)
        })
        #expect(model.photoFileURLs == [three[0], three[2]])
        #expect(exists(three[0]))

        model.removePhoto(at: 0)
        #expect(model.canUpload)
        model.removePhoto(at: 0)
        #expect(model.photoFileURLs.isEmpty)
        #expect(!three.contains(where: exists))
        #expect(model.photoRoom == 10)
        #expect(!model.canUpload)
    }

    // MARK: - The location

    @Test(.timeLimit(.minutes(1)))
    func theFirstPhotoWithAPositionFillsAnEmptyClipLocationOnly() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney, "p2": Self.lima])
        let empty = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        try #require(empty.clipLocation == nil)

        await add(try sources(["none", "p1", "p2"]), to: empty)
        #expect(empty.clipLocation == Self.sydney)

        let chosen = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        chosen.applyClipLocation(Self.bangkok)
        await add(try sources(["p1", "p2"]), to: chosen)
        #expect(chosen.clipLocation == Self.bangkok)
    }

    // MARK: - A suggested location goes with the media it came from

    /// A model whose video export gives `mp4` and whose location reader gives each video the position in `positions`.
    private func videoAndPhotoModel(
        mp4: URL, positions: [URL: ClipLocation] = [:], preparer: StubPhotoPreparer
    ) -> UploadVideoViewModel {
        makeViewModel(
            exporter: RecordingVideoExporter(result: .success(mp4)),
            videoLocationReader: VideoPositionsByURL(positions: positions),
            audioInspector: ImmediateInspector(result: .init(signal: .detected)),
            preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
    }

    @Test(.timeLimit(.minutes(1)))
    func removingTheLastPhotoTakesItsSuggestedLocationWithIt() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney])
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        await add(try sources(["p1"]), to: model)
        try #require(model.clipLocation == Self.sydney)

        model.removePhoto(at: 0)
        #expect(model.clipLocation == nil)

        // A screenshot picked next is not pinned at the removed photo's position.
        await add(try sources(["none"]), to: model)
        #expect(model.photoFileURLs.count == 1)
        #expect(model.clipLocation == nil)
        #expect(!model.canUpload)
    }

    @Test(.timeLimit(.minutes(1)))
    func removingOneOfTwoPhotosKeepsTheSuggestedLocation() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney])
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        await add(try sources(["p1", "none"]), to: model)
        try #require(model.clipLocation == Self.sydney)

        model.removePhoto(at: 1)

        #expect(model.photoFileURLs.count == 1)
        #expect(model.clipLocation == Self.sydney)
        #expect(model.canUpload)
    }

    @Test(.timeLimit(.minutes(1)))
    func aLocationTheViewerChoseStaysWhenTheLastPhotoGoes() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney])

        // Chosen before the photos: the photo's position never took the field.
        let before = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        before.applyClipLocation(Self.bangkok)
        await add(try sources(["p1"]), to: before)
        before.removePhoto(at: 0)
        #expect(before.clipLocation == Self.bangkok)

        // Chosen after the photo suggested one: the viewer's choice replaces the suggestion and stays.
        let after = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        await add(try sources(["p1"]), to: after)
        try #require(after.clipLocation == Self.sydney)
        after.applyClipLocation(Self.bangkok)
        after.removePhoto(at: 0)
        #expect(after.clipLocation == Self.bangkok)
    }

    @Test(.timeLimit(.minutes(1)))
    func photosReplacingAVideoThatSuggestedAPositionTakeThePhotosPosition() async throws {
        defer { removeFolder() }
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney])
        let model = videoAndPhotoModel(mp4: mp4, positions: [video: Self.bangkok], preparer: preparer)
        await model.prepare(sourceURL: video)
        try #require(model.uploadFileURL == mp4)
        try #require(model.clipLocation == Self.bangkok)

        await add(try sources(["p1"]), to: model)

        #expect(model.uploadFileURL == nil)
        #expect(model.clipLocation == Self.sydney)
    }

    @Test(.timeLimit(.minutes(1)))
    func photosWithNoPositionReplacingAVideoThatSuggestedOneLeaveTheFieldEmpty() async throws {
        defer { removeFolder() }
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        let preparer = StubPhotoPreparer(folder: folder)
        let model = videoAndPhotoModel(mp4: mp4, positions: [video: Self.bangkok], preparer: preparer)
        await model.prepare(sourceURL: video)
        try #require(model.clipLocation == Self.bangkok)

        await add(try sources(["none1", "none2"]), to: model)

        #expect(model.photoFileURLs.count == 2)
        #expect(model.clipLocation == nil)
        #expect(!model.canUpload)
    }

    @Test(.timeLimit(.minutes(1)))
    func aChosenLocationSurvivesPhotosReplacingAVideo() async throws {
        defer { removeFolder() }
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney])
        let model = videoAndPhotoModel(mp4: mp4, preparer: preparer)
        model.applyClipLocation(Self.lima)
        await model.prepare(sourceURL: video)
        try #require(model.uploadFileURL == mp4)

        await add(try sources(["p1"]), to: model)

        #expect(model.uploadFileURL == nil)
        #expect(model.clipLocation == Self.lima)
    }

    @Test(.timeLimit(.minutes(1)))
    func aVideoAfterPhotosThatSuggestedAPositionKeepsOnlyItsOwn() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney])

        // A video with no position: the photos' suggestion goes with the photos.
        let plainVideo = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let plainMP4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        defer { try? FileManager.default.removeItem(at: plainMP4) }
        let plain = videoAndPhotoModel(mp4: plainMP4, preparer: preparer)
        await add(try sources(["p1"]), to: plain)
        try #require(plain.clipLocation == Self.sydney)
        await plain.prepare(sourceURL: plainVideo)
        #expect(plain.uploadFileURL == plainMP4)
        #expect(plain.photoFileURLs.isEmpty)
        #expect(plain.clipLocation == nil)
        #expect(!plain.canUpload)

        // A video with a position: the video's.
        let placedVideo = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let placedMP4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        defer { try? FileManager.default.removeItem(at: placedMP4) }
        let placed = videoAndPhotoModel(
            mp4: placedMP4, positions: [placedVideo: Self.bangkok], preparer: preparer)
        await add(try sources(["p1"]), to: placed)
        try #require(placed.clipLocation == Self.sydney)
        await placed.prepare(sourceURL: placedVideo)
        #expect(placed.uploadFileURL == placedMP4)
        #expect(placed.clipLocation == Self.bangkok)
    }

    @Test(.timeLimit(.minutes(1)))
    func photosAddedToHeldPhotosDoNotReplaceTheFirstSuggestion() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney, "p2": Self.lima])
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        await add(try sources(["p1"]), to: model)
        try #require(model.clipLocation == Self.sydney)

        await add(try sources(["p2"]), to: model)

        #expect(model.photoFileURLs.count == 2)
        #expect(model.clipLocation == Self.sydney)
    }

    @Test(.timeLimit(.minutes(1)))
    func afterEveryPhotoIsRemovedNewPhotosFillTheField() async throws {
        defer { removeFolder() }
        let preparer = StubPhotoPreparer(folder: folder, positions: ["p1": Self.sydney, "p2": Self.lima])
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        await add(try sources(["p1", "none"]), to: model)
        try #require(model.clipLocation == Self.sydney)
        model.removePhoto(at: 1)
        model.removePhoto(at: 0)

        await add(try sources(["p2"]), to: model)

        #expect(model.clipLocation == Self.lima)
    }

    // MARK: - Switching kinds

    @Test(.timeLimit(.minutes(1)))
    func choosingPhotosDiscardsTheVideoAndChoosingAVideoDiscardsThePhotos() async throws {
        defer { removeFolder() }
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        let exporter = RecordingVideoExporter(result: .success(mp4))
        let model = makeViewModel(
            exporter: exporter,
            audioInspector: ImmediateInspector(result: .init(signal: .detected)),
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        await model.prepare(sourceURL: video)
        try #require(model.uploadFileURL == mp4)
        #expect(exists(mp4))

        await add(try sources(["a", "b"]), to: model)

        #expect(model.uploadFileURL == nil)
        #expect(!exists(mp4))
        #expect(model.audioAssessment == nil)
        #expect(model.photoFileURLs.count == 2)
        #expect(model.canUpload)
        let photos = model.photoFileURLs
        #expect(photos.allSatisfy(exists))

        let secondVideo = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let secondMP4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        defer { try? FileManager.default.removeItem(at: secondMP4) }
        exporter.result = .success(secondMP4)
        await model.prepare(sourceURL: secondVideo)

        #expect(model.photoFileURLs.isEmpty)
        #expect(!photos.contains(where: exists))
        #expect(model.uploadFileURL == secondMP4)
        #expect(model.photoRoom == 10)
    }

    @Test(.timeLimit(.minutes(1)))
    func theVideoPickerLettingGoOfItsItemKeepsThePhotos() async throws {
        defer { removeFolder() }
        let model = makeViewModel(
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        model.caption = "Sunset"
        await add(try sources(["a"]), unreadable: 1, to: model)
        let photos = model.photoFileURLs

        model.videoPickerWasCleared()

        #expect(model.photoFileURLs == photos)
        #expect(photos.allSatisfy(exists))
        #expect(model.caption == "Sunset")
        #expect(model.clipLocation == Self.bangkok)
        #expect(model.statusMessage == Self.unreadableMessage)

        // With no photo held, it starts over as a reset does.
        model.removePhoto(at: 0)
        model.statusMessage = "Something"
        model.videoPickerWasCleared()

        #expect(model.caption == "")
        #expect(model.clipLocation == nil)
        #expect(model.statusMessage == nil)
    }

    // MARK: - The hand-over

    @Test(.timeLimit(.minutes(1)))
    func uploadHandsOverPhotosAndClearsTheForm() async throws {
        defer { removeFolder() }
        let uploader = FakeClipUploader()
        let model = makeViewModel(
            uploader: uploader,
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        await add(try sources(["a", "b", "c"]), to: model)
        let photos = model.photoFileURLs
        try #require(photos.count == 3 && photos.allSatisfy(exists))

        await model.upload()

        let request = try #require(uploader.started.first)
        #expect(uploader.started.count == 1)
        #expect(request.photoFiles == photos)
        #expect(request.fileURL == nil)
        #expect(request.mimeType == nil)
        #expect(request.clipLocation == Self.bangkok)
        #expect(request.caption == "")
        #expect(request.audioAssessment == nil)

        #expect(model.photoFileURLs.isEmpty)
        #expect(!photos.contains(where: exists))
        #expect(model.clipLocation == nil)
        #expect(model.isUploading)
    }

    @Test(.timeLimit(.minutes(1)))
    func thePhotosAreDeletedOnlyAfterTheUploaderTookThem() async throws {
        defer { removeFolder() }
        let uploader = FakeClipUploader()
        let model = makeViewModel(
            uploader: uploader,
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        await add(try sources(["a", "b"]), to: model)
        let photos = model.photoFileURLs
        try #require(photos.count == 2 && photos.allSatisfy(exists))

        await model.upload()

        // Every photo was still on disk when `start` was called, and is gone once it returned.
        #expect(uploader.photoFilesExistedAtStart == [true])
        #expect(!photos.contains(where: exists))
    }

    @Test(.timeLimit(.minutes(1)))
    func aRefusedPhotoUploadKeepsThePhotosAndSaysWhy() async throws {
        defer { removeFolder() }
        let uploader = FakeClipUploader()
        uploader.startError = ClipUploadError.alreadyUploading
        let model = makeViewModel(
            uploader: uploader,
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        await add(try sources(["a", "b"]), to: model)
        let photos = model.photoFileURLs

        await model.upload()

        #expect(uploader.started.count == 1)
        #expect(model.photoFileURLs == photos)
        #expect(photos.allSatisfy(exists))
        #expect(model.statusMessage == ClipUploadError.alreadyUploading.localizedDescription)
        #expect(model.clipLocation == Self.bangkok)
        #expect(!model.isUploading)
        #expect(model.canUpload)
    }

    @Test(.timeLimit(.minutes(1)))
    func chooseAnotherVideoAfterAFailedPhotoUploadClearsThePhotos() async throws {
        defer { removeFolder() }
        let uploader = FakeClipUploader()
        let model = makeViewModel(
            uploader: uploader,
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        let observer = observing(model)
        defer { observer.cancel() }
        model.applyClipLocation(Self.bangkok)
        await add(try sources(["a", "b"]), to: model)
        let photos = model.photoFileURLs
        let bodyGone = "The clip is no longer on this iPhone. Choose the video again."
        uploader.emit(.failed(message: bodyGone, canRetry: false))
        await waitUntil { model.failedUpload != nil }
        try #require(model.failedUpload?.canRetry == false)

        await model.chooseAnotherVideo()

        #expect(uploader.discards == 1)
        #expect(model.photoFileURLs.isEmpty)
        #expect(!photos.contains(where: exists))

        // A reset alone does the same.
        await add(try sources(["c"]), to: model)
        let again = model.photoFileURLs
        try #require(again.count == 1 && again.allSatisfy(exists))
        model.resetPickedFile()
        #expect(model.photoFileURLs.isEmpty)
        #expect(!again.contains(where: exists))
    }

    // MARK: - Starting over while photos are being prepared

    @Test(.timeLimit(.minutes(1)))
    func aResetWhilePhotosArePreparingDeletesWhatWasPrepared() async throws {
        defer { removeFolder() }
        let gate = SignOutGate()
        let preparer = StubPhotoPreparer(folder: folder, positions: ["a": Self.sydney], gate: gate)
        let model = makeViewModel(preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        let picked = try sources(["a", "bad"])
        let task = Task { await add(picked, unreadable: 1, to: model) }
        await waitUntil { preparer.prepared.count == 1 }
        let prepared = try #require(preparer.prepared.first)
        #expect(exists(prepared))
        #expect(model.isPreparingPhotos)

        model.resetPickedFile()
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)
        await gate.open()
        await task.value

        #expect(model.photoFileURLs.isEmpty)
        #expect(!exists(prepared))
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)
        // A call that was given up says nothing and suggests no place.
        #expect(model.statusMessage == nil)
        #expect(model.clipLocation == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func aVideoChosenWhilePhotosArePreparingAddsNoPhoto() async throws {
        defer { removeFolder() }
        let gate = SignOutGate()
        let preparer = StubPhotoPreparer(folder: folder, gate: gate)
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        defer { try? FileManager.default.removeItem(at: mp4) }
        let model = makeViewModel(
            exporter: RecordingVideoExporter(result: .success(mp4)),
            preparePhotos: PreparePhotosForUploadUseCase(preparer: preparer))
        let picked = try sources(["a"])
        let task = Task { await add(picked, unreadable: 1, to: model) }
        await waitUntil { preparer.prepared.count == 1 }
        let prepared = try #require(preparer.prepared.first)
        #expect(exists(prepared))

        await model.prepare(sourceURL: video)
        #expect(model.uploadFileURL == mp4)
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)

        await gate.open()
        await task.value

        #expect(model.photoFileURLs.isEmpty)
        #expect(!exists(prepared))
        #expect(model.uploadFileURL == mp4)
        #expect(exists(mp4))
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)
        #expect(model.statusMessage == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func photosChosenWhileAVideoIsCheckedLeaveNoCheckRunning() async throws {
        defer { removeFolder() }
        let inspector = GatedAudioInspector()
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        let model = makeViewModel(
            exporter: RecordingVideoExporter(result: .success(mp4)),
            audioInspector: inspector,
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        model.applyClipLocation(Self.bangkok)
        let videoTask = Task { await model.prepare(sourceURL: video) }
        await inspector.waitUntilInspecting()
        #expect(model.isCheckingAudio)
        #expect(exists(video))

        await add(try sources(["a"]), to: model)

        #expect(!model.isCheckingAudio)
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)
        #expect(model.photoFileURLs.count == 1)
        #expect(!exists(video))

        inspector.finish()
        await videoTask.value
        #expect(model.uploadFileURL == nil)
        #expect(!exists(mp4))
        #expect(model.audioAssessment == nil)
        #expect(!model.isCheckingAudio)
        #expect(model.photoFileURLs.count == 1)
        #expect(model.canUpload)
    }

    @Test(.timeLimit(.minutes(1)))
    func isPreparingIsTrueFromTheCallToTheEnd() async throws {
        defer { removeFolder() }
        let model = makeViewModel(
            preparePhotos: PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(folder: folder)))
        var seen: (preparing: Bool, photos: Bool)?
        let picked = try sources(["a"])

        await model.addPhotos(sources: {
            seen = (model.isPreparing, model.isPreparingPhotos)
            return UploadVideoViewModel.PhotoSources(urls: picked, unreadableCount: 0)
        })

        #expect(seen?.preparing == true)
        #expect(seen?.photos == true)
        #expect(!model.isPreparing)
        #expect(!model.isPreparingPhotos)

        // A video's preparation never says it prepares photos.
        let inspector = GatedAudioInspector()
        let video = try TestFixtureFiles.temporaryVideoFile(byteCount: 4, extension: "mov")
        let mp4 = try TestFixtureFiles.temporaryVideoFile(byteCount: 8)
        defer { try? FileManager.default.removeItem(at: mp4) }
        let videoModel = makeViewModel(
            exporter: RecordingVideoExporter(result: .success(mp4)), audioInspector: inspector)
        let videoTask = Task { await videoModel.prepare(sourceURL: video) }
        await inspector.waitUntilInspecting()
        #expect(videoModel.isPreparing)
        #expect(!videoModel.isPreparingPhotos)
        inspector.finish()
        await videoTask.value
        #expect(!videoModel.isPreparingPhotos)
    }
}

/// An inspector that answers at once.
private struct ImmediateInspector: ClipAudioInspecting {
    let result: ClipAudioAssessment
    func inspect(fileURL: URL) async -> ClipAudioAssessment { result }
}

/// Gives each video the position the test set for its file, and none to any other.
private struct VideoPositionsByURL: VideoLocationReading {
    let positions: [URL: ClipLocation]
    func location(fromVideoAt url: URL) async -> ClipLocation? { positions[url] }
}
