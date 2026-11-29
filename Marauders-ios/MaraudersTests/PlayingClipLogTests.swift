import Foundation
import Testing

@testable import Marauders

/// The id of the clip in play must reach the app log the way the other player lines do, so Xcode's console shows it on a
/// phone too. A Run of the Production scheme is a Release build there, and a `print` behind `#if DEBUG` is not in it.
@Suite(.serialized)
@MainActor
struct PlayingClipLogTests {
    /// `AppLog` writes from a task of its own, so an entry shows up a moment after the call that logged it.
    private static func entry(_ message: String) async -> AppLogEntry? {
        for _ in 0..<200 {
            if let found = AppLogStore.shared.entries.last(where: { $0.message == message }) { return found }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return nil
    }

    @Test(arguments: ["feed", "player"])
    func theIdOfTheClipInPlayReachesTheAppLogAsADebugLineInLowercase(surface: String) async throws {
        let id = try #require(UUID(uuidString: "ADE8FD76-702A-4508-8C7B-3D840093D57C"))

        AppLog.logPlaying(clip: id, in: surface)

        let found = await Self.entry("[\(surface).playing] clip=ade8fd76-702a-4508-8c7b-3d840093d57c")
        #expect(found?.level == .debug)
        #expect(found?.category == "player")
    }
}
