//
//  ChatVoiceRecorderTests.swift
//  Marauders
//

import AVFoundation
import Foundation
import Testing
import UIKit

@testable import Marauders

/// The voice recorder over a fake engine and a fake audio session: the Simulator has no microphone, and a test has to be
/// able to make the system end a recording whenever it likes.
///
/// What these tests guard most is the plan's first failure mode: a recording that ends in ANY way but a clean stop must
/// not leave the audio session in recording mode, or the feed is silent afterwards. So every way out is checked on its
/// own against the session's FINAL state, against the exact calls the recorder made to the system, in order, and
/// against the notifications it listens to, which must be gone.
///
/// Nothing here may touch the real audio session: on the Simulator, activating a record category blocks the main thread
/// for good (there is no microphone to wait for). The system's side of the seams is proven on a phone.
///
/// A class, so each test's own folder is removed after it.
@MainActor
final class ChatVoiceRecorderTests {
    // MARK: - Fakes

    /// What the audio session is set to: the three things a recording must hand back as it found them.
    struct SessionState: Equatable, Sendable {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions

        /// What the feed sets (`VideoPlaybackConfigurator`), and so what it expects back after a recording.
        static let feed = SessionState(category: .playback, mode: .moviePlayback, options: [.defaultToSpeaker])
        /// Something else, so a recorder that puts back a state of its own choosing cannot pass.
        static let ambientMixing = SessionState(category: .ambient, mode: .default, options: [.mixWithOthers])
        /// What a session holds before anything configures it.
        static let systemDefault = SessionState(category: .soloAmbient, mode: .default, options: [])
        /// What the recorder sets while it records.
        static let recording = SessionState(
            category: .playAndRecord, mode: .default, options: [.defaultToSpeaker])
    }

    /// Everything the recorder asks of the system, in the order it asks.
    enum Event: Equatable {
        case setCategory(AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)
        case setActive(Bool)
        case recordFor(seconds: TimeInterval)
        case stopEngine
        case ended(VoiceRecordingEnd)
    }

    enum Refused: Error { case category, activation, engine }

    @MainActor
    final class EventLog {
        private(set) var events: [Event] = []
        func add(_ event: Event) { events.append(event) }
    }

    @MainActor
    final class FakeAudioSession: VoiceAudioSession {
        private let log: EventLog
        private(set) var state: SessionState
        /// The category the session refuses to switch to, like a session that cannot change while a call is on.
        var refusedCategory: AVAudioSession.Category?
        var activationFails = false
        var permission = VoiceRecordingPermission.granted
        var answerToRequest = true
        private(set) var requests = 0

        init(log: EventLog, state: SessionState = .feed) {
            self.log = log
            self.state = state
        }

        func start(from state: SessionState) { self.state = state }

        var category: AVAudioSession.Category { state.category }
        var mode: AVAudioSession.Mode { state.mode }
        var categoryOptions: AVAudioSession.CategoryOptions { state.options }

        func setCategory(
            _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
        ) throws {
            log.add(.setCategory(category, mode, options))
            if category == refusedCategory { throw Refused.category }
            state = SessionState(category: category, mode: mode, options: options)
        }

        func setActive(_ active: Bool) throws {
            log.add(.setActive(active))
            if active && activationFails { throw Refused.activation }
        }

        var recordPermission: VoiceRecordingPermission { permission }

        func requestRecordPermission() async -> Bool {
            requests += 1
            return answerToRequest
        }
    }

    @MainActor
    final class FakeEngine: VoiceRecorderEngine {
        let url: URL
        private let log: EventLog
        /// Seconds recorded, set by the test as the recording goes on.
        var currentTime: TimeInterval = 0
        /// As `AVAudioRecorder.isRecording` is: true once recording has started, false once it has stopped, whoever
        /// stopped it.
        var isRecording = false
        var onFinished: (@MainActor (Bool) -> Void)?
        var recordSucceeds = true
        /// `AVAudioRecorder` tells its delegate about a `stop()` too.
        var finishesWhenStopped = false
        /// Runs as the engine starts to record: a test makes the time pass in it, as a microphone that is slow to come up
        /// does.
        var onRecord: (@MainActor () -> Void)?
        private(set) var stops = 0

        init(url: URL, log: EventLog) {
            self.url = url
            self.log = log
        }

        func record(forDuration duration: TimeInterval) -> Bool {
            log.add(.recordFor(seconds: duration))
            // The real recorder creates its file as it starts, and leaves it there when it cannot go on.
            FileManager.default.createFile(atPath: url.path, contents: Data("audio".utf8))
            isRecording = recordSucceeds
            onRecord?()
            return recordSucceeds
        }

        func stop() {
            stops += 1
            log.add(.stopEngine)
            // As `AVAudioRecorder.currentTime` is once the recorder has stopped: so a length read after the stop is 0.
            isRecording = false
            currentTime = 0
            if finishesWhenStopped { onFinished?(true) }
        }

        /// The engine stops itself at the duration it was given: it is not recording any more, but its delegate has not
        /// told anyone yet (the real one tells a moment later, through a hop to the main actor). `AVAudioRecorder.h`
        /// says `currentTime` is only valid while recording, so what it reads from now on is the test's to set: 0, as the
        /// real recorder is said to read, or a stale value, or nonsense. The recorder must believe none of them.
        func stopsItself(reading seconds: TimeInterval = 0) {
            isRecording = false
            currentTime = seconds
        }

        /// Something else stopped the engine: a call, an alarm, a lost device, a failure. The same state as
        /// `stopsItself`, and the same promise of nothing for `currentTime`.
        func stoppedBySystem(reading seconds: TimeInterval = 0) {
            isRecording = false
            currentTime = seconds
        }

        /// The engine stops itself and then tells, as `AVAudioRecorder` does at the duration it was given, or when it
        /// fails.
        func finish(successfully: Bool) {
            stopsItself()
            onFinished?(successfully)
        }
    }

    /// Makes the engines the recorder asks for, and keeps them so a test can drive the latest.
    @MainActor
    final class Engines {
        private let log: EventLog
        private(set) var made: [FakeEngine] = []
        var refusesToMake = false
        var recordSucceeds = true
        var finishesWhenStopped = false
        var onRecord: (@MainActor () -> Void)?

        init(log: EventLog) { self.log = log }

        func make(_ url: URL) throws -> FakeEngine {
            if refusesToMake { throw Refused.engine }
            let engine = FakeEngine(url: url, log: log)
            engine.recordSucceeds = recordSucceeds
            engine.finishesWhenStopped = finishesWhenStopped
            engine.onRecord = onRecord
            made.append(engine)
            return engine
        }
    }

    /// The monotonic clock the recorder times a stopped engine by. The test moves it.
    @MainActor
    final class FakeClock {
        /// Not 0, so a recorder that forgets to take the start away reads a nonsense length.
        private(set) var nowMs = 1_000_000

        func advance(byMs milliseconds: Int) { nowMs += milliseconds }
    }

    /// A notification center that records what is registered with it: how many observers there are, and the block of
    /// each. A test can then say that none is left, and can hand a block a notification that was already on its way when
    /// its observer was removed.
    final class RecordingNotificationCenter: NotificationCenter, @unchecked Sendable {
        private struct Registration {
            let name: Notification.Name?
            let block: @Sendable (Notification) -> Void
        }

        private let lock = NSLock()
        private var registered: [ObjectIdentifier: Registration] = [:]

        var observerCount: Int { lock.withLock { registered.count } }

        /// The blocks registered for `name` at this moment.
        func blocks(for name: Notification.Name) -> [@Sendable (Notification) -> Void] {
            lock.withLock { registered.values.filter { $0.name == name }.map(\.block) }
        }

        override func addObserver(
            forName name: NSNotification.Name?, object: Any?, queue: OperationQueue?,
            using block: @escaping @Sendable (Notification) -> Void
        ) -> any NSObjectProtocol {
            let observer = super.addObserver(forName: name, object: object, queue: queue, using: block)
            lock.withLock {
                registered[ObjectIdentifier(observer as AnyObject)] = Registration(name: name, block: block)
            }
            return observer
        }

        override func removeObserver(_ observer: Any) {
            lock.withLock { _ = registered.removeValue(forKey: ObjectIdentifier(observer as AnyObject)) }
            super.removeObserver(observer)
        }
    }

    /// What `onEnded` was called with, and the state the audio session was in at that moment.
    @MainActor
    final class EndedLog {
        struct Entry {
            let end: VoiceRecordingEnd
            let recording: ChatVoiceRecording?
            let session: SessionState
        }
        private(set) var entries: [Entry] = []
        func add(_ entry: Entry) { entries.append(entry) }
    }

    // MARK: - The rig

    private let root = FileManager.default.temporaryDirectory.appending(
        path: "ChatVoiceRecorderTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let center = RecordingNotificationCenter()
    private let log: EventLog
    private let session: FakeAudioSession
    private let engines: Engines
    private let clock = FakeClock()
    private let ended = EndedLog()
    private lazy var recorder: ChatVoiceRecorder = makeRecorder(queue: nil)

    private var directory: URL { root.appending(path: "chat-voice-recordings", directoryHint: .isDirectory) }

    init() {
        let log = EventLog()
        self.log = log
        session = FakeAudioSession(log: log)
        engines = Engines(log: log)
    }

    deinit {
        // `root` is a URL, which any instance can remove.
        try? FileManager.default.removeItem(at: root)
    }

    /// A recorder over the fakes. A nil queue runs a notification's observer where it is posted, so a test sees its
    /// effect at once; the production queue is the main queue, which `makeRecorder(queue: .main)` brings in.
    private func makeRecorder(queue: OperationQueue?) -> ChatVoiceRecorder {
        let engines = engines
        let clock = clock
        let recorder = ChatVoiceRecorder(
            directory: directory, audioSession: session, makeEngine: { try engines.make($0) },
            uptimeMilliseconds: { clock.nowMs }, notificationCenter: center, notificationQueue: queue)
        let log = log
        let ended = ended
        let session = session
        recorder.onEnded = { end, recording in
            log.add(.ended(end))
            ended.add(.init(end: end, recording: recording, session: session.state))
        }
        return recorder
    }

    private func engine() throws -> FakeEngine { try #require(engines.made.last) }

    private func filesInDirectory() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    private func fileExists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func postInterruption() {
        center.post(name: AVAudioSession.didBecomeInactiveNotification, object: nil)
    }

    /// A route change; with no reason the notification carries none.
    private func postRouteChange(_ reason: AVAudioSession.RouteChangeReason?) {
        var userInfo: [AnyHashable: Any]?
        if let reason { userInfo = [AVAudioSessionRouteChangeReasonKey: NSNumber(value: reason.rawValue)] }
        center.post(name: AVAudioSession.routeChangeNotification, object: nil, userInfo: userInfo)
    }

    private func postBackground() {
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    /// Posts from another thread, as the system does. With an observer on the main queue that thread waits in `post`
    /// until the observer's block has run on the main thread, so this must not wait for it: the test awaits instead.
    private func postFromAnotherThread(_ end: SystemEnd) {
        let center = center
        DispatchQueue.global().async {
            center.post(name: end.name, object: nil, userInfo: end.userInfo)
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    /// What the recorder asks of the system to start: remember, switch, activate, record for the limit.
    private let started: [Event] = [
        .setCategory(.playAndRecord, .default, [.defaultToSpeaker]), .setActive(true), .recordFor(seconds: 60),
    ]

    /// What it asks to end a recording: stop the engine, then put the remembered state back. It never deactivates.
    private func handedBack(to state: SessionState = .feed) -> [Event] {
        [.stopEngine, .setCategory(state.category, state.mode, state.options)]
    }

    /// The whole conversation of a recording that began and ended: the start, what ending asks of the system, and then
    /// `onEnded` when the recording ended in a way that calls it.
    private func conversation(handingBackTo state: SessionState = .feed, ended end: VoiceRecordingEnd? = nil) -> [Event]
    {
        var events = started
        events += handedBack(to: state)
        if let end { events.append(.ended(end)) }
        return events
    }

    /// Every way a recording can end.
    enum Exit: CaseIterable, CustomTestStringConvertible {
        case stop, cancel, interruption, routeLoss, background, reachedLimit, failedFinish

        /// What `onEnded` says for the ways out that are not the person's own, and nil for the ones that are.
        var end: VoiceRecordingEnd? {
            switch self {
            case .stop, .cancel: nil
            case .interruption, .routeLoss, .background: .interrupted
            case .reachedLimit: .reachedLimit
            case .failedFinish: .failed
            }
        }

        /// Every call of `onEnded` this way out makes.
        var callbacks: [VoiceRecordingEnd] {
            guard let end else { return [] }
            return [end]
        }

        var testDescription: String { "\(self)" }
    }

    @discardableResult
    private func perform(_ exit: Exit) throws -> ChatVoiceRecording? {
        switch exit {
        case .stop: return recorder.stop()
        case .cancel:
            recorder.cancel()
            return nil
        case .interruption:
            postInterruption()
            return nil
        case .routeLoss:
            postRouteChange(.oldDeviceUnavailable)
            return nil
        case .background:
            postBackground()
            return nil
        case .reachedLimit:
            try engine().finish(successfully: true)
            return nil
        case .failedFinish:
            try engine().finish(successfully: false)
            return nil
        }
    }

    // MARK: - The settings

    @Test func theSettingsAreSpeechGrade() {
        let settings = ChatVoiceRecorder.settings

        #expect(settings[AVFormatIDKey] as? Int == Int(kAudioFormatMPEG4AAC))
        #expect(settings[AVNumberOfChannelsKey] as? Int == 1)
        #expect((settings[AVSampleRateKey] as? NSNumber)?.doubleValue == 16_000)
        let bitRate = (settings[AVEncoderBitRateKey] as? Int) ?? 0
        #expect(bitRate == 32_000)
        // The longest message in bytes: well under what the Worker takes (1,000,000).
        #expect(bitRate * 60 / 8 == 240_000)
        #expect(bitRate * 60 / 8 <= 500_000)
    }

    /// The Simulator builds the recorder, but cannot say more: `format` is empty (0 channels, 0 Hz) until the recorder is
    /// prepared, and `prepareToRecord()` fails without a microphone.
    @Test func aRealRecorderIsBuiltFromTheSettingsWithoutThrowing() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "recorder.m4a")

        let real = try AVAudioRecorder(url: url, settings: ChatVoiceRecorder.settings)

        #expect(real.url == url)
        #expect(!real.isRecording)
    }

    /// So the settings are proven on the encoder itself: it takes them, and the file that comes out is mono AAC at
    /// 16,000 Hz.
    @Test func theEncoderTakesTheSettingsAndWritesMonoAACAt16kHz() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appending(path: "encoded.m4a")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let half = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8_000))
        half.frameLength = 8_000
        do {
            let file = try AVAudioFile(forWriting: url, settings: ChatVoiceRecorder.settings)
            try file.write(from: half)
        }

        let written = try AVAudioFile(forReading: url)

        #expect(written.fileFormat.channelCount == 1)
        #expect(written.fileFormat.sampleRate == 16_000)
        let formatID = (written.fileFormat.settings[AVFormatIDKey] as? NSNumber)?.uint32Value
        #expect(formatID == kAudioFormatMPEG4AAC)
        // Half a second in, half a second out.
        #expect(written.length == 8_000)
    }

    // MARK: - Starting

    @Test func startSwitchesToPlayAndRecordActivatesAndRecordsForTheLimit() throws {
        try recorder.start()

        #expect(log.events == started)
        #expect(session.state == .recording)
        #expect(engines.made.count == 1)
        #expect(ended.entries.isEmpty)
    }

    /// The interruption, the route and the app going to the background.
    @Test func whileRecordingTheRecorderListensForThreeNotifications() throws {
        #expect(center.observerCount == 0)

        try recorder.start()

        #expect(center.observerCount == 3)
    }

    @Test func aRecordingIsAnM4AOfTheFolderNamedByAnId() throws {
        try recorder.start()

        let file = try engine().url
        #expect(file.deletingLastPathComponent().path == directory.path)
        #expect(file.pathExtension == "m4a")
        #expect(UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil)
    }

    @Test func startMakesTheFolderWhenItIsMissing() throws {
        #expect(!fileExists(directory))

        try recorder.start()

        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
    }

    @Test func eachRecordingGetsItsOwnFile() throws {
        try recorder.start()
        let first = try engine().url
        _ = recorder.stop()
        try recorder.start()

        #expect(try engine().url != first)
        #expect(engines.made.count == 2)
    }

    @Test func startWhileRecordingThrowsAndLeavesTheRunningRecordingAlone() throws {
        try recorder.start()
        let first = try engine()
        first.currentTime = 1.5
        let eventsBefore = log.events

        #expect(throws: VoiceRecordingError.cannotStart) { try recorder.start() }

        #expect(log.events == eventsBefore)
        #expect(engines.made.count == 1)
        #expect(session.state == .recording)
        #expect(recorder.elapsedMs == 1_500)
        #expect(ended.entries.isEmpty)
    }

    @Test func aRecordingStartsAgainAfterEveryWayOfEnding() throws {
        for exit in Exit.allCases {
            try recorder.start()
            try engine().currentTime = 2
            try perform(exit)

            #expect(session.state == .feed, "after \(exit)")
            try recorder.start()
            #expect(session.state == .recording, "a new recording after \(exit)")
            recorder.cancel()
        }
    }

    // MARK: - Stopping and cancelling

    /// The length is read BEFORE the engine stops: the fake, like `AVAudioRecorder`, reads 0 afterwards.
    @Test(arguments: [(0.4, 400), (2.5, 2_500), (4.2, 4_200), (59.9996, 60_000), (75.0, 60_000)])
    func stopReturnsTheFileAndTheEnginesLengthInMilliseconds(seconds: Double, milliseconds: Int) throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = seconds

        let recording = recorder.stop()

        #expect(recording == ChatVoiceRecording(fileURL: engine.url, durationMs: milliseconds))
        #expect(fileExists(engine.url))
        #expect(log.events == conversation())
        #expect(ended.entries.isEmpty)
    }

    /// The recorder keeps no floor: a capture of 400 ms is a recording here. The one-second rule is the composer's.
    @Test func aShortCaptureIsStillARecording() throws {
        try recorder.start()
        try engine().currentTime = 0.4

        #expect(recorder.stop()?.durationMs == 400)
    }

    /// An engine that is still recording and reads 0 has captured nothing yet: it has NOT reached the limit.
    @Test func stopWithNothingCapturedReturnsNilAndDeletesTheFile() throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 0
        #expect(engine.isRecording)

        #expect(recorder.stop() == nil)

        #expect(!fileExists(engine.url))
        #expect(session.state == .feed)
    }

    @Test func stopWhileIdleIsANoOp() {
        #expect(recorder.stop() == nil)

        #expect(log.events.isEmpty)
    }

    @Test func cancelDeletesTheFileSaysNothingAndHandsTheSessionBack() throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 3

        recorder.cancel()

        #expect(!fileExists(engine.url))
        #expect(filesInDirectory().isEmpty)
        #expect(log.events == conversation())
        #expect(ended.entries.isEmpty)
    }

    @Test func cancelWhileIdleIsANoOp() {
        recorder.cancel()

        #expect(log.events.isEmpty)
        #expect(ended.entries.isEmpty)
    }

    @Test func discardDeletesAGivenRecordingsFile() throws {
        try recorder.start()
        try engine().currentTime = 2
        let recording = try #require(recorder.stop())
        #expect(fileExists(recording.fileURL))

        recorder.discard(recording)

        #expect(!fileExists(recording.fileURL))
    }

    @Test func discardOfAFileThatIsAlreadyGoneIsHarmless() {
        recorder.discard(ChatVoiceRecording(fileURL: directory.appending(path: "gone.m4a"), durationMs: 1_000))

        #expect(log.events.isEmpty)
    }

    // MARK: - Every way out hands the session back (Review Focus 1)

    /// The whole conversation with the system, for each way out: the engine stopped once, then the remembered state set
    /// back once, no deactivation, and `onEnded` (for the ways that call it) only after both.
    @Test(arguments: Exit.allCases)
    func everyWayOutHandsTheRememberedSessionBack(exit: Exit) throws {
        try recorder.start()
        try engine().currentTime = 2.5

        try perform(exit)

        #expect(session.state == .feed)
        #expect(log.events == conversation(ended: exit.end))
        #expect(try engine().stops == 1)
        #expect(center.observerCount == 0, "no observer is left")
        #expect(ended.entries.map(\.end) == exit.callbacks)
        // The audio session is already back when the callback runs.
        let sessionsAtTheCallback = [SessionState](repeating: .feed, count: exit.callbacks.count)
        #expect(ended.entries.map(\.session) == sessionsAtTheCallback)
    }

    @Test(arguments: [SessionState.feed, .ambientMixing, .systemDefault], Exit.allCases)
    func whateverWasRememberedIsWhatComesBack(remembered: SessionState, exit: Exit) throws {
        session.start(from: remembered)
        try recorder.start()
        try engine().currentTime = 2.5
        #expect(session.state == .recording)

        try perform(exit)

        #expect(session.state == remembered)
        #expect(log.events == conversation(handingBackTo: remembered, ended: exit.end))
    }

    @Test(arguments: Exit.allCases)
    func afterAnyEndNothingListensAnyMore(exit: Exit) throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 2.5
        let lateFinish = engine.onFinished
        try perform(exit)
        let events = log.events
        let calls = ended.entries.count

        postInterruption()
        postRouteChange(.oldDeviceUnavailable)
        postBackground()
        lateFinish?(true)
        lateFinish?(false)
        engine.finish(successfully: true)
        engine.finish(successfully: false)

        #expect(log.events == events)
        #expect(ended.entries.count == calls)
        #expect(session.state == .feed)
        #expect(engine.stops == 1)
        #expect(center.observerCount == 0)
    }

    enum StartFailure: CaseIterable, CustomTestStringConvertible {
        case categoryRefused, activationRefused, engineNotMade, engineWillNotRecord

        var testDescription: String { "\(self)" }
    }

    @Test(arguments: StartFailure.allCases)
    func aStartThatThrowsHandsTheSessionBackAndLeavesNoFile(failure: StartFailure) throws {
        var expected: [Event]
        switch failure {
        case .categoryRefused:
            session.refusedCategory = .playAndRecord
            expected = [.setCategory(.playAndRecord, .default, [.defaultToSpeaker])]
        case .activationRefused:
            session.activationFails = true
            expected = Array(started.prefix(2))
        case .engineNotMade:
            engines.refusesToMake = true
            expected = Array(started.prefix(2))
        case .engineWillNotRecord:
            engines.recordSucceeds = false
            expected = started
        }
        // The engine, when there is one, is stopped before the state goes back.
        if failure == .engineWillNotRecord { expected.append(.stopEngine) }
        expected.append(.setCategory(.playback, .moviePlayback, [.defaultToSpeaker]))

        #expect(throws: VoiceRecordingError.cannotStart) { try recorder.start() }

        #expect(session.state == .feed)
        #expect(log.events == expected)
        #expect(filesInDirectory().isEmpty, "no stray file")
        #expect(ended.entries.isEmpty)
        #expect(recorder.elapsedMs == 0)
        #expect(center.observerCount == 0)

        // Idle again: with nothing wrong, the next start works.
        session.refusedCategory = nil
        session.activationFails = false
        engines.refusesToMake = false
        engines.recordSucceeds = true
        try recorder.start()
        #expect(session.state == .recording)
    }

    /// A folder that cannot be made fails before the session is touched.
    @Test func aStartThatCannotMakeItsFolderThrowsBeforeTouchingTheSession() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // A file sits where the folder should be.
        FileManager.default.createFile(atPath: directory.path, contents: Data())

        #expect(throws: VoiceRecordingError.cannotStart) { try recorder.start() }

        #expect(log.events.isEmpty)
        #expect(session.state == .feed)
    }

    @Test func aRestoreThatFailsStillEndsTheRecording() throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 2
        // The session will not go back (a call took it): the recorder is idle all the same.
        session.refusedCategory = .playback

        let recording = recorder.stop()

        #expect(recording == ChatVoiceRecording(fileURL: engine.url, durationMs: 2_000))
        #expect(recorder.elapsedMs == 0)
        session.refusedCategory = nil
        try recorder.start()
        #expect(session.state == .recording)
    }

    // MARK: - Ends by the system

    enum SystemEnd: CaseIterable, CustomTestStringConvertible {
        case interruption, routeLoss, background

        var testDescription: String { "\(self)" }

        /// The notification the system posts for this end.
        var name: Notification.Name {
            switch self {
            case .interruption: AVAudioSession.didBecomeInactiveNotification
            case .routeLoss: AVAudioSession.routeChangeNotification
            case .background: UIApplication.didEnterBackgroundNotification
            }
        }

        var userInfo: [AnyHashable: Any]? {
            guard self == .routeLoss else { return nil }
            let lost = AVAudioSession.RouteChangeReason.oldDeviceUnavailable
            return [AVAudioSessionRouteChangeReasonKey: NSNumber(value: lost.rawValue)]
        }
    }

    private func postSystemEnd(_ end: SystemEnd) {
        switch end {
        case .interruption: postInterruption()
        case .routeLoss: postRouteChange(.oldDeviceUnavailable)
        case .background: postBackground()
        }
    }

    @Test(arguments: SystemEnd.allCases)
    func anEndBySystemHandsOverWhatWasCaptured(end: SystemEnd) throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 2.5
        // While the engine records, its own time is the length, whatever the clock says.
        clock.advance(byMs: 40_000)

        postSystemEnd(end)

        #expect(ended.entries.map(\.end) == [.interrupted])
        #expect(ended.entries.map(\.recording) == [ChatVoiceRecording(fileURL: engine.url, durationMs: 2_500)])
        #expect(fileExists(engine.url), "the capture is kept for the card")
    }

    @Test(arguments: SystemEnd.allCases)
    func anEndBySystemHandsOverNilWhenNothingWasCaptured(end: SystemEnd) throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 0
        #expect(engine.isRecording, "still recording, with nothing yet")

        postSystemEnd(end)

        #expect(ended.entries.map(\.end) == [.interrupted])
        #expect(ended.entries.map(\.recording) == [nil])
        #expect(!fileExists(engine.url), "nothing captured, nothing kept")
        #expect(session.state == .feed)
    }

    /// Our own `setCategory` posts a route change with the reason `categoryChange`: it must not end anything. Neither
    /// may a device that arrives, or any change that is not a loss.
    @Test(arguments: [
        AVAudioSession.RouteChangeReason.categoryChange, .newDeviceAvailable, .override, .routeConfigurationChange,
        .wakeFromSleep, .unknown,
    ])
    func aRouteChangeThatIsNotALossDoesNotEndTheRecording(reason: AVAudioSession.RouteChangeReason) throws {
        try recorder.start()
        try engine().currentTime = 2

        postRouteChange(reason)

        #expect(ended.entries.isEmpty)
        #expect(log.events == started)
        #expect(session.state == .recording)
        #expect(recorder.elapsedMs == 2_000)
    }

    @Test func aRouteChangeThatSaysNothingDoesNotEndTheRecording() throws {
        try recorder.start()

        postRouteChange(nil)

        #expect(ended.entries.isEmpty)
        #expect(log.events == started)
    }

    @Test func reachingTheLimitHandsOverTheWholeRecording() throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 59.9

        engine.finish(successfully: true)

        #expect(ended.entries.map(\.end) == [.reachedLimit])
        #expect(ended.entries.map(\.recording) == [ChatVoiceRecording(fileURL: engine.url, durationMs: 60_000)])
        #expect(fileExists(engine.url))
        #expect(log.events == conversation(ended: .reachedLimit))
    }

    /// Ruling R17: a failed encode leaves a file nobody can play, so the recorder keeps nothing and says nothing of it.
    @Test func aFailedFinishHandsOverNilAndDeletesTheFile() throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 12

        engine.finish(successfully: false)

        #expect(ended.entries.map(\.end) == [.failed])
        #expect(ended.entries.map(\.recording) == [nil])
        #expect(!fileExists(engine.url))
        #expect(filesInDirectory().isEmpty)
    }

    @Test func onEndedFiresOncePerRecordingWhateverComesNext() throws {
        try recorder.start()
        try engine().currentTime = 2

        postInterruption()
        postRouteChange(.oldDeviceUnavailable)
        postBackground()
        try engine().finish(successfully: true)
        try engine().finish(successfully: false)

        #expect(ended.entries.count == 1)
        #expect(log.events == conversation(ended: .interrupted))
    }

    @Test func onEndedIsNeverCalledForTheCallersOwnStopOrCancel() throws {
        try recorder.start()
        try engine().currentTime = 2
        _ = recorder.stop()
        try recorder.start()
        recorder.cancel()

        #expect(ended.entries.isEmpty)
    }

    /// `AVAudioRecorder` tells its delegate about a `stop()` too, and as a success: that is not the limit.
    @Test func theFinishThatFollowsTheCallersOwnStopIsNotTheLimit() throws {
        engines.finishesWhenStopped = true
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 2

        let recording = recorder.stop()

        #expect(recording == ChatVoiceRecording(fileURL: engine.url, durationMs: 2_000))
        #expect(ended.entries.isEmpty)
        #expect(log.events == conversation())
    }

    /// The finish that follows a `stop()` can arrive after the next recording has begun. It belongs to the first one.
    @Test func aLateFinishOfAnEarlierRecordingDoesNotEndTheNextOne() throws {
        try recorder.start()
        let first = try engine()
        let lateFinish = first.onFinished
        first.currentTime = 2
        _ = recorder.stop()
        try recorder.start()
        let eventsBefore = log.events

        lateFinish?(true)
        lateFinish?(false)

        #expect(ended.entries.isEmpty)
        #expect(log.events == eventsBefore)
        #expect(session.state == .recording)
        #expect(try engine().stops == 0)
    }

    // MARK: - A stopped engine is timed by our own clock

    /// `AVAudioRecorder.h` says `currentTime` is only valid while the recorder records. Once the engine has stopped by
    /// someone else's hand (the limit, a call, a lost device, a failure) it may read 0, or a stale value, or anything:
    /// the recorder does not believe it. The length of a recording that ended that way is what the recorder's own
    /// monotonic clock says since the engine began to record, and about a minute on it is the limit. So these tests move
    /// the fake clock, and set the fake engine's reading to values that would give a different answer if they were
    /// believed.

    /// The moment right at the limit: `AVAudioRecorder` has stopped itself, and the finish it tells its delegate only
    /// reaches the recorder a moment later (through a hop to the main actor). The message is whole. The fake engine
    /// models the moment: it has stopped itself and has not told anyone yet.
    @Test(arguments: [0.0, 59.9])
    func aStopRightAtTheLimitKeepsTheWholeRecording(readingSeconds: Double) throws {
        try recorder.start()
        let engine = try engine()
        let lateFinish = engine.onFinished
        clock.advance(byMs: 60_000)
        engine.stopsItself(reading: readingSeconds)

        let recording = recorder.stop()

        #expect(recording == ChatVoiceRecording(fileURL: engine.url, durationMs: 60_000))
        #expect(fileExists(engine.url), "the whole message is kept")
        #expect(session.state == .feed)
        #expect(log.events == conversation())
        #expect(center.observerCount == 0)
        #expect(ended.entries.isEmpty)

        // The finish that was on its way arrives, and changes nothing.
        let events = log.events
        lateFinish?(true)
        #expect(ended.entries.isEmpty)
        #expect(log.events == events)
        #expect(recorder.elapsedMs == 0)
    }

    @Test(arguments: SystemEnd.allCases, [0.0, 59.9])
    func anEndBySystemRightAtTheLimitIsTheLimit(end: SystemEnd, readingSeconds: Double) throws {
        try recorder.start()
        let engine = try engine()
        let lateFinish = engine.onFinished
        clock.advance(byMs: 60_000)
        engine.stopsItself(reading: readingSeconds)

        postSystemEnd(end)

        #expect(ended.entries.map(\.end) == [.reachedLimit])
        #expect(ended.entries.map(\.recording) == [ChatVoiceRecording(fileURL: engine.url, durationMs: 60_000)])
        #expect(ended.entries.map(\.session) == [SessionState.feed])
        #expect(fileExists(engine.url), "the whole message is kept")
        #expect(log.events == conversation(ended: .reachedLimit))
        #expect(center.observerCount == 0)

        // The finish that was on its way arrives, and changes nothing.
        let events = log.events
        lateFinish?(true)
        lateFinish?(false)
        #expect(ended.entries.count == 1)
        #expect(log.events == events)
    }

    /// What a call or an alarm leaves: the engine stopped at 5 s on the clock, and `currentTime` says 0, or 5.0, or 42.0.
    /// The clock rules, so the length is 5,000 ms in every case, and it is an interruption, not the limit.
    @Test(arguments: SystemEnd.allCases, [0.0, 5.0, 42.0])
    func anEndBySystemOfAStoppedEngineIsTimedByTheClock(end: SystemEnd, readingSeconds: Double) throws {
        try recorder.start()
        let engine = try engine()
        clock.advance(byMs: 5_000)
        engine.stoppedBySystem(reading: readingSeconds)

        postSystemEnd(end)

        #expect(ended.entries.map(\.end) == [.interrupted])
        #expect(ended.entries.map(\.recording) == [ChatVoiceRecording(fileURL: engine.url, durationMs: 5_000)])
        #expect(ended.entries.map(\.session) == [SessionState.feed])
        #expect(fileExists(engine.url), "the capture is kept for the card")
        #expect(log.events == conversation(ended: .interrupted))
        #expect(center.observerCount == 0)
    }

    @Test(arguments: [0.0, 5.0, 42.0])
    func aStopOfAStoppedEngineIsTimedByTheClock(readingSeconds: Double) throws {
        try recorder.start()
        let engine = try engine()
        clock.advance(byMs: 5_000)
        engine.stoppedBySystem(reading: readingSeconds)

        let recording = recorder.stop()

        #expect(recording == ChatVoiceRecording(fileURL: engine.url, durationMs: 5_000))
        #expect(fileExists(engine.url))
        #expect(session.state == .feed)
        #expect(log.events == conversation())
        #expect(ended.entries.isEmpty)
    }

    /// The limit on the clock is a second under a minute: the engine stops itself at 60 s, which the clock reads at about
    /// 60,000 ms, and a second of tolerance is allowed. Just under it is an interruption with the length it has.
    @Test(arguments: [
        (1, false), (5_000, false), (58_999, false), (59_000, true), (59_999, true), (60_000, true), (75_000, true),
    ])
    func anEndBySystemReadsTheLimitAtAboutAMinuteOnTheClock(elapsedMs: Int, reachedLimit: Bool) throws {
        try recorder.start()
        let engine = try engine()
        clock.advance(byMs: elapsedMs)
        engine.stoppedBySystem(reading: 0)

        postInterruption()

        let end: VoiceRecordingEnd = reachedLimit ? .reachedLimit : .interrupted
        let handedOverMs = reachedLimit ? 60_000 : elapsedMs
        #expect(ended.entries.map(\.end) == [end])
        #expect(ended.entries.map(\.recording) == [ChatVoiceRecording(fileURL: engine.url, durationMs: handedOverMs)])
        #expect(fileExists(engine.url))
    }

    @Test(arguments: [
        (1, false), (5_000, false), (58_999, false), (59_000, true), (59_999, true), (60_000, true), (75_000, true),
    ])
    func aStopReadsTheLimitAtAboutAMinuteOnTheClock(elapsedMs: Int, reachedLimit: Bool) throws {
        try recorder.start()
        let engine = try engine()
        clock.advance(byMs: elapsedMs)
        engine.stopsItself(reading: 0)

        let recording = recorder.stop()

        let handedOverMs = reachedLimit ? 60_000 : elapsedMs
        #expect(recording == ChatVoiceRecording(fileURL: engine.url, durationMs: handedOverMs))
        #expect(fileExists(engine.url))
        #expect(ended.entries.isEmpty)
    }

    /// Nothing on the clock is nothing captured, whatever the stopped engine says: no recording, and no file.
    @Test(arguments: [0.0, 7.0])
    func aStopOfAStoppedEngineWithNothingOnTheClockCapturesNothing(readingSeconds: Double) throws {
        try recorder.start()
        let engine = try engine()
        engine.stoppedBySystem(reading: readingSeconds)

        #expect(recorder.stop() == nil)

        #expect(!fileExists(engine.url))
        #expect(filesInDirectory().isEmpty)
        #expect(session.state == .feed)
    }

    @Test(arguments: SystemEnd.allCases, [0.0, 7.0])
    func anEndBySystemOfAStoppedEngineWithNothingOnTheClockHandsOverNil(end: SystemEnd, readingSeconds: Double) throws {
        try recorder.start()
        let engine = try engine()
        engine.stoppedBySystem(reading: readingSeconds)

        postSystemEnd(end)

        #expect(ended.entries.map(\.end) == [.interrupted])
        #expect(ended.entries.map(\.recording) == [nil])
        #expect(!fileExists(engine.url), "nothing captured, nothing kept")
        #expect(session.state == .feed)
    }

    /// The clock never goes back, so this cannot happen; but a length is never negative.
    @Test func aClockThatReadsBeforeTheStartCapturesNothing() throws {
        try recorder.start()
        let engine = try engine()
        clock.advance(byMs: -500)
        engine.stoppedBySystem(reading: 0)
        #expect(recorder.elapsedMs == 0)

        #expect(recorder.stop() == nil)

        #expect(!fileExists(engine.url))
    }

    /// While the engine records, its own time is the length, whatever the clock says.
    @Test func anEngineThatRecordsIsTimedByItsOwnTimeAndNotByTheClock() throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 2.5
        clock.advance(byMs: 40_000)

        #expect(recorder.elapsedMs == 2_500)
        #expect(recorder.stop() == ChatVoiceRecording(fileURL: engine.url, durationMs: 2_500))
    }

    @Test func elapsedFollowsTheEngineWhileItRecordsAndTheClockOnceItHasStopped() throws {
        try recorder.start()
        let engine = try engine()
        clock.advance(byMs: 12_345)
        engine.currentTime = 2.5
        #expect(recorder.elapsedMs == 2_500, "recording: the engine's own time")

        engine.stoppedBySystem(reading: 7)
        #expect(recorder.elapsedMs == 12_345, "stopped: the clock, and the 7 s it says are not believed")

        clock.advance(byMs: 100)
        #expect(recorder.elapsedMs == 12_445)

        clock.advance(byMs: 60_000)
        #expect(recorder.elapsedMs == 60_000, "about a minute on the clock is the limit")
    }

    @Test(arguments: [0.0, 59.9])
    func theRecordingThatStoppedItselfReadsTheLimit(readingSeconds: Double) throws {
        try recorder.start()
        let engine = try engine()
        engine.currentTime = 30
        clock.advance(byMs: 30_000)
        #expect(recorder.elapsedMs == 30_000)

        clock.advance(byMs: 30_000)
        engine.stopsItself(reading: readingSeconds)

        #expect(recorder.elapsedMs == 60_000)
    }

    /// The clock starts once the engine is recording, not before: the time a microphone takes to come up is not part of
    /// the recording.
    @Test func theClockStartsOnceTheEngineIsRecording() throws {
        let clock = clock
        engines.onRecord = { clock.advance(byMs: 400) }
        try recorder.start()
        let engine = try engine()
        clock.advance(byMs: 5_000)
        engine.stoppedBySystem(reading: 0)

        postInterruption()

        #expect(ended.entries.map(\.recording) == [ChatVoiceRecording(fileURL: engine.url, durationMs: 5_000)])
    }

    /// What the recorder uses when nobody gives it a clock: milliseconds, and moving as time does.
    @Test func theSystemClockCountsMilliseconds() async throws {
        let before = ChatVoiceRecorder.systemUptimeMilliseconds()

        try await Task.sleep(for: .milliseconds(50))
        let after = ChatVoiceRecorder.systemUptimeMilliseconds()

        #expect(after - before >= 40, "it moved by about 50 ms")
        #expect(after - before < 5_000, "in milliseconds, not microseconds or nanoseconds")
    }

    // MARK: - A recorder that is let go of while it records

    /// Whoever owns the recorder ends a running recording with `cancel()` or `stop()`. If it lets go without, the
    /// `deinit` is the safety net: the recording is cancelled the same way, and nobody is told.
    @Test(arguments: [SessionState.feed, .ambientMixing, .systemDefault])
    func aRecorderLetGoOfWhileRecordingHandsTheSessionBackAndDeletesTheFile(remembered: SessionState) throws {
        session.start(from: remembered)
        var letGo: ChatVoiceRecorder? = makeRecorder(queue: nil)
        weak let watched = letGo
        try letGo?.start()
        let engine = try engine()
        engine.currentTime = 3
        let lateFinish = engine.onFinished
        #expect(session.state == .recording)
        #expect(center.observerCount == 3)
        #expect(fileExists(engine.url))

        letGo = nil

        #expect(watched == nil, "nothing else holds the recorder")
        #expect(session.state == remembered)
        #expect(log.events == conversation(handingBackTo: remembered), "the way back, and no onEnded")
        #expect(engine.stops == 1)
        #expect(center.observerCount == 0)
        #expect(!fileExists(engine.url))
        #expect(filesInDirectory().isEmpty)
        #expect(ended.entries.isEmpty, "a deinit tells nobody")

        // What was already on its way finds nobody.
        let events = log.events
        lateFinish?(true)
        postInterruption()
        postBackground()
        #expect(log.events == events)
        #expect(ended.entries.isEmpty)
    }

    /// The last reference can be dropped on any thread (a task that held the recorder, say). The `deinit` is isolated to
    /// the main actor, so it runs there all the same.
    @Test func aRecorderLetGoOfOnAnotherThreadHandsTheSessionBackOnTheMainActor() async throws {
        try startAndHandToAnotherThread()
        let engine = try engine()

        await waitUntil { session.state == .feed }

        #expect(session.state == .feed)
        #expect(log.events == conversation())
        #expect(engine.stops == 1)
        #expect(center.observerCount == 0)
        #expect(!fileExists(engine.url))
        #expect(ended.entries.isEmpty)
    }

    /// Starts a recording and leaves the recorder to a closure that runs on another thread. The closure holds the last
    /// reference and drops it there.
    private func startAndHandToAnotherThread() throws {
        let recorder = makeRecorder(queue: nil)
        try recorder.start()
        DispatchQueue.global().async { _ = recorder }
    }

    /// The safety net does not reach for a recording that the caller ended: the file it was handed is the caller's.
    @Test func aRecorderLetGoOfAfterItsRecordingEndedLeavesTheRecordingAlone() throws {
        var letGo: ChatVoiceRecorder? = makeRecorder(queue: nil)
        try letGo?.start()
        try engine().currentTime = 2
        let recording = try #require(letGo?.stop())
        let events = log.events

        letGo = nil

        #expect(log.events == events, "nothing more is asked of the system")
        #expect(fileExists(recording.fileURL), "the file that was handed over is the caller's")
        #expect(session.state == .feed)
    }

    @Test func anIdleRecorderLetGoOfAsksNothingOfTheSystem() {
        var letGo: ChatVoiceRecorder? = makeRecorder(queue: nil)
        #expect(letGo?.elapsedMs == 0)

        letGo = nil

        #expect(log.events.isEmpty)
        #expect(ended.entries.isEmpty)
    }

    // MARK: - The production queue

    /// The system posts these from threads of its own, and the recorder must end the recording on the main actor.
    @Test(arguments: SystemEnd.allCases)
    func aNotificationFromAnotherThreadEndsTheRecordingOnTheMainActor(end: SystemEnd) async throws {
        let recorder = makeRecorder(queue: .main)
        try recorder.start()
        try engine().currentTime = 2

        postFromAnotherThread(end)
        await waitUntil { !ended.entries.isEmpty }

        #expect(ended.entries.map(\.end) == [.interrupted])
        #expect(session.state == .feed)
        #expect(center.observerCount == 0)
    }

    /// A notification that was already queued when its recording ended cannot be taken back by removing its observer.
    /// What the system posted for a recording that is over must not end the one that follows.
    @Test(arguments: SystemEnd.allCases)
    func aNotificationAlreadyOnItsWayWhenARecordingEndedDoesNotEndTheNextOne(end: SystemEnd) throws {
        try recorder.start()
        let onItsWay = center.blocks(for: end.name)
        #expect(onItsWay.count == 1)
        _ = recorder.stop()
        try recorder.start()
        let eventsBefore = log.events

        for block in onItsWay {
            block(Notification(name: end.name, object: nil, userInfo: end.userInfo))
        }

        #expect(ended.entries.isEmpty)
        #expect(log.events == eventsBefore)
        #expect(session.state == .recording)
        #expect(try engine().stops == 0)
    }

    // MARK: - Elapsed time

    @Test func elapsedIsZeroWhileIdle() {
        #expect(recorder.elapsedMs == 0)
    }

    @Test(arguments: [(0.0, 0), (0.0004, 0), (0.25, 250), (2.5, 2_500), (59.9996, 60_000), (75.0, 60_000), (-3.0, 0)])
    func elapsedFollowsTheEngineInMillisecondsWithinTheLimit(seconds: Double, milliseconds: Int) throws {
        try recorder.start()

        try engine().currentTime = seconds

        #expect(recorder.elapsedMs == milliseconds)
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func elapsedIsNeverNonsense(seconds: Double) throws {
        try recorder.start()
        try engine().currentTime = seconds

        #expect((0...60_000).contains(recorder.elapsedMs))
    }

    @Test func elapsedIsZeroAgainOnceTheRecordingEnded() throws {
        try recorder.start()
        try engine().currentTime = 3

        _ = recorder.stop()

        #expect(recorder.elapsedMs == 0)
    }

    // MARK: - Permission

    @Test(arguments: [
        VoiceRecordingPermission.undetermined, .granted, .denied,
    ])
    func permissionIsWhatTheSystemSays(permission: VoiceRecordingPermission) {
        session.permission = permission

        #expect(recorder.permission == permission)
    }

    /// The system's own three answers, through the mapping the real session uses.
    @Test(arguments: [
        (AVAudioApplication.recordPermission.undetermined, VoiceRecordingPermission.undetermined),
        (AVAudioApplication.recordPermission.granted, VoiceRecordingPermission.granted),
        (AVAudioApplication.recordPermission.denied, VoiceRecordingPermission.denied),
    ])
    func theSystemsThreeAnswersMapOneToOne(
        system: AVAudioApplication.recordPermission, expected: VoiceRecordingPermission
    ) {
        #expect(SystemVoiceAudioSession.permission(from: system) == expected)
    }

    @Test func requestPermissionReturnsFalseWhenDeniedWithoutAsking() async {
        session.permission = .denied
        session.answerToRequest = true

        #expect(await recorder.requestPermission() == false)
        #expect(session.requests == 0)
    }

    @Test func requestPermissionReturnsTrueWhenGrantedWithoutAsking() async {
        session.permission = .granted
        session.answerToRequest = false

        #expect(await recorder.requestPermission() == true)
        #expect(session.requests == 0)
    }

    @Test(arguments: [true, false])
    func requestPermissionAsksOnceWhenUndeterminedAndReturnsTheAnswer(answer: Bool) async {
        session.permission = .undetermined
        session.answerToRequest = answer

        #expect(await recorder.requestPermission() == answer)
        #expect(session.requests == 1)
    }

    // MARK: - Files

    @Test func sweepLeftoversDeletesEveryFileOfTheFolderAndNothingOutsideIt() throws {
        let neighbour = root.appending(path: "other-folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: neighbour, withIntermediateDirectories: true)
        let leftovers = ["a.m4a", "b.m4a", "c.tmp"].map { directory.appending(path: $0) }
        let outside = [neighbour.appending(path: "keep.m4a"), root.appending(path: "keep-too.m4a")]
        for file in leftovers + outside { FileManager.default.createFile(atPath: file.path, contents: Data("x".utf8)) }

        ChatVoiceRecorder.sweepLeftovers(in: directory)

        #expect(leftovers.allSatisfy { !fileExists($0) })
        #expect(filesInDirectory().isEmpty)
        #expect(outside.allSatisfy { fileExists($0) }, "a neighbour's file survives")
    }

    @Test func sweepLeftoversOfAFolderThatDoesNotExistIsHarmless() {
        ChatVoiceRecorder.sweepLeftovers(in: directory)

        #expect(!fileExists(directory))
    }

    @Test func recordingsLiveInAFolderOfTheTemporaryDirectory() {
        let folder = ChatVoiceRecorder.recordingsDirectory

        #expect(folder.lastPathComponent == "chat-voice-recordings")
        #expect(folder.deletingLastPathComponent().path == FileManager.default.temporaryDirectory.path)
    }

    // MARK: - Production defaults

    @Test func theRecorderBuildsWithNoArgumentsAndStartsIdle() {
        let recorder = ChatVoiceRecorder()

        #expect(recorder.elapsedMs == 0)
        #expect(recorder.stop() == nil)
        recorder.cancel()
    }
}
