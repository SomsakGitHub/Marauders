//
//  CommentRow.swift
//  Marauders
//

import SwiftUI
@preconcurrency import Translation

/// One comment: the author's avatar and handle, how long ago it was posted, and the text. A comment of someone else has
/// a "…" at its trailing end, to report it or to block its author.
struct CommentRow: View {
    let comment: Comment
    var isDeleting = false
    /// The language the page translates into, when the comment is in another one.
    var translationTarget: ListeningLanguage?
    /// The page is translated: show this comment in the viewer's language, translating it the first time.
    var translatesAutomatically = false
    /// A guest's tap on the "…" goes to `onRequireSignIn` instead of opening its menu.
    var isSignedIn = true
    var onRequireSignIn: () -> Void = {}
    /// Opens the report sheet for the comment. Without it the row has no "…": the comment is the viewer's own.
    var onReport: (() -> Void)?
    /// Asks to block the comment's author, through an alert. Without it the "…" offers Report only: the comment has no
    /// author handle.
    var onBlock: (() -> Void)?

    @State private var configuration: TranslationSession.Configuration?
    @State private var translatedText: String?
    @State private var showsTranslation = false
    @State private var isTranslating = false
    @State private var translationFailed = false
    /// Whether the translation on its way should be shown when it lands; showing the originals meanwhile cancels that.
    @State private var showsWhenTranslated = false
    /// The language Apple Translation says it translated from, which it works out itself for a short comment.
    @State private var translatedFrom: Locale.Language?

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        // "now" rather than "in 0 sec." for a comment posted this very moment.
        formatter.dateTimeStyle = .named
        return formatter
    }()

    private var source: CommentTranslation.Source? {
        CommentTranslation.source(for: comment, target: translationTarget)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // The menu sits beside the combined element, not inside it, so it stays a button of its own.
            HStack(alignment: .top, spacing: 0) {
                commentContent
                moreMenu
            }
            translationControls
        }
        .padding(.vertical, 4)
        .opacity(isDeleting ? 0.4 : 1)
        .onChange(of: translatesAutomatically, initial: true) { _, translates in
            followPage(translates)
        }
        .translationTask(configuration) { session in
            do {
                let response = try await session.translate(comment.body)
                await MainActor.run {
                    translatedText = response.targetText
                    translatedFrom = response.sourceLanguage
                    showsTranslation = showsWhenTranslated
                    isTranslating = false
                }
            } catch {
                await MainActor.run {
                    // A cancelled request (the row left the screen) is not a failure the viewer needs to hear about.
                    translationFailed = !Task.isCancelled
                    isTranslating = false
                }
            }
        }
    }

    private var commentContent: some View {
        HStack(alignment: .top, spacing: 10) {
            AvatarView(url: comment.authorAvatarURL, handle: comment.authorName, size: 36)

            VStack(alignment: .leading, spacing: 3) {
                // Handle and time share a line while they fit; at large text sizes the time drops below the handle,
                // so neither one is cut short.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        handle
                        time
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        handle
                        time
                    }
                }
                Text(showsTranslation ? (translatedText ?? comment.body) : comment.body)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("comments.row")
    }

    /// "…" with Report and, when the author has a handle, Block. Beside the comment and at least 44 × 44, so a thumb finds
    /// it; a viewer's own comment has none.
    @ViewBuilder
    private var moreMenu: some View {
        if let onReport {
            ModerationMenu(
                reportTitle: LocalizedStringKey("Report this comment"),
                blockHandle: onBlock == nil ? nil : comment.authorName,
                isSignedIn: isSignedIn,
                onRequireSignIn: onRequireSignIn,
                onReport: onReport,
                onBlock: { onBlock?() }
            ) {
                Image(systemName: "ellipsis")
                    // The label colour at 60%, as the time beside it: the system's `.secondary` is too faint on the sheet.
                    .foregroundStyle(Color.primary.opacity(0.6))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            // A button in a list row would otherwise answer a tap anywhere on the row.
            .buttonStyle(.borderless)
            .accessibilityLabel("More")
            // VoiceOver reads "More, @friend, button": the label alone cannot say which comment's menu this is.
            .accessibilityValue(comment.authorName ?? "")
            .accessibilityIdentifier("comments.more")
        }
    }

    /// Lines up with the comment text, to the right of the avatar.
    @ViewBuilder
    private var translationControls: some View {
        if source != nil {
            Group {
                if isTranslating {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityIdentifier("comments.translating")
                } else if showsTranslation {
                    Text("Translated on this iPhone from \(sourceName)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("comments.translatedFrom")
                } else if translationFailed {
                    Text("Couldn't translate this comment.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("comments.translateFailed")
                }
            }
            .padding(.leading, 46)
        }
    }

    /// Translating the page shows this comment's translation, and showing the originals hides it. A translation
    /// already made is shown again without asking Apple Translation twice; one that failed is tried again.
    private func followPage(_ translates: Bool) {
        guard translates else {
            showsTranslation = false
            showsWhenTranslated = false
            return
        }
        guard let source, let translationTarget else { return }
        if translatedText != nil {
            showsTranslation = true
        } else if !isTranslating {
            startTranslation(from: source, to: translationTarget)
        }
    }

    private func startTranslation(from source: CommentTranslation.Source, to target: ListeningLanguage) {
        translationFailed = false
        isTranslating = true
        showsWhenTranslated = true
        let sourceLanguage: Locale.Language? =
            switch source {
            case .known(let code): Locale.Language(identifier: code)
            case .detectedByTranslation: nil
            }
        let next = TranslationSession.Configuration(source: sourceLanguage, target: .init(identifier: target.code))
        // Invalidating makes a retry after a failure run again although the configuration is the same.
        configuration = next
        configuration?.invalidate()
    }

    private var sourceName: String {
        let code =
            translatedFrom?.minimalIdentifier
            ?? {
                if case .known(let code) = source { return code }
                return ""
            }()
        return ListeningLanguage(identifier: code)?.displayName()
            ?? ListeningLanguage.interfaceLocale.localizedString(forIdentifier: code)
            ?? code
    }

    private var handle: some View {
        Text(comment.authorName ?? String(localized: "Unknown user"))
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
    }

    private var time: some View {
        Text(relativeTime)
            .font(.caption)
            // The label colour at 60%: 5.7:1 on the light sheet (the system's `.secondary` reaches only 3.4:1 on white).
            .foregroundStyle(Color.primary.opacity(0.6))
            .lineLimit(1)
            .fixedSize()
    }

    /// Never in the future, even when the phone's clock runs behind the server's.
    private var relativeTime: String {
        let now = Date()
        return Self.relativeFormatter.localizedString(for: min(comment.createdAt, now), relativeTo: now)
    }
}
