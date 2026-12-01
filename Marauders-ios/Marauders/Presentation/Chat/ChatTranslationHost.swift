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

/// Answers each request it runs exactly once: `completeHosted` when the session translated (or downloaded), `failHosted`
/// on a real error. A run that was cancelled (the view went away, the scene left the foreground) is not a failure and
/// answers nothing: the request stays at the head, and the host runs it again when the view appears or the scene comes
/// back. It follows `CommentRow`'s pattern: a nil source asks the session to detect the language, and the configuration
/// is invalidated so a request for the same pair runs again.
private struct ChatTranslationHost: ViewModifier {
    let model: ChatTranslationModel

    @Environment(\.scenePhase) private var scenePhase
    @State private var configuration: TranslationSession.Configuration?
    /// The request the session runs now; nil when nothing runs, or when the run ended without an answer.
    @State private var running: ChatTranslationModel.HostedRequest?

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
        guard head.id != running?.id else { return }
        running = head
        let next = TranslationSession.Configuration(
            source: head.sourceCode.map { Locale.Language(identifier: $0) },
            target: Locale.Language(identifier: head.targetCode))
        // Invalidating makes a request for the same pair as the one before run again.
        configuration = next
        configuration?.invalidate()
    }

    private func run(in session: TranslationSession) async {
        // Only the head is answered, and only once: a run the session started twice finds the head moved on.
        guard let request = running, request.id == model.hostedRequest?.id else { return }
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
            await model.completeHosted(request, outcomes: outcomes)
        } catch {
            // Only the run's own cancellation: an error the session throws itself (a declined download, say) is a
            // failure, or the request would come back each time the view appears.
            if Task.isCancelled {
                // Not answered: the head stays, and the next appearance or return to the foreground runs it again.
                if running?.id == request.id { running = nil }
                return
            }
            guard request.id == model.hostedRequest?.id else { return }
            AppLog.warning("chat", "hosted translation failed: \(error.localizedDescription)")
            model.failHosted(request)
        }
    }
}
