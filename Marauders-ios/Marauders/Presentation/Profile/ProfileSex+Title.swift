//
//  ProfileSex+Title.swift
//  Marauders
//

import SwiftUI

extension ProfileSex {
    /// The name of each choice in the viewer's language, written once for every place that shows one: the menu on the
    /// own profile, the line on a public profile and the filter on the Map.
    var title: LocalizedStringKey {
        switch self {
        case .male: LocalizedStringKey("Male")
        case .female: LocalizedStringKey("Female")
        case .other: LocalizedStringKey("Other")
        }
    }
}
