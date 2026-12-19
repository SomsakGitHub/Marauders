//
//  AppRootView.swift
//  Marauders
//

import SwiftUI

struct AppRootView: View {
    @State private var container = AppDependencyContainer()
    @State private var isShowingSplash = true
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        // While location is not allowed the screen that sends the viewer to Settings takes the app's place: no player
        // behind it, nothing heard. The gate sits here, after the update screen (`MaraudersApp`).
        Group {
            if container.launchLocationGate.state == .blocked {
                LocationRequiredView()
            } else {
                ZStack {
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
                        pushNotifications: container.pushNotifications,
                        isSplashShowing: isShowingSplash
                    )
                    .opacity(isShowingSplash ? 0 : 1)

                    if isShowingSplash {
                        SplashView()
                            .transition(.opacity)
                            .zIndex(1)
                    }
                }
            }
        }
        .environment(\.dubbingViewModelFactory, DubbingViewModelFactory(make: { container.makeDubbingViewModel() }))
        .environment(\.listeningLanguageAvailability, container.listeningLanguageAvailability)
        .environment(\.listeningLanguageStore, container.listeningLanguageStore)
        .environment(\.captionTranslation, container.captionTranslation)
        .environment(\.listeningLanguagePicker, container.listeningLanguagePicker)
        .environment(\.videoThumbnailLoader, container.videoThumbnailLoader)
        .environment(\.moderationViewModel, container.moderationViewModel)
        .environment(\.chatUnreadViewModel, container.chat.unread)
        .animation(AppRuntimeConfiguration.isUITesting ? nil : .easeOut(duration: 0.32), value: isShowingSplash)
        .task {
            await presentSplash()
        }
        .task {
            // Once, for the container this view keeps; the containers SwiftUI builds and drops connect nothing.
            await container.connectUploaderRejections()
        }
        .task {
            await container.uploadViewModel.observeUploads()
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            container.uploadViewModel.setAppActive(phase == .active)
            // The first time this asks for the permission; after that it reads it again (and asks again if the system
            // dropped its dialog), so a viewer who allowed location in Settings gets the app back as they return to it.
            if phase == .active {
                container.launchLocationGate.appBecameActive()
            }
        }
        .onChange(of: container.authViewModel.isSignedIn, initial: true) { _, isSignedIn in
            container.uploadViewModel.setSignedIn(isSignedIn)
        }
        .onAppear {
            VideoPlaybackConfigurator.activateAudioSessionIfNeeded()
        }
    }

    /// Takes the splash away once the first feed load is over and the splash has been up for `SplashHold.minimum`,
    /// counted from when it appeared, whether or not the saved clips were restored. UI tests take it away at once.
    private func presentSplash() async {
        let shownAt = ContinuousClock.now
        await container.feedViewModel.awaitInitialLoad()

        if !AppRuntimeConfiguration.isUITesting {
            let remaining = SplashHold.remaining(afterShownFor: ContinuousClock.now - shownAt)
            if remaining > .zero {
                try? await Task.sleep(for: remaining)
            }
        }
        isShowingSplash = false
    }
}

#Preview {
    AppRootView()
}
