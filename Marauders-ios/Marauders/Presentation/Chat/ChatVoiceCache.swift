//
//  ChatVoiceCache.swift
//  Marauders
//

import Foundation

/// The audio of voice messages that this iPhone has, one m4a per message, in a folder of its own.
///
/// It lives in `Caches`, which the system may purge at any time, so a missing file is never an error: the playback
/// downloads the message again. A private conversation's audio must not outlive the session either, so `clear()` is
/// what sign-out calls. Nothing else deletes from the folder.
///
/// It is a value over a folder: it keeps nothing in memory, and every call goes to the file system.
@MainActor
struct ChatVoiceCache {
    /// The folder every file lives in.
    let directory: URL

    /// - Parameter directory: where the files live. The default is `Caches/chat-voice/`.
    init(directory: URL = ChatVoiceCache.defaultDirectory) {
        self.directory = directory
    }

    /// `Caches/chat-voice/`, resolved by the system and not written out: the folder of this feature's files, which
    /// nothing else writes to.
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "chat-voice", directoryHint: .isDirectory)
    }

    /// Where the audio of message `id` is, or would be: `<directory>/<id in lower case>.m4a`. Nothing is read or written.
    func url(forMessage id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString.lowercased()).m4a", directoryHint: .notDirectory)
    }

    /// Whether a file of the message is there. A folder of that name is not a file.
    func contains(_ id: UUID) -> Bool {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url(forMessage: id).path, isDirectory: &isDirectory)
        return exists && !isDirectory.boolValue
    }

    /// Keeps `data` as the audio of message `id`, in place of what was there. The folder is made when it is missing, and
    /// the file is written atomically, so a player never opens half of it.
    func store(_ data: Data, forMessage id: UUID) throws {
        try makeDirectory()
        try data.write(to: url(forMessage: id), options: .atomic)
    }

    /// Moves `file` into the cache as the audio of message `id`, in place of what was there: the file is the cache's from
    /// then on, and `file` no longer exists. When it cannot be moved it throws, `file` stays where it was and so does
    /// what was cached.
    func adopt(_ file: URL, forMessage id: UUID) throws {
        try makeDirectory()
        let destination = url(forMessage: id)
        if FileManager.default.fileExists(atPath: destination.path) {
            // The old file stays where it is until the new one is in place.
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: file)
        } else {
            try FileManager.default.moveItem(at: file, to: destination)
        }
    }

    /// Deletes `file`, which need not be one of the cache's (the outbox discards a recording that was not sent through
    /// it). Harmless when the file is not there.
    func discard(_ file: URL) {
        remove(file)
    }

    /// Deletes everything inside the folder and leaves the folder, which takes new files again. Harmless when there is
    /// no folder.
    func clear() {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        let items: [URL]
        do {
            items = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        } catch {
            AppLog.error("voice", "the cached voice messages were not listed: \(Self.describe(error))")
            return
        }
        for item in items {
            remove(item)
        }
    }

    // MARK: Helpers

    private func makeDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Removes the item. A name that is not there is what was wanted, and anything else is told: audio of a private
    /// conversation that stays on the iPhone is worth a line in the log.
    private func remove(_ item: URL) {
        do {
            try FileManager.default.removeItem(at: item)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        } catch {
            AppLog.error("voice", "a cached voice message was not removed: \(Self.describe(error))")
        }
    }

    /// The domain and code of an error: enough to find it again, and no path or name.
    private static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}
