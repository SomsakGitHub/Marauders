//
//  ViewerPositionTests.swift
//  MaraudersTests
//

import Testing

@testable import Marauders

struct ViewerPositionTests {
    @Test func roundsToTwoDecimals() {
        let position = ViewerPosition(latitude: 13.756331, longitude: 100.501762)

        #expect(position.latitude == 13.76)
        #expect(position.longitude == 100.5)
        #expect(position.headerValue == "13.76,100.50")
    }

    @Test func keepsTheSignOfASouthernAndWesternPosition() {
        let position = ViewerPosition(latitude: -33.8688, longitude: -70.6483)

        #expect(position.headerValue == "-33.87,-70.65")
    }

    @Test func neverWritesNegativeZero() {
        let position = ViewerPosition(latitude: -0.004, longitude: -0.004)

        #expect(position.headerValue == "0.00,0.00")
        #expect(position.latitude.sign == .plus)
        #expect(position.longitude.sign == .plus)
    }

    @Test func keepsTheEdges() {
        let position = ViewerPosition(latitude: 90, longitude: 180)

        #expect(position.headerValue == "90.00,180.00")
    }

    /// The header is read by the Worker, not by a person: a comma as the decimal separator would make it unreadable.
    @Test func neverUsesTheDecimalSeparatorOfALanguage() {
        let position = ViewerPosition(latitude: 48.8566, longitude: 2.3522)

        #expect(position.headerValue == "48.86,2.35")
    }
}
