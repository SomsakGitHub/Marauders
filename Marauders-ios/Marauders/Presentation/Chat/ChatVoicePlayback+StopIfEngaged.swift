//
//  ChatVoicePlayback+StopIfEngaged.swift
//  Marauders
//

import Foundation

extension ChatVoicePlayback {
    /// Ends the playback's turn, but only when `key` is the message that has it: its audio is on its way, or it plays, or
    /// it is paused.
    ///
    /// `stop()` ends whichever message is the turn, whatever its key, so a caller that wants to end ITS bubble's playback
    /// and no other asks here, never `stop()` directly. A message that failed is not the turn (a failure ends it), so
    /// asking for it would cut the message that plays now; it is left alone, as an idle one is.
    func stop(ifEngagedBy key: UUID) {
        switch state(for: key) {
        case .loading, .playing, .paused: stop()
        case .idle, .failed: break
        }
    }
}
