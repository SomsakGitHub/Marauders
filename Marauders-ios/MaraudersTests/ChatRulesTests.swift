//
//  ChatRulesTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatRulesTests {
    @Test func normalizedTrimsAndKeepsInnerLineBreaks() {
        #expect(ChatRules.normalized("  hello\nthere \n") == "hello\nthere")
        #expect(ChatRules.normalized("one\n\ntwo") == "one\n\ntwo")
    }

    /// RF 1: the app counts Unicode code points, as the Worker (`[...body].length`) and Postgres (`char_length`) do, so
    /// a message that fits here fits there. `ที่` is one character of three code points and `😀` is one code point of two
    /// UTF-16 units.
    @Test func aThousandCodePointsFitAndOneMoreDoesNot() {
        #expect(ChatRules.maxCharacters == 1000)

        let thai = String(repeating: "ที่", count: 333)  // 999 code points
        #expect(ChatRules.normalized(thai) == thai)
        #expect(ChatRules.normalized(thai + "ก") == thai + "ก")  // exactly 1,000
        #expect(ChatRules.normalized(thai + "กก") == nil)  // 1,001
        #expect(ChatRules.normalized(String(repeating: "ที่", count: 334)) == nil)  // 1,002

        let faces = String(repeating: "😀", count: 1000)
        #expect(ChatRules.normalized(faces) == faces)
        #expect(ChatRules.normalized(faces + "😀") == nil)

        let letters = String(repeating: "x", count: 1000)
        #expect(ChatRules.normalized(letters) == letters)
        #expect(ChatRules.normalized(letters + "x") == nil)
    }

    /// Sharing the comments' rule must not move the comments' own limit.
    @Test func theCommentsKeepTheirLimitOfFiveHundred() {
        let fits = String(repeating: "x", count: 500)
        #expect(CommentRules.normalized(fits) == fits)
        #expect(CommentRules.normalized(String(repeating: "x", count: 501)) == nil)
    }

    @Test func theCommentRuleTakesTheLimitAsAParameter() {
        let ten = String(repeating: "x", count: 10)
        #expect(CommentRules.normalized(ten, maxCharacters: 10) == ten)
        #expect(CommentRules.normalized(ten + "x", maxCharacters: 10) == nil)
        #expect(CommentRules.normalized(ten + "x", maxCharacters: 11) == ten + "x")
    }

    @Test func textNobodyCanSeeIsRefused() {
        // The comments' rule: whitespace, controls, zero-width and directional marks, variation selectors, the Hangul
        // fillers, the Braille blank and the object replacement character draw nothing.
        let invisible = [
            "", "   \n\t ", "\u{200B}", "\u{200C}\u{200D}", "\u{2060}", "\u{FEFF}", "\u{00AD}", "\u{2800}", "\u{3164}",
            "\u{FE0F}", "\u{FFFC}", "\u{0000}", "\u{0085}", " \u{200B} \u{00A0} \n",
        ]
        for text in invisible {
            #expect(ChatRules.normalized(text) == nil, "\(text.unicodeScalars.map(\.value))")
        }
        // The same characters inside real text are kept.
        #expect(ChatRules.normalized("a\u{200B}b") == "a\u{200B}b")
    }

    @Test func theIntervalsAreFiveAndSixtySeconds() {
        #expect(ChatRules.openConversationPollInterval == .seconds(5))
        #expect(ChatRules.unreadPollInterval == .seconds(60))
    }

    @Test func aPageHoldsThirtyMessages() {
        #expect(ChatRules.pageSize == 30)
    }
}
