//
//  FeedPhotoPageViewTests.swift
//  MaraudersTests
//

import Foundation
import Testing
import UIKit

@testable import Marauders

@MainActor
struct FeedPhotoPageViewTests {
    /// The photos of one post: every one has a URL of its own.
    private static func urls(_ count: Int) -> [URL] {
        (0..<count).map { URL(string: "https://cdn.example.com/photos/post/\($0).jpg")! }
    }

    private static func makeView() -> FeedPhotoPageView {
        let view = FeedPhotoPageView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))
        view.layoutIfNeeded()
        return view
    }

    @Test func theWindowIsTheSelectedPhotoAndOneEitherSideOnTheSettledPage() {
        #expect(FeedPhotoWindow.indexes(selected: 2, count: 5, isSettledPage: true) == [1, 2, 3])
        #expect(FeedPhotoWindow.indexes(selected: 0, count: 5, isSettledPage: true) == [0, 1])
        #expect(FeedPhotoWindow.indexes(selected: 4, count: 5, isSettledPage: true) == [3, 4])
        #expect(FeedPhotoWindow.indexes(selected: 0, count: 1, isSettledPage: true) == [0])
        #expect(FeedPhotoWindow.indexes(selected: 2, count: 5, isSettledPage: false) == [2])
        #expect(FeedPhotoWindow.indexes(selected: 9, count: 3, isSettledPage: true) == [1, 2])
        #expect(FeedPhotoWindow.indexes(selected: 0, count: 0, isSettledPage: true).isEmpty)
    }

    @Test func aPostOfTenLoadsOnlyItsWindow() async {
        let urls = Self.urls(10)
        let loader = FakePhotoLoader()
        let view = Self.makeView()
        view.isSettledPage = true
        view.configure(photoURLs: urls, loader: loader)
        await view.settleLoads()

        #expect(view.loadedIndexes == [0, 1])
        #expect(loader.requests.count == 2)
        #expect(Set(loader.requests) == [urls[0], urls[1]])
        #expect(view.loadedIndexes.count <= 3)

        view.select(5, animated: false)
        #expect(view.loadedIndexes.count <= 3)
        await view.settleLoads()

        #expect(view.selectedIndex == 5)
        #expect(view.loadedIndexes == [4, 5, 6])
        #expect(loader.requests.count == 5)
        #expect(Set(loader.requests) == [urls[0], urls[1], urls[4], urls[5], urls[6]])
        #expect(view.loadedIndexes.count <= 3)
    }

    @Test func aPageThatIsNotTheSettledOneLoadsOnlyItsSelectedPhoto() async {
        let urls = Self.urls(3)
        let loader = FakePhotoLoader()
        let view = Self.makeView()
        view.configure(photoURLs: urls, loader: loader)
        await view.settleLoads()

        #expect(view.isSettledPage == false)
        #expect(view.loadedIndexes == [0])
        #expect(loader.requests == [urls[0]])

        view.isSettledPage = true
        await view.settleLoads()

        #expect(view.loadedIndexes == [0, 1])
        #expect(loader.requests == [urls[0], urls[1]])
    }

    @Test func theSameURLsKeepTheImagesAndTheSelection() async {
        let urls = Self.urls(3)
        let loader = FakePhotoLoader()
        let view = Self.makeView()
        view.isSettledPage = true
        view.configure(photoURLs: urls, loader: loader)
        view.select(1, animated: false)
        await view.settleLoads()
        let asked = loader.requests.count

        view.configure(photoURLs: urls, loader: loader)
        await view.settleLoads()

        #expect(loader.requests.count == asked)
        #expect(view.selectedIndex == 1)
        #expect(view.loadedIndexes == [0, 1, 2])
    }

    @Test func aFailedPhotoShowsTheRetryAndTheOthersLoad() async {
        let urls = Self.urls(3)
        let loader = FakePhotoLoader(failing: [urls[1]])
        let view = Self.makeView()
        view.isSettledPage = true
        view.configure(photoURLs: urls, loader: loader)
        view.select(1, animated: false)
        await view.settleLoads()

        #expect(view.failedIndexes == [1])
        #expect(view.loadedIndexes == [0, 2])

        loader.failing = []
        view.retry(1)
        await view.settleLoads()

        #expect(view.failedIndexes.isEmpty)
        #expect(view.loadedIndexes == [0, 1, 2])
        #expect(loader.requestCount(for: urls[1]) == 2)
    }

    @Test func aLateAnswerForAPhotoThatLeftTheWindowIsIgnored() async {
        let urls = Self.urls(10)
        let loader = FakePhotoLoader()
        loader.hold(urls[0])
        let view = Self.makeView()
        view.configure(photoURLs: urls, loader: loader)
        await loader.waitUntilAsked(for: urls[0])

        view.select(5, animated: false)
        loader.release(urls[0])
        await view.settleLoads()

        #expect(!view.loadedIndexes.contains(0))
        #expect(view.loadedIndexes == [5])
        #expect(view.failedIndexes.isEmpty)
    }

    /// A page that lives long (a reused feed cell, the open viewer) keeps no handle of a load that has ended. It does not
    /// call `settleLoads()`, which the app never calls either; it gives the main actor turns until the answers land.
    @Test func aPageForgetsTheLoadsThatEnded() async {
        let urls = Self.urls(10)
        let loader = FakePhotoLoader()
        let view = Self.makeView()
        view.isSettledPage = true
        view.configure(photoURLs: urls, loader: loader)
        view.select(5, animated: false)
        view.select(9, animated: false)

        var turns = 0
        while (view.loadedIndexes != [8, 9] || view.trackedLoadCount > 0) && turns < 10_000 {
            await Task.yield()
            turns += 1
        }

        #expect(view.loadedIndexes == [8, 9])
        #expect(loader.requests.count == 7)
        #expect(view.trackedLoadCount == 0)
    }

    @Test func theSlideshowIsOneAdjustableElementThatSaysWhereItIs() {
        let view = Self.makeView()
        view.configure(photoURLs: Self.urls(3), loader: FakePhotoLoader())
        let element = view.slideshowElement

        #expect(element.isAccessibilityElement)
        #expect(element.accessibilityIdentifier == "feed.photos")
        #expect(element.accessibilityLabel == "Photos")
        #expect(element.accessibilityValue == "Photo 1 of 3")
        #expect(element.accessibilityTraits.contains(.adjustable))

        element.accessibilityIncrement()
        #expect(view.selectedIndex == 1)
        #expect(element.accessibilityValue == "Photo 2 of 3")

        element.accessibilityDecrement()
        element.accessibilityDecrement()
        #expect(view.selectedIndex == 0)
        #expect(element.accessibilityValue == "Photo 1 of 3")

        view.slideshowIdentifier = "viewer.photos"
        #expect(element.accessibilityIdentifier == "viewer.photos")
    }

    /// The photo viewer ends its bar above `dotsSpaceAboveSafeArea`: the constant must be the dots' real row plus their
    /// margin, or the dots would move (in the feed) or slide under the bar (in the viewer).
    @Test func theDotsSpaceIsTheirRowAndTheirMargin() {
        for pages in [2, 3, 10] {
            let control = UIPageControl()
            control.numberOfPages = pages
            let row = control.sizeThatFits(CGSize(width: 320, height: 640)).height
            #expect(
                FeedPhotoPageView.dotsSpaceAboveSafeArea == FeedPhotoPageView.dotsBottomMargin + row,
                "row height \(row) for \(pages) pages")
        }
    }

    @Test func aSinglePhotoHasNoDots() {
        let single = Self.makeView()
        single.configure(photoURLs: Self.urls(1), loader: FakePhotoLoader())
        #expect(single.showsDots == false)

        let three = Self.makeView()
        three.configure(photoURLs: Self.urls(3), loader: FakePhotoLoader())
        #expect(three.showsDots == true)
    }
}
