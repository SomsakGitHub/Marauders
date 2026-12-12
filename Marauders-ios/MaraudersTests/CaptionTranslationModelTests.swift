//
//  CaptionTranslationModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct CaptionTranslationModelTests {
    private static let url = URL(string: "https://cdn.example.com/a.mp4")!

    // The recognizer is sure of these (Thai, Ukrainian, English, Chinese) and unsure of "ok" (see
    // CommentTranslationTests and ChatTranslationModelTests).
    private static let thai = "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง"
    private static let ukrainian = "Привіт! Дякую за підписку."
    private static let english = "Hello, how are you doing today my friend?"
    private static let chinese = "今天天气很好，我们一起去公园玩吧。"

    private let en = ListeningLanguage.english
    private let th = ListeningLanguage.thai

    private func makeSUT() -> (CaptionTranslationModel, FakeChatTranslationEngine) {
        let engine = FakeChatTranslationEngine()
        return (CaptionTranslationModel(engine: engine), engine)
    }

    private func clip(_ caption: String?, id: UUID = UUID(), postedByViewer: Bool? = nil) -> FeedVideo {
        FeedVideo(id: id, streamURL: Self.url, caption: caption, postedByViewer: postedByViewer)
    }

    /// The engine was asked nothing at all.
    private func untouched(_ engine: FakeChatTranslationEngine) -> Bool {
        engine.calls.isEmpty && engine.statusRequests.isEmpty && engine.textStatusRequests.isEmpty
    }

    // MARK: - As written

    @Test func aCaptionInTheViewersLanguageIsAsWritten() async {
        let (model, engine) = makeSUT()
        let video = clip(Self.english)

        #expect(model.needsPreparing(video, target: en) == false)
        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(model.result(for: video, target: en) == .asWritten)
        #expect(untouched(engine))
    }

    @Test func noListeningLanguageMeansAsWritten() async {
        let (model, engine) = makeSUT()
        let video = clip(Self.thai)

        #expect(model.needsPreparing(video, target: nil) == false)
        let step = await model.prepare(video, target: nil)

        #expect(step == .settled)
        #expect(model.result(for: video, target: nil) == .asWritten)
        #expect(untouched(engine))
    }

    @Test func captionsWithNoWordsAreAsWritten() async {
        let (model, engine) = makeSUT()
        let captions: [String?] = [nil, "", "   ", "555", "😀🔥"]

        for caption in captions {
            let video = clip(caption)
            #expect(model.needsPreparing(video, target: en) == false, "caption \(String(describing: caption))")
            let step = await model.prepare(video, target: en)
            #expect(step == .settled, "caption \(String(describing: caption))")
            #expect(model.result(for: video, target: en) == .asWritten, "caption \(String(describing: caption))")
        }

        #expect(untouched(engine))
    }

    /// The recognizer places each of these in a language it is sure of or half sure of: a YouTube link is Polish (0.85),
    /// "#travel #food #bangkok" Indonesian (0.81), "www.example.com" English (0.80), a Thai hashtag Thai (1.0),
    /// "#songkran2026" Indonesian (0.52) and "@somchai @ploy" English (0.36). None of them has a word to translate.
    @Test func aCaptionOfOnlyALinkHashtagsOrMentionsIsAsWritten() async {
        let captions = [
            "https://youtu.be/dQw4w9WgXcQ", "www.example.com", "https://example.com/th/ตลาด", "#travel #food #bangkok",
            "#เชียงใหม่ #ตลาดเช้า", "#songkran2026", "@somchai @ploy", "  #travel\n#food  ",
        ]

        for target in [en, th] {
            let (model, engine) = makeSUT()
            for caption in captions {
                let video = clip(caption)
                #expect(
                    model.needsPreparing(video, target: target) == false, "caption \(caption) read in \(target.code)")
                let step = await model.prepare(video, target: target)
                #expect(step == .settled, "caption \(caption) read in \(target.code)")
                #expect(
                    model.result(for: video, target: target) == .asWritten,
                    "caption \(caption) read in \(target.code)")
            }
            #expect(untouched(engine))
        }
    }

    /// The whole caption is "Thai" to the recognizer (1.0) because of its tags, but its words are English.
    @Test func hashtagsInAnotherLanguageDoNotMakeAnEnglishCaptionForeign() async {
        let (model, engine) = makeSUT()
        let video = clip(Self.english + " #สวัสดีครับ #วันนี้เป็นอย่างไรบ้าง #เชียงใหม่ #ตลาดเช้า #อร่อยมากเลย")

        #expect(model.needsPreparing(video, target: en) == false)
        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(model.result(for: video, target: en) == .asWritten)
        #expect(untouched(engine))
    }

    /// The recognizer reads this Thai sentence with three English tags, a link and a mention as Indonesian (0.47), not
    /// Thai (1.0). The words decide the language; the whole caption, tags and link included, is what is translated.
    @Test func theLanguageOfAForeignCaptionComesFromItsWordsAndTheWholeCaptionIsTranslated() async {
        let (model, engine) = makeSUT()
        let caption = Self.thai + " #travel #food #bangkok https://youtu.be/dQw4w9WgXcQ @somchai"
        let video = clip(caption)

        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(engine.statusRequests == ["th-en"])
        #expect(engine.calls.map(\.items) == [[ChatTranslationItem(id: video.id, text: caption)]])
        #expect(model.result(for: video, target: en) == .translated(text: "en:" + caption, fromCode: "th"))
    }

    @Test func aClipTheViewerPostedIsNeverTranslated() async {
        let (model, engine) = makeSUT()
        let own = clip(Self.thai, postedByViewer: true)
        let someoneElses = clip(Self.thai, postedByViewer: false)

        #expect(model.needsPreparing(own, target: en) == false)
        let step = await model.prepare(own, target: en)

        #expect(step == .settled)
        #expect(model.result(for: own, target: en) == .asWritten)
        #expect(untouched(engine))
        #expect(model.needsPreparing(someoneElses, target: en) == true)
    }

    // MARK: - A known source

    @Test func anInstalledPairIsTranslatedByTheEngineAndKept() async {
        let (model, engine) = makeSUT()
        let video = clip(Self.thai)

        #expect(model.needsPreparing(video, target: en) == true)
        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(engine.statusRequests == ["th-en"])
        #expect(
            engine.calls == [
                .init(items: [ChatTranslationItem(id: video.id, text: Self.thai)], sourceCode: "th", targetCode: "en")
            ])
        #expect(model.result(for: video, target: en) == .translated(text: "en:" + Self.thai, fromCode: "th"))
        #expect(model.needsPreparing(video, target: en) == false)

        _ = await model.prepare(video, target: en)
        #expect(engine.calls.count == 1)
    }

    @Test func theTrimmedTextIsWhatIsTranslated() async {
        let (model, engine) = makeSUT()
        let video = clip("\n  " + Self.thai + "  \n")

        _ = await model.prepare(video, target: en)

        #expect(engine.calls.map(\.items) == [[ChatTranslationItem(id: video.id, text: Self.thai)]])
        #expect(model.result(for: video, target: en) == .translated(text: "en:" + Self.thai, fromCode: "th"))
    }

    @Test func aRegionalSourceCodeIsReducedToItsBaseCode() async {
        let (model, engine) = makeSUT()
        let video = clip(Self.chinese)

        _ = await model.prepare(video, target: en)

        #expect(engine.statusRequests == ["zh-en"])
        #expect(engine.calls.map(\.sourceCode) == ["zh"])
        #expect(model.result(for: video, target: en) == .translated(text: "en:" + Self.chinese, fromCode: "zh"))
    }

    @Test func aTranslationIsKeptPerLanguage() async {
        let (model, engine) = makeSUT()
        let video = clip(Self.ukrainian)

        _ = await model.prepare(video, target: en)
        _ = await model.prepare(video, target: th)

        #expect(engine.calls.map(\.targetCode) == ["en", "th"])
        #expect(model.result(for: video, target: en) == .translated(text: "en:" + Self.ukrainian, fromCode: "uk"))
        #expect(model.result(for: video, target: th) == .translated(text: "th:" + Self.ukrainian, fromCode: "uk"))
    }

    @Test func aDifferentCaptionTextDropsTheKeptTranslation() async {
        let (model, _) = makeSUT()
        let id = UUID()
        let before = clip(Self.ukrainian, id: id)
        _ = await model.prepare(before, target: en)

        let after = clip(Self.thai, id: id)

        #expect(model.result(for: after, target: en) == .asWritten)
        #expect(model.needsPreparing(after, target: en) == true)
    }

    @Test func aPairWhoseModelsAreMissingIsNotTranslatedAndSaysWhy() async {
        let (model, engine) = makeSUT()
        engine.setStatus(.downloadable, from: "th", to: "en")
        let video = clip(Self.thai)

        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(model.result(for: video, target: en) == .notTranslated(.modelsNotInstalled(fromCode: "th")))
        #expect(engine.calls.isEmpty)
    }

    @Test func anUnsupportedPairIsAsWrittenWithNothingKept() async {
        let (model, engine) = makeSUT()
        engine.setStatus(.unsupported, from: "th", to: "en")
        let video = clip(Self.thai)

        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(model.result(for: video, target: en) == .asWritten)
        #expect(engine.calls.isEmpty)
    }

    @Test func aMissingModelIsWorkedOutAgainWhenTheCaptionAppearsAgain() async {
        let (model, engine) = makeSUT()
        engine.setStatus(.downloadable, from: "th", to: "en")
        let video = clip(Self.thai)

        _ = await model.prepare(video, target: en)
        #expect(model.result(for: video, target: en) == .notTranslated(.modelsNotInstalled(fromCode: "th")))
        #expect(model.needsPreparing(video, target: en) == true)

        engine.setStatus(.installed, from: "th", to: "en")
        _ = await model.prepare(video, target: en)

        #expect(model.result(for: video, target: en) == .translated(text: "en:" + Self.thai, fromCode: "th"))
    }

    // MARK: - A session a screen hosts

    @Test func anEngineThatNeedsAHostedSessionLeavesTheTranslationToTheScreen() async {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let video = clip(Self.thai)

        let step = await model.prepare(video, target: en)

        #expect(step == .needsHostedSession(sourceCode: "th"))
        #expect(model.result(for: video, target: en) == .asWritten)

        model.complete(video, target: en, text: "Hello", fromCode: "th")

        #expect(model.result(for: video, target: en) == .translated(text: "Hello", fromCode: "th"))
        #expect(model.needsPreparing(video, target: en) == false)
    }

    @Test func aRunThatNeverAnsweredLeavesNothingBehind() async {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let video = clip(Self.thai)
        _ = await model.prepare(video, target: en)

        // The screen went away before its session answered: no complete, no fail.
        #expect(model.result(for: video, target: en) == .asWritten)
        #expect(model.needsPreparing(video, target: en) == true)
        let again = await model.prepare(video, target: en)

        #expect(again == .needsHostedSession(sourceCode: "th"))
    }

    @Test func aSessionFailureIsKeptAsFailedUntilTheNextPrepare() async {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let video = clip(Self.thai)
        _ = await model.prepare(video, target: en)

        model.fail(video, target: en)

        #expect(model.result(for: video, target: en) == .notTranslated(.failed))
        #expect(model.needsPreparing(video, target: en) == true)

        engine.error = nil
        _ = await model.prepare(video, target: en)

        #expect(model.result(for: video, target: en) == .translated(text: "en:" + Self.thai, fromCode: "th"))
    }

    @Test func anEngineFailureIsKeptAsFailed() async {
        let (model, engine) = makeSUT()
        engine.error = .failed
        let video = clip(Self.thai)

        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(model.result(for: video, target: en) == .notTranslated(.failed))
    }

    @Test func aSecondAnswerForTheSameCaptionReplacesTheFirst() {
        let (model, _) = makeSUT()
        let video = clip(Self.thai)

        // Two screens showing one clip may both translate it.
        model.complete(video, target: en, text: "First", fromCode: "th")
        model.complete(video, target: en, text: "Second", fromCode: "th")

        #expect(model.result(for: video, target: en) == .translated(text: "Second", fromCode: "th"))
    }

    // MARK: - An unsure source

    @Test func anUnsureCaptionAsksTheFrameworkToDetectItsLanguage() async {
        let (model, engine) = makeSUT()
        engine.detectedCode = "en"
        let video = clip("ok")

        let step = await model.prepare(video, target: th)

        #expect(step == .settled)
        #expect(engine.statusRequests.isEmpty)
        #expect(engine.textStatusRequests == [.init(text: "ok", targetCode: "th")])
        #expect(
            engine.calls == [
                .init(items: [ChatTranslationItem(id: video.id, text: "ok")], sourceCode: nil, targetCode: "th")
            ])
        #expect(model.result(for: video, target: th) == .translated(text: "th:ok", fromCode: "en"))
    }

    @Test func anUnsureCaptionNeedsAHostedSessionWithNoSource() async {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let video = clip("ok")

        let step = await model.prepare(video, target: th)

        #expect(step == .needsHostedSession(sourceCode: nil))
        #expect(model.result(for: video, target: th) == .asWritten)
    }

    @Test func anUnsureCaptionWhoseModelsAreMissingHasNoPairToName() async {
        let (model, engine) = makeSUT()
        engine.textStatus = .downloadable
        let video = clip("ok")

        let step = await model.prepare(video, target: th)

        #expect(step == .settled)
        #expect(model.result(for: video, target: th) == .notTranslated(.modelsNotInstalled(fromCode: nil)))
        #expect(engine.calls.isEmpty)
    }

    @Test func anUnsureCaptionTheFrameworkCannotPlaceIsAsWritten() async {
        let (model, engine) = makeSUT()
        engine.textStatus = .unsupported
        let video = clip("ok")

        let step = await model.prepare(video, target: th)

        #expect(step == .settled)
        #expect(model.result(for: video, target: th) == .asWritten)
        #expect(engine.calls.isEmpty)
    }

    // MARK: - The viewer's choice, and no engine at all

    @Test func theChoiceToShowTheOriginalIsPerClip() {
        let (model, _) = makeSUT()
        let first = clip(Self.thai)
        let second = clip(Self.thai)
        #expect(model.showsOriginal(first) == false)
        #expect(model.showsOriginal(second) == false)

        model.toggleOriginal(first)

        #expect(model.showsOriginal(first) == true)
        #expect(model.showsOriginal(second) == false)

        model.toggleOriginal(first)

        #expect(model.showsOriginal(first) == false)
    }

    @Test func aStandaloneModelLeavesEveryCaptionAsWritten() async {
        let model = CaptionTranslationModel.standalone()
        let video = clip(Self.thai)

        let step = await model.prepare(video, target: en)

        #expect(step == .settled)
        #expect(model.result(for: video, target: en) == .asWritten)
    }
}
