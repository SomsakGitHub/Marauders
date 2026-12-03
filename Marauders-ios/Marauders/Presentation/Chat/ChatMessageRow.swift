//
//  ChatMessageRow.swift
//  Marauders
//

import SwiftUI

/// What a voice message adds to its row: the bubble that plays it, and the button under its translation that speaks it.
struct ChatMessageVoice {
    let message: ChatMessage
    /// The message's length, from its `voice`.
    let length: ChatVoice
    let services: ChatVoiceServices
    /// The language the viewer reads chat in, which Listen speaks the translation in.
    let readingLanguage: ListeningLanguage?

    /// Nil for a message that is not a voice message.
    init?(message: ChatMessage, services: ChatVoiceServices, readingLanguage: ListeningLanguage?) {
        guard let length = message.voice else { return nil }
        self.message = message
        self.length = length
        self.services = services
        self.readingLanguage = readingLanguage
    }
}

/// One delivered message: a bubble at the trailing side for the viewer's own, at the leading side for the other
/// person's, with the caption that says what translation did under it, and the button that fixes it when one can.
///
/// A voice message has its voice bubble first and its text under it, or, when it has none, the words that say so, quieter
/// than a bubble and read by VoiceOver after the voice bubble. Under its translation it has the Listen button.
struct ChatMessageRow: View {
    let display: ChatRowDisplay
    let fromViewer: Bool
    /// The other person's handle as the screen shows it: VoiceOver says it after their messages.
    let otherHandle: String
    /// Downloads the language models of a `modelsNotInstalled` message.
    var onDownload: () -> Void = {}
    /// Translates a `failed` message again.
    var onRetry: () -> Void = {}
    /// Set for a voice message, nil for a text one.
    var voice: ChatMessageVoice?

    var body: some View {
        VStack(alignment: fromViewer ? .trailing : .leading, spacing: 4) {
            if let voice {
                voiceBubble(voice)
            }
            if display.isPlaceholder {
                noText
            } else {
                ChatBubble(text: display.text, fromViewer: fromViewer)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: display.text))
                    // Who wrote it: the side and the colour say so on screen only.
                    .accessibilityValue(fromViewer ? Text("You") : Text(verbatim: otherHandle))
                    .accessibilityIdentifier("chat.message")
            }
            caption
            if let voice {
                ChatListenButton(
                    message: voice.message, display: display, readingLanguage: voice.readingLanguage,
                    listen: voice.services.listen, coordinator: voice.services.coordinator)
            }
        }
        .frame(maxWidth: .infinity, alignment: fromViewer ? .trailing : .leading)
    }

    private func voiceBubble(_ voice: ChatMessageVoice) -> some View {
        ChatVoiceBubble(
            voice: voice.length, key: voice.message.id, subject: .message, fromViewer: fromViewer,
            playback: voice.services.playback, coordinator: voice.services.coordinator,
            onToggle: {
                Task {
                    await voice.services.playback.toggle(
                        messageID: voice.message.id, handle: otherHandle, durationMs: voice.length.durationMs)
                }
            })
    }

    /// "No text for this message.": what stands where a voice message's words would be. Never a bubble, never translated.
    private var noText: some View {
        Text(verbatim: display.text)
            .font(.footnote.italic())
            // The label colour at 60%, as a caption: the system's `.secondary` is too faint on white.
            .foregroundStyle(Color.primary.opacity(0.6))
            .padding(.horizontal, 4)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("chat.noText")
    }

    @ViewBuilder
    private var caption: some View {
        if let caption = display.caption {
            switch caption {
            case .translating:
                ProgressView()
                    .controlSize(.small)
                    .accessibilityIdentifier("chat.translating")
            case .translatedFrom:
                captionText(caption)
                    .accessibilityIdentifier("chat.translatedFrom")
            case .modelsNotInstalled:
                reason(caption) {
                    captionButton(Text("Download"), action: onDownload)
                        .accessibilityIdentifier("chat.download")
                }
            case .unsupportedPair:
                reason(caption) { EmptyView() }
            case .failed:
                reason(caption) {
                    captionButton(Text("Try Again"), action: onRetry)
                }
            }
        }
    }

    /// Why the message shows its original, and the button that can change that. The two stack at large text sizes.
    private func reason<Action: View>(_ caption: ChatRowDisplay.Caption, @ViewBuilder action: () -> Action)
        -> some View
    {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                captionText(caption)
                    .accessibilityIdentifier("chat.notTranslated")
                action()
            }
            VStack(alignment: fromViewer ? .trailing : .leading, spacing: 0) {
                captionText(caption)
                    .accessibilityIdentifier("chat.notTranslated")
                action()
            }
        }
    }

    private func captionText(_ caption: ChatRowDisplay.Caption) -> some View {
        Text(caption.text ?? "")
            .font(.caption2)
            // The label colour at 60%, as a comment's time: the system's `.secondary` is too faint on white.
            .foregroundStyle(Color.primary.opacity(0.6))
            .fixedSize(horizontal: false, vertical: true)
    }

    /// At least 44 × 44: the frame and the shape are inside the label, which is what takes the touch.
    private func captionButton(_ title: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.caption.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
    }
}

/// One of the viewer's messages that is not delivered yet: a bubble, faded while it goes out. One that failed is a
/// button that sends it again when it can, with Remove in its context menu.
///
/// A voice message is drawn with the same voice bubble as a delivered one, which replays the recording on this iPhone, and
/// with its text under the bubble when it has any. One that failed keeps the same actions, on the line that says it was not
/// sent.
struct ChatPendingRow: View {
    let item: ChatOutbox.Item
    let voice: ChatVoiceServices
    let onRetry: () -> Void
    let onRemove: () -> Void

    var body: some View {
        if let attachment = item.voice {
            voiceRow(attachment)
        } else {
            textRow
        }
    }

    // MARK: - Text

    @ViewBuilder
    private var textRow: some View {
        switch item.state {
        case .sending:
            ChatBubble(text: item.body, fromViewer: true)
                .opacity(0.6)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: item.body))
                .accessibilityValue(Text("You"))
                .accessibilityIdentifier("chat.message")
        case .failed(let reason, let canRetry):
            Button {
                if canRetry { onRetry() }
            } label: {
                VStack(alignment: .trailing, spacing: 4) {
                    ChatBubble(text: item.body, fromViewer: true)
                        .opacity(0.6)
                    Label(canRetry ? "Not sent. Tap to retry." : "Not sent", systemImage: "exclamationmark.circle")
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Remove", systemImage: "trash", role: .destructive, action: onRemove)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: item.body))
            .accessibilityValue(canRetry ? Text("Not sent. Tap to retry.") : Text("Not sent"))
            .accessibilityHint(Text(verbatim: reason))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Remove", onRemove)
            .accessibilityIdentifier("chat.unsent")
        }
    }

    // MARK: - Voice

    @ViewBuilder
    private func voiceRow(_ attachment: ChatOutbox.Item.Voice) -> some View {
        switch item.state {
        case .sending:
            voiceContent(attachment)
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .failed(let reason, let canRetry):
            VStack(alignment: .trailing, spacing: 4) {
                voiceContent(attachment)
                // Not the whole row, as a text message is: a tap on the bubble plays the recording. This line is what
                // sends it again, and what a VoiceOver user finds the Remove action on.
                Button {
                    if canRetry { onRetry() }
                } label: {
                    Label(canRetry ? "Not sent. Tap to retry." : "Not sent", systemImage: "exclamationmark.circle")
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: item.previewText))
                .accessibilityValue(canRetry ? Text("Not sent. Tap to retry.") : Text("Not sent"))
                .accessibilityHint(Text(verbatim: reason))
                .accessibilityAction(named: "Remove", removeVoiceItem)
                .accessibilityIdentifier("chat.unsent")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .contextMenu {
                Button("Remove", systemImage: "trash", role: .destructive, action: removeVoiceItem)
            }
        }
    }

    /// The bubble and, when the message has words of its own, those under it, faded as a text message is while it is not
    /// delivered.
    private func voiceContent(_ attachment: ChatOutbox.Item.Voice) -> some View {
        VStack(alignment: .trailing, spacing: 4) {
            ChatVoiceBubble(
                voice: ChatVoice(durationMs: attachment.durationMs), key: item.clientID, subject: .unsent,
                fromViewer: true, playback: voice.playback, coordinator: voice.coordinator,
                onToggle: {
                    voice.playback.toggleLocal(
                        file: attachment.fileURL, key: item.clientID, durationMs: attachment.durationMs)
                })
            if item.hasVisibleText {
                ChatBubble(text: item.body, fromViewer: true)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: item.body))
                    .accessibilityValue(Text("You"))
                    .accessibilityIdentifier("chat.message")
            }
        }
        .opacity(0.6)
    }

    /// Removes the item, and its recording with it, so a replay of that recording ends first: nothing may play on with no
    /// bubble to show it.
    private func removeVoiceItem() {
        voice.playback.stop(ifEngagedBy: item.clientID)
        onRemove()
    }
}

/// The rounded box a message's text sits in.
private struct ChatBubble: View {
    let text: String
    let fromViewer: Bool

    var body: some View {
        Text(verbatim: text)
            .font(.body)
            .foregroundStyle(fromViewer ? Color.white : Color.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                fromViewer ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            // Room on the other side, so a long message still reads as one person's.
            .padding(fromViewer ? .leading : .trailing, 48)
    }
}
