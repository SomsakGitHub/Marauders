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
}
