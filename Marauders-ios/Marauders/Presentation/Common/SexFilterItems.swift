//
//  SexFilterItems.swift
//  Marauders
//

import SwiftUI

/// The choices of a sex filter, for the menu of a button: All, then Male, Female and Other, each a button with a tick on
/// the current one. The Map and the Feed each draw their own round button around them, so the choices, their titles and
/// their identifiers are the same in both: `<identifierPrefix>.all`, `.male`, `.female` and `.other`.
struct SexFilterItems: View {
    /// The sex the filter is on; nil is All.
    let selection: ProfileSex?
    let identifierPrefix: String
    /// Called with the choice that was tapped, nil for All, also when it is the current one.
    let onSelect: (ProfileSex?) -> Void

    var body: some View {
        item(nil)
        ForEach(ProfileSex.allCases, id: \.self) { sex in
            item(sex)
        }
    }

    /// One choice, with a tick when it is the current one.
    private func item(_ sex: ProfileSex?) -> some View {
        Button {
            onSelect(sex)
        } label: {
            if selection == sex {
                Label(ProfileSex.filterTitle(sex), systemImage: "checkmark")
            } else {
                Text(ProfileSex.filterTitle(sex))
            }
        }
        .accessibilityIdentifier("\(identifierPrefix).\(sex?.rawValue ?? "all")")
    }
}
