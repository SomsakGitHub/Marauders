//
//  ClipPlayerView.swift
//  Marauders
//

import AVKit
import CoreLocation
import SwiftUI
import Translation

/// Plays a single clip full-screen, looping until dismissed. Shared by the map
/// pins and the profile grid.
struct ClipPlayerView: View {
    let clip: FeedVideo
    var userCoordinate: CLLocationCoordinate2D?
    let onClose: () -> Void
    var onOpenInFeed: (() -> Void)?
    /// When set, the author's handle opens their profile.
    var onOpenAuthor: ((String) -> Void)?
    var onDelete: (() -> Void)?
    /// When set, dubbing into this language starts as soon as the player opens.
    var requestDubbingTarget: ListeningLanguage?
    /// Whether the viewer is signed in. Every host says so: a guest's tap on the "…" never opens its menu, and nothing is
    /// sent. It is not read from whether `onRequireSignIn` is set, which a host that forgot it would have left a guest's
    /// menu open by.
    let isSignedIn: Bool
    /// When set, another person's clip has a "…" beside Close, with Report and, for a clip with an owner account, Block.
    /// It hears what a finished report or block took off the screen, for the screen that opened the player, and the
    /// player closes right after: the clip it shows is gone, or its author is.
    var onHidden: (([ModerationEffect]) -> Void)?
    /// What a guest's tap on the "…" does instead of opening its menu, such as asking them to sign in. A guest's tap with
    /// none set does nothing, and nothing is sent.
    var onRequireSignIn: (() -> Void)?

    @Environment(\.dubbingViewModelFactory) private var dubbingViewModelFactory

    /// The player owns the view model that dubs the clip, and that view model needs the saved-audio cache and the
    /// on-device services when it is created, which a `@State` initial value cannot read from the environment. So
    /// this view reads the factory and hands the view model down.
    var body: some View {
        // A photo post has no video and no audio: it opens in the photo viewer, so no dubbing view model is made for it.
        if clip.isPhotoPost {
            PhotoPostViewer(
                clip: clip, userCoordinate: userCoordinate, onClose: onClose, onOpenInFeed: onOpenInFeed,
                onOpenAuthor: onOpenAuthor, onDelete: onDelete, isSignedIn: isSignedIn, onHidden: onHidden,
                onRequireSignIn: onRequireSignIn)
        } else {
            ClipPlayerContent(
                clip: clip, userCoordinate: userCoordinate, onClose: onClose, onOpenInFeed: onOpenInFeed,
                onOpenAuthor: onOpenAuthor, onDelete: onDelete, requestDubbingTarget: requestDubbingTarget,
                isSignedIn: isSignedIn, onHidden: onHidden, onRequireSignIn: onRequireSignIn, dubbing: makeDubbing())
        }
    }

    /// The view model the factory `AppRootView` installed builds. A Debug build stops without one, so a window or
    /// preview that forgot it shows up at once; a Release build carries on with services that do nothing, finding and
    /// keeping no saved audio.
    private func makeDubbing() -> DubbingViewModel {
        if let dubbingViewModelFactory { return dubbingViewModelFactory.make() }
        assertionFailure(
            "No factory installed for AI audio: add .environment(\\.dubbingViewModelFactory, …) above the clip player")
        return DubbingViewModel(
            cache: NoDubbedAudioCache(), services: .unavailable, reports: DubbedAudioReportMemory(),
            memo: DetectedLanguageMemo(), consent: LanguageDetectionConsent())
    }
}

/// The player itself: the inputs of `ClipPlayerView`, and the view model that dubs the clip.
private struct ClipPlayerContent: View {
    let clip: FeedVideo
    let userCoordinate: CLLocationCoordinate2D?
    let onClose: () -> Void
    let onOpenInFeed: (() -> Void)?
    let onOpenAuthor: ((String) -> Void)?
    let onDelete: (() -> Void)?
    let requestDubbingTarget: ListeningLanguage?
    let isSignedIn: Bool
    let onHidden: (([ModerationEffect]) -> Void)?
    let onRequireSignIn: (() -> Void)?

    @Environment(\.scenePhase) private var scenePhase
    @State private var translationConfiguration: TranslationSession.Configuration?
    @State private var dubbing: DubbingViewModel
    @State private var dubbingTarget: ListeningLanguage?
    @State private var dubbingSource: DubbingSourceLanguage?
    @State private var showingLanguagePicker = false
    @State private var offeringDetectionModel = false
    /// Set by the alert's Download button and used up by the next preparation, nowhere else.
    @State private var detectionModelAgreed = false
    /// The language whose speech model (the Whisper model) the viewer is being asked about, and their answer.
    @State private var offeredSpeechModel: DubbingSourceLanguage?
    @State private var speechModelAgreed = false
    @State private var wantsDubbing = false
    @State private var audioRequestID = 0
    @State private var choosingAudio = false
    @State private var didChooseAudio = false
    @State private var hasDubbedTrack = false
    @State private var reportNotice: String?
    @State private var resumeAfterInterruption = false
    /// The report sheet and the block alert of the "…": the clip stops while either is up.
    @State private var reportRoute: ReportRoute?
    @State private var blockRoute: BlockRoute?
    /// Set when the report sheet or the block alert stopped a clip that was playing: it plays again once both are gone.
    @State private var resumeAfterModeration = false
    @State private var player: AVPlayer?
    @Environment(\.listeningLanguageStore) private var installedListening
    @Environment(\.listeningLanguagePicker) private var installedLanguagePicker

    private var listening: ListeningLanguageStore {
        installedValue(installedListening, forKey: "\\.listeningLanguageStore") { .standalone() }
    }

    private var languagePicker: ListeningLanguagePickerViewModel {
        installedValue(installedLanguagePicker, forKey: "\\.listeningLanguagePicker") {
            ListeningLanguagePickerViewModel(store: .standalone())
        }
    }

    /// Whether the player offers the audio choice: the button in its bottom bar, and the dialog that opens by itself as
    /// the player appears. Both are hidden for now (`AppRuntimeConfiguration.showsPlayerChooseAudio`). Dubbing a
    /// language the feed asked for (`requestDubbingTarget`) does not depend on it.
    private var showsChooseAudio: Bool {
        AppRuntimeConfiguration.showsPlayerChooseAudio
    }

    init(
        clip: FeedVideo, userCoordinate: CLLocationCoordinate2D?, onClose: @escaping () -> Void,
        onOpenInFeed: (() -> Void)?, onOpenAuthor: ((String) -> Void)?, onDelete: (() -> Void)?,
        requestDubbingTarget: ListeningLanguage?, isSignedIn: Bool, onHidden: (([ModerationEffect]) -> Void)?,
        onRequireSignIn: (() -> Void)?, dubbing: DubbingViewModel
    ) {
        self.clip = clip
        self.userCoordinate = userCoordinate
        self.onClose = onClose
        self.onOpenInFeed = onOpenInFeed
        self.onOpenAuthor = onOpenAuthor
        self.onDelete = onDelete
        self.requestDubbingTarget = requestDubbingTarget
        self.isSignedIn = isSignedIn
        self.onHidden = onHidden
        self.onRequireSignIn = onRequireSignIn
        _dubbing = State(initialValue: dubbing)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                VideoPlayer(player: player)
                    .ignoresSafeArea()
            } else {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }

            VStack(spacing: 0) {
                topBar
                // The bar sits at the bottom of the screen. When its lines need more room than the top bar leaves (the
                // largest text sizes, most of all on the map's player with its extra button), it scrolls under the top
                // bar instead of running off the screen. The caption's translation is hosted once, above both layouts:
                // a bar that the spinner's row pushes over the line between them would otherwise start over in the
                // other layout, with a fresh run, at every flip.
                TranslatedCaption(clip: clip) { display, actions in
                    ViewThatFits(in: .vertical) {
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            bottomBar(display: display, actions: actions)
                        }
                        ScrollView { bottomBar(display: display, actions: actions) }
                    }
                }
            }
        }
        .confirmationDialog("Choose audio for this clip", isPresented: $choosingAudio, titleVisibility: .visible) {
            Button("Original audio") {
                wantsDubbing = false; dubbing.useOriginal()
            }
            if clip.allowsAIAudio {
                ForEach(listening.targets(for: clip)) { target in
                    Button("Listen in \(target.sentenceName()) (AI)") { startDubbing(in: target) }
                }
            }
            if dubbing.canReport(clip: clip, target: dubbingTarget, aiTrackPlaying: hasDubbedTrack && wantsDubbing) {
                Button("Report this audio", role: .destructive) { reportAudio() }
            }
            Button("Change listening language…") { showingLanguagePicker = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                "AI dubbing is created on your iPhone and saved so other viewers can reuse it. It may be inaccurate or out of sync with the original."
            )
        }
        .alert(
            reportNotice ?? "",
            isPresented: Binding(get: { reportNotice != nil }, set: { if !$0 { reportNotice = nil } })
        ) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showingLanguagePicker) {
            NavigationStack {
                ListeningLanguagePickerView(viewModel: languagePicker, onChosen: languageChosen)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { showingLanguagePicker = false }
                        }
                    }
            }
        }
        .alert("Download the language detection model?", isPresented: $offeringDetectionModel) {
            Button("Download (about \(LanguageDetectionModel.approximateMegabytes) MB)") {
                detectionModelAgreed = true
                audioRequestID += 1
            }
            Button("Not now", role: .cancel) {
                dubbing.declineDetectionModel()
                audioRequestID += 1
            }
        } message: {
            Text(
                "To tell which language this clip speaks, your iPhone needs a model of about \(LanguageDetectionModel.approximateMegabytes) MB from Hugging Face (use Wi-Fi if you can). It runs on your iPhone and your audio is not uploaded. Without it, your iPhone can mainly recognize English and Spanish."
            )
        }
        .alert(
            "Download the \(offeredSpeechModel?.displayName() ?? "") speech model?",
            isPresented: Binding(get: { offeredSpeechModel != nil }, set: { if !$0 { offeredSpeechModel = nil } }),
            presenting: offeredSpeechModel
        ) { language in
            Button("Download (about \(LanguageDetectionModel.approximateMegabytes) MB)") {
                speechModelAgreed = true
                audioRequestID += 1
            }
            Button("Not now", role: .cancel) { dubbing.declineSpeechModel(for: language) }
        } message: { language in
            Text(
                "To dub this clip, your iPhone needs a \(language.displayName()) speech model of about \(LanguageDetectionModel.approximateMegabytes) MB from Hugging Face (use Wi-Fi if you can). It runs on your iPhone and your audio is not uploaded. It is the same model that tells which language a clip speaks."
            )
        }
        // A finished report or block took the clip, or its author, off the screen: the screen that opened the player hears
        // what, and the player closes.
        .moderationPresentations(
            report: $reportRoute, block: $blockRoute,
            onHidden: { effects in
                // The sheet is gone, but the clip it was about is too: it must not start again while the player closes.
                resumeAfterModeration = false
                onHidden?(effects)
                onClose()
            }
        )
        .onChange(of: isModerating) { _, moderating in
            if moderating {
                // A tap while the last sheet is still closing finds the clip stopped; keep what that one noted.
                resumeAfterModeration = resumeAfterModeration || (player?.rate ?? 0) != 0
                player?.pause()
            } else if resumeAfterModeration {
                resumeAfterModeration = false
                if scenePhase == .active { player?.play() }
            }
        }
        .onAppear {
            startPlayback()
            if !didChooseAudio, listening.offersDubbing(for: clip) {
                didChooseAudio = true
                if let requestDubbingTarget {
                    startDubbing(in: requestDubbingTarget)
                } else if showsChooseAudio {
                    choosingAudio = true
                }
            }
        }
        .task(id: "\(wantsDubbing):\(audioRequestID)") {
            let agreedToDetectionModel = detectionModelAgreed
            detectionModelAgreed = false
            let agreedToSpeechModel = speechModelAgreed
            speechModelAgreed = false
            if wantsDubbing, clip.allowsAIAudio, let target = dubbingTarget {
                translationConfiguration = nil
                if AppRuntimeConfiguration.isUITesting {
                    dubbing.unavailableForTesting()
                    return
                }
                let plan = await dubbing.prepare(
                    clip: clip, target: target, downloadingDetectionModel: agreedToDetectionModel,
                    downloadingSpeechModel: agreedToSpeechModel)
                guard wantsDubbing, !Task.isCancelled else { return }
                switch plan {
                case .cached(let audio):
                    await useDubbedTrack(audio)
                case .translate(let source):
                    dubbingSource = source
                    translationConfiguration = .init(
                        source: .init(identifier: source.translationCode), target: .init(identifier: target.code),
                        preferredStrategy: .lowLatency)
                    translationConfiguration?.invalidate()
                case .needsDetectionModel:
                    offeringDetectionModel = true
                case .needsSpeechModel(let language):
                    offeredSpeechModel = language
                case .unavailable:
                    // The status line says why; the original audio keeps playing.
                    break
                }
            } else {
                translationConfiguration = nil
                dubbing.useOriginal()
                if hasDubbedTrack { restoreOriginalTrack() }
            }
        }
        .translationTask(translationConfiguration) { session in
            guard wantsDubbing, clip.allowsAIAudio, let target = dubbingTarget, let source = dubbingSource,
                !Task.isCancelled
            else { return }
            if let url = await dubbing.request(
                sourceURL: clip.streamURL, session: session, source: source, target: target), wantsDubbing,
                !Task.isCancelled
            {
                await useDubbedTrack(url)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .inactive {
                resumeAfterInterruption = player?.timeControlStatus == .playing
                player?.pause()
            } else if phase == .background {
                resumeAfterInterruption = false
                player?.pause()
                wantsDubbing = false
                // An open question about the download would otherwise outlive the request it belonged to.
                offeringDetectionModel = false
                offeredSpeechModel = nil
                translationConfiguration = nil
                dubbing.useOriginal()
            } else if resumeAfterInterruption {
                resumeAfterInterruption = false
                player?.play()
            }
        }
        .onDisappear {
            translationConfiguration = nil; dubbing.useOriginal(); player?.pause()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard let item = note.object as? AVPlayerItem, item === player?.currentItem else { return }
            player?.seek(to: .zero)
            if scenePhase == .active { player?.play() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { note in
            guard hasDubbedTrack, let item = note.object as? AVPlayerItem, item === player?.currentItem else { return }
            restoreOriginalTrack()
            wantsDubbing = false
            dubbing.playbackFailed()
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let authorName = clip.authorName {
                    if let onOpenAuthor {
                        Button {
                            onOpenAuthor(authorName)
                        } label: {
                            Text(authorName)
                                .font(.headline)
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("clip.author")
                    } else {
                        Text(authorName)
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                }
                if let country = clip.country {
                    Text("\(Country.flagEmoji(for: country)) \(CountryCatalog.name(for: country))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            // Takes every line it needs, like the buttons below: with the bar below no longer giving way, the stack
            // handed this one half of what was left and cut the handle ("@marau…") where it used to wrap.
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("Delete clip")
                .accessibilityIdentifier("clip.delete")
            }
            if onHidden != nil, clip.postedByViewer != true {
                moreMenu
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.4), in: Circle())
            }
            .accessibilityLabel("Close video")
            .accessibilityIdentifier("clip.closeVideo")
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .background(alignment: .top) {
            // Keeps the white handle readable over bright video and gives it room below the top edge.
            LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    /// "…" beside Close: Report this clip and, when the clip has an owner account, Block its author. A guest's tap asks
    /// them to sign in instead.
    private var moreMenu: some View {
        ModerationMenu(
            reportTitle: LocalizedStringKey("Report this clip"),
            blockHandle: clip.ownerHandle,
            isSignedIn: isSignedIn,
            onRequireSignIn: { onRequireSignIn?() },
            onReport: openReport,
            onBlock: openBlock
        ) {
            Image(systemName: "ellipsis")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.4), in: Circle())
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("clip.more")
    }

    private var isModerating: Bool {
        reportRoute != nil || blockRoute != nil
    }

    private func openReport() {
        guard reportRoute == nil, blockRoute == nil else { return }
        reportRoute = ReportRoute(target: .clip(clip.id), ownerHandle: clip.ownerHandle)
    }

    private func openBlock() {
        guard reportRoute == nil, blockRoute == nil, let handle = clip.ownerHandle else { return }
        blockRoute = BlockRoute(handle: handle)
    }

    private func bottomBar(display: CaptionDisplay, actions: CaptionTranslationActions) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsChooseAudio, listening.offersDubbing(for: clip) {
                Button {
                    choosingAudio = true
                } label: {
                    Label(audioButtonTitle, systemImage: "waveform")
                        // The three buttons of the bar take every line their title needs at accessibility sizes: the
                        // stack used to squeeze them and cut the longest title at the third line.
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.gold)
                .accessibilityIdentifier("clip.chooseAudio")
            }
            if let message = dubbing.message {
                HStack {
                    if dubbing.isProcessing { ProgressView().tint(.white) }
                    Text(message).font(.caption).foregroundStyle(.white)
                }
                .accessibilityIdentifier("clip.dubbingStatus")
            }

            if hasDubbedTrack, let subtitle = dubbing.subtitle {
                Text(subtitle)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("clip.dubbingSubtitle")
            }
            // The caption as the viewer reads it: translated on this iPhone when it is in another language, with the
            // note that says so. The text has no identifier of its own: the tests find it by its words.
            if !display.text.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(display.text)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    if let note = display.note {
                        CaptionTranslationNote(note: note, actions: actions)
                    }
                }
            }
            if let userCoordinate,
                let meters = MapClipProximity.distanceMeters(from: userCoordinate, to: clip)
            {
                Text(MapClipProximity.formattedDistance(meters))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityIdentifier("clip.distance")
            }
            if let coordinate = clip.mapCoordinate,
                let mapsURL = URL(
                    string:
                        "https://www.google.com/maps/search/?api=1&query=\(coordinate.latitude),\(coordinate.longitude)"
                )
            {
                Link(destination: mapsURL) {
                    Label("Open in Google Maps", systemImage: "map")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white.opacity(0.2))
                .roundedButtonShape()
                .foregroundStyle(.white)
                .accessibilityIdentifier("clip.openGoogleMaps")
            }
            if let onOpenInFeed {
                Button(action: onOpenInFeed) {
                    Label("Play in Feed", systemImage: "list.bullet.rectangle")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.gold)
                .accessibilityIdentifier("clip.playInFeed")
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.0), .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }

    private var audioButtonTitle: String {
        if hasDubbedTrack, let target = dubbingTarget {
            return String(localized: "AI audio in \(target.sentenceName()) · Change audio")
        }
        return String(localized: "Original audio · Choose audio")
    }

    /// Starts dubbing into `target`, the language the viewer just picked.
    private func startDubbing(in target: ListeningLanguage) {
        dubbingTarget = target
        audioRequestID += 1
        wantsDubbing = true
    }

    private func reportAudio() {
        guard let target = dubbingTarget else { return }
        Task {
            let result = await dubbing.report(clip: clip, target: target)
            // Keep playing if the report failed or the viewer already moved to other audio.
            if result.stopsAIAudio, wantsDubbing, dubbingTarget == target {
                wantsDubbing = false
                dubbing.useOriginal()
                if hasDubbedTrack { restoreOriginalTrack() }
            }
            reportNotice = result.notice
        }
    }

    private func languageChosen() {
        showingLanguagePicker = false
        if let chosen = listening.targets(for: clip).first {
            startDubbing(in: chosen)
        } else {
            // The chosen language is the one already spoken in the clip.
            wantsDubbing = false
            dubbing.useOriginal()
            if hasDubbedTrack { restoreOriginalTrack() }
        }
    }

    private func restoreOriginalTrack() {
        guard let player else { return }
        let time = player.currentTime()
        let playing = player.timeControlStatus == .playing
        player.replaceCurrentItem(with: AVPlayerItem(url: clip.streamURL))
        player.seek(to: time)
        if playing, scenePhase == .active { player.play() }
        hasDubbedTrack = false
    }

    private func useDubbedTrack(_ url: URL) async {
        do {
            let original = AVURLAsset(url: clip.streamURL)
            let translated = AVURLAsset(url: url)
            guard let video = try await original.loadTracks(withMediaType: .video).first,
                let audio = try await translated.loadTracks(withMediaType: .audio).first
            else { throw DubbingError.failed }
            let duration = try await original.load(.duration)
            let audioDuration = try await translated.load(.duration)
            let composition = AVMutableComposition()
            guard
                let videoTrack = composition.addMutableTrack(
                    withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
                let audioTrack = composition.addMutableTrack(
                    withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            else { throw DubbingError.failed }
            try videoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: video, at: .zero)
            videoTrack.preferredTransform = try await video.load(.preferredTransform)
            try audioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: audioDuration), of: audio, at: .zero)
            // Preserve the complete translated speech when the narration runs longer.
            if CMTimeCompare(audioDuration, duration) > 0 {
                audioTrack.scaleTimeRange(CMTimeRange(start: .zero, duration: audioDuration), toDuration: duration)
            }
            try Task.checkCancellation()
            guard wantsDubbing, let player else { return }
            let time = CMTime.zero
            let playing = player.timeControlStatus == .playing
            player.replaceCurrentItem(with: AVPlayerItem(asset: composition))
            hasDubbedTrack = true
            await player.seek(to: time)
            guard !Task.isCancelled, wantsDubbing else { return }
            if playing, scenePhase == .active { player.play() }
        } catch is CancellationError {} catch { dubbing.playbackFailed() }
    }

    private func startPlayback() {
        guard player == nil else { return }
        let newPlayer = AVPlayer(url: clip.streamURL)
        newPlayer.actionAtItemEnd = .none
        player = newPlayer
        newPlayer.play()
        AppLog.logPlaying(clip: clip.id, in: "player")
    }
}
