//
//  FeedPlayerEngineTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct FeedPlayerEngineTests {

    @Test func playRejectsNonHTTPSURL() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "http://cdn.example.com/video.mp4")!)

        #expect(engine.phase == .failed("URL is not secure"))
        #expect(engine.showsBufferingIndicator == false)
    }

    @Test func playRejectsFileURL() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(fileURLWithPath: "/tmp/video.mp4"))

        #expect(engine.phase == .failed("URL is not secure"))
    }

    @Test func prefetchIgnoresNonHTTPSURL() {
        let engine = FeedPlayerEngine()
        engine.prefetch(url: URL(string: "http://cdn.example.com/video.mp4")!)

        #expect(engine.phase == .idle)
    }

    @Test func userPauseSetsPausedPhaseAndHidesSpinner() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "https://example.com/video.mp4")!)
        #expect(engine.phase == .buffering)

        engine.pause(byUser: true)

        #expect(engine.phase == .paused)
        #expect(engine.showsBufferingIndicator == false)
    }

    @Test func systemPauseDoesNotMarkUserPaused() {
        let engine = FeedPlayerEngine()
        engine.pause(byUser: true)
        engine.pause(byUser: false)

        #expect(engine.phase == .paused)
    }

    @Test func retryWithoutCurrentURLIsNoOp() {
        let engine = FeedPlayerEngine()
        engine.retry()

        #expect(engine.phase == .idle)
    }

    // The splash is over the feed for a moment after launch. The clip loads under it, so that it is ready when the
    // splash goes, but it must not start: it would be heard before it is seen.

    @Test func aClipMayStartWhenNothingHoldsItBack() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "https://example.com/video.mp4")!)

        #expect(engine.mayPlayVisible)
    }

    @Test func aHeldEngineLoadsItsClipButMayNotStartIt() {
        let engine = FeedPlayerEngine()
        engine.setHeld(true)
        engine.play(url: URL(string: "https://example.com/video.mp4")!)

        #expect(engine.phase == .buffering, "the clip is loading, so it is ready when the hold ends")
        #expect(!engine.mayPlayVisible)
    }

    @Test func releasingTheHoldLetsTheClipStart() {
        let engine = FeedPlayerEngine()
        engine.setHeld(true)
        engine.play(url: URL(string: "https://example.com/video.mp4")!)

        engine.setHeld(false)

        #expect(engine.mayPlayVisible)
    }

    @Test func releasingTheHoldDoesNotStartAClipTheViewerPaused() {
        let engine = FeedPlayerEngine()
        engine.setHeld(true)
        engine.play(url: URL(string: "https://example.com/video.mp4")!)
        engine.pause(byUser: true)

        engine.setHeld(false)

        #expect(!engine.mayPlayVisible)
        #expect(engine.phase == .paused)
    }

    @Test func aClipTheViewerPausedIsNotResumedAfterASheetCloses() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "https://example.com/video.mp4")!)
        engine.pause(byUser: true)

        #expect(engine.phase == .paused)
        #expect(engine.phase.shouldResumeAfterInterruption == false)
    }

    @Test func aClipStillBufferingIsResumedAfterASheetCloses() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "https://example.com/video.mp4")!)

        #expect(engine.phase == .buffering)
        #expect(engine.phase.shouldResumeAfterInterruption)
    }

    @Test func aClipThatFailedToLoadIsRetriedAfterASheetCloses() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "http://example.com/video.mp4")!)

        #expect(engine.phase == .failed("URL is not secure"))
        #expect(engine.phase.shouldResumeAfterInterruption)
    }

    @Test func warmURLsSkipsInvalidEntries() {
        let engine = FeedPlayerEngine()
        engine.warmURLs([
            URL(string: "ftp://example.com/a.mp4")!,
            URL(string: "https://example.com/ok.mp4")!,
        ])

        #expect(engine.phase == .idle)
    }

    @Test func playSameHTTPSURLTwiceDoesNotFail() {
        let engine = FeedPlayerEngine()
        let url = URL(string: "https://example.com/video.mp4")!

        engine.play(url: url)
        let phaseAfterFirst = engine.phase

        engine.play(url: url)

        #expect(phaseAfterFirst == .buffering)
        #expect(engine.phase != .failed("URL is not secure"))
    }

    @Test func theEngineLooksForAClipInTheMediaCacheItWasGiven() async {
        let cache = LookupRecordingMediaCache()
        let engine = FeedPlayerEngine(mediaCache: cache)
        let url = URL(string: "https://example.com/video.mp4")!

        engine.play(url: url)

        // The engine asks from a task it starts, so wait for the lookup instead of sleeping a fixed time.
        var waited = 0
        while cache.lookups.isEmpty, waited < 300 {
            try? await Task.sleep(for: .milliseconds(10))
            waited += 1
        }
        #expect(cache.lookups == [url])
    }

    @Test func preloadKeepsFirstNeighborEvenWhenAlreadyWarm() {
        let current = URL(string: "https://example.com/current.mp4")!
        let next = URL(string: "https://example.com/next.mp4")!
        let previous = URL(string: "https://example.com/previous.mp4")!
        #expect(FeedPlayerEngine.preloadTarget(currentURL: current, neighbors: [next, previous]) == next)
        #expect(FeedPlayerEngine.preloadTarget(currentURL: current, neighbors: [current, next]) == next)
    }

    @Test func preloadSkipsInsecureNeighbors() {
        let next = URL(string: "https://example.com/next.mp4")!
        #expect(
            FeedPlayerEngine.preloadTarget(
                currentURL: nil,
                neighbors: [
                    URL(string: "http://example.com/invalid.mp4")!, next,
                ]) == next)
        #expect(FeedPlayerEngine.preloadTarget(currentURL: next, neighbors: [next]) == nil)
    }

    // A photo post is not a clip: on its page the engine stands down. It shows no spinner, no paused glyph and no
    // failure, and a clip the viewer swiped away from must not start, or show its late spinner, behind the photos.

    @Test func aPhotoPageLeavesTheEngineIdle() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "https://example.com/video.mp4")!)
        #expect(engine.phase == .buffering)

        engine.showPhoto(prefetchNeighbors: [])

        #expect(engine.phase == .idle)
        #expect(engine.showsBufferingIndicator == false)
        #expect(engine.isShowingPhoto)
        #expect(!engine.mayPlayVisible, "a clip whose load finishes late must not start behind the photo")
    }

    @Test func aPauseOnAPhotoPageIsNotAPausedClip() {
        let engine = FeedPlayerEngine()
        engine.showPhoto(prefetchNeighbors: [])

        engine.pause()
        #expect(engine.phase == .idle)

        engine.pause(byUser: true)
        #expect(engine.phase == .idle, "the paused glyph reads .paused")
    }

    @Test func retryOnAPhotoPageDoesNothing() {
        let engine = FeedPlayerEngine()
        engine.play(url: URL(string: "https://example.com/video.mp4")!)
        engine.showPhoto(prefetchNeighbors: [])

        engine.retry()

        #expect(engine.phase == .idle)
    }

    @Test func aClipAfterAPhotoPageBuffersAgain() {
        let engine = FeedPlayerEngine()
        engine.showPhoto(prefetchNeighbors: [])

        engine.play(url: URL(string: "https://example.com/video.mp4")!)

        #expect(engine.phase == .buffering)
        #expect(!engine.isShowingPhoto)
        #expect(engine.mayPlayVisible)

        let insecure = FeedPlayerEngine()
        insecure.showPhoto(prefetchNeighbors: [])
        insecure.play(url: URL(string: "http://example.com/video.mp4")!)

        #expect(insecure.phase == .failed("URL is not secure"), "the photo flag is cleared before the https guard")
    }

    @Test func theNeighboursOfAPhotoPageArePreparedAsAnyOther() {
        let engine = FeedPlayerEngine()
        let a = URL(string: "https://example.com/a.mp4")!
        let b = URL(string: "https://example.com/b.mp4")!

        engine.showPhoto(prefetchNeighbors: [a, b, URL(string: "http://example.com/c.mp4")!])

        #expect(Set(engine.presentations.compactMap(\.url)) == [a, b])
    }

    @Test func theClipThatWasShowingIsAMereNeighbourOnAPhotoPage() {
        let engine = FeedPlayerEngine()
        let a = URL(string: "https://example.com/a.mp4")!
        engine.play(url: a)

        // The clip the viewer left is now a neighbour, held in the visible slot.
        engine.showPhoto(prefetchNeighbors: [a])

        #expect(engine.phase == .idle)
        #expect(engine.showsBufferingIndicator == false)
    }

    @Test func resumeAndReleasingTheHoldOnAPhotoPageLeaveItIdle() {
        let engine = FeedPlayerEngine()
        engine.showPhoto(prefetchNeighbors: [])

        engine.resume()
        engine.setHeld(true)
        engine.setHeld(false)

        #expect(engine.phase == .idle)
        #expect(engine.showsBufferingIndicator == false)
    }
}

/// A media cache that holds no files and writes down which clips the engine asked it about. A class, not an actor:
/// Swift 6.4 does not let an actor conform to this MainActor-isolated protocol.
private final class LookupRecordingMediaCache: FeedMediaCaching, @unchecked Sendable {
    private(set) var lookups: [URL] = []

    func localURL(for remote: URL) async -> URL? {
        lookups.append(remote)
        return nil
    }

    func invalidate(_ remote: URL) async {}
}
