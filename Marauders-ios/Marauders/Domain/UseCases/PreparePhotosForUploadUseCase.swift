//
//  PreparePhotosForUploadUseCase.swift
//  Marauders
//

import Foundation

/// Prepares the photos the viewer picked, one at a time and in order, so ten large photos never sit in memory
/// together. A photo that cannot be read is counted and left out; the others go on.
struct PreparePhotosForUploadUseCase: Sendable {
    struct Outcome: Sendable {
        let photos: [PreparedPhoto]
        let unreadableCount: Int
    }

    private let preparer: any PhotoPreparing

    init(preparer: any PhotoPreparing) {
        self.preparer = preparer
    }

    func execute(sourceURLs: [URL]) async -> Outcome {
        var photos: [PreparedPhoto] = []
        var unreadableCount = 0
        for sourceURL in sourceURLs {
            do {
                photos.append(try await preparer.preparedPhoto(from: sourceURL))
            } catch {
                unreadableCount += 1
            }
        }
        return Outcome(photos: photos, unreadableCount: unreadableCount)
    }
}
