//
//  UITestCaptionFixtureTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The Thai caption the UI tests ask for with `UITEST_FOREIGN_CAPTION`, and the fixed English text the UI-test
/// translation engine gives it. The repository is asked directly (`arguments:`), so no launch argument is needed.
@MainActor
struct UITestCaptionFixtureTests {
    private func captions(_ arguments: [String]) async throws -> [String?] {
        let page = try await UITestFeedRepository(mode: .mockPopulated, arguments: arguments)
            .fetchFeed(limit: 10, cursor: nil)
        return page.items.map(\.caption)
    }

    // MARK: - The launch arguments

    @Test func theForeignFlagGivesTheClipAThaiCaption() async throws {
        let shown = try await captions(["UITEST_FOREIGN_CAPTION"])

        #expect(shown == [UITestFeedRepository.foreignCaption])
    }

    @Test func theForeignFlagWithTheLongFlagGivesTheLongThaiCaption() async throws {
        let shown = try await captions(["UITEST_FOREIGN_CAPTION", "UITEST_LONG_CAPTION"])

        #expect(shown == [UITestFeedRepository.longForeignCaption])
        #expect(UITestFeedRepository.longForeignCaption.count <= 500)
    }

    @Test func noCaptionStillWins() async throws {
        let shown = try await captions(["UITEST_FOREIGN_CAPTION", "UITEST_NO_CAPTION"])

        #expect(shown == [nil])
    }

    @Test func withoutTheFlagsTheClipKeepsItsOwnCaption() async throws {
        let shown = try await captions([])

        #expect(shown == ["UI test clip"])
    }

    // MARK: - What the viewer is offered

    @Test func theEnglishViewerIsOfferedATranslationOfBothThaiCaptions() {
        for text in [UITestFeedRepository.foreignCaption, UITestFeedRepository.longForeignCaption] {
            #expect(
                CommentTranslation.source(forText: text, declaredLanguage: nil, target: .english) == .known("th"),
                "\(text)")
        }
    }

    @Test func theUITestEngineTranslatesTheForeignCaptionToAFixedEnglishText() async throws {
        let id = UUID()

        let outcomes = try await UITestChatTranslationEngine().translate(
            [ChatTranslationItem(id: id, text: UITestFeedRepository.foreignCaption)], from: "th", to: "en")

        #expect(
            outcomes == [
                ChatTranslationOutcome(id: id, text: "Morning market in Chiang Mai, so delicious.", sourceCode: "th")
            ])
    }
}
