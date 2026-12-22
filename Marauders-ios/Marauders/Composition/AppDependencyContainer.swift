//
//  AppDependencyContainer.swift
//  Marauders
//

import Foundation
import MaraudersAuth
import MaraudersAuthData
import UIKit

/// Composition root — wires Domain use cases to Data implementations (Clean Architecture).
@MainActor
final class AppDependencyContainer {
    let router = AppRouter()
    let coordinator: AppCoordinator

    let feedViewModel: VideoFeedViewModel
    /// The launch gate: asks for the viewer's location when the app opens and holds the app until it is allowed
    /// (docs/adr/023-launch-location-gate.md). `AppRootView` shows the block screen from its state and refreshes it when the
    /// app becomes active; the feed's first load waits for its answer.
    let launchLocationGate: LaunchLocationGate
    let uploadViewModel: UploadVideoViewModel
    let authViewModel: AuthViewModel
    let profileViewModel: ProfileViewModel
    let reportUserLocation: ReportUserLocationUseCase
    let clipLikesViewModel: ClipLikesViewModel
    /// Deletes the viewer's own account: Settings opens it and `ContentView` presents it.
    let accountDeletionViewModel: AccountDeletionViewModel
    /// The viewer's reports and blocks, and the banner that tells them what happened. `AppRootView` puts it in the
    /// environment.
    let moderationViewModel: ModerationViewModel
    /// The accounts the viewer has blocked since the app opened: the one set `moderationViewModel` writes, which the
    /// screens that list people read.
    let blockedHandles: BlockedHandles
    let followsViewModel: UserFollowsViewModel
    let friendLocationsViewModel: FriendLocationsViewModel
    /// The saved AI audio that viewers share, which every clip player's dubbing view model reads and writes. It is not
    /// behind `transport`, so a 401 on its routes does not end the session; it does trade a token the Worker rejected
    /// for a new one, like every client that sends the session's token.
    private let dubbedAudioCache: any DubbedAudioCaching
    /// The on-device engines that find a clip's language, write its speech down and read the translation aloud.
    private let dubbingServices = DubbingServices.onDevice()
    /// What this iPhone has found out about the language of each clip, which the listening store reads and every
    /// dubbing view model writes.
    let detectedLanguageMemo: DetectedLanguageMemo
    /// The viewer's listening language, which every screen that offers AI audio reads. `AppRootView` puts it in the
    /// environment.
    let listeningLanguageStore: ListeningLanguageStore
    /// The view model of the listening-language picker, which Settings, the feed and the clip player share.
    /// `AppRootView` puts it in the environment.
    let listeningLanguagePicker: ListeningLanguagePickerViewModel
    /// Whether the viewer said "Not now" to the language detection model during this run of the app.
    let languageDetectionConsent: LanguageDetectionConsent
    /// Which saved AI audio this iPhone has reported.
    let dubbedAudioReportMemory: DubbedAudioReportMemory
    /// The thumbnails of the map's pins and the profile's grid. `AppRootView` puts it in the environment.
    let videoThumbnailLoader: VideoThumbnailLoader
    /// The Settings screen's list of on-device language models and how far each download has got.
    let languageModelsViewModel: LanguageModelsViewModel
    /// Which listening languages this iPhone cannot serve, which `AppRootView` puts in the environment for the picker.
    let listeningLanguageAvailability: any ListeningLanguageAvailability = SystemListeningLanguageAvailability()
    private let feedRepository: FeedRepository
    private let videoExporter: VideoExporting
    private let profileRepository: UserProfileRepository
    private let commentRepository: CommentRepository
    private let followListRepository: FollowListRepository
    /// The unread count, the outbox, the translations, the reading language and the voice services that every chat screen
    /// shares. `AppRootView` hands them to the app shell and puts the unread count in the environment.
    let chat: ChatServices
    /// Asks the viewer about notifications, puts this iPhone's token on the Worker and holds the tap that opens a profile.
    /// `ContentView` drives it.
    let pushNotifications: PushNotificationsViewModel
    /// What this iPhone translated of the clips' captions, one model for the feed and the full-screen player, so a clip
    /// translated in one is translated in the other. `AppRootView` puts it in the environment.
    let captionTranslation: CaptionTranslationModel
    private let chatRepository: ChatRepository
    /// What the voice services of `chat` run on: the iPhone's own recorder, transcriber, player, speaker and voices
    /// outside UI tests, and the doubles inside. A test reads it to tell which.
    let chatVoiceDevices: ChatVoiceDevices
    /// The uploader this container talks to; none under UI tests, whose uploader never uploads.
    private let backgroundUploader: BackgroundClipUploader?

    init(
        feedRepository: FeedRepository? = nil,
        videoExporter: VideoExporting? = nil,
        profileRepository: UserProfileRepository? = nil,
        commentRepository: CommentRepository? = nil,
        clipLikeRepository: ClipLikeRepository? = nil,
        userFollowRepository: UserFollowRepository? = nil,
        locationSharingRepository: LocationSharingRepository? = nil,
        followListRepository: FollowListRepository? = nil,
        accountDeletionRepository: AccountDeletionRepository? = nil,
        reportRepository: ReportRepository? = nil,
        userBlockRepository: UserBlockRepository? = nil,
        pushDeviceRepository: PushDeviceRepository? = nil,
        pushSystem: PushDeviceSystem? = nil,
        pushEvents: PushEvents = .shared,
        chatRepository: (ChatRepository & ChatVoiceRepository)? = nil,
        chatVoiceDevices: ChatVoiceDevices? = nil,
        chatVoiceCache: ChatVoiceCache? = nil,
        chatTranslationEngine: (any ChatTranslationEngine)? = nil,
        sessionStores: (
            session: AuthSessionStore, accessToken: APIAccessTokenStore, refreshToken: APIRefreshTokenStore
        )? = nil,
        clipUploader: BackgroundClipUploader? = nil,
        launchLocationGate: LaunchLocationGate? = nil,
        viewerDefaults: UserDefaults = .standard
    ) {
        let uiTestFeedMode = Self.uiTestFeedMode()
        // The viewer's own choices and what this iPhone has learned about clips, which the screens and the dubbing view
        // models share. A test hands its own defaults, so it never writes into the ones the whole test run shares.
        let detectedLanguageMemo = DetectedLanguageMemo.forApp(defaults: viewerDefaults)
        let listeningLanguageStore = ListeningLanguageStore.forApp(defaults: viewerDefaults, memo: detectedLanguageMemo)
        self.detectedLanguageMemo = detectedLanguageMemo
        self.listeningLanguageStore = listeningLanguageStore
        listeningLanguagePicker = ListeningLanguagePickerViewModel(store: listeningLanguageStore)
        languageDetectionConsent = LanguageDetectionConsent()
        dubbedAudioReportMemory = DubbedAudioReportMemory.forApp(defaults: viewerDefaults)
        // The UI tests draw the photos of their photo post (`UITEST_PHOTO_POST`) instead of downloading them.
        let photoData: @Sendable (URL) async throws -> Data =
            AppRuntimeConfiguration.isUITesting
            ? { @Sendable url in try UITestPhotoFixture.data(for: url) } : VideoThumbnailLoader.downloadPhoto
        videoThumbnailLoader = VideoThumbnailLoader(photoData: photoData)
        languageModelsViewModel = LanguageModelsViewModel(
            manager: AppleLanguageModelManager(), listening: listeningLanguageStore)
        let sessionStore: AuthSessionStore
        let tokenStore: APIAccessTokenStore
        let refreshTokenStore: APIRefreshTokenStore
        let baseTransport: HTTPClient
        let refresher: any TokenRefreshing
        let usesRejectedUITestSession = UITestRejectedSession.isRequested
        if usesRejectedUITestSession {
            let rejectedSession = UITestRejectedSession()
            sessionStore = rejectedSession
            tokenStore = rejectedSession
            refreshTokenStore = rejectedSession
            baseTransport = UITestRejectingHTTPClient()
            // Over the same in-memory stores: no refresh token in them, so the 401 ends the session.
            refresher = TokenRefresher(
                accessTokenStore: rejectedSession, refreshTokenStore: rejectedSession, authAPI: AuthAPIClient())
        } else if let sessionStores {
            // A test's own stores, which it can read back, in place of the Keychain the whole test run shares.
            sessionStore = sessionStores.session
            tokenStore = sessionStores.accessToken
            refreshTokenStore = sessionStores.refreshToken
            baseTransport = URLSessionHTTPClient()
            refresher = TokenRefresher(
                accessTokenStore: sessionStores.accessToken, refreshTokenStore: sessionStores.refreshToken,
                authAPI: AuthAPIClient())
        } else {
            sessionStore = KeychainAuthSessionStore()
            tokenStore = KeychainAPIAccessTokenStore()
            refreshTokenStore = KeychainAPIRefreshTokenStore()
            baseTransport = URLSessionHTTPClient()
            refresher = Self.tokenRefresher
        }
        dubbedAudioCache = DubbedAudioCacheClient(
            client: APITransportComposition.quiet(base: URLSessionHTTPClient(), refresher: Self.tokenRefresher))
        #if DEBUG || targetEnvironment(simulator)
            let devAuth: (any DevAuthExchanging)? = DevAuthAPIClient()
        #else
            let devAuth: (any DevAuthExchanging)? = nil
        #endif
        let authViewModel = AuthViewModel(
            sessionStore: sessionStore, tokenStore: tokenStore, refreshTokenStore: refreshTokenStore,
            authAPI: AuthAPIClient(), devAuth: devAuth, signsInAsTestUserOnSimulator: true)
        let apiAuthorization = SessionAPIAuthorization(tokenStore: tokenStore)
        // Every API client talks through this one, so the Worker answering 401 to a request that carried the session's
        // token ends the session in one place, AuthViewModel, instead of in each client and screen.
        let reportRejected: @Sendable (String) async -> Void = { accessToken in
            await authViewModel.handleRejectedAccessToken(accessToken)
        }
        // A 401 goes to the refresh layer first, which trades the token for a new one and sends the request again.
        // Only a session that cannot be saved reaches the reporter as a 401. Reads are repeated on a transient failure
        // below both, so a 401 is never retried.
        let transport = APITransportComposition.api(
            base: baseTransport, refresher: refresher, reportRejected: reportRejected)
        // The feed repeats its own reads (FeedAPIClient), so it gets no second layer of retries.
        let feedTransport = APITransportComposition.feed(
            base: baseTransport, refresher: refresher, reportRejected: reportRejected)

        if let feedRepository {
            self.feedRepository = feedRepository
        } else if AppRuntimeConfiguration.isUITesting {
            self.feedRepository = UITestFeedRepository(mode: uiTestFeedMode)
        } else {
            self.feedRepository = DefaultFeedRepository(
                apiClient: FeedAPIClient(
                    client: feedTransport,
                    authorization: apiAuthorization
                ))
        }

        self.videoExporter = videoExporter ?? DefaultVideoExporter()

        self.reportUserLocation = ReportUserLocationUseCase(
            repository: DefaultUserLocationRepository(
                apiClient: UserLocationAPIClient(client: transport, authorization: apiAuthorization)
            )
        )

        // Building the gate asks nothing: it asks for the permission when `AppRootView` first refreshes it, so a container a
        // test, a preview or SwiftUI builds and drops never prompts. The feed's first load waits for its answer.
        let gate = launchLocationGate ?? LaunchLocationGate()
        self.launchLocationGate = gate
        let fetchFeed = FetchFeedUseCase(repository: self.feedRepository)
        feedViewModel = VideoFeedViewModel(
            fetchFeed: fetchFeed,
            startupCache: AppRuntimeConfiguration.isUITesting || feedRepository != nil ? nil : FeedStartupCache.shared,
            launchPosition: { [gate] in await gate.position() }
        )

        // The Upload tab, a sign out and a sign in all talk to the one process-wide uploader (a test hands its own). UI
        // tests get one that never uploads, and never touch the real one, whose session would meet the system.
        let backgroundUploader = AppRuntimeConfiguration.isUITesting ? nil : (clipUploader ?? Self.clipUploader)
        self.backgroundUploader = backgroundUploader
        let uploader: any ClipUploading = backgroundUploader ?? IdleClipUploader()
        let uploads = ClipUploadUseCases(uploader: uploader)

        let prepare = PrepareVideoForUploadUseCase(exporter: self.videoExporter)
        uploadViewModel = UploadVideoViewModel(
            prepareVideo: prepare,
            uploads: uploads,
            videoLocationReader: AVAssetVideoLocationReader(),
            audioInspector: FastClipAudioInspector(),
            preparePhotos: PreparePhotosForUploadUseCase(preparer: ImageIOPhotoPreparer())
        )
        if AppRuntimeConfiguration.startsWithPickedPhotos {
            // The UI tests' form starts with the three fixture photos, prepared by the real preparer.
            let uploadViewModel = uploadViewModel
            Task {
                await uploadViewModel.addPhotos {
                    .init(urls: (try? UITestPhotoFixture.writeSourceFiles()) ?? [], unreadableCount: 0)
                }
            }
        }
        self.authViewModel = authViewModel

        // UI tests share one in-memory set of follows between the follow button and the profiles that report them.
        let uiTestFollows = UITestUserFollowRepository()
        let resolveUserFollowRepository: UserFollowRepository
        if let userFollowRepository {
            resolveUserFollowRepository = userFollowRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            resolveUserFollowRepository = uiTestFollows
        } else {
            resolveUserFollowRepository = DefaultUserFollowRepository(
                apiClient: FollowsAPIClient(client: transport, authorization: apiAuthorization)
            )
        }
        followsViewModel = UserFollowsViewModel(
            setFollow: SetUserFollowUseCase(repository: resolveUserFollowRepository))

        let resolveLocationSharingRepository: LocationSharingRepository
        if let locationSharingRepository {
            resolveLocationSharingRepository = locationSharingRepository
        } else if AppRuntimeConfiguration.isUITesting {
            // The rejected-session UI tests too: the check at launch would end their session before what they test.
            resolveLocationSharingRepository = UITestLocationSharingRepository(
                follows: uiTestFollows,
                friendIsFarAway: AppRuntimeConfiguration.uiTestFriendIsFarAway,
                friendIsStale: AppRuntimeConfiguration.uiTestFriendIsStale,
                isAdmin: AppRuntimeConfiguration.uiTestViewerIsAdmin,
                asksAdminConsent: AppRuntimeConfiguration.uiTestAdminConsentNeeded)
        } else {
            resolveLocationSharingRepository = DefaultLocationSharingRepository(
                apiClient: LocationSharingAPIClient(client: transport, authorization: apiAuthorization)
            )
        }
        // A sign out first switches the viewer's location sharing off on the Worker, which needs the token it is about to
        // clear. Set here, not in the initializer: the repository talks through the transport, which reports back to it.
        authViewModel.stopSharingOnSignOut = StopLocationSharingOnSignOutUseCase(
            repository: resolveLocationSharingRepository)
        // This iPhone's push notifications. One repository and one system serve what asks and registers and what takes the
        // token back at sign out, so what one writes the other reads. A sign out removes the token while the session still
        // works, and the hook must exist before the first `restoreSession()`, which may find the session ended and have the
        // phone forget what it registered: both are set here, beside the sharing hook.
        let resolvePushDeviceRepository: PushDeviceRepository
        if let pushDeviceRepository {
            resolvePushDeviceRepository = pushDeviceRepository
        } else if AppRuntimeConfiguration.isUITesting {
            // Nothing is registered anywhere under UI tests, the rejected-session ones included.
            resolvePushDeviceRepository = UITestPushDeviceRepository()
        } else {
            resolvePushDeviceRepository = DefaultPushDeviceRepository(
                apiClient: PushDeviceAPIClient(client: transport, authorization: apiAuthorization)
            )
        }
        // Building it calls nothing of iOS: the system's question and the token request wait for the rules to ask.
        let resolvePushSystem: PushDeviceSystem = pushSystem ?? PushRegistrar(defaults: viewerDefaults)
        authViewModel.removePushDeviceOnSignOut = UnregisterPushDeviceOnSignOutUseCase(
            repository: resolvePushDeviceRepository, system: resolvePushSystem)
        pushNotifications = PushNotificationsViewModel(
            events: pushEvents,
            register: RegisterPushDeviceUseCase(
                repository: resolvePushDeviceRepository, system: resolvePushSystem,
                // Read from the saved session each time it is needed, never once here: nobody signed in is nil. Apple's user
                // id is hashed on the way, so the id itself reaches neither the registration nor a log.
                accountKey: {
                    guard case .value(let userID) = sessionStore.readUserID() else { return nil }
                    return PushRegistrar.accountKey(forUserID: userID)
                }
            ))
        // A sign out drops the viewer's pending upload; a sign in has the uploader check it against the account that
        // signed in. Presentation cannot name the uploader, so they come here as use cases.
        authViewModel.discardUploadOnSignOut = uploads.discard
        authViewModel.checkUploadOnSignIn = uploads.reconcile
        friendLocationsViewModel = FriendLocationsViewModel(
            loadFriends: LoadFriendLocationsUseCase(repository: resolveLocationSharingRepository),
            setSharing: SetLocationSharingUseCase(repository: resolveLocationSharingRepository),
            loadEveryone: LoadEveryoneLocationsUseCase(repository: resolveLocationSharingRepository),
            // UI tests have no location to send; the map there uses a fixed one.
            reporter: AppRuntimeConfiguration.isUITesting
                ? nil : ForegroundLocationReporter(report: reportUserLocation),
            backgroundMonitor: AppRuntimeConfiguration.isUITesting ? nil : Self.backgroundLocationMonitor
        )

        let resolveProfileRepository: UserProfileRepository
        if let profileRepository {
            resolveProfileRepository = profileRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            resolveProfileRepository = UITestUserProfileRepository(follows: uiTestFollows)
        } else {
            resolveProfileRepository = DefaultUserProfileRepository(
                apiClient: UserProfileAPIClient(client: transport, authorization: apiAuthorization)
            )
        }
        self.profileRepository = resolveProfileRepository
        profileViewModel = ProfileViewModel(
            loadProfile: LoadUserProfileUseCase(repository: resolveProfileRepository),
            deleteClip: DeleteUserClipUseCase(repository: resolveProfileRepository),
            updateHandle: UpdateUserHandleUseCase(repository: resolveProfileRepository),
            updateAvatar: UpdateAvatarUseCase(
                repository: resolveProfileRepository,
                imagePreparer: DefaultAvatarImagePreparer()
            ),
            setReadyForSex: SetReadyForSexUseCase(repository: resolveProfileRepository),
            setSex: SetSexUseCase(repository: resolveProfileRepository)
        )

        if let commentRepository {
            self.commentRepository = commentRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            self.commentRepository = UITestCommentRepository()
        } else {
            self.commentRepository = DefaultCommentRepository(
                apiClient: CommentsAPIClient(client: transport, authorization: apiAuthorization)
            )
        }

        if let followListRepository {
            self.followListRepository = followListRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            self.followListRepository = UITestFollowListRepository(follows: uiTestFollows)
        } else {
            self.followListRepository = DefaultFollowListRepository(
                apiClient: FollowListAPIClient(client: transport, authorization: apiAuthorization)
            )
        }

        let resolveClipLikeRepository: ClipLikeRepository
        if let clipLikeRepository {
            resolveClipLikeRepository = clipLikeRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            resolveClipLikeRepository = UITestClipLikeRepository()
        } else {
            resolveClipLikeRepository = DefaultClipLikeRepository(
                apiClient: LikesAPIClient(client: transport, authorization: apiAuthorization)
            )
        }
        clipLikesViewModel = ClipLikesViewModel(setLike: SetClipLikeUseCase(repository: resolveClipLikeRepository))

        let resolveAccountDeletionRepository: AccountDeletionRepository
        if let accountDeletionRepository {
            resolveAccountDeletionRepository = accountDeletionRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            // `UITEST_ACCOUNT_DELETION_FAILS` makes the deletion answer that it could not finish.
            resolveAccountDeletionRepository = UITestAccountDeletionRepository(
                fails: ProcessInfo.processInfo.arguments.contains("UITEST_ACCOUNT_DELETION_FAILS"))
        } else {
            resolveAccountDeletionRepository = DefaultAccountDeletionRepository(
                apiClient: AccountDeletionAPIClient(client: transport, authorization: apiAuthorization)
            )
        }
        accountDeletionViewModel = AccountDeletionViewModel(
            deleteAccount: DeleteAccountUseCase(
                repository: resolveAccountDeletionRepository,
                // The feed's own condition: a UI test, or a test that handed its own feed, has no saved feed to clear.
                feedCache: AppRuntimeConfiguration.isUITesting || feedRepository != nil
                    ? nil : FeedStartupCache.shared
            ))

        let resolveReportRepository: ReportRepository
        if let reportRepository {
            resolveReportRepository = reportRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            // `UITEST_REPORT_FAILS_ONCE` makes the first report fail like an unreachable Worker, so a test can see the
            // sheet's error and send the same report again.
            resolveReportRepository = UITestReportRepository(
                failsOnce: ProcessInfo.processInfo.arguments.contains("UITEST_REPORT_FAILS_ONCE"))
        } else {
            resolveReportRepository = DefaultReportRepository(
                apiClient: ModerationAPIClient(client: transport, authorization: apiAuthorization)
            )
        }

        let resolveUserBlockRepository: UserBlockRepository
        if let userBlockRepository {
            resolveUserBlockRepository = userBlockRepository
        } else if AppRuntimeConfiguration.isUITesting, !usesRejectedUITestSession {
            resolveUserBlockRepository = UITestUserBlockRepository()
        } else {
            resolveUserBlockRepository = DefaultUserBlockRepository(
                apiClient: ModerationAPIClient(client: transport, authorization: apiAuthorization)
            )
        }

        let blockedHandles = BlockedHandles()
        self.blockedHandles = blockedHandles
        moderationViewModel = ModerationViewModel(
            report: ReportContentUseCase(repository: resolveReportRepository),
            setBlock: SetUserBlockUseCase(repository: resolveUserBlockRepository),
            loadBlocked: LoadBlockedAccountsUseCase(repository: resolveUserBlockRepository),
            blocked: blockedHandles
        )

        // One object serves both halves of chat, text and voice, so every case has a voice repository too.
        let resolveChatRepository: ChatRepository & ChatVoiceRepository
        if let chatRepository {
            resolveChatRepository = chatRepository
        } else if AppRuntimeConfiguration.isUITesting {
            // The rejected-session UI tests too: the unread check at launch would end their session before what they
            // test. `UITEST_CHAT_SEND_FAILS_ONCE` makes the first send, text or voice, fail, so a test can see a message
            // that was not sent and send it again. `UITEST_CHAT_VOICE_SEED` adds two voice messages to `@friend`.
            resolveChatRepository = UITestChatRepository(arguments: ProcessInfo.processInfo.arguments)
        } else {
            resolveChatRepository = DefaultChatRepository(
                apiClient: ChatAPIClient(client: transport, authorization: apiAuthorization))
        }
        self.chatRepository = resolveChatRepository
        // The simulator cannot translate, so UI tests get an engine that answers by itself, and finds the language too.
        // A unit test hands its own engine for the same reason: the real one cannot place a short text there.
        let chatTranslation =
            AppRuntimeConfiguration.isUITesting
            ? ChatTranslationModel(engine: UITestChatTranslationEngine(), detectsThroughEngine: true)
            : ChatTranslationModel(engine: chatTranslationEngine ?? AppleChatTranslationEngine())
        // The captions translate with the same engines, in a model of their own: their results are kept per clip.
        let captionEngine: any ChatTranslationEngine =
            AppRuntimeConfiguration.isUITesting ? UITestChatTranslationEngine() : AppleChatTranslationEngine()
        captionTranslation = CaptionTranslationModel(engine: captionEngine)
        // The voice chat's one cache and one set of devices for the whole session. The outbox moves the recording of a
        // sent voice message into this cache, and the playback reads from it: two caches would send the sender's own
        // message to be downloaded again.
        let voiceDevices = chatVoiceDevices ?? ChatVoiceComposition.makeDevices()
        self.chatVoiceDevices = voiceDevices
        let voiceCache = chatVoiceCache ?? ChatVoiceCache()
        let outbox = ChatOutbox(
            send: SendChatMessageUseCase(repository: resolveChatRepository),
            sendVoice: SendChatVoiceMessageUseCase(repository: resolveChatRepository),
            voiceFiles: voiceCache)
        // The one listening store the rest of the app reads: a viewer who never chose a chat language reads chat in the
        // language they listen in.
        let chatReading = ChatReadingLanguageStore.forApp(defaults: viewerDefaults, listening: listeningLanguageStore)
        let chat = ChatServices(
            unread: ChatUnreadViewModel(load: LoadChatUnreadCountUseCase(repository: resolveChatRepository)),
            outbox: outbox,
            translation: chatTranslation,
            reading: chatReading,
            voice: ChatVoiceComposition.makeServices(
                devices: voiceDevices, cache: voiceCache, repository: resolveChatRepository, outbox: outbox,
                reading: chatReading,
                spokenLanguage: ChatVoiceComposition.makeSpokenLanguageStore(defaults: viewerDefaults)))
        self.chat = chat

        coordinator = AppCoordinator(
            router: router,
            feedViewModel: feedViewModel,
            uploadViewModel: uploadViewModel
        )

        profileViewModel.onHandleChanged = { [weak feedViewModel] oldHandle, newHandle in
            feedViewModel?.replaceAuthorName(from: oldHandle, to: newHandle)
        }
        profileViewModel.onAvatarChanged = { [weak feedViewModel] url, handle in
            feedViewModel?.applyAuthorAvatar(url: url, for: handle)
        }
        profileViewModel.onClipDeleted = { [weak feedViewModel] clipID in
            Task { @MainActor in await feedViewModel?.removeClip(id: clipID) }
        }
        // A report or a block takes the clip, or the person, off the screens that already show them. What lives as long
        // as the app is wired here: the feed, its saved copy and the map. A comment list and a profile's grid live with
        // their screen.
        moderationViewModel.onClipHidden = { [weak feedViewModel] clipID in
            Task { @MainActor in await feedViewModel?.removeClip(id: clipID) }
        }
        moderationViewModel.onAccountBlocked = { [weak feedViewModel, weak friendLocationsViewModel] handle in
            Task { @MainActor in
                // The pin first: forgetting the clips' files waits for the disk.
                friendLocationsViewModel?.removeFriend(handle: handle)
                await feedViewModel?.removeClips(byAuthor: handle)
            }
            // What the viewer had not sent them goes, and the count no longer counts their conversation. The inbox
            // hides their row by itself, through the blocked handles.
            chat.outbox.discard(handle: handle)
            Task { await chat.unread.refresh() }
        }
        followsViewModel.onViewerFollowingCountChange = { [weak profileViewModel] count in
            profileViewModel?.applyFollowingCount(count)
        }
        // The Worker has deleted the account: the viewer's session ends on the phone too, with no further call to it.
        accountDeletionViewModel.onAccountDeleted = { [weak authViewModel] in
            await authViewModel?.finishAccountDeletion()
        }
    }

    /// The one refresher of the process. Every transport asks this one, the monitor that runs while the app is closed
    /// included, because a refresh token is single use: two refreshers in one process could spend it twice and end the
    /// session they were meant to keep. It reads and writes the Keychain, where the session is kept.
    static let tokenRefresher = TokenRefresher(
        accessTokenStore: KeychainAPIAccessTokenStore(),
        refreshTokenStore: KeychainAPIRefreshTokenStore(),
        authAPI: AuthAPIClient()
    )

    /// The one monitor that sends the viewer's location while the app is closed. `MaraudersApp` starts it at launch,
    /// before any container exists (iOS may launch the app in the background just to hand over a location), so it
    /// reaches the Worker on its own: a 401 that a refresh cannot heal stops it instead of ending the session, which
    /// the next launch's own requests do. A day-old token is healed, so it keeps sending past its first day.
    static let backgroundLocationMonitor = BackgroundLocationMonitor(
        report: ReportUserLocationUseCase(
            repository: DefaultUserLocationRepository(
                apiClient: UserLocationAPIClient(
                    client: APITransportComposition.quiet(base: URLSessionHTTPClient(), refresher: tokenRefresher),
                    authorization: SessionAPIAuthorization(tokenStore: KeychainAPIAccessTokenStore())
                )
            )
        )
    )

    /// The one uploader of the process. `MaraudersApp` creates it at launch, before any container exists, because it
    /// makes the background session: the system relaunches the app to tell it how an upload ended, and finds the
    /// session by its identifier. It never needs a container or a screen, so an upload ends with the app closed.
    static let clipUploader: BackgroundClipUploader = makeClipUploader()

    private static func makeClipUploader() -> BackgroundClipUploader {
        let store = UploadRecordStore(directory: UploadRecordStore.standardDirectory)
        return BackgroundClipUploader(
            store: store,
            stager: UploadBodyStager(store: store),
            session: SystemBackgroundUploadSession(),
            accessTokens: KeychainAPIAccessTokenStore(),
            refresher: tokenRefresher,
            resolver: IdempotentReplayResolver(
                client: APITransportComposition.quiet(base: URLSessionHTTPClient(), refresher: tokenRefresher)),
            // A task created while the app is not active does not start until it is (measured on the phone), so a 401
            // healed in the background is not sent again at once: the upload fails as interrupted, to try again.
            policy: UploadPolicy(resubmitsWhileInBackground: false),
            isAppActive: { await MainActor.run { UIApplication.shared.applicationState == .active } }
        )
    }

    /// Has the uploader report a token the Worker rejected for good to this container's viewer, which ends the session,
    /// as it does for every other client. `AppRootView` calls it once, for the container it keeps: SwiftUI builds a
    /// container for every new root view and drops all but the first, so building one connects nothing. Weak: the
    /// uploader outlives every container. Nothing to connect under UI tests, whose uploader never uploads.
    func connectUploaderRejections() async {
        guard let backgroundUploader else { return }
        await backgroundUploader.setRejectionReporter { [weak authViewModel] accessToken in
            await authViewModel?.handleRejectedAccessToken(accessToken)
        }
    }

    func makePublicProfileViewModel(handle: String) -> PublicProfileViewModel {
        PublicProfileViewModel(
            handle: handle,
            loadProfile: LoadPublicProfileUseCase(repository: profileRepository),
            follows: followsViewModel
        )
    }

    func makeFollowListViewModel(handle: String, kind: FollowListKind) -> FollowListViewModel {
        FollowListViewModel(
            handle: handle,
            kind: kind,
            loadList: LoadFollowListUseCase(repository: followListRepository),
            blocked: blockedHandles
        )
    }

    /// One conversation, for the screen that shows it. A read marker that goes through asks for the unread count again,
    /// so the badge follows what the viewer read.
    func makeChatConversationViewModel(handle: String) -> ChatConversationViewModel {
        let viewModel = ChatConversationViewModel(
            handle: handle,
            loadMessages: LoadChatMessagesUseCase(repository: chatRepository),
            markRead: MarkChatReadUseCase(repository: chatRepository),
            outbox: chat.outbox,
            playback: chat.voice.playback
        )
        viewModel.onUnreadChanged = { [unread = chat.unread] in
            Task { await unread.refresh() }
        }
        return viewModel
    }

    /// A new inbox for each screen that shows one (the screen keeps it); its answer sets the shared unread count.
    func makeChatInboxViewModel() -> ChatInboxViewModel {
        ChatInboxViewModel(
            load: LoadChatInboxUseCase(repository: chatRepository),
            outbox: chat.outbox,
            blocked: blockedHandles,
            unread: chat.unread
        )
    }

    /// What the screens that push profiles and follower lists need, in one value for the Profile tab and the profile
    /// sheet, so both push the same screens against the same follows and the same session.
    var profileNavigation: ProfileNavigation {
        ProfileNavigation(
            authViewModel: authViewModel,
            followsViewModel: followsViewModel,
            makePublicProfileViewModel: { [self] in makePublicProfileViewModel(handle: $0) },
            makeFollowListViewModel: { [self] in makeFollowListViewModel(handle: $0, kind: $1) },
            chat: ChatNavigation(
                makeConversationViewModel: { [self] in makeChatConversationViewModel(handle: $0) },
                makeInboxViewModel: { [self] in makeChatInboxViewModel() },
                translation: chat.translation,
                reading: chat.reading,
                voice: chat.voice
            )
        )
    }

    /// A view model that dubs one clip, which the clip player owns while the clip is open. `AppRootView` puts this in the
    /// environment, because a player creates its view model before it can read the cache and the services from it.
    func makeDubbingViewModel() -> DubbingViewModel {
        DubbingViewModel(
            cache: dubbedAudioCache, services: dubbingServices, reports: dubbedAudioReportMemory,
            memo: detectedLanguageMemo, consent: languageDetectionConsent)
    }

    func makeCommentsViewModel(videoID: UUID) -> CommentsViewModel {
        CommentsViewModel(
            videoID: videoID,
            loadComments: LoadCommentsUseCase(repository: commentRepository),
            postComment: PostCommentUseCase(repository: commentRepository),
            deleteComment: DeleteCommentUseCase(repository: commentRepository)
        )
    }

    private static func uiTestFeedMode() -> UITestFeedMode {
        let arguments = ProcessInfo.processInfo.arguments
        let environment = ProcessInfo.processInfo.environment
        if arguments.contains("UITEST_EMPTY_FEED") || environment["UITEST_EMPTY_FEED"] == "1" {
            return .mockEmpty
        }
        return .mockPopulated
    }
}
