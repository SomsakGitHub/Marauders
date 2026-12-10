//
//  PresentationSourceRulesTests.swift
//  Marauders
//

import Foundation
import Testing

/// Rules about how the screens' source is written, which no render can see.
struct PresentationSourceRulesTests {
    /// Every Swift file of the Presentation layer, found from this test file's own place in the repository.
    private func presentationFiles() throws -> [URL] {
        let presentation = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Marauders/Presentation")
        let enumerator = try #require(
            FileManager.default.enumerator(at: presentation, includingPropertiesForKeys: nil),
            "no Presentation folder at \(presentation.path)")
        let files = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        try #require(!files.isEmpty, "no Swift files under \(presentation.path)")
        return files
    }

    /// The text of `ContentView.swift`, where the tab bar and the app-wide button settings are.
    private func contentViewSource() throws -> String {
        let contentView = try #require(
            try presentationFiles().first { $0.lastPathComponent == "ContentView.swift" }, "no ContentView.swift")
        return try String(contentsOf: contentView, encoding: .utf8)
    }

    /// The system's prominent button draws a white label whatever its tint is, and white on the brand gold is 2.1:1.
    /// A button with the gold tint is `.gold` (`GoldButtonStyle`); the system style stays only where the line after
    /// it names a tint of its own: red for a destructive button, a translucent white on a video.
    @Test func noButtonUsesTheSystemProminentStyleWithTheGoldTint() throws {
        var offenders: [String] = []
        for file in try presentationFiles() {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where line.contains(".buttonStyle(.borderedProminent)") {
                let nextLines = lines.dropFirst(index + 1).prefix(1)
                let namesItsOwnTint = nextLines.contains { $0.contains(".tint(.red)") || $0.contains(".tint(.white") }
                if !namesItsOwnTint { offenders.append("\(file.lastPathComponent):\(index + 1)") }
            }
        }
        #expect(
            offenders.isEmpty,
            "these buttons draw a white label on the gold accent, use .buttonStyle(.gold): \(offenders.sorted())")
    }

    /// A switch turns system green when it is on, whatever the accent colour is: only a tint of its own makes it gold.
    /// Every file that draws a switch carries at least as many gold tints as it has switches.
    @Test func everySwitchIsTintedWithTheBrandGold() throws {
        var offenders: [String] = []
        for file in try presentationFiles() {
            let text = try String(contentsOf: file, encoding: .utf8)
            let switches = text.components(separatedBy: "Toggle(").count - 1
            let tints = text.components(separatedBy: ".tint(Color.brandGold)").count - 1
            if switches > tints {
                offenders.append("\(file.lastPathComponent): \(switches) switch(es), \(tints) gold tint(s)")
            }
        }
        #expect(
            offenders.isEmpty,
            "a switch is green when on unless it has .tint(Color.brandGold): \(offenders.sorted())")
    }

    /// The gold buttons are rounded rectangles of `GoldButtonStyle.cornerRadius`, as Instagram's are. The system's own
    /// bordered and prominent buttons (Message, Unblock, Download, the voice card's Record again) are capsules unless
    /// they say otherwise. A rounding set once for the whole app does not reach a sheet or a pushed screen (seen on the
    /// iOS 27.2 simulator: a public profile's Message button stayed a capsule with it set after the last sheet), so
    /// each of these buttons says it itself, `.roundedButtonShape()`, within three lines of its style.
    @Test func everySystemBorderedButtonHasTheCornersOfTheGoldOnes() throws {
        var offenders: [String] = []
        for file in try presentationFiles() {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated()
            where line.contains(".buttonStyle(.bordered)") || line.contains(".buttonStyle(.borderedProminent)") {
                let nextLines = lines.dropFirst(index + 1).prefix(3)
                if !nextLines.contains(where: { $0.contains(".roundedButtonShape()") }) {
                    offenders.append("\(file.lastPathComponent):\(index + 1)")
                }
            }
        }
        #expect(
            offenders.isEmpty,
            "these buttons are capsules, add .roundedButtonShape() after their style: \(offenders.sorted())")
    }

    /// A tab bar draws the filled variant of a symbol by itself, whatever its name says, so a tab that is not open would
    /// show a filled icon and the outline `MainTab.systemImage` names for it would never be seen. Asking for symbols as
    /// named on the `TabView` is ignored (seen on the iOS 27.2 simulator: Map and Upload stayed filled); asked on the
    /// label inside the tab item it works. So every tab item's label carries `.symbolsAsNamed()` (`MainTabSymbolTests`
    /// holds the names).
    @Test func everyTabItemDrawsItsSymbolAsNamed() throws {
        let text = try contentViewSource()
        let tabItems = text.components(separatedBy: ".tabItem {").count - 1
        let asNamed = text.components(separatedBy: ".symbolsAsNamed()").count - 1
        #expect(tabItems > 0, "ContentView has no tab items")
        #expect(
            asNamed == tabItems,
            "\(tabItems) tab item(s) but \(asNamed) label(s) with .symbolsAsNamed(): the others show a filled icon")
    }

    /// Everything that floats over a screen is Liquid Glass, drawn in one place: `floatingBacking` and `floatingChrome`
    /// in `FloatingChrome.swift` (docs/adr/018-liquid-glass.md). One of the system's blur materials behind a pill or a
    /// button is the old look, a flat grey beside the glass tab bar and glass sheets the system draws on iOS 26 and
    /// later. A bar docked to the edge of a screen is `.bar`, which is not one of these.
    @Test func nothingDrawsTheOldBlurMaterials() throws {
        let materials = [
            ".ultraThinMaterial", ".thinMaterial", ".regularMaterial", ".thickMaterial", ".ultraThickMaterial",
        ]
        var offenders: [String] = []
        for file in try presentationFiles() {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where materials.contains(where: { line.contains($0) }) {
                offenders.append("\(file.lastPathComponent):\(index + 1)")
            }
        }
        #expect(
            offenders.isEmpty,
            "these draw a blur material, a floating thing uses floatingBacking or floatingChrome and a docked bar .bar: \(offenders.sorted())"
        )
    }

    /// A count on the feed's rail rolls its digits when it changes, a like going from 0 to 1, and does not swap them.
    /// Each line that writes a compact count has `.contentTransition(.numericText(` within the three lines after it.
    @Test func everyCountOnTheRailRollsItsDigits() throws {
        let rail = try #require(
            try presentationFiles().first { $0.lastPathComponent == "FeedClipActionRail.swift" },
            "no FeedClipActionRail.swift")
        let lines = try String(contentsOf: rail, encoding: .utf8).components(separatedBy: "\n")
        let counts = lines.indices.filter { lines[$0].contains(".notation(.compactName)") }
        #expect(!counts.isEmpty, "the rail shows no count any more, so this rule has nothing left to hold")
        let offenders = counts.filter { index in
            !lines.dropFirst(index + 1).prefix(3).contains { $0.contains(".contentTransition(.numericText(") }
        }
        #expect(
            offenders.isEmpty,
            "these counts swap their digits, add .contentTransition(.numericText(value:)): lines \(offenders.map { $0 + 1 })"
        )
    }

    /// The like is a lightning bolt, not a heart (docs/adr/019-like-bolt.md). The rail's button, the icon its Large
    /// Content Viewer shows and the double tap's burst each name a bolt symbol and none names a heart one; no render
    /// sees the last two.
    @Test func theLikeIsABoltInEveryPlaceThatDrawsIt() throws {
        let drawn = [
            "FeedClipActionRail.swift": ["\"bolt.fill\""],
            "FeedHeartBurstLayer.swift": ["\"bolt.fill\""],
            "FeedLikeHeart.swift": ["\"bolt\"", "\"bolt.fill\""],
        ]
        let files = try presentationFiles()
        for (name, symbols) in drawn.sorted(by: { $0.key < $1.key }) {
            let file = try #require(files.first { $0.lastPathComponent == name }, "no \(name)")
            let text = try String(contentsOf: file, encoding: .utf8)
            for symbol in symbols { #expect(text.contains(symbol), "\(name) does not name \(symbol)") }
            #expect(!text.contains("\"heart"), "\(name) still names a heart symbol")
        }
    }
}
