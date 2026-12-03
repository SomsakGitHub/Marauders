//
//  ChatSpokenLanguageStore.swift
//  Marauders
//

import Foundation

/// The language the sender last said they spoke in a voice message, kept per iPhone and not per conversation: the
/// language a person speaks is theirs, not the chat's. The review card starts in it when the iPhone can write it down.
///
/// The store keeps what it is given. It is the composer that gives it only languages the iPhone can write down.
@MainActor
final class ChatSpokenLanguageStore {
    private static let defaultsKey = "chat.spokenLanguage"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The base language code of the last choice. Nil until the sender made one.
    var last: String? {
        get { defaults.string(forKey: Self.defaultsKey) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: Self.defaultsKey)
            } else {
                defaults.removeObject(forKey: Self.defaultsKey)
            }
        }
    }
}
