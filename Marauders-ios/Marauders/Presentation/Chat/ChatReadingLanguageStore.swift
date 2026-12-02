//
//  ChatReadingLanguageStore.swift
//  Marauders
//

import Foundation
import Observation

/// The language a viewer reads chat in: what the other person's messages are translated into. A viewer's explicit
/// choice wins; until they make one it is the listening language, read live, so a change in Settings moves the default
/// of a viewer who never chose a chat language. The choice is kept under a key of its own, and nothing here writes the
/// listening language, the dubbing setting or the Settings model list.
@MainActor
@Observable
final class ChatReadingLanguageStore {
    /// The store the app runs with, which the composition root builds once and the chat screens share. UI tests get a
    /// store on a suite of their own, cleared first, so they never read or keep a saved choice.
    static func forApp(
        defaults: UserDefaults = .standard, listening: ListeningLanguageStore
    ) -> ChatReadingLanguageStore {
        if AppRuntimeConfiguration.isUITesting {
            let suite = "marauders.uitest.chatreading"
            let uiTestDefaults = UserDefaults(suiteName: suite) ?? .standard
            uiTestDefaults.removePersistentDomain(forName: suite)
            return ChatReadingLanguageStore(defaults: uiTestDefaults, listening: listening)
        }
        return ChatReadingLanguageStore(defaults: defaults, listening: listening)
    }

    private static let defaultsKey = "chatReadingLanguage"

    private let defaults: UserDefaults
    private let listening: ListeningLanguageStore
    private(set) var explicit: ListeningLanguage?

    init(defaults: UserDefaults = .standard, listening: ListeningLanguageStore) {
        self.defaults = defaults
        self.listening = listening
        explicit = defaults.string(forKey: Self.defaultsKey).flatMap { ListeningLanguage(identifier: $0) }
    }

    /// What chat is read in: the explicit choice, or the listening language. Nil when the viewer chose none and the
    /// iPhone has no language the app can translate into.
    var language: ListeningLanguage? { explicit ?? listening.effective }

    /// Every language a viewer may read chat in. Chat is translated on the iPhone and never spoken, so unlike dubbing
    /// it asks for no voice and offers no filtered list.
    var choices: [ListeningLanguage] { ListeningLanguage.all }

    func choose(_ language: ListeningLanguage?) {
        explicit = language
        if let language {
            defaults.set(language.code, forKey: Self.defaultsKey)
        } else {
            defaults.removeObject(forKey: Self.defaultsKey)
        }
    }
}
