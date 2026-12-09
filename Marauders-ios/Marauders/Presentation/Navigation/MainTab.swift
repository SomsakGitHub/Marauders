//
//  MainTab.swift
//  Marauders
//

import Foundation

enum MainTab: Hashable, Sendable {
    case feed
    case map
    case profile
    case upload
    case settings
    case log
}

extension MainTab {
    /// The SF Symbol this tab draws in the tab bar: an outline until the tab is the open one, then its filled twin, as
    /// Instagram's tab bar draws its icons (`MainTabSymbolTests`).
    func systemImage(isSelected: Bool) -> String {
        let outline =
            switch self {
            case .feed: "play.rectangle"
            case .map: "map"
            case .profile: "person.crop.circle"
            case .upload: "plus.app"
            case .settings: "gearshape"
            case .log: "ladybug"
            }
        return isSelected ? outline + ".fill" : outline
    }
}
