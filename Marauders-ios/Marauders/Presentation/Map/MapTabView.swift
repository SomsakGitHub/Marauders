//
//  MapTabView.swift
//  Marauders
//

import SwiftUI

struct MapTabView: View {
    @Bindable var authViewModel: AuthViewModel
    @Bindable var feedViewModel: VideoFeedViewModel
    let onOpenClipInFeed: (UUID) async -> Void
    let onOpenProfile: (String) -> Void
    let friendLocations: FriendLocationsViewModel?
    /// Whether the map shows clip pins (`AppRuntimeConfiguration.showsMapClips`).
    let showsClips: Bool

    let onSignIn: () -> Void

    @State private var mapViewModel: MapViewModel

    init(
        authViewModel: AuthViewModel,
        feedViewModel: VideoFeedViewModel,
        reportUserLocation: ReportUserLocationUseCase? = nil,
        onSignIn: @escaping () -> Void = {},
        onOpenClipInFeed: @escaping (UUID) async -> Void,
        onOpenProfile: @escaping (String) -> Void = { _ in },
        friendLocations: FriendLocationsViewModel? = nil,
        showsClips: Bool = true
    ) {
        self.authViewModel = authViewModel
        self.feedViewModel = feedViewModel
        self.onOpenClipInFeed = onOpenClipInFeed
        self.onOpenProfile = onOpenProfile
        self.friendLocations = friendLocations
        self.showsClips = showsClips
        self.onSignIn = onSignIn
        _mapViewModel = State(initialValue: MapViewModel(reportUserLocation: reportUserLocation))
    }

    var body: some View {
        Group {
            if authViewModel.isCheckingCredential {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if authViewModel.isSignedIn {
                if mapViewModel.canAccessMap {
                    MapView(
                        viewModel: mapViewModel,
                        feedViewModel: feedViewModel,
                        isSignedIn: authViewModel.isSignedIn,
                        onOpenClipInFeed: { videoID in
                            Task { await onOpenClipInFeed(videoID) }
                        },
                        onOpenProfile: onOpenProfile,
                        friendLocations: friendLocations,
                        showsClips: showsClips
                    )
                } else {
                    MapLocationRequiredView(viewModel: mapViewModel, friendLocations: friendLocations)
                }
            } else {
                SignInRequiredView(onSignIn: onSignIn)
                    .accessibilityIdentifier("map.signInRequired")
            }
        }
        .task {
            await authViewModel.restoreSession()
        }
        .task(id: authViewModel.isSignedIn) {
            guard authViewModel.isSignedIn else { return }
            await feedViewModel.loadIfNeeded()
        }
        .onAppear {
            mapViewModel.syncAuthorizationStatusFromSystem()
        }
        .onChange(of: mapViewModel.canAccessMap) { _, canAccess in
            guard canAccess else { return }
            mapViewModel.onMapTabBecameActive()
        }
        // A report or a block made in the clip player closes the player, and the map is what the viewer lands on: it hosts
        // the banner, at the top of the tab, as the map has no navigation bar. With location access off the tab shows
        // `MapLocationRequiredView` instead, which has its own navigation stack and an inline "Map" title: a banner there
        // covers only that title, and it cannot be a landing, since no clip player opens from it.
        .moderationBanner()
    }
}

#Preview {
    let container = AppDependencyContainer()
    MapTabView(
        authViewModel: container.authViewModel,
        feedViewModel: container.feedViewModel,
        reportUserLocation: container.reportUserLocation,
        onOpenClipInFeed: { _ in }
    )
}
