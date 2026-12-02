//
//  ChatServices.swift
//  Marauders
//

import Foundation

/// The chat objects that live as long as the app: the unread count, the outbox, the translations and the reading
/// language. The composition root builds them once; the app shell and every chat screen share them.
@MainActor
struct ChatServices {
    let unread: ChatUnreadViewModel
    let outbox: ChatOutbox
    let translation: ChatTranslationModel
    let reading: ChatReadingLanguageStore

    /// Drops what belongs to the viewer who signed in or out: the unread count, the outbox's items and drafts, and the
    /// translations with their hints and queue. The reading language is the iPhone's and stays.
    func resetForSessionChange() {
        unread.reset()
        outbox.reset()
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
