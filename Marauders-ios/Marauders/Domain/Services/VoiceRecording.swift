//
//  VoiceRecording.swift
//  Marauders
//

import Foundation

/// Whether the viewer has let Marauders use the microphone.
nonisolated enum VoiceRecordingPermission: Equatable, Sendable {
    /// The viewer has not been asked yet.
    case undetermined
    case granted
    case denied
}

/// Why a recording ended when the person did not stop it.
nonisolated enum VoiceRecordingEnd: Equatable, Sendable {
    /// The longest a voice message may be (`ChatRules.maxVoiceMilliseconds`) has been recorded. A system end that finds
    /// the recording stopped at about that length (a second less counts, on the recorder's own clock) is this too.
    case reachedLimit
    /// The system took the audio away (a call, an alarm, another app's audio), the headphones or the microphone in use
    /// were unplugged, or the app went to the background.
    case interrupted
    /// The recorder could not go on. Nothing of the recording is kept.
    case failed
}

nonisolated enum VoiceRecordingError: Error, Equatable, Sendable {
    /// A recording could not start: one is already running, or the audio session or the file could not be made ready.
    case cannotStart
}

/// Records a voice message from the microphone into a file on this iPhone, one recording at a time.
///
/// However a recording ends, the audio session is put back as it was found before the recording began, so the feed
/// plays again afterwards.
///
/// How long a recording is: while the audio engine records, its own time says. A recording that the limit, the system
/// or a failure stopped is timed by the recorder's own monotonic clock instead, from the moment it began, because the
/// engine's time is only valid while it records and a stopped engine may read 0 or a stale value. About a minute on that
/// clock is the limit.
///
/// Whoever owns a recorder must end a running recording with `cancel()` or `stop()` when it lets go of the recorder (the
/// chat screen is popped, the session ends). A recorder that is released while it records cancels itself, but that is
/// only a safety net: it deletes the file and tells nobody, so the owner never learns of the recording.
@MainActor
protocol VoiceRecording: AnyObject {
    /// Whether the viewer has let the app use the microphone.
    var permission: VoiceRecordingPermission { get }

    /// Asks for the microphone once, when the viewer has not been asked; true when it is allowed. The system never asks
    /// twice, so a viewer who said no gets false without a question.
    func requestPermission() async -> Bool

    /// Starts recording, for at most `ChatRules.maxVoiceMilliseconds`. Throws `VoiceRecordingError.cannotStart` when a
    /// recording is already running or the microphone could not be started; nothing is left behind then.
    func start() throws

    /// How long the running recording is, in milliseconds, up to the limit; a recording that has just stopped itself at
    /// the limit reads the limit. 0 when none is running.
    var elapsedMs: Int { get }

    /// Ends the running recording and hands over its file and length. Nil when none is running, or when nothing was
    /// captured (then the file is deleted). A recording that has just stopped itself at the limit is handed over whole.
    /// The recorder keeps no minimum length: dropping a short one is the caller's.
    func stop() -> ChatVoiceRecording?

    /// Ends the running recording and deletes its file. Does nothing when none is running.
    func cancel()

    /// Deletes the file of a recording this recorder handed over.
    func discard(_ recording: ChatVoiceRecording)

    /// Called when a recording ends and the caller did not end it with `stop()` or `cancel()`, at most once per
    /// recording, with what was captured: nil when nothing was, and always nil for `.failed`. The recorder is idle, and
    /// the audio session is back as it was, by then.
    var onEnded: (@MainActor (VoiceRecordingEnd, ChatVoiceRecording?) -> Void)? { get set }
}
