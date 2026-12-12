//
//  TranslatedCaption.swift
//  Marauders
//

import SwiftUI
@preconcurrency import Translation

/// What the buttons of a caption's note do.
struct CaptionTranslationActions {
    let toggleOriginal: () -> Void
    let download: () -> Void
    let retry: () -> Void
}

/// Draws `clip`'s caption as this viewer reads it: translated on this iPhone when the caption is in another language
/// and the language pair is installed, as written otherwise. `content` gets what to show (`CaptionDisplay`) and what the
/// note's buttons do, and draws both.
///
/// The translating goes through `CaptionTranslationModel`; when its engine needs a session a screen hosts (Apple's
/// does), this view hosts it with `.translationTask`, one run at a time, and answers the model. Nothing here shows a
/// download sheet by itself: only the Download button, which the viewer taps, asks the session to prepare the models,
/// and Apple's sheet is then hosted by this very view.
struct TranslatedCaption<Content: View>: View {
    let clip: FeedVideo
    private let content: (CaptionDisplay, CaptionTranslationActions) -> Content

    @Environment(\.captionTranslation) private var installedModel
    @Environment(\.listeningLanguageStore) private var installedListening
    /// Whether the caption is being worked out now: the spinner shows while it is, and a kept translation wins over it.
    @State private var isRunning = false
    @State private var configuration: TranslationSession.Configuration?
    /// The run the session should do now: nil when nothing runs, or when the run ended without an answer.
    @State private var hosted: HostedRun?

    /// One start of the session. The token tells two starts apart, so a run that was cancelled and ends late can never
    /// clear the start that replaced it. It keeps the language it was started for, which the viewer may change meanwhile.
    private struct HostedRun {
        enum Kind {
            /// Translate the caption into `target`.
            case translate
            /// Ask the session to prepare the language models of the pair, which shows Apple's sheet; then look again.
            case download
        }

        let token: UUID
        let kind: Kind
        let sourceCode: String?
        let target: ListeningLanguage
    }

    /// What `prepare` depends on: another clip, language or text starts it afresh.
    private struct PrepareKey: Hashable {
        let clipID: UUID
        let targetCode: String?
        let caption: String?
    }

    init(clip: FeedVideo, @ViewBuilder content: @escaping (CaptionDisplay, CaptionTranslationActions) -> Content) {
        self.clip = clip
        self.content = content
    }

    private var model: CaptionTranslationModel {
        installedValue(installedModel, forKey: "\\.captionTranslation") { .standalone() }
    }

    private var listening: ListeningLanguageStore {
        installedValue(installedListening, forKey: "\\.listeningLanguageStore") { .standalone() }
    }

    /// The language the viewer reads in: the one they listen in.
    private var target: ListeningLanguage? { listening.effective }

    /// The caption as it is read and translated: trimmed, and empty when the clip has none.
    private var caption: String {
        clip.caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private var actions: CaptionTranslationActions {
        CaptionTranslationActions(
            toggleOriginal: { model.toggleOriginal(clip) },
            download: { startDownload() },
            retry: { retry() })
    }

    var body: some View {
        let display = CaptionDisplay.make(
            caption: caption, result: model.result(for: clip, target: target), showsOriginal: model.showsOriginal(clip),
            isRunning: isRunning)
        content(display, actions)
            .task(id: PrepareKey(clipID: clip.id, targetCode: target?.code, caption: clip.caption)) {
                await prepare()
            }
            .translationTask(configuration) { session in
                await run(in: session)
            }
    }

    // MARK: - Working the caption out

    /// Asks the model what to show, and starts the session when the model needs one.
    private func prepare() async {
        guard let target, model.needsPreparing(clip, target: target) else {
            isRunning = false
            return
        }
        isRunning = true
        let step = await model.prepare(clip, target: target)
        // Cancelled: another clip, language or text started its own run, or the view went away.
        guard !Task.isCancelled else { return }
        switch step {
        case .settled:
            isRunning = false
        case .needsHostedSession(let sourceCode):
            start(.translate, sourceCode: sourceCode, target: target)
        }
    }

    /// The "Try Again" of a failure: works the caption out again, with the spinner at once.
    private func retry() {
        isRunning = true
        Task { await prepare() }
    }

    /// The "Download" of a caption whose language models are missing: for a known pair the session prepares the models
    /// and `prepare` looks again; for a caption whose language the framework found itself there is no pair to name, so
    /// the session translates it and offers the download as part of that.
    private func startDownload() {
        guard let target, case .notTranslated(.modelsNotInstalled(let code)) = model.result(for: clip, target: target)
        else { return }
        isRunning = true
        start(code == nil ? .translate : .download, sourceCode: code, target: target)
    }

    private func start(_ kind: HostedRun.Kind, sourceCode: String?, target: ListeningLanguage) {
        hosted = HostedRun(token: UUID(), kind: kind, sourceCode: sourceCode, target: target)
        configuration = ChatTranslationConfiguration.next(
            after: configuration,
            source: sourceCode.map { Locale.Language(identifier: $0) },
            target: Locale.Language(identifier: target.code))
    }

    // MARK: - The hosted session

    /// Answers each start once. A run that was cancelled (the view went away, the scene left the foreground) answers
    /// nothing: the model keeps nothing for it, and the next time the caption appears it is worked out again.
    private func run(in session: TranslationSession) async {
        // Only the current start runs: a session that runs one start twice finds it answered already.
        guard let current = hosted else { return }
        let token = current.token
        switch current.kind {
        case .translate:
            do {
                let response = try await session.translate(caption)
                guard hosted?.token == token else { return }
                model.complete(
                    clip, target: current.target, text: response.targetText,
                    fromCode: response.sourceLanguage.languageCode?.identifier ?? current.sourceCode)
            } catch {
                guard hosted?.token == token else { return }
                if !Task.isCancelled {
                    AppLog.warning("caption", "hosted translation failed: \(error.localizedDescription)")
                    model.fail(clip, target: current.target)
                }
            }
            hosted = nil
            isRunning = false
        case .download:
            do {
                try await session.prepareTranslation()
            } catch {
                // Declined or failed: the status below says whether the models arrived, so a viewer who dismissed
                // Apple's sheet is back at the Download note, not at a failure.
                AppLog.warning("caption", "preparing the language models failed: \(error.localizedDescription)")
            }
            guard hosted?.token == token else { return }
            hosted = nil
            guard !Task.isCancelled else {
                isRunning = false
                return
            }
            await prepare()
        }
    }
}
