//
//  PublicProfileScreen.swift
//  Marauders
//

import SwiftUI

/// What a public profile shows and does: the header with its counts and Follow button, and the clips. The sheet that
/// opens from an author's handle (`PublicProfileView`) wraps it in its own stack, and a profile pushed from a follower
/// list shows it as it is. Another person's profile has a "…" in its toolbar, to report the person or to block them.
struct PublicProfileScreen: View {
    let viewModel: PublicProfileViewModel
    let authViewModel: AuthViewModel

    /// Closes the sheet this profile is shown in, or pops it when it was pushed.
    @Environment(\.dismiss) private var dismiss
    @State private var selectedClip: FeedVideo?
    /// A guest's Follow opens sign-in over the profile, so they are still on it once signed in.
    @State private var showingSignIn = false
    /// Set by a guest's "…" in the clip player: the player closes first, and sign-in opens once it has.
    @State private var signInAfterPlayer = false
    /// The report sheet and the block alert of the profile's menu and of the clip player's.
    @State private var reportRoute: ReportRoute?
    @State private var blockRoute: BlockRoute?

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 2),
        count: 3
    )

    var body: some View {
        Group {
            switch viewModel.state {
            case .idle, .loading:
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let message):
                errorState(message)
            case .loaded:
                content
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let profile = moderatedProfile {
                ToolbarItem(placement: .topBarTrailing) {
                    ModerationMenu(
                        reportTitle: "Report \(profile.handle)",
                        blockHandle: profile.handle,
                        isSignedIn: authViewModel.isSignedIn,
                        onRequireSignIn: { showingSignIn = true },
                        onReport: { openReport(for: profile) },
                        onBlock: { openBlock(for: profile) }
                    ) {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                    .accessibilityIdentifier("publicProfile.more")
                }
            }
        }
        .task {
            await viewModel.loadIfNeeded()
        }
        .fullScreenCover(
            item: $selectedClip,
            onDismiss: {
                // A sheet presented while the cover is still leaving is dropped, so sign-in waits for the dismissal.
                if signInAfterPlayer {
                    signInAfterPlayer = false
                    showingSignIn = true
                }
            }
        ) { clip in
            ClipPlayerView(
                clip: clip,
                onClose: { selectedClip = nil },
                // The viewer's own profile has no Report and no Block, whatever its clips say.
                onHidden: isViewersOwnProfile ? nil : { hidden($0) },
                onRequireSignIn: authViewModel.isSignedIn ? nil : { closePlayerForSignIn() }
            )
        }
        .sheet(isPresented: $showingSignIn) {
            SignInSheet(authViewModel: authViewModel, onClose: { showingSignIn = false })
        }
        // A finished report or block takes a reported clip off the grid, and a person who was reported or blocked takes
        // this screen with them. The feed, the map and the saved copy are the container's. So is the banner: this
        // screen is in the stack of a sheet (`PublicProfileView`) and in the Profile tab's (`ProfileView`), each of which
        // hosts it, and a banner of the screen's own would leave with the screen.
        .moderationPresentations(report: $reportRoute, block: $blockRoute, onHidden: hidden, showsBanner: false)
        .onChange(of: authViewModel.isSignedIn) { _, signedIn in
            if signedIn {
                showingSignIn = false
            } else {
                // A guest cannot report or block, so a sheet or an alert left open has nothing to send.
                reportRoute = nil
                blockRoute = nil
            }
            // Whether the viewer follows this account, or is it, belongs to the session that just began or ended.
            Task { await viewModel.reload() }
        }
    }

    private var isViewersOwnProfile: Bool {
        viewModel.profile?.isViewer == true
    }

    /// The profile the "…" in the toolbar is for: loaded, and another person's.
    private var moderatedProfile: PublicUserProfile? {
        guard case .loaded = viewModel.state, let profile = viewModel.profile, !isViewersOwnProfile else { return nil }
        return profile
    }

    /// Opens the report sheet for the person. They are also the account its "Also block" switch would block.
    private func openReport(for profile: PublicUserProfile) {
        guard reportRoute == nil, blockRoute == nil else { return }
        reportRoute = ReportRoute(target: .user(handle: profile.handle), ownerHandle: profile.handle)
    }

    /// Asks whether to block the person.
    private func openBlock(for profile: PublicUserProfile) {
        guard reportRoute == nil, blockRoute == nil else { return }
        blockRoute = BlockRoute(handle: profile.handle)
    }

    /// A guest's "…" in the clip player: the player closes, and the `onDismiss` of its cover opens sign-in.
    private func closePlayerForSignIn() {
        signInAfterPlayer = true
        selectedClip = nil
    }

    /// What a finished report or block took off this screen: a reported clip leaves the grid, and when the person
    /// themselves were reported or blocked there is nothing left to show, so the screen closes.
    private func hidden(_ effects: [ModerationEffect]) {
        viewModel.apply(effects)
        if effects.hides(account: viewModel.handle) { dismiss() }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                if viewModel.clips.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
        }
        .refreshable {
            await viewModel.reload()
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            AvatarView(
                url: viewModel.profile?.avatarURL,
                handle: viewModel.profile?.handle ?? viewModel.handle,
                size: 76
            )

            Text(viewModel.profile?.handle ?? viewModel.handle)
                .font(.headline)
                .accessibilityIdentifier("publicProfile.handle")

            if let country = viewModel.profile?.country, !country.isEmpty {
                Text("\(Country.flagEmoji(for: country)) \(CountryCatalog.name(for: country))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("publicProfile.country")
            }

            stats

            if viewModel.canFollow {
                followButton
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    /// Following and Followers open their lists; a guest still sees the numbers, and a tap on one asks them to sign in.
    private var stats: some View {
        let handle = viewModel.profile?.handle ?? viewModel.handle
        return HStack(spacing: 24) {
            if let following = viewModel.profile?.followingCount {
                ProfileCountLink(
                    count: following,
                    label: "Following",
                    route: .followList(handle: handle, kind: .following),
                    isSignedIn: authViewModel.isSignedIn,
                    onSignInRequired: { showingSignIn = true }
                )
                .accessibilityIdentifier("publicProfile.followingCount")
            }
            if let followers = viewModel.followerCount {
                ProfileCountLink(
                    count: followers,
                    label: "Followers",
                    route: .followList(handle: handle, kind: .followers),
                    isSignedIn: authViewModel.isSignedIn,
                    onSignInRequired: { showingSignIn = true }
                )
                .accessibilityIdentifier("publicProfile.followerCount")
            }
            ProfileStat(count: viewModel.profile?.videoCount ?? 0, label: "Clips")
                .accessibilityIdentifier("publicProfile.clipCount")
        }
    }

    /// Red Follow as on TikTok; once followed it turns grey, and tapping it again stops following.
    private var followButton: some View {
        FollowButton(following: viewModel.isFollowing, minWidth: 140) {
            guard authViewModel.isSignedIn else { showingSignIn = true; return }
            viewModel.toggleFollow()
        }
        .accessibilityIdentifier("publicProfile.follow")
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(viewModel.clips) { clip in
                Button {
                    selectedClip = clip
                } label: {
                    ProfileClipThumbnail(clip: clip)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("publicProfile.clip")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.stack.badge.person.crop")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("No clips yet")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Try Again") {
                Task { await viewModel.reload() }
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("publicProfile.retry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
