//
//  MainTabSymbolTests.swift
//  Marauders
//

import Testing
import UIKit

@testable import Marauders

/// The tab bar draws an outline for every tab but the open one, which is filled, as Instagram's does
/// (docs/adr/017-luxury-with-instagram.md).
@MainActor
struct MainTabSymbolTests {
    private static let tabs: [MainTab] = [.feed, .map, .profile, .upload, .settings, .log]

    @Test func aTabThatIsNotOpenIsAnOutline() {
        for tab in Self.tabs {
            let symbol = tab.systemImage(isSelected: false)
            #expect(!symbol.hasSuffix(".fill"), "\(tab) is not open and still draws \(symbol)")
        }
    }

    @Test func theOpenTabIsTheFilledTwinOfItsOutline() {
        for tab in Self.tabs {
            let outline = tab.systemImage(isSelected: false)
            let open = tab.systemImage(isSelected: true)
            #expect(open == outline + ".fill", "\(tab) open draws \(open), not the fill of \(outline)")
        }
    }

    /// A name with a typo draws nothing, and a tab with no icon is easy to miss.
    @Test func bothSymbolsOfEveryTabExist() {
        for tab in Self.tabs {
            for isSelected in [false, true] {
                let name = tab.systemImage(isSelected: isSelected)
                #expect(UIImage(systemName: name) != nil, "no SF Symbol is called \(name)")
            }
        }
    }
}
