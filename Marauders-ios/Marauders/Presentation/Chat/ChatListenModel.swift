//
//  ChatListenModel.swift
//  Marauders
//

import Foundation
import Observation

/// What a message's Listen button offers: to speak its translation aloud in a voice of the reader's language.
struct ChatListenOffer: Equatable {
    /// The BCP-47 tag of the voice to speak in, as the voice chooser gave it for the reading language ("ru-RU").
    let languageTag: String
    /// The reading language's name in the interface language, for the button: "Listen in Russian".
    let languageName: String
}

/// Which message of the chat has its translation spoken aloud, and when a message offers it.
///
/// The offer (R42). A message offers its translation only when all of this holds, and the voice chooser, which scans the
/// voices installed on the iPhone, is asked last, so a row that fails an earlier rule never pays for the scan:
/// the message is someone else's; what it shows is a translation (its caption is `.translatedFrom`, so a message as
/// written, one being translated, one that was not translated and one under "Show originals" offer nothing); that text
/// has something to say (an audio-only message, or a translation that came back empty, never offers to speak nothing);
/// there is a reading language; and the iPhone has a voice for it.
///
/// One message at a time, and one output at a time (call 15). The state is kept per message id, so a page merge that
/// replaces message values cannot change it, and it is set before the audio output is taken, which stops a playing voice
/// message and a recording, and before the speaker is asked, so a speaker that finishes at once (a voice that was
/// removed since the offer) leaves the model not speaking (R43). Another output starting stops the speech through the
/// coordinator, which holds the model only weakly.
@MainActor
@Observable
final class ChatListenModel {
    /// The translation that was last asked of the speaker, while it is being spoken: nil when nothing is. The UI tests
    /// read it to see what the speaker was asked to say.
    private(set) var spokenText: String?

    /// The message whose translation is being spoken. Only one message is.
    private var speakingID: UUID?

    private let speaker: SpeechSpeaking
    private let voices: NarrationVoiceChoosing
    private let coordinator: ChatAudioCoordinator

    /// - Parameters:
    ///   - speaker: speaks the translations. It is the model's alone: one text at a time.
    ///   - voices: tells which languages the iPhone has a voice for.
    ///   - coordinator: the audio output the model shares with the voice messages and the recording. The model registers
    ///     itself with it.
    init(speaker: SpeechSpeaking, voices: NarrationVoiceChoosing, coordinator: ChatAudioCoordinator) {
        self.speaker = speaker
        self.voices = voices
        self.coordinator = coordinator
        speaker.onFinished = { [weak self] in self?.finished() }
        coordinator.register(.speech) { [weak self] in self?.stop() }
    }

    /// A safety net, not a way to end the speech: whoever owns the model stops it before it lets go. If it does not, the
    /// voice does not talk on with nobody left to stop it.
    isolated deinit {
        guard speakingID != nil else { return }
        speaker.stop()
        coordinator.didStop(.speech)
    }

    // MARK: The offer

    /// The offer to speak what `display` shows for `message`, or nil when there is none (see the rules above).
    func offer(for message: ChatMessage, display: ChatRowDisplay, readingLanguage: ListeningLanguage?)
        -> ChatListenOffer?
    {
        guard !message.fromViewer,
            case .translatedFrom = display.caption,
            !display.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            let readingLanguage,
            let languageTag = voices.voiceLanguageTag(for: readingLanguage)
        else { return nil }
        return ChatListenOffer(languageTag: languageTag, languageName: readingLanguage.displayName())
    }

    // MARK: Speaking

    func isSpeaking(_ id: UUID) -> Bool {
        speakingID == id
    }

    /// What a tap on a message's Listen button does: stops the message when it is the one that speaks, and otherwise
    /// speaks `text`, which replaces another message's translation that was being spoken (the speaker replaces what it
    /// says by itself, so the old one is not stopped first). `text` is what the message shows, and `offer` is the one
    /// the button was drawn from.
    func toggle(messageID: UUID, text: String, offer: ChatListenOffer) {
        if speakingID == messageID {
            stop()
            return
        }
        // The state first, then the output, then the voice, in that order (R43).
        speakingID = messageID
        spokenText = text
        coordinator.willStart(.speech)
        speaker.speak(text, languageTag: offer.languageTag)
    }

    /// Stops the speech and forgets which message it was. It is what the coordinator calls when another output starts,
    /// and leaving the conversation. Nothing happens when nothing is spoken, so it is safe to call at any time.
    func stop() {
        guard speakingID != nil else { return }
        speakingID = nil
        spokenText = nil
        speaker.stop()
        coordinator.didStop(.speech)
    }

    // MARK: Helpers

    /// The text ended on its own, or was cancelled by the system. The speaker says so only for the text that it speaks
    /// now (R41), so this is the message that was asked for last.
    private func finished() {
        guard speakingID != nil else { return }
        speakingID = nil
        spokenText = nil
        coordinator.didStop(.speech)
    }
}
