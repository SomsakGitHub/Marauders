//
//  PreparePhotosForUploadUseCaseTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// Prepares each source as `<name>.jpg` next to it, and throws for the sources named in `unreadable`.
nonisolated private struct StubPhotoPreparer: PhotoPreparing {
    let unreadable: Set<URL>

    init(unreadable: Set<URL> = []) {
        self.unreadable = unreadable
    }

    func preparedPhoto(from sourceURL: URL) async throws -> PreparedPhoto {
        if unreadable.contains(sourceURL) { throw PhotoPreparationError.unreadable }
        return PreparedPhoto(fileURL: Self.output(for: sourceURL), location: nil)
    }

    static func output(for sourceURL: URL) -> URL {
        sourceURL.deletingPathExtension().appendingPathExtension("jpg")
    }
}

@MainActor
struct PreparePhotosForUploadUseCaseTests {
    private let sources = (1...4).map { URL(fileURLWithPath: "/tmp/photo-\($0).heic") }

    @Test func thePhotosComeBackInTheOrderTheyWereGiven() async {
        let useCase = PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer())

        let outcome = await useCase.execute(sourceURLs: sources)

        #expect(outcome.photos.map(\.fileURL) == sources.map(StubPhotoPreparer.output(for:)))
        #expect(outcome.unreadableCount == 0)
    }

    @Test func aPhotoThatCannotBeReadIsCountedAndTheOthersGoOn() async {
        let three = Array(sources.prefix(3))
        let useCase = PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer(unreadable: [three[1]]))

        let outcome = await useCase.execute(sourceURLs: three)

        #expect(outcome.photos.map(\.fileURL) == [three[0], three[2]].map(StubPhotoPreparer.output(for:)))
        #expect(outcome.unreadableCount == 1)
    }

    @Test func noSourcesGiveAnEmptyOutcome() async {
        let useCase = PreparePhotosForUploadUseCase(preparer: StubPhotoPreparer())

        let outcome = await useCase.execute(sourceURLs: [])

        #expect(outcome.photos.isEmpty)
        #expect(outcome.unreadableCount == 0)
    }

    @Test func theUnavailablePreparerReadsNothing() async {
        let useCase = PreparePhotosForUploadUseCase(preparer: UnavailablePhotoPreparer())

        let outcome = await useCase.execute(sourceURLs: Array(sources.prefix(2)))

        #expect(outcome.photos.isEmpty)
        #expect(outcome.unreadableCount == 2)
    }
}
