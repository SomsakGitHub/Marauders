//
//  CountryFilterSheet.swift
//  Marauders
//

import SwiftUI

/// Lets the user pick the country a filter narrows the posts to (`nil` = all): the Map's filter and the Feed's each
/// show it, with an identifier prefix of their own for their rows.
struct CountryFilterSheet: View {
    @Binding var selection: String?
    /// What every identifier of the sheet begins with: `<prefix>.list`, `<prefix>.all` and `<prefix>.<country code>`.
    let identifierPrefix: String
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""

    private let countries = CountryCatalog.all()

    init(selection: Binding<String?>, identifierPrefix: String = "map.country") {
        _selection = selection
        self.identifierPrefix = identifierPrefix
    }

    var body: some View {
        NavigationStack {
            List {
                Button {
                    selection = nil
                    dismiss()
                } label: {
                    HStack {
                        Label("All countries", systemImage: "globe")
                        Spacer()
                        if selection == nil {
                            Image(systemName: "checkmark").foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("\(identifierPrefix).all")

                ForEach(filteredCountries) { country in
                    Button {
                        selection = country.code
                        dismiss()
                    } label: {
                        HStack {
                            Text(country.flagEmoji)
                            Text(country.name)
                                .foregroundStyle(.primary)
                            Spacer()
                            if country.code == selection {
                                Image(systemName: "checkmark").foregroundStyle(.tint)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("\(identifierPrefix).\(country.code)")
                }
            }
            .searchable(text: $query, prompt: "Search country")
            .navigationTitle("Show posts from")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .accessibilityIdentifier("\(identifierPrefix).list")
        }
    }

    private var filteredCountries: [Country] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return countries }
        return countries.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.code.caseInsensitiveCompare(trimmed) == .orderedSame
        }
    }
}
