//
//  ChatSpeechSpeaker.swift
//  Marauders
//

import AVFoundation
import Foundation

// MARK: - The seam

/// The part of `AVSpeechSynthesizer` that `ChatSpeechSpeaker` uses, for ONE text: the speaker makes a new engine for every
/// text it speaks and lets it go when the text is over. The real synthesizer makes a sound, so the tests stand a fake in
/// its place.
///
/// An engine is made with a closure, which it calls on the main actor when its text has ended, however it ended: spoken
/// to its end, or cancelled by the system. An engine may call it after it was stopped too, so the closure belongs to the
/// engine's text, and whoever made it finds out for itself whether that text is still the one that matters.
@MainActor
protocol SpeechSynthesizerEngine: AnyObject {
    /// Starts speaking `text` in the iPhone's voice for `languageTag`. False when the iPhone has no voice for that tag:
    /// nothing is spoken then, and not in any other voice either.
    func speak(_ text: String, languageTag: String) -> Bool
    /// Stops the text at once. Nothing happens when nothing is spoken.
    func stop()
}

// MARK: - The speaker

/// Speaks a translation aloud with `AVSpeechSynthesizer`, one text at a time, in the iPhone's own voice for the
/// language, and leaves the audio session as the voice player does.
///
/// The session (R40). `AVSpeechSynthesizer` plays through the app's shared audio session (`usesApplicationAudioSession`
/// stays at its default), and after a recording that session can be `.playAndRecord`, which sends speech to the
/// earpiece. So before it speaks, the speaker does what the player does before it plays, through the same code
/// (`prepareForChatPlayback()`), and nothing more: a `.playback` session is left as the feed set it, any other category
/// becomes `.playback`, the session is made active, and it is never deactivated afterwards. A session that will not be
/// made ready is logged and is not the end of it: another app may hold the session already, and the speech's own answer
/// decides.
///
/// One text, one engine, one turn (R41). Every text is spoken by an engine of its own, made with a closure that carries
/// the text's turn number, and the turns are counted up by the speaker and never reused. What the engine reports is
/// therefore always about a particular text, and the speaker acts on it only when that text is the one it speaks NOW:
/// the late word of a text that was stopped or replaced finds another turn, or none, and is dropped, even when the new
/// text has the same words. No object's identity is compared (an address can be used again once an object is freed), and
/// nothing that is not `Sendable` crosses to the main actor.
///
/// What `onFinished` hears: a text that ended on its own or that the system cancelled, once; and a text the system took
/// the sound away from (`ChatPlaybackEnds`: the session became inactive, the app left the screen, or the headphones were
/// taken away), which the speaker stops first, once. A text that `stop()` ended
/// or that a later `speak` replaced is never reported, because nobody is waiting for it. A text with nothing to say, or
/// no voice for its language (R44), is not spoken, never in the system's default voice, which would misread it, and is
/// reported at once.
final class ChatSpeechSpeaker: SpeechSpeaking {
    /// The text that is being spoken, and the engine that speaks it.
    private struct Utterance {
        /// Tells this text from every other one, also one that has the same words.
        let turn: Int
        let engine: SpeechSynthesizerEngine
    }

    private let audioSession: VoicePlaybackSession
    private let makeEngine: @MainActor (_ ended: @escaping @MainActor () -> Void) -> SpeechSynthesizerEngine
    private let notificationCenter: NotificationCenter
    private let notificationQueue: OperationQueue?
    private var current: Utterance?
    /// The observers of the system's ends of the text that is spoken (`ChatPlaybackEnds`); none otherwise.
    private var observers: [any NSObjectProtocol] = []
    /// The turns given out so far.
    private var turns = 0

    var onFinished: (@MainActor () -> Void)?

    /// - Parameters:
    ///   - audioSession: the shared audio session.
    ///   - makeEngine: makes the engine that speaks one text, which tells the closure it is given when the text ends.
    ///   - notificationCenter: where the system's notifications are posted.
    ///   - notificationQueue: where those notifications are handled: the main queue; a test passes nil to see the effect
    ///     of a notification as it posts one.
    init(
        audioSession: VoicePlaybackSession = SystemVoicePlaybackSession(),
        makeEngine: @escaping @MainActor (_ ended: @escaping @MainActor () -> Void) -> SpeechSynthesizerEngine = {
            SystemSpeechSynthesizerEngine(ended: $0)
        },
        notificationCenter: NotificationCenter = .default,
        notificationQueue: OperationQueue? = .main
    ) {
        self.audioSession = audioSession
        self.makeEngine = makeEngine
        self.notificationCenter = notificationCenter
        self.notificationQueue = notificationQueue
    }

    /// A safety net, not a way to end a text: whoever owns the speaker stops it before it lets go. If it does not, the
    /// voice does not talk on with nobody left to stop it.
    isolated deinit {
        ChatPlaybackEnds.remove(observers, from: notificationCenter)
        current?.engine.stop()
    }

    func speak(_ text: String, languageTag: String) {
        // What was spoken is replaced, and nobody is told about it.
        stop()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            onFinished?()
            return
        }
        do {
            try audioSession.prepareForChatPlayback()
        } catch {
            AppLog.error("voice", "audio session not made ready to speak: \(Self.describe(error))")
        }
        turns += 1
        let turn = turns
        let engine = makeEngine { [weak self] in self?.utteranceEnded(turn: turn) }
        // The utterance is the speaker's before the engine is asked, so an end that arrives inside `speak` is heard.
        current = Utterance(turn: turn, engine: engine)
        // And the system's ends are watched from then on; whichever end comes first takes the observers away.
        observers = ChatPlaybackEnds.observe(center: notificationCenter, queue: notificationQueue) { [weak self] in
            self?.endedBySystem(turn: turn)
        }
        if !engine.speak(text, languageTag: languageTag) {
            // No voice for the language: the same end as any other, which is heard once.
            utteranceEnded(turn: turn)
        }
    }

    func stop() {
        guard let ending = current else { return }
        // Forgotten before it is stopped, so an engine that reports its own stop from inside `stop()` is not heard.
        current = nil
        stopObserving()
        ending.engine.stop()
    }

    // MARK: Helpers

    /// An engine says its text ended. It is the end of the text that speaks now only when its turn is the current one;
    /// otherwise it is a late word of a text that was stopped or replaced, and changes nothing.
    private func utteranceEnded(turn: Int) {
        guard current?.turn == turn else { return }
        current = nil
        stopObserving()
        onFinished?()
    }

    /// The system took the sound away (`ChatPlaybackEnds`) from the text of `turn`: it is stopped, so it does not speak
    /// on (on the loudspeaker, after the headphones went), and its end is told once. The engine's own word about that
    /// stop finds no current text and is dropped, as is a word for a text that already ended or was replaced.
    private func endedBySystem(turn: Int) {
        guard let ending = current, ending.turn == turn else { return }
        current = nil
        stopObserving()
        ending.engine.stop()
        onFinished?()
    }

    private func stopObserving() {
        ChatPlaybackEnds.remove(observers, from: notificationCenter)
        observers = []
    }

    /// The domain and code of an error: enough to find it again, and no description, which could carry a text.
    private static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}

// MARK: - The system's side of the seam

/// `AVSpeechSynthesizer` behind `SpeechSynthesizerEngine`, for one text. It is the synthesizer's delegate: the system
/// calls a delegate on a thread of its choosing, so each call hops to the main actor before it tells anyone, and a call
/// whose hop is still on its way when the engine is let go tells nobody.
final class SystemSpeechSynthesizerEngine: NSObject, SpeechSynthesizerEngine, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private let ended: @MainActor () -> Void

    init(ended: @escaping @MainActor () -> Void) {
        self.ended = ended
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String, languageTag: String) -> Bool {
        // The voice for exactly this tag, or nothing: the system's default voice would read the text in the wrong language.
        guard let voice = AVSpeechSynthesisVoice(language: languageTag) else { return false }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        synthesizer.speak(utterance)
        return true
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.ended() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in self?.ended() }
    }
}
