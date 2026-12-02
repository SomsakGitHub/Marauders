//
//  ChatMessageRow.swift
//  Marauders
//

import SwiftUI

/// One delivered message: a bubble at the trailing side for the viewer's own, at the leading side for the other
/// person's, with the caption that says what translation did under it, and the button that fixes it when one can.
struct ChatMessageRow: View {
    let display: ChatRowDisplay
    let fromViewer: Bool
    /// The other person's handle as the screen shows it: VoiceOver says it after their messages.
    let otherHandle: String
    /// Downloads the language models of a `modelsNotInstalled` message.
    var onDownload: () -> Void = {}
    /// Translates a `failed` message again.
    var onRetry: () -> Void = {}

    var body: some View {
        VStack(alignment: fromViewer ? .trailing : .leading, spacing: 4) {
            ChatBubble(text: display.text, fromViewer: fromViewer)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: display.text))
                // Who wrote it: the side and the colour say so on screen only.
                .accessibilityValue(fromViewer ? Text("You") : Text(verbatim: otherHandle))
                .accessibilityIdentifier("chat.message")
            caption
        }
        .frame(maxWidth: .infinity, alignment: fromViewer ? .trailing : .leading)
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
struct ChatPendingRow: View {
    let item: ChatOutbox.Item
    let onRetry: () -> Void
    let onRemove: () -> Void

    var body: some View {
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
