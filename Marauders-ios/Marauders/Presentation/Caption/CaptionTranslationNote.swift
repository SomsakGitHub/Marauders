//
//  CaptionTranslationNote.swift
//  Marauders
//

import SwiftUI

/// The small note under a caption that says what translation did, with the one button that goes with it: a spinner while
/// it works, "Translated on this iPhone from Thai" and Show original, the way back to the translation, "Not translated"
/// and Download, or "Couldn't translate" and Try Again. White with the caption's shadow, since it lies over the clip.
///
/// Only the button takes touches: the words and the spinner ignore them, so feed paging, tap-to-play and double tap to
/// like keep working over the note, as over the caption.
struct CaptionTranslationNote: View {
    let note: CaptionDisplay.Note
    let actions: CaptionTranslationActions

    /// The row is as tall as a button, spinner or not, so the caption does not move when one replaces the other.
    private static let rowHeight: CGFloat = 44

    var body: some View {
        switch note {
        case .translating:
            ProgressView()
                .controlSize(.small)
                .tint(.white)
                .frame(minHeight: Self.rowHeight, alignment: .leading)
                .allowsHitTesting(false)
                .accessibilityIdentifier("caption.translating")
        case .translated, .showTranslation:
            row(buttonIdentifier: "caption.toggle", action: actions.toggleOriginal)
        case .modelsNotInstalled:
            row(buttonIdentifier: "caption.download", action: actions.download)
        case .failed:
            row(buttonIdentifier: "caption.retry", action: actions.retry)
        }
    }

    /// The words and the button side by side, stacked at large text sizes, as the chat's reasons are.
    private func row(buttonIdentifier: String, action: @escaping () -> Void) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                sentence
                button(identifier: buttonIdentifier, action: action)
            }
            VStack(alignment: .leading, spacing: 0) {
                sentence
                button(identifier: buttonIdentifier, action: action)
            }
        }
    }

    @ViewBuilder private var sentence: some View {
        if let sentence = note.sentence {
            Text(sentence)
                .font(.caption)
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                .fixedSize(horizontal: false, vertical: true)
                .allowsHitTesting(false)
                .accessibilityIdentifier("caption.note")
        }
    }

    /// At least 44 x 44 points to hit: the frame and the shape are inside the label, which is what takes the touch.
    @ViewBuilder private func button(identifier: String, action: @escaping () -> Void) -> some View {
        if let title = note.buttonTitle {
            Button(action: action) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .frame(minWidth: 44, minHeight: Self.rowHeight, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
        }
    }
}
