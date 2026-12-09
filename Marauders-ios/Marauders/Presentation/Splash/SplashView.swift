//
//  SplashView.swift
//  Marauders
//

import SwiftUI

/// The first thing on screen after the launch screen, which is the same black: the gold monogram of the app icon in its
/// double ring, and the name under it in Didot, spaced wide.
struct SplashView: View {
    @State private var markScale: CGFloat = 0.92
    @State private var markOpacity = 0.0

    /// Gold lit from above: the same three golds as the icon.
    fileprivate static let gold = LinearGradient(
        colors: [.brandGoldHighlight, .brandGold, .brandGoldDeep], startPoint: .top, endPoint: .bottom)

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 28) {
                ZStack {
                    Circle().strokeBorder(Self.gold, lineWidth: 2)
                        .frame(width: 112, height: 112)
                    Circle().strokeBorder(Color.brandGold.opacity(0.45), lineWidth: 0.75)
                        .frame(width: 102, height: 102)
                    Text(verbatim: "M")
                        .font(.custom("Didot-Bold", fixedSize: 60))
                        .foregroundStyle(Self.gold)
                }
                .accessibilityHidden(true)

                SplashWordmark()
            }
            .scaleEffect(markScale)
            .opacity(markOpacity)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.6)) {
                markScale = 1
                markOpacity = 1
            }
        }
    }
}

/// The name under the monogram, in Didot, spaced wide.
struct SplashWordmark: View {
    /// Tracking puts its space after every letter, the last one too, so the letters alone sit left of the middle of
    /// their frame by half of it. The same space in front puts them back.
    private static let tracking: CGFloat = 9

    var body: some View {
        Text("Marauders")
            .textCase(.uppercase)
            .font(.custom("Didot", fixedSize: 22))
            .tracking(Self.tracking)
            .padding(.leading, Self.tracking)
            .foregroundStyle(SplashView.gold)
    }
}

#Preview {
    SplashView()
}
