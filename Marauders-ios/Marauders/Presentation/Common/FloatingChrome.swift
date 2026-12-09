//
//  FloatingChrome.swift
//  Marauders
//

import SwiftUI

/// How a pill, a tag or a button that floats over the map looks: Liquid Glass, the glass the system draws for the tab
/// bar and the sheets (docs/adr/018-liquid-glass.md). It is defined once, in `floatingBacking`, so a change of look is a
/// change in this file and nowhere else.
extension View {
    /// The Liquid Glass backing every floating pill, tag and button shares.
    func floatingBacking<S: Shape>(in shape: S) -> some View {
        glassEffect(.regular, in: shape)
    }

    /// A control floating over the map, in the shape it is tapped in: glass that answers a touch, and a hairline edge on
    /// top. The glass has an edge light and depth of its own, so there is no shadow of ours. A control that shows a
    /// state, such as the sharing capsule, can tint and thicken its edge.
    func floatingChrome<S: InsettableShape, Edge: ShapeStyle>(
        in shape: S, edge: Edge, edgeWidth: CGFloat = 0.5
    ) -> some View {
        glassEffect(.regular.interactive(), in: shape)
            .overlay { shape.strokeBorder(edge, lineWidth: edgeWidth) }
    }

    /// A control floating over the map with the plain hairline edge, in a faint gold.
    func floatingChrome<S: InsettableShape>(in shape: S) -> some View {
        floatingChrome(in: shape, edge: Color.brandGold.opacity(0.35))
    }

    /// A short status message floating over the map, such as "Finding your location…": subheadline text on a glass
    /// capsule, without an edge.
    func floatingStatusPill() -> some View {
        font(.subheadline.weight(.medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .floatingBacking(in: Capsule())
    }
}

extension Glass {
    /// The glass of a control that sits over a playing video, such as the feed's buttons: tinted dark, so a white icon
    /// and count can be read over a bright frame. Plain glass lets the frame through, and the white count looked
    /// weaker on it than on this one (ADR-018).
    static var overVideo: Glass {
        Glass.regular.tint(Color.black.opacity(0.4))
    }
}

#Preview {
    ZStack {
        LinearGradient(colors: [.green, .blue], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
        VStack(spacing: 16) {
            Text("Finding your location…").floatingStatusPill()
            HStack(spacing: 12) {
                Text("Search clips")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .floatingChrome(in: Capsule())
                Image(systemName: "location.fill")
                    .frame(width: 44, height: 44)
                    .floatingChrome(in: Circle())
                Text("Sharing")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .floatingChrome(in: Capsule(), edge: Color.green, edgeWidth: 1.5)
            }
        }
    }
}
