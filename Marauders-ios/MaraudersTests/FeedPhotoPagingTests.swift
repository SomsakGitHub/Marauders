//
//  FeedPhotoPagingTests.swift
//  MaraudersTests
//

import Foundation
import Testing
import UIKit

@testable import Marauders

// Every test here waits on loads or on the pager's waiting task: a lost answer fails after a minute instead of
// hanging the run.
@Suite(.timeLimit(.minutes(1)))
@MainActor
struct FeedPhotoPagingTests {
    private static func clip(_ name: String) -> FeedPagerPage {
        FeedPagerPage(url: URL(string: "https://example.com/\(name).mp4")!)
    }

    /// A photo post: its key is its first photo, as `streamURL` is.
    private static func photoPost(_ name: String, count: Int) -> FeedPagerPage {
        let photos = (0..<count).map { URL(string: "https://cdn.example.com/photos/\(name)/\($0).jpg")! }
        return FeedPagerPage(url: photos[0], photoURLs: photos)
    }

    private static func makePager(loader: (any FeedPhotoLoading)?) -> VerticalFeedPagingView {
        let view = VerticalFeedPagingView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        view.photoLoader = loader
        return view
    }

    @Test func aPhotoPageIsDrawnByThePagerAtItsPlace() async throws {
        let loader = FakePhotoLoader()
        let pager = Self.makePager(loader: loader)
        let pages = [Self.clip("c0"), Self.photoPost("p1", count: 3), Self.clip("c2")]
        pager.setPages(pages, scrollToIndex: 1)
        pager.layoutIfNeeded()

        #expect(pager.photoPageViews.count == 1)
        let view = try #require(pager.photoPageViews.first)
        #expect(view.frame.minY == 640)
        #expect(view.frame.size == CGSize(width: 320, height: 640))
        #expect(view.isSettledPage)
        await view.settleLoads()
        #expect(view.loadedIndexes == [0, 1])
    }

    @Test func onlyPagesNearTheSettledOneHavePhotoViews() {
        let pager = Self.makePager(loader: FakePhotoLoader())
        let pages = (0..<5).map { Self.photoPost("p\($0)", count: 2) }
        pager.setPages(pages, scrollToIndex: 0)

        #expect(pager.photoPageViews.map(\.frame.minY) == [0, 640])

        pager.setPages(pages, scrollToIndex: 2)

        #expect(pager.photoPageViews.map(\.frame.minY) == [640, 1280, 1920])
        #expect(pager.photoPageViews.map(\.isSettledPage) == [false, true, false])
    }

    @Test func aPhotoPageKeepsItsPhotosWhenThePagesShift() async throws {
        let loader = FakePhotoLoader()
        let pager = Self.makePager(loader: loader)
        let p0 = Self.photoPost("p0", count: 3)
        let p1 = Self.photoPost("p1", count: 2)
        pager.setPages([p0, p1], scrollToIndex: 0)
        pager.layoutIfNeeded()
        let view = try #require(pager.photoPageViews.first)
        #expect(view.frame.minY == 0)
        view.select(1, animated: false)
        for each in pager.photoPageViews { await each.settleLoads() }
        let requestsBefore = loader.requests

        pager.setPages([Self.clip("new"), p0, p1], scrollToIndex: 1)
        pager.layoutIfNeeded()
        for each in pager.photoPageViews { await each.settleLoads() }

        let shifted = try #require(pager.photoPageViews.first)
        #expect(shifted === view)
        #expect(shifted.selectedIndex == 1)
        #expect(shifted.frame.minY == 640)
        #expect(shifted.isSettledPage)
        #expect(pager.photoPageViews.map(\.frame.minY) == [640, 1280])
        for url in Set(requestsBefore) {
            #expect(loader.requestCount(for: url) == 1)
        }
    }

    @Test func aPhotoPageThatLeavesThePagesIsRemoved() {
        let pager = Self.makePager(loader: FakePhotoLoader())
        pager.setPages([Self.photoPost("p0", count: 2), Self.clip("c1")], scrollToIndex: 0)
        #expect(pager.photoPageViews.count == 1)

        pager.setPages([Self.clip("c0")], scrollToIndex: 0)

        #expect(pager.photoPageViews.isEmpty)
    }

    /// Each wait awaits the pager's own waiting task to its end, so no real-time margin can lose a race under load.
    @Test func aSingleTapOnAPhotoPageDoesNothingButADoubleTapLikes() async {
        let pager = Self.makePager(loader: FakePhotoLoader())
        var taps = 0
        var doubleTaps = 0
        pager.onTap = { taps += 1 }
        pager.onDoubleTap = { _ in doubleTaps += 1 }
        pager.setPages([Self.photoPost("p0", count: 2), Self.clip("c1")], scrollToIndex: 0)

        pager.handleTap(at: CGPoint(x: 100, y: 100), time: 10)
        // Without a waiting tap the check below would pass before anything had a chance to happen.
        #expect(pager.waitingTap != nil)
        await pager.waitingTap?.value
        #expect(taps == 0)

        pager.handleTap(at: CGPoint(x: 100, y: 100), time: 20)
        let first = pager.waitingTap
        #expect(first != nil)
        pager.handleTap(at: CGPoint(x: 100, y: 100), time: 20.1)
        #expect(doubleTaps == 1)
        await first?.value
        #expect(taps == 0)

        pager.setPages([Self.photoPost("p0", count: 2), Self.clip("c1")], scrollToIndex: 1)
        pager.handleTap(at: CGPoint(x: 100, y: 100), time: 30)
        await pager.waitingTap?.value
        #expect(taps == 1)
    }

    @Test func aSingleTapOnAPhotoPageWithoutDoubleTapsDoesNothing() {
        let pager = Self.makePager(loader: FakePhotoLoader())
        var taps = 0
        pager.onTap = { taps += 1 }
        pager.setPages([Self.photoPost("p0", count: 2), Self.clip("c1")], scrollToIndex: 0)

        pager.handleTap(at: CGPoint(x: 100, y: 100), time: 10)
        #expect(taps == 0)

        pager.setPages([Self.photoPost("p0", count: 2), Self.clip("c1")], scrollToIndex: 1)
        pager.handleTap(at: CGPoint(x: 100, y: 100), time: 20)
        #expect(taps == 1)
    }

    @Test func withoutALoaderAPhotoPageDoesNotCrash() {
        let pager = Self.makePager(loader: nil)
        pager.setPages([Self.photoPost("p0", count: 2), Self.clip("c1")], scrollToIndex: 0)
        pager.layoutIfNeeded()

        #expect(pager.photoPageViews.isEmpty)
    }
}
