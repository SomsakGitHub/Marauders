//
//  FriendPinView.swift
//  Marauders
//

import SwiftUI

/// A mutual follower on the map: their avatar in a ring, with their handle and how long ago their iPhone reported.
/// The ring is green while that is recent (`FriendPinFreshness.live`) and grey after, and the line under the handle
/// then starts with "Last seen", so a pin never passes the last place they were seen off as where they are.
struct FriendPinView: View {
    let friend: FriendLocation
    var onTap: () -> Void

    var body: some View {
        // Worked out again every minute: a friend who stops reporting turns from live to last seen, and the age
        // moves on, with nothing new from the Worker.
        TimelineView(.everyMinute) { context in
            pin(freshness: FriendPinFreshness.of(updatedAt: friend.updatedAt, now: context.date))
        }
    }

    private func pin(freshness: FriendPinFreshness) -> some View {
        Button(action: onTap) {
            VStack(spacing: 4) {
                AvatarView(url: friend.avatarURL, handle: friend.handle, size: 40)
                    .padding(3)
                    .background(Circle().fill(freshness == .live ? Color.green : Color.gray))
                    .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                VStack(spacing: 0) {
                    Text(friend.handle)
                        .font(.caption.weight(.semibold))
                    if let updatedAt = friend.updatedAt {
                        age(updatedAt, freshness)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .floatingBacking(in: Capsule())
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(freshness))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("map.friend")
    }

    /// How long ago their iPhone reported. A live pin says just that; the other says "Last seen" first, because the
    /// colour of the ring is not the only thing that tells them apart (VoiceOver reads no colour).
    private func age(_ updatedAt: Date, _ freshness: FriendPinFreshness) -> Text {
        switch freshness {
        case .live: Text(updatedAt, format: .relative(presentation: .named))
        case .lastSeen: Text("Last seen \(updatedAt, format: .relative(presentation: .named))")
        }
    }

    private func accessibilityText(_ freshness: FriendPinFreshness) -> Text {
        guard let updatedAt = friend.updatedAt else { return Text(friend.handle) }
        return Text(friend.handle) + Text(verbatim: ", ") + age(updatedAt, freshness)
    }
}
