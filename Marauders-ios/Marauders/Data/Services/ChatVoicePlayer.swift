//
//  ChatVoicePlayer.swift
//  Marauders
//

import AVFoundation
import Foundation

// MARK: - The two seams

/// The part of `AVAudioPlayer` that `ChatVoicePlayer` uses. The audio session and the player's own hardware are proven on
/// a phone, so the tests stand a fake in its place.
@MainActor
protocol VoicePlayerEngine: AnyObject {
    /// Seconds played so far.
    var currentTime: TimeInterval { get }
    /// Told when the engine ends on its own: true when the file played to its end, false when it failed. An engine may
    /// tell about a `stop()` too, so whoever stops it detaches this first.
    var onFinished: (@MainActor (_ successfully: Bool) -> Void)? { get set }
    /// Starts playing, or plays on from where `pause()` left it. False when it could not.
    func play() -> Bool
    func pause()
    func stop()
}

/// The audio session, as the player and the speaker of translations use it: the category they find, a new category, and
/// activation. They read nothing else of the session, so they cannot depend on a mode or an option that they must leave
/// to the feed. The session is shared with the feed and the recorder, so a test never touches the real one (the
/// Simulator hangs when a record category is activated).
@MainActor
protocol VoicePlaybackSession: AnyObject {
    var category: AVAudioSession.Category { get }
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws
    func setActive(_ active: Bool) throws
}

extension VoicePlaybackSession {
    /// What the session needs before a voice message plays or a translation is spoken, and all that is ever done to it
    /// for either: a `.playback` session is left as the feed set it (category, mode and options), any other category
    /// becomes `.playback` with the default mode and no options, and then the session is made sure to be active. It is
    /// never deactivated and nothing is put back, because the feed expects `.playback`. The player and the speaker both
    /// call this, so the two never disagree about the session they share.
    func prepareForChatPlayback() throws {
        if category != .playback {
            try setCategory(.playback, mode: .default, options: [])
        }
        try setActive(true)
    }
}

// MARK: - The player

/// Plays a voice message file with `AVAudioPlayer`, one at a time, and leaves the audio session alone.
///
/// The session is shared. The feed sets it once at launch (`VideoPlaybackConfigurator`: `.playback`, `.moviePlayback`,
/// `.defaultToSpeaker`) and expects it to stay that way, and a recording that starts right after a playback ends as
/// `.interrupted` on ANY `AVAudioSession.didBecomeInactiveNotification`. So before it plays, and before it resumes, the
/// player does this (`prepareForChatPlayback()`) and nothing more:
///
/// - the category is already `.playback`: category, mode and options are left as they are, and the session is made sure
///   to be active;
/// - any other category becomes `.playback` with the default mode and no options, and then the session is activated.
///
/// And it never deactivates the session, not when it pauses, not when it stops, not when a file ends, and it puts
/// nothing back afterwards: the feed expects `.playback`.
///
/// A file ends in one of three ways, each told to `onFinished` once: it plays to its end, it fails, or it cannot be
/// resumed. A file that `stop()` or a later `play(fileURL:)` ended is never told, even when the engine reports its end a
/// moment after: the engine is detached before it is stopped.
final class ChatVoicePlayer: VoicePlaying {
    private let audioSession: VoicePlaybackSession
    private let makeEngine: @MainActor (URL) throws -> VoicePlayerEngine
    /// The file that is playing or paused.
    private var engine: VoicePlayerEngine?

    var onFinished: (@MainActor () -> Void)?

    /// - Parameters:
    ///   - audioSession: the shared audio session.
    ///   - makeEngine: makes the engine that plays a file.
    init(
        audioSession: VoicePlaybackSession = SystemVoicePlaybackSession(),
        makeEngine: @escaping @MainActor (URL) throws -> VoicePlayerEngine = { try SystemVoicePlayerEngine(url: $0) }
    ) {
        self.audioSession = audioSession
        self.makeEngine = makeEngine
    }

    func play(fileURL: URL) throws {
        stop()
        do {
            try audioSession.prepareForChatPlayback()
            let starting = try makeEngine(fileURL)
            starting.onFinished = { [weak self] successfully in
                if !successfully { AppLog.error("voice", "a voice message ended with an error") }
                self?.fileEnded()
            }
            guard starting.play() else { throw VoicePlayingError.cannotPlay }
            engine = starting
        } catch {
            if !(error is VoicePlayingError) {
                AppLog.error("voice", "playback not started: \(Self.describe(error))")
            }
            throw VoicePlayingError.cannotPlay
        }
    }

    func pause() {
        engine?.pause()
    }

    func resume() {
        guard let resuming = engine else { return }
        // A call or Siri may have taken the session while the file was paused. A session that will not activate is not
        // the end of it: the file is given its chance, and its answer decides.
        do {
            try audioSession.prepareForChatPlayback()
        } catch {
            AppLog.error("voice", "audio session not made ready to resume: \(Self.describe(error))")
        }
        guard resuming.play() else {
            AppLog.error("voice", "a voice message would not resume")
            fileEnded()
            return
        }
    }

    func stop() {
        guard let ending = engine else { return }
        engine = nil
        // An engine may tell about its own stop, and nobody is waiting for that.
        ending.onFinished = nil
        ending.stop()
    }

    var currentTimeMs: Int {
        guard let engine else { return 0 }
        return Self.milliseconds(engine.currentTime)
    }

    // MARK: Helpers

    /// The file is over: forget it, detach from its engine and tell the owner, once.
    private func fileEnded() {
        guard let ending = engine else { return }
        engine = nil
        ending.onFinished = nil
        onFinished?()
    }

    /// Whole milliseconds of `seconds`. A reading that is not a time (negative, not a number, or beyond what an owner
    /// could count) is 0.
    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        let milliseconds = (seconds * 1_000).rounded()
        guard milliseconds >= 0, milliseconds <= Double(Int32.max) else { return 0 }
        return Int(milliseconds)
    }

    /// The domain and code of an error: enough to find it again, and no path or name.
    private static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}

// MARK: - The system's side of the seams

/// `AVAudioPlayer` behind `VoicePlayerEngine`. It is the player's delegate: the system calls a delegate on a thread of its
/// choosing, so each call hops to the main actor before it tells anyone.
final class SystemVoicePlayerEngine: NSObject, VoicePlayerEngine, AVAudioPlayerDelegate {
    private let player: AVAudioPlayer
    var onFinished: (@MainActor (Bool) -> Void)?

    /// Throws when the file is missing or is not audio the iPhone can play.
    init(url: URL) throws {
        player = try AVAudioPlayer(contentsOf: url)
        super.init()
        player.delegate = self
    }

    var currentTime: TimeInterval { player.currentTime }

    func play() -> Bool {
        player.play()
    }

    func pause() {
        player.pause()
    }

    func stop() {
        player.stop()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.onFinished?(flag) }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor [weak self] in self?.onFinished?(false) }
    }
}

/// The system's audio session, behind `VoicePlaybackSession`.
final class SystemVoicePlaybackSession: VoicePlaybackSession {
    private let session = AVAudioSession.sharedInstance()

    var category: AVAudioSession.Category { session.category }

    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        try session.setCategory(category, mode: mode, options: options)
    }

    func setActive(_ active: Bool) throws {
        try session.setActive(active)
    }
}
