//
//  VideoFeedView.swift
//  Marauders
//

import SwiftUI

struct VideoFeedView: View {
    @Environment(\.scenePhase) private var scenePhase

    @Bindable var viewModel: VideoFeedViewModel
    /// True while the Feed tab is the visible tab. Playback resumes only then,
    /// so a Map/Upload visit (or a system permission alert) never starts
    /// background audio/video.
    var isFeedTabSelected: Bool
    /// True while the splash is over the feed. The clip loads as usual but does not start until the splash is gone, so
    /// it is not heard before it is seen.
    var isCoveredBySplash = false
    var isSignedIn: Bool
    var onSignIn: () -> Void = {}
    var signInDismissalID = 0
    /// Opens the public profile for a tapped author handle.
    var onOpenProfile: (String) -> Void = { _ in }
    /// Builds the comments model for a clip. Without it the feed shows no comments button.
    var makeCommentsViewModel: ((UUID) -> CommentsViewModel)?
    /// The viewer's likes. Without it the feed shows no like button.
    var likesViewModel: ClipLikesViewModel?
    /// The viewer's follows. Without it the author's avatar has no "+".
    var followsViewModel: UserFollowsViewModel?
    /// Whether the rail has the Choose audio button. Off, the feed offers no audio choice.
    var showsChooseAudio: Bool
    /// Whether the rail has the More button (report the clip, block its author). Off, the feed gives the rail no way
    /// to report a clip.
    var showsMore: Bool

    @State private var isWaitingForSignIn = false
    @State private var isChoosingAudio = false
    @State private var resumeAfterAudioChoice = false
    private struct AudioRoute: Identifiable {
        let clip: FeedVideo
        /// The language to start dubbing in as soon as the player opens.
        let requestDubbingTarget: ListeningLanguage
        var id: UUID { clip.id }
    }
    @State private var audioRoute: AudioRoute?
    private struct CommentsRoute: Identifiable {
        let clip: FeedVideo
        let viewModel: CommentsViewModel
        /// The feed's `sessionGeneration` when the sheet opened: a clip taken off the feed closes the sheet in that
        /// session only, so a session that ends under it leaves a guest reading.
        let session: Int
        var id: UUID { clip.id }
    }
    @State private var commentsRoute: CommentsRoute?
    /// The language comments open in: that of the viewer's country (the iPhone's region), else the listening
    /// language when the app cannot translate into the country's. UI tests use a viewer in the US, so they read in
    /// English like the rest of their fixed viewer.
    private var commentLanguage: ListeningLanguage? {
        let country = AppRuntimeConfiguration.isUITesting ? "US" : Locale.current.region?.identifier
        return CommentTranslation.language(forCountry: country) ?? listening.effective
    }
    @Environment(\.listeningLanguageStore) private var installedListening
    private var listening: ListeningLanguageStore {
        installedValue(installedListening, forKey: "\\.listeningLanguageStore") { .standalone() }
    }
    /// Loads the photos of a photo post for the pager: the same loader as the map's pins and the profile's grids.
    @Environment(\.videoThumbnailLoader) private var installedThumbnailLoader
    private var photoLoader: VideoThumbnailLoader {
        installedValue(installedThumbnailLoader, forKey: "\\.videoThumbnailLoader") { VideoThumbnailLoader() }
    }
    @State private var resumeAfterComments = false
    /// Whether the list of countries of the country filter is up: it keeps the clip stopped, as the comments do.
    @State private var isChoosingCountry = false
    /// Set when opening the list of countries stops a clip that was playing: it plays again once the list is gone.
    @State private var resumeAfterCountry = false
    /// The report sheet and the block alert for a clip: each keeps the clip stopped while it is up.
    @State private var reportRoute: ReportRoute?
    @State private var blockRoute: BlockRoute?
    /// Set when the report sheet or the block alert stops a clip that was playing: it plays again once both are gone.
    @State private var resumeAfterModeration = false
    /// The comments the viewer posted and deleted here, on top of the counts the feed brought.
    @State private var commentCounts = ClipCommentCounts()
    /// Set when a guest taps "Sign in to comment": the sheet closes first, then the sign-in screen opens.
    @State private var signInAfterComments = false
    @State private var currentPageIndex = 0
    /// The clip last logged as playing, so a stall, a loop or a pause on the same clip does not log it again.
    @State private var lastLoggedPlayingClipID: UUID?
    @State private var playerEngine: FeedPlayerEngine
    /// The bolts double taps have left on the clip that are still fading.
    @State private var heartBursts: [FeedHeartBurst] = []
    /// Goes up each time the viewer likes a clip here: the rail's bolt bounces and the phone gives a light tap.
    @State private var likePops = 0

    init(
        viewModel: VideoFeedViewModel,
        isFeedTabSelected: Bool,
        isCoveredBySplash: Bool = false,
        isSignedIn: Bool,
        onSignIn: @escaping () -> Void = {},
        signInDismissalID: Int = 0,
        onOpenProfile: @escaping (String) -> Void = { _ in },
        makeCommentsViewModel: ((UUID) -> CommentsViewModel)? = nil,
        likesViewModel: ClipLikesViewModel? = nil,
        followsViewModel: UserFollowsViewModel? = nil,
        showsChooseAudio: Bool = true,
        showsMore: Bool = true
    ) {
        self.viewModel = viewModel
        self.isFeedTabSelected = isFeedTabSelected
        self.isCoveredBySplash = isCoveredBySplash
        self.isSignedIn = isSignedIn
        self.onSignIn = onSignIn
        self.signInDismissalID = signInDismissalID
        self.onOpenProfile = onOpenProfile
        self.makeCommentsViewModel = makeCommentsViewModel
        self.likesViewModel = likesViewModel
        self.followsViewModel = followsViewModel
        self.showsChooseAudio = showsChooseAudio
        self.showsMore = showsMore
        // The player plays from the media cache the feed's view model carries, which a `@State` initial value cannot
        // reach on its own. It starts held when the splash is already over the feed.
        let engine = FeedPlayerEngine(mediaCache: viewModel.mediaCache)
        engine.setHeld(isCoveredBySplash)
        _playerEngine = State(initialValue: engine)
    }

    /// The filter bar sits over the screen, outside the `Group` of `feedScreen`: a modifier on that `Group` lands on its
    /// live branch, so a bar hung there was rebuilt each time the screen flipped between the clips, the spinner, the empty
    /// answer and the error view, and a sex menu opened from it closed at the instant a filtered page landed. `filterBar`
    /// itself decides when it shows (once the first page has loaded, and while a filter is on).
    var body: some View {
        ZStack(alignment: .topTrailing) {
            feedScreen
            filterBar
        }
    }

    /// The feed's screen with every modifier the whole screen depends on (`.task`, `.onChange`, the sheets). The `Group`
    /// stays a `Group`: a `ZStack` there would change when those fire.
    private var feedScreen: some View {
        Group {
            if viewModel.videos.isEmpty {
                switch viewModel.loadState {
                case .idle, .loading:
                    loadingView
                case .failed(let message):
                    errorView(message: message)
                case .loaded:
                    if viewModel.isFiltering {
                        noMatchView
                    } else {
                        ContentUnavailableView(
                            "No clips to show yet", systemImage: "play.rectangle",
                            description: Text("Check back later for new clips.")
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                    }
                }
            } else {
                feedScroll(videos: viewModel.videos)
                    .overlay {
                        if viewModel.loadState == .loading {
                            ProgressView()
                                .tint(.white)
                                .padding(12)
                                .background(.black.opacity(0.45), in: Capsule())
                        }
                    }
            }
        }
        .fullScreenCover(
            item: $audioRoute,
            onDismiss: {
                if isFeedTabSelected, scenePhase == .active {
                    applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
                }
            }
        ) { route in
            if isSignedIn {
                ClipPlayerView(
                    clip: route.clip, onClose: { audioRoute = nil }, requestDubbingTarget: route.requestDubbingTarget,
                    isSignedIn: isSignedIn)
            }
        }
        .sheet(item: $commentsRoute, onDismiss: handleCommentsDismissed) { route in
            CommentsView(
                viewModel: route.viewModel,
                isSignedIn: isSignedIn,
                onClose: { commentsRoute = nil },
                onSignIn: {
                    signInAfterComments = true
                    // The clip stays paused from this tap on, not only once the sheet has finished closing.
                    isWaitingForSignIn = true
                    commentsRoute = nil
                },
                translationTarget: commentLanguage
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            // A solid sheet: the glass one let the clip show through the comments' text.
            .presentationBackground(Color(uiColor: .systemBackground))
        }
        .sheet(isPresented: $isChoosingCountry, onDismiss: handleCountryFilterDismissed) {
            CountryFilterSheet(selection: countryFilterSelection, identifierPrefix: "feed.country")
        }
        // The feed's own screen needs nothing from a finished report or block: the container's callbacks already take
        // the clip, or the author, off the feed, the map's pins and the saved copy.
        .moderationPresentations(report: $reportRoute, block: $blockRoute)
        .onChange(of: reportRoute) { _, _ in resumeAfterModerationIfNeeded() }
        .onChange(of: blockRoute) { _, _ in resumeAfterModerationIfNeeded() }
        .onChange(of: signInDismissalID) { _, _ in
            guard isWaitingForSignIn else { return }
            isWaitingForSignIn = false
            isChoosingAudio = false
            if isSignedIn {
                // The session change empties and reloads the feed, so the clip the guest was choosing audio for
                // is no longer under the pager. Never reopen it.
                resumeAfterAudioChoice = false
                resumeAfterComments = false
                guard isFeedTabSelected, scenePhase == .active else { return }
                applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
            } else {
                resumeAfterAudioChoiceIfNeeded()
                resumeAfterCommentsIfNeeded()
                // The comments are over whatever the guards said; the next sheet decides afresh.
                resumeAfterComments = false
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("feed.root")
        .task {
            await viewModel.loadIfNeeded()
            syncPageIndex()
            applyFocusRequestIfNeeded()
            warmInitialVideos()
            if isFeedTabSelected {
                applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
            }
        }
        .task(id: playerEngine.phase == .playing) {
            guard playerEngine.phase == .playing, isFeedTabSelected else { return }
            viewModel.prepareStartupCache(currentIndex: currentPageIndex)
        }
        .onChange(of: playerEngine.phase) { _, phase in logPlayingClip(phase) }
        .onChange(of: viewModel.videos) { _, _ in
            syncPageIndex()
            applyFocusRequestIfNeeded()
            // A report or a block took a clip off the feed while its sheet or alert was up, and the guard of
            // `applyPlayback` kept the clip that took its place from starting: it plays once they are gone.
            if reportRoute != nil || blockRoute != nil { resumeAfterModeration = true }
            if isFeedTabSelected {
                applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
            }
            // After the playback call: the open sheet still holds playback back, and the clip that took the place of the
            // one that left starts once the sheet is gone.
            closeCommentsOfAClipThatLeftTheFeed()
        }
        .onChange(of: viewModel.focusVideoID) { _, _ in
            applyFocusRequestIfNeeded()
            guard isFeedTabSelected else { return }
            applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
        }
        .onChange(of: isSignedIn) { _, signedIn in
            // The comments sheet stays: guests can read there, and a session that ends under it (a 401 on the
            // read, or on a post) turns its composer into the Sign in to comment button.
            if !signedIn {
                audioRoute = nil
                // A guest cannot report or block, so a sheet or an alert left open has nothing to send.
                reportRoute = nil
                blockRoute = nil
            }
        }
        .onChange(of: isFeedTabSelected) { _, isSelected in
            if isSelected {
                applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
            } else {
                playerEngine.pause()
            }
        }
        .onChange(of: isCoveredBySplash) { _, covered in
            playerEngine.setHeld(covered)
        }
        .onDisappear {
            playerEngine.pause()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                guard isFeedTabSelected else { return }
                applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
            case .background:
                playerEngine.pause()
            case .inactive:
                playerEngine.pause()
            @unknown default:
                break
            }
        }
    }

    private var loadingView: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ProgressView()
                .tint(.white)
        }
        .accessibilityIdentifier("feed.loading")
    }

    /// The answer of a filter that matches nothing: the posts are fine, none of them fits. It is not the empty feed
    /// above, which is the feed itself with nothing in it. The filter buttons are over it, so the viewer can choose
    /// again; Show all takes both filters off.
    private var noMatchView: some View {
        ContentUnavailableView {
            Label("No posts match this filter", systemImage: "line.3.horizontal.decrease.circle")
                .accessibilityIdentifier("feed.noMatch")
        } actions: {
            Button("Show all") {
                Task { await viewModel.clearFilters() }
            }
            .buttonStyle(.gold)
            .accessibilityIdentifier("feed.showAll")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
    }

    /// The two buttons that narrow the feed by the author's sex and country. They are there once a page has loaded and
    /// for as long as a filter is on (`isFiltering`), not only while the state is `.loaded`: every change of a filter
    /// reloads, and the buttons must not blink away for it, the change back to All included.
    @ViewBuilder
    private var filterBar: some View {
        if viewModel.hasLoadedFirstPage || viewModel.isFiltering {
            FeedFilterBar(
                sexFilter: viewModel.sexFilter,
                countryFilter: viewModel.countryFilter,
                onSelectSex: { sex in Task { await viewModel.setSexFilter(sex) } },
                onOpenCountries: openCountryFilter
            )
            .padding(.top, 8)
            .padding(.trailing, 12)
        }
    }

    /// What the list of countries shows and sets. A choice goes to the view model, which reloads the feed with it.
    private var countryFilterSelection: Binding<String?> {
        Binding(
            get: { viewModel.countryFilter },
            set: { code in Task { await viewModel.setCountryFilter(code) } }
        )
    }

    private func errorView(message: String) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.largeTitle)
                    .foregroundStyle(.white)
                Text(message)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 24)
                    .accessibilityIdentifier("feed.error.message")
                Button("Try Again") {
                    Task { await viewModel.reload() }
                }
                .buttonStyle(.gold)
                .accessibilityIdentifier("feed.retry")
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("feed.error")
        }
    }

    private func feedScroll(videos: [FeedVideo]) -> some View {
        GeometryReader { geometry in
            ZStack {
                VerticalPagingFeedScrollView(
                    pages: videos.map { FeedPagerPage(url: $0.streamURL, photoURLs: $0.photoURLs) },
                    currentPageIndex: $currentPageIndex,
                    engine: playerEngine,
                    onPageSettled: { index in
                        applyPlayback(for: viewModel.videos, pageIndex: index)
                        Task { await viewModel.loadMoreIfNearEnd(currentIndex: index) }
                    },
                    onTap: {
                        playerEngine.togglePlayPause()
                    },
                    onDoubleTap: likesViewModel.map { likes in
                        { point in likeByDoubleTap(at: point, using: likes) }
                    },
                    photos: photoLoader
                )
                .ignoresSafeArea()

                FeedPlaybackChrome(engine: playerEngine)
                    .frame(width: geometry.size.width, height: geometry.size.height)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)

                if currentVideo != nil {
                    FeedCaptionScrim()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                }

                // Under the row, not over it: at large text sizes the card's plate reaches the rail and the caption,
                // which must stay above it to be seen and to take their touches.
                playbackOverlay

                if let video = currentVideo {
                    // One row, so the caption can never run under the rail.
                    HStack(alignment: .bottom, spacing: 12) {
                        FeedClipCaptionOverlay(clip: video, maxOpenHeight: geometry.size.height * 0.4)
                            // A new clip starts with its caption closed.
                            .id(video.id)

                        FeedClipActionRail(
                            clip: video,
                            onChooseAIAudio: { target in
                                guard isSignedIn else { isWaitingForSignIn = true; onSignIn(); return }
                                playerEngine.pause()
                                audioRoute = AudioRoute(clip: video, requestDubbingTarget: target)
                            }, onAuthorTap: onOpenProfile, canChooseAudio: isSignedIn,
                            onRequireSignIn: {
                                // Choose audio has stopped the clip already; More has not, and this does it for both.
                                askGuestToSignIn()
                            },
                            onAudioSelectionChanged: { open in
                                if open {
                                    resumeAfterAudioChoice = playerEngine.phase.shouldResumeAfterInterruption
                                    isChoosingAudio = true
                                    playerEngine.pause()
                                } else {
                                    isChoosingAudio = false
                                    resumeAfterAudioChoiceIfNeeded()
                                }
                            },
                            showsChooseAudio: showsChooseAudio,
                            onOpenComments: makeCommentsViewModel.map { make in
                                { openComments(for: video, using: make) }
                            },
                            commentCount: commentCounts.count(for: video),
                            like: likesViewModel?.state(for: video),
                            onToggleLike: likesViewModel.map { likes in
                                { toggleLike(video, using: likes) }
                            },
                            likePops: likePops,
                            followsAuthor: followsAuthor(of: video),
                            onFollowAuthor: followsViewModel.map { follows in
                                { followAuthor(of: video, using: follows) }
                            },
                            // A clip the viewer posted is not theirs to report, and a clip with no owner account has
                            // nobody to block. With More hidden the rail gets no way to report, so it has no More.
                            onReportClip: showsMore && video.postedByViewer != true ? { openReport(for: video) } : nil,
                            onBlockAuthor: video.ownerHandle == nil ? nil : { openBlock(for: video) },
                            isSignedIn: isSignedIn
                        )
                    }
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .bottom)
                }

                // Laid out like the pager, over the whole screen, so a bolt lands where the finger was.
                FeedHeartBurstLayer(bursts: heartBursts)
                    .ignoresSafeArea()
            }
        }
        .background(Color.black)
        .sensoryFeedback(.impact(weight: .light), trigger: likePops)
    }

    @ViewBuilder
    private var playbackOverlay: some View {
        switch playerEngine.phase {
        case .idle, .playing, .paused:
            EmptyView()
        case .buffering:
            if playerEngine.showsBufferingIndicator {
                ProgressView()
                    .tint(.white)
                    .scaleEffect(1.2)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "play.slash")
                    .font(.title)
                    .foregroundStyle(.white)
                Text(message)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 32)
                Button("Play Again") {
                    playerEngine.retry()
                }
                .buttonStyle(.gold)
            }
            .padding()
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var currentVideo: FeedVideo? {
        guard viewModel.videos.indices.contains(currentPageIndex) else { return nil }
        return viewModel.videos[currentPageIndex]
    }

    private func syncPageIndex() {
        let count = viewModel.videos.count
        guard count > 0 else {
            currentPageIndex = 0
            return
        }
        if currentPageIndex >= count {
            currentPageIndex = count - 1
        }
    }

    private func applyFocusRequestIfNeeded() {
        guard let videoID = viewModel.consumeFocusRequest() else { return }
        guard let index = viewModel.videos.firstIndex(where: { $0.id == videoID }) else { return }
        currentPageIndex = index
    }

    private func warmInitialVideos() {
        playerEngine.warmURLs(FeedPlaybackTarget.warmableURLs(in: viewModel.videos))
    }

    private func resumeAfterAudioChoiceIfNeeded() {
        guard resumeAfterAudioChoice, audioRoute == nil, !isWaitingForSignIn,
            isFeedTabSelected, scenePhase == .active
        else { return }
        resumeAfterAudioChoice = false
        applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
    }

    private func toggleLike(_ clip: FeedVideo, using likes: ClipLikesViewModel) {
        guard isSignedIn else { askGuestToSignIn(); return }
        if !likes.state(for: clip).liked { likePops += 1 }
        likes.toggle(clip)
    }

    /// A double tap on the clip likes it, as on TikTok, with a big bolt where the finger was. It never takes a like
    /// back, and every further quick tap adds another bolt.
    private func likeByDoubleTap(at point: CGPoint, using likes: ClipLikesViewModel) {
        guard let clip = currentVideo else { return }
        guard isSignedIn else { askGuestToSignIn(); return }
        let burst = FeedHeartBurst(location: point)
        heartBursts.append(burst)
        Task {
            try? await Task.sleep(for: .seconds(FeedHeartBurst.duration))
            heartBursts.removeAll { $0.id == burst.id }
        }
        if !likes.state(for: clip).liked { likePops += 1 }
        likes.like(clip)
    }

    /// Whether the viewer follows the clip's author, for the "+" on the avatar. Nil leaves it off: the clip is the
    /// viewer's own, or the feed comes from a Worker (or a startup cache) that predates follows.
    private func followsAuthor(of clip: FeedVideo) -> Bool? {
        guard let follows = followsViewModel, let handle = clip.authorName,
            let followed = clip.authorFollowedByViewer, clip.postedByViewer != true
        else { return nil }
        return follows.isFollowing(handle, fallback: followed)
    }

    /// The "+" only ever follows, as on TikTok; the profile is where the viewer stops following.
    private func followAuthor(of clip: FeedVideo, using follows: UserFollowsViewModel) {
        guard let handle = clip.authorName else { return }
        guard isSignedIn else { askGuestToSignIn(); return }
        follows.follow(handle, fallback: clip.authorFollowedByViewer ?? false)
    }

    /// A guest's like, follow or More opens the sign-in screen instead. It covers the feed like the audio choice does, so
    /// the clip stops the same way and comes back through the same flag when the viewer is done there.
    private func askGuestToSignIn() {
        resumeAfterAudioChoice = resumeAfterAudioChoice || playerEngine.phase.shouldResumeAfterInterruption
        playerEngine.pause()
        isWaitingForSignIn = true
        onSignIn()
    }

    private func openComments(for clip: FeedVideo, using make: (UUID) -> CommentsViewModel) {
        // A second tap before the sheet shows would otherwise find the clip already paused by the first.
        guard commentsRoute == nil else { return }
        // A tap while the last sheet is still closing finds the clip paused by that sheet; keep what it noted.
        resumeAfterComments = resumeAfterComments || playerEngine.phase.shouldResumeAfterInterruption
        playerEngine.pause()
        let comments = make(clip.id)
        comments.onCountChange = { change in
            // The feed can reload while the sheet is open: count against the clip as the feed has it now.
            guard let current = viewModel.videos.first(where: { $0.id == clip.id }) else { return }
            commentCounts.record(change, on: current)
        }
        commentsRoute = CommentsRoute(clip: clip, viewModel: comments, session: viewModel.sessionGeneration)
    }

    /// Closes the comments sheet when a report, a block or a delete has taken its clip off the feed, as the player and the
    /// profile close when the clip or the person they show is gone: the sheet would go on listing other people's comments
    /// on a clip nobody can reach, and a comment sent there answers 404.
    private func closeCommentsOfAClipThatLeftTheFeed() {
        guard let route = commentsRoute,
            viewModel.clipLeftTheFeed(route.clip.id, sinceSession: route.session)
        else { return }
        commentsRoute = nil
    }

    private func handleCommentsDismissed() {
        if signInAfterComments {
            // Playback resumes through the sign-in dismissal handler once the viewer is done there.
            signInAfterComments = false
            isWaitingForSignIn = true
            onSignIn()
        } else if commentsRoute == nil {
            resumeAfterCommentsIfNeeded()
            // This sheet is over, whatever the guards said; the next one decides afresh.
            resumeAfterComments = false
        }
    }

    private func resumeAfterCommentsIfNeeded() {
        guard resumeAfterComments, commentsRoute == nil, !isWaitingForSignIn,
            isFeedTabSelected, scenePhase == .active
        else { return }
        resumeAfterComments = false
        applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
    }

    /// Opens the list of countries. The clip stops for it, as it does for the comments.
    private func openCountryFilter() {
        guard !isChoosingCountry else { return }
        // A tap while the last sheet is still closing finds the clip paused by that sheet; keep what it noted.
        // An empty list (the spinner of a filter change) has its engine paused by `applyPlayback`, not by the viewer: the
        // page that lands under the sheet is then the one to start when the sheet closes. Left out, the engine would stay
        // paused on the old list's clip, and a tap would play that one.
        resumeAfterCountry =
            resumeAfterCountry || playerEngine.phase.shouldResumeAfterInterruption || viewModel.videos.isEmpty
        playerEngine.pause()
        isChoosingCountry = true
    }

    private func handleCountryFilterDismissed() {
        resumeAfterCountryIfNeeded()
        // This sheet is over, whatever the guards said; the next one decides afresh.
        resumeAfterCountry = false
    }

    private func resumeAfterCountryIfNeeded() {
        guard resumeAfterCountry, !isChoosingCountry, !isWaitingForSignIn, isFeedTabSelected, scenePhase == .active
        else { return }
        resumeAfterCountry = false
        applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
    }

    /// Opens the report sheet for `clip`. The clip stops for it, as it does for the comments.
    private func openReport(for clip: FeedVideo) {
        guard reportRoute == nil, blockRoute == nil else { return }
        pauseForModeration()
        reportRoute = ReportRoute(target: .clip(clip.id), ownerHandle: clip.ownerHandle)
    }

    /// Asks whether to block the author of `clip`. The clip stops for the alert, as it does for the comments.
    private func openBlock(for clip: FeedVideo) {
        guard reportRoute == nil, blockRoute == nil, let handle = clip.ownerHandle else { return }
        pauseForModeration()
        blockRoute = BlockRoute(handle: handle)
    }

    private func pauseForModeration() {
        // A tap while the last sheet is still closing finds the clip paused by that sheet; keep what it noted.
        resumeAfterModeration = resumeAfterModeration || playerEngine.phase.shouldResumeAfterInterruption
        playerEngine.pause()
    }

    private func resumeAfterModerationIfNeeded() {
        // Called as either route changes, and a route that has just opened keeps the flag it was opened with.
        guard reportRoute == nil, blockRoute == nil else { return }
        // This sheet or alert is over, whatever the guards below say; the next one decides afresh. Left set, it would make
        // a later one resume a clip the viewer had paused by hand.
        defer { resumeAfterModeration = false }
        guard resumeAfterModeration, !isWaitingForSignIn, isFeedTabSelected, scenePhase == .active else { return }
        applyPlayback(for: viewModel.videos, pageIndex: currentPageIndex)
    }

    /// Logs the id of the clip that has started to play (`AppLog.logPlaying` says where it shows). The page index
    /// moves only when the pager settles, in the same step that tells the engine which clip to play, so the clip on
    /// the current page is the one the engine is playing.
    private func logPlayingClip(_ phase: FeedPlayerPhase) {
        guard phase == .playing, let clip = currentVideo, clip.id != lastLoggedPlayingClipID else { return }
        lastLoggedPlayingClipID = clip.id
        AppLog.logPlaying(clip: clip.id, in: "feed")
    }

    private func applyPlayback(for videos: [FeedVideo], pageIndex: Int) {
        // The sign-in screen the viewer is on the way to covers the feed like a sheet does. Coming back from a system
        // alert or the Apple sign-in sheet would otherwise start the clip, sound and all, behind it.
        guard audioRoute == nil, !isChoosingAudio, commentsRoute == nil, reportRoute == nil, blockRoute == nil,
            !isWaitingForSignIn, !isChoosingCountry
        else {
            playerEngine.pause()
            return
        }
        guard !videos.isEmpty else {
            playerEngine.pause()
            return
        }
        // The engine is asked for a clip only when the page is one, and is told only video posts as neighbours: a photo
        // URL is never loaded as a clip.
        switch FeedPlaybackTarget.target(in: videos, at: pageIndex) {
        case .clip(let url, let neighbors):
            playerEngine.warmURLs(neighbors)
            playerEngine.settle(on: url, prefetchNeighbors: neighbors)
        case .photos(let neighbors):
            playerEngine.warmURLs(neighbors)
            playerEngine.showPhoto(prefetchNeighbors: neighbors)
        case nil:
            // Only an empty feed has no target, and the check above has dealt with it.
            playerEngine.pause()
        }
    }
}

/// Preview-only feed without API.
struct VideoFeedPreviewView: View {
    @State private var currentPageIndex = 0
    @State private var playerEngine = FeedPlayerEngine()
    let videos: [FeedVideo]

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                VerticalPagingFeedScrollView(
                    pages: videos.map { FeedPagerPage(url: $0.streamURL, photoURLs: $0.photoURLs) },
                    currentPageIndex: $currentPageIndex,
                    engine: playerEngine,
                    onPageSettled: { index in
                        guard videos.indices.contains(index) else { return }
                        playerEngine.settle(on: videos[index].streamURL, prefetchNeighbors: [])
                    },
                    onTap: {
                        playerEngine.togglePlayPause()
                    }
                )
            }
        }
        .ignoresSafeArea()
        .background(Color.black)
        .onAppear {
            if let first = videos.first {
                playerEngine.play(url: first.streamURL)
            }
        }
    }
}

#Preview {
    VideoFeedPreviewView(videos: FeedSampleData.videos)
}
