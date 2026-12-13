//
//  MapClipClusteringTests.swift
//  Marauders
//

import CoreLocation
import MapKit
import Testing

@testable import Marauders

@MainActor
struct MapClipClusteringTests {
    private let bangkok = CLLocationCoordinate2D(latitude: 13.7563, longitude: 100.5018)
    private let region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 13.7563, longitude: 100.5018),
        span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
    )

    private func clip(latitude: Double, longitude: Double, author: String? = nil, likes: Int? = nil) -> FeedVideo {
        FeedVideo(
            streamURL: URL(string: "https://example.com/\(latitude)-\(longitude).mp4")!,
            latitude: latitude,
            longitude: longitude,
            authorName: author,
            likeCount: likes)
    }

    /// The ids of the clips a result shows, pin by pin, for a test to compare.
    private func shownIDs(_ clusters: [MapClipCluster]) -> [UUID] {
        clusters.flatMap(\.clips).map(\.id)
    }

    @Test func clipsWithoutCoordinatesAreIgnored() {
        let withoutCoordinate = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
        let clusters = MapClipClustering.clusters(from: [withoutCoordinate], in: region)
        #expect(clusters.isEmpty)
    }

    @Test func singleClipBecomesItsOwnCluster() {
        let clusters = MapClipClustering.clusters(
            from: [clip(latitude: bangkok.latitude, longitude: bangkok.longitude)],
            in: region
        )
        #expect(clusters.count == 1)
        #expect(clusters.first?.isCluster == false)
        #expect(clusters.first?.clips.count == 1)
    }

    @Test func nearbyClipsCollapseIntoOneCluster() {
        // A few hundred metres apart: near enough to share a grid cell, too far apart to be the same location.
        let clips = [
            clip(latitude: 13.7563, longitude: 100.5018),
            clip(latitude: 13.7583, longitude: 100.5038),
            clip(latitude: 13.7573, longitude: 100.5016),
        ]
        let clusters = MapClipClustering.clusters(from: clips, in: region)
        #expect(clusters.count == 1)
        #expect(clusters.first?.isCluster == true)
        #expect(clusters.first?.clips.count == 3)
    }

    @Test func sameUserClipsWithEqualLikesAtTheSameLocationKeepTheMostRecentlyPostedClip() {
        let newest = clip(latitude: 13.672, longitude: 100.60, author: "@somsak")
        let older = clip(latitude: 13.672, longitude: 100.60, author: "@somsak")
        let oldest = clip(latitude: 13.6719, longitude: 100.5999, author: "@somsak")

        let clusters = MapClipClustering.clusters(from: [newest, older, oldest], in: region)

        #expect(clusters.count == 1)
        #expect(clusters.first?.isCluster == false)
        #expect(clusters.first?.clips.count == 1)
        #expect(clusters.first?.clips.first?.id == newest.id)
    }

    @Test func sameUserClipsAtTheSameLocationShowTheMostLikedClipNotTheNewest() {
        let newest = clip(latitude: 13.672, longitude: 100.60, author: "@somsak", likes: 0)
        let mostLiked = clip(latitude: 13.672, longitude: 100.60, author: "@somsak", likes: 5)

        let clusters = MapClipClustering.clusters(from: [newest, mostLiked], in: region)

        #expect(clusters.count == 1)
        #expect(shownIDs(clusters) == [mostLiked.id])
    }

    @Test func differentUsersAtTheSameLocationShowTheMostLikedClip() {
        // The newer clip comes first, as in the map's list; the second one has more likes.
        let newer = clip(latitude: 13.672, longitude: 100.60, author: "@somsak", likes: 1)
        let mostLiked = clip(latitude: 13.672, longitude: 100.60, author: "@someone", likes: 7)

        let clusters = MapClipClustering.clusters(from: [newer, mostLiked], in: region)

        #expect(clusters.count == 1)
        #expect(clusters.first?.isCluster == false)
        #expect(shownIDs(clusters) == [mostLiked.id])
    }

    @Test func differentUsersAtTheSameLocationWithEqualLikesShowTheNewestClip() {
        let newest = clip(latitude: 13.672, longitude: 100.60, author: "@somsak", likes: 3)
        let older = clip(latitude: 13.672, longitude: 100.60, author: "@someone", likes: 3)

        let clusters = MapClipClustering.clusters(from: [newest, older], in: region)

        #expect(clusters.count == 1)
        #expect(shownIDs(clusters) == [newest.id])
    }

    @Test func aClipWithNoLikeCountCountsAsZeroLikes() {
        let unknown = clip(latitude: 13.672, longitude: 100.60, author: "@somsak", likes: nil)
        let oneLike = clip(latitude: 13.672, longitude: 100.60, author: "@someone", likes: 1)
        let noLikes = clip(latitude: 13.672, longitude: 100.60, author: "@third", likes: 0)

        #expect(shownIDs(MapClipClustering.clusters(from: [unknown, oneLike], in: region)) == [oneLike.id])
        // nil and 0 are equal, so the newer of the two shows.
        #expect(shownIDs(MapClipClustering.clusters(from: [unknown, noLikes], in: region)) == [unknown.id])
    }

    @Test func clipsWithoutAnAuthorAtTheSameLocationAreOneLocationToo() {
        let first = clip(latitude: 13.672, longitude: 100.60, likes: 1)
        let second = clip(latitude: 13.672, longitude: 100.60, likes: 2)

        let clusters = MapClipClustering.clusters(from: [first, second], in: region)

        #expect(shownIDs(clusters) == [second.id])
    }

    @Test func clipsWithinFiftyMetersAreAtTheSameLocationWhoeverPostedThem() {
        // 0.00015 degrees of latitude is about 17 m.
        let near = clip(latitude: 13.672, longitude: 100.60, author: "@somsak", likes: 2)
        let alsoNear = clip(latitude: 13.67215, longitude: 100.60, author: "@someone", likes: 9)

        let clusters = MapClipClustering.clusters(from: [near, alsoNear], in: region)

        #expect(clusters.count == 1)
        #expect(clusters.first?.isCluster == false)
        #expect(shownIDs(clusters) == [alsoNear.id])
    }

    @Test func clipsMoreThanFiftyMetersApartAreNotTheSameLocation() {
        // 0.0006 degrees of latitude is about 67 m: one badge while the map is wide, two pins once it is zoomed in.
        let first = clip(latitude: 13.672, longitude: 100.60, author: "@somsak", likes: 2)
        let second = clip(latitude: 13.6726, longitude: 100.60, author: "@someone", likes: 9)
        let tight = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 13.6723, longitude: 100.60),
            span: MKCoordinateSpan(latitudeDelta: 0.0008, longitudeDelta: 0.0008)
        )

        let wide = MapClipClustering.clusters(from: [first, second], in: region)

        #expect(wide.count == 1)
        #expect(wide.first?.isCluster == true)
        #expect(wide.first?.clips.count == 2)
        #expect(MapClipClustering.clusters(from: [first, second], in: tight).count == 2)
    }

    @Test func aClipLeftOutAtOneLocationDoesNotHideAClipNearIt() {
        // B is 40 m from A and loses to it. C is 40 m from B but 80 m from A: B is not shown, so C is not at its
        // location, and it stays.
        let a = clip(latitude: 13.67200, longitude: 100.60, likes: 10)
        let b = clip(latitude: 13.67236, longitude: 100.60, likes: 5)
        let c = clip(latitude: 13.67272, longitude: 100.60, likes: 1)

        let clusters = MapClipClustering.clusters(from: [c, b, a], in: region)

        #expect(Set(shownIDs(clusters)) == [a.id, c.id])
    }

    @Test func twoAuthorsAtOnePointNeverMakeABadgeAtAnyZoom() {
        // Production, 2026-12-12: the owner's clip and a post by someone else at exactly the same point, and a third
        // clip about 1.2 km away. The pair made a "2" badge that no zoom could split, so neither opened.
        let owners = clip(latitude: 13.7563, longitude: 100.5018, author: "@somsak", likes: 2)
        let other = clip(latitude: 13.7563, longitude: 100.5018, author: "@user_43b5e152b30c", likes: 0)
        let farther = clip(latitude: 13.7673, longitude: 100.5018, author: "@someone", likes: 1)

        for span in [0.12, 0.06, 0.03, 0.004, 0.000001] {
            let zoom = MKCoordinateRegion(
                center: bangkok, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
            let clusters = MapClipClustering.clusters(from: [other, owners, farther], in: zoom)

            #expect(clusters.filter { $0.clips.map(\.id).contains(owners.id) }.count == 1, "span \(span)")
            #expect(!shownIDs(clusters).contains(other.id), "span \(span)")
        }
        // Zoomed in, every pin is one clip that opens.
        let close = MKCoordinateRegion(
            center: bangkok, span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004))
        #expect(MapClipClustering.clusters(from: [other, owners, farther], in: close).allSatisfy { !$0.isCluster })
    }

    @Test func sameUserClipsFarApartStaySeparate() {
        let near = clip(latitude: 13.672, longitude: 100.60, author: "@somsak")
        let far = clip(latitude: 13.80, longitude: 100.58, author: "@somsak")

        let clusters = MapClipClustering.clusters(from: [near, far], in: region)

        #expect(clusters.count == 2)
    }

    @Test func distantClipsStaySeparate() {
        let clips = [
            clip(latitude: 13.7563, longitude: 100.5018),
            clip(latitude: 13.85, longitude: 100.62),
        ]
        let clusters = MapClipClustering.clusters(from: clips, in: region)
        #expect(clusters.count == 2)
    }

    @Test func zoomingInSplitsAClusterApart() {
        let clips = [
            clip(latitude: 13.7500, longitude: 100.5000),
            clip(latitude: 13.7600, longitude: 100.5100),
        ]
        let wide = MKCoordinateRegion(
            center: bangkok,
            span: MKCoordinateSpan(latitudeDelta: 0.4, longitudeDelta: 0.4)
        )
        let tight = MKCoordinateRegion(
            center: bangkok,
            span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
        )

        #expect(MapClipClustering.clusters(from: clips, in: wide).count == 1)
        #expect(MapClipClustering.clusters(from: clips, in: tight).count == 2)
    }

    @Test func clusterCoordinateIsCentroidOfMembers() throws {
        // About 220 m apart: more than the distance of one location, inside one grid cell.
        let clusters = MapClipClustering.clusters(
            from: [
                clip(latitude: 10, longitude: 20),
                clip(latitude: 10.002, longitude: 20.002),
            ],
            in: MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 10, longitude: 20),
                span: MKCoordinateSpan(latitudeDelta: 1, longitudeDelta: 1)
            )
        )
        #expect(clusters.count == 1)
        let coordinate = try #require(clusters.first?.coordinate)
        #expect(abs(coordinate.latitude - 10.001) < 1e-9)
        #expect(abs(coordinate.longitude - 20.001) < 1e-9)
    }

    @Test func largerClustersSortFirst() {
        let clips = [
            clip(latitude: 0, longitude: 0),
            clip(latitude: 0.002, longitude: 0),
            clip(latitude: 0.5, longitude: 0.5),
        ]
        let clusters = MapClipClustering.clusters(from: clips, in: region)
        #expect(clusters.first?.clips.count == 2)
    }
}
