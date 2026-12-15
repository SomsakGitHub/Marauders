//
//  AppCoordinator.swift
//  Marauders
//

import Foundation

/// Application flow orchestration — cross-feature navigation and post-flow side effects.
/// Does not replace ViewModels; handles what spans multiple tabs (e.g. upload → refresh feed → show feed).
@MainActor
final class AppCoordinator {
    let router: AppRouter
    let feedViewModel: VideoFeedViewModel
    let uploadViewModel: UploadVideoViewModel

    init(
        router: AppRouter,
        feedViewModel: VideoFeedViewModel,
        uploadViewModel: UploadVideoViewModel
    ) {
        self.router = router
        self.feedViewModel = feedViewModel
        self.uploadViewModel = uploadViewModel
        uploadViewModel.onUploaded = { [weak self] uploaded in
            await self?.handleUploadCompleted(uploaded: uploaded)
        }
    }

    func loadFeedIfNeeded() async {
        await feedViewModel.loadIfNeeded()
    }

    /// Reloads the feed, which now includes the viewer's own clips, puts the new clip first (a ranked page may not hold
    /// it, or hold it lower down) and brings it into view. A feed that did not load has no list for it to lead. The
    /// filters are cleared first: a new clip put first on a filtered feed would be a post the filter does not allow.
    func handleUploadCompleted(uploaded: FeedVideo? = nil) async {
        await feedViewModel.clearFilters()
        await feedViewModel.reload()
        if let uploaded {
            feedViewModel.placeFirst(uploaded)
            if feedViewModel.videos.first?.id == uploaded.id {
                feedViewModel.requestFocus(on: uploaded.id)
            }
        }
        router.showFeed()
        AppLog.info("app", "coordinator: upload complete → feed tab")
    }

    /// Shows a clip chosen elsewhere (a map pin) in the feed. The filters are cleared first, since the clip may be one
    /// the filter leaves out, and the viewer asked for it.
    func openClipInFeed(videoID: UUID) async {
        await feedViewModel.clearFilters()
        let found = await feedViewModel.ensureVideoLoaded(videoID: videoID)
        if found {
            feedViewModel.requestFocus(on: videoID)
            AppLog.info("app", "coordinator: map clip → feed id=\(videoID.uuidString)")
        } else {
            AppLog.warning("app", "coordinator: map clip not in feed id=\(videoID.uuidString)")
        }
        router.showFeed()
    }
}
