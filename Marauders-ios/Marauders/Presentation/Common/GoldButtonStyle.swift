//
//  GoldButtonStyle.swift
//  Marauders
//

import SwiftUI

/// The app's button, a rounded rectangle as Instagram draws its own: gold with a dark label (`.gold`), or, for a quieter
/// state such as Following, the system's dark grey with a white label (`.quiet`). Both stand in for
/// `.borderedProminent`, whose label is white whatever the tint is, and white on this gold is 2.1:1
/// (`GoldButtonStyleTests` renders them and measures).
///
/// The size follows `controlSize`, as the system's does; a label that wants the whole width asks for it itself, with
/// `frame(maxWidth: .infinity)`.
struct GoldButtonStyle: ButtonStyle {
    /// The corners of every button in the app: this style's, and the system's own bordered and prominent ones, which
    /// take them with `roundedButtonShape()` (`PresentationSourceRulesTests` holds each of them to it).
    static let cornerRadius: CGFloat = 8

    /// The gold fill, or the grey one.
    var isPrimary = true

    func makeBody(configuration: Configuration) -> some View {
        GoldButtonContent(configuration: configuration, isPrimary: isPrimary)
    }

    /// Its own view, not the style's `body`, so it can read the environment: whether the button is enabled and how big it is.
    private struct GoldButtonContent: View {
        let configuration: ButtonStyleConfiguration
        let isPrimary: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize

        private static let shape = RoundedRectangle(cornerRadius: GoldButtonStyle.cornerRadius, style: .continuous)

        var body: some View {
            configuration.label
                .fontWeight(.semibold)
                .foregroundStyle(isPrimary ? Color.onBrandGold : Color.primary)
                .padding(.horizontal, padding.width)
                .padding(.vertical, padding.height)
                .background(fill, in: Self.shape)
                .contentShape(Self.shape)
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.snappy(duration: 0.15), value: configuration.isPressed)
        }

        /// Gold, a deeper gold while pressed; or the grey of the system's own bordered button (`systemGray4`, which
        /// Message on a profile is drawn in beside it), a step lighter while pressed.
        private var fill: Color {
            if isPrimary { return configuration.isPressed ? .brandGoldDeep : .brandGold }
            return configuration.isPressed ? Color(.systemGray3) : Color(.systemGray4)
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
    /// A gold rounded rectangle with a dark label.
    static var gold: GoldButtonStyle { GoldButtonStyle() }

    /// A dark grey rounded rectangle with a white label.
    static var quiet: GoldButtonStyle { GoldButtonStyle(isPrimary: false) }
}

extension View {
    /// The corners of the gold buttons, for a system bordered or prominent button, which is a capsule unless it says
    /// otherwise. It goes on the button itself: set once above a sheet or a pushed screen it does not reach them, and a
    /// profile's Message button stayed a capsule.
    func roundedButtonShape() -> some View {
        buttonBorderShape(.roundedRectangle(radius: GoldButtonStyle.cornerRadius))
    }
}

#Preview {
    VStack(spacing: 16) {
        Button("Try Again") {}.buttonStyle(.gold)
        Button("Following") {}.buttonStyle(.quiet)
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
