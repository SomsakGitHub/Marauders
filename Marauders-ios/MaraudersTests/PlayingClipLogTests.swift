import Foundation
import Testing

@testable import Marauders

/// The id of the clip in play must reach the app log the way the other player lines do, so Xcode's console shows it on a
/// phone too. A Run of the Production scheme is a Release build there, and a `print` behind `#if DEBUG` is not in it.
///
/// The line is read from a store the test owns, which no other suite writes to: the app's shared log keeps only its
/// newest 250 entries, and in a whole-target run the other suites can push the line out before a poll sees it.
@MainActor
struct PlayingClipLogTests {
    private let id = UUID(uuidString: "ADE8FD76-702A-4508-8C7B-3D840093D57C")!

    @Test(arguments: ["feed", "player"])
    func theLineNamesTheSurfaceAndTheIdInLowercase(surface: String) {
        #expect(
            AppLog.playingMessage(clip: id, in: surface)
                == "[\(surface).playing] clip=ade8fd76-702a-4508-8c7b-3d840093d57c")
    }

    @Test(arguments: ["feed", "player"])
    func theIdOfTheClipInPlayReachesTheLogAsADebugLineOfThePlayer(surface: String) async throws {
        let store = AppLogStore()

        AppLog.logPlaying(clip: id, in: surface, store: store)

        // `AppLog` writes from a task of its own, so the entry shows up a moment after the call; the store holds nothing
        // else, so the first entry is the line.
        for _ in 0..<5_000 where store.entries.isEmpty {
            await Task.yield()
        }
        let entry = try #require(store.entries.first)
        #expect(store.entries.count == 1)
        #expect(entry.message == "[\(surface).playing] clip=ade8fd76-702a-4508-8c7b-3d840093d57c")
        #expect(entry.level == .debug)
        #expect(entry.category == "player")
    }
}
