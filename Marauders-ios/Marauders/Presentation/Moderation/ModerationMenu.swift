//
//  ModerationMenu.swift
//  Marauders
//

import SwiftUI

/// The control that offers to report something and, when it has an owner account, to block that account. A signed-in
/// viewer gets a menu; a guest gets a plain button that sends them to sign in, as like and follow do, so a guest can
/// never send anything. The caller draws `label`, so the rail, a comment row, a toolbar and the player can share it.
struct ModerationMenu<Label: View>: View {
    /// The report item's title: "Report this clip", "Report this comment" or "Report @handle".
    let reportTitle: LocalizedStringKey
    /// The account the Block item names; nil when the target has no owner account, and the menu offers Report only.
    let blockHandle: String?
    let isSignedIn: Bool
    /// What a guest's tap does, in place of opening the menu.
    let onRequireSignIn: () -> Void
    let onReport: () -> Void
    let onBlock: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        if isSignedIn {
            Menu {
                Button(action: onReport) {
                    SwiftUI.Label(reportTitle, systemImage: "flag")
                }
                .accessibilityIdentifier("moderation.report")
                if let blockHandle {
                    Button(role: .destructive, action: onBlock) {
                        SwiftUI.Label("Block \(blockHandle)", systemImage: "hand.raised")
                    }
                    .accessibilityIdentifier("moderation.block")
                }
            } label: {
                label()
            }
        } else {
            Button(action: onRequireSignIn, label: label)
        }
    }
}
