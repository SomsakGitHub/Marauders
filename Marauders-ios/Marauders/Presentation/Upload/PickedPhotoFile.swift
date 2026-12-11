//
//  PickedPhotoFile.swift
//  Marauders
//

import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A photo the system picker gave, as a file of the app's own: the received file is copied to the temporary folder
/// under a new name that keeps its extension. Any image type is taken (HEIC, JPEG, PNG, …); the preparer reads the
/// file by its content, not by its name.
struct PickedPhotoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try importReceivedFile(received)
        }
    }

    private static func importReceivedFile(_ received: ReceivedTransferredFile) throws -> PickedPhotoFile {
        let ext = received.file.pathExtension.isEmpty ? "img" : received.file.pathExtension
        let destination = URL(fileURLWithPath: NSTemporaryDirectory())
            .appending(path: UUID().uuidString)
            .appendingPathExtension(ext)
        try FileManager.default.copyItem(at: received.file, to: destination)
        return PickedPhotoFile(url: destination)
    }
}
