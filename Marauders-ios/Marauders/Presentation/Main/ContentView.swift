//
//  ContentView.swift
//  Marauders
//

import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.moderationViewModel) private var moderation
    @Bindable var router: AppRouter
    let coordinator: AppCoordinator
    @Bindable var feedViewModel: VideoFeedViewModel
    @Bindable var uploadViewModel: UploadVideoViewModel
    @Bindable var authViewModel: AuthViewModel
    @Bindable var profileViewModel: ProfileViewModel
    let reportUserLocation: ReportUserLocationUseCase
    let profileNavigation: ProfileNavigation
    let makeCommentsViewModel: (UUID) -> CommentsViewModel
    let clipLikesViewModel: ClipLikesViewModel
    let followsViewModel: UserFollowsViewModel
    let friendLocationsViewModel: FriendLocationsViewModel
    let languageModelsViewModel: LanguageModelsViewModel
    let accountDeletionViewModel: AccountDeletionViewModel
    let chat: ChatServices
    let pushNotifications: PushNotificationsViewModel
    /// True while the splash is over the app: the feed holds its clip back until the splash is gone.
    var isSplashShowing = false

    @State private var showingSignIn = false
    @State private var signInDismissalID = 0
    @State private var showingDeleteAccount = false
    /// What went wrong with the answer to the question about admins, for its alert.
    @State private var adminConsentError: String?

    /// The symbol a tab draws in the tab bar, given which tab is open.
    private func symbol(_ tab: MainTab) -> String {
        tab.systemImage(isSelected: router.selectedTab == tab)
    }

    var body: some View {
        TabView(selection: $router.selectedTab) {
            VideoFeedView(
                viewModel: feedViewModel,
                isFeedTabSelected: router.selectedTab == .feed,
                isCoveredBySplash: isSplashShowing,
                isSignedIn: authViewModel.isSignedIn,
                onSignIn: { showingSignIn = true },
                signInDismissalID: signInDismissalID,
                onOpenProfile: { router.openPublicProfile(handle: $0) },
                makeCommentsViewModel: AppRuntimeConfiguration.showsComments ? makeCommentsViewModel : nil,
                likesViewModel: clipLikesViewModel,
                followsViewModel: followsViewModel,
                showsChooseAudio: AppRuntimeConfiguration.showsChooseAudio,
                showsMore: AppRuntimeConfiguration.showsMore
            )
            .tabItem {
                Label("Feed", systemImage: symbol(.feed))
                    .symbolsAsNamed()
            }
            .tag(MainTab.feed)

            MapTabView(
                authViewModel: authViewModel,
                feedViewModel: feedViewModel,
                reportUserLocation: reportUserLocation,
                onSignIn: { showingSignIn = true },
                onOpenClipInFeed: { videoID in
                    await coordinator.openClipInFeed(videoID: videoID)
                },
                onOpenProfile: { router.openPublicProfile(handle: $0) },
                friendLocations: friendLocationsViewModel,
                showsClips: AppRuntimeConfiguration.showsMapClips
            )
            .tabItem {
                Label("Map", systemImage: symbol(.map))
                    .symbolsAsNamed()
            }
            .tag(MainTab.map)

            ProfileTabView(
                authViewModel: authViewModel,
                profileViewModel: profileViewModel,
                navigation: profileNavigation,
                path: $router.profilePath,
                onSignIn: { showingSignIn = true }
            )
            .tabItem {
                Label("Profile", systemImage: symbol(.profile))
                    .symbolsAsNamed()
            }
            // How many conversations are unread; none shows no badge.
            .badge(chat.unread.count)
            .tag(MainTab.profile)

            UploadTabView(
                authViewModel: authViewModel,
                uploadViewModel: uploadViewModel,
                onSignIn: { showingSignIn = true }
            )
            .tabItem {
                Label("Upload", systemImage: symbol(.upload))
                    .symbolsAsNamed()
            }
            .tag(MainTab.upload)

            SettingsView(
                languageModels: languageModelsViewModel,
                friendLocations: friendLocationsViewModel,
                isSignedIn: authViewModel.isSignedIn,
                onDeleteAccount: { showingDeleteAccount = true }
            )
            .tabItem {
                Label("Settings", systemImage: symbol(.settings))
                    .symbolsAsNamed()
            }
            .tag(MainTab.settings)

            #if DEBUG
                NavigationStack {
                    DebugLogView()
                }
                .tabItem {
                    Label {
                        Text(verbatim: "Log")
                    } icon: {
                        Image(systemName: symbol(.log))
                    }
                    .symbolsAsNamed()
                }
                .tag(MainTab.log)
            #endif
        }
        .onAppear {
            AppLog.info("app", "Marauders launched")
        }
        // The feed is the first tab, so the saved session is restored here instead of waiting for
        // the viewer to open Map, Upload or Profile.
        .task {
            await savedSessionRestore.run()
        }
        // A launch in the background before the iPhone's first unlock cannot read the saved session, so the
        // foreground asks again.
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await savedSessionRestore.runAgainIfTheSessionWasNotRead() }
        }
        // Whether the viewer shares their location decides whether the app sends it while in use. It is asked again each
        // time the app comes to the foreground: the viewer may have changed it on another device, or the last ask failed.
        .task(id: authViewModel.isSignedIn && scenePhase == .active) {
            guard authViewModel.isSignedIn, scenePhase == .active else { return }
            await friendLocationsViewModel.refresh()
        }
        // A viewer who shares sends their location when the app comes to the foreground, then every few minutes while
        // it stays there. While it is closed, BackgroundLocationMonitor sends it when the iPhone moves.
        .task(id: scenePhase == .active && friendLocationsViewModel.sharing == true) {
            guard scenePhase == .active, friendLocationsViewModel.sharing == true else { return }
            while !Task.isCancelled {
                friendLocationsViewModel.reportLocationIfDue()
                try? await Task.sleep(for: .seconds(ForegroundLocationReporter.interval))
            }
        }
        // The unread count is asked for when the app comes to the foreground signed in, then every minute while it stays
        // there. Nothing runs in the background.
        .task(id: authViewModel.isSignedIn && scenePhase == .active) {
            guard authViewModel.isSignedIn, scenePhase == .active else { return }
            while !Task.isCancelled {
                await chat.unread.refresh()
                try? await Task.sleep(for: ChatRules.unreadPollInterval)
            }
        }
        .onChange(of: authViewModel.isSignedIn) { _, signedIn in
            if signedIn { showingSignIn = false }
            // The profile is dropped on sign-out only; after a sign-in the Profile tab may already be loading the
            // new viewer's.
            if !signedIn { profileViewModel.resetForSessionChange() }
            // What the previous viewer liked and followed is not what the reloaded feed says about the new one.
            clipLikesViewModel.reset()
            followsViewModel.reset()
            // Whom the previous viewer blocked, and the banner they were shown, are not the new viewer's either.
            moderation?.reset()
            friendLocationsViewModel.reset(signedOut: !signedIn)
            // The task above asks the Worker about sharing when the viewer signs in, but it can start before this reset,
            // which then drops its answer and leaves the switches waiting for the next ask: ask again.
            if signedIn { Task { await friendLocationsViewModel.refresh() } }
            // The previous viewer's unread count, unsent messages, drafts and translations, in a task of their own (see
            // `restartForSessionChange`), and the screens they had pushed on the Profile tab.
            chat.restartForSessionChange(signedIn: signedIn)
            router.profilePath = []
            // The feed is reset and loaded again in a task of its own: SwiftUI runs this handler from inside the
            // next write to an observed model, and a reset inside the feed's own write (of `loadState` in
            // `reload()`) left the spinner on for good.
            feedViewModel.restartForSessionChange()
        }
        // Notifications. The viewer is asked once, and this iPhone's token is asked of iOS again at every foreground, only
        // when they are signed in and nothing is in front of the question: the system's question is shown once and a "Don't
        // Allow" is final. The task starts again whenever one of the five facts changes, and the rule is checked inside it.
        .task(id: pushState) {
            guard pushState.mayAsk else { return }
            await pushNotifications.mainScreenIsReady()
        }
        // iOS hands the token to the app delegate, which drops it in the inbox; it goes to the Worker once someone is signed
        // in. A token that is handed over again, the same one, counts as a new delivery: that is how a put that failed is
        // tried again at the next foreground, and a sign-in puts the token the inbox already holds.
        .task(
            id: PushTokenKey(deliveries: pushNotifications.deviceTokenDeliveries, isSignedIn: authViewModel.isSignedIn)
        ) {
            guard authViewModel.isSignedIn, pushNotifications.deviceToken != nil else { return }
            await pushNotifications.deviceTokenArrived()
        }
        // A tap on a follow notice opens the profile of the person who followed. It waits, parked, until the app is active
        // and the splash and the two sheets this view owns are gone, and it is taken only then, so it opens once. It needs
        // no session: a public profile is public.
        .task(id: PushTapKey(handle: pushNotifications.tappedHandle, state: pushState)) {
            guard pushState.mayOpenTappedProfile, let handle = pushNotifications.takeTappedHandle() else { return }
            router.openPublicProfile(handle: handle)
        }
        .sheet(isPresented: $showingSignIn, onDismiss: { signInDismissalID += 1 }) {
            SignInSheet(authViewModel: authViewModel, onClose: { showingSignIn = false })
        }
        .sheet(item: $router.publicProfileRoute) { route in
            PublicProfileView(
                viewModel: profileNavigation.makePublicProfileViewModel(route.handle),
                navigation: profileNavigation,
                onClose: { router.publicProfileRoute = nil }
            )
        }
        // Presented from here, not from Settings: the session ends when the account is deleted, and Settings' row goes
        // with it, but the confirmation has to stay until the viewer taps Done.
        .sheet(isPresented: $showingDeleteAccount, onDismiss: { accountDeletionViewModel.reset() }) {
            DeleteAccountSheet(
                viewModel: accountDeletionViewModel,
                isTestUser: signedInAsTestUser,
                onClose: { showingDeleteAccount = false }
            )
        }
        // A viewer who shared before admins could see locations is asked once whether they may see theirs, when nothing
        // is in front of the question. Only a button answers it: SwiftUI dismissing the alert by itself changes nothing.
        .alert("Let Marauders admins see your location too?", isPresented: asksAboutAdmins) {
            Button("Allow") { answerAboutAdmins(allow: true) }
            Button("Stop sharing location") { answerAboutAdmins(allow: false) }
        } message: {
            Text(
                "You're sharing your location. If you allow it, Marauders admins see it too, to learn which areas users are in for planning the app and marketing."
            )
        }
        .alert("Couldn't change location sharing", isPresented: showsAdminConsentError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(adminConsentError ?? "")
        }
        // Outside the sheets, so a profile sheet's Message button has it too: it closes the sheet, selects the Profile
        // tab and opens the conversation on that tab's stack.
        .environment(\.openChat, OpenChatAction(open: { router.openChat(handle: $0) }))
    }

    private var asksAboutAdmins: Binding<Bool> {
        Binding(
            get: {
                friendLocationsViewModel.needsAdminConsent && !isSplashShowing && !showingSignIn
                    && !showingDeleteAccount && router.publicProfileRoute == nil
            },
            set: { _ in }
        )
    }

    private var showsAdminConsentError: Binding<Bool> {
        Binding(get: { adminConsentError != nil }, set: { if !$0 { adminConsentError = nil } })
    }

    /// Starts at once, so the view model has taken the question down before SwiftUI looks again.
    private func answerAboutAdmins(allow: Bool) {
        Task.immediate { adminConsentError = await friendLocationsViewModel.answerAdminConsent(allow: allow) }
    }

    /// A test user of the Simulator's sign in has no Apple ID to confirm a deletion with, so a Simulator build offers
    /// it a button of its own. A build for a device has no test users.
    private var signedInAsTestUser: Bool {
        #if DEBUG || targetEnvironment(simulator)
            authViewModel.isSignedInAsTestUser
        #else
            false
        #endif
    }

    private var savedSessionRestore: SavedSessionRestore {
        SavedSessionRestore(authViewModel: authViewModel, friendLocationsViewModel: friendLocationsViewModel)
    }

    /// What decides whether notifications may be asked about and a tapped profile may open (`PushMainScreenState`).
    private var pushState: PushMainScreenState {
        PushMainScreenState(
            isSignedIn: authViewModel.isSignedIn,
            isActive: scenePhase == .active,
            isSplashShowing: isSplashShowing,
            showingSignIn: showingSignIn,
            showingDeleteAccount: showingDeleteAccount
        )
    }
}

/// What starts the task that puts the token on the Worker again: another delivery of a token, or a change of who is signed
/// in.
private struct PushTokenKey: Equatable {
    let deliveries: Int
    let isSignedIn: Bool
}

/// What starts the task that opens a tapped profile again: a tap that arrived, or a change in anything that decides
/// whether it may open.
private struct PushTapKey: Equatable {
    let handle: String?
    let state: PushMainScreenState
}

private extension View {
    /// Draws the symbols in this view as their names say. A tab bar fills every symbol it draws, so the outline that
    /// `MainTab.systemImage` names for a tab that is not open would never show. Asked on the `TabView` this is ignored;
    /// asked on the label inside the tab item it holds (`PresentationSourceRulesTests` checks every tab item has it).
    func symbolsAsNamed() -> some View {
        environment(\.symbolVariants, .none)
    }
}

#Preview {
    let container = AppDependencyContainer()
    ContentView(
        router: container.router,
        coordinator: container.coordinator,
        feedViewModel: container.feedViewModel,
        uploadViewModel: container.uploadViewModel,
        authViewModel: container.authViewModel,
        profileViewModel: container.profileViewModel,
        reportUserLocation: container.reportUserLocation,
        profileNavigation: container.profileNavigation,
        makeCommentsViewModel: { container.makeCommentsViewModel(videoID: $0) },
        clipLikesViewModel: container.clipLikesViewModel,
        followsViewModel: container.followsViewModel,
        friendLocationsViewModel: container.friendLocationsViewModel,
        languageModelsViewModel: container.languageModelsViewModel,
        accountDeletionViewModel: container.accountDeletionViewModel,
        chat: container.chat,
        pushNotifications: container.pushNotifications
    )
    .environment(\.dubbingViewModelFactory, DubbingViewModelFactory(make: { container.makeDubbingViewModel() }))
    .environment(\.listeningLanguageAvailability, container.listeningLanguageAvailability)
    .environment(\.listeningLanguageStore, container.listeningLanguageStore)
    .environment(\.captionTranslation, container.captionTranslation)
    .environment(\.listeningLanguagePicker, container.listeningLanguagePicker)
    .environment(\.videoThumbnailLoader, container.videoThumbnailLoader)
    .environment(\.moderationViewModel, container.moderationViewModel)
    .environment(\.chatUnreadViewModel, container.chat.unread)
}
