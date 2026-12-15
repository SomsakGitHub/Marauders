//
//  VideoFeedViewModel.swift
//  Marauders
//

import Foundation
import Observation

@MainActor
@Observable
final class VideoFeedViewModel {
    private(set) var sessionGeneration = 0
    var videos: [FeedVideo] = []
    var loadState: FeedLoadState = .idle {
        // Every way the feed becomes loaded sets the latch below (the saved clips, a page, an empty answer, a failed
        // reload that keeps its clips), so none of them can forget it.
        didSet { if loadState == .loaded { hasLoadedFirstPage = true } }
    }
    /// Whether a page of the feed has loaded in this session, from the network or from the startup cache. It stays true
    /// through every later reload, failure and filter change, so the buttons that choose the filters stay up while a
    /// change empties the list and loads it again; a session change starts it over.
    private(set) var hasLoadedFirstPage = false
    /// The filters of the feed: the sex and the country of a post's author, nil for All. Every feed request of the model
    /// carries them (`fetchPage`). They are All at every launch, and a sign-in or sign-out clears them.
    private(set) var sexFilter: ProfileSex?
    private(set) var countryFilter: String?
    var isFiltering: Bool { sexFilter != nil || countryFilter != nil }
    private(set) var isLoadingMore = false
    private(set) var restoredStartupCache = false
    /// Clips fetched for a specific country (Map tab). Empty when no filter is active.
    private(set) var mapFilteredClips: [FeedVideo] = []
    /// Set by coordinator when opening a clip from the map; consumed by `VideoFeedView`.
    var focusVideoID: UUID?

    /// The order of this launch's feed: every feed request carries it, so every page is cut from one shuffle. It is not
    /// something a view shows, so it stays out of the observation.
    @ObservationIgnored private(set) var feedSeed: UInt32

    /// Where the viewer was when the app opened, from the launch gate: every feed request of the launch carries it so the
    /// Worker can put the clips people near them like most first. It stays nil when the gate let the viewer through
    /// without a fix. It is kept for the launch only, never logged, and not something a view shows.
    @ObservationIgnored private(set) var viewerPosition: ViewerPosition?

    private let fetchFeed: FetchFeedUseCase
    private let startupCache: (any FeedStartupCaching)?
    private let seedProvider: () -> UInt32
    private let launchPosition: @MainActor () async -> ViewerPosition?
    private var didResolveViewerPosition = false
    private var didScheduleStartupCache = false
    private var startupCacheTask: Task<Void, Never>?
    private let pageSize: Int
    private var reloadGeneration = 0
    private var initialLoadTask: Task<Void, Never>?
    private var hasMorePages = false
    private var isLoadingMoreInFlight = false
    private let maxPagesWhenResolvingVideo = 50
    /// How many pages of nothing but posts the feed already holds one swipe goes over before it waits for the next.
    private let maxRepeatedPagesInARow = 4

    init(
        fetchFeed: FetchFeedUseCase, pageSize: Int = 20, startupCache: (any FeedStartupCaching)? = nil,
        seedProvider: @escaping () -> UInt32 = { UInt32.random(in: .min ... .max) },
        launchPosition: @escaping @MainActor () async -> ViewerPosition? = { nil }
    ) {
        self.startupCache = startupCache
        self.fetchFeed = fetchFeed
        self.pageSize = pageSize
        self.seedProvider = seedProvider
        self.launchPosition = launchPosition
        self.feedSeed = seedProvider()
    }

    func resetForSessionChange() {
        sessionGeneration += 1
        reloadGeneration += 1
        initialLoadTask?.cancel()
        initialLoadTask = nil
        startupCacheTask?.cancel()
        startupCacheTask = nil
        didScheduleStartupCache = false
        restoredStartupCache = false
        videos = []
        mapFilteredClips = []
        focusVideoID = nil
        hasMorePages = false
        isLoadingMore = false
        isLoadingMoreInFlight = false
        // Another viewer follows other people and likes other clips: a new order, as for a new launch, and the filters
        // the last viewer chose start over at All.
        feedSeed = seedProvider()
        sexFilter = nil
        countryFilter = nil
        hasLoadedFirstPage = false
        loadState = .idle
    }

    /// What `ContentView` runs when the viewer signs in or out: the reset above, then the load of the new feed. It is a
    /// task of its own, never inline work. SwiftUI delivers the `onChange` handler that calls it from inside the next
    /// write to an observed model, and that can be a write of this one: a reset in the middle of `reload()` cancelled
    /// the load, and the write of `loadState` that finished after the reset left `.loading` behind, which
    /// `loadIfNeeded` takes for a load in progress, so the feed turned its spinner for good. A task starts between two
    /// statements of the model, never inside one. It returns the task so that a test can wait for the new load.
    @discardableResult
    func restartForSessionChange() -> Task<Void, Never> {
        Task { @MainActor in
            resetForSessionChange()
            await loadIfNeeded()
        }
    }

    /// Waits until the first feed load finishes (splash / cold start).
    func awaitInitialLoad() async {
        if let initialLoadTask {
            await initialLoadTask.value
            return
        }
        await loadIfNeeded()
        if let initialLoadTask {
            await initialLoadTask.value
        }
    }

    func loadIfNeeded() async {
        // Share the task even before reload() gets its first MainActor turn.
        if let initialLoadTask {
            await initialLoadTask.value
            return
        }
        guard loadState == .idle else { return }
        let task = Task { @MainActor in
            guard !Task.isCancelled else { return }
            let generation = reloadGeneration
            // The first load waits for the launch gate, the restore of the saved clips included: the position it sends is
            // the launch's, and nothing is shown while the dialog is up. A session change cancels this task and starts
            // another that waits for the same answer.
            await resolveViewerPosition()
            guard !Task.isCancelled, generation == reloadGeneration else { return }
            if let cached = await startupCache?.cachedVideos(), !cached.isEmpty,
                generation == reloadGeneration, loadState == .idle
            {
                restoredStartupCache = true
                videos = cached
                loadState = .loaded
                AppLog.info("startup.cache", "restored clips=\(cached.count)")
                Task { await refreshAfterCachedStart(cached, generation: generation) }
            } else if generation == reloadGeneration {
                await reload()
            }
        }
        initialLoadTask = task
        await task.value
    }

    /// Asks the launch gate for the position, once per launch. The task a session change cancels and the one
    /// `restartForSessionChange` starts can both be waiting: they end with the same stored answer, and a later load never
    /// waits for the gate again.
    private func resolveViewerPosition() async {
        guard !didResolveViewerPosition else { return }
        let position = await launchPosition()
        guard !didResolveViewerPosition else { return }
        didResolveViewerPosition = true
        viewerPosition = position
    }

    /// Fill shortly after playback starts; loop transitions must not cancel the download.
    func prepareStartupCache(currentIndex: Int) {
        // The saved clips are what the next launch opens with, and a launch is never filtered: nothing of a filtered feed
        // is saved. This returns before the session's one fill is spent, so the feed the viewer goes back to fills it.
        guard !isFiltering else { return }
        guard !didScheduleStartupCache, let startupCache, videos.indices.contains(currentIndex) else { return }
        let candidates = Self.startupCacheCandidates(in: videos, currentIndex: currentIndex)
        // Nothing to fill with (a photo post with only photo posts after it) keeps the one fill of the session for a
        // later page that has a clip.
        guard !candidates.isEmpty else { return }
        didScheduleStartupCache = true
        startupCacheTask = Task(priority: .utility) {
            do {
                try await Task.sleep(for: .seconds(3))
                AppLog.info("startup.cache", "fill started clips=\(candidates.count)")
                await startupCache.store(candidates)
            } catch {}
        }
    }

    /// The posts the startup cache is filled with: the next two video posts after `currentIndex`, or, when there are
    /// none, the current post if it is a video post. The cache keeps clip files and a photo post has none, so a photo
    /// post is never one of them.
    static func startupCacheCandidates(in videos: [FeedVideo], currentIndex: Int) -> [FeedVideo] {
        guard videos.indices.contains(currentIndex) else { return [] }
        let upcoming = videos.dropFirst(currentIndex + 1).filter { !$0.isPhotoPost }.prefix(2)
        if !upcoming.isEmpty { return Array(upcoming) }
        let current = videos[currentIndex]
        return current.isPhotoPost ? [] : [current]
    }

    private func refreshAfterCachedStart(_ cached: [FeedVideo], generation: Int) async {
        do {
            let page = try await fetchPage(cursor: nil)
            guard reloadGeneration == generation else { return }
            // Keep the displayed cached clip at the same index while refreshing the tail, but show what the
            // server says about it now (a new @handle, avatar or caption).
            let cachedIDs = Set(cached.map(\.id))
            let fresh = Dictionary(page.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            videos = cached.map { fresh[$0.id] ?? $0 } + page.items.filter { !cachedIDs.contains($0.id) }
            hasMorePages = page.hasMore
            AppLog.info("startup.cache", "fresh feed merged")
        } catch {
            guard reloadGeneration == generation else { return }
            hasMorePages = true
            AppLog.debug("startup.cache", "using cached feed while refresh unavailable")
        }
    }

    func requestFocus(on videoID: UUID) {
        focusVideoID = videoID
    }

    /// Puts a post at the top of the feed. A ranked page may not hold the post the viewer has just uploaded, and would
    /// not put it first if it did, so the upload hands the post here. The copy the list already holds wins over the one
    /// given, since it is the server's latest word on the post. A feed that has not loaded is left alone: there is no
    /// list for the post to lead, and the next load brings it in. So is a filtered list: the post may not match the
    /// filter, and a post that does not match must not be on the screen, the viewer's own new upload included. (The
    /// upload clears the filters first, so this is for a filter the viewer chose while the upload was finishing.)
    func placeFirst(_ video: FeedVideo) {
        guard loadState == .loaded, !isFiltering else { return }
        let first = videos.first { $0.id == video.id } ?? video
        videos = [first] + videos.filter { $0.id != video.id }
    }

    /// Takes a clip the viewer deleted or reported out of the feed, the map pins and the startup cache, its file and its
    /// place in the saved copy included: the saved copy keeps a clip even when the fresh page leaves it out (one reported
    /// from a profile grid is on neither list), and it would be the first clip of the next cold start. The feed shows the
    /// viewer's own clips, so without this the clip would stay on screen, and as the last clip loaded it would be the
    /// cursor of the next page, which the server no longer knows.
    func removeClip(id: UUID) async {
        let removed = videos.first { $0.id == id } ?? mapFilteredClips.first { $0.id == id }
        videos.removeAll { $0.id == id }
        mapFilteredClips.removeAll { $0.id == id }
        if focusVideoID == id { focusVideoID = nil }
        await forgetFiles(of: removed.map { [$0] } ?? [], andOfSavedClipsWhere: { $0.id == id })
    }

    /// Does what `removeClip(id:)` does for every clip of a person the viewer blocked: takes them out of the feed, the
    /// map pins and a pending focus request, and forgets their files. The saved copy keeps its clips even when the fresh
    /// page leaves them out, so a saved clip of theirs that the feed no longer lists goes too: it would be the first clip
    /// of the next cold start. Handles are compared as the Worker stores them, so `@Alice` finds the clips of `@alice`.
    func removeClips(byAuthor handle: String) async {
        let author = UserHandle.normalized(handle)
        func isTheirs(_ clip: FeedVideo) -> Bool {
            clip.authorName.map(UserHandle.normalized) == author
        }
        let removed = videos.filter(isTheirs) + mapFilteredClips.filter(isTheirs)
        videos.removeAll(where: isTheirs)
        mapFilteredClips.removeAll(where: isTheirs)
        if let focusVideoID, removed.contains(where: { $0.id == focusVideoID }) { self.focusVideoID = nil }
        await forgetFiles(of: removed, andOfSavedClipsWhere: isTheirs)
    }

    /// Forgets the files of `removed` and of the clips in the saved copy that `isSaved` picks, which the saved copy keeps
    /// even when no list holds them. A clip is often in both lists, and in the saved copy too: its file goes once.
    private func forgetFiles(of removed: [FeedVideo], andOfSavedClipsWhere isSaved: (FeedVideo) -> Bool) async {
        guard let media = mediaCache else { return }
        let saved = await startupCache?.cachedVideos().filter(isSaved) ?? []
        var seen = Set<URL>()
        let files = (removed + saved).map(\.streamURL).filter { seen.insert($0).inserted }
        for file in files {
            await media.invalidate(file)
        }
    }

    /// Whether a clip that was on the feed when the session `session` began has been taken off it since: a delete, a
    /// report or a block did that. The comments sheet opened over the clip asks as the feed's clips change, so it does not
    /// stay open over a clip that is gone. A session change empties the feed too, and a guest goes on reading the comments
    /// of the clip they were on, so nothing is taken off once the session is not the one the sheet was opened under.
    func clipLeftTheFeed(_ id: UUID, sinceSession session: Int) -> Bool {
        session == sessionGeneration && !videos.contains(where: { $0.id == id })
    }

    /// The same cache seen as the store of downloaded clip files, when it is one. The feed screen builds its player
    /// from it, so a clip the cache holds plays from disk.
    var mediaCache: (any FeedMediaCaching)? { startupCache as? any FeedMediaCaching }

    func consumeFocusRequest() -> UUID? {
        let id = focusVideoID
        focusVideoID = nil
        return id
    }

    var videosWithMapCoordinates: [FeedVideo] {
        videos.filter { $0.mapCoordinate != nil }
    }

    /// Replaces the cached author handle on the signed-in user's own clips after a @handle change,
    /// so the feed reflects the new name without a network round-trip.
    func replaceAuthorName(from oldValue: String, to newValue: String) {
        guard !oldValue.isEmpty, oldValue != newValue else { return }
        videos = videos.map { Self.renamed($0, from: oldValue, to: newValue) }
        mapFilteredClips = mapFilteredClips.map { Self.renamed($0, from: oldValue, to: newValue) }
    }

    private static func renamed(_ video: FeedVideo, from oldValue: String, to newValue: String) -> FeedVideo {
        guard video.authorName == oldValue else { return video }
        return FeedVideo(
            id: video.id,
            streamURL: video.streamURL,
            latitude: video.latitude,
            longitude: video.longitude,
            country: video.country,
            authorName: newValue,
            authorAvatarURL: video.authorAvatarURL,
            caption: video.caption,
            audioAssessment: video.audioAssessment,
            likeCount: video.likeCount,
            likedByViewer: video.likedByViewer,
            commentCount: video.commentCount,
            postedByViewer: video.postedByViewer,
            authorFollowedByViewer: video.authorFollowedByViewer,
            photoURLs: video.photoURLs
        )
    }

    /// Updates the avatar shown for the signed-in user's own clips after an avatar change.
    func applyAuthorAvatar(url: URL?, for handle: String) {
        guard !handle.isEmpty else { return }
        videos = videos.map { Self.withAvatar($0, handle: handle, url: url) }
        mapFilteredClips = mapFilteredClips.map { Self.withAvatar($0, handle: handle, url: url) }
    }

    private static func withAvatar(_ video: FeedVideo, handle: String, url: URL?) -> FeedVideo {
        guard video.authorName == handle else { return video }
        return FeedVideo(
            id: video.id,
            streamURL: video.streamURL,
            latitude: video.latitude,
            longitude: video.longitude,
            country: video.country,
            authorName: video.authorName,
            authorAvatarURL: url,
            caption: video.caption,
            audioAssessment: video.audioAssessment,
            likeCount: video.likeCount,
            likedByViewer: video.likedByViewer,
            commentCount: video.commentCount,
            postedByViewer: video.postedByViewer,
            authorFollowedByViewer: video.authorFollowedByViewer,
            photoURLs: video.photoURLs
        )
    }

    /// Loads map pins independently of the feed; nil means every country.
    func loadMapClips(country: String?) async {
        let generation = sessionGeneration
        do {
            let page = try await fetchFeed.executeMap(limit: pageSize, country: country)
            guard generation == sessionGeneration, !Task.isCancelled else { return }
            mapFilteredClips = page.items.filter { $0.mapCoordinate != nil }
            AppLog.info("feed.map", "country=\(country ?? "all") clips=\(mapFilteredClips.count)")
        } catch {
            AppLog.warning("feed.map", "load failed country=\(country ?? "all"): \(error.localizedDescription)")
        }
    }

    /// Keeps only the posts whose author shows `sex` on their profile (nil: every author, those who show none included).
    /// Choosing the sex that is already chosen does nothing.
    func setSexFilter(_ sex: ProfileSex?) async {
        guard sex != sexFilter else { return }
        sexFilter = sex
        await reloadForChangedFilter()
    }

    /// Keeps only the posts whose author is from the country `code` (ISO 3166-1 alpha-2; nil: every country). Choosing the
    /// country that is already chosen does nothing.
    func setCountryFilter(_ code: String?) async {
        guard code != countryFilter else { return }
        countryFilter = code
        await reloadForChangedFilter()
    }

    /// Both filters back to All with one request, whichever of them was on; nothing to do when neither is.
    func clearFilters() async {
        guard isFiltering else { return }
        sexFilter = nil
        countryFilter = nil
        await reloadForChangedFilter()
    }

    /// What every change of a filter does: the posts of the old filter go at once, so none is on the screen under the new
    /// one even for a moment, and the first page of the new filter is loaded with the launch's seed and position. A page
    /// of the old filter that is still on its way when this runs is dropped when it comes back, because `reload()` starts
    /// a new generation, and it is the only place that does: after the launch gate's first answer it returns from the
    /// gate without suspending, so the change and the new generation are one step and no old page can be applied between
    /// them. Keep it so: no `await` between the store of a filter and this call.
    private func reloadForChangedFilter() async {
        videos = []
        AppLog.info("feed", "filter changed")
        await reload()
    }

    /// Every request for a page of the feed goes through here: the reload, the next page, the head sync and the refresh
    /// that follows a cached start. It adds what they all share, the launch's seed and position and the filters that are
    /// on, so that none of them can leave one out.
    private func fetchPage(cursor: UUID?) async throws -> FeedPage {
        try await fetchFeed.execute(
            limit: pageSize, cursor: cursor, country: countryFilter, sex: sexFilter, seed: feedSeed,
            position: viewerPosition)
    }

    func reload() async {
        // A reload before the gate has answered (a clip whose upload finished while the app was closed reloads the feed
        // as the app opens) waits for the launch's position like the first load: a page asked for without it is the pure
        // shuffle, and the pages after it would carry the position and never show the leads that page left out. After the
        // first answer this returns at once.
        await resolveViewerPosition()
        reloadGeneration += 1
        let generation = reloadGeneration
        let fetchStarted = ProcessInfo.processInfo.systemUptime

        AppLog.info("feed", "reload started (currentCount=\(videos.count))")
        loadState = .loading
        isLoadingMore = false
        isLoadingMoreInFlight = false

        do {
            let page = try await fetchPage(cursor: nil)
            AppLog.timing("feed.fetch.completed", since: fetchStarted)
            guard generation == reloadGeneration else { return }
            guard !page.items.isEmpty else {
                videos = []
                hasMorePages = false
                loadState = .loaded
                AppLog.warning("feed", "reload returned empty list")
                return
            }
            videos = page.items
            hasMorePages = page.hasMore
            loadState = .loaded
            AppLog.info(
                "feed",
                "reload OK count=\(page.items.count) hasMore=\(page.hasMore) topId=\(page.items.first?.id.uuidString ?? "-")"
            )
        } catch {
            guard generation == reloadGeneration else { return }
            AppLog.timing("feed.fetch.failed", since: fetchStarted)
            AppLog.error("feed", "reload failed: \(error.localizedDescription)")
            if videos.isEmpty {
                loadState = .failed(error.localizedDescription)
            } else {
                loadState = .loaded
            }
        }
    }

    /// Fetches the latest page from the server and merges new clips at the top (map pins / after upload).
    func syncHeadWithServer() async {
        guard loadState == .loaded else {
            await loadIfNeeded()
            return
        }

        let generation = reloadGeneration
        do {
            let page = try await fetchPage(cursor: nil)
            guard generation == reloadGeneration else { return }
            mergeHead(page.items)
            hasMorePages = page.hasMore || videos.count > page.items.count
            AppLog.info("feed", "syncHead merged count=\(videos.count) mapPins=\(videosWithMapCoordinates.count)")
        } catch {
            AppLog.warning("feed", "syncHead failed: \(error.localizedDescription)")
        }
    }

    func loadMoreIfNearEnd(currentIndex: Int) async {
        guard loadState == .loaded, hasMorePages, !isLoadingMoreInFlight else { return }
        let triggerIndex = max(0, videos.count - 3)
        guard currentIndex >= triggerIndex else { return }
        await loadNextPage()
    }

    /// Loads additional feed pages until `videoID` appears (e.g. opening a map pin deep in the feed).
    @discardableResult
    func ensureVideoLoaded(videoID: UUID) async -> Bool {
        if videos.contains(where: { $0.id == videoID }) { return true }

        await loadIfNeeded()
        if videos.contains(where: { $0.id == videoID }) { return true }

        if await paginateUntilFound(videoID: videoID) { return true }

        await reload()
        if videos.contains(where: { $0.id == videoID }) { return true }
        if await paginateUntilFound(videoID: videoID) { return true }

        AppLog.warning("feed", "ensureVideoLoaded missed id=\(videoID.uuidString)")
        return false
    }

    private func paginateUntilFound(videoID: UUID) async -> Bool {
        var pagesFetched = 0
        while hasMorePages, pagesFetched < maxPagesWhenResolvingVideo {
            pagesFetched += 1
            await loadNextPage()
            if videos.contains(where: { $0.id == videoID }) { return true }
        }
        return false
    }

    private func loadNextPage() async {
        guard var cursor = videos.last?.id else { return }
        let generation = reloadGeneration

        isLoadingMoreInFlight = true
        isLoadingMore = true
        defer {
            if generation == reloadGeneration {
                isLoadingMoreInFlight = false
                isLoadingMore = false
            }
        }

        do {
            // The order can move between two pages (an unfollow, a deleted post, the hour), and the page after the last post
            // the feed holds may then be nothing but posts it already has. Asking for that page again would give the same
            // page at every swipe and the feed would stop growing, so the next request goes on from that page's own last
            // post, a few times at most.
            for _ in 0...maxRepeatedPagesInARow {
                let page = try await fetchPage(cursor: cursor)
                guard generation == reloadGeneration else { return }
                let held = Set(videos.map(\.id))
                let bringsSomethingNew = page.items.contains { !held.contains($0.id) }
                appendUnique(page.items)
                hasMorePages = page.hasMore
                AppLog.info("feed", "loadMore +\(page.items.count) total=\(videos.count) hasMore=\(page.hasMore)")
                guard !bringsSomethingNew, page.hasMore, let last = page.items.last?.id, last != cursor else { return }
                cursor = last
            }
        } catch {
            AppLog.warning("feed", "loadMore failed: \(error.localizedDescription)")
        }
    }

    private func mergeHead(_ headItems: [FeedVideo]) {
        guard !headItems.isEmpty else { return }
        let headIDs = Set(headItems.map(\.id))
        let tail = videos.filter { !headIDs.contains($0.id) }
        videos = headItems + tail
    }

    private func appendUnique(_ newItems: [FeedVideo]) {
        guard !newItems.isEmpty else {
            hasMorePages = false
            return
        }
        let existing = Set(videos.map(\.id))
        let toAppend = newItems.filter { !existing.contains($0.id) }
        videos.append(contentsOf: toAppend)
    }
}
