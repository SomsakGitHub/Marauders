//
//  VoiceTranscriptTextTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// Thai word spaces: Dictation writes Thai with none, and Apple Translation misreads Thai without them. The spaces are
/// the only change: no character is lost, and any other language is left alone. These run the system's own Thai word
/// dictionary (`NLTokenizer`), on the Simulator as on a phone.
@Suite
struct VoiceTranscriptTextTests {
    private func withoutSpaces(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "")
    }

    @Test func thaiWrittenWithoutSpacesGainsWordSpacesAndLosesNothing() {
        let input = "เริ่มงานตอนเที่ยง"

        let spaced = VoiceTranscriptText.spaced(input, languageCode: "th")

        #expect(spaced.contains(" "))
        #expect(withoutSpaces(spaced) == input)
    }

    @Test func anExistingSpaceStaysOneSpaceWithNoneAtTheEnds() {
        let spaced = VoiceTranscriptText.spaced("สวัสดี ครับ", languageCode: "th")

        #expect(!spaced.contains("  "))
        #expect(!spaced.hasPrefix(" "))
        #expect(!spaced.hasSuffix(" "))
        #expect(withoutSpaces(spaced) == "สวัสดีครับ")
    }

    @Test(arguments: ["เริ่มงานตอนเที่ยง", "สวัสดี ครับ", "5 โมงครึ่ง iPhone", "  ไปกินข้าว   กัน  "])
    func spacingTwiceIsSpacingOnce(input: String) {
        let once = VoiceTranscriptText.spaced(input, languageCode: "th")

        #expect(VoiceTranscriptText.spaced(once, languageCode: "th") == once)
    }

    @Test func numbersAndLatinWordsInThaiLoseNoCharacter() {
        let input = "5 โมงครึ่ง iPhone"

        let spaced = VoiceTranscriptText.spaced(input, languageCode: "th")

        #expect(withoutSpaces(spaced) == withoutSpaces(input))
        #expect(spaced.contains("iPhone"))
        #expect(spaced.hasPrefix("5 "))
    }

    @Test func runsOfSpacesAndSpacesAtTheEndsGo() {
        let spaced = VoiceTranscriptText.spaced("  ไปกินข้าว   กัน  ", languageCode: "th")

        #expect(!spaced.contains("  "))
        #expect(!spaced.hasPrefix(" "))
        #expect(!spaced.hasSuffix(" "))
        #expect(withoutSpaces(spaced) == "ไปกินข้าวกัน")
    }

    @Test func russianComesBackUnchanged() {
        #expect(VoiceTranscriptText.spaced("привет как дела", languageCode: "ru") == "привет как дела")
    }

    @Test(arguments: ["เริ่มงานตอนเที่ยง", "  two  spaces  ", "hello world"])
    func anyTextInAnotherLanguageComesBackUnchanged(input: String) {
        #expect(VoiceTranscriptText.spaced(input, languageCode: "en") == input)
    }

    @Test(arguments: ["th", "ru", "en"])
    func emptyTextStaysEmpty(code: String) {
        #expect(VoiceTranscriptText.spaced("", languageCode: code) == "")
    }
}
