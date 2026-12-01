//
//  ChatReadingLanguageStoreTests.swift
//  MaraudersTests
//

import Foundation
import Observation
import Testing

@testable import Marauders

@MainActor
struct ChatReadingLanguageStoreTests {
    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "tests.\(UUID().uuidString)")!
    }

    /// The listening language of an iPhone with these languages. The app keeps it in the same defaults as the chat's,
    /// so a test that wants to see one store write the other's key passes the same `defaults` to both.
    private func listening(
        preferred: [String], region: String? = "US", defaults: UserDefaults? = nil
    ) -> ListeningLanguageStore {
        ListeningLanguageStore(
            defaults: defaults ?? freshDefaults(), preferredLanguages: { preferred }, region: { region },
            memo: DetectedLanguageMemo(defaults: freshDefaults()))
    }

    // MARK: - The default

    @Test func theDefaultIsTheListeningLanguage() {
        // The owner's iPhone: English first, Thai second, region Thailand, so it listens in Thai.
        let thaiViewer = listening(preferred: ["en-TH", "th-TH"], region: "TH")
        let thaiReading = ChatReadingLanguageStore(defaults: freshDefaults(), listening: thaiViewer)
        #expect(thaiReading.explicit == nil)
        #expect(thaiViewer.effective == .thai)
        #expect(thaiReading.language == thaiViewer.effective)

        let englishViewer = listening(preferred: ["en-US"])
        #expect(ChatReadingLanguageStore(defaults: freshDefaults(), listening: englishViewer).language == .english)
    }

    @Test func aViewerWhoNeverChoseFollowsTheListeningLanguageAsItChanges() {
        let viewer = listening(preferred: ["en-US"])
        let reading = ChatReadingLanguageStore(defaults: freshDefaults(), listening: viewer)
        #expect(reading.language == .english)

        viewer.choose(.spanish)
        #expect(reading.language == .spanish)

        viewer.choose(nil)
        #expect(reading.language == .english)
        #expect(reading.explicit == nil)
    }

    @Test func aChoiceWinsOverTheListeningLanguageAndStaysWhenItChanges() {
        let viewer = listening(preferred: ["en-US"])
        let reading = ChatReadingLanguageStore(defaults: freshDefaults(), listening: viewer)

        reading.choose(.thai)
        #expect(reading.explicit == .thai)
        #expect(reading.language == .thai)

        viewer.choose(.spanish)
        #expect(reading.language == .thai)
    }

    @Test func aViewerWhoseIPhoneHasNoSupportedLanguageReadsInNothingUntilTheyChoose() {
        let viewer = listening(preferred: ["bn-BD", "xx"])
        let reading = ChatReadingLanguageStore(defaults: freshDefaults(), listening: viewer)
        #expect(viewer.effective == nil)
        #expect(reading.language == nil)

        reading.choose(.thai)
        #expect(reading.language == .thai)

        reading.choose(nil)
        #expect(reading.language == nil)
    }

    // MARK: - The choice

    @Test func aChoiceIsKeptUnderItsOwnKeyAndSurvivesANewStore() {
        let defaults = freshDefaults()
        let viewer = listening(preferred: ["en-US"], defaults: defaults)
        let reading = ChatReadingLanguageStore(defaults: defaults, listening: viewer)

        reading.choose(.spanish)

        #expect(defaults.string(forKey: "chatReadingLanguage") == "es")
        let reopened = ChatReadingLanguageStore(defaults: defaults, listening: viewer)
        #expect(reopened.explicit == .spanish)
        #expect(reopened.language == .spanish)
    }

    @Test func choosingNeverWritesTheListeningLanguage() {
        let defaults = freshDefaults()
        let viewer = listening(preferred: ["en-US"], defaults: defaults)
        let reading = ChatReadingLanguageStore(defaults: defaults, listening: viewer)

        reading.choose(.spanish)

        // The viewer chose nothing for dubbing, so nothing is kept for it, here or in a store opened later.
        #expect(viewer.explicit == nil)
        #expect(defaults.object(forKey: "listeningLanguage") == nil)
        #expect(listening(preferred: ["en-US"], defaults: defaults).explicit == nil)

        // What the viewer did choose for dubbing stays theirs, whichever way the chat's choice moves.
        viewer.choose(.thai)
        reading.choose(.english)
        reading.choose(nil)
        #expect(viewer.explicit == .thai)
        #expect(defaults.string(forKey: "listeningLanguage") == "th")
        #expect(listening(preferred: ["en-US"], defaults: defaults).explicit == .thai)
    }

    @Test func theListeningLanguageNeverWritesTheChatChoice() {
        let defaults = freshDefaults()
        let viewer = listening(preferred: ["en-US"], defaults: defaults)
        let reading = ChatReadingLanguageStore(defaults: defaults, listening: viewer)

        viewer.choose(.thai)

        #expect(defaults.object(forKey: "chatReadingLanguage") == nil)
        #expect(reading.explicit == nil)
        #expect(ChatReadingLanguageStore(defaults: defaults, listening: viewer).explicit == nil)
    }

    @Test func choosingNothingReturnsToTheListeningLanguage() {
        let defaults = freshDefaults()
        let viewer = listening(preferred: ["en-US"], defaults: defaults)
        let reading = ChatReadingLanguageStore(defaults: defaults, listening: viewer)
        reading.choose(.spanish)

        reading.choose(nil)

        #expect(reading.explicit == nil)
        #expect(reading.language == viewer.effective)
        #expect(defaults.object(forKey: "chatReadingLanguage") == nil)
        #expect(ChatReadingLanguageStore(defaults: defaults, listening: viewer).explicit == nil)
    }

    @Test func aSavedValueThatIsNotALanguageIsNoChoice() {
        let defaults = freshDefaults()
        defaults.set("not-a-language", forKey: "chatReadingLanguage")

        let reading = ChatReadingLanguageStore(defaults: defaults, listening: listening(preferred: ["en-US"]))

        #expect(reading.explicit == nil)
        #expect(reading.language == .english)
    }

    @Test func theAppsStoreKeepsTheChoiceOnTheDefaultsItIsGiven() {
        let defaults = freshDefaults()
        let viewer = listening(preferred: ["en-US"])

        ChatReadingLanguageStore.forApp(defaults: defaults, listening: viewer).choose(.spanish)

        #expect(defaults.string(forKey: "chatReadingLanguage") == "es")
        #expect(ChatReadingLanguageStore.forApp(defaults: defaults, listening: viewer).explicit == .spanish)
    }

    // MARK: - The choices

    @Test func everyLanguageCanBeChosenWhateverTheViewerListensIn() {
        let reading = ChatReadingLanguageStore(defaults: freshDefaults(), listening: listening(preferred: ["th-TH"]))
        #expect(reading.choices.count == 22)
        #expect(reading.choices == ListeningLanguage.all)

        // A choice for dubbing narrows what dubbing offers to that one language, and chat is not dubbing.
        let narrowed = listening(preferred: ["en-US"])
        narrowed.choose(.thai)
        #expect(narrowed.possibleTargets == [.thai])
        #expect(ChatReadingLanguageStore(defaults: freshDefaults(), listening: narrowed).choices.count == 22)
    }

    // MARK: - Screens

    @Test func aScreenThatReadsTheLanguageIsUpdatedWhenItMoves() {
        let viewer = listening(preferred: ["en-US"])
        let reading = ChatReadingLanguageStore(defaults: freshDefaults(), listening: viewer)

        let followed = Flag()
        withObservationTracking {
            _ = reading.language
        } onChange: {
            followed.raise()
        }
        viewer.choose(.spanish)
        #expect(followed.isRaised, "a change in Settings reaches a screen that shows the default")

        let chosen = Flag()
        withObservationTracking {
            _ = reading.language
        } onChange: {
            chosen.raise()
        }
        reading.choose(.thai)
        #expect(chosen.isRaised, "a choice reaches the screen")
    }
}

/// Raised by a closure that may run anywhere, read by the test.
private final class Flag: @unchecked Sendable {
    private(set) var isRaised = false

    func raise() { isRaised = true }
}
