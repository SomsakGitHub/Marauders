//
//  PhotoPreparing.swift
//  Marauders
//

import Foundation

/// A photo made ready on this iPhone for a post: a JPEG with none of the original's metadata, and the original's
/// position, if it had one, to suggest the post's location.
nonisolated struct PreparedPhoto: Sendable, Equatable {
    /// The JPEG to upload, in a temporary folder.
    let fileURL: URL
    /// Where the original was taken, read from its GPS; nil when it had none or it was broken.
    let location: ClipLocation?
}

nonisolated enum PhotoPreparationError: Error, Equatable {
    /// The file is not an image this iPhone can read, or the JPEG could not be made.
    case unreadable
}

/// Makes one picked photo ready to upload.
nonisolated protocol PhotoPreparing: Sendable {
    func preparedPhoto(from sourceURL: URL) async throws -> PreparedPhoto
}

/// What a view model has when no preparer is wired in: it reads nothing.
nonisolated struct UnavailablePhotoPreparer: PhotoPreparing {
    func preparedPhoto(from sourceURL: URL) async throws -> PreparedPhoto {
        throw PhotoPreparationError.unreadable
    }
}
