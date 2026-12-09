//
//  ChatVoiceComposerView.swift
//  Marauders
//

import SwiftUI

// What the person who SENDS a voice message sees and touches: the microphone, the recording bar and the review card. The
// conversation's composer region chooses the bar or the card with `ChatVoiceComposer.region(phase:canSend:)` and shows the
// microphone with `ChatVoiceComposer.showsMicrophone(fieldIsEmpty:canSend:)`; what each says is worked out in
// `ChatVoiceComposerContent` and `ChatVoiceComposer+Card`, and these views only draw it. Every target is at least 44 by 44
// points.

// MARK: - The microphone

/// The microphone that stands where the send arrow does while the field is empty. A tap puts the keyboard away, so that
/// the recording bar which takes the composer's place is not covered by it, and starts a recording.
struct ChatVoiceMicrophoneButton: View {
    let composer: ChatVoiceComposer
    /// The size of the symbol: the send arrow's, which grows with the text size.
    let iconSize: CGFloat
    /// Runs first on a tap. The conversation puts the keyboard away here.
    let onTap: () -> Void

    var body: some View {
        Button {
            onTap()
            Task { await composer.startRecording() }
        } label: {
            Image(systemName: "mic.circle.fill")
                .font(.system(size: iconSize))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Record a voice message")
        .accessibilityIdentifier("chat.voice.record")
    }
}

// MARK: - The recording bar

/// What stands in the composer's place while a recording runs: Cancel, a dot that pulses (still when Reduce Motion is on),
/// the time over the longest a recording can be, and Stop. The two buttons and the time stack on two lines at the largest
/// text sizes.
struct ChatVoiceRecordingBar: View {
    let composer: ChatVoiceComposer

    /// The buttons' symbols grow with the text size, as the send arrow's does.
    @ScaledMetric(relativeTo: .title) private var iconSize: CGFloat = 34

    var body: some View {
        let content = ChatVoiceRecordingContent(elapsedMs: composer.elapsedMs)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                cancel
                timer(content)
                Spacer(minLength: 0)
                stop(content)
            }
            VStack(spacing: 4) {
                timer(content)
                HStack(spacing: 12) {
                    cancel
                    Spacer(minLength: 0)
                    stop(content)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.voice.recording")
    }

    private var cancel: some View {
        Button {
            composer.cancelRecording()
        } label: {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: iconSize))
                // The label colour at 60%, as a caption: the system's `.secondary` is too faint on a bar.
                .foregroundStyle(Color.primary.opacity(0.6))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Cancel recording")
        .accessibilityIdentifier("chat.voice.cancel")
    }

    private func stop(_ content: ChatVoiceRecordingContent) -> some View {
        Button {
            composer.stopRecording()
        } label: {
            Image(systemName: "stop.circle.fill")
                .font(.system(size: iconSize))
                .foregroundStyle(Color.red)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Stop recording")
        .accessibilityValue(Text(verbatim: content.stopValue))
        .accessibilityIdentifier("chat.voice.stop")
    }

    /// The dot and the time. VoiceOver reads the time as a sentence and may ask for it again while it changes.
    private func timer(_ content: ChatVoiceRecordingContent) -> some View {
        HStack(spacing: 8) {
            RecordingDot()
            Text(verbatim: content.timerText)
                .font(.body.monospacedDigit())
                .accessibilityLabel(Text(verbatim: content.timerLabel))
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("chat.voice.timer")
        }
    }
}

/// The red dot that says the microphone is on. It pulses, and stays still while Reduce Motion is on. It has a state of
/// its own, so a copy that appears when the bar changes its layout starts its own pulse.
private struct RecordingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDimmed = false

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 10, height: 10)
            .opacity(isDimmed && !reduceMotion ? 0.25 : 1)
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 0.8).repeatForever(autoreverses: true), value: isDimmed
            )
            .onAppear { isDimmed = true }
            // The time and the Stop button say that a recording runs.
            .accessibilityHidden(true)
    }
}

// MARK: - The review card

/// The card that holds a recording until it is sent or recorded again: a replay, its length, the language chip, the text
/// written down from it (or why there is none), and Record again and Send. Send is always there, in every state of the
/// text: it sends the text only when it is ready, and the audio alone otherwise.
///
/// The card owns the replay's key, a new one for each recording (the conversation gives the card the recording's file as
/// its `id`), so the replay is never the pending bubble's, whose key is the outbox's. A replay never outlives its card:
/// Send ends it first, Record again and leaving end it through the audio coordinator, and a card that goes any other way
/// (the other person stops following while it replays) ends it as it disappears.
///
/// The card is never taller than the height it is proposed. The conversation's bottom inset proposes the composer region
/// the room between the navigation bar and the tab bar, less the 44 points that the reading-language header needs at the
/// least, and the region leaves the card that less its own padding. While the card fits, it is drawn at its own height:
/// at an ordinary text size with the transcript in a box of its own, at an accessibility size with the transcript in full.
/// When it does not fit, it is one column that scrolls as a whole inside that height: the replay and the chip, the text,
/// and Record again and Send move together, with nothing pinned and no scroller inside the scroller.
struct ChatVoiceReviewCard: View {
    let composer: ChatVoiceComposer
    let recording: ChatVoiceRecording
    let playback: ChatVoicePlayback

    @State private var replayKey = UUID()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// How tall the transcript may grow before it scrolls, in points and not scaled with the text size: a transcript can
    /// run to a whole minute of speech, and a limit that grew with the text would be taller than the screen at the largest
    /// sizes. A note, and the button that belongs to it, have no limit. Where the whole card scrolls (the accessibility
    /// sizes, or a room too small for the card) the transcript has no limit either.
    private static let textAreaLimit: CGFloat = 240

    /// The card's shape: its background, and the clip of the column that scrolls inside it.
    private static let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        let content = ChatVoiceCardContent(
            durationMs: recording.durationMs, languageCode: composer.languageCode, textState: composer.textState,
            replay: playback.state(for: replayKey), isSendPending: composer.isSendPending)
        // The first child that is no taller than the proposed height is drawn; the scrolling column takes that whole
        // height when none is. `chat.voice.card` is on the box that is drawn, so its frame is what a person sees of the card.
        ViewThatFits(in: .vertical) {
            column(content, capsTranscript: !dynamicTypeSize.isAccessibilitySize)
            ScrollView {
                column(content, capsTranscript: false)
            }
            .scrollIndicatorsFlash(onAppear: true)
            .clipShape(Self.shape)
        }
        .background(.quaternary, in: Self.shape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.voice.card")
        .onDisappear { playback.stop(ifEngagedBy: replayKey) }
    }

    /// Everything the card shows, in one column with the card's padding. `capsTranscript` puts the transcript in a box of
    /// its own that scrolls from `textAreaLimit` on; a column that scrolls as a whole draws it in full.
    private func column(_ content: ChatVoiceCardContent, capsTranscript: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header(content)
            textArea(content, capsTranscript: capsTranscript)
            actions(content)
        }
        .padding(12)
    }

    // MARK: Replay, length and language

    /// The replay with its length, and the chip. They stack at the largest text sizes.
    private func header(_ content: ChatVoiceCardContent) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                replay(content)
                length(content)
                Spacer(minLength: 0)
                chip(content)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    replay(content)
                    length(content)
                }
                chip(content)
            }
        }
    }

    private func replay(_ content: ChatVoiceCardContent) -> some View {
        Button {
            playback.toggleLocal(file: recording.fileURL, key: replayKey, durationMs: recording.durationMs)
        } label: {
            Image(systemName: content.replaySymbol)
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(verbatim: content.replayLabel))
        // The length and, while it plays or is paused, the state.
        .accessibilityValue(Text(verbatim: content.replayValue))
        .accessibilityIdentifier("chat.voice.replay")
    }

    /// The length as the bubble of the sent message shows it. The replay's value says it for VoiceOver.
    private func length(_ content: ChatVoiceCardContent) -> some View {
        Text(verbatim: content.lengthText)
            .font(.subheadline.monospacedDigit())
            .accessibilityHidden(true)
    }

    /// The language the sender spoke, as a menu of the languages that can be written down. It is drawn in the accent colour
    /// while none is chosen, which is what the sender has to press.
    private func chip(_ content: ChatVoiceCardContent) -> some View {
        Menu {
            ForEach(content.choices) { choice in
                Button {
                    composer.chooseLanguage(choice.code)
                } label: {
                    if choice.isCurrent {
                        Label(choice.name, systemImage: "checkmark")
                    } else {
                        Text(verbatim: choice.name)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                // A menu's label is measured on one line and cannot grow taller afterwards, so at the largest text sizes the
                // name shrinks to fit the chip instead of wrapping out of it or being cut off with an ellipsis.
                Text(verbatim: content.chipTitle)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Image(systemName: "chevron.down")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(content.chipNeedsChoice ? Color.onBrandGold : Color.primary)
            // The vertical padding keeps the marks above Thai letters inside the chip at the largest text sizes.
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(
                content.chipNeedsChoice ? AnyShapeStyle(Color.brandGold) : AnyShapeStyle(.fill.tertiary),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .disabled(!content.chipIsEnabled)
        .accessibilityLabel(Text(verbatim: content.chipLabel))
        .accessibilityValue(Text(verbatim: content.chipValue))
        .accessibilityIdentifier("chat.voice.language")
    }

    // MARK: The text

    /// What the recording was written down as, or why it was not, with the button that belongs to the state. A transcript is
    /// in a box as tall as it is, up to `textAreaLimit`, which scrolls from there, when `capsTranscript` is set. A frame
    /// that has only a maximum grows to it whatever its content needs, so a copy of the area that nobody sees sizes the box
    /// (the frame takes what it needs, no more than the limit) and the copy that scrolls is drawn over it. A note is a
    /// short sentence of the app's own, and the button under it (Download or Try again) is how the sender goes on: both are
    /// drawn at their own height with nothing to scroll, so that no text size cuts the sentence or puts the button out of
    /// sight. Without `capsTranscript` the transcript is drawn in full as well.
    @ViewBuilder
    private func textArea(_ content: ChatVoiceCardContent, capsTranscript: Bool) -> some View {
        let area = VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if content.showsSpinner {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                words(content)
            }
            if content.offersDownload {
                download(content)
            }
            if content.offersTryAgain {
                tryAgain(content)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if content.isTranscript && capsTranscript {
            area
                .hidden()
                .frame(maxHeight: Self.textAreaLimit)
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .topLeading) {
                    ScrollView { area }
                        .scrollBounceBehavior(.basedOnSize)
                }
        } else {
            area
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func words(_ content: ChatVoiceCardContent) -> some View {
        Text(verbatim: content.words)
            .font(content.isTranscript ? .body : .subheadline)
            // The label colour at 60% for a note, as a caption: the system's `.secondary` is too faint on white.
            .foregroundStyle(content.isTranscript ? Color.primary : Color.primary.opacity(0.6))
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("chat.voice.text")
    }

    /// Installs the language's speech pack and writes the recording down in the same step. While the install runs the
    /// button waits, and says how far it has come as its value, with a bar under it that VoiceOver need not read twice.
    private func download(_ content: ChatVoiceCardContent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task { await composer.downloadPack() }
            } label: {
                title("Download")
            }
            .buttonStyle(.bordered)
            .roundedButtonShape()
            .controlSize(.large)
            .disabled(!content.downloadIsEnabled)
            .accessibilityValue(Text(verbatim: content.downloadValue ?? ""))
            .accessibilityIdentifier("chat.voice.download")
            if let progress = content.downloadProgress {
                ProgressView(value: progress)
                    .accessibilityHidden(true)
            }
        }
    }

    private func tryAgain(_ content: ChatVoiceCardContent) -> some View {
        Button {
            composer.retryTranscription()
        } label: {
            title("Try again")
        }
        .buttonStyle(.bordered)
        .roundedButtonShape()
        .controlSize(.large)
        .disabled(!content.tryAgainIsEnabled)
        .accessibilityIdentifier("chat.voice.tryAgain")
    }

    // MARK: Record again and Send

    /// The two buttons side by side, or one over the other at the largest text sizes.
    private func actions(_ content: ChatVoiceCardContent) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                recordAgain(content)
                Spacer(minLength: 0)
                send(content)
            }
            VStack(spacing: 8) {
                recordAgain(content).frame(maxWidth: .infinity)
                send(content).frame(maxWidth: .infinity)
            }
        }
    }

    private func recordAgain(_ content: ChatVoiceCardContent) -> some View {
        Button {
            Task { await composer.recordAgain() }
        } label: {
            title("Record again")
        }
        .buttonStyle(.bordered)
        .roundedButtonShape()
        .controlSize(.large)
        .disabled(!content.recordAgainIsEnabled)
        .accessibilityIdentifier("chat.voice.recordAgain")
    }

    /// Always there. Its replay ends first (R79), then the message goes to the outbox, with the text only when it is ready;
    /// while the text is being written it waits for it (R95), dimmed, beside the "Writing it down…" spinner.
    private func send(_ content: ChatVoiceCardContent) -> some View {
        Button {
            playback.stop(ifEngagedBy: replayKey)
            composer.send()
        } label: {
            title("Send")
        }
        .buttonStyle(.gold)
        .controlSize(.large)
        .disabled(!content.sendIsEnabled)
        .accessibilityLabel("Send voice message")
        .accessibilityIdentifier("chat.voice.send")
    }

    /// The title of one of the card's buttons. It wraps at the largest text sizes, where the button's style would cut it
    /// off with an ellipsis.
    private func title(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - The microphone alert

/// The alert that explains a denied microphone and leads to Settings. It is bound to the composer's flag, which the tap on
/// the microphone sets and the alert clears when it goes.
private struct ChatVoiceMicrophoneAlert: ViewModifier {
    @Bindable var composer: ChatVoiceComposer
    @Environment(\.openURL) private var openURL

    func body(content: Content) -> some View {
        content.alert("Microphone Access Is Off", isPresented: $composer.showsMicrophoneDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("To record a voice message, allow the microphone for Marauders in Settings.")
        }
    }
}

extension View {
    /// Shows the microphone alert of `composer` over this view.
    func chatVoiceMicrophoneAlert(composer: ChatVoiceComposer) -> some View {
        modifier(ChatVoiceMicrophoneAlert(composer: composer))
    }
}
