//
//  ChatTranslationHost.swift
//  Marauders
//

import SwiftUI
@preconcurrency import Translation

extension View {
    /// Runs the translation model's hosted requests in a session this view hosts: one `.translationTask` per request,
    /// one at a time, oldest first. Attach it once, on the conversation screen only, so two hosts never run the same
    /// request. The model is shared by the whole app, so the request may belong to another conversation: it runs all
    /// the same, or nobody would answer it and every request behind it would wait for good.
    func chatTranslationHost(_ model: ChatTranslationModel) -> some View {
        modifier(ChatTranslationHost(model: model))
    }
}

/// Picks the configuration the host's `.translationTask` runs next. The task runs its action only when the value
/// changes, and two configurations of one pair are equal when their versions are, so a new request never builds a fresh
/// value for the pair already set (a fresh one invalidated once would equal the last one): it invalidates the current
/// value again, and its version grows 1, 2, 3. A different pair, or no configuration yet, starts a fresh value.
enum ChatTranslationConfiguration {
    static func next(
        after current: TranslationSession.Configuration?, source: Locale.Language?, target: Locale.Language
    ) -> TranslationSession.Configuration {
        var next: TranslationSession.Configuration
        if let current, current.source == source, current.target == target {
            next = current
        } else {
            next = TranslationSession.Configuration(source: source, target: target)
        }
        // Invalidating makes the task run this request even when the pair is the one before.
        next.invalidate()
        return next
    }
}

/// Answers each request it runs exactly once: `completeHosted` when the session translated (or downloaded), `failHosted`
/// on a real error. A run that was cancelled (the view went away, the scene left the foreground) is not a failure and
/// answers nothing: the request stays at the head, and the host runs it again when the view appears or the scene comes
/// back. It follows `CommentRow`'s pattern: a nil source asks the session to detect the language, and the configuration
/// is invalidated so a request for the same pair runs again.
private struct ChatTranslationHost: ViewModifier {
    let model: ChatTranslationModel

    @Environment(\.scenePhase) private var scenePhase
    @State private var configuration: TranslationSession.Configuration?
    /// The run the session should be doing now: nil when nothing runs, or when the run ended without an answer.
    @State private var running: HostedRun?

    /// One start of a request. The token tells two starts of the same request apart, so a run that was cancelled and
    /// ends late can never clear the start that replaced it.
    private struct HostedRun {
        let token: UUID
        let request: ChatTranslationModel.HostedRequest
    }

    func body(content: Content) -> some View {
        content
            .onAppear { runHead() }
            .onDisappear { running = nil }
            .onChange(of: model.hostedRequest?.id) { _, _ in runHead() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { runHead() }
            }
            .translationTask(configuration) { session in
                await run(in: session)
            }
    }

    /// Starts the model's head unless it is the request running already.
    private func runHead() {
        guard let head = model.hostedRequest else {
            running = nil
            return
        }
        guard head.id != running?.request.id else { return }
        running = HostedRun(token: UUID(), request: head)
        configuration = ChatTranslationConfiguration.next(
            after: configuration,
            source: head.sourceCode.map { Locale.Language(identifier: $0) },
            target: Locale.Language(identifier: head.targetCode))
    }

    private func run(in session: TranslationSession) async {
        // Only the current start of the head runs, and it answers only once: a run the session started twice finds
        // the head moved on. The run keeps its start's token, so its cancellation clears that start and no newer one.
        guard let current = running, current.request.id == model.hostedRequest?.id else { return }
        let token = current.token
        let request = current.request
        do {
            var outcomes: [ChatTranslationOutcome] = []
            if request.downloadOnly {
                try await session.prepareTranslation()
            } else {
                for item in request.items {
                    let response = try await session.translate(item.text)
                    outcomes.append(
                        ChatTranslationOutcome(
                            id: item.id, text: response.targetText,
                            sourceCode: response.sourceLanguage.languageCode?.identifier))
                }
            }
            guard request.id == model.hostedRequest?.id else { return }
            // For a download-only request `completeHosted` runs `prepareWaiting` inside this very action while the head
            // has already moved on, so `onChange` renews the configuration and cancels this task. Harmless today:
            // `LanguageAvailability.status` and the always-throwing `translate` ignore cancellation. A future engine
            // that honours it could drop the waiting messages.
            await model.completeHosted(request, outcomes: outcomes)
        } catch {
            // Only the run's own cancellation: an error the session throws itself (a declined download, say) is a
            // failure, or the request would come back each time the view appears.
            if Task.isCancelled {
                // Not answered: the head stays, and the next appearance or return to the foreground runs it again.
                // Only this run's own start is cleared: a newer start of the same request keeps running.
                if running?.token == token { running = nil }
                return
            }
            guard request.id == model.hostedRequest?.id else { return }
            AppLog.warning("chat", "hosted translation failed: \(error.localizedDescription)")
            model.failHosted(request)
        }
    }
}
