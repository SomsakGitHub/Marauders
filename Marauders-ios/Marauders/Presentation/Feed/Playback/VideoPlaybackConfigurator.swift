//
//  VideoPlaybackConfigurator.swift
//  Marauders
//

import AVFoundation

/// What the feed asks of the audio session: a category with a mode and options, and activation. The system's session is
/// behind `SystemFeedAudioSession`; a test passes a fake, because the session of a Simulator must not be touched.
protocol FeedAudioSession {
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws
    func setActive(_ active: Bool) throws
}

/// The system's audio session, behind `FeedAudioSession`.
struct SystemFeedAudioSession: FeedAudioSession {
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        try AVAudioSession.sharedInstance().setCategory(category, mode: mode, options: options)
    }

    func setActive(_ active: Bool) throws {
        try AVAudioSession.sharedInstance().setActive(active)
    }
}

enum VideoPlaybackConfigurator {
    /// Sets the shared audio session to `.playback` in the movie playback mode and activates it, once at launch.
    ///
    /// No options. `.defaultToSpeaker` belongs to `.playAndRecord` only (a `.playback` session already plays through the
    /// speaker), and asked for here the SDK refuses it with `OSStatus -50`: on the owner's iPhone that left the feed
    /// without its session, never set and never activated, until a voice message set `.playback` for it. The voice player
    /// and the speaker leave a `.playback` session exactly as this sets it.
    static func activateAudioSessionIfNeeded(session: some FeedAudioSession = SystemFeedAudioSession()) {
        do {
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            AppLog.error("player", "audio session failed: \(error.localizedDescription)")
        }
    }
}
