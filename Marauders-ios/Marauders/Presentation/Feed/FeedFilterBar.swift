//
//  FeedFilterBar.swift
//  Marauders
//

import SwiftUI

/// The two round buttons at the top right of the Feed that narrow its posts to one author's sex and one author's
/// country: the sex menu first and the country button at the far right, 8 points apart. They are the Map's pair of
/// buttons in the dark glass of the controls that sit over a video. While a filter is on, its sex glyph is filled or its
/// country shows as a flag, and its edge is a thicker gold, so a feed that shows less says why.
struct FeedFilterBar: View {
    /// The sex the posts are narrowed to; nil is All.
    let sexFilter: ProfileSex?
    /// The country the posts are narrowed to, as the upper-case code the list of countries gives; nil is All.
    let countryFilter: String?
    let onSelectSex: (ProfileSex?) -> Void
    let onOpenCountries: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            sexMenu
            countryButton
        }
    }

    /// A menu of All, Male, Female and Other with a tick on the current choice, the same items as the Map's.
    private var sexMenu: some View {
        let isFiltering = sexFilter != nil
        let glyph = isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
        return Menu {
            SexFilterItems(selection: sexFilter, identifierPrefix: "feed.sexFilter", onSelect: onSelectSex)
        } label: {
            Image(systemName: glyph)
                .font(.headline)
                // White, as the rail's icons are: this glass is tinted dark so that white reads over a bright frame.
                .foregroundStyle(Color.white)
                // The glyph stops growing at the largest size that is not an accessibility size, as the tab bar does,
                // or it would outgrow its 44-point circle.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .filterCircle(isFiltering: isFiltering)
        }
        .accessibilityLabel("Filter by sex")
        .accessibilityValue(ProfileSex.filterTitle(sexFilter))
        .accessibilityIdentifier("feed.sexFilter")
    }

    /// Opens the list of countries; the flag of the chosen one, or a globe for All.
    private var countryButton: some View {
        Button(action: onOpenCountries) {
            Text(countryFilter.map { Country.flagEmoji(for: $0) } ?? "🌐")
                .font(.system(size: 24))
                .filterCircle(isFiltering: countryFilter != nil)
        }
        .accessibilityLabel("Filter by country")
        .accessibilityValue(countryFilter.map { Text(CountryCatalog.name(for: $0)) } ?? Text("All countries"))
        .accessibilityIdentifier("feed.countryFilter")
    }
}

extension View {
    /// A 44-point circle of the dark glass that sits over a video, with the gold edge of the Map's buttons: a hairline,
    /// and a thicker line while the filter the button stands for is on.
    fileprivate func filterCircle(isFiltering: Bool) -> some View {
        frame(width: 44, height: 44)
            .glassEffect(Glass.overVideo.interactive(), in: Circle())
            .overlay {
                Circle().strokeBorder(
                    isFiltering ? Color.brandGold : Color.brandGold.opacity(0.35),
                    lineWidth: isFiltering ? 1.5 : 0.5)
            }
    }
}

#Preview {
    ZStack(alignment: .topTrailing) {
        LinearGradient(colors: [.green, .blue], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
        VStack(alignment: .trailing, spacing: 24) {
            FeedFilterBar(sexFilter: nil, countryFilter: nil, onSelectSex: { _ in }, onOpenCountries: {})
            FeedFilterBar(sexFilter: .female, countryFilter: "TH", onSelectSex: { _ in }, onOpenCountries: {})
        }
        .padding(.top, 8)
        .padding(.trailing, 12)
    }
}
