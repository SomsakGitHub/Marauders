//
//  VoicePlaying.swift
//  Marauders
//

import Foundation

nonisolated enum VoicePlayingError: Error, Equatable, Sendable {
    /// A file could not be played: it is not audio the iPhone can play, or the audio session could not be made ready
    /// for it. Nothing is playing then.
    case cannotPlay
}

/// Plays one voice message file on this iPhone's speaker or headphones, one file at a time.
///
/// The player shares the audio session with the feed and with the recorder, and it is polite about it: it makes sure the
/// session is a `.playback` session and active before it plays, and it never gives the session up, however a file
/// ends. A recording that starts right after a file stopped finds the session as the feed left it.
@MainActor
protocol VoicePlaying: AnyObject {
    /// Plays the file from its start and stops whatever was playing before it. Throws
    /// `VoicePlayingError.cannotPlay` when the file cannot be played; nothing is playing then.
    func play(fileURL: URL) throws

    /// Pauses the file, which keeps its place. Nothing happens when no file is playing.
    func pause()

    /// Plays on from where `pause()` left the file. Nothing happens when no file is paused. A file that cannot be
    /// resumed ends instead, and `onFinished` says so.
    func resume()

    /// Stops the file for good and forgets it, whether it plays or is paused. Nothing happens when none is loaded.
    func stop()

    /// How far the file has played, in whole milliseconds. 0 when no file is loaded.
    var currentTimeMs: Int { get }

    /// Called once when the file that is playing (or paused) ends: on its own, with an error, because it could not be
    /// resumed, or because the system took the sound away (the audio session became inactive, the app left the screen,
    /// or the headphones in use were taken away), which stops it. It
    /// is never called for a file that `stop()` or a later `play(fileURL:)` ended, not even if the system reports that
    /// file's end a moment after, so the owner may take every call to be about the file it started last.
    var onFinished: (@MainActor () -> Void)? { get set }
}
