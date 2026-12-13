//
//  MapOverviewRegion.swift
//  Marauders
//

import CoreLocation
import MapKit

/// The region that shows the viewer and their friends together, so a friend who shares their location is not off the edge
/// of the map the viewer opens on. It is never smaller than the near-me region, so a friend next door does not zoom the map
/// in on the two of them. Friends across the antimeridian are not handled: past what MapKit takes the region stops growing.
enum MapOverviewRegion {
    /// How much larger than the points' bounding box the region is: the pins, their handles and the buttons at the top and
    /// the tab bar at the bottom need room, so no pin sits on an edge.
    private static let padding = 1.6
    /// The most MapKit takes for a span is half the world (180 degrees of latitude, 360 of longitude); a little under it.
    private static let maxLatitudeDelta: CLLocationDegrees = 170
    private static let maxLongitudeDelta: CLLocationDegrees = 340

    /// Nil when there is no friend to show (a point that is not on Earth does not count): the near-me region stands.
    static func region(viewer: CLLocationCoordinate2D, friends: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let shown = friends.filter(CLLocationCoordinate2DIsValid)
        guard !shown.isEmpty, CLLocationCoordinate2DIsValid(viewer) else { return nil }

        let points = [viewer] + shown
        let latitudes = points.map(\.latitude)
        let longitudes = points.map(\.longitude)
        let minLatitude = latitudes.min() ?? viewer.latitude
        let maxLatitude = latitudes.max() ?? viewer.latitude
        let minLongitude = longitudes.min() ?? viewer.longitude
        let maxLongitude = longitudes.max() ?? viewer.longitude

        let center = CLLocationCoordinate2D(
            latitude: (minLatitude + maxLatitude) / 2,
            longitude: (minLongitude + maxLongitude) / 2
        )
        let nearMe = MapClipProximity.region(centeredOn: center).span
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(
                latitudeDelta: min(max((maxLatitude - minLatitude) * padding, nearMe.latitudeDelta), maxLatitudeDelta),
                longitudeDelta: min(max((maxLongitude - minLongitude) * padding, nearMe.longitudeDelta), maxLongitudeDelta)
            )
        )
    }
}
