//
//  FakeVoicePlayer.swift
//  MaraudersTests
//

import Foundation

@testable import Marauders

/// A player that remembers what it was asked and plays nothing.
@MainActor
final class FakeVoicePlayer: VoicePlaying {
    enum Call: Equatable {
        case play(URL)
        case pause
        case resume
        case stop
    }

    private(set) var calls: [Call] = []
    var currentTimeMs = 0
    var onFinished: (@MainActor () -> Void)?
    /// A file it cannot play: `play` throws, and nothing is playing afterwards.
    var refusesToPlay = false
    /// A file it cannot resume: it ends, and says so before `resume` returns.
    var endsOnResume = false

    func play(fileURL: URL) throws {
        calls.append(.play(fileURL))
        if refusesToPlay { throw VoicePlayingError.cannotPlay }
    }

    func pause() { calls.append(.pause) }
    func resume() {
        calls.append(.resume)
        if endsOnResume { onFinished?() }
    }
    func stop() { calls.append(.stop) }

    /// The file ends on its own.
    func finish() { onFinished?() }
}
