//
//  AvatarView.swift
//  Marauders
//

import SwiftUI

/// Circular profile avatar in Instagram's story ring, in the app's gold: a ring lit from above, a gap that shows the
/// screen behind it, then the picture. `size` is the whole of it, ring included, so a screen's layout does not move.
/// Shows the remote image when available, otherwise a deterministic jewel-tone gradient placeholder derived from the
/// handle.
struct AvatarView: View {
    let url: URL?
    let handle: String?
    var size: CGFloat = 44

    /// The ring and the gap inside it are each about a twentieth of the avatar across, as on Instagram, and never
    /// thinner than a hairline.
    private var ringWidth: CGFloat { max(1.5, size * 0.045) }
    private var gap: CGFloat { max(1.5, size * 0.04) }
    private var pictureSize: CGFloat { max(size - 2 * (ringWidth + gap), 0) }

    var body: some View {
        picture
            .frame(width: pictureSize, height: pictureSize)
            .clipShape(Circle())
            .padding(ringWidth + gap)
            .overlay(Circle().strokeBorder(LinearGradient.brandGoldLit, lineWidth: ringWidth))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    private var picture: some View {
        ZStack {
            Circle().fill(Self.gradient(for: handle))

            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                    case .failure:
                        placeholderGlyph
                    default:
                        ProgressView().tint(.white)
                    }
                }
            } else {
                placeholderGlyph
            }
        }
    }

    private var placeholderGlyph: some View {
        Group {
            if let initial {
                Text(initial)
                    .font(.system(size: pictureSize * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Image(systemName: "person.fill")
                    .font(.system(size: pictureSize * 0.44))
                    .foregroundStyle(.white)
            }
        }
    }

    private var initial: String? {
        guard let handle else { return nil }
        let body = handle.hasPrefix("@") ? String(handle.dropFirst()) : handle
        guard let first = body.first, first.isLetter || first.isNumber else { return nil }
        return String(first).uppercased()
    }

    /// The gradient pairs behind the white initial: six jewels, each from its stone's colour to a darker shade of it
    /// (emerald, sapphire, garnet, amethyst, bronze, graphite). Fixed colours, the same in light and dark, and every stop
    /// carries white at 4.5:1 or better (the lightest, bronze, reaches 5.9:1; `AvatarPaletteTests` checks each one). A
    /// handle keeps its pair's place in the list, so nobody's avatar changes jewel under them.
    static let palettes: [[Color]] = {
        func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
            Color(red: red / 255, green: green / 255, blue: blue / 255)
        }
        return [
            [rgb(138, 90, 20), rgb(82, 52, 8)],  // bronze
            [rgb(31, 71, 150), rgb(15, 38, 94)],  // sapphire
            [rgb(18, 107, 82), rgb(8, 61, 47)],  // emerald
            [rgb(150, 30, 58), rgb(88, 15, 34)],  // garnet
            [rgb(70, 74, 86), rgb(32, 34, 42)],  // graphite
            [rgb(96, 50, 150), rgb(56, 28, 96)],  // amethyst
        ]
    }()

    /// Which pair a handle gets: always the same one for the same handle, so nobody's avatar changes colour.
    static func paletteIndex(for handle: String?) -> Int {
        let seed = handle?.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffffff } ?? 0
        return seed % palettes.count
    }

    private static func gradient(for handle: String?) -> LinearGradient {
        LinearGradient(colors: palettes[paletteIndex(for: handle)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
