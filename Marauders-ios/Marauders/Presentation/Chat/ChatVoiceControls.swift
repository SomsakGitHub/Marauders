//
//  ChatVoiceControls.swift
//  Marauders
//

import Foundation

/// What the voice controls of one message row do, worked out from the state of the audio output alone: whether Play can be
/// tapped, and what stands in the Listen slot under a voice message.
///
/// It is a rule of its own, and not a line in a view, because it is the ONLY thing that keeps a tap on Play or Listen from
/// starting while a recording runs. Neither the playback nor the listen model refuses to start, and the composer registers
/// no stopper for a recording, so a stray start would take the audio session from the recording and flip the coordinator
/// to another output under it (R46, R56 c). The views draw both controls from this value and nothing else.
struct ChatVoiceControls: Equatable {
    /// The Listen slot under a voice message.
    enum Listen: Equatable {
        /// Nothing: the message has no translation to speak, or this iPhone has no voice for it.
        case hidden
        /// Speaks the translation. Off while a recording runs.
        case listen(ChatListenOffer, isEnabled: Bool)
        /// Ends the speech of this message. A speech must always have a button that ends it, so it stays whatever the
        /// offer says now and is never disabled.
        case stop
    }

    /// Whether the Play button of a bubble (Play, Pause and the retry of a bubble whose audio did not load) can be tapped.
    let isPlayEnabled: Bool
    let listen: Listen

    /// - Parameters:
    ///   - isRecording: whether a recording runs (`ChatAudioCoordinator.isRecording`).
    ///   - isSpeaking: whether THIS message's translation is being spoken (`ChatListenModel.isSpeaking`).
    ///   - offer: the offer the listen model makes for the message now, nil when it makes none.
    init(isRecording: Bool, isSpeaking: Bool, offer: ChatListenOffer?) {
        isPlayEnabled = Self.playIsEnabled(isRecording: isRecording)
        if isSpeaking {
            listen = .stop
        } else if let offer {
            listen = .listen(offer, isEnabled: !isRecording)
        } else {
            listen = .hidden
        }
    }

    /// Whether a Play button can be tapped: not while a recording runs.
    static func playIsEnabled(isRecording: Bool) -> Bool {
        !isRecording
    }
}
