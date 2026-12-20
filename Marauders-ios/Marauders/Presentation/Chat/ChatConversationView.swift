//
//  ChatConversationView.swift
//  Marauders
//

import SwiftUI

/// One conversation: the messages, oldest at the top and the newest at the bottom, the viewer's messages not delivered
/// yet after them, and the composer. The other person's messages show in the reading language chosen at the top, or as
/// written with the reason they are not translated. The "…" reports or blocks the other person. The screen closes when
/// the conversation is no longer available, when the person is blocked or reported, and when the session ends.
struct ChatConversationView: View {
    @Bindable private var viewModel: ChatConversationViewModel
    private let translation: ChatTranslationModel
    private let reading: ChatReadingLanguageStore
    private let voice: ChatVoiceServices
    private let authViewModel: AuthViewModel

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.moderationViewModel) private var moderation
    @State private var showsOriginals = false
    /// The report sheet and the block alert of the "…".
    @State private var reportRoute: ReportRoute?
    @State private var blockRoute: BlockRoute?
    /// Set once a report or a block closes the screen, so the conversation ending with it adds no banner of its own.
    @State private var isClosing = false
    @FocusState private var isComposing: Bool
    /// The send button grows with the text size instead of staying a fixed 34 points.
    @ScaledMetric(relativeTo: .title) private var sendIconSize: CGFloat = 34

    /// The counter shows once the draft gets this close to the limit.
    private static let counterThreshold = 50
    /// How long the top of the list waits before asking again for an older page that did not land.
    private static let olderRetryDelay: Duration = .seconds(2)
    private static let bottomID = "chat.bottom"

    init(
        viewModel: ChatConversationViewModel, translation: ChatTranslationModel, reading: ChatReadingLanguageStore,
        voice: ChatVoiceServices, authViewModel: AuthViewModel
    ) {
        self._viewModel = Bindable(viewModel)
        self.translation = translation
        self.reading = reading
        self.voice = voice
        self.authViewModel = authViewModel
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topLeading) {
            spokenProbe
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            readingLanguageHeader
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            composer
        }
        // On the content, inside the stack, so the banner sits below the navigation bar.
        .moderationPresentations(report: $reportRoute, block: $blockRoute, onHidden: hidden)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("chat.conversation")
        .navigationTitle(viewModel.handle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if hasTranslations {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(showsOriginals ? "Translate all" : "Show originals") {
                        showsOriginals.toggle()
                    }
                    .accessibilityIdentifier("chat.showOriginals")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                moreMenu
            }
        }
        // The one place the translation model's hosted requests run.
        .chatTranslationHost(translation)
        .task(id: scenePhase == .active) {
            await stayCurrent()
        }
        .task(id: TranslationKey(messageIDs: viewModel.messages.map(\.id), readingCode: reading.language?.code)) {
            await translation.prepare(
                viewModel.messages, from: viewModel.handle, reading: reading.language, allowsHosting: true)
        }
        .onDisappear {
            viewModel.setVisible(false)
            // Leaving the conversation ends whatever sounds in it: a voice message, a spoken translation, a recording. A
            // recording that runs is stopped into the review card, which waits in this conversation's composer.
            voiceComposer.leave()
        }
        // The alert that explains a microphone the iPhone does not let the app use.
        .chatVoiceMicrophoneAlert(composer: voiceComposer)
        // Initial too: a view model that is already unavailable closes the screen as it appears. `closeUnavailable`
        // runs once, however often the state is seen.
        .onChange(of: viewModel.state, initial: true) { _, state in
            guard state == .unavailable else { return }
            closeUnavailable()
        }
        .onChange(of: authViewModel.isSignedIn) { _, signedIn in
            guard !signedIn else { return }
            // A guest cannot report or block, and the conversation belongs to the session that ended.
            reportRoute = nil
            blockRoute = nil
            dismiss()
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch viewModel.state {
        case .idle, .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed(let message):
            errorState(message)
        case .loaded, .unavailable:
            if viewModel.messages.isEmpty, viewModel.pending.isEmpty {
                emptyState
            } else {
                list
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    if viewModel.hasMore {
                        olderPageTrigger
                    }
                    // The view model keeps the newest first; the screen reads from the top down.
                    ForEach(viewModel.messages.reversed()) { message in
                        ChatMessageRow(
                            display: display(of: message),
                            fromViewer: message.fromViewer,
                            otherHandle: viewModel.handle,
                            onDownload: { download(for: message) },
                            onRetry: { retryTranslation(of: message) },
                            voice: ChatMessageVoice(
                                message: message, services: voice, readingLanguage: reading.language)
                        )
                        .id(message.id)
                    }
                    ForEach(viewModel.pending) { item in
                        ChatPendingRow(
                            item: item,
                            voice: voice,
                            onRetry: { viewModel.retry(item) },
                            onRemove: { viewModel.remove(item) }
                        )
                        .id(item.id)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomID)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            // A new message, the other person's or the viewer's, lands at the bottom; bring it into view.
            .onChange(of: viewModel.messages.first?.id) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: viewModel.pending.count) { _, _ in
                scrollToBottom(proxy)
            }
        }
    }

    /// Above the oldest message while older ones exist. It asks for the page before the oldest message for as long as it
    /// is on screen: a page that lands changes the count and starts it again, and one that was dropped (a poll or a
    /// delivery was applied meanwhile) or failed is asked for again after a pause.
    private var olderPageTrigger: some View {
        ProgressView()
            .frame(maxWidth: .infinity, minHeight: 44)
            .task(id: OlderPageKey(count: viewModel.messages.count, hasMore: viewModel.hasMore)) {
                await loadOlderWhileShown()
            }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("No messages yet. Say hello!")
                .font(.headline)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                Task { await viewModel.reload() }
            } label: {
                Text("Try Again")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.gold)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// UI tests only: what the speaker was last asked to say, as the label of an element nobody sees, so a test can read
    /// it. Nothing is drawn in the app a person uses.
    @ViewBuilder
    private var spokenProbe: some View {
        if AppRuntimeConfiguration.isUITesting {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityLabel(Text(verbatim: voice.listen.spokenText ?? ""))
                .accessibilityIdentifier("chat.spoken")
                .allowsHitTesting(false)
        }
    }

    // MARK: - Header and toolbar

    /// "Reading in: Thai", which opens the list of languages chat can be read in.
    private var readingLanguageHeader: some View {
        Menu {
            ForEach(readingChoices) { language in
                Button {
                    reading.choose(language)
                } label: {
                    if language == reading.language {
                        Label(language.displayName(), systemImage: "checkmark")
                    } else {
                        Text(language.displayName())
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "translate")
                    .accessibilityHidden(true)
                Text("Reading in: \(readingName)")
                    .multilineTextAlignment(.center)
                Image(systemName: "chevron.down")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("chat.readingLanguage")
        .background(.bar)
    }

    /// The languages by name, in the viewer's language.
    private var readingChoices: [ListeningLanguage] {
        reading.choices.sorted {
            $0.displayName().localizedStandardCompare($1.displayName()) == .orderedAscending
        }
    }

    /// The reading language's name; a dash while the viewer has none, when messages show as written.
    private var readingName: String {
        reading.language?.displayName() ?? "–"
    }

    /// "…" with Report and Block of the other person, at least 44 × 44.
    private var moreMenu: some View {
        ModerationMenu(
            reportTitle: "Report \(viewModel.handle)",
            blockHandle: viewModel.handle,
            isSignedIn: authViewModel.isSignedIn,
            // A guest never has a conversation open: the screen closes when the session ends.
            onRequireSignIn: { dismiss() },
            onReport: openReport,
            onBlock: openBlock
        ) {
            Image(systemName: "ellipsis")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("chat.more")
    }

    // MARK: - Composer

    /// This conversation's voice composer. The registry hands out the same one for as long as the session lasts, so a
    /// review card survives leaving the conversation.
    private var voiceComposer: ChatVoiceComposer {
        voice.composers.composer(for: viewModel.handle)
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if viewModel.state == .loaded, !viewModel.canSend {
                Text("You can't send messages until you follow each other again.")
                    .font(.footnote)
                    .foregroundStyle(Color.primary.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("chat.cannotSend")
            }
            composerRegion
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// What stands under the messages: the recording bar while a recording runs (whatever `canSend` says, so what is
    /// running can always be stopped), the review card, or the text composer. `ChatVoiceComposer.region` decides.
    @ViewBuilder
    private var composerRegion: some View {
        switch ChatVoiceComposer.region(phase: voiceComposer.phase, canSend: viewModel.canSend) {
        case .recording:
            ChatVoiceRecordingBar(composer: voiceComposer)
        case .card:
            if let recording = voiceComposer.recording {
                ChatVoiceReviewCard(composer: voiceComposer, recording: recording, playback: voice.playback)
                    // A new recording is a new card, with a replay of its own.
                    .id(recording.fileURL)
            }
        case .text:
            textComposer
        }
    }

    /// The field, the microphone or the send arrow beside it, and the counter. The microphone stands where the send arrow
    /// goes while the field is empty and a message can be sent.
    private var textComposer: some View {
        VStack(alignment: .trailing, spacing: 2) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Write a message", text: $viewModel.draft, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($isComposing)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .frame(minHeight: 44)
                    .background {
                        // Behind the field, so a tap on the pill's padding focuses it.
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(.quaternary)
                            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .onTapGesture { isComposing = true }
                    }
                    .disabled(!viewModel.canSend)
                    .accessibilityIdentifier("chat.composer")

                if ChatVoiceComposer.showsMicrophone(
                    fieldIsEmpty: ChatVoiceComposer.fieldIsEmpty(viewModel.draft), canSend: viewModel.canSend)
                {
                    // The keyboard goes first, so the recording bar that takes the composer's place is not covered.
                    ChatVoiceMicrophoneButton(composer: voiceComposer, iconSize: sendIconSize) {
                        isComposing = false
                    }
                } else {
                    sendButton
                }
            }

            if viewModel.remainingCharacters <= Self.counterThreshold {
                Text("\(viewModel.remainingCharacters)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(viewModel.remainingCharacters < 0 ? Color.red : Color.secondary)
                    .padding(.trailing, 4)
                    .accessibilityLabel(counterLabel)
            }
        }
    }

    private var sendButton: some View {
        Button {
            viewModel.send()
        } label: {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: sendIconSize))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(!viewModel.canPost)
        .accessibilityLabel("Send")
        .accessibilityIdentifier("chat.send")
    }

    /// Spoken in place of the bare number the counter shows.
    private var counterLabel: Text {
        viewModel.remainingCharacters < 0
            ? Text("Characters over the limit: \(-viewModel.remainingCharacters)")
            : Text("Characters left: \(viewModel.remainingCharacters)")
    }

    // MARK: - Translation

    private func display(of message: ChatMessage) -> ChatRowDisplay {
        ChatRowDisplay.make(
            message: message,
            result: translation.result(for: message, from: viewModel.handle, reading: reading.language),
            showsOriginals: showsOriginals)
    }

    /// Whether a message on screen has a translation: only then is there anything to show the originals of.
    private var hasTranslations: Bool {
        viewModel.messages.contains { message in
            if case .translated = translation.result(for: message, from: viewModel.handle, reading: reading.language) {
                return true
            }
            return false
        }
    }

    private func download(for message: ChatMessage) {
        guard let language = reading.language,
            case .notTranslated(.modelsNotInstalled(let fromCode)) = translation.result(
                for: message, from: viewModel.handle, reading: language)
        else { return }
        if let fromCode {
            translation.requestDownload(fromCode: fromCode, reading: language)
        } else {
            // No pair is named: a host translates the message, and iOS asks about the download as part of that.
            translation.requestHostedTranslation(of: message, reading: language)
        }
    }

    private func retryTranslation(of message: ChatMessage) {
        Task { await translation.retry(message, from: viewModel.handle, reading: reading.language) }
    }

    // MARK: - Lifecycle

    /// While the app is active: loads the conversation, takes the messages the outbox delivers and moves the read marker,
    /// and polls. A scene phase change cancels it and starts it again.
    private func stayCurrent() async {
        guard scenePhase == .active else {
            viewModel.setVisible(false)
            return
        }
        await viewModel.stayCurrent()
    }

    private func loadOlderWhileShown() async {
        while !Task.isCancelled, viewModel.hasMore {
            let count = viewModel.messages.count
            await viewModel.loadOlder()
            // A page that landed changed the count, and the new key runs this again.
            guard viewModel.messages.count == count else { return }
            try? await Task.sleep(for: Self.olderRetryDelay)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation { proxy.scrollTo(Self.bottomID, anchor: .bottom) }
    }

    // MARK: - Moderation

    private func openReport() {
        guard reportRoute == nil, blockRoute == nil else { return }
        reportRoute = ReportRoute(target: .user(handle: viewModel.handle), ownerHandle: viewModel.handle)
    }

    private func openBlock() {
        guard reportRoute == nil, blockRoute == nil else { return }
        blockRoute = BlockRoute(handle: viewModel.handle)
    }

    /// A report or a block that took the other person off the screen closes it; its banner already says what was done.
    private func hidden(_ effects: [ModerationEffect]) {
        guard effects.hides(account: viewModel.handle) else { return }
        isClosing = true
        dismiss()
    }

    /// The other person is gone or a block hides them: the existing banner says so, and the screen closes.
    private func closeUnavailable() {
        guard !isClosing else { return }
        isClosing = true
        moderation?.apply(ModerationOutcome(effects: [], banner: String(localized: "That's no longer available.")))
        dismiss()
    }
}

/// What the translations of the shown messages depend on.
private struct TranslationKey: Equatable {
    let messageIDs: [UUID]
    let readingCode: String?
}

/// What changes after any answer to an older page, a poll or a delivery.
private struct OlderPageKey: Equatable {
    let count: Int
    let hasMore: Bool
}
