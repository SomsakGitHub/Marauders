//
//  ChatSpokenLanguageStoreTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The language the sender last said they spoke, kept per iPhone. Every test runs on a suite of its own.
@MainActor
struct ChatSpokenLanguageStoreTests {
    private let suite = ThrowawayDefaults()

    @Test func nothingIsRememberedBeforeTheSenderChooses() {
        #expect(ChatSpokenLanguageStore(defaults: suite.defaults).last == nil)
    }

    @Test func theLastLanguagePersistsAcrossInstances() {
        ChatSpokenLanguageStore(defaults: suite.defaults).last = "ru"

        #expect(ChatSpokenLanguageStore(defaults: suite.defaults).last == "ru")
    }

    @Test func aNewChoiceReplacesTheOldOne() {
        let store = ChatSpokenLanguageStore(defaults: suite.defaults)
        store.last = "ru"

        store.last = "th"

        #expect(store.last == "th")
        #expect(ChatSpokenLanguageStore(defaults: suite.defaults).last == "th")
    }

    @Test func clearingTheChoiceForgetsItEvenInANewInstance() {
        let store = ChatSpokenLanguageStore(defaults: suite.defaults)
        store.last = "ru"

        store.last = nil

        #expect(store.last == nil)
        #expect(ChatSpokenLanguageStore(defaults: suite.defaults).last == nil)
    }

    /// The key is what an installed app keeps its choice under, so a rename would forget every sender's choice.
    @Test func theChoiceIsKeptUnderTheKeyOfTheIPhone() {
        ChatSpokenLanguageStore(defaults: suite.defaults).last = "th"

        #expect(suite.defaults.string(forKey: "chat.spokenLanguage") == "th")
    }

    /// One store per iPhone, not one per conversation: two stores on the same defaults are one memory.
    @Test func twoStoresOnTheSameDefaultsShareTheChoice() {
        let first = ChatSpokenLanguageStore(defaults: suite.defaults)
        let second = ChatSpokenLanguageStore(defaults: suite.defaults)

        first.last = "ru"

        #expect(second.last == "ru")
    }

    @Test func aStoreOnOtherDefaultsDoesNotSeeTheChoice() {
        let other = ThrowawayDefaults()
        ChatSpokenLanguageStore(defaults: suite.defaults).last = "ru"

        #expect(ChatSpokenLanguageStore(defaults: other.defaults).last == nil)
    }
}
