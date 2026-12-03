//
//  VoiceTranscribing.swift
//  Marauders
//

import Foundation

/// What writing a voice message down came to.
nonisolated enum VoiceTranscriptionOutcome: Equatable, Sendable {
    /// The text the sender reviews, ready to send (spaced, trimmed, within the transcript's limit).
    case text(String)
    /// The recording was written down and holds no words.
    case nothingHeard
    /// The language cannot be written down on this iPhone: it has no row in `VoiceTranscriptionPlan`, or the iPhone does
    /// not support its locale.
    case notEnabled
    /// The language's speech pack is not on this iPhone, and the call was not allowed to install it.
    case packMissing
    /// Nothing usable came of it: the locale could not be made ready, the pack did not install, the engine failed or
    /// ran past its deadline, the text was too long, or the call was cancelled. The message can still go as audio only.
    case failed
}

/// Writes a voice message down on the sender's iPhone, in the language the sender says they spoke.
nonisolated protocol VoiceTranscribing: Sendable {
    /// Writes `recording` down in `languageCode` (a base code of `VoiceTranscriptionPlan`).
    ///
    /// With `installingPack` false nothing is ever downloaded: a missing pack answers `.packMissing` and nothing is
    /// touched. With `installingPack` true a missing pack is installed inside this call, its progress reported through
    /// `progress` from 0 to 1, and the same recording is then written down. A cancelled call answers `.failed`.
    func transcribe(
        _ recording: ChatVoiceRecording, languageCode: String, installingPack: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async -> VoiceTranscriptionOutcome
}
