//
//  ChatInboxView.swift
//  Marauders
//

import SwiftUI

extension ChatInboxRow {
    /// The last message of the conversation as the one line the row shows. A voice message reads "Voice message 0:12"
    /// whatever its text or its translation, so an audio-only message (which has no text) and one with text read the same:
    /// the line says what KIND of message it is, and the words are for the conversation. Any other message reads as its
    /// translation when there is one, else as written. Empty for a conversation that exists only as unsent messages, which
    /// has no last message.
    func previewText(translated: String?) -> String {
        guard let message = lastMessage else { return "" }
        if let voice = message.voice { return voice.previewText }
        return translated ?? message.body
    }
}

/// The viewer's conversations, newest first. A row shows the other person, their last message (translated when this
/// iPhone has a translation of it, else as written) and the viewer's newest message that was not sent. A tap opens the
/// conversation. It loads again every time it appears, so a message read or delivered meanwhile shows.
struct ChatInboxView: View {
    private let viewModel: ChatInboxViewModel
    private let translation: ChatTranslationModel
    private let reading: ChatReadingLanguageStore

    @Environment(\.openChat) private var openChat

    init(viewModel: ChatInboxViewModel, translation: ChatTranslationModel, reading: ChatReadingLanguageStore) {
        self.viewModel = viewModel
        self.translation = translation
        self.reading = reading
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Messages")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("chat.inbox")
            // A conversation pushed from here closes after a block or when it is no longer available, and lands here:
            // the banner is shown here, below the navigation bar.
            .moderationBanner()
            // Every appearance, not only the first: a first load that was cancelled, and a message read, sent or
            // delivered since, show when the viewer comes back.
            .task {
                await viewModel.reload()
            }
    }

    @ViewBuilder
    private var content: some View {
        let rows = viewModel.rows
        if !rows.isEmpty {
            list(rows)
        } else {
            switch viewModel.state {
            case .idle, .loading:
                ProgressView()
            case .failed(let message):
                errorState(message)
            case .loaded:
                emptyState
            }
        }
    }

    private func list(_ rows: [ChatInboxRow]) -> some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    ChatInboxRowView(row: row, translation: translation, reading: reading) {
                        openChat?.open(row.handle)
                    }
                    Divider()
                        .padding(.leading, 82)
                }
            }
        }
        .refreshable {
            await viewModel.reload()
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: "envelope")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("No messages yet")
                    .font(.headline)
                Text("Open the profile of someone who follows you back and tap Message.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("chat.inbox.empty")
        }
        .refreshable {
            await viewModel.reload()
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                Task { await viewModel.reload() }
            } label: {
                Text("Try Again")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

/// One conversation of the inbox.
private struct ChatInboxRowView: View {
    let row: ChatInboxRow
    let translation: ChatTranslationModel
    let reading: ChatReadingLanguageStore
    let onOpen: () -> Void

    /// What a row's translation depends on.
    private struct TranslationKey: Equatable {
        let messageID: UUID?
        let readingCode: String?
    }

    var body: some View {
        HStack(spacing: 8) {
            unreadMark
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    AvatarView(url: row.avatarURL, handle: row.handle, size: 48)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.handle)
                            .font(.subheadline.weight(row.isUnread ? .bold : .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let preview = lastMessagePreview {
                            HStack(spacing: 4) {
                                if row.lastMessage?.voice != nil {
                                    // The words say it is a voice message; the symbol is for the eye only.
                                    Image(systemName: "waveform")
                                        .accessibilityHidden(true)
                                }
                                Text(preview)
                            }
                            .font(.subheadline)
                            .foregroundStyle(row.isUnread ? Color.primary : Color.secondary)
                            .lineLimit(2)
                        }
                        if let unsent = row.unsentPreview {
                            HStack(spacing: 4) {
                                Text("Not sent")
                                    .fontWeight(.semibold)
                                Text(verbatim: unsent)
                                    .lineLimit(1)
                            }
                            .font(.footnote)
                            .foregroundStyle(Color.red)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: accessibilityText))
            .accessibilityIdentifier("chat.inbox.row")
        }
        .padding(.leading, 8)
        .padding(.trailing, 16)
        .padding(.vertical, 10)
        // A preview is translated only when this iPhone has the pair and knows the language, without a hosted session:
        // the inbox hosts none. Anything else shows the message as written.
        .task(id: TranslationKey(messageID: row.lastMessage?.id, readingCode: reading.language?.code)) {
            guard let message = row.lastMessage else { return }
            await translation.prepare([message], from: row.handle, reading: reading.language, allowsHosting: false)
        }
    }

    /// The dot of an unread conversation, or the room it takes, so every row lines up.
    @ViewBuilder
    private var unreadMark: some View {
        if row.isUnread {
            Image(systemName: "circle.fill")
                .font(.system(size: 10))
                .foregroundStyle(.tint)
                .frame(width: 10)
                .accessibilityLabel("Unread")
                .accessibilityIdentifier("chat.inbox.unread")
        } else {
            Color.clear
                .frame(width: 10, height: 10)
                .accessibilityHidden(true)
        }
    }

    /// The last message: "Voice message 0:12" for a voice message, else the translation when there is one, else the
    /// original, with no caption and no spinner.
    private var lastMessagePreview: String? {
        guard let message = row.lastMessage else { return nil }
        var translated: String?
        if case .translated(let text, _) = translation.result(for: message, from: row.handle, reading: reading.language)
        {
            translated = text
        }
        return row.previewText(translated: translated)
    }

    /// The handle and the preview, then the unsent message.
    private var accessibilityText: String {
        var parts = [row.handle]
        if let preview = lastMessagePreview { parts.append(preview) }
        if let unsent = row.unsentPreview { parts.append("\(String(localized: "Not sent")): \(unsent)") }
        return parts.joined(separator: ", ")
    }
}
