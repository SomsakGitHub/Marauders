//
//  ChatVoiceBubble.swift
//  Marauders
//

import SwiftUI

/// The bubble of a voice message: a Play/Pause button, a thin bar that shows how far it has played, and its length. When
/// the audio did not load, a line under it says so and is a button that tries again.
///
/// It reads the playback itself, under `key`: the server's id for a delivered message, the client id of one that is not
/// delivered yet. What it draws comes from `ChatVoiceBubbleContent`, which has no progress in it, and only the bar reads the
/// progress, so the playback's ten updates a second redraw one thin shape and not the bubble (R55).
///
/// For VoiceOver the bubble is a container named "Voice message" with its length and state as the value, and its Play
/// button inside it. Every target is at least 44 by 44.
struct ChatVoiceBubble: View {
    let voice: ChatVoice
    /// What the playback keeps this bubble's state under.
    let key: UUID
    let subject: ChatVoiceBubbleContent.Subject
    /// The viewer's own bubbles are filled with the accent colour, the other person's are grey, as a text bubble is.
    let fromViewer: Bool
    let playback: ChatVoicePlayback
    let coordinator: ChatAudioCoordinator
    /// A tap on Play, on Pause, or on the line that tries again: whatever the playback does with this message's turn.
    let onToggle: () -> Void

    var body: some View {
        let content = ChatVoiceBubbleContent(voice: voice, state: playback.state(for: key), subject: subject)
        // Neither the playback nor the listen model refuses to start while a recording runs: this is the only guard.
        let isEnabled = ChatVoiceControls.playIsEnabled(isRecording: coordinator.isRecording)
        VStack(alignment: fromViewer ? .trailing : .leading, spacing: 4) {
            bubble(content, isEnabled: isEnabled)
            if let failure = content.failureText {
                retry(failure, isEnabled: isEnabled)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
        .accessibilityValue(Text(verbatim: content.accessibilityValue))
        .accessibilityIdentifier("chat.voice.bubble")
    }

    // MARK: - Pieces

    private var foreground: Color {
        fromViewer ? Color.white : Color.primary
    }

    private func bubble(_ content: ChatVoiceBubbleContent, isEnabled: Bool) -> some View {
        HStack(spacing: 4) {
            Button(action: onToggle) {
                ZStack {
                    if content.showsSpinner {
                        ProgressView()
                            .tint(foreground)
                    } else {
                        Image(systemName: content.playSymbol)
                            .font(.title3)
                    }
                }
                .foregroundStyle(foreground)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isEnabled)
            .accessibilityLabel(Text(verbatim: content.playLabel))
            .accessibilityValue(Text(verbatim: content.accessibilityValue))
            .accessibilityIdentifier("chat.voice.play")

            VStack(alignment: .leading, spacing: 4) {
                ChatVoiceProgressBar(playback: playback, key: key, color: foreground)
                Text(verbatim: content.durationText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(foreground.opacity(0.85))
            }
            // Air above the bar and below the length, which only shows at the largest text sizes, where the length grows
            // taller than the 44-point button and would otherwise leave the bar on the bubble's edge.
            .padding(.vertical, 4)
            .frame(minWidth: 96, idealWidth: 150, maxWidth: 180)
            // The label and the value of the bubble say it.
            .accessibilityHidden(true)
        }
        .padding(.leading, 6)
        .padding(.trailing, 16)
        .background(
            fromViewer ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.quaternary),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        // Room on the other side, so a voice message still reads as one person's.
        .padding(fromViewer ? .leading : .trailing, 48)
    }

    /// The words that say the audio did not load, which are also the button that loads it again.
    private func retry(_ failure: String, isEnabled: Bool) -> some View {
        Button(action: onToggle) {
            Label {
                Text(verbatim: failure)
            } icon: {
                Image(systemName: "exclamationmark.circle")
            }
            .font(.caption2)
            .foregroundStyle(.red)
            .multilineTextAlignment(fromViewer ? .trailing : .leading)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityIdentifier("chat.voice.retry")
    }
}

/// How far the sound has played, as a thin line on a track. It reads the playback itself: the one part of a voice bubble
/// that depends on the progress.
private struct ChatVoiceProgressBar: View {
    let playback: ChatVoicePlayback
    let key: UUID
    let color: Color

    var body: some View {
        let progress = ChatVoiceBubbleContent.progress(of: playback.state(for: key))
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(color.opacity(0.3))
                Capsule()
                    .fill(color)
                    .frame(width: proxy.size.width * progress)
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }
}

/// The button under a translated voice message that speaks the translation in a voice of the reader's language, "Listen in
/// Russian", and becomes "Stop" while that message's translation is spoken.
///
/// What it shows comes from `ChatVoiceControls`. The offer is asked of the listen model on every draw and never kept: the
/// voice chooser scans the voices installed on the iPhone, and a voice that was removed since takes the button away at the
/// next draw (R56 b). Speaking calls the model with the SAME text the offer was made for, which is the text on screen.
struct ChatListenButton: View {
    let message: ChatMessage
    let display: ChatRowDisplay
    let readingLanguage: ListeningLanguage?
    let listen: ChatListenModel
    let coordinator: ChatAudioCoordinator

    var body: some View {
        let controls = ChatVoiceControls(
            isRecording: coordinator.isRecording,
            isSpeaking: listen.isSpeaking(message.id),
            offer: listen.offer(for: message, display: display, readingLanguage: readingLanguage))
        switch controls.listen {
        case .hidden:
            EmptyView()
        case .listen(let offer, let isEnabled):
            button(isEnabled: isEnabled) {
                listen.toggle(messageID: message.id, text: display.text, offer: offer)
            } label: {
                Label("Listen in \(offer.languageName)", systemImage: "speaker.wave.2")
            }
        case .stop:
            button(isEnabled: true) {
                listen.stop()
            } label: {
                Label("Stop", systemImage: "stop.fill")
            }
        }
    }

    /// At least 44 × 44: the frame and the shape are inside the label, which is what takes the touch.
    private func button<Content: View>(
        isEnabled: Bool, action: @escaping () -> Void, @ViewBuilder label: () -> Content
    ) -> some View {
        Button(action: action) {
            label()
                .font(.caption.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(!isEnabled)
        .accessibilityIdentifier("chat.listen")
    }
}
