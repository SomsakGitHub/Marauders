//
//  PushDeviceRulesTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The small rules behind the follow notification: how a device token is written for the Worker, which of Apple's two
/// push services a build talks to, and which handle a tapped notification may open (Review Focus 4).
@MainActor
struct PushDeviceRulesTests {
    // MARK: - The device token

    @Test func hexIsLowercaseAtAnyLength() {
        #expect(PushDeviceToken.hex(from: Data([0xAB, 0x01, 0xFF])) == "ab01ff")

        let thirtyTwo = PushDeviceToken.hex(from: Data((0..<32).map { UInt8(truncatingIfNeeded: $0 &* 13 &+ 0xA0) }))
        #expect(thirtyTwo.count == 64)
        let hundred = PushDeviceToken.hex(from: Data((0..<100).map { UInt8(truncatingIfNeeded: $0 &* 7 &+ 0xCE) }))
        #expect(hundred.count == 200)
        for hex in [thirtyTwo, hundred] {
            #expect(hex == hex.lowercased())
            #expect(hex.allSatisfy { "0123456789abcdef".contains($0) })
        }
        #expect(PushDeviceToken.hex(from: Data()) == "")
    }

    /// Every byte value comes out as its own two digits, a small one with its leading zero.
    @Test func everyByteIsTwoDigitsThatReadBackAsThatByte() {
        let everyByte = Data((0...255).map { UInt8($0) })

        let hex = PushDeviceToken.hex(from: everyByte)

        #expect(hex.count == 512)
        let digits = Array(hex)
        let readBack = stride(from: 0, to: digits.count, by: 2).map { UInt8(String(digits[$0...($0 + 1)]), radix: 16) }
        #expect(readBack == everyByte.map { Optional($0) })
    }

    // MARK: - Which of Apple's push services

    @Test func aSimulatorOrAProvisionedBuildUsesTheSandboxAndOnlyAStoreBuildUsesProduction() {
        #expect(PushEnvironment.forBuild(isSimulator: false, hasEmbeddedProvisioningProfile: false) == .production)
        #expect(PushEnvironment.forBuild(isSimulator: true, hasEmbeddedProvisioningProfile: false) == .sandbox)
        #expect(PushEnvironment.forBuild(isSimulator: false, hasEmbeddedProvisioningProfile: true) == .sandbox)
        #expect(PushEnvironment.forBuild(isSimulator: true, hasEmbeddedProvisioningProfile: true) == .sandbox)
    }

    // MARK: - Off the main actor

    /// The system hands a token's bytes and a tapped notification's payload to the app from outside the main actor, so
    /// the rules are `nonisolated`: this stops compiling if one of them is not.
    @Test func theRulesCanBeUsedOffTheMainActor() async {
        let (handle, hex, environment, sameRegistration, allowed) = await Task.detached {
            let first = PushRegistration(token: "a", accountKey: "b")
            let second = PushRegistration(token: "a", accountKey: "b")
            return (
                PushTapPayload.handle(from: ["handle": "@Alice"]),
                PushDeviceToken.hex(from: Data([0xAB, 0x01])),
                PushEnvironment.forBuild(isSimulator: true, hasEmbeddedProvisioningProfile: false),
                first == second,
                PushPermission.allowed == .allowed
            )
        }.value

        #expect(handle == "@alice")
        #expect(hex == "ab01")
        #expect(environment == .sandbox)
        #expect(sameRegistration)
        #expect(allowed)
    }

    // MARK: - The handle a tap may open (Review Focus 4)

    private static func tap(_ handle: Any) -> String? {
        PushTapPayload.handle(from: ["handle": handle])
    }

    private static func name(ofLength length: Int) -> String {
        "@" + String(repeating: "a", count: length)
    }

    @Test func aHandleIsReadInTheFormTheWorkerStoresIt() {
        let sentAndRead: [(sent: String, read: String)] = [
            ("@alice", "@alice"),
            ("alice", "@alice"),
            (" @Alice ", "@alice"),
            ("\t@ALICE\t", "@alice"),
            ("@a.b_c9", "@a.b_c9"),
            ("@a", "@a"),
            ("@_", "@_"),
            ("@0", "@0"),
            ("@z", "@z"),
            ("@zebra.z9", "@zebra.z9"),
        ]
        for (sent, read) in sentAndRead {
            #expect(Self.tap(sent) == read, "\(sent.debugDescription)")
        }
    }

    @Test func sixtyThreeCharactersAreAHandleAndSixtyFourAreNot() {
        #expect(Self.tap(Self.name(ofLength: 63)) == Self.name(ofLength: 63))
        #expect(Self.tap(String(repeating: "a", count: 63)) == Self.name(ofLength: 63), "the @ is added")
        #expect(Self.tap(Self.name(ofLength: 63).uppercased()) == Self.name(ofLength: 63), "and so is the lowercase")
        #expect(Self.tap(Self.name(ofLength: 64)) == nil)
        #expect(Self.tap(String(repeating: "a", count: 64)) == nil)
        #expect(Self.tap(Self.name(ofLength: 200)) == nil)
        #expect(Self.tap(Self.name(ofLength: 5_000)) == nil)
    }

    /// None of these is a handle, so none may open a profile. The line breaks are why the check is made one character at
    /// a time: `UserHandle` trims blanks but not line breaks, and a regular expression's `$` also matches before a final
    /// newline.
    @Test func aValueThatIsNotAHandleOpensNothing() {
        let rejected: [(why: String, sent: String)] = [
            ("a dash is not in the alphabet", "@a.b-c"),
            ("a newline at the end", "@alice\n"),
            ("a line break at the end", "@alice\r\n"),
            ("a newline at the start", "\n@alice"),
            ("a newline inside", "@ali\nce"),
            ("a newline after blanks", "  @alice\n  "),
            ("nothing at all", ""),
            ("blanks only", "   "),
            ("an @ and no name", "@"),
            ("a scheme", "javascript:alert(1)"),
            ("a space inside", "@ali ce"),
            ("a second @ at the start", "@@alice"),
            ("an @ inside", "@ali@ce"),
            ("a full-width letter", "@\u{FF41}lice"),
            ("a full-width capital, which lowercases to a full-width letter", "@\u{FF21}LICE"),
            ("a full-width @", "\u{FF20}alice"),
            ("an accented letter", "@alic\u{E9}"),
            ("a letter and a combining accent", "@alice\u{301}"),
            ("an emoji", "@alice😀"),
            ("an emoji alone", "😀"),
            ("a NUL inside", "@ali\u{0}ce"),
            ("a NUL at the end", "@alice\u{0}"),
            ("a NUL at the start", "\u{0}@alice"),
            ("a zero-width space inside", "@ali\u{200B}ce"),
            ("a left-to-right mark at the end", "@alice\u{200E}"),
            ("a line separator at the end", "@alice\u{2028}"),
            ("a next-line character at the end", "@alice\u{85}"),
            ("a slash", "@alice/profile"),
            ("a query", "@alice?x=1"),
            ("a percent escape", "@alice%0A"),
            ("the character just below a", "@a`"),
            ("the character just above z", "@a{"),
            ("the character just above 9", "@a:"),
        ]
        for (why, sent) in rejected {
            #expect(Self.tap(sent) == nil, "\(why): \(sent.debugDescription)")
        }
    }

    @Test func aHandleThatIsNotAStringOpensNothing() {
        let notStrings: [(why: String, value: Any)] = [
            ("an integer", 42),
            ("a number", NSNumber(value: 1.5)),
            ("a list", ["@alice"]),
            ("a dictionary", ["handle": "@alice"]),
            ("a null", NSNull()),
            ("bytes", Data("@alice".utf8)),
            ("a boolean", true),
        ]
        for (why, value) in notStrings {
            #expect(Self.tap(value) == nil, "\(why)")
        }
        #expect(PushTapPayload.handle(from: [:]) == nil, "no key at all")
        #expect(PushTapPayload.handle(from: ["aps": ["alert": "@alice"]]) == nil, "an alert is not a handle")
        #expect(PushTapPayload.handle(from: ["Handle": "@alice"]) == nil, "the key is exactly `handle`")
    }

    /// The notification as the Worker sends it, read the way iOS hands it to the app: parsed from its JSON.
    @Test func theNotificationTheWorkerSendsIsRead() throws {
        let json = #"""
            {"aps":{"alert":{"loc-key":"push.follow.body","loc-args":["@alice"]},"sound":"default",
            "thread-id":"follows"},"handle":"@alice"}
            """#
        let userInfo = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [AnyHashable: Any])

        #expect(PushTapPayload.handle(from: userInfo) == "@alice")
    }
}
