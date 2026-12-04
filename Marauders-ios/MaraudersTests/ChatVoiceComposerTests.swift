//
//  ChatVoiceComposerTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

/// The voice composer over a fake recorder, a fake transcriber and a clock the test steps by hand.
///
/// What these tests guard most (Review Focus 3) is that a stale or doubled result never lands on the current card: a
/// text of an earlier language or of an earlier recording, a progress report of an install that was given up, the
/// `.failed` that a cancelled job answers after its cleanup, and a Send that is tapped twice. The fake transcriber can
/// hold a call and answer it when the test says, ignoring cancellation, so each of those is checked against the FINAL
/// state: the card's phase, text and language, what `submit` received and how many times, which files the recorder
/// deleted, and the coordinator's `isRecording`. Not only that something was called.
///
/// The fake recorder keeps its files on a virtual disk, and only `cancel` and `discard` delete from it, so a composer
/// that deleted a file by its path would leave the file standing here.
///
/// Nothing here records a sound or waits for a real clock: the ticking task sleeps through `StepClock`, which the test
/// moves one tick at a time. A test that waits for ever fails after a minute.
@MainActor
@Suite(.timeLimit(.minutes(1)))
final class ChatVoiceComposerTests {
    // MARK: - The rig

    private let thai = "สวัสดี"
    private let russian = "Привет"
    private let recorder = FakeRecorder()
    private let transcriber = FakeTranscriber()
    private let coordinator = ChatAudioCoordinator()
    private let clock = StepClock()
    private let suite = ThrowawayDefaults()
    private let submitted = Submitted()
    private let reading = ReadingChoice()
    private lazy var languages = ChatSpokenLanguageStore(defaults: suite.defaults)
    private lazy var composer = makeComposer()

    deinit {
        // A call that a test left waiting must not keep its job, and the job its transcriber, alive.
        transcriber.releaseEverything()
    }

    private func makeComposer(
        recorder: FakeRecorder? = nil, submit: (@MainActor (ChatVoiceDraft) -> Void)? = nil
    ) -> ChatVoiceComposer {
        let clock = clock
        let reading = reading
        let submitted = submitted
        return ChatVoiceComposer(
            recorder: recorder ?? self.recorder, transcriber: transcriber, languages: languages,
            readingLanguageCode: { reading.code }, coordinator: coordinator,
            submit: submit ?? { submitted.drafts.append($0) }, sleep: { try await clock.sleep($0) })
    }

    /// The person taps the microphone and then stop: the card is on screen, and what writes it down has been started.
    /// `language` is what the person spoke last time, which the card starts in.
    private func openCard(in language: String? = "th", lengthMs: Int = 5_000) async {
        languages.last = language
        recorder.lengthMs = lengthMs
        await composer.startRecording()
        composer.stopRecording()
        // The ticking task's sleep is given up through a hop of its own: it is over before the test sleeps on the clock
        // for anything else (the wait of a pending Send), which it would otherwise cancel.
        await waitUntil("the ticking task stopped sleeping") { clock.sleeping == 0 }
    }

    /// Lets the main actor run what is queued until `condition` holds, a bounded number of times, so a test that is
    /// wrong fails instead of hanging.
    private func waitUntil(_ what: String, _ condition: () -> Bool) async {
        for _ in 0..<5_000 {
            if condition() { return }
            await Task.yield()
        }
        Issue.record("Never happened: \(what)")
    }

    private func waitForCalls(_ count: Int) async {
        await waitUntil("\(count) call(s) to the transcriber") { transcriber.calls.count >= count }
    }

    /// Lets the main actor run what is queued, a fixed number of times: for what must NOT happen, which no condition
    /// can be waited for.
    private func settle() async {
        for _ in 0..<200 {
            await Task.yield()
        }
    }

    /// Send; when it waits for the text (the card is being written, R95), its wait runs out and the message goes audio
    /// only. Any other card is sent at once.
    private func sendLettingTheWaitRunOut() async {
        // A ticking task that was just stopped gives its sleep up through a hop: let it go first (see `openCard`).
        await waitUntil("the ticking task stopped sleeping") { clock.sleeping == 0 }
        composer.send()
        guard composer.isSendPending else { return }
        await clock.untilSleeping()
        clock.tick()
        await waitUntil("the wait ran out and the message went") { !composer.isSendPending }
    }

    /// The card shows `state`, which a job has answered.
    private func waitForText(_ state: ChatVoiceComposer.TextState) async {
        await waitUntil("the card shows \(state)") { composer.textState == state }
    }

    // MARK: - Starting a recording

    @Test func aMicTapAsksForTheMicrophoneOnceAndRecordsWhenItIsAllowed() async {
        recorder.permission = .undetermined

        await composer.startRecording()

        #expect(recorder.calls == [.requestPermission, .start])
        #expect(composer.phase == .recording)
        #expect(composer.showsMicrophoneDenied == false)
        #expect(coordinator.isRecording)
        #expect(composer.elapsedMs == 0)
        #expect(composer.recording == nil)

        // The next tap finds the microphone allowed and asks nothing more.
        composer.cancelRecording()
        await composer.startRecording()
        #expect(recorder.calls.filter { $0 == .requestPermission }.count == 1)
        #expect(composer.phase == .recording)
    }

    @Test func aMicrophoneThatIsAlreadyAllowedIsNotAskedAbout() async {
        recorder.permission = .granted

        await composer.startRecording()

        #expect(recorder.calls == [.start])
        #expect(composer.phase == .recording)
    }

    @Test func aNoToTheMicrophoneQuestionShowsTheNoticeAndStartsNothing() async {
        recorder.permission = .undetermined
        recorder.allows = false

        await composer.startRecording()

        #expect(recorder.calls == [.requestPermission])
        #expect(composer.phase == .idle)
        #expect(composer.showsMicrophoneDenied)
        // The audio output was never taken.
        #expect(coordinator.current == nil)
        #expect(!coordinator.isRecording)

        // A tap after the no does not ask again: the system never asks twice.
        await composer.startRecording()
        #expect(recorder.calls == [.requestPermission])
        #expect(composer.showsMicrophoneDenied)
    }

    @Test func aDeniedMicrophoneShowsTheNoticeWithoutAskingOrStarting() async {
        recorder.permission = .denied

        await composer.startRecording()

        #expect(recorder.calls.isEmpty)
        #expect(composer.phase == .idle)
        #expect(composer.showsMicrophoneDenied)
        #expect(coordinator.current == nil)
    }

    /// The alert that shows the notice clears it when it is dismissed, and the next refused tap shows it again.
    @Test func aDismissedNoticeShowsAgainOnTheNextRefusedTap() async {
        recorder.permission = .denied
        await composer.startRecording()
        #expect(composer.showsMicrophoneDenied)

        composer.showsMicrophoneDenied = false
        await composer.startRecording()

        #expect(composer.showsMicrophoneDenied)
        #expect(recorder.calls.isEmpty)
    }

    @Test func theNoticeGoesAwayWhenARecordingStartsWithTheMicrophoneAllowed() async {
        recorder.permission = .denied
        await composer.startRecording()
        #expect(composer.showsMicrophoneDenied)

        // The person allowed the microphone in Settings.
        recorder.permission = .granted
        await composer.startRecording()

        #expect(composer.showsMicrophoneDenied == false)
        #expect(composer.phase == .recording)
    }

    @Test func theAudioOutputIsTakenBeforeTheRecorderStartsAndHeldWhileItRecords() async {
        let order = Order()
        coordinator.register(.voiceMessage) { order.add("voice message stopped") }
        coordinator.register(.speech) { order.add("speech stopped") }
        recorder.onStart = { [coordinator] in order.add("recorder starts, output taken: \(coordinator.isRecording)") }

        await composer.startRecording()

        // The other two outputs were stopped, in whatever order, before the recorder started, and the recording was the
        // current output by then.
        #expect(order.events.last == "recorder starts, output taken: true")
        #expect(Set(order.events.dropLast()) == ["voice message stopped", "speech stopped"])
        #expect(order.events.count == 3)
        #expect(coordinator.current == .recording)
        #expect(coordinator.isRecording)
    }

    @Test func aStartThatThrowsReturnsToIdleWithNoCardAndGivesTheOutputBack() async {
        recorder.failsToStart = true

        await composer.startRecording()

        #expect(recorder.calls == [.start])
        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(!coordinator.isRecording)
        #expect(coordinator.current == nil)
        #expect(recorder.files.isEmpty)
        #expect(clock.started == 0)
        #expect(transcriber.calls.isEmpty)

        // The next tap can still record.
        recorder.failsToStart = false
        await composer.startRecording()
        #expect(composer.phase == .recording)
        #expect(coordinator.isRecording)
    }

    @Test func aSecondTapWhileTheMicrophoneIsBeingAskedDoesNotAskAgainOrStartTwice() async {
        recorder.permission = .undetermined
        recorder.holdsPermissionQuestion = true
        let first = Task { await composer.startRecording() }
        await waitUntil("the system asks") { recorder.calls == [.requestPermission] }

        let second = Task { await composer.startRecording() }
        await settle()

        #expect(recorder.calls == [.requestPermission])
        #expect(composer.phase == .idle)

        recorder.answerPermissionQuestion(true)
        await first.value
        await second.value

        #expect(recorder.calls == [.requestPermission, .start])
        #expect(composer.phase == .recording)
        #expect(coordinator.isRecording)
    }

    @Test func leavingWhileTheMicrophoneIsBeingAskedStartsNoRecording() async {
        recorder.permission = .undetermined
        recorder.holdsPermissionQuestion = true
        let tap = Task { await composer.startRecording() }
        await waitUntil("the system asks") { recorder.calls == [.requestPermission] }

        composer.leave()
        recorder.answerPermissionQuestion(true)
        await tap.value

        #expect(recorder.calls == [.requestPermission])
        #expect(composer.phase == .idle)
        #expect(!coordinator.isRecording)
        #expect(recorder.files.isEmpty)
    }

    @Test func resettingWhileTheMicrophoneIsBeingAskedStartsNoRecording() async {
        recorder.permission = .undetermined
        recorder.holdsPermissionQuestion = true
        let tap = Task { await composer.startRecording() }
        await waitUntil("the system asks") { recorder.calls == [.requestPermission] }

        composer.reset()
        recorder.answerPermissionQuestion(true)
        await tap.value

        #expect(recorder.calls == [.requestPermission])
        #expect(composer.phase == .idle)
        #expect(!coordinator.isRecording)
    }

    @Test func aTapWhileRecordingOrOnTheCardStartsNothingMore() async {
        await composer.startRecording()
        await composer.startRecording()
        #expect(recorder.calls == [.start])

        composer.stopRecording()
        #expect(composer.phase == .review)
        await composer.startRecording()
        #expect(recorder.calls == [.start, .stop])
        #expect(composer.phase == .review)
    }

    // MARK: - While recording

    @Test func theElapsedTimeFollowsTheRecorderEveryQuarterSecond() async {
        await composer.startRecording()
        await clock.untilSleeping()
        #expect(clock.durations == [.milliseconds(250)])
        #expect(composer.elapsedMs == 0)

        recorder.elapsedMs = 250
        clock.tick()
        await waitUntil("the first sample") { composer.elapsedMs == 250 }
        await clock.untilSleeping()

        recorder.elapsedMs = 12_400
        clock.tick()
        await waitUntil("the second sample") { composer.elapsedMs == 12_400 }
        await clock.untilSleeping()

        #expect(clock.durations == [.milliseconds(250), .milliseconds(250), .milliseconds(250)])
        #expect(composer.phase == .recording)
    }

    @Test(arguments: RecordingExit.allCases)
    func theTickingStopsAndTheOutputIsGivenBackHoweverTheRecordingEnds(exit: RecordingExit) async {
        await composer.startRecording()
        await clock.untilSleeping()
        #expect(coordinator.isRecording)

        switch exit {
        case .stopped: composer.stopRecording()
        case .cancelled: composer.cancelRecording()
        case .reachedLimit: recorder.end(.reachedLimit, lengthMs: 60_000)
        case .interrupted: recorder.end(.interrupted, lengthMs: 3_000)
        case .failed: recorder.end(.failed, lengthMs: nil)
        case .endedWithNothing: recorder.end(.interrupted, lengthMs: nil)
        case .left: composer.leave()
        case .reset: composer.reset()
        }

        #expect(!coordinator.isRecording)
        #expect(coordinator.current == nil)
        await clock.untilIdle()
        #expect(clock.sleeping == 0)

        // A tick that is still on its way changes nothing.
        recorder.elapsedMs = 99_000
        clock.tick()
        await settle()
        #expect(composer.elapsedMs != 99_000)
        #expect(clock.started == 1)
    }

    /// The ticking task and the recorder's handler hold the composer weakly, so a composer that is let go is freed even
    /// while it sleeps, its recording is cancelled and the audio output is given back.
    @Test func aReleasedComposerCancelsItsRecordingAndNothingKeepsItAlive() async {
        var released: ChatVoiceComposer? = makeComposer()
        weak var observed: ChatVoiceComposer?
        observed = released
        await released?.startRecording()
        await clock.untilSleeping()
        #expect(coordinator.isRecording)

        released = nil

        #expect(observed == nil)
        #expect(recorder.calls == [.start, .cancel])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
        // The ticking task ended with its composer.
        await clock.untilIdle()
        #expect(clock.sleeping == 0)
    }

    @Test func theRecordersHandlerDoesNotKeepTheComposerAlive() {
        var made: ChatVoiceComposer? = makeComposer()
        weak var observed: ChatVoiceComposer?
        observed = made
        #expect(recorder.onEnded != nil)

        made = nil

        #expect(observed == nil)
        // The recorder still holds the handler, and it reaches nothing.
        recorder.fire(.reachedLimit, recorder.strayRecording(lengthMs: 60_000))
    }

    @Test func aReleasedComposerThatHoldsACardDeletesItsFileAndCancelsItsJob() async {
        languages.last = "th"
        var released: ChatVoiceComposer? = makeComposer()
        await released?.startRecording()
        released?.stopRecording()
        await waitForCalls(1)
        let file = recorder.files.first
        #expect(released?.phase == .review)
        #expect(file != nil)

        released = nil

        #expect(transcriber.wasCancelled(call: 0))
        #expect(recorder.files.isEmpty)
        #expect(recorder.calls.last == file.map { FakeRecorder.Call.discard($0) })
    }

    // MARK: - Ending a recording

    @Test func stoppingARecordingOfOneSecondOrMoreOpensTheCard() async throws {
        recorder.lengthMs = 1_000
        await composer.startRecording()
        let file = try #require(recorder.runningFile)

        composer.stopRecording()

        #expect(composer.phase == .review)
        #expect(composer.recording == ChatVoiceRecording(fileURL: file, durationMs: 1_000))
        #expect(composer.elapsedMs == 1_000)
        #expect(recorder.calls == [.start, .stop])
        #expect(recorder.files == [file])
        #expect(!coordinator.isRecording)
    }

    @Test func aRecordingUnderOneSecondIsDroppedWithItsFile() async throws {
        recorder.lengthMs = 999
        await composer.startRecording()
        let file = try #require(recorder.runningFile)

        composer.stopRecording()

        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(recorder.calls == [.start, .stop, .discard(file)])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
        await settle()
        #expect(transcriber.calls.isEmpty)
    }

    @Test func aStopThatCapturedNothingIsIdle() async {
        recorder.capturesNothing = true
        await composer.startRecording()

        composer.stopRecording()

        #expect(composer.phase == .idle)
        #expect(recorder.calls == [.start, .stop])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
    }

    @Test func theSixtySecondLimitEndsTheRecordingIntoTheCard() async throws {
        await composer.startRecording()
        let file = try #require(recorder.runningFile)

        recorder.end(.reachedLimit, lengthMs: 60_000)

        #expect(composer.phase == .review)
        #expect(composer.recording == ChatVoiceRecording(fileURL: file, durationMs: 60_000))
        #expect(composer.elapsedMs == 60_000)
        // The recorder had already ended it, so the composer asks it for nothing more.
        #expect(recorder.calls == [.start])
        #expect(recorder.files == [file])
        #expect(!coordinator.isRecording)
    }

    @Test func anInterruptionOfOneSecondOrMoreKeepsWhatWasCaptured() async throws {
        await composer.startRecording()
        let file = try #require(recorder.runningFile)

        recorder.end(.interrupted, lengthMs: 1_000)

        #expect(composer.phase == .review)
        #expect(composer.recording == ChatVoiceRecording(fileURL: file, durationMs: 1_000))
        #expect(recorder.calls == [.start])
        #expect(recorder.files == [file])
        #expect(!coordinator.isRecording)
    }

    @Test func anInterruptionUnderOneSecondIsDroppedWithItsFile() async throws {
        await composer.startRecording()
        let file = try #require(recorder.runningFile)

        recorder.end(.interrupted, lengthMs: 999)

        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(recorder.calls == [.start, .discard(file)])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
    }

    /// R17: a recording that failed hands over nothing and the recorder has deleted its file: back to idle, no card.
    @Test func aFailedRecordingReturnsToIdleWithNoCard() async {
        await composer.startRecording()

        recorder.end(.failed, lengthMs: nil)

        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(recorder.calls == [.start])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
        await settle()
        #expect(transcriber.calls.isEmpty)
    }

    /// A recorder that hands a file over with a failure has broken its word: the failure wins, there is no card, and the
    /// file does not stay behind with nobody to own it.
    @Test func aFailedEndThatHandsOverAFileAnywayStillEndsInIdleAndDropsTheFile() async {
        await composer.startRecording()
        let handedOver = recorder.strayRecording(lengthMs: 4_000)

        recorder.fire(.failed, handedOver)

        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(recorder.calls.last == .discard(handedOver.fileURL))
        #expect(!recorder.files.contains(handedOver.fileURL))
        #expect(!coordinator.isRecording)
        await settle()
        #expect(transcriber.calls.isEmpty)
    }

    @Test func anEndThatHandsOverNothingIsIdleWhateverItsKind() async {
        await composer.startRecording()

        recorder.end(.interrupted, lengthMs: nil)

        #expect(composer.phase == .idle)
        #expect(recorder.calls == [.start])
        #expect(!coordinator.isRecording)
    }

    @Test func cancelReturnsToIdleAndDeletesTheFile() async {
        await composer.startRecording()

        composer.cancelRecording()

        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(recorder.calls == [.start, .cancel])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
        #expect(coordinator.current == nil)
    }

    @Test func stopAndCancelOutsideARecordingDoNothing() async {
        composer.stopRecording()
        composer.cancelRecording()
        #expect(recorder.calls.isEmpty)

        await openCard()
        let calls = recorder.calls
        composer.stopRecording()
        composer.cancelRecording()

        #expect(recorder.calls == calls)
        #expect(composer.phase == .review)
        #expect(recorder.files.count == 1)
    }

    /// The recorder says a recording ended when this composer has none: a late word. Whatever it hands over belongs to
    /// no card, so its file is deleted through the recorder, and the card on screen is not touched.
    @Test func aLateEndOutsideARecordingChangesNothingAndDropsItsFile() async throws {
        await openCard()
        let card = try #require(composer.recording)
        let stray = recorder.strayRecording(lengthMs: 4_000)

        recorder.fire(.interrupted, stray)

        #expect(composer.phase == .review)
        #expect(composer.recording == card)
        #expect(recorder.calls.last == .discard(stray.fileURL))
        #expect(recorder.files == [card.fileURL])
    }

    @Test func aLateEndThatHandsOverTheCardsOwnFileKeepsIt() async throws {
        await openCard()
        let card = try #require(composer.recording)

        recorder.fire(.reachedLimit, card)

        #expect(composer.phase == .review)
        #expect(composer.recording == card)
        #expect(recorder.files == [card.fileURL])
        #expect(recorder.calls == [.start, .stop])
    }

    // MARK: - The card's language

    @Test func theCardStartsInTheRememberedLanguageWhenItCanBeWrittenDown() async {
        reading.code = "th"

        await openCard(in: "ru")

        #expect(composer.languageCode == "ru")
        await waitForCalls(1)
        #expect(transcriber.calls.map(\.languageCode) == ["ru"])
    }

    @Test func withNothingRememberedTheCardStartsInTheReadingLanguage() async {
        reading.code = "ru"

        await openCard(in: nil)

        #expect(composer.languageCode == "ru")
        await waitForCalls(1)
        #expect(transcriber.calls.map(\.languageCode) == ["ru"])
    }

    @Test func aRememberedLanguageThatCannotBeWrittenDownIsPassedOverForTheReadingLanguage() async {
        reading.code = "th"

        await openCard(in: "xx")

        #expect(composer.languageCode == "th")
        await waitForCalls(1)
        #expect(transcriber.calls.map(\.languageCode) == ["th"])
    }

    @Test func aReadingLanguageThatCannotBeWrittenDownLeavesTheChoiceToThePerson() async {
        reading.code = "en"

        await openCard(in: nil)

        #expect(composer.phase == .review)
        #expect(composer.languageCode == nil)
        #expect(composer.textState == .noLanguageChosen)
        await settle()
        #expect(transcriber.calls.isEmpty)
    }

    @Test func noReadingLanguageAndNothingUsableRememberedLeavesTheChoiceToThePerson() async {
        reading.code = nil

        await openCard(in: "xx")

        #expect(composer.languageCode == nil)
        #expect(composer.textState == .noLanguageChosen)
        await settle()
        #expect(transcriber.calls.isEmpty)
    }

    // MARK: - Writing the text down

    @Test func theCardStartsWritingAtOnceAndInstallsNothing() async throws {
        await openCard(in: "th")

        #expect(composer.textState == .writing)
        await waitForCalls(1)
        let call = try #require(transcriber.calls.first)
        #expect(call.recording == composer.recording)
        #expect(call.languageCode == "th")
        #expect(call.installingPack == false)
        #expect(transcriber.calls.count == 1)
    }

    @Test func aTextOutcomeIsTheReadyText() async {
        transcriber.script(.answers(.text(thai)))

        await openCard(in: "th")
        await waitForText(.ready(thai))

        #expect(composer.languageCode == "th")
        #expect(transcriber.calls.count == 1)
    }

    @Test func aTextWithNoWordsInItIsNothingHeard() async {
        transcriber.script(.answers(.text("  \n ")))

        await openCard(in: "th")
        await waitForText(.nothingHeard)
    }

    @Test func nothingHeardIsShown() async {
        transcriber.script(.answers(.nothingHeard))

        await openCard(in: "th")
        await waitForText(.nothingHeard)
    }

    @Test func aLanguageThatIsNotEnabledIsShown() async {
        transcriber.script(.answers(.notEnabled))

        await openCard(in: "th")
        await waitForText(.languageNotEnabled)
    }

    @Test func aMissingPackOffersTheDownloadWithNoProgress() async {
        transcriber.script(.answers(.packMissing))

        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))

        #expect(transcriber.calls.map(\.installingPack) == [false])
    }

    @Test func aFailureIsShown() async {
        transcriber.script(.answers(.failed))

        await openCard(in: "th")
        await waitForText(.failed)
    }

    // MARK: - Choosing the language

    /// Review Focus 3: the first job answers after the chip changed, with the text of the other language.
    @Test func aChipChangeWhileWritingIgnoresTheFirstJobsLateResult() async throws {
        transcriber.script(.waits, .answers(.text(russian)))
        await openCard(in: "th")
        await waitForCalls(1)

        composer.chooseLanguage("ru")
        await waitForText(.ready(russian))
        transcriber.release(call: 0, with: .text(thai))
        await settle()

        #expect(composer.languageCode == "ru")
        #expect(composer.textState == .ready(russian))
        #expect(languages.last == "ru")
        #expect(transcriber.wasCancelled(call: 0))
        #expect(!transcriber.wasCancelled(call: 1))
        // The same file was written down again, in the new language, and installed nothing.
        #expect(transcriber.calls.map(\.languageCode) == ["th", "ru"])
        #expect(transcriber.calls[0].recording == transcriber.calls[1].recording)
        #expect(transcriber.calls.map(\.installingPack) == [false, false])

        // What goes out is the new language's text.
        let card = try #require(composer.recording)
        composer.send()
        #expect(submitted.drafts == [ChatVoiceDraft(recording: card, transcript: russian, language: "ru")])
    }

    @Test func aChipChangeWhileWritingIgnoresTheFirstJobsLateResultWhateverTheOrder() async {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)
        composer.chooseLanguage("ru")
        await waitForCalls(2)

        // The first job answers before the second one does.
        transcriber.release(call: 0, with: .text(thai))
        await settle()
        #expect(composer.textState == .writing)
        #expect(composer.languageCode == "ru")

        transcriber.release(call: 1, with: .text(russian))
        await waitForText(.ready(russian))
        #expect(composer.languageCode == "ru")
    }

    /// The transcriber answers `.failed` for a call that was cancelled, after its own cleanup. The composer cancelled it
    /// itself, so that answer is never shown.
    @Test func aCancelledJobsFailedAnswerNeverShows() async {
        transcriber.script(.waitsAndFailsWhenCancelled, .waits)
        await openCard(in: "th")
        await waitForCalls(1)

        composer.chooseLanguage("ru")
        await waitForCalls(2)
        // The cancelled first job has answered `.failed` by now, and the second one is still being written.
        await settle()

        #expect(composer.textState == .writing)
        #expect(composer.languageCode == "ru")

        transcriber.release(call: 1, with: .text(russian))
        await waitForText(.ready(russian))
    }

    @Test func aChosenLanguageIsRememberedAndTheSameRecordingIsWrittenAgainInIt() async {
        transcriber.script(.answers(.nothingHeard), .answers(.text(russian)))
        await openCard(in: "th")
        await waitForText(.nothingHeard)

        composer.chooseLanguage("ru")
        await waitForText(.ready(russian))

        #expect(languages.last == "ru")
        #expect(composer.languageCode == "ru")
        #expect(transcriber.calls.map(\.languageCode) == ["th", "ru"])
        #expect(transcriber.calls[0].recording == transcriber.calls[1].recording)
        #expect(composer.phase == .review)
    }

    /// The chip offers only the codes that can be written down, so anything else must never reach what is remembered.
    @Test func aCodeThatCannotBeWrittenDownIsIgnored() async {
        transcriber.script(.answers(.text(thai)))
        await openCard(in: "th")
        await waitForText(.ready(thai))

        for code in ["en", "", "TH", "th-TH", "ru "] {
            composer.chooseLanguage(code)
        }
        await settle()

        #expect(composer.languageCode == "th")
        #expect(composer.textState == .ready(thai))
        #expect(languages.last == "th")
        #expect(transcriber.calls.count == 1)
    }

    @Test func choosingTheLanguageThatIsAlreadyChosenDoesNothing() async {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)

        // While the first job runs.
        composer.chooseLanguage("th")
        await settle()
        #expect(transcriber.calls.count == 1)
        #expect(composer.textState == .writing)

        // And after its text is ready.
        transcriber.release(call: 0, with: .text(thai))
        await waitForText(.ready(thai))
        composer.chooseLanguage("th")
        await settle()
        #expect(transcriber.calls.count == 1)
        #expect(composer.textState == .ready(thai))
    }

    @Test func aLanguageChosenOnTheNoLanguageCardStartsWriting() async {
        reading.code = "en"
        transcriber.script(.answers(.text(russian)))
        await openCard(in: nil)
        #expect(composer.textState == .noLanguageChosen)

        composer.chooseLanguage("ru")
        await waitForText(.ready(russian))

        #expect(composer.languageCode == "ru")
        #expect(languages.last == "ru")
        #expect(transcriber.calls.map(\.languageCode) == ["ru"])
    }

    @Test func choosingALanguageOutsideTheCardDoesNothing() async {
        composer.chooseLanguage("ru")
        #expect(composer.languageCode == nil)
        #expect(languages.last == nil)

        await composer.startRecording()
        composer.chooseLanguage("ru")
        #expect(composer.languageCode == nil)
        #expect(languages.last == nil)

        await settle()
        #expect(transcriber.calls.isEmpty)
    }

    // MARK: - The speech pack

    @Test func downloadingThePackInstallsAndWritesTheSameRecordingDownShowingItsProgress() async {
        transcriber.script(.answers(.packMissing), .waits)
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))

        let download = Task { await composer.downloadPack() }
        await waitForCalls(2)

        // The install is under way, and nothing has been reported yet.
        #expect(transcriber.calls.map(\.installingPack) == [false, true])
        #expect(transcriber.calls.map(\.languageCode) == ["ru", "ru"])
        #expect(transcriber.calls[0].recording == transcriber.calls[1].recording)
        #expect(composer.textState == .packMissing(progress: 0))

        transcriber.report(0.4, call: 1)
        await waitForText(.packMissing(progress: 0.4))
        transcriber.report(0.9, call: 1)
        await waitForText(.packMissing(progress: 0.9))

        transcriber.release(call: 1, with: .text(russian))
        await download.value

        #expect(composer.textState == .ready(russian))
        #expect(composer.languageCode == "ru")
    }

    @Test func aFailedInstallShowsFailed() async {
        transcriber.script(.answers(.packMissing), .answers(.failed))
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))

        await composer.downloadPack()

        #expect(composer.textState == .failed)
        #expect(transcriber.calls.map(\.installingPack) == [false, true])
    }

    /// A pack that was installed may be gone again after the span: a `.packMissing` answer is a normal state with a
    /// Download offer, never an error, even after a download.
    @Test func aPackThatIsMissingAgainAfterTheInstallOffersTheDownloadAgain() async {
        transcriber.script(.answers(.packMissing), .answers(.packMissing), .answers(.text(russian)))
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))

        await composer.downloadPack()
        #expect(composer.textState == .packMissing(progress: nil))

        await composer.downloadPack()
        #expect(composer.textState == .ready(russian))
        #expect(transcriber.calls.map(\.installingPack) == [false, true, true])
    }

    @Test func theInstallAppliesNothingHeardAndNotEnabledLikeAnyOtherOutcome() async {
        transcriber.script(.answers(.packMissing), .answers(.nothingHeard))
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))

        await composer.downloadPack()

        #expect(composer.textState == .nothingHeard)
    }

    @Test func downloadingOnlyWorksWhileTheCardOffersIt() async {
        // No card yet.
        await tapDownload()
        #expect(transcriber.calls.isEmpty)

        // While writing, when ready, and when the install is already running.
        transcriber.script(.waits, .answers(.packMissing), .waits)
        await openCard(in: "ru")
        await waitForCalls(1)
        await tapDownload()
        #expect(transcriber.calls.count == 1)
        #expect(composer.textState == .writing)

        transcriber.release(call: 0, with: .text(russian))
        await waitForText(.ready(russian))
        await tapDownload()
        #expect(transcriber.calls.count == 1)
        #expect(composer.textState == .ready(russian))

        // The card offers it, one tap starts the install, and a second tap during the install starts nothing.
        composer.chooseLanguage("th")
        await waitForText(.packMissing(progress: nil))
        let download = Task { await composer.downloadPack() }
        await waitForCalls(3)
        #expect(composer.textState == .packMissing(progress: 0))
        await tapDownload()
        #expect(transcriber.calls.count == 3)
        transcriber.release(call: 2, with: .text(thai))
        await download.value
        #expect(composer.textState == .ready(thai))
    }

    /// The install of a language the person has moved away from reports late: the card has moved on.
    @Test func aProgressReportOfAnAbandonedInstallChangesNothing() async {
        transcriber.script(.answers(.packMissing), .waits, .waits)
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))
        let download = Task { await composer.downloadPack() }
        await waitForCalls(2)

        composer.chooseLanguage("th")
        await waitForCalls(3)
        transcriber.report(0.7, call: 1)
        await settle()

        #expect(composer.textState == .writing)
        #expect(composer.languageCode == "th")

        // The abandoned install ends, late, with a text of the other language: still nothing.
        transcriber.release(call: 1, with: .text(russian))
        await download.value
        #expect(composer.textState == .writing)

        transcriber.release(call: 2, with: .text(thai))
        await waitForText(.ready(thai))
    }

    /// The abandoned install reports while a LATER install is on screen, which is the one state in which a stale report
    /// finds a card that shows install progress.
    @Test func aProgressReportOfAnEarlierInstallNeverLandsOnALaterInstall() async {
        transcriber.script(.answers(.packMissing), .waits, .answers(.packMissing), .waits)
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))
        let russianInstall = Task { await composer.downloadPack() }
        await waitForCalls(2)

        // The person moves to Thai, whose pack is missing too, and installs that one.
        composer.chooseLanguage("th")
        await waitForCalls(3)
        await waitForText(.packMissing(progress: nil))
        let thaiInstall = Task { await composer.downloadPack() }
        await waitForCalls(4)
        transcriber.report(0.2, call: 3)
        await waitForText(.packMissing(progress: 0.2))

        // The abandoned Russian install reports, late.
        transcriber.report(0.9, call: 1)
        await settle()

        #expect(composer.textState == .packMissing(progress: 0.2))
        #expect(composer.languageCode == "th")

        // It ends with a text, still late, and the Thai install goes on as if nothing had happened.
        transcriber.release(call: 1, with: .text(russian))
        await russianInstall.value
        #expect(composer.textState == .packMissing(progress: 0.2))
        transcriber.release(call: 3, with: .text(thai))
        await thaiInstall.value
        #expect(composer.textState == .ready(thai))
    }

    @Test func aProgressReportThatArrivesAfterTheAnswerChangesNothing() async {
        transcriber.script(.answers(.packMissing), .waits)
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))
        let download = Task { await composer.downloadPack() }
        await waitForCalls(2)

        transcriber.release(call: 1, with: .text(russian))
        await download.value
        transcriber.report(1.0, call: 1)
        await settle()

        #expect(composer.textState == .ready(russian))
    }

    @Test func aProgressReportOfTheOfferChangesNothing() async {
        transcriber.script(.answers(.packMissing))
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))

        transcriber.report(0.5, call: 0)
        await settle()

        #expect(composer.textState == .packMissing(progress: nil))
    }

    @Test func progressThatComesFromAnotherThreadReachesTheCardAndNeverGoesBackwards() async {
        transcriber.script(.answers(.packMissing), .waits)
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))
        let download = Task { await composer.downloadPack() }
        await waitForCalls(2)

        let transcriber = transcriber
        await Task.detached { transcriber.report(0.6, call: 1) }.value
        await waitForText(.packMissing(progress: 0.6))

        // A report that arrives out of order, a bad number and one outside 0 to 1.
        transcriber.report(0.3, call: 1)
        transcriber.report(.nan, call: 1)
        await settle()
        #expect(composer.textState == .packMissing(progress: 0.6))

        transcriber.report(7, call: 1)
        await waitForText(.packMissing(progress: 1))

        transcriber.release(call: 1, with: .text(russian))
        await download.value
    }

    /// Nothing is downloaded unasked: every job but the Download button's installs nothing.
    @Test func everyJobsFirstCallInstallsNothingAndOnlyDownloadInstalls() async {
        transcriber.script(.answers(.failed), .answers(.packMissing), .answers(.failed), .answers(.text(russian)))
        await openCard(in: "th")
        await waitForText(.failed)

        composer.retryTranscription()
        await waitForText(.packMissing(progress: nil))
        composer.chooseLanguage("ru")
        await waitForText(.failed)
        composer.retryTranscription()
        await waitForText(.ready(russian))

        #expect(transcriber.calls.map(\.installingPack) == [false, false, false, false])

        // The Download button is the one way to install.
        transcriber.script(.answers(.packMissing), .answers(.text(thai)))
        composer.chooseLanguage("th")
        await waitForText(.packMissing(progress: nil))
        await composer.downloadPack()
        #expect(transcriber.calls.map(\.installingPack) == [false, false, false, false, false, true])
    }

    // MARK: - Trying again

    @Test func tryingAgainAfterAFailureWritesTheSameRecordingDown() async {
        transcriber.script(.answers(.failed), .answers(.text(thai)))
        await openCard(in: "th")
        await waitForText(.failed)

        composer.retryTranscription()
        #expect(composer.textState == .writing)
        await waitForText(.ready(thai))

        #expect(transcriber.calls.map(\.languageCode) == ["th", "th"])
        #expect(transcriber.calls[0].recording == transcriber.calls[1].recording)
        #expect(transcriber.calls.map(\.installingPack) == [false, false])
    }

    @Test(arguments: [VoiceTranscriptionOutcome.nothingHeard, .notEnabled])
    func tryingAgainWorksFromNothingHeardAndFromALanguageThatIsNotEnabled(outcome: VoiceTranscriptionOutcome) async {
        transcriber.script(.answers(outcome), .answers(.text(thai)))
        await openCard(in: "th")
        await waitUntil("the first answer") { composer.textState != .writing }

        composer.retryTranscription()
        await waitForText(.ready(thai))

        #expect(transcriber.calls.count == 2)
    }

    @Test func tryingAgainDoesNothingWhereItHasNoMeaning() async {
        languages.last = "th"
        // Outside a card.
        composer.retryTranscription()
        await composer.startRecording()
        composer.retryTranscription()
        #expect(transcriber.calls.isEmpty)
        composer.stopRecording()

        // While writing.
        await waitForCalls(1)
        composer.retryTranscription()
        await settle()
        #expect(transcriber.calls.count == 1)
        #expect(composer.textState == .writing)

        // When ready.
        transcriber.release(call: 0, with: .text(thai))
        await waitForText(.ready(thai))
        composer.retryTranscription()
        await settle()
        #expect(transcriber.calls.count == 1)
        #expect(composer.textState == .ready(thai))
    }

    /// A missing pack has its own Download, so Try again is not the way out of it.
    @Test func tryingAgainDoesNothingWhileThePackIsMissing() async {
        transcriber.script(.answers(.packMissing))
        await openCard(in: "ru")
        await waitForText(.packMissing(progress: nil))

        composer.retryTranscription()
        await settle()

        #expect(transcriber.calls.count == 1)
        #expect(composer.textState == .packMissing(progress: nil))
    }

    @Test func tryingAgainDoesNothingWhenNoLanguageIsChosen() async {
        reading.code = "en"
        await openCard(in: nil)
        #expect(composer.textState == .noLanguageChosen)

        composer.retryTranscription()
        await settle()

        #expect(transcriber.calls.isEmpty)
        #expect(composer.textState == .noLanguageChosen)
    }

    // MARK: - Sending

    @Test func sendingReadyTextHandsOverTheTextAndItsLanguage() async throws {
        transcriber.script(.answers(.text(thai)))
        await openCard(in: "th")
        await waitForText(.ready(thai))
        let card = try #require(composer.recording)

        composer.send()

        #expect(submitted.drafts == [ChatVoiceDraft(recording: card, transcript: thai, language: "th")])
        // The card is gone, and nothing of it is left on the composer.
        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(composer.languageCode == nil)
        #expect(composer.elapsedMs == 0)
    }

    /// The language that goes out is the card's, not whatever is remembered: a remembered language that this iPhone
    /// cannot write down was passed over for the reading language.
    @Test func sendingHandsOverTheLanguageOfTheCardNotTheRememberedOne() async throws {
        reading.code = "th"
        transcriber.script(.answers(.text(thai)))
        await openCard(in: "xx")
        await waitForText(.ready(thai))
        let card = try #require(composer.recording)

        composer.send()

        #expect(submitted.drafts == [ChatVoiceDraft(recording: card, transcript: thai, language: "th")])
    }

    @Test(arguments: CardWithoutText.allCases)
    func sendingWithoutReadyTextHandsOverTheAudioOnly(situation: CardWithoutText) async throws {
        await reach(situation)
        let card = try #require(composer.recording)

        // In `.writing` Send waits for the text (R95); here the wait runs out, and the message goes audio only.
        await sendLettingTheWaitRunOut()

        #expect(submitted.drafts == [ChatVoiceDraft(recording: card, transcript: "", language: nil)])
        #expect(composer.phase == .idle)
    }

    /// From the moment of `send()` the outbox owns the file: the composer neither deletes nor keeps a claim on it.
    @Test func sendingKeepsTheFileForTheOutbox() async throws {
        transcriber.script(.answers(.text(thai)))
        await openCard(in: "th")
        await waitForText(.ready(thai))
        let card = try #require(composer.recording)
        let calls = recorder.calls

        composer.send()

        #expect(recorder.calls == calls)
        #expect(recorder.files == [card.fileURL])
        #expect(submitted.drafts.map(\.recording) == [card])
    }

    @Test func aSecondSendDoesNothing() async {
        transcriber.script(.answers(.text(thai)))
        await openCard(in: "th")
        await waitForText(.ready(thai))

        composer.send()
        composer.send()

        #expect(submitted.drafts.count == 1)
        #expect(composer.phase == .idle)
    }

    @Test func aSendFromInsideSubmitDoesNotSubmitTwice() async {
        let holder = Holder()
        let submitted = submitted
        let composer = makeComposer { draft in
            submitted.drafts.append(draft)
            // Bounded, so a composer that lets this go round again fails the count below instead of overflowing the stack.
            if submitted.drafts.count < 5 { holder.composer?.send() }
        }
        holder.composer = composer
        transcriber.script(.answers(.text(thai)))
        languages.last = "th"
        await composer.startRecording()
        composer.stopRecording()
        await waitUntil("the text") { composer.textState == .ready(thai) }

        composer.send()

        #expect(submitted.drafts.count == 1)
        #expect(composer.phase == .idle)
    }

    // MARK: - Send while the text is being written (R95)

    /// Replaces the plan's old test that Send in `.writing` handed `""` and `nil` at once: the spec's row says the text
    /// goes along unless it ends up empty, so Send waits for the answer and submits once, with the text.
    @Test func sendWhileWritingWaitsForTheTextAndSubmitsItOnce() async throws {
        transcriber.script(.waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let first = try #require(composer.recording)

        composer.send()

        #expect(submitted.drafts.isEmpty)
        #expect(composer.isSendPending)
        #expect(composer.phase == .review)
        #expect(!transcriber.wasCancelled(call: 0))
        await clock.untilSleeping()
        #expect(clock.durations.last == ChatVoiceComposer.sendWaitLimit)

        transcriber.release(call: 0, with: .text(thai))
        await waitUntil("the message is submitted") { !submitted.drafts.isEmpty }

        #expect(submitted.drafts == [ChatVoiceDraft(recording: first, transcript: thai, language: "th")])
        #expect(composer.phase == .idle)
        #expect(!composer.isSendPending)
        // The wait that bounded it ends, and changes nothing.
        clock.tick()
        await settle()
        #expect(submitted.drafts.count == 1)
    }

    @Test func sendWhileWritingGoesAudioOnlyForEveryAnswerThatIsNotText() async throws {
        let outcomes: [VoiceTranscriptionOutcome] = [.nothingHeard, .notEnabled, .packMissing, .failed, .text("  ")]
        for (index, outcome) in outcomes.enumerated() {
            transcriber.script(.waits)
            await openCard(in: "th")
            await waitForCalls(index + 1)
            let recording = try #require(composer.recording)

            composer.send()
            #expect(submitted.drafts.count == index)
            transcriber.release(call: index, with: outcome)
            await waitUntil("the message of \(outcome) is submitted") { submitted.drafts.count == index + 1 }

            #expect(submitted.drafts.last == ChatVoiceDraft(recording: recording, transcript: "", language: nil))
            #expect(composer.phase == .idle)
            #expect(!composer.isSendPending)
        }
        await settle()
        #expect(submitted.drafts.count == outcomes.count)
    }

    @Test func whenTheWaitRunsOutFirstTheMessageGoesAudioOnlyAndTheLateAnswerSendsNothing() async throws {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let first = try #require(composer.recording)
        composer.send()
        await clock.untilSleeping()

        clock.tick()
        await waitUntil("the message is submitted") { !submitted.drafts.isEmpty }

        #expect(submitted.drafts == [ChatVoiceDraft(recording: first, transcript: "", language: nil)])
        #expect(composer.phase == .idle)
        #expect(!composer.isSendPending)
        #expect(transcriber.wasCancelled(call: 0))

        // The first message's job answers while the composer is idle, and changes nothing.
        transcriber.release(call: 0, with: .text(thai))
        await settle()
        #expect(composer.phase == .idle)
        #expect(submitted.drafts.count == 1)

        // The next message works as if the first one had never been written down.
        await composer.startRecording()
        composer.stopRecording()
        await waitForCalls(2)
        #expect(composer.textState == .writing)
        transcriber.release(call: 1, with: .text(russian))
        await waitForText(.ready(russian))
        #expect(composer.recording != first)
        #expect(submitted.drafts.count == 1)
    }

    @Test func aSecondSendWhilePendingSubmitsNothingMore() async throws {
        transcriber.script(.waits)
        await openCard(in: "th")
        await waitForCalls(1)
        composer.send()
        await clock.untilSleeping()
        let waits = clock.started

        composer.send()
        await settle()
        #expect(clock.started == waits, "one wait, not two")
        transcriber.release(call: 0, with: .text(thai))
        await waitUntil("the message is submitted") { !submitted.drafts.isEmpty }
        await settle()

        #expect(submitted.drafts.count == 1)
        #expect(submitted.drafts.first?.transcript == thai)
    }

    @Test func leaveWhilePendingSubmitsNothingKeepsTheCardAndALaterSendCarriesTheText() async throws {
        transcriber.script(.waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let first = try #require(composer.recording)
        composer.send()
        await clock.untilSleeping()

        composer.leave()

        #expect(!composer.isSendPending)
        #expect(composer.phase == .review)
        #expect(!transcriber.wasCancelled(call: 0))
        // The bound has gone with the pending send.
        await waitUntil("the wait is given up") { clock.sleeping == 0 }
        // The job's answer lands on the card as before, and submits nothing.
        transcriber.release(call: 0, with: .text(thai))
        await waitForText(.ready(thai))
        await settle()
        #expect(submitted.drafts.isEmpty)

        composer.send()
        #expect(submitted.drafts == [ChatVoiceDraft(recording: first, transcript: thai, language: "th")])
    }

    @Test func resetWhilePendingSubmitsNothingAndDeletesTheCardsFile() async throws {
        transcriber.script(.waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let first = try #require(composer.recording)
        composer.send()
        await clock.untilSleeping()

        composer.reset()

        #expect(!composer.isSendPending)
        #expect(composer.phase == .idle)
        #expect(!recorder.files.contains(first.fileURL))
        transcriber.release(call: 0, with: .text(thai))
        await waitUntil("the wait is given up") { clock.sleeping == 0 }
        await settle()
        #expect(submitted.drafts.isEmpty)
    }

    /// While the send waits, nothing else may change the card it is about to send: Record again, the language, Try again
    /// and Download do nothing (the card has them disabled), and the one submit carries the text of the card as it was.
    @Test func whileASendIsPendingTheCardsOtherActionsDoNothing() async throws {
        transcriber.script(.waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let first = try #require(composer.recording)
        composer.send()

        composer.chooseLanguage("ru")
        composer.retryTranscription()
        await composer.recordAgain()
        await composer.downloadPack()

        #expect(composer.languageCode == "th")
        #expect(composer.recording == first)
        #expect(composer.phase == .review)
        #expect(composer.isSendPending)
        #expect(transcriber.calls.count == 1)
        #expect(recorder.files.contains(first.fileURL))

        transcriber.release(call: 0, with: .text(thai))
        await waitUntil("the message is submitted") { !submitted.drafts.isEmpty }
        #expect(submitted.drafts == [ChatVoiceDraft(recording: first, transcript: thai, language: "th")])
    }

    /// A card that starts no job has no new generation of its own to protect it, so it is the one place where only the
    /// end of the earlier card stands between a late result and the screen.
    @Test(arguments: CardEnd.allCases)
    func aLateResultNeverLandsOnANextCardThatStartsNoJob(end: CardEnd) async {
        transcriber.script(.waits)
        await openCard(in: "th")
        await waitForCalls(1)

        switch end {
        case .sent:
            // Send waits for the text; the wait runs out first, and the message goes audio only.
            composer.send()
            await clock.untilSleeping()
            clock.tick()
            await waitUntil("the message went") { composer.phase == .idle }
            await composer.startRecording()
        case .recordedAgain:
            await composer.recordAgain()
        case .reset:
            composer.reset()
            await composer.startRecording()
        }
        // By the next card the iPhone has no language to start it in.
        languages.last = nil
        reading.code = nil
        composer.stopRecording()
        #expect(composer.textState == .noLanguageChosen)

        transcriber.release(call: 0, with: .text(thai))
        await settle()

        #expect(composer.phase == .review)
        #expect(composer.textState == .noLanguageChosen)
        #expect(composer.languageCode == nil)
        #expect(transcriber.calls.count == 1)
    }

    @Test func aResultThatArrivesAfterASendNeverLandsOnTheNextCard() async {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)
        // Send waits for the text; the wait runs out first, and the message goes audio only.
        composer.send()
        await clock.untilSleeping()
        clock.tick()
        await waitUntil("the first message went") { submitted.drafts.count == 1 }

        await openCard(in: "th")
        await waitForCalls(2)
        // The earlier message's text arrives now, while the new card is still being written.
        transcriber.release(call: 0, with: .text(thai))
        await settle()

        #expect(composer.phase == .review)
        #expect(composer.textState == .writing)
        #expect(submitted.drafts.count == 1)
        composer.send()
        await clock.untilSleeping()
        clock.tick()
        await waitUntil("the second message went") { submitted.drafts.count == 2 }
        #expect(submitted.drafts.count == 2)
        #expect(submitted.drafts[1].transcript == "")
        #expect(submitted.drafts[1].language == nil)
    }

    @Test func afterSendingTheComposerCanRecordAgainWithoutAnythingLeftOver() async {
        transcriber.script(.answers(.text(thai)), .waits)
        await openCard(in: "th")
        await waitForText(.ready(thai))
        composer.send()

        await composer.startRecording()

        #expect(composer.phase == .recording)
        #expect(composer.recording == nil)
        composer.stopRecording()
        #expect(composer.textState == .writing)
        #expect(composer.languageCode == "th")
        #expect(recorder.files.count == 2)
    }

    // MARK: - Recording again

    @Test func recordAgainDeletesTheFirstFileAndStartsANewRecording() async throws {
        await openCard(in: "th")
        let first = try #require(composer.recording)

        await composer.recordAgain()

        #expect(recorder.calls == [.start, .stop, .discard(first.fileURL), .start])
        #expect(!recorder.files.contains(first.fileURL))
        #expect(recorder.files.count == 1)
        #expect(composer.phase == .recording)
        #expect(composer.recording == nil)
        #expect(coordinator.isRecording)
        #expect(submitted.drafts.isEmpty)
    }

    /// Review Focus 3, the other half: the discarded recording's job answers while the new recording runs, and again
    /// when its card is on screen.
    @Test func aLateResultOfTheDiscardedRecordingNeverLandsOnTheNewRecordingOrTheNewCard() async throws {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let first = try #require(composer.recording)

        await composer.recordAgain()
        #expect(transcriber.wasCancelled(call: 0))
        transcriber.release(call: 0, with: .text(thai))
        await settle()
        // The new recording is running and nothing has changed under it.
        #expect(composer.phase == .recording)
        #expect(composer.recording == nil)

        composer.stopRecording()
        await waitForCalls(2)
        let second = try #require(composer.recording)
        #expect(second != first)
        #expect(composer.textState == .writing)
        #expect(transcriber.calls[1].recording == second)

        transcriber.release(call: 1, with: .text(russian))
        await waitForText(.ready(russian))
        composer.send()
        #expect(submitted.drafts == [ChatVoiceDraft(recording: second, transcript: russian, language: "th")])
    }

    @Test func aLateResultOfTheDiscardedRecordingStillNeverLandsWhenItArrivesAfterTheNewCardOpened() async throws {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)

        await composer.recordAgain()
        composer.stopRecording()
        await waitForCalls(2)
        // The discarded recording's job answers only now, with the new card on screen.
        transcriber.release(call: 0, with: .text(thai))
        await settle()

        #expect(composer.phase == .review)
        #expect(composer.textState == .writing)
        let second = try #require(composer.recording)
        await sendLettingTheWaitRunOut()
        #expect(submitted.drafts == [ChatVoiceDraft(recording: second, transcript: "", language: nil)])
    }

    @Test func aRecordingThatIsCancelledAfterRecordAgainLeavesTheNextCardUntouchedByTheOldJob() async throws {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)

        await composer.recordAgain()
        composer.cancelRecording()
        #expect(composer.phase == .idle)
        #expect(recorder.files.isEmpty)

        await composer.startRecording()
        composer.stopRecording()
        await waitForCalls(2)
        transcriber.release(call: 0, with: .text(thai))
        await settle()

        #expect(composer.textState == .writing)
        let card = try #require(composer.recording)
        await sendLettingTheWaitRunOut()
        #expect(submitted.drafts == [ChatVoiceDraft(recording: card, transcript: "", language: nil)])
    }

    @Test func recordAgainWithADeniedMicrophoneLeavesNoCardAndNoFile() async {
        await openCard(in: "th")
        recorder.permission = .denied

        await composer.recordAgain()

        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(composer.showsMicrophoneDenied)
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
    }

    @Test func recordAgainOutsideACardDoesNothing() async {
        await composer.recordAgain()
        #expect(recorder.calls.isEmpty)

        await composer.startRecording()
        await composer.recordAgain()
        #expect(recorder.calls == [.start])
        #expect(composer.phase == .recording)
    }

    // MARK: - Leaving

    @Test func leavingMidRecordingStopsItIntoTheCardAndStopsEveryOutput() async throws {
        let stopped = Order()
        coordinator.register(.voiceMessage) { stopped.add("voice message") }
        coordinator.register(.speech) { stopped.add("speech") }
        languages.last = "th"
        recorder.lengthMs = 7_000
        await composer.startRecording()
        let file = try #require(recorder.runningFile)
        stopped.clear()

        composer.leave()

        #expect(recorder.calls == [.start, .stop])
        #expect(composer.phase == .review)
        #expect(composer.recording == ChatVoiceRecording(fileURL: file, durationMs: 7_000))
        #expect(composer.elapsedMs == 7_000)
        #expect(recorder.files == [file])
        #expect(Set(stopped.events) == ["voice message", "speech"])
        #expect(!coordinator.isRecording)
        #expect(coordinator.current == nil)
        // Writing started: the card is as if the person had pressed stop.
        await waitForCalls(1)
        #expect(transcriber.calls.first?.recording == composer.recording)
    }

    @Test func leavingMidRecordingUnderOneSecondDropsTheRecording() async throws {
        recorder.lengthMs = 400
        await composer.startRecording()
        let file = try #require(recorder.runningFile)

        composer.leave()

        #expect(composer.phase == .idle)
        #expect(recorder.calls == [.start, .stop, .discard(file)])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
    }

    /// A card survives leaving the conversation, and so does the job that writes its text: its result lands on the card,
    /// so the person who comes back finds the text, not a text that never arrives.
    @Test func leavingWithACardKeepsItAndItsRunningJob() async throws {
        let stopped = Order()
        coordinator.register(.voiceMessage) { stopped.add("voice message") }
        transcriber.script(.waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let card = try #require(composer.recording)
        // The recording that made the card stopped the voice message once already.
        stopped.clear()

        composer.leave()
        #expect(!transcriber.wasCancelled(call: 0))
        transcriber.release(call: 0, with: .text(thai))
        await waitForText(.ready(thai))

        #expect(stopped.events == ["voice message"])
        #expect(composer.phase == .review)
        #expect(composer.recording == card)
        #expect(recorder.files == [card.fileURL])
        #expect(!recorder.calls.contains(.cancel))
        composer.send()
        #expect(submitted.drafts == [ChatVoiceDraft(recording: card, transcript: thai, language: "th")])
    }

    @Test func leavingWhileIdleStopsEveryOutputAndChangesNothingElse() {
        let stopped = Order()
        coordinator.register(.voiceMessage) { stopped.add("voice message") }
        coordinator.register(.speech) { stopped.add("speech") }

        composer.leave()

        #expect(Set(stopped.events) == ["voice message", "speech"])
        #expect(composer.phase == .idle)
        #expect(recorder.calls.isEmpty)
    }

    @Test func leavingTakesTheMicrophoneNoticeAway() async {
        recorder.permission = .denied
        await composer.startRecording()
        #expect(composer.showsMicrophoneDenied)

        composer.leave()

        #expect(composer.showsMicrophoneDenied == false)
    }

    // MARK: - Resetting

    @Test func resettingMidRecordingCancelsItAndDeletesTheFile() async {
        await composer.startRecording()

        composer.reset()

        #expect(composer.phase == .idle)
        #expect(recorder.calls == [.start, .cancel])
        #expect(recorder.files.isEmpty)
        #expect(!coordinator.isRecording)
        await clock.untilIdle()
    }

    @Test func resettingWithACardDeletesItsFileAndALateResultLandsOnNothing() async throws {
        transcriber.script(.waits, .waits)
        await openCard(in: "th")
        await waitForCalls(1)
        let card = try #require(composer.recording)

        composer.reset()

        #expect(composer.phase == .idle)
        #expect(composer.recording == nil)
        #expect(recorder.calls == [.start, .stop, .discard(card.fileURL)])
        #expect(recorder.files.isEmpty)
        #expect(transcriber.wasCancelled(call: 0))

        // The old job answers while idle, and after a new card has opened.
        transcriber.release(call: 0, with: .text(thai))
        await settle()
        #expect(composer.phase == .idle)
        await composer.startRecording()
        composer.stopRecording()
        await waitForCalls(2)
        #expect(composer.textState == .writing)
        await sendLettingTheWaitRunOut()
        #expect(submitted.drafts.count == 1)
        #expect(submitted.drafts.first?.transcript == "")
    }

    // MARK: - The registry

    @Test func theRegistryHandsOutOneComposerPerAccountWhateverTheSpelling() {
        let made = Made()
        let registry = makeRegistry(made)

        let friend = registry.composer(for: "@Friend")

        #expect(registry.composer(for: "@friend") === friend)
        #expect(registry.composer(for: "friend") === friend)
        #expect(registry.composer(for: " @FRIEND ") === friend)
        let other = registry.composer(for: "@other")
        #expect(other !== friend)
        #expect(registry.composer(for: "@Other") === other)
        #expect(made.handles == ["@Friend", "@other"])
    }

    @Test func resettingTheRegistryCancelsRecordingsAndDeletesEveryCardsFile() async throws {
        let made = Made()
        let registry = makeRegistry(made)
        let carded = registry.composer(for: "@a")
        let recording = registry.composer(for: "@b")
        let idle = registry.composer(for: "@c")
        made.recorders[0].lengthMs = 4_000
        languages.last = "th"
        await carded.startRecording()
        carded.stopRecording()
        let cardFile = try #require(carded.recording?.fileURL)
        await recording.startRecording()
        #expect(coordinator.isRecording)

        registry.reset()

        #expect(made.recorders[0].files.isEmpty)
        #expect(made.recorders[0].calls.last == .discard(cardFile))
        #expect(made.recorders[1].files.isEmpty)
        #expect(made.recorders[1].calls.last == .cancel)
        #expect(made.recorders[2].calls.isEmpty)
        #expect(!coordinator.isRecording)
        #expect(carded.phase == .idle)
        #expect(recording.phase == .idle)
        #expect(idle.phase == .idle)

        // The registry has forgotten them all: the next ask makes a new composer.
        #expect(registry.composer(for: "@a") !== carded)
        #expect(made.handles == ["@a", "@b", "@c", "@a"])
    }

    @Test func aResultThatArrivesAfterTheRegistryWasResetLandsOnNothing() async {
        let made = Made()
        let registry = makeRegistry(made)
        let carded = registry.composer(for: "@a")
        transcriber.script(.waits)
        languages.last = "th"
        await carded.startRecording()
        carded.stopRecording()
        await waitForCalls(1)

        registry.reset()
        transcriber.release(call: 0, with: .text(thai))
        await settle()

        #expect(carded.phase == .idle)
        carded.send()
        #expect(submitted.drafts.isEmpty)
    }

    // MARK: - Helpers for the cards that have no text

    /// A tap on Download that the test does not wait for, so that a tap which wrongly starts an install shows up as a
    /// wrong count and not as a test that waits for ever.
    private func tapDownload() async {
        Task { await composer.downloadPack() }
        await settle()
    }

    /// The card ends up in `situation`: a state in which Send hands over the audio only.
    private func reach(_ situation: CardWithoutText) async {
        languages.last = "th"
        switch situation {
        case .writing:
            transcriber.script(.waits)
            await openCard(in: "th")
            await waitForCalls(1)
        case .nothingHeard:
            transcriber.script(.answers(.nothingHeard))
            await openCard(in: "th")
            await waitForText(.nothingHeard)
        case .languageNotEnabled:
            transcriber.script(.answers(.notEnabled))
            await openCard(in: "th")
            await waitForText(.languageNotEnabled)
        case .packMissing:
            transcriber.script(.answers(.packMissing))
            await openCard(in: "ru")
            await waitForText(.packMissing(progress: nil))
        case .installing:
            transcriber.script(.answers(.packMissing), .waits)
            await openCard(in: "ru")
            await waitForText(.packMissing(progress: nil))
            Task { await composer.downloadPack() }
            await waitForText(.packMissing(progress: 0))
            await waitForCalls(2)
        case .failed:
            transcriber.script(.answers(.failed))
            await openCard(in: "th")
            await waitForText(.failed)
        case .noLanguageChosen:
            reading.code = "en"
            await openCard(in: nil)
            #expect(composer.textState == .noLanguageChosen)
        }
    }

    private func makeRegistry(_ made: Made) -> ChatVoiceComposerRegistry {
        ChatVoiceComposerRegistry { [self] handle in
            let recorder = FakeRecorder()
            made.handles.append(handle)
            made.recorders.append(recorder)
            return makeComposer(recorder: recorder)
        }
    }
}

// MARK: - Cases

/// Every way a recording can end, for the checks that must hold for all of them.
nonisolated enum RecordingExit: CaseIterable, Sendable {
    case stopped
    case cancelled
    case reachedLimit
    case interrupted
    case failed
    case endedWithNothing
    case left
    case reset
}

/// The ways a card ends and another recording begins.
nonisolated enum CardEnd: CaseIterable, Sendable {
    case sent
    case recordedAgain
    case reset
}

/// Every state of the card whose Send has no text to hand over.
nonisolated enum CardWithoutText: CaseIterable, Sendable {
    case writing
    case nothingHeard
    case languageNotEnabled
    case packMissing
    case installing
    case failed
    case noLanguageChosen
}

// MARK: - Fakes

/// A recorder that remembers what it was asked and records nothing. Its files live on a virtual disk: `start` makes one,
/// and only `cancel` and `discard`, the recorder's own ways to delete, take one away.
@MainActor
private final class FakeRecorder: VoiceRecording {
    enum Call: Equatable {
        case requestPermission
        case start
        case stop
        case cancel
        case discard(URL)
    }

    /// Every call the composer made, in order.
    private(set) var calls: [Call] = []
    var permission: VoiceRecordingPermission = .granted
    /// What the system's question is answered with, when it is not held.
    var allows = true
    /// Holds the system's question until `answerPermissionQuestion`.
    var holdsPermissionQuestion = false
    var failsToStart = false
    /// How long the recording is when the composer stops it, in milliseconds.
    var lengthMs = 5_000
    /// A stop that holds nothing: the recorder deletes the file itself and answers nil.
    var capturesNothing = false
    var elapsedMs = 0
    var onEnded: (@MainActor (VoiceRecordingEnd, ChatVoiceRecording?) -> Void)?
    /// Runs inside `start()`, before it answers.
    var onStart: (@MainActor () -> Void)?

    /// The files that exist.
    private(set) var files: Set<URL> = []
    /// The file of the recording that runs now.
    private(set) var runningFile: URL?
    private var takes = 0
    private var question: CheckedContinuation<Bool, Never>?

    private func makeFile(_ kind: String) -> URL {
        takes += 1
        let url = URL(fileURLWithPath: "/fake-recordings/\(kind)-\(takes).m4a")
        files.insert(url)
        return url
    }

    func requestPermission() async -> Bool {
        calls.append(.requestPermission)
        let allowed: Bool
        if holdsPermissionQuestion {
            allowed = await withCheckedContinuation { question = $0 }
        } else {
            allowed = allows
        }
        permission = allowed ? .granted : .denied
        return allowed
    }

    func answerPermissionQuestion(_ allowed: Bool) {
        question?.resume(returning: allowed)
        question = nil
    }

    func start() throws {
        calls.append(.start)
        onStart?()
        guard !failsToStart, runningFile == nil else { throw VoiceRecordingError.cannotStart }
        runningFile = makeFile("take")
    }

    func stop() -> ChatVoiceRecording? {
        calls.append(.stop)
        guard let file = runningFile else { return nil }
        runningFile = nil
        guard !capturesNothing else {
            files.remove(file)
            return nil
        }
        return ChatVoiceRecording(fileURL: file, durationMs: lengthMs)
    }

    func cancel() {
        calls.append(.cancel)
        guard let file = runningFile else { return }
        runningFile = nil
        files.remove(file)
    }

    func discard(_ recording: ChatVoiceRecording) {
        calls.append(.discard(recording.fileURL))
        files.remove(recording.fileURL)
    }

    /// The recorder ends the recording by itself (the limit, the system, a failure): it is idle, then it says so.
    /// `lengthMs` is nil when nothing was captured, and always so for a failure, whose file the recorder deletes.
    func end(_ kind: VoiceRecordingEnd, lengthMs: Int?) {
        guard let file = runningFile else { return }
        runningFile = nil
        guard let lengthMs, kind != .failed else {
            files.remove(file)
            onEnded?(kind, nil)
            return
        }
        onEnded?(kind, ChatVoiceRecording(fileURL: file, durationMs: lengthMs))
    }

    /// Says a recording ended, whatever the recorder is doing: a late word.
    func fire(_ kind: VoiceRecordingEnd, _ captured: ChatVoiceRecording?) {
        onEnded?(kind, captured)
    }

    /// A recording that exists on the disk and that no card holds.
    func strayRecording(lengthMs: Int) -> ChatVoiceRecording {
        ChatVoiceRecording(fileURL: makeFile("stray"), durationMs: lengthMs)
    }
}

/// The clock of the ticking task: a sleep lasts until the test ticks it, and a cancelled sleep ends at once.
@MainActor
private final class StepClock {
    private var waiting: CheckedContinuation<Void, any Error>?
    /// Sleeps begun, ever.
    private(set) var started = 0
    /// Sleeps that have begun and not ended.
    private(set) var sleeping = 0
    /// The length each sleep was asked for.
    private(set) var durations: [Duration] = []

    func sleep(_ duration: Duration) async throws {
        started += 1
        sleeping += 1
        durations.append(duration)
        defer { sleeping -= 1 }
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                waiting = continuation
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiting() }
        }
    }

    /// Ends the sleep that is under way.
    func tick() {
        let continuation = waiting
        waiting = nil
        continuation?.resume()
    }

    private func cancelWaiting() {
        let continuation = waiting
        waiting = nil
        continuation?.resume(throwing: CancellationError())
    }

    /// Waits until a sleep is under way.
    func untilSleeping() async {
        for _ in 0..<5_000 {
            if waiting != nil { return }
            await Task.yield()
        }
        Issue.record("Never happened: the ticking task went to sleep")
    }

    /// Waits until no sleep is under way.
    func untilIdle() async {
        for _ in 0..<5_000 {
            if sleeping == 0 { return }
            await Task.yield()
        }
        Issue.record("Never happened: the ticking task ended")
    }
}

/// What the composer handed to `submit`, in order.
@MainActor
private final class Submitted {
    var drafts: [ChatVoiceDraft] = []
}

/// The chat's reading language, which the test changes under the composer.
@MainActor
private final class ReadingChoice {
    var code: String?
}

/// A log of what happened, in the order it happened, across the fakes.
@MainActor
private final class Order {
    private(set) var events: [String] = []

    func add(_ event: String) { events.append(event) }
    func clear() { events = [] }
}

/// A place for a composer that its own `submit` closure needs to reach.
@MainActor
private final class Holder {
    var composer: ChatVoiceComposer?
}

/// What a registry's `make` closure built.
@MainActor
private final class Made {
    var handles: [String] = []
    var recorders: [FakeRecorder] = []
}
