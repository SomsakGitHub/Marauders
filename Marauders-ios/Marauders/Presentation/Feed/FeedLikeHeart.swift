//
//  FeedLikeHeart.swift
//  Marauders
//

import SwiftUI

/// The like on the feed's rail, a lightning bolt drawn the way Instagram draws its heart: an outline in white until the
/// viewer likes the clip, then a filled one in the brand gold. The state is in the shape and not only in the colour
/// (`FeedLikeHeartTests`); the like button also says "Like" or "Unlike" to VoiceOver. The type keeps the name it had
/// when the icon was a heart (docs/adr/019-like-bolt.md).
struct FeedLikeHeart: View {
    let liked: Bool

    var body: some View {
        Image(systemName: liked ? "bolt.fill" : "bolt")
            .font(.title)
            .foregroundStyle(liked ? Color.brandGold : Color.white)
    }
}

#Preview {
    HStack(spacing: 24) {
        FeedLikeHeart(liked: false)
        FeedLikeHeart(liked: true)
    }
    .padding()
    .background(Color.black)
}
