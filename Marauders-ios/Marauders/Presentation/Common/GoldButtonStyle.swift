//
//  GoldButtonStyle.swift
//  Marauders
//

import SwiftUI

/// The app's button: a gold capsule with a dark label (`.gold`), or, for a quieter state such as Following, the same
/// capsule as a gold outline with a white label (`.goldOutline`). Both stand in for `.borderedProminent`, whose label is
/// white whatever the tint is, and white on this gold is 2.1:1 (`GoldButtonStyleTests` renders them and measures).
///
/// The size follows `controlSize`, as the system's does; a label that wants the whole width asks for it itself, with
/// `frame(maxWidth: .infinity)`.
struct GoldButtonStyle: ButtonStyle {
    /// A gold fill, or only a gold outline.
    var isFilled = true

    func makeBody(configuration: Configuration) -> some View {
        GoldButtonContent(configuration: configuration, isFilled: isFilled)
    }

    /// Its own view, not the style's `body`, so it can read the environment: whether the button is enabled and how big it is.
    private struct GoldButtonContent: View {
        let configuration: ButtonStyleConfiguration
        let isFilled: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize

        var body: some View {
            configuration.label
                .fontWeight(.semibold)
                .foregroundStyle(isFilled ? Color.onBrandGold : Color.primary)
                .padding(.horizontal, padding.width)
                .padding(.vertical, padding.height)
                .background { fill }
                .overlay { outline }
                .contentShape(Capsule())
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }

        @ViewBuilder
        private var fill: some View {
            if isFilled {
                Capsule().fill(configuration.isPressed ? Color.brandGoldDeep : Color.brandGold)
            } else {
                Capsule().fill(configuration.isPressed ? Color.brandGold.opacity(0.18) : Color.clear)
            }
        }

        @ViewBuilder
        private var outline: some View {
            if !isFilled {
                Capsule().strokeBorder(Color.brandGold.opacity(0.7), lineWidth: 1)
            }
        }

        /// The room around the label: the size of the system's prominent button at each control size.
        private var padding: CGSize {
            switch controlSize {
            case .mini: CGSize(width: 8, height: 2)
            case .small: CGSize(width: 10, height: 4)
            case .large: CGSize(width: 20, height: 12)
            case .extraLarge: CGSize(width: 24, height: 14)
            default: CGSize(width: 14, height: 7)
            }
        }
    }
}

extension ButtonStyle where Self == GoldButtonStyle {
    /// A gold capsule with a dark label.
    static var gold: GoldButtonStyle { GoldButtonStyle() }

    /// A gold outline with a white label.
    static var goldOutline: GoldButtonStyle { GoldButtonStyle(isFilled: false) }
}

#Preview {
    VStack(spacing: 16) {
        Button("Try Again") {}.buttonStyle(.gold)
        Button("Following") {}.buttonStyle(.goldOutline)
        Button("Send") {}.buttonStyle(.gold).controlSize(.large)
        Button("Disabled") {}.buttonStyle(.gold).disabled(true)
        Button {
        } label: {
            Text("Update").frame(maxWidth: .infinity)
        }
        .buttonStyle(.gold)
        .padding(.horizontal, 32)
    }
    .padding()
    .background(Color.black)
    .preferredColorScheme(.dark)
}
