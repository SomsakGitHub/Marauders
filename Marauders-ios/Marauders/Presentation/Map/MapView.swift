//
//  MapView.swift
//  Marauders
//

import MapKit
import SwiftUI
import UIKit

struct MapView: View {
    @Bindable var viewModel: MapViewModel
    @Bindable var feedViewModel: VideoFeedViewModel
    /// Whether the viewer is signed in, for the player's "…".
    let isSignedIn: Bool
    var onOpenClipInFeed: (UUID) -> Void
    var onOpenProfile: (String) -> Void = { _ in }
    /// The viewer's location sharing and the mutual followers it shows. Without it the map has no sharing switch.
    var friendLocations: FriendLocationsViewModel? = nil
    /// Whether the map shows clip pins, the country filter and the "No clips in this area" note. Off, it shows only the
    /// viewer and the mutual followers (`AppRuntimeConfiguration.showsMapClips`).
    var showsClips: Bool = true

    @Environment(\.openURL) private var openURL
    @State private var position = MapCameraPosition.region(Self.defaultRegion)
    @State private var visibleRegion = Self.defaultRegion
    @State private var selectedClip: FeedVideo?
    @State private var profileHandleAfterDismiss: String?
    @State private var isCountryFilterPresented = false
    @State private var searchText = ""
    @State private var isConfirmingSharing = false
    @State private var sharingError: String?
    /// The locate button asked for a location fix: it centers the map on the viewer alone, where a fix that comes as the tab
    /// opens shows the friends too.
    @State private var isLocatingViewer = false
    /// Whether the camera has framed this turn of Everyone: its first list moves the camera, later ones do not.
    @State private var hasFramedEveryone = false
    /// How often the map asks again where mutual followers are while it is on screen.
    private static let friendsRefreshInterval: Duration = .seconds(60)

    /// All clips available on the map, honoring the country filter.
    private var allClips: [FeedVideo] {
        feedViewModel.mapFilteredClips
    }

    /// Clips that fall inside the currently visible map region.
    private var visibleClips: [FeedVideo] {
        MapClipProximity.clips(in: visibleRegion, from: allClips)
    }

    /// Clips that render as pins: visible region narrowed, then the search query.
    private var mapClips: [FeedVideo] {
        MapClipSearch.filter(visibleClips, query: searchText)
    }

    private var clusteredClips: [MapClipCluster] {
        MapClipClustering.clusters(from: mapClips, in: visibleRegion)
    }

    /// The pins the map draws and frames: the friends, and while an admin has Everyone on, the others on its list,
    /// narrowed to the sex the filter button chose.
    private var shownPins: [FriendLocation] {
        FriendSexFilter.friends(friendLocations?.mapPins ?? [], matching: viewModel.sexFilter)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $position) {
                if viewModel.canShowUserOnMap {
                    UserAnnotation()
                }
                if showsClips {
                    ForEach(clusteredClips) { cluster in
                        Annotation("", coordinate: cluster.coordinate) {
                            MapClusterPinView(cluster: cluster) {
                                handleClusterTap(cluster)
                            }
                        }
                    }
                }
                ForEach(shownPins) { friend in
                    Annotation("", coordinate: friend.coordinate) {
                        FriendPinView(friend: friend) {
                            onOpenProfile(friend.handle)
                        }
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic, emphasis: .muted))
            .ignoresSafeArea()
            .onMapCameraChange(frequency: .onEnd) { context in
                visibleRegion = context.region
            }

            topControls
        }
        .overlay(alignment: .bottomTrailing) {
            locateButton
                .padding(.trailing, 16)
                .padding(.bottom, 24)
        }
        // A container, so the controls keep their own identifiers instead of taking this one.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("map.root")
        .onAppear {
            isLocatingViewer = false
            viewModel.onMapTabBecameActive()
        }
        .task(id: "\(feedViewModel.sessionGeneration):\(viewModel.countryFilter ?? "all")") {
            guard showsClips else { return }
            await feedViewModel.loadMapClips(country: viewModel.countryFilter)
        }
        .task {
            // Mutual followers move while the map is open; their iPhones report every few minutes at most.
            guard let friendLocations else { return }
            while !Task.isCancelled {
                await friendLocations.refresh()
                await friendLocations.refreshEveryone()
                try? await Task.sleep(for: Self.friendsRefreshInterval)
            }
        }
        .alert("Share your location?", isPresented: $isConfirmingSharing) {
            Button("Share location") {
                Task { sharingError = await friendLocations?.setSharing(true) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "People you follow who follow you back and share their location too will see where you are, and you'll see where they are. Marauders admins see your location too, to learn which areas users are in for planning the app and marketing. It is sent also while Marauders is closed. You can turn it off any time."
            )
        }
        .alert("Couldn't change location sharing", isPresented: sharingErrorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(sharingError ?? "")
        }
        .onChange(of: searchText) { _, _ in
            guard let region = Self.regionFitting(mapClips) else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                position = .region(region)
            }
        }
        .fullScreenCover(
            item: $selectedClip,
            onDismiss: {
                // A sheet presented while the cover is still leaving is dropped, so the profile waits for the dismissal.
                if let handle = profileHandleAfterDismiss {
                    profileHandleAfterDismiss = nil
                    onOpenProfile(handle)
                }
            }
        ) { clip in
            ClipPlayerView(
                clip: clip,
                userCoordinate: viewModel.userCoordinate,
                onClose: { selectedClip = nil },
                onOpenInFeed: {
                    onOpenClipInFeed(clip.id)
                    selectedClip = nil
                },
                onOpenAuthor: { handle in
                    profileHandleAfterDismiss = handle
                    selectedClip = nil
                },
                isSignedIn: isSignedIn,
                // The map needs nothing from a finished report or block: the container's callbacks already take the clip,
                // or its author, off the pins. The player closes itself.
                onHidden: { _ in }
            )
        }
        .sheet(isPresented: $isCountryFilterPresented) {
            CountryFilterSheet(selection: $viewModel.countryFilter)
        }
        .onChange(of: viewModel.cameraCenterGeneration) { _, _ in
            if isLocatingViewer {
                isLocatingViewer = false
                applyNearMeCamera()
            } else {
                applyOverviewCamera()
            }
        }
        .onChange(of: shownPins) { old, new in
            // The first friends to show, as the map opens, as the viewer turns sharing on or as the sex filter lets
            // some through: bring them into view. While Everyone is on, only its first list moves the camera.
            guard friendLocations?.showsEveryone != true, old.isEmpty, !new.isEmpty else { return }
            applyOverviewCamera()
        }
        .onChange(of: friendLocations?.hasLoadedEveryone) { _, hasLoaded in
            guard hasLoaded == true, !hasFramedEveryone else { return }
            hasFramedEveryone = true
            applyOverviewCamera()
        }
        .onChange(of: friendLocations?.showsEveryone) { _, showsEveryone in
            guard showsEveryone == false else { return }
            hasFramedEveryone = false
            applyOverviewCamera()
        }
        .onChange(of: viewModel.sexFilter) { _, _ in
            // Frame the friends the new choice leaves, or the viewer alone when it leaves none.
            applyOverviewCamera()
        }
        .alert("Location Access Off", isPresented: $viewModel.showLocationDeniedAlert) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    openURL(url)
                }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Turn on location for Marauders in Settings to center the map on you.")
        }
    }

    /// The search pill is currently hidden (kept for later). Flip to `true` to
    /// bring back client-side clip search.
    private static let isSearchVisible = false

    private var topControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if Self.isSearchVisible {
                    MapSearchBar(text: $searchText)
                } else {
                    Spacer()
                }
                if let friendLocations {
                    sharingButton
                    sexFilterMenu
                    if friendLocations.isAdmin {
                        everyoneButton(friendLocations)
                    }
                }
                if showsClips {
                    filtersMenu
                }
            }

            if let friendLocations, friendLocations.showsEveryone {
                everyonePill(friendLocations)
            } else if friendLocations?.sharing == true, friendLocations?.located == false {
                Text("Finding your location…")
                    .floatingStatusPill()
                    .accessibilityIdentifier("map.findingLocation")
            } else if friendLocations?.sharing == true, friendLocations?.friends.isEmpty == true {
                Text("No mutual followers are sharing their location yet")
                    .multilineTextAlignment(.center)
                    .floatingStatusPill()
                    .accessibilityIdentifier("map.friendsEmpty")
            } else if friendLocations?.sharing == true, shownPins.isEmpty {
                // Friends exist (the case above is nobody at all) and the sex filter lets none of them through.
                Text("No friends match this filter")
                    .multilineTextAlignment(.center)
                    .floatingStatusPill()
                    .accessibilityIdentifier("map.friendsNoMatch")
            }

            if showsClips, visibleClips.isEmpty, !allClips.isEmpty {
                Text("No clips in this area")
                    .floatingStatusPill()
                    .accessibilityIdentifier("map.nearMeEmpty")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var filtersMenu: some View {
        Button {
            isCountryFilterPresented = true
        } label: {
            Text(countryFilterMenuFlag)
                .font(.system(size: 24))
                .frame(width: 44, height: 44)
                .floatingChrome(in: Circle())
        }
        .accessibilityLabel("Map filters")
        .accessibilityIdentifier("map.filters")
    }

    /// Off: asks before sharing, since mutual followers will see where the viewer is. On: one tap stops it.
    private var sharingButton: some View {
        let isSharing = friendLocations?.sharing == true
        return Button {
            if isSharing {
                Task { sharingError = await friendLocations?.setSharing(false) }
            } else {
                isConfirmingSharing = true
            }
        } label: {
            HStack(spacing: 6) {
                if friendLocations?.sharing == nil || friendLocations?.isChangingSharing == true {
                    // Not known yet, or a change is on its way: neither on nor off.
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: isSharing ? "location.circle.fill" : "location.circle")
                        .font(.headline)
                        .foregroundStyle(isSharing ? Color.green : Color.primary)
                }
                (isSharing ? Text("Sharing location") : Text("Share location"))
                    .font(.subheadline.weight(.semibold))
                    // `Color.primary`, not the hierarchical `.primary`: inside a Button that one follows the tint and
                    // drew the label blue, as little contrast on the glass capsule as the audit measured.
                    .foregroundStyle(Color.primary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .floatingChrome(
                in: Capsule(),
                edge: isSharing ? Color.green : Color.secondary.opacity(0.3),
                edgeWidth: isSharing ? 1.5 : 0.5)
        }
        .disabled(friendLocations?.sharing == nil || friendLocations?.isChangingSharing == true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isSharing ? Text("Sharing location") : Text("Share location"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("map.shareLocation")
        // A tick when sharing turns on or off, from this button or, a moment later, from the Worker's answer.
        .sensoryFeedback(.selection, trigger: isSharing)
    }

    /// Narrows the friends to one sex: a menu of All, Male, Female and Other, a tick on the current choice, in a round
    /// glass button like the locate button. While a sex is chosen the glyph is filled and the edge is gold, so a map
    /// with no friend left on it says why.
    private var sexFilterMenu: some View {
        let isFiltering = viewModel.sexFilter != nil
        let glyph = isFiltering ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
        return Menu {
            SexFilterItems(
                selection: viewModel.sexFilter, identifierPrefix: "map.sexFilter",
                onSelect: { viewModel.sexFilter = $0 })
        } label: {
            Image(systemName: glyph)
                .font(.headline)
                // `Color.primary`, not the hierarchical `.primary`: in a control that one follows the tint.
                .foregroundStyle(Color.primary)
                // The glyph stops growing at the largest size that is not an accessibility size, as the tab bar does,
                // or it would outgrow its 44-point circle.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .floatingChrome(
                    in: Circle(),
                    edge: isFiltering ? Color.brandGold : Color.brandGold.opacity(0.35),
                    edgeWidth: isFiltering ? 1.5 : 0.5)
        }
        .accessibilityLabel("Filter by sex")
        .accessibilityValue(ProfileSex.filterTitle(viewModel.sexFilter))
        .accessibilityIdentifier("map.sexFilter")
    }

    /// An admin's switch, beside the sex filter: everyone who agreed that admins see their location joins the friends'
    /// pins. While on, the glyph is filled and the edge is gold.
    private func everyoneButton(_ friendLocations: FriendLocationsViewModel) -> some View {
        let isOn = friendLocations.showsEveryone
        return Button {
            Task { await friendLocations.setShowsEveryone(!isOn) }
        } label: {
            Image(systemName: isOn ? "person.3.fill" : "person.3")
                .font(.headline)
                // `Color.primary`, not the hierarchical `.primary`: in a control that one follows the tint.
                .foregroundStyle(Color.primary)
                // As on the sex filter beside it, the glyph stops growing before it outgrows its circle.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .floatingChrome(
                    in: Circle(),
                    edge: isOn ? Color.brandGold : Color.brandGold.opacity(0.35),
                    edgeWidth: isOn ? 1.5 : 0.5)
        }
        .accessibilityLabel("Everyone")
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("map.everyone")
    }

    /// While Everyone is on, the one thing worth saying about the people on the map.
    private func everyonePill(_ friendLocations: FriendLocationsViewModel) -> some View {
        Group {
            if friendLocations.everyoneFailed {
                Text("Couldn't load locations")
            } else if !friendLocations.hasLoadedEveryone {
                ProgressView()
                    .controlSize(.small)
            } else if friendLocations.mapPins.isEmpty {
                Text("No one has agreed yet")
            } else if friendLocations.everyoneTruncated {
                Text("Showing the newest \(friendLocations.everyone.count) people")
            } else {
                Text("People shown: \(shownPins.count)")
            }
        }
        .multilineTextAlignment(.center)
        .floatingStatusPill()
        .accessibilityIdentifier("map.everyoneStatus")
    }

    private var sharingErrorBinding: Binding<Bool> {
        Binding(
            get: { sharingError != nil },
            set: { if !$0 { sharingError = nil } }
        )
    }

    private var countryFilterMenuFlag: String {
        guard let country = viewModel.countryFilter else { return "🌐" }
        return Country.flagEmoji(for: country)
    }

    private var locateButton: some View {
        Button {
            isLocatingViewer = true
            applyNearMeCamera()
            viewModel.currentLocationButtonTapped()
        } label: {
            Image(systemName: "location.fill")
                .font(.headline)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .floatingChrome(in: Circle())
        }
        .accessibilityLabel("Current Location")
        .accessibilityIdentifier("map.currentLocation")
    }

    private func handleClusterTap(_ cluster: MapClipCluster) {
        guard cluster.isCluster else {
            if let clip = cluster.clips.first {
                selectedClip = clip
            }
            return
        }
        let span = MKCoordinateSpan(
            latitudeDelta: max(visibleRegion.span.latitudeDelta * 0.5, 0.004),
            longitudeDelta: max(visibleRegion.span.longitudeDelta * 0.5, 0.004)
        )
        withAnimation(.easeInOut(duration: 0.3)) {
            position = .region(MKCoordinateRegion(center: cluster.coordinate, span: span))
        }
    }

    private func applyNearMeCamera() {
        guard let user = viewModel.userCoordinate else { return }
        position = .region(MapClipProximity.region(centeredOn: user))
    }

    /// The viewer and the friends the map shows in one view, so no friend is off the edge; with no friend to show, the
    /// near-me region.
    private func applyOverviewCamera() {
        guard let user = viewModel.userCoordinate else { return }
        let friends = shownPins.map(\.coordinate)
        guard let region = MapOverviewRegion.region(viewer: user, friends: friends) else {
            applyNearMeCamera()
            return
        }
        position = .region(region)
    }

    private static let defaultRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 13.7563, longitude: 100.5018),
        span: MKCoordinateSpan(latitudeDelta: 0.12, longitudeDelta: 0.12)
    )

    private static func regionFitting(_ clips: [FeedVideo]) -> MKCoordinateRegion? {
        let coordinates = clips.compactMap(\.mapCoordinate)
        guard let first = coordinates.first else { return nil }
        guard coordinates.count > 1 else {
            return MKCoordinateRegion(
                center: first,
                span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
            )
        }

        var minLat = first.latitude
        var maxLat = first.latitude
        var minLon = first.longitude
        var maxLon = first.longitude
        for coordinate in coordinates {
            minLat = min(minLat, coordinate.latitude)
            maxLat = max(maxLat, coordinate.latitude)
            minLon = min(minLon, coordinate.longitude)
            maxLon = max(maxLon, coordinate.longitude)
        }

        let center = CLLocationCoordinate2D(
            latitude: (minLat + maxLat) / 2,
            longitude: (minLon + maxLon) / 2
        )
        let latitudeDelta = max(0.04, (maxLat - minLat) * 1.4)
        let longitudeDelta = max(0.04, (maxLon - minLon) * 1.4)
        return MKCoordinateRegion(
            center: center,
            span: MKCoordinateSpan(latitudeDelta: latitudeDelta, longitudeDelta: longitudeDelta)
        )
    }
}

#Preview {
    let container = AppDependencyContainer()
    MapView(
        viewModel: MapViewModel(),
        feedViewModel: container.feedViewModel,
        isSignedIn: true,
        onOpenClipInFeed: { _ in }
    )
}
