//
//  SpeechSpeaking.swift
//  Marauders
//

import Foundation

/// Speaks a text aloud in a system voice on this iPhone, one text at a time. Nothing leaves the iPhone: the voice is the
/// one the iPhone has installed for the language.
///
/// The speaker shares the audio session with the feed, the voice player and the recorder, and it is as polite about it
/// as the voice player is (`VoicePlaying`): it makes sure the session is a `.playback` session and active before it
/// speaks, and it never gives the session up.
@MainActor
protocol SpeechSpeaking: AnyObject {
    /// Speaks `text` in the iPhone's voice for `languageTag` (a BCP-47 tag such as "ru-RU"), and replaces what was being
    /// spoken: that text ends, and `onFinished` is not told about it. A text with nothing to say, or a language the
    /// iPhone has no voice for (the voice may have been removed since the caller asked for it), is not spoken, and not
    /// in any other voice either, which would misread it: `onFinished` is told, once, at once.
    func speak(_ text: String, languageTag: String)

    /// Stops what is being spoken, at once. `onFinished` is not told, because whoever stops the speech is not waiting
    /// for it. Nothing happens when nothing is spoken.
    func stop()

    /// Called once when the text that is being spoken ends: it was spoken to its end, the system cancelled it, it could
    /// not be spoken, or the system took the sound away (the audio session became inactive, the app left the screen, or
    /// the headphones in use were taken away), which stops it. It is never called for a text that `stop()` or a later `speak` ended, not even if the system
    /// reports that text's end a moment after, so the owner may take every call to be about the text it asked for last.
    var onFinished: (@MainActor () -> Void)? { get set }
}
