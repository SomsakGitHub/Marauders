//
//  ChatVoiceBubbleContent.swift
//  Marauders
//

import Foundation

extension ChatVoice {
    /// "Voice message 0:12": the one line that shows a voice message as a whole wherever there is no room for a player (the
    /// inbox row, the line of a message that was not sent), whatever the message's text. ONE key and one helper, so the
    /// lines cannot drift apart.
    var previewText: String {
        String(localized: "Voice message \(durationText)")
    }

    /// The length as VoiceOver says it, "12 seconds" or "1 minute, 5 seconds", and not as "0:12" is read out. The same
    /// whole seconds, rounded up, as `durationText` shows, so a message never sounds shorter than it reads.
    var spokenLength: String {
        // The same rule as `durationText`, without its text: 1 ms is a second, 59,600 ms is a minute.
        let seconds = durationMs <= 0 ? 0 : (durationMs - 1) / 1000 + 1
        return Duration.seconds(seconds).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
    }
}

extension ChatOutbox.Item {
    /// Whether the item has text of its own to show under its bubble: a text item always, and a voice item when it was
    /// written down as something a reader can see. A voice item with a blank transcript is the bubble alone.
    var hasVisibleText: Bool {
        CommentRules.hasVisibleCharacter(body)
    }
}

/// What a voice bubble says for one state of its message, as a plain value the view is drawn from: the symbol and label of
/// its button, its length, and what VoiceOver says of it. The progress is not part of it (R55): the playback publishes it
/// about ten times a second, and a bubble whose content did not change is not redrawn, so only the thin bar, which reads the
/// progress itself, moves.
struct ChatVoiceBubbleContent: Equatable {
    /// What the message is doing, without how far it has got.
    enum Phase: Equatable {
        case idle
        case loading
        case playing
        case paused
        /// The audio did not load, or the player could not play it. A tap tries again.
        case failed
    }

    /// Whose bubble it is, which names it: a delivered message, or one of the viewer's that is not delivered yet (R52).
    enum Subject: Equatable {
        case message
        case unsent
    }

    let voice: ChatVoice
    let phase: Phase
    let subject: Subject

    init(voice: ChatVoice, state: ChatVoicePlayback.State, subject: Subject = .message) {
        self.voice = voice
        self.subject = subject
        switch state {
        case .idle: phase = .idle
        case .loading: phase = .loading
        case .playing: phase = .playing
        case .paused: phase = .paused
        case .failed: phase = .failed
        }
    }

    /// How far the sound has played, from 0 to 1, for the bar. The one thing a state says that a bubble's content does not.
    static func progress(of state: ChatVoicePlayback.State) -> Double {
        switch state {
        case .playing(let progress), .paused(let progress):
            return progress.isFinite ? min(max(progress, 0), 1) : 0
        case .idle, .loading, .failed:
            return 0
        }
    }

    /// "0:12", as the bubble shows it.
    var durationText: String { voice.durationText }

    /// Pause while the message plays, Play otherwise (a message that did not load is played again by the same button).
    var playSymbol: String { phase == .playing ? "pause.fill" : "play.fill" }

    /// What the button is called for VoiceOver.
    var playLabel: String { phase == .playing ? String(localized: "Pause") : String(localized: "Play") }

    /// A spinner stands in for the symbol while the audio is on its way.
    var showsSpinner: Bool { phase == .loading }

    /// "Playing" or "Paused" while the message is either, nil otherwise.
    var stateText: String? {
        switch phase {
        case .playing: String(localized: "Playing")
        case .paused: String(localized: "Paused")
        case .idle, .loading, .failed: nil
        }
    }

    /// The line under the bubble that says the audio did not load and is also a button that tries again, nil otherwise.
    var failureText: String? {
        phase == .failed ? String(localized: "Couldn't load this voice message. Tap to try again.") : nil
    }

    /// What the bubble is called: "Voice message" for a message, and for one that is not delivered yet the same line the
    /// rest of the app shows for it ("Voice message 0:12"), never its text, which is empty for audio only.
    var accessibilityLabel: String {
        switch subject {
        case .message: String(localized: "Voice message")
        case .unsent: voice.previewText
        }
    }

    /// The length and the state, "12 seconds, Playing". The label of an unsent bubble carries the length already, so its
    /// value is the state alone.
    var accessibilityValue: String {
        let length: String? = subject == .message ? voice.spokenLength : nil
        return [length, stateText].compactMap { $0 }.joined(separator: ", ")
    }

    /// What the Play button says as its value, for every bubble: the length and, while the message plays or is paused, the
    /// state, "12 seconds, Playing". The button is the element VoiceOver lands on, and "Play" alone says neither what it
    /// plays nor for how long. The bubble's own value leaves the length out for a message that is not delivered yet, because
    /// that bubble's label has it; the button has no such label, so it says the length for both.
    var playValue: String {
        [voice.spokenLength, stateText].compactMap { $0 }.joined(separator: ", ")
    }
}
