//
//  ModerationRulesTests.swift
//  Marauders
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ModerationRulesTests {
    // MARK: - Counting a note (Review Focus 1)

    /// The Worker counts `[...note].length` and Postgres `char_length`, which are code points, so the app counts Unicode
    /// scalars: a note that fits here fits there. `ที่` is one character of three scalars and `😀` is two UTF-16 units.
    @Test func aNoteIsCountedInUnicodeScalarsLikeTheWorkerAndPostgres() {
        let emoji = String(repeating: "😀", count: 300)
        let thai = String(repeating: "ที่", count: 100)

        #expect(ModerationRules.noteLength(emoji) == 300)
        #expect(ModerationRules.noteLength(thai) == 300)
        #expect(ModerationRules.noteLength("e\u{301}") == 2)
        #expect(ModerationRules.noteLength("") == 0)

        // The other two ways to count disagree: a UTF-16 length (JavaScript's `.length`) says 600 for the first note, and
        // Swift's `String.count`, which counts what a reader sees as one character, says 100 for the second and 1 for
        // the third.
        #expect(emoji.utf16.count == 600)
        #expect(thai.count == 100)
        #expect("e\u{301}".count == 1)
    }

    @Test func threeHundredCharactersFitAndThreeHundredAndOneDoNot() {
        #expect(ModerationRules.noteLimit == 300)

        // Each unit and how many scalars it has: a note of 300 scalars is exactly at the limit whatever it is made of.
        for (unit, scalars) in [("😀", 1), ("ที่", 3), ("a", 1), ("e\u{301}", 2)] {
            let atLimit = String(repeating: unit, count: 300 / scalars)
            #expect(ModerationRules.noteLength(atLimit) <= ModerationRules.noteLimit, "\(unit) at the limit")
            #expect(ModerationRules.noteLength(atLimit + "x") > ModerationRules.noteLimit, "\(unit) over the limit")
        }
    }

    // MARK: - The note that is sent

    @Test func aNoteIsTrimmedOfWhitespaceAndNewlines() {
        #expect(ModerationRules.normalizedNote("  hi \n") == "hi")
        #expect(ModerationRules.normalizedNote("\n\t ที่นี่ \r\n") == "ที่นี่")
    }

    @Test func aBlankNoteIsNone() {
        #expect(ModerationRules.normalizedNote("") == nil)
        #expect(ModerationRules.normalizedNote("  \n") == nil)
        #expect(ModerationRules.normalizedNote(" \t\r\n ") == nil)
    }

    @Test func whatIsInsideTheNoteIsKept() {
        #expect(ModerationRules.normalizedNote("one\ntwo  three") == "one\ntwo  three")
        #expect(ModerationRules.normalizedNote("😀 e\u{301} 😀") == "😀 e\u{301} 😀")
    }

    /// The Worker refuses a note over the limit (422) and the sheet stops it before then: nothing here may shorten one
    /// silently, or a note that is too long would be sent as if it were not.
    @Test func aNoteThatIsTooLongIsNotCut() {
        let tooLong = String(repeating: "😀", count: ModerationRules.noteLimit + 1)

        #expect(ModerationRules.normalizedNote(tooLong) == tooLong)
        #expect(ModerationRules.noteLength(tooLong) == ModerationRules.noteLimit + 1)
    }

    // MARK: - The entities

    /// The raw values are what the Worker takes (`REPORT_REASONS`), and the order is the sheet's.
    @Test func theReasonsAreTheWorkersCodesInTheOrderOfTheSheet() {
        #expect(
            ReportReason.allCases.map(\.rawValue) == [
                "spam", "harassment", "sexual", "violence", "hate", "private_info", "other",
            ])
        #expect(ReportReason.privateInfo.id == "private_info")
    }

    @Test func aBlockedAccountIsKnownByItsNormalizedHandle() {
        let withoutAt = BlockedAccount(handle: "alice", avatarURL: nil)
        let upperCase = BlockedAccount(handle: "@ALICE", avatarURL: nil)

        #expect(BlockedAccount(handle: "@Alice", avatarURL: nil).id == "@alice")
        #expect(withoutAt.id == upperCase.id)
    }
}
