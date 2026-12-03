//
//  ChatVoiceCache+Testing.swift
//  MaraudersTests
//

import Foundation

@testable import Marauders

extension ChatVoiceCache {
    /// A cache over a folder that is never made, for a test that sends no voice message: nothing it does can reach the
    /// folder the app keeps its voice messages in.
    @MainActor
    static func unused() -> ChatVoiceCache {
        ChatVoiceCache(
            directory: FileManager.default.temporaryDirectory.appending(
                path: "ChatVoiceCache-unused-\(UUID().uuidString)", directoryHint: .isDirectory))
    }
}
