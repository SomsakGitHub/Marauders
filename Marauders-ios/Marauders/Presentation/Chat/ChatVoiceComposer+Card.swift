//
//  ChatVoiceComposer+Card.swift
//  Marauders
//

import Foundation

// The rules of the composer region of a conversation that no view should hold: what the region shows, when the microphone
// stands where the send arrow goes, and the words of the review card. They are plain functions of their arguments, so a
// unit test reaches each of them; `ChatVoiceComposerView` and `ChatConversationView` only ask.

extension ChatVoiceComposer {
    /// What the composer region of a conversation draws.
    enum Region: Equatable {
        /// The recording bar: a recording runs.
        case recording
        /// The review card.
        case card
        /// The text composer, with the microphone or the send arrow in it.
        case text
    }

    /// Which part of the composer region to draw.
    ///
    /// A recording that runs is drawn whatever `canSend` says: the other person can stop following in the middle of a
    /// recording, and a microphone that records with no bar to stop it would be a privacy bug. A card is drawn only while
    /// a message can be sent; when it cannot, the text composer is drawn, as it is for text, and the card waits in the
    /// registry and returns when `canSend` is true again.
    static func region(phase: Phase, canSend: Bool) -> Region {
        switch phase {
        case .recording: .recording
        case .review: canSend ? .card : .text
        case .idle: .text
        }
    }

    /// Whether the microphone stands where the send arrow does: the field is empty and a message can be sent. Text in the
    /// field shows the send arrow, and so does a conversation that cannot be written to, where the arrow is disabled.
    static func showsMicrophone(fieldIsEmpty: Bool, canSend: Bool) -> Bool {
        fieldIsEmpty && canSend
    }

    /// Whether there is nothing in the field that a reader could see. Spaces, line breaks and characters that draw
    /// nothing do not count, which is the rule a comment or a message already uses (`CommentRules.hasVisibleCharacter`);
    /// a draft that is too long to send is not empty.
    static func fieldIsEmpty(_ draft: String) -> Bool {
        !CommentRules.hasVisibleCharacter(draft)
    }
}

extension ChatVoiceComposer.TextState {
    /// The words the review card says for this state, as the spec's table has them, or nil for `.ready`, where the card
    /// shows the transcript itself.
    ///
    /// `languageName` is the name of the language of the card, as it is spoken in a sentence ("Russian"); only the speech
    /// pack's text uses it. That text is the same while the install runs, and never carries a number or a size: the
    /// progress is drawn as a bar next to it, and the system reports no size.
    func copy(languageName: String) -> String? {
        switch self {
        case .writing:
            String(localized: "Writing it down…")
        case .ready:
            nil
        case .nothingHeard:
            String(localized: "No words heard.")
        case .languageNotEnabled:
            String(localized: "Can't write down this language yet.")
        case .packMissing:
            String(localized: "To write down \(languageName), this iPhone needs a speech pack from Apple.")
        case .failed:
            String(localized: "Couldn't write this down.")
        case .noLanguageChosen:
            String(localized: "Choose the language you spoke.")
        }
    }
}
