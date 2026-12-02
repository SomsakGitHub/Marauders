//
//  ChatTranslationConfigurationTests.swift
//  MaraudersTests
//

import Foundation
import Testing
@preconcurrency import Translation

@testable import Marauders

/// The hosted session's `.translationTask` runs its action only when its configuration changes, so every request must
/// produce a configuration unequal to the one before it, even for the same pair.
@MainActor
struct ChatTranslationConfigurationTests {
    private let thai = Locale.Language(identifier: "th")
    private let english = Locale.Language(identifier: "en")
    private let japanese = Locale.Language(identifier: "ja")

    @Test func twoRequestsOfOnePairGiveUnequalConfigurations() {
        let first = ChatTranslationConfiguration.next(after: nil, source: thai, target: english)
        let second = ChatTranslationConfiguration.next(after: first, source: thai, target: english)

        #expect(first != second)
    }

    @Test func aThirdRequestOfThePairIsUnequalToTheSecond() {
        let first = ChatTranslationConfiguration.next(after: nil, source: thai, target: english)
        let second = ChatTranslationConfiguration.next(after: first, source: thai, target: english)
        let third = ChatTranslationConfiguration.next(after: second, source: thai, target: english)

        #expect(third != second)
        #expect(third != first)
        #expect(third.source == thai)
        #expect(third.target == english)
    }

    @Test func aDifferentPairGetsTheNewSourceAndTarget() {
        let first = ChatTranslationConfiguration.next(after: nil, source: thai, target: english)
        let next = ChatTranslationConfiguration.next(after: first, source: japanese, target: english)

        #expect(next.source == japanese)
        #expect(next.target == english)
        #expect(next != first)
    }

    @Test func aNilSourceRenewsForTheSamePair() {
        let first = ChatTranslationConfiguration.next(after: nil, source: nil, target: english)
        let second = ChatTranslationConfiguration.next(after: first, source: nil, target: english)

        #expect(second != first)
        #expect(second.source == nil)
        #expect(second.target == english)
    }

    @Test func aNilSourceAfterAKnownSourceIsADifferentPair() {
        let first = ChatTranslationConfiguration.next(after: nil, source: thai, target: english)
        let next = ChatTranslationConfiguration.next(after: first, source: nil, target: english)

        #expect(next.source == nil)
        #expect(next.target == english)
        #expect(next != first)
    }

    @Test func aPairThatGoesAThenBThenAIsUnequalAtEachStep() {
        let a1 = ChatTranslationConfiguration.next(after: nil, source: thai, target: english)
        let b = ChatTranslationConfiguration.next(after: a1, source: japanese, target: english)
        let a2 = ChatTranslationConfiguration.next(after: b, source: thai, target: english)

        #expect(b != a1)
        #expect(a2 != b)
        #expect(a2.source == thai)
    }
}
