//
//  ChatVoiceComposer.swift
//  Marauders
//

import Foundation
import Observation

/// The voice half of one conversation's composer. It records a message, then holds the review card (the recording, the
/// language the sender spoke and the text written down from it) until the sender sends it or records again.
///
/// **Phases.** `idle` holds nothing, `recording` has the microphone, `review` holds a card. `textState` means something
/// only in `review`: a new card starts `.writing`, or `.noLanguageChosen` when no language the iPhone can write down is
/// known yet. Send is allowed in every text state, and sends the text only in `.ready`; in `.writing` it waits for the
/// answer, at most `sendWaitLimit`, and sends the text when the answer is one (`isSendPending`, R95).
///
/// **The audio output.** `coordinator.willStart(.recording)` is called right before the recorder starts, so nothing
/// plays or speaks under a recording, and `coordinator.didStop(.recording)` on every way a recording ends: the person's
/// stop or cancel, leaving, a reset, any end the recorder reports on its own, a start that throws, and the composer being
/// let go. `isRecording` is true for exactly as long as the recorder records.
///
/// **Whose file it is.** A recording's file is the recorder's until it reaches a card, and the card's until `send()`.
/// Every deletion goes through the recorder (`cancel()` for a running recording, `discard(_:)` for one that was handed
/// over), never by path: a recording under a second, a card that is replaced by Record again, a reset, a stray end the
/// recorder reports when no recording is running, and a composer that is let go with its card. `send()` deletes nothing:
/// from then on the outbox owns the file.
///
/// **A stale answer lands on nothing.** The transcriber is not trusted to honour a cancellation, so a job that was
/// replaced can still answer, report progress or fail. Every job carries the `generation` it was started in, which
/// moves on whenever a job is replaced or becomes pointless (a new card, a language chosen, a retry, a download, Record
/// again, Send, cancelling a recording, a reset). An answer, a progress report or a failure is applied only when its
/// generation is still the current one and a card is on screen, and is dropped silently otherwise, including the
/// `.failed` that a cancelled job answers after its own cleanup: the composer never shows a failure of a job it
/// cancelled itself. Leaving the conversation does not move the generation on, because the card survives it and so does
/// the job that writes its text; it ends only a start that was still waiting for the microphone.
///
/// **The ticking task.** While a recording runs, one task reads the recorder's elapsed time every 250 ms through the
/// injected `sleep`. It holds the composer weakly, so a sleeping tick never keeps the composer alive, and it is cancelled
/// on every exit from `recording`.
@MainActor
@Observable
final class ChatVoiceComposer {
    enum Phase: Equatable {
        case idle
        case recording
        /// A recording is on the card, waiting to be sent or replaced.
        case review
    }

    /// What the card's text area shows. It means something only in `.review`.
    enum TextState: Equatable {
        /// Being written down on this iPhone.
        case writing
        case ready(String)
        /// The recording was written down and holds no words.
        case nothingHeard
        /// This iPhone cannot write the language down.
        case languageNotEnabled
        /// The language's speech pack is not on this iPhone. `progress` is nil while the card offers the download, and
        /// how far the install has come, from 0 to 1, while it runs.
        case packMissing(progress: Double?)
        /// Nothing usable came of writing it down. Try again is offered.
        case failed
        /// No language that this iPhone can write down is known yet.
        case noLanguageChosen
    }

    /// How often the ticking task reads the recorder's elapsed time.
    private static let tickInterval = Duration.milliseconds(250)
    /// How long a Send that was pressed while the text is being written waits for it before the message goes audio only.
    static let sendWaitLimit = Duration.seconds(10)

    private(set) var phase: Phase = .idle
    /// How long the recording is, in milliseconds: it follows the recorder while one runs and is the recording's own
    /// length once it ends. 0 when there is none.
    private(set) var elapsedMs = 0
    /// The recording on the card. Nil outside `.review`.
    private(set) var recording: ChatVoiceRecording?
    /// The base language the sender spoke, as the card has it. Nil outside `.review`, and in it until one is known.
    private(set) var languageCode: String?
    private(set) var textState: TextState = .writing
    /// True from a Send pressed while the text is being written until the message is submitted (with the text, or audio
    /// only when the answer has none or `sendWaitLimit` runs out first), or the wait is dropped by `leave()` or `reset()`.
    private(set) var isSendPending = false
    /// True when the sender tapped the microphone and the iPhone does not let the app use it. The alert that explains it
    /// is bound to this flag and clears it when it is dismissed; a recording that starts clears it too.
    var showsMicrophoneDenied = false

    /// Moved on by everything that makes a transcription job stale (see the type's documentation).
    @ObservationIgnored private var generation = 0
    /// The job that writes the card's recording down, while it runs.
    @ObservationIgnored private var job: Task<Void, Never>?
    /// The task that reads the recorder's elapsed time, while a recording runs.
    @ObservationIgnored private var ticker: Task<Void, Never>?
    /// The task that bounds a pending Send by `sendWaitLimit`, while one is pending.
    @ObservationIgnored private var sendWait: Task<Void, Never>?
    /// Moved on whenever a pending Send ends, so a wait that runs out after it ended (the injected sleep need not honour
    /// a cancellation) submits nothing.
    @ObservationIgnored private var sendTicket = 0
    /// Moved on by leaving and by a reset, so a start that waited for the microphone question starts nothing.
    @ObservationIgnored private var startTicket = 0
    /// True from a tap on the microphone until the recorder has started or the tap came to nothing, so a second tap
    /// during the system's question cannot start a second recording.
    @ObservationIgnored private var isStarting = false

    private let recorder: VoiceRecording
    private let transcriber: VoiceTranscribing
    private let languages: ChatSpokenLanguageStore
    private let readingLanguageCode: () -> String?
    private let coordinator: ChatAudioCoordinator
    private let submit: @MainActor (ChatVoiceDraft) -> Void
    private let sleep: @MainActor (Duration) async throws -> Void

    /// - Parameters:
    ///   - recorder: records the messages. The composer owns it: nothing else ends a recording it started.
    ///   - transcriber: writes a recording down on this iPhone.
    ///   - languages: what the sender last said they spoke, kept per iPhone.
    ///   - readingLanguageCode: the language the chat is read in, which a card starts in when nothing usable is
    ///     remembered.
    ///   - coordinator: the audio output the recording shares with playback and speech.
    ///   - submit: takes the message that Send hands over. The file in it is the receiver's from then on.
    ///   - sleep: waits for the ticking interval; a test replaces it so that no test sleeps for real.
    init(
        recorder: VoiceRecording, transcriber: VoiceTranscribing, languages: ChatSpokenLanguageStore,
        readingLanguageCode: @escaping () -> String?, coordinator: ChatAudioCoordinator,
        submit: @escaping @MainActor (ChatVoiceDraft) -> Void,
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.recorder = recorder
        self.transcriber = transcriber
        self.languages = languages
        self.readingLanguageCode = readingLanguageCode
        self.coordinator = coordinator
        self.submit = submit
        self.sleep = sleep
        // Weak: the composer owns the recorder, and a recorder that held the composer would keep both alive.
        recorder.onEnded = { [weak self] end, captured in self?.recorderEnded(end, captured) }
    }

    /// A safety net, not a way to end a recording or a card: whoever owns the composer ends them with `leave()` or
    /// `reset()` before it lets go. If it does not, the tasks go with the composer, a recording does not run on with
    /// nobody left to stop it, and a card does not leave its file behind.
    isolated deinit {
        ticker?.cancel()
        sendWait?.cancel()
        job?.cancel()
        switch phase {
        case .recording:
            recorder.cancel()
            coordinator.didStop(.recording)
        case .review:
            if let recording { recorder.discard(recording) }
        case .idle:
            break
        }
    }

    // MARK: Recording

    /// What a tap on the microphone does. It asks for the microphone when the person has not been asked, and shows the
    /// notice when the microphone is not allowed. It returns when the recording has started or the tap came to nothing,
    /// not when the recording ends. Does nothing unless the composer is idle.
    func startRecording() async {
        guard phase == .idle, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let ticket = startTicket
        switch recorder.permission {
        case .granted:
            break
        case .denied:
            showsMicrophoneDenied = true
            return
        case .undetermined:
            let allowed = await recorder.requestPermission()
            // The conversation was left, or the session ended, while the system asked: nothing starts for a screen that
            // is gone.
            guard ticket == startTicket, phase == .idle else { return }
            guard allowed else {
                showsMicrophoneDenied = true
                return
            }
        }
        showsMicrophoneDenied = false
        coordinator.willStart(.recording)
        do {
            try recorder.start()
        } catch {
            coordinator.didStop(.recording)
            AppLog.error("voice", "a recording could not start")
            return
        }
        elapsedMs = 0
        phase = .recording
        startTicking()
    }

    /// Ends the recording and opens the card with it, or drops it when it is under a second.
    func stopRecording() {
        guard phase == .recording else { return }
        endRecording(with: recorder.stop())
    }

    /// Ends the recording and deletes it.
    func cancelRecording() {
        guard phase == .recording else { return }
        stopTicking()
        recorder.cancel()
        coordinator.didStop(.recording)
        invalidateJob()
        returnToIdle()
    }

    // MARK: The card

    /// The sender says which language they spoke: the same recording is written down again in it, and the choice is
    /// remembered for the next card. A code that cannot be written down on this iPhone, and the language the card
    /// already has, change nothing.
    func chooseLanguage(_ code: String) {
        guard phase == .review, !isSendPending, code != languageCode,
            VoiceTranscriptionPlan.enabledLanguageCodes.contains(code)
        else { return }
        languages.last = code
        languageCode = code
        writeDown(installingPack: false)
    }

    /// Writes the same recording down again, after it failed, held no words, or could not be written in a language that
    /// is not enabled. Does nothing in any other state: a missing pack has its own Download. Nothing while a Send waits.
    func retryTranscription() {
        guard phase == .review, !isSendPending else { return }
        switch textState {
        case .failed, .nothingHeard, .languageNotEnabled:
            writeDown(installingPack: false)
        case .writing, .ready, .packMissing, .noLanguageChosen:
            break
        }
    }

    /// Installs the language's speech pack and writes the same recording down in the same step. It works only while the
    /// card offers the download, and returns when that job has ended. The answer is applied like any other: a pack that
    /// is gone again after the install is a download offer again, never an error.
    func downloadPack() async {
        guard phase == .review, !isSendPending, case .packMissing(progress: nil) = textState else { return }
        writeDown(installingPack: true)
        await job?.value
    }

    /// Deletes the card's recording and starts a new one. Nothing while a Send waits.
    func recordAgain() async {
        guard phase == .review, !isSendPending, let finished = recording else { return }
        invalidateJob()
        recorder.discard(finished)
        returnToIdle()
        await startRecording()
    }

    /// Hands the message to `submit` and clears the card. The text goes with it only when it is ready; in every other
    /// state the message is audio only. While the text is being written, Send waits for it (R95): the send is pending,
    /// and the message is submitted, once, when the job answers (with the text when the answer is one, audio only
    /// otherwise), or audio only when `sendWaitLimit` runs out first, which cancels the job. A second call, and a call
    /// while one is pending, does nothing.
    func send() {
        guard phase == .review, recording != nil, !isSendPending else { return }
        if textState == .writing {
            isSendPending = true
            sendTicket += 1
            let ticket = sendTicket
            let sleep = sleep
            sendWait = Task { [weak self] in
                do { try await sleep(Self.sendWaitLimit) } catch { return }
                self?.sendWaitRanOut(ticket: ticket)
            }
            return
        }
        submitCard()
    }

    /// The pending Send's wait ran out before the text came: the job is given up and the message goes audio only.
    private func sendWaitRanOut(ticket: Int) {
        guard isSendPending, ticket == sendTicket, phase == .review else { return }
        submitCard()
    }

    /// A pending Send ends without a submit, or because one is under way: the wait is let go.
    private func endPendingSend() {
        guard isSendPending else { return }
        isSendPending = false
        sendTicket += 1
        sendWait?.cancel()
        sendWait = nil
    }

    /// Hands the card's message to `submit`, with the text only when it is ready, and clears the card.
    private func submitCard() {
        guard phase == .review, let finished = recording else { return }
        endPendingSend()
        var transcript = ""
        var language: String?
        if case .ready(let text) = textState, let code = languageCode {
            transcript = text
            language = code
        }
        invalidateJob()
        // The card is gone before `submit` runs, so a call that `submit` makes back into the composer finds nothing.
        returnToIdle()
        submit(ChatVoiceDraft(recording: finished, transcript: transcript, language: language))
    }

    // MARK: Leaving

    /// The conversation is no longer on screen. A running recording is stopped into the card, as an interruption is
    /// (under a second it is dropped), and every output stops. A card stays, and so does the job that writes its text;
    /// a Send that waited for it is dropped, and nothing is sent until the sender presses Send again.
    func leave() {
        startTicket += 1
        showsMicrophoneDenied = false
        endPendingSend()
        if phase == .recording {
            endRecording(with: recorder.stop())
        }
        coordinator.stopAll()
    }

    /// Drops everything of the viewer who signed out: a running recording is cancelled and a card's file is deleted.
    func reset() {
        startTicket += 1
        showsMicrophoneDenied = false
        endPendingSend()
        invalidateJob()
        switch phase {
        case .recording:
            stopTicking()
            recorder.cancel()
            coordinator.didStop(.recording)
        case .review:
            if let recording { recorder.discard(recording) }
        case .idle:
            break
        }
        returnToIdle()
    }

    // MARK: Ending a recording

    /// What the recorder says when a recording ended and the person did not end it. By then the recorder is idle.
    private func recorderEnded(_ end: VoiceRecordingEnd, _ captured: ChatVoiceRecording?) {
        guard phase == .recording else {
            // A late word: this composer has no recording. What the recorder hands over belongs to no card (unless it is
            // the card's own, which stays).
            if let captured, captured != recording { recorder.discard(captured) }
            return
        }
        if end == .failed {
            AppLog.error("voice", "a recording failed")
            if let captured { recorder.discard(captured) }
            endRecording(with: nil)
            return
        }
        endRecording(with: captured)
    }

    /// Where every end of a recording lands: the ticking stops, the audio output is given back, and what was captured,
    /// if anything, opens the card, or is dropped with its file when it is under a second.
    private func endRecording(with captured: ChatVoiceRecording?) {
        stopTicking()
        coordinator.didStop(.recording)
        guard let captured else {
            returnToIdle()
            return
        }
        guard captured.durationMs >= ChatRules.minVoiceMilliseconds else {
            recorder.discard(captured)
            returnToIdle()
            return
        }
        beginCard(with: captured)
    }

    private func beginCard(with captured: ChatVoiceRecording) {
        invalidateJob()
        recording = captured
        elapsedMs = captured.durationMs
        languageCode = initialLanguage()
        phase = .review
        if languageCode == nil {
            textState = .noLanguageChosen
        } else {
            writeDown(installingPack: false)
        }
    }

    private func returnToIdle() {
        phase = .idle
        recording = nil
        languageCode = nil
        textState = .writing
        elapsedMs = 0
    }

    /// The language a new card starts in: what the sender last chose, if this iPhone can write it down; else the
    /// language the chat is read in, if it can; else none.
    private func initialLanguage() -> String? {
        let enabled = VoiceTranscriptionPlan.enabledLanguageCodes
        if let remembered = languages.last, enabled.contains(remembered) { return remembered }
        if let reading = readingLanguageCode(), enabled.contains(reading) { return reading }
        return nil
    }

    // MARK: Writing the text down

    /// Replaces the running job, if any, with one that writes the card's recording down in the card's language. It
    /// installs the language's speech pack only when `installingPack` is true, which only the Download button asks for.
    private func writeDown(installingPack: Bool) {
        guard let recording, let code = languageCode else { return }
        invalidateJob()
        textState = installingPack ? .packMissing(progress: 0) : .writing
        let mine = generation
        let transcriber = transcriber
        // May be called from any thread, so it hops to the main actor, where a report of a job that is no longer the
        // current one is dropped.
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in self?.installProgressed(to: fraction, generation: mine) }
        }
        job = Task { [weak self] in
            let outcome = await transcriber.transcribe(
                recording, languageCode: code, installingPack: installingPack, progress: report)
            self?.apply(outcome, generation: mine)
        }
    }

    /// Makes every job that has been started so far stale, and asks the running one to stop.
    private func invalidateJob() {
        generation += 1
        job?.cancel()
        job = nil
    }

    private func apply(_ outcome: VoiceTranscriptionOutcome, generation answered: Int) {
        guard answered == generation, phase == .review else { return }
        job = nil
        switch outcome {
        case .text(let text):
            // The transcriber trims its text, so one with nothing in it is a recording that held no words.
            let hasWords = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            textState = hasWords ? .ready(text) : .nothingHeard
        case .nothingHeard:
            textState = .nothingHeard
        case .notEnabled:
            textState = .languageNotEnabled
        case .packMissing:
            textState = .packMissing(progress: nil)
        case .failed:
            textState = .failed
        }
        // A Send that waited for this answer goes now, once: with the text when there is one, audio only otherwise.
        if isSendPending { submitCard() }
    }

    /// Shows how far the install has come while it runs. A report that is late (its job is not the current one, or the
    /// card has an answer already), out of order or not a number changes nothing.
    private func installProgressed(to fraction: Double, generation reported: Int) {
        guard reported == generation, phase == .review, fraction.isFinite,
            case .packMissing(progress: let shown?) = textState
        else { return }
        textState = .packMissing(progress: max(shown, min(max(fraction, 0), 1)))
    }

    // MARK: The ticking task

    private func startTicking() {
        ticker?.cancel()
        let sleep = sleep
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleep(Self.tickInterval) } catch { return }
                guard !Task.isCancelled, let self, self.phase == .recording else { return }
                self.elapsedMs = self.recorder.elapsedMs
            }
        }
    }

    private func stopTicking() {
        ticker?.cancel()
        ticker = nil
    }
}

/// The composers of the app session, one per conversation, so a card survives leaving the conversation and a recording
/// is never started twice for one person.
@MainActor
final class ChatVoiceComposerRegistry {
    private let make: @MainActor (String) -> ChatVoiceComposer
    /// Keyed by `UserHandle.normalized`, so `@Friend` and `friend` are one conversation.
    private var composers: [String: ChatVoiceComposer] = [:]

    /// - Parameter make: builds the composer of a conversation, given the handle it was first asked for under.
    init(make: @escaping @MainActor (String) -> ChatVoiceComposer) {
        self.make = make
    }

    func composer(for handle: String) -> ChatVoiceComposer {
        let key = UserHandle.normalized(handle)
        if let existing = composers[key] { return existing }
        let made = make(handle)
        composers[key] = made
        return made
    }

    /// Cancels every recording, deletes every card's file and forgets every composer: what sign-out calls.
    func reset() {
        let all = Array(composers.values)
        composers = [:]
        for composer in all {
            composer.reset()
        }
    }
}
