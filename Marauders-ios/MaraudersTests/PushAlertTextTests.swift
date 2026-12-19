//
//  PushAlertTextTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The catalog is read where it lies in the repository, through this file's own path: the tests run where the sources
/// are, which is a simulator and not an iPhone (the same rule as `LocalizationCatalogTests`).
private let sourcesAreReadable: Bool = {
    #if targetEnvironment(simulator)
        return true
    #else
        return false
    #endif
}()

/// The words of a follow notice. The Worker sends only a key and the handle (`loc-key` `push.follow.body`, `loc-args`
/// `["@alice"]`), and the text is the app's: iOS looks the key up in the app's own strings in the language of the iPhone.
/// The tests read the strings of the built app (`en.lproj` and `th.lproj`) and not `Bundle.localizedString`, which
/// answers in the language of the test run (English, pinned by the shared scheme).
@MainActor
struct PushAlertTextTests {
    private static let key = "push.follow.body"

    /// The text `key` has in the built app's `<language>.lproj/Localizable.strings`: what iOS shows for a notice on an
    /// iPhone that is set to that language.
    private func compiledText(language: String) throws -> String {
        let path = try #require(
            Bundle.main.path(
                forResource: "Localizable", ofType: "strings", inDirectory: nil, forLocalization: language),
            "the app bundle has no \(language).lproj/Localizable.strings")
        let strings = try #require(NSDictionary(contentsOfFile: path) as? [String: String])
        return try #require(strings[Self.key], "\(language).lproj/Localizable.strings has no \(Self.key)")
    }

    @Test func theEnglishNoticeSaysWhoStartedFollowing() throws {
        let text = try compiledText(language: "en")

        #expect(text != Self.key, "the key itself is not the text")
        #expect(StringCatalogAudit.placeholders(of: text) == [1: "@"], "the one loc-arg, the handle, goes in once")
        #expect(String(format: text, "@alice") == "@alice started following you")
    }

    @Test func theThaiNoticeSaysWhoStartedFollowing() throws {
        let text = try compiledText(language: "th")

        #expect(text != Self.key, "the key itself is not the text")
        #expect(StringCatalogAudit.placeholders(of: text) == [1: "@"], "the one loc-arg, the handle, goes in once")
        #expect(String(format: text, "@alice") == "@alice เริ่มติดตามคุณ")
    }

    // MARK: - The catalog entry

    private static let catalogFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // MaraudersTests
        .deletingLastPathComponent()  // Marauders-ios
        .appending(path: "Marauders/Resources/Localizable.xcstrings")

    /// The key is a name and no sentence of the sources, so nothing in the code makes Xcode extract it: it is written
    /// out, and marked `manual` so that Xcode never treats it as a key the sources dropped (a stale key is skipped by
    /// `LocalizationCatalogTests` and, with it, its missing Thai). Both languages are written, since the English text
    /// cannot be taken from the key.
    @Test(.enabled(if: sourcesAreReadable))
    func theCatalogHoldsTheNoticeAsAManualEntryWithBothTextsTranslated() throws {
        let data = try Data(contentsOf: Self.catalogFile)
        let object = try JSONSerialization.jsonObject(with: data)
        let catalog = try #require(object as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: [String: Any]])
        let entry = try #require(strings[Self.key], "Localizable.xcstrings has no \(Self.key)")

        #expect(entry["extractionState"] as? String == "manual")
        let localizations = try #require(entry["localizations"] as? [String: [String: Any]])
        for language in ["en", "th"] {
            let unit = localizations[language]?["stringUnit"] as? [String: String]
            #expect(unit?["state"] == "translated", "\(language): translated")
            #expect(unit?["value"]?.isEmpty == false, "\(language): has a text")
        }
    }
}
