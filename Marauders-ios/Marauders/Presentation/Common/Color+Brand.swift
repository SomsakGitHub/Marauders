//
//  Color+Brand.swift
//  Marauders
//

import SwiftUI

/// The app's look is one champagne gold on black (docs/adr/016-luxury-theme.md), with a little of Instagram's
/// vocabulary in it: a story ring around an avatar and a like that is an outline until it is liked
/// (docs/adr/017-luxury-with-instagram.md). Its colours are here, so changing the brand is a change of this file, of
/// the `AccentColor` asset (`BrandPaletteTests` holds the two together) and of the app icon.
extension Color {
    /// The accent: the fill of a gold button and of the viewer's chat bubbles, the liked bolt, the "+" on an author's
    /// avatar and the ring around an avatar. 10:1 on black. A label on it is `onBrandGold`: white is 2.1:1.
    static let brandGold = Color(red: 208 / 255, green: 176 / 255, blue: 113 / 255)

    /// A gold button while a finger is on it.
    static let brandGoldDeep = Color(red: 184 / 255, green: 151 / 255, blue: 90 / 255)

    /// The light end of a gold gradient: the shine of the splash's wordmark.
    static let brandGoldHighlight = Color(red: 233 / 255, green: 216 / 255, blue: 166 / 255)

    /// The label, the symbol or the count on a gold fill: near black with a warm cast, 9:1 on gold.
    static let onBrandGold = Color(red: 23 / 255, green: 18 / 255, blue: 10 / 255)
}

extension LinearGradient {
    /// Gold lit from above, the light end at the top and the deep end at the bottom: the monogram of the splash and the
    /// ring around an avatar. Decorative, so it carries no text.
    @MainActor static let brandGoldLit = LinearGradient(
        colors: [.brandGoldHighlight, .brandGold, .brandGoldDeep], startPoint: .top, endPoint: .bottom)
}
