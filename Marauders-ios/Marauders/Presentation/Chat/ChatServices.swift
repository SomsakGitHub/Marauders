//
//  ChatServices.swift
//  Marauders
//

import Foundation

/// The voice half of the chat objects that live as long as the app. There is one of each for the whole session: one
/// coordinator, so that one output sounds at a time (a voice message, a spoken translation, a recording); one playback
/// and one listen model; and one registry of composers, which keeps one composer for each conversation.
@MainActor
struct ChatVoiceServices {
    /// The review card and the recording of each conversation, which survive leaving the conversation.
    let composers: ChatVoiceComposerRegistry
    /// What each voice message is doing, and the cache of the audio it plays.
    let playback: ChatVoicePlayback
    /// Which message has its translation spoken aloud.
    let listen: ChatListenModel
    /// The audio output that the composers, the playback and the listen model share.
    let coordinator: ChatAudioCoordinator

    /// Drops what belongs to the viewer who signed out: every output stops (speech and playback; a recording is ended
    /// by its composer's own reset, which comes next), every recording is cancelled and every card's file deleted, and
    /// the cached audio of the viewer's conversations is deleted. It leaves no composer, no cached file and no output
    /// running.
    func resetForSessionChange() {
        coordinator.stopAll()
        composers.reset()
        playback.reset()
    }
}

/// The chat objects that live as long as the app: the unread count, the outbox, the translations, the reading language
/// and the voice services. The composition root builds them once; the app shell and every chat screen share them.
@MainActor
struct ChatServices {
    let unread: ChatUnreadViewModel
    let outbox: ChatOutbox
    let translation: ChatTranslationModel
    let reading: ChatReadingLanguageStore
    let voice: ChatVoiceServices

    /// Drops what belongs to the viewer who signed in or out: the unread count, the outbox's items and drafts (and the
    /// recordings of the voice items), the voice services (outputs, composers' recordings and cards, cached audio), and
    /// the translations with their hints and queue. The reading language is the iPhone's and stays.
    func resetForSessionChange() {
        unread.reset()
        outbox.reset()
        voice.resetForSessionChange()
        translation.reset()
    }

    /// What `ContentView` runs when the viewer signs in or out: the reset above, then, after a sign-in, the new viewer's
    /// unread count (the unread loop can ask before the reset drops its answer). It is a task of its own, never inline
    /// work, as the feed's `restartForSessionChange()`: SwiftUI delivers the handler that calls it from inside the next
    /// write to an observed model, which can be the outbox's own write of an item's state, and a reset there would empty
    /// the items under an index computed before it. It returns the task so that a test can wait for it.
    @discardableResult
    func restartForSessionChange(signedIn: Bool) -> Task<Void, Never> {
        Task { @MainActor in
            resetForSessionChange()
            if signedIn { await unread.refresh() }
        }
    }
}
