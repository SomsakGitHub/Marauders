//
//  ProfileSex+Title.swift
//  Marauders
//

import SwiftUI

extension ProfileSex {
    /// The name of each choice in the viewer's language, written once for every place that shows one: the menu on the
    /// own profile, the line on a public profile and the filters of the Map and of the Feed.
    var title: LocalizedStringKey {
        switch self {
        case .male: LocalizedStringKey("Male")
        case .female: LocalizedStringKey("Female")
        case .other: LocalizedStringKey("Other")
        }
    }

    /// The name of a choice of a sex filter in the viewer's language, for its menu and for VoiceOver: All for nil. The
    /// filter of the Map and that of the Feed both say it so.
    static func filterTitle(_ sex: ProfileSex?) -> LocalizedStringKey {
        sex?.title ?? LocalizedStringKey("All")
    }
}
