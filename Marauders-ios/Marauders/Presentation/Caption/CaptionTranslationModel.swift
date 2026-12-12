//
//  CaptionTranslationModel.swift
//  Marauders
//

import Foundation
import Observation

/// Decides, for a clip's caption and the language the viewer reads in, whether the caption is shown translated, and
/// keeps what this iPhone translated, in memory, for the session. The translation itself runs through the chat's
/// `ChatTranslationEngine` (Apple Translation, on the iPhone). An engine that needs a session a screen hosts leaves the
/// translating to that screen (`Step.needsHostedSession`), which answers with `complete` or `fail`.
///
/// Only a translated result is final. A failure, a missing model or an unsupported pair is worked out again each time
/// the caption appears, so a language downloaded meanwhile is picked up, and a run that never answered (its screen went
/// away) leaves nothing behind. A caption is public, so nothing here depends on who is signed in.
@MainActor
@Observable
final class CaptionTranslationModel {
    enum Result: Equatable {
        /// Shown as it was typed: there is nothing to translate, or nothing this iPhone can translate.
        case asWritten
        case translated(text: String, fromCode: String?)
        case notTranslated(Reason)
    }

    enum Reason: Equatable {
        /// The pair's language models are not on the iPhone. `fromCode` is nil when the framework found the language
        /// itself, so no pair is named.
        case modelsNotInstalled(fromCode: String?)
        case failed
    }

    enum Step: Equatable {
        /// Nothing for a screen to host: read `result`.
        case settled
        /// A screen's session must translate the caption (a nil source asks the session to detect the language), then
        /// answer with `complete` or `fail`.
        case needsHostedSession(sourceCode: String?)
    }

    private struct Key: Hashable {
        let clipID: UUID
        let targetCode: String
    }

    /// What was kept for one clip and language, with the text it was made for: another text drops it.
    private struct Entry {
        let text: String
        let result: Result
    }

    private let engine: any ChatTranslationEngine
    private var kept: [Key: Entry] = [:]
    private var originalChosen: Set<UUID> = []

    init(engine: any ChatTranslationEngine) {
        self.engine = engine
    }

    /// A model whose engine translates nothing: every caption stays as written. What a view falls back to when nobody
    /// put the app's model in its environment.
    static func standalone() -> CaptionTranslationModel {
        CaptionTranslationModel(engine: NoTranslationEngine())
    }

    /// The caption as it should be shown now: `.asWritten` until something was kept for this text and language.
    func result(for clip: FeedVideo, target: ListeningLanguage?) -> Result {
        guard let target, let text = Self.text(of: clip),
            let entry = kept[Key(clipID: clip.id, targetCode: target.code)], entry.text == text
        else { return .asWritten }
        return entry.result
    }

    /// Whether `prepare` has any work. False for no reading language, a caption with no words (or only a link,
    /// hashtags and mentions), a clip the viewer posted, a caption in the viewer's own language and a caption already
    /// translated: a screen shows a spinner only when this is true, so those never flicker.
    func needsPreparing(_ clip: FeedVideo, target: ListeningLanguage?) -> Bool {
        guard let target, let text = Self.text(of: clip), clip.postedByViewer != true else { return false }
        if case .translated = result(for: clip, target: target) { return false }
        return Self.source(ofText: text, target: target) != nil
    }

    /// Works out what to show for the caption: asks the engine whether the pair is installed, and translates when it
    /// can. A pair whose models are missing is kept as such, an unsupported one as written.
    func prepare(_ clip: FeedVideo, target: ListeningLanguage?) async -> Step {
        guard needsPreparing(clip, target: target), let target, let text = Self.text(of: clip),
            let source = Self.source(ofText: text, target: target)
        else { return .settled }
        let key = Key(clipID: clip.id, targetCode: target.code)
        // Only a translated result is final: whatever else was kept is worked out again.
        kept[key] = nil

        let sourceCode: String?
        let status: ChatPairStatus
        switch source {
        case .known(let code):
            let base = ListeningLanguage(identifier: code)?.code ?? code
            sourceCode = base
            status = await engine.status(from: base, to: target.code)
        case .detectedByTranslation:
            sourceCode = nil
            status = await engine.status(forText: text, to: target.code)
        }
        // The decision, for the Run record: languages and status, never the caption.
        AppLog.info("caption", "clip=\(clip.id) from=\(sourceCode ?? "detected") to=\(target.code) status=\(status)")

        switch status {
        case .unsupported:
            return .settled
        case .downloadable:
            kept[key] = Entry(text: text, result: .notTranslated(.modelsNotInstalled(fromCode: sourceCode)))
            return .settled
        case .installed:
            break
        }

        do {
            let item = ChatTranslationItem(id: clip.id, text: text)
            let outcomes = try await engine.translate([item], from: sourceCode, to: target.code)
            guard let outcome = outcomes.first(where: { $0.id == clip.id }) else {
                throw ChatTranslationEngineError.failed
            }
            kept[key] = Entry(
                text: text, result: .translated(text: outcome.text, fromCode: outcome.sourceCode ?? sourceCode))
        } catch ChatTranslationEngineError.needsHostedSession {
            return .needsHostedSession(sourceCode: sourceCode)
        } catch {
            AppLog.warning("caption", "translation to \(target.code) failed: \(error)")
            kept[key] = Entry(text: text, result: .notTranslated(.failed))
        }
        return .settled
    }

    /// A screen's session translated the caption.
    func complete(_ clip: FeedVideo, target: ListeningLanguage, text: String, fromCode: String?) {
        keep(.translated(text: text, fromCode: fromCode), for: clip, target: target)
    }

    /// A screen's session could not translate the caption.
    func fail(_ clip: FeedVideo, target: ListeningLanguage) {
        keep(.notTranslated(.failed), for: clip, target: target)
    }

    /// Whether the viewer chose to read this clip's caption as it was written.
    func showsOriginal(_ clip: FeedVideo) -> Bool {
        originalChosen.contains(clip.id)
    }

    func toggleOriginal(_ clip: FeedVideo) {
        if !originalChosen.insert(clip.id).inserted {
            originalChosen.remove(clip.id)
        }
    }

    private func keep(_ result: Result, for clip: FeedVideo, target: ListeningLanguage) {
        guard let text = Self.text(of: clip) else { return }
        kept[Key(clipID: clip.id, targetCode: target.code)] = Entry(text: text, result: result)
    }

    /// The caption's trimmed text, which is what is detected, translated and compared; nil when there is nothing to
    /// read: no caption, or one that draws nothing.
    private static func text(of clip: FeedVideo) -> String? {
        guard let caption = clip.caption else { return nil }
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return CommentRules.hasVisibleCharacter(trimmed) ? trimmed : nil
    }

    /// Where a translation of `text` starts from, read from its words only: the recognizer places a bare link or a row
    /// of tags in some language with confidence (a YouTube link is Polish, "#travel #food #bangkok" Indonesian), and
    /// tags in another language turn an English sentence into a Thai caption. Nil when there is nothing to translate.
    private static func source(ofText text: String, target: ListeningLanguage) -> CommentTranslation.Source? {
        CommentTranslation.source(forText: words(in: text), declaredLanguage: nil, target: target)
    }

    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// `text` without its links (`https://…`, `www.…`, addresses), #hashtags and @mentions, which are not words in any
    /// language. A caption of nothing else has no words left; the caption that is translated is still the whole one.
    private static func words(in text: String) -> String {
        var words = text
        let all = NSRange(words.startIndex..., in: words)
        for match in (linkDetector?.matches(in: words, options: [], range: all) ?? []).reversed() {
            if let range = Range(match.range, in: words) { words.replaceSubrange(range, with: " ") }
        }
        return words.replacingOccurrences(of: "[#@][\\p{L}\\p{M}\\p{N}_]+", with: " ", options: .regularExpression)
    }

    private struct NoTranslationEngine: ChatTranslationEngine {
        func status(from sourceCode: String, to targetCode: String) async -> ChatPairStatus {
            .unsupported
        }

        func status(forText text: String, to targetCode: String) async -> ChatPairStatus {
            .unsupported
        }

        func translate(_ items: [ChatTranslationItem], from sourceCode: String?, to targetCode: String) async throws
            -> [ChatTranslationOutcome]
        {
            throw ChatTranslationEngineError.failed
        }
    }
}
