//
//  VoiceTranscriptionPlanTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The languages a voice message can be written down in: exactly the two that were measured on real voices, Thai and
/// Russian, both through Dictation.
@Suite
struct VoiceTranscriptionPlanTests {
    @Test func theTableIsThaiThenRussian() {
        #expect(
            VoiceTranscriptionPlan.entries == [
                VoiceTranscriptionPlan.Entry(languageCode: "th", localeIdentifier: "th-TH"),
                VoiceTranscriptionPlan.Entry(languageCode: "ru", localeIdentifier: "ru-RU"),
            ])
    }

    @Test func bothRowsAreFoundByTheirLanguage() {
        #expect(VoiceTranscriptionPlan.entry(forLanguage: "th")?.localeIdentifier == "th-TH")
        #expect(VoiceTranscriptionPlan.entry(forLanguage: "ru")?.localeIdentifier == "ru-RU")
    }

    @Test(arguments: ["en", "uk"])
    func aLanguageWithNoRowHasNoEntry(code: String) {
        #expect(VoiceTranscriptionPlan.entry(forLanguage: code) == nil)
    }

    @Test func theEnabledCodesFollowTheTable() {
        #expect(VoiceTranscriptionPlan.enabledLanguageCodes == ["th", "ru"])
    }
}
