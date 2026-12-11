//
//  FakePhotoLoader.swift
//  MaraudersTests
//

import Foundation
import Synchronization
import UIKit

@testable import Marauders

/// A photo loader whose answers the test controls. It remembers every URL it was asked for, in the order the calls
/// arrived, and answers a solid-colour picture, or nil for a URL in `failing`. A URL that is held keeps its calls waiting
/// until the test releases it; a held call does not notice a cancellation, so a test can deliver an answer that comes
/// too late. The page view calls it off the main actor, so its state sits behind a lock.
nonisolated final class FakePhotoLoader: FeedPhotoLoading {
    private struct State {
        var requests: [URL] = []
        var failing: Set<URL>
        var held: Set<URL> = []
        var parked: [(url: URL, continuation: CheckedContinuation<Void, Never>)] = []
        var waiters: [(url: URL, continuation: CheckedContinuation<Void, Never>)] = []
    }

    private let state: Mutex<State>

    init(failing: Set<URL> = []) {
        state = Mutex(State(failing: failing))
    }

    deinit {
        let leftovers = state.withLock { state in
            let continuations = state.parked.map(\.continuation) + state.waiters.map(\.continuation)
            state.parked = []
            state.waiters = []
            return continuations
        }
        for continuation in leftovers {
            continuation.resume()
        }
    }

    /// Every URL asked for so far, in order, repeats included.
    var requests: [URL] { state.withLock { $0.requests } }

    /// How many times `url` was asked for.
    func requestCount(for url: URL) -> Int {
        state.withLock { $0.requests.filter { $0 == url }.count }
    }

    /// The URLs that answer nil. A change applies to the calls that answer after it.
    var failing: Set<URL> {
        get { state.withLock { $0.failing } }
        set { state.withLock { $0.failing = newValue } }
    }

    /// Makes the calls for `url` wait, from now until `release(_:)`.
    func hold(_ url: URL) {
        state.withLock { _ = $0.held.insert(url) }
    }

    /// Lets the waiting calls for `url` answer, and the later ones answer at once.
    func release(_ url: URL) {
        let waiting = state.withLock { state in
            state.held.remove(url)
            let waiting = state.parked.filter { $0.url == url }.map(\.continuation)
            state.parked.removeAll { $0.url == url }
            return waiting
        }
        for continuation in waiting {
            continuation.resume()
        }
    }

    /// Returns once `url` has been asked for at least once (at once if it already was).
    func waitUntilAsked(for url: URL) async {
        await withCheckedContinuation { continuation in
            let asked = state.withLock { state in
                guard state.requests.contains(url) else {
                    state.waiters.append((url, continuation))
                    return false
                }
                return true
            }
            if asked { continuation.resume() }
        }
    }

    func photo(at url: URL, maxPixelSize: CGFloat) async -> UIImage? {
        let (isHeld, waiters) = state.withLock { state in
            state.requests.append(url)
            let waiters = state.waiters.filter { $0.url == url }.map(\.continuation)
            state.waiters.removeAll { $0.url == url }
            return (state.held.contains(url), waiters)
        }
        for waiter in waiters {
            waiter.resume()
        }
        if isHeld {
            await withCheckedContinuation { continuation in
                let stillHeld = state.withLock { state in
                    guard state.held.contains(url) else { return false }
                    state.parked.append((url, continuation))
                    return true
                }
                if !stillHeld { continuation.resume() }
            }
        }
        guard !failing.contains(url) else { return nil }
        return Self.solidImage()
    }

    private static func solidImage() -> UIImage {
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }
}
