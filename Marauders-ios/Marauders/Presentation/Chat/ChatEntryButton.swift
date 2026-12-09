//
//  ChatEntryButton.swift
//  Marauders
//

import SwiftUI

/// The envelope at the leading side of the Profile screen's navigation bar, with a dot while a conversation is unread.
/// It pushes the inbox on the Profile tab's stack.
struct ChatEntryButton: View {
    @Environment(\.chatUnreadViewModel) private var unread

    var body: some View {
        let count = unread?.count ?? 0
        NavigationLink(value: ProfileRoute.chatInbox) {
            Image(systemName: "envelope")
                .overlay(alignment: .topTrailing) {
                    if count > 0 {
                        Circle()
                            .fill(Color.brandGold)
                            .frame(width: 9, height: 9)
                            .offset(x: 4, y: -3)
                    }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Messages")
        .accessibilityValue(Text(count, format: .number))
        .accessibilityIdentifier("chat.inboxButton")
    }
}
