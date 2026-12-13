//
//  ViewerPosition.swift
//  Marauders
//

import Foundation

/// Where the viewer was when the app opened, coarse enough (two decimals, about 1 km) to ask the Worker for the clips
/// people like most near them. It is sent with the feed request of one launch and kept nowhere: the Worker reads it to
/// answer that request and writes it nowhere, and the app does not log it.
nonisolated struct ViewerPosition: Equatable, Sendable {
    let latitude: Double
    let longitude: Double

    init(latitude: Double, longitude: Double) {
        self.latitude = Self.roundedToTwoDecimals(latitude)
        self.longitude = Self.roundedToTwoDecimals(longitude)
    }

    /// `13.76,100.50`: the `X-Viewer-Position` header of the Worker. A dot whatever the language of the iPhone.
    var headerValue: String {
        String(format: "%.2f,%.2f", latitude, longitude)
    }

    private static func roundedToTwoDecimals(_ value: Double) -> Double {
        let rounded = (value * 100).rounded() / 100
        // A tiny negative number rounds to -0, which would be written "-0.00".
        return rounded == 0 ? 0 : rounded
    }
}
