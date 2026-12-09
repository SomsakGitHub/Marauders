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
}
