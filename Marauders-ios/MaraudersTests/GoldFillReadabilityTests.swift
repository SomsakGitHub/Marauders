//
//  GoldFillReadabilityTests.swift
//  Marauders
//

import SwiftUI
import Testing

@testable import Marauders

/// Everything else that is drawn on a gold fill, besides the buttons: the viewer's own chat bubble and the count on a
/// cluster of clips on the map. The accent used to be a blue that carried white text; on gold white is 2.1:1.
@MainActor
struct GoldFillReadabilityTests {
    @Test func aViewersChatBubbleIsGoldWithATextThatCanBeRead() throws {
        try RenderedPixels(ChatBubble(text: "See you at the market at six", fromViewer: true))
            .expectGoldFillWithReadableContent()
    }

    @Test func aClusterOnTheMapIsGoldWithACountThatCanBeRead() throws {
        try RenderedPixels(MapClusterCountBadge(count: 12)).expectGoldFillWithReadableContent()
    }
}
