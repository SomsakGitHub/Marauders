//
//  ChatVoicePlayerTests.swift
//  Marauders
//

import AVFoundation
import Foundation
import Testing
import UIKit

@testable import Marauders

/// The voice player over a fake engine and a fake audio session, so that no test touches the real session.
///
/// What these tests guard most is R25, the player's manners towards the audio session it shares with the feed and with
/// the recorder: before it plays, a session that is already `.playback` is left exactly as it is and only activated, any
/// other category becomes `.playback` with the default mode and no options and is then activated, and the session is
/// NEVER deactivated and never put back, whether the player pauses, stops or its file ends. A recording that starts right
/// after a playback ends as `.interrupted` on any `didBecomeInactive` notification, and the feed expects `.playback`.
/// Each is checked against the exact calls the player made to the session, in order.
///
/// The real `AVAudioPlayer` is proven on a phone; the Simulator only gets as far as building one for a generated file.
@MainActor
final class ChatVoicePlayerTests {
    // MARK: - Fakes

    /// What the audio session is set to.
    struct SessionState: Equatable, Sendable {
        let category: AVAudioSession.Category
        let mode: AVAudioSession.Mode
        let options: AVAudioSession.CategoryOptions

        /// What the feed sets (`VideoPlaybackConfigurator`): the player must leave all three alone.
        static let feed = SessionState(category: .playback, mode: .moviePlayback, options: [])
        /// What the player sets when the category is anything else.
        static let playback = SessionState(category: .playback, mode: .default, options: [])
        /// What a session holds before anything configures it.
        static let systemDefault = SessionState(category: .soloAmbient, mode: .default, options: [])
        static let ambientMixing = SessionState(category: .ambient, mode: .default, options: [.mixWithOthers])
        static let recording = SessionState(category: .playAndRecord, mode: .default, options: [.defaultToSpeaker])
    }

    /// Everything the player asks of the system, in the order it asks.
    enum Event: Equatable {
        case setCategory(AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)
        case setActive(Bool)
        case made(URL)
        case play
        case pause
        case stop
        /// What the player told its owner.
        case finished
    }

    enum Refused: Error { case category, activation, engine }

    @MainActor
    final class EventLog {
        private(set) var events: [Event] = []
        func add(_ event: Event) { events.append(event) }
        var count: Int { events.count }
        /// What happened since the log held `count` events.
        func events(since count: Int) -> [Event] { Array(events.dropFirst(count)) }
    }

    @MainActor
    final class FakeSession: VoicePlaybackSession {
        private let log: EventLog
        private(set) var state: SessionState
        private(set) var isActive = false
        var refusedCategory: AVAudioSession.Category?
        var activationFails = false

        init(log: EventLog, state: SessionState = .feed) {
            self.log = log
            self.state = state
        }

        func start(from state: SessionState) { self.state = state }

        var category: AVAudioSession.Category { state.category }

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
            isActive = active
        }
    }

    @MainActor
    final class FakeEngine: VoicePlayerEngine {
        let url: URL
        private let log: EventLog
        /// Seconds played, set by the test as the file plays.
        var currentTime: TimeInterval = 0
        var onFinished: (@MainActor (Bool) -> Void)?
        /// What `play()` answers, for the calls that follow.
        var playSucceeds = true

        init(url: URL, log: EventLog) {
            self.url = url
            self.log = log
        }

        func play() -> Bool {
            log.add(.play)
            return playSucceeds
        }

        func pause() { log.add(.pause) }
        func stop() { log.add(.stop) }

        /// The file ends on its own, or fails, as `AVAudioPlayer` tells its delegate.
        func finish(successfully: Bool = true) { onFinished?(successfully) }
    }

    /// Makes the engines the player asks for, and keeps them so a test can drive each.
    @MainActor
    final class Engines {
        private let log: EventLog
        private(set) var made: [FakeEngine] = []
        var refusesToMake = false
        var playSucceeds = true

        init(log: EventLog) { self.log = log }

        func make(_ url: URL) throws -> FakeEngine {
            log.add(.made(url))
            if refusesToMake { throw Refused.engine }
            let engine = FakeEngine(url: url, log: log)
            engine.playSucceeds = playSucceeds
            made.append(engine)
            return engine
        }
    }

    // MARK: - The rig

    private let log: EventLog
    private let session: FakeSession
    private let engines: Engines
    private let center = ChatVoiceRecorderTests.RecordingNotificationCenter()
    private let player: ChatVoicePlayer
    private let first = URL(fileURLWithPath: "/tmp/chat-voice-tests/first.m4a")
    private let second = URL(fileURLWithPath: "/tmp/chat-voice-tests/second.m4a")

    init() {
        let log = EventLog()
        let session = FakeSession(log: log)
        let engines = Engines(log: log)
        self.log = log
        self.session = session
        self.engines = engines
        // A nil queue runs a notification's observer where it is posted, so a test sees its effect at once.
        player = ChatVoicePlayer(
            audioSession: session, makeEngine: { try engines.make($0) }, notificationCenter: center,
            notificationQueue: nil)
        player.onFinished = { log.add(.finished) }
    }

    /// A player over a session that starts in `state`.
    private func start(from state: SessionState) {
        session.start(from: state)
    }

    private func engine(_ index: Int = 0) throws -> FakeEngine {
        try #require(engines.made.indices.contains(index) ? engines.made[index] : nil)
    }

    // MARK: - The session policy (R25)

    /// The feed's own setup: the category is already `.playback`, so the player changes nothing about it and only makes
    /// sure the session is active.
    @Test func aSessionThatIsAlreadyPlaybackIsLeftAloneAndOnlyActivated() throws {
        try player.play(fileURL: first)

        #expect(log.events == [.setActive(true), .made(first), .play])
        // The feed's mode and its option are still there.
        #expect(session.state == .feed)
        #expect(session.isActive)
    }

    @Test(arguments: [
        SessionState.systemDefault, .ambientMixing, .recording,
        SessionState(category: .record, mode: .default, options: []),
        SessionState(category: .multiRoute, mode: .default, options: []),
    ])
    func anyOtherCategoryBecomesPlaybackWithTheDefaultModeAndNoOptionsThenIsActivated(
        _ before: SessionState
    ) throws {
        start(from: before)

        try player.play(fileURL: first)

        #expect(log.events == [.setCategory(.playback, .default, []), .setActive(true), .made(first), .play])
        #expect(session.state == .playback)
        #expect(session.isActive)
    }

    /// Playing again finds `.playback` (its own, now) and does not set the category a second time.
    @Test func theCategoryIsSetOnceAndThenLeftAlone() throws {
        start(from: .systemDefault)
        try player.play(fileURL: first)
        let before = log.count

        try player.play(fileURL: second)

        #expect(log.events(since: before) == [.stop, .setActive(true), .made(second), .play])
        #expect(session.state == .playback)
    }

    /// The whole life of two files, with everything that touches the session picked out: it activates, and that is all.
    @Test func theSessionIsNeverDeactivatedNorPutBack() throws {
        start(from: .ambientMixing)

        try player.play(fileURL: first)
        player.pause()
        player.resume()
        try engine().finish()
        try player.play(fileURL: second)
        player.stop()
        try player.play(fileURL: first)
        try engine(2).finish(successfully: false)

        let sessionEvents = log.events.filter {
            switch $0 {
            case .setCategory, .setActive: true
            default: false
            }
        }
        #expect(
            sessionEvents == [
                .setCategory(.playback, .default, []),
                .setActive(true),  // play first
                .setActive(true),  // resume
                .setActive(true),  // play second
                .setActive(true),  // play first again
            ])
        #expect(!sessionEvents.contains(.setActive(false)))
        // Nothing restored the ambient session it found: the feed expects `.playback`.
        #expect(session.state == .playback)
        #expect(session.isActive)
    }

    @Test func pausingTouchesOnlyTheEngine() throws {
        try player.play(fileURL: first)
        let before = log.count

        player.pause()

        #expect(log.events(since: before) == [.pause])
    }

    @Test func stoppingTouchesOnlyTheEngine() throws {
        try player.play(fileURL: first)
        let before = log.count

        player.stop()

        #expect(log.events(since: before) == [.stop])
    }

    /// A file that ends on its own: the owner hears about it, and the session is not touched, nor is the engine asked to
    /// stop (it has stopped).
    @Test func aFileThatEndsTouchesNoSessionAndOnlyTellsItsOwner() throws {
        try player.play(fileURL: first)
        let before = log.count

        try engine().finish()

        #expect(log.events(since: before) == [.finished])
    }

    /// Resuming makes sure the session is still active, as playing does: a call or Siri may have taken it while the file
    /// was paused. It never changes the category it finds.
    @Test func resumingActivatesTheSessionAgainBeforeItPlays() throws {
        try player.play(fileURL: first)
        player.pause()
        let before = log.count

        player.resume()

        #expect(log.events(since: before) == [.setActive(true), .play])
        #expect(session.state == .feed)
    }

    // MARK: - Playing, replacing, finishing

    @Test func aLaterPlayStopsTheEarlierFileFirst() throws {
        try player.play(fileURL: first)

        try player.play(fileURL: second)

        #expect(log.events == [.setActive(true), .made(first), .play, .stop, .setActive(true), .made(second), .play])
        #expect(try engine(0).url == first)
        #expect(try engine(1).url == second)
    }

    /// The first file's end arrives after the second one started (the delegate hops to the main actor, and the person
    /// can tap in between): it must not end the second one.
    @Test func theLateEndOfAReplacedFileIsNotHeard() throws {
        try player.play(fileURL: first)
        try player.play(fileURL: second)
        let before = log.count

        try engine(0).finish()

        #expect(log.events(since: before).isEmpty)
        // The second file is still the player's, and it can be told to stop.
        player.stop()
        #expect(log.events(since: before) == [.stop])
    }

    @Test func theLateEndOfAStoppedFileIsNotHeard() throws {
        try player.play(fileURL: first)
        player.stop()
        let before = log.count

        try engine().finish()

        #expect(log.events(since: before).isEmpty)
    }

    @Test func aFileThatEndsTellsItsOwnerOnceAndLeavesNothingLoaded() throws {
        try player.play(fileURL: first)

        try engine().finish()
        try engine().finish()

        #expect(log.events.filter { $0 == .finished }.count == 1)
        #expect(player.currentTimeMs == 0)
        // Nothing is left to stop or pause.
        let before = log.count
        player.pause()
        player.stop()
        #expect(log.events(since: before).isEmpty)
    }

    /// A file that ended in an error is over too: the owner goes back to idle and the person can tap again.
    @Test func aFileThatEndedInAnErrorStillEndsThePlayback() throws {
        try player.play(fileURL: first)

        try engine().finish(successfully: false)

        #expect(log.events.last == .finished)
        #expect(player.currentTimeMs == 0)
    }

    @Test func aFinishedPlayerCanPlayAgain() throws {
        try player.play(fileURL: first)
        try engine().finish()

        try player.play(fileURL: first)

        #expect(engines.made.count == 2)
        #expect(log.events.last == .play)
    }

    // MARK: - A file that cannot be played

    @Test(arguments: [Refused.category, .activation, .engine])
    func aFileThatCannotStartThrowsAndLeavesNothingPlaying(_ cause: Refused) throws {
        start(from: .systemDefault)
        switch cause {
        case .category: session.refusedCategory = .playback
        case .activation: session.activationFails = true
        case .engine: engines.refusesToMake = true
        }

        #expect(throws: VoicePlayingError.cannotPlay) { try player.play(fileURL: first) }

        #expect(player.currentTimeMs == 0)
        #expect(!log.events.contains(.finished))
        // Nothing is playing, so there is nothing to stop.
        let before = log.count
        player.stop()
        #expect(log.events(since: before).isEmpty)
    }

    @Test func anEngineThatWillNotPlayThrowsAndLeavesNothingPlaying() throws {
        engines.playSucceeds = false

        #expect(throws: VoicePlayingError.cannotPlay) { try player.play(fileURL: first) }

        #expect(player.currentTimeMs == 0)
        #expect(!log.events.contains(.finished))
    }

    /// A failed play after a good one: the good one was replaced, so nothing plays now, and it does not come back.
    @Test func aFailedPlayAfterAGoodOneLeavesNothingPlaying() throws {
        try player.play(fileURL: first)
        engines.refusesToMake = true

        #expect(throws: VoicePlayingError.cannotPlay) { try player.play(fileURL: second) }

        #expect(player.currentTimeMs == 0)
        // The first file was stopped, and its late end is not heard.
        let before = log.count
        try engine(0).finish()
        #expect(log.events(since: before).isEmpty)
    }

    /// A resume the engine refuses cannot leave the owner thinking the file plays: it ends the playback.
    @Test func aResumeThatCannotPlayEndsThePlayback() throws {
        try player.play(fileURL: first)
        player.pause()
        try engine().playSucceeds = false
        let before = log.count

        player.resume()

        #expect(log.events(since: before) == [.setActive(true), .play, .finished])
        #expect(player.currentTimeMs == 0)
    }

    @Test func aResumeWhoseSessionWillNotActivateStillTriesToPlay() throws {
        try player.play(fileURL: first)
        player.pause()
        session.activationFails = true
        let before = log.count

        player.resume()

        // The session may already be active: the file is given its chance, and its answer decides.
        #expect(log.events(since: before) == [.setActive(true), .play])
        #expect(!log.events(since: before).contains(.finished))
    }

    @Test func pauseAndResumeWithNothingLoadedDoNothing() {
        player.pause()
        player.resume()
        player.stop()

        #expect(log.events.isEmpty)
    }

    // MARK: - The system takes the sound away (R97)

    /// The tests below post the helper's name, so they would pass even if the helper answered the wrong notification.
    /// This pins each system to the one it posts: iOS 27 has `didBecomeInactiveNotification`, iOS 26 only
    /// `interruptionNotification` for the same moment.
    @Test func theInactiveNameIsTheOneThisSystemPosts() {
        let theSystemsOwn: Notification.Name
        if #available(iOS 27.0, *) {
            theSystemsOwn = AVAudioSession.didBecomeInactiveNotification
        } else {
            theSystemsOwn = AVAudioSession.interruptionNotification
        }

        #expect(AVAudioSession.sessionBecameInactiveName == theSystemsOwn)
    }

    /// A call or Siri (the session became inactive), the app leaving the screen, or the headphones being taken away.
    /// The speaker's, the playback's and the listen model's tests post them too.
    enum SystemEnd: CaseIterable, Sendable {
        case inactive
        case background
        case oldDeviceUnavailable

        func post(on center: NotificationCenter) {
            switch self {
            case .inactive: center.post(name: AVAudioSession.sessionBecameInactiveName, object: nil)
            case .background: center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
            case .oldDeviceUnavailable: Self.postRouteChange(.oldDeviceUnavailable, on: center)
            }
        }

        static func postRouteChange(_ reason: AVAudioSession.RouteChangeReason, on center: NotificationCenter) {
            center.post(
                name: AVAudioSession.routeChangeNotification, object: nil,
                userInfo: [AVAudioSessionRouteChangeReasonKey: NSNumber(value: reason.rawValue)])
        }
    }

    private func post(_ end: SystemEnd) { end.post(on: center) }

    private func postRouteChange(_ reason: AVAudioSession.RouteChangeReason) {
        SystemEnd.postRouteChange(reason, on: center)
    }

    @Test(arguments: SystemEnd.allCases)
    func aSystemEndStopsAPlayingFileAndTellsItOnce(_ end: SystemEnd) throws {
        try player.play(fileURL: first)
        let before = log.count

        post(end)
        #expect(log.events(since: before) == [.stop, .finished])
        #expect(player.currentTimeMs == 0)

        // A second word changes nothing, and the engine's own late word is not heard either.
        post(end)
        post(.inactive)
        try engine().finish()
        #expect(log.events(since: before) == [.stop, .finished])
        #expect(center.observerCount == 0)
    }

    @Test(arguments: SystemEnd.allCases)
    func aSystemEndStopsAPausedFileToo(_ end: SystemEnd) throws {
        try player.play(fileURL: first)
        player.pause()
        let before = log.count

        post(end)

        #expect(log.events(since: before) == [.stop, .finished])
        #expect(center.observerCount == 0)
    }

    /// The player's own `setCategory` posts `.categoryChange`, and new headphones must not stop a message.
    @Test(arguments: [
        AVAudioSession.RouteChangeReason.categoryChange, .newDeviceAvailable, .override, .unknown,
    ])
    func anyOtherRouteChangeLeavesTheFilePlaying(_ reason: AVAudioSession.RouteChangeReason) throws {
        try player.play(fileURL: first)
        let before = log.count

        postRouteChange(reason)

        #expect(log.events(since: before).isEmpty)
        #expect(center.observerCount == 3)
    }

    @Test(arguments: SystemEnd.allCases)
    func aSystemEndWithNothingPlayingDoesNothing(_ end: SystemEnd) throws {
        post(end)
        #expect(log.events.isEmpty)

        try player.play(fileURL: first)
        player.stop()
        let afterStop = log.count
        post(end)
        #expect(log.events(since: afterStop).isEmpty)

        try player.play(fileURL: second)
        try engine(1).finish()
        let afterEnd = log.count
        post(end)
        #expect(log.events(since: afterEnd).isEmpty)
        #expect(center.observerCount == 0)
    }

    /// One set of observers for the file that plays: a second file replaces the first's.
    @Test func aSecondFileKeepsOneSetOfObservers() throws {
        try player.play(fileURL: first)
        try player.play(fileURL: second)
        #expect(center.observerCount == 3)
        let before = log.count

        post(.background)

        #expect(log.events(since: before) == [.stop, .finished])
        #expect(center.observerCount == 0)
    }

    /// A word that was already on its way when its file was stopped and a new one started (the production queue is the
    /// main queue) is about the old file, and the new one plays on.
    @Test func aLateWordOfAStoppedFileLeavesTheNextFilePlaying() throws {
        try player.play(fileURL: first)
        let oldBlocks = center.blocks(for: UIApplication.didEnterBackgroundNotification)
        try player.play(fileURL: second)
        let before = log.count

        for block in oldBlocks { block(Notification(name: UIApplication.didEnterBackgroundNotification)) }

        #expect(log.events(since: before).isEmpty)
        #expect(center.observerCount == 3)
    }

    // MARK: - The time

    @Test func theTimeIsWholeMillisecondsOfTheEngine() throws {
        #expect(player.currentTimeMs == 0)
        try player.play(fileURL: first)

        try engine().currentTime = 1.2344
        #expect(player.currentTimeMs == 1_234)
        try engine().currentTime = 1.2346
        #expect(player.currentTimeMs == 1_235)
        try engine().currentTime = 59.999
        #expect(player.currentTimeMs == 59_999)
    }

    /// Whatever a stopped or failing engine reads, the owner gets a number it can divide by.
    @Test func aTimeThatIsNotANumberIsZero() throws {
        try player.play(fileURL: first)

        for reading in [-3, .nan, .infinity, -.infinity, 1e300] as [TimeInterval] {
            try engine().currentTime = reading
            #expect(player.currentTimeMs == 0, "\(reading)")
        }
    }

    @Test func theTimeIsZeroWhenNothingIsLoaded() throws {
        try player.play(fileURL: first)
        try engine().currentTime = 2
        player.stop()

        #expect(player.currentTimeMs == 0)
    }

    // MARK: - The system's engine

    /// The Simulator builds a real `AVAudioPlayer` for a real m4a, as the recorder writes one. Whether it plays is
    /// proven on a phone.
    @Test func theSystemEngineOpensAnM4aTheRecorderWritesAndRefusesAFileThatIsNotAudio() throws {
        let root = FileManager.default.temporaryDirectory.appending(
            path: "ChatVoicePlayerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let recording = root.appending(path: "recording.m4a")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let silence = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_600))
        silence.frameLength = 1_600
        do {
            let file = try AVAudioFile(forWriting: recording, settings: ChatVoiceRecorder.settings)
            try file.write(from: silence)
        }

        let engine = try SystemVoicePlayerEngine(url: recording)

        #expect(engine.currentTime == 0)

        let notAudio = root.appending(path: "notes.m4a")
        try Data("this is not audio".utf8).write(to: notAudio)
        #expect(throws: (any Error).self) { try SystemVoicePlayerEngine(url: notAudio) }
        #expect(throws: (any Error).self) { try SystemVoicePlayerEngine(url: root.appending(path: "missing.m4a")) }
    }
}
