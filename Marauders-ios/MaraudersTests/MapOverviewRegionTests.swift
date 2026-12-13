//
//  MapOverviewRegionTests.swift
//  MaraudersTests
//

import CoreLocation
import MapKit
import Testing

@testable import Marauders

/// The region the Map tab opens on when friends share their location: the viewer and every friend in one view.
@MainActor
struct MapOverviewRegionTests {
    private let viewer = CLLocationCoordinate2D(latitude: 13.7563, longitude: 100.5018)

    /// How far a point may be from the middle of the region, as a share of its span, and still have room around it: the
    /// pins, their handles and the buttons at the top and bottom need the margin.
    private let roomAround = 0.35

    private func isWellInside(_ point: CLLocationCoordinate2D, _ region: MKCoordinateRegion) -> Bool {
        abs(point.latitude - region.center.latitude) <= region.span.latitudeDelta * roomAround
            && abs(point.longitude - region.center.longitude) <= region.span.longitudeDelta * roomAround
    }

    @Test func withNoFriendTheNearMeRegionStands() {
        #expect(MapOverviewRegion.region(viewer: viewer, friends: []) == nil)
    }

    /// About 50 km north-east: well outside the 5 km around the viewer that the map opens on without friends.
    @Test func aFriendFarAwayAndTheViewerBothFitWithRoomAround() throws {
        let friend = CLLocationCoordinate2D(latitude: 14.05, longitude: 100.85)

        let region = try #require(MapOverviewRegion.region(viewer: viewer, friends: [friend]))

        #expect(isWellInside(viewer, region))
        #expect(isWellInside(friend, region))
    }

    /// A friend a kilometre away is already inside the near-me view; the region must not zoom in on the two of them.
    @Test func aFriendCloseByKeepsTheNearMeSize() throws {
        let friend = CLLocationCoordinate2D(latitude: 13.7653, longitude: 100.5018)

        let region = try #require(MapOverviewRegion.region(viewer: viewer, friends: [friend]))
        let nearMe = MapClipProximity.region(centeredOn: region.center).span

        #expect(abs(region.span.latitudeDelta - nearMe.latitudeDelta) < 0.0001)
        #expect(abs(region.span.longitudeDelta - nearMe.longitudeDelta) < 0.0001)
        #expect(isWellInside(viewer, region))
        #expect(isWellInside(friend, region))
    }

    @Test func friendsOnEverySideAllFit() throws {
        let west = CLLocationCoordinate2D(latitude: 13.70, longitude: 100.20)
        let east = CLLocationCoordinate2D(latitude: 13.90, longitude: 100.95)
        let north = CLLocationCoordinate2D(latitude: 14.40, longitude: 100.55)

        let region = try #require(MapOverviewRegion.region(viewer: viewer, friends: [west, east, north]))

        for point in [viewer, west, east, north] {
            #expect(isWellInside(point, region))
        }
    }

    /// A friend on another continent: the region grows to the whole world at most, and never past what MapKit accepts.
    @Test func aFriendFarOnTheOtherSideOfTheWorldKeepsTheRegionValid() throws {
        let nearTheSouthPole = CLLocationCoordinate2D(latitude: -80, longitude: -179)

        let region = try #require(MapOverviewRegion.region(viewer: viewer, friends: [nearTheSouthPole]))

        #expect(CLLocationCoordinate2DIsValid(region.center))
        #expect(region.span.latitudeDelta > 0 && region.span.latitudeDelta <= 180)
        #expect(region.span.longitudeDelta > 0 && region.span.longitudeDelta <= 360)
    }

    @Test func aPointNotOnEarthIsLeftOut() throws {
        let offEarth = CLLocationCoordinate2D(latitude: 200, longitude: 500)
        let friend = CLLocationCoordinate2D(latitude: 14.05, longitude: 100.85)

        #expect(MapOverviewRegion.region(viewer: viewer, friends: [offEarth]) == nil)

        let region = try #require(MapOverviewRegion.region(viewer: viewer, friends: [offEarth, friend]))
        #expect(isWellInside(viewer, region))
        #expect(isWellInside(friend, region))
    }
}
