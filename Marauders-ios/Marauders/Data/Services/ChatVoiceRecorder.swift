//
//  ChatVoiceRecorder.swift
//  Marauders
//

import AVFoundation
import Foundation
import UIKit

// MARK: - The two seams

/// The part of `AVAudioRecorder` that `ChatVoiceRecorder` uses. The Simulator has no microphone, so the tests stand a
/// fake in its place.
@MainActor
protocol VoiceRecorderEngine: AnyObject {
    /// Seconds recorded so far, and only while `isRecording`: `AVAudioRecorder.h` says `currentTime` is only valid while
    /// recording. Once the engine has stopped it may read 0, a stale value or anything else, so the recorder believes it
    /// only while the engine records.
    var currentTime: TimeInterval { get }
    /// Whether the engine is recording. It is not once it has stopped, whoever stopped it: `AVAudioRecorder` also
    /// stops itself at the duration it was given and tells its delegate only a moment later, and the system can stop it
    /// too.
    var isRecording: Bool { get }
    /// Told when the engine ends on its own: true when it recorded the whole duration it was given, false when it
    /// failed. An engine may tell about a `stop()` too, so whoever stops it detaches this first.
    var onFinished: (@MainActor (_ successfully: Bool) -> Void)? { get set }
    /// Starts recording, for `duration` seconds at most. False when it could not start.
    func record(forDuration duration: TimeInterval) -> Bool
    func stop()
}

/// The audio session and the microphone permission, as the recorder uses them.
@MainActor
protocol VoiceAudioSession: AnyObject {
    var category: AVAudioSession.Category { get }
    var mode: AVAudioSession.Mode { get }
    var categoryOptions: AVAudioSession.CategoryOptions { get }
    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws
    func setActive(_ active: Bool) throws
    var recordPermission: VoiceRecordingPermission { get }
    /// Asks the viewer for the microphone, or answers at once when they have been asked before.
    func requestRecordPermission() async -> Bool
}

// MARK: - The recorder

/// Records a voice message with `AVAudioRecorder`, and always hands the audio session back.
///
/// While it records, the audio session is `.playAndRecord`. Every way a recording can end goes through the one
/// `teardown()`: the person's stop, a cancel, an interruption, a lost route, the app going to the background, the limit
/// reached, a failure, a start that throws half way, and the recorder being released while it records. It stops
/// listening, stops the engine and sets the session back to the category, mode and options it had when the recording
/// began, so the feed is never left with a session in recording mode. Whatever reaches the recorder after that, a late
/// callback or a late notification, finds it idle and does nothing.
///
/// How long a recording is: while the engine records, its own `currentTime` says. An engine that is no longer
/// recording was stopped by someone else (this recorder stops one only in `teardown()`, which ends the recording): it
/// reached the limit, the system took the audio away, or it failed. Its `currentTime` is not believed then, whatever it
/// reads, because `AVAudioRecorder.h` says the value is only valid while recording, and a stopped recorder may read 0 or
/// a stale value. The length is what the recorder's own monotonic clock says since the engine began to record, and about
/// a minute on that clock is the limit.
///
/// The owner ends a running recording with `cancel()` or `stop()` when it lets go of the recorder. The `deinit` is only a
/// safety net for when it does not.
final class ChatVoiceRecorder: VoiceRecording {
    /// AAC-LC, mono, 16,000 Hz at 32,000 bit/s: speech grade, and 240,000 bytes for a message of the longest length
    /// (the Worker takes a file of up to 1,000,000 bytes).
    static let settings: [String: Any] = [
        AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
        AVSampleRateKey: 16_000,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 32_000,
    ]

    /// Where recordings live: a folder of the temporary directory that nothing else writes to.
    nonisolated static var recordingsDirectory: URL {
        FileManager.default.temporaryDirectory.appending(path: "chat-voice-recordings", directoryHint: .isDirectory)
    }

    /// Deletes every file directly inside `directory`: what an earlier run left when it ended while a card still held a
    /// recording. Nothing outside the folder is touched. Call it at launch, before anything records.
    nonisolated static func sweepLeftovers(in directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// A monotonic clock in whole milliseconds: time since the device started, not counting the time it slept, and never
    /// going back. It is what the recorder times a recording by once the engine has stopped.
    nonisolated static func systemUptimeMilliseconds() -> Int {
        Int(DispatchTime.now().uptimeNanoseconds / 1_000_000)
    }

    private static let limitSeconds = TimeInterval(ChatRules.maxVoiceMilliseconds) / 1_000

    /// From this length on the clock, an engine that is no longer recording is taken to have stopped itself at the limit:
    /// it does so at 60 s, which the clock reads at about 60,000 ms, and a second of tolerance is allowed.
    private static let limitReadingMs = ChatRules.maxVoiceMilliseconds - 1_000

    var onEnded: (@MainActor (VoiceRecordingEnd, ChatVoiceRecording?) -> Void)?

    /// What the audio session was set to before the recording, which `teardown()` sets again.
    private struct SessionSettings {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions
    }

    /// The recording in progress, from the moment the session is first touched until `teardown()`.
    private struct Take {
        /// Tells this take from the next, so an event that was already on its way when a recording ended cannot end the
        /// one that follows.
        let id = UUID()
        let url: URL
        let remembered: SessionSettings
        var engine: VoiceRecorderEngine?
        /// What the clock read when the engine began to record, so a length can be taken from it.
        var startedAtMs = 0
        var observers: [any NSObjectProtocol] = []
    }

    /// What a recording has captured when it ends, read BEFORE the teardown.
    private struct Capture {
        let milliseconds: Int
        /// The engine stopped itself at the limit, and the finish it tells its delegate is still on its way.
        let reachedLimit: Bool
    }

    private let directory: URL
    private let audioSession: VoiceAudioSession
    private let makeEngine: @MainActor (URL) throws -> VoiceRecorderEngine
    private let uptimeMilliseconds: @MainActor () -> Int
    private let notificationCenter: NotificationCenter
    private let notificationQueue: OperationQueue?
    private var take: Take?

    /// - Parameters:
    ///   - directory: where the recordings are made.
    ///   - audioSession: the audio session and the microphone permission.
    ///   - makeEngine: makes the engine that records into a file.
    ///   - uptimeMilliseconds: a monotonic clock in milliseconds. It times a recording whose engine has stopped, because
    ///     such an engine's own time is not believed; a test moves it.
    ///   - notificationCenter: where the system's notifications are posted.
    ///   - notificationQueue: where those notifications are handled. The notifications come from threads of the
    ///     system's, so it is the main queue; a test passes nil to see the effect of a notification as it posts one.
    init(
        directory: URL = ChatVoiceRecorder.recordingsDirectory,
        audioSession: VoiceAudioSession = SystemVoiceAudioSession(),
        makeEngine: @escaping @MainActor (URL) throws -> VoiceRecorderEngine = {
            try SystemVoiceRecorderEngine(url: $0, settings: ChatVoiceRecorder.settings)
        },
        uptimeMilliseconds: @escaping @MainActor () -> Int = ChatVoiceRecorder.systemUptimeMilliseconds,
        notificationCenter: NotificationCenter = .default,
        notificationQueue: OperationQueue? = .main
    ) {
        self.directory = directory
        self.audioSession = audioSession
        self.makeEngine = makeEngine
        self.uptimeMilliseconds = uptimeMilliseconds
        self.notificationCenter = notificationCenter
        self.notificationQueue = notificationQueue
    }

    /// A safety net, not a way to end a recording: whoever owns the recorder ends a running recording with `cancel()` or
    /// `stop()` before it lets go. If it does not, the recording is cancelled here the way `cancel()` does it: the
    /// engine stops, the observers go, the audio session is set back as it was found and the file is deleted. `onEnded`
    /// is not called: nobody is left to hear it.
    isolated deinit {
        cancel()
    }

    // MARK: Permission

    var permission: VoiceRecordingPermission { audioSession.recordPermission }

    func requestPermission() async -> Bool {
        switch audioSession.recordPermission {
        case .granted: return true
        // The system never asks twice: it would answer false without a question.
        case .denied: return false
        case .undetermined: return await audioSession.requestRecordPermission()
        }
    }

    // MARK: Recording

    func start() throws {
        guard take == nil else { throw VoiceRecordingError.cannotStart }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            AppLog.error("voice", "recordings folder not made: \(Self.describe(error))")
            throw VoiceRecordingError.cannotStart
        }
        let url = directory.appending(path: "\(UUID().uuidString).m4a", directoryHint: .notDirectory)
        // From here on the session is touched, and `teardown()` puts it back whatever happens.
        let starting = Take(
            url: url,
            remembered: SessionSettings(
                category: audioSession.category, mode: audioSession.mode, options: audioSession.categoryOptions))
        take = starting
        do {
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try audioSession.setActive(true)
            let engine = try makeEngine(url)
            take?.engine = engine
            guard engine.record(forDuration: Self.limitSeconds) else {
                AppLog.error("voice", "the recorder would not start")
                throw VoiceRecordingError.cannotStart
            }
            take?.startedAtMs = uptimeMilliseconds()
            engine.onFinished = { [weak self] successfully in
                self?.engineFinished(successfully: successfully, take: starting.id)
            }
            take?.observers = observeEnds(of: starting.id)
        } catch {
            if !(error is VoiceRecordingError) {
                AppLog.error("voice", "recording not started: \(Self.describe(error))")
            }
            teardown()
            removeFile(url)
            throw VoiceRecordingError.cannotStart
        }
    }

    var elapsedMs: Int {
        guard let take else { return 0 }
        return capture(of: take).milliseconds
    }

    func stop() -> ChatVoiceRecording? {
        guard let ending = take else { return nil }
        // The length first: the engine is stopped in the teardown, and a stopped engine's time is not valid.
        let captured = capture(of: ending)
        teardown()
        return recording(at: ending.url, milliseconds: captured.milliseconds)
    }

    func cancel() {
        guard let ending = take else { return }
        teardown()
        removeFile(ending.url)
    }

    func discard(_ recording: ChatVoiceRecording) {
        removeFile(recording.fileURL)
    }

    // MARK: Ends the caller did not ask for

    /// The engine ended on its own. `record(forDuration:)` is asked for the longest length a message may have, so a
    /// recording that finishes well is one that reached it, and its length is the limit.
    private func engineFinished(successfully: Bool, take id: UUID) {
        guard let ending = take, ending.id == id else { return }
        teardown()
        if successfully {
            let recording = ChatVoiceRecording(fileURL: ending.url, durationMs: ChatRules.maxVoiceMilliseconds)
            onEnded?(.reachedLimit, recording)
        } else {
            // A recording that failed to encode leaves a file nobody can play.
            removeFile(ending.url)
            onEnded?(.failed, nil)
        }
    }

    /// The system took the recording away. What was captured is handed over. When the engine had stopped itself at the
    /// limit a moment before (a minute on the clock), the recording reached the limit, and that is what is said.
    private func endBySystem(take id: UUID) {
        guard let ending = take, ending.id == id else { return }
        let captured = capture(of: ending)
        teardown()
        onEnded?(
            captured.reachedLimit ? .reachedLimit : .interrupted,
            recording(at: ending.url, milliseconds: captured.milliseconds))
    }

    /// The three ways the system ends a recording, each as `.interrupted` (or as `.reachedLimit`, when the engine had
    /// just stopped itself at the limit).
    private func observeEnds(of id: UUID) -> [any NSObjectProtocol] {
        [
            // The audio session became inactive: a call, an alarm, Siri or another app's audio took it. This is what
            // `AVAudioSession.interruptionNotification`, deprecated in iOS 27, said.
            notificationCenter.addObserver(
                forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: notificationQueue
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.endBySystem(take: id) }
            },
            // A device was lost: the headphones or the microphone in use were taken away. Any other change leaves the
            // recording alone, and ours first: `setCategory` posts one with the reason `categoryChange`.
            notificationCenter.addObserver(
                forName: AVAudioSession.routeChangeNotification, object: nil, queue: notificationQueue
            ) { [weak self] notification in
                let reason = (notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt)
                    .flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
                guard reason == .oldDeviceUnavailable else { return }
                MainActor.assumeIsolated { self?.endBySystem(take: id) }
            },
            notificationCenter.addObserver(
                forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: notificationQueue
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.endBySystem(take: id) }
            },
        ]
    }

    // MARK: One way out

    /// The one way out of a recording. In this order: stop listening, stop the engine, set the session back as it was
    /// found, and be idle. The recording's file is the caller's to keep or delete.
    private func teardown() {
        guard let ending = take else { return }
        for observer in ending.observers {
            notificationCenter.removeObserver(observer)
        }
        // An engine may tell about its own stop, and nobody is waiting for that.
        ending.engine?.onFinished = nil
        ending.engine?.stop()
        do {
            try audioSession.setCategory(
                ending.remembered.category, mode: ending.remembered.mode, options: ending.remembered.options)
        } catch {
            // Nothing more can be done, and the recorder is idle all the same.
            AppLog.error("voice", "audio session not handed back: \(Self.describe(error))")
        }
        take = nil
    }

    // MARK: Helpers

    /// What the recording has captured.
    ///
    /// While the engine records, its own `currentTime` is the length (0 is nothing captured yet). An engine that is not
    /// recording was stopped by someone else, because this recorder stops one only in `teardown()`, which ends the
    /// recording: it stopped itself at the limit (and the finish it tells its delegate reaches the recorder only a
    /// moment later), the system took the audio away, or it failed. Its `currentTime` is not believed then, even when it
    /// is not 0: `AVAudioRecorder.h` says it is only valid while recording. The length is what the clock says since the
    /// engine began to record, kept from 0 to the limit, and a length of about a minute (a second less counts) is the
    /// limit: the message is whole. A length of 0 is nothing captured.
    private func capture(of take: Take) -> Capture {
        guard let engine = take.engine else { return Capture(milliseconds: 0, reachedLimit: false) }
        if engine.isRecording {
            return Capture(milliseconds: Self.milliseconds(engine.currentTime), reachedLimit: false)
        }
        let elapsed = min(max(uptimeMilliseconds() - take.startedAtMs, 0), ChatRules.maxVoiceMilliseconds)
        if elapsed >= Self.limitReadingMs {
            return Capture(milliseconds: ChatRules.maxVoiceMilliseconds, reachedLimit: true)
        }
        return Capture(milliseconds: elapsed, reachedLimit: false)
    }

    /// The recording to hand over, or nil, with its file deleted, when nothing was captured.
    private func recording(at url: URL, milliseconds: Int) -> ChatVoiceRecording? {
        guard milliseconds > 0 else {
            removeFile(url)
            return nil
        }
        return ChatVoiceRecording(fileURL: url, durationMs: milliseconds)
    }

    private func removeFile(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    /// Whole milliseconds of `seconds`, from 0 to the limit. A reading that is not a number is 0.
    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        let milliseconds = (seconds * 1_000).rounded()
        guard milliseconds > 0 else { return 0 }
        return Int(min(milliseconds, Double(ChatRules.maxVoiceMilliseconds)))
    }

    /// The domain and code of an error: enough to find it again, and no path or name.
    private static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}

// MARK: - The system's side of the seams

/// `AVAudioRecorder` behind `VoiceRecorderEngine`. It is the recorder's delegate: the system calls a delegate on a
/// thread of its choosing, so each call hops to the main actor before it tells anyone.
final class SystemVoiceRecorderEngine: NSObject, VoiceRecorderEngine, AVAudioRecorderDelegate {
    private let recorder: AVAudioRecorder
    var onFinished: (@MainActor (Bool) -> Void)?

    init(url: URL, settings: [String: Any]) throws {
        recorder = try AVAudioRecorder(url: url, settings: settings)
        super.init()
        recorder.delegate = self
    }

    var currentTime: TimeInterval { recorder.currentTime }

    var isRecording: Bool { recorder.isRecording }

    func record(forDuration duration: TimeInterval) -> Bool {
        recorder.record(forDuration: duration)
    }

    func stop() {
        recorder.stop()
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.onFinished?(flag) }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: (any Error)?) {
        Task { @MainActor [weak self] in self?.onFinished?(false) }
    }
}

/// The system's audio session and `AVAudioApplication`, behind `VoiceAudioSession`.
final class SystemVoiceAudioSession: VoiceAudioSession {
    private let session = AVAudioSession.sharedInstance()

    var category: AVAudioSession.Category { session.category }
    var mode: AVAudioSession.Mode { session.mode }
    var categoryOptions: AVAudioSession.CategoryOptions { session.categoryOptions }

    func setCategory(
        _ category: AVAudioSession.Category, mode: AVAudioSession.Mode, options: AVAudioSession.CategoryOptions
    ) throws {
        try session.setCategory(category, mode: mode, options: options)
    }

    func setActive(_ active: Bool) throws {
        try session.setActive(active)
    }

    var recordPermission: VoiceRecordingPermission {
        Self.permission(from: AVAudioApplication.shared.recordPermission)
    }

    /// The three answers of `AVAudioApplication`, as the app's own. An answer the system adds later reads as not asked.
    static func permission(from system: AVAudioApplication.recordPermission) -> VoiceRecordingPermission {
        switch system {
        case .granted: .granted
        case .denied: .denied
        case .undetermined: .undetermined
        @unknown default: .undetermined
        }
    }

    func requestRecordPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }
}
