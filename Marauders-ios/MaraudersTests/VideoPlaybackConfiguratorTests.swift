//
//  VideoPlaybackConfiguratorTests.swift
//  Marauders
//

import AVFoundation
import Foundation
import Testing

@testable import Marauders

/// The feed's audio session setup over a fake session that refuses what the SDK refuses.
///
/// The voice player and the speaker leave a `.playback` session alone and only change another category, on the premise
/// that the feed already runs `.playback` (ADR-015, limit 39). On the owner's iPhone the call that sets it threw
/// `OSStatus -50` at every launch of 2026-12-08: `.defaultToSpeaker` belongs to `.playAndRecord` only, so the feed's
/// session was never set and never activated, and the feed kept the system default until the first voice message set
/// `.playback` for it. The fake refuses exactly that call, so a request the SDK would refuse leaves the feed without its
/// session and fails here. No test touches the real session.
@MainActor
struct VideoPlaybackConfiguratorTests {
    /// An audio session that throws `-50` for `.defaultToSpeaker` outside `.playAndRecord`, as the SDK does, and keeps
    /// what it was last given.
    @MainActor
    final class SDKRulesSession: FeedAudioSession {
        private(set) var category: AVAudioSession.Category?
        private(set) var mode: AVAudioSession.Mode?
        private(set) var options: AVAudioSession.CategoryOptions = []
        private(set) var isActive = false

        func setCategory(
            _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
        ) throws {
            if options.contains(.defaultToSpeaker), category != .playAndRecord {
                throw NSError(domain: NSOSStatusErrorDomain, code: -50)
            }
            self.category = category
            self.mode = mode
            self.options = options
        }

        func setActive(_ active: Bool) throws {
            isActive = active
        }
    }

    @Test("the feed gets an active playback session in the movie playback mode, with no options the SDK would refuse")
    func theFeedGetsAnActivePlaybackSession() {
        let session = SDKRulesSession()

        VideoPlaybackConfigurator.activateAudioSessionIfNeeded(session: session)

        #expect(session.category == .playback)
        #expect(session.mode == .moviePlayback)
        #expect(session.options == [])
        #expect(session.isActive)
    }
}
