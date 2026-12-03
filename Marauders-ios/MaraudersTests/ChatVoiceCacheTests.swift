//
//  ChatVoiceCacheTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

/// The cache of voice-message audio: one m4a per message in a folder of its own, which the playback fills and empties and
/// the outbox hands a sent recording to. Every test works in a folder of its own and removes it afterwards, so this is a
/// class.
@MainActor
final class ChatVoiceCacheTests {
    private let root = FileManager.default.temporaryDirectory.appending(
        path: "ChatVoiceCacheTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let audio = Data("one voice message".utf8)

    private var directory: URL { root.appending(path: "chat-voice", directoryHint: .isDirectory) }
    private var cache: ChatVoiceCache { ChatVoiceCache(directory: directory) }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    // MARK: - Helpers

    /// The names of the files in the cache folder; none when the folder does not exist.
    private func names() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    /// A file outside the cache, the way the outbox's recording is.
    private func makeSource(_ name: String = "recording.m4a", contents: Data? = nil) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: name)
        try (contents ?? audio).write(to: url)
        return url
    }

    // MARK: - Where a message lives

    @Test func aMessageIsOneM4aNamedByItsIdInLowerCase() throws {
        let id = try #require(UUID(uuidString: "ABCDEF01-2345-6789-ABCD-EF0123456789"))

        let url = cache.url(forMessage: id)

        #expect(url.deletingLastPathComponent().path == directory.path)
        #expect(url.lastPathComponent == "abcdef01-2345-6789-abcd-ef0123456789.m4a")
        // Only a name is made: nothing is written until something is stored.
        #expect(!exists(url))
        #expect(!exists(directory))
    }

    /// The system's own folder for what it may purge, in a folder of this feature's: nothing else lives in it, so
    /// `clear()` may empty it.
    @Test func theDefaultFolderIsChatVoiceInTheCachesDirectory() throws {
        let caches = try #require(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)

        let folder = ChatVoiceCache.defaultDirectory

        #expect(folder.lastPathComponent == "chat-voice")
        #expect(folder.deletingLastPathComponent().standardizedFileURL.path == caches.standardizedFileURL.path)
        #expect(ChatVoiceCache().directory == folder)
    }

    // MARK: - Storing

    @Test func aStoredMessageIsContainedAndHoldsItsBytes() throws {
        let id = UUID()
        #expect(!cache.contains(id))

        try cache.store(audio, forMessage: id)

        #expect(cache.contains(id))
        #expect(try Data(contentsOf: cache.url(forMessage: id)) == audio)
        #expect(names() == [cache.url(forMessage: id).lastPathComponent])
    }

    @Test func storingMakesTheFolderWhenItIsMissing() throws {
        #expect(!exists(root))

        try cache.store(audio, forMessage: UUID())

        #expect(exists(directory))
    }

    @Test func messagesDoNotShareAFile() throws {
        let first = UUID()
        let second = UUID()
        let other = Data("another one".utf8)

        try cache.store(audio, forMessage: first)
        try cache.store(other, forMessage: second)

        #expect(try Data(contentsOf: cache.url(forMessage: first)) == audio)
        #expect(try Data(contentsOf: cache.url(forMessage: second)) == other)
        #expect(names().count == 2)
    }

    @Test func storingAgainReplacesWhatWasThere() throws {
        let id = UUID()
        try cache.store(audio, forMessage: id)
        let newer = Data("newer".utf8)

        try cache.store(newer, forMessage: id)

        #expect(try Data(contentsOf: cache.url(forMessage: id)) == newer)
        #expect(names().count == 1)
    }

    /// A folder of that name is not a message's audio: a player must never be handed it.
    @Test func aFolderInTheFilesPlaceIsNotContained() throws {
        let id = UUID()
        try FileManager.default.createDirectory(
            at: cache.url(forMessage: id), withIntermediateDirectories: true)

        #expect(!cache.contains(id))
    }

    // MARK: - Adopting

    @Test func adoptingMovesTheFileUnderTheMessageAndRemovesTheSource() throws {
        let source = try makeSource()
        let id = UUID()

        try cache.adopt(source, forMessage: id)

        #expect(cache.contains(id))
        #expect(try Data(contentsOf: cache.url(forMessage: id)) == audio)
        #expect(!exists(source))
        #expect(names() == [cache.url(forMessage: id).lastPathComponent])
    }

    @Test func adoptingReplacesAFileThatIsAlreadyThere() throws {
        let id = UUID()
        try cache.store(Data("old".utf8), forMessage: id)
        let source = try makeSource()

        try cache.adopt(source, forMessage: id)

        #expect(try Data(contentsOf: cache.url(forMessage: id)) == audio)
        #expect(!exists(source))
        #expect(names().count == 1)
    }

    @Test func adoptingAFileThatIsNotThereThrowsAndKeepsWhatIsCached() throws {
        let id = UUID()
        try cache.store(audio, forMessage: id)
        let missing = root.appending(path: "nothing.m4a")

        #expect(throws: (any Error).self) { try cache.adopt(missing, forMessage: id) }
        #expect(throws: (any Error).self) { try cache.adopt(missing, forMessage: UUID()) }

        #expect(try Data(contentsOf: cache.url(forMessage: id)) == audio)
        #expect(names().count == 1)
    }

    // MARK: - Discarding

    @Test func discardingDeletesAFile() throws {
        let source = try makeSource()

        cache.discard(source)

        #expect(!exists(source))
    }

    @Test func discardingAFileThatIsNotThereIsHarmless() {
        cache.discard(root.appending(path: "nothing.m4a"))
        cache.discard(directory.appending(path: "nothing.m4a"))

        #expect(!exists(root.appending(path: "nothing.m4a")))
    }

    @Test func discardingACachedFileForgetsThatMessage() throws {
        let kept = UUID()
        let gone = UUID()
        try cache.store(audio, forMessage: kept)
        try cache.store(audio, forMessage: gone)

        cache.discard(cache.url(forMessage: gone))

        #expect(cache.contains(kept))
        #expect(!cache.contains(gone))
    }

    // MARK: - Clearing

    @Test func clearingEmptiesTheFolderAndLeavesItUsable() throws {
        let first = UUID()
        try cache.store(audio, forMessage: first)
        try cache.store(audio, forMessage: UUID())
        let source = try makeSource()
        try cache.adopt(source, forMessage: UUID())
        #expect(names().count == 3)

        cache.clear()

        #expect(names().isEmpty)
        #expect(!cache.contains(first))
        #expect(exists(directory))
        // The folder takes files again.
        try cache.store(audio, forMessage: first)
        #expect(cache.contains(first))
    }

    @Test func clearingTakesWhatIsInsideAFolderToo() throws {
        let inner = directory.appending(path: "left-over", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try audio.write(to: inner.appending(path: "deep.m4a"))

        cache.clear()

        #expect(names().isEmpty)
    }

    /// Sign-out clears a cache that was never filled.
    @Test func clearingWhenThereIsNoFolderIsHarmless() throws {
        #expect(!exists(directory))

        cache.clear()

        #expect(!exists(directory))
        try cache.store(audio, forMessage: UUID())
        #expect(names().count == 1)
    }

    /// Only what is inside the folder goes: the files beside it are not the cache's.
    @Test func clearingLeavesFilesBesideTheFolderAlone() throws {
        let beside = try makeSource("beside.m4a")
        try cache.store(audio, forMessage: UUID())

        cache.clear()

        #expect(exists(beside))
        #expect(names().isEmpty)
    }
}
