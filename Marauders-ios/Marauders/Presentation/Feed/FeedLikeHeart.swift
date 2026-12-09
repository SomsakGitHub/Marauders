//
//  FeedLikeHeart.swift
//  Marauders
//

import SwiftUI

/// The heart on the feed's rail, drawn the way Instagram's is: an outline in white until the viewer likes the clip, then a
/// filled gold one. The state is in the shape and not only in the colour (`FeedLikeHeartTests`); the like button also
/// says "Like" or "Unlike" to VoiceOver.
struct FeedLikeHeart: View {
    let liked: Bool

    var body: some View {
        Image(systemName: liked ? "heart.fill" : "heart")
            .font(.title2)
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
