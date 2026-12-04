//
//  ChatAudioCoordinatorTests.swift
//  Marauders
//

import Foundation
import Observation
import Testing

@testable import Marauders

/// The coordinator that lets one thing play, speak or record at a time across the chat. Each output registers a closure
/// that stops it; starting one stops the others before `willStart` returns.
@MainActor
struct ChatAudioCoordinatorTests {
    typealias Output = ChatAudioCoordinator.Output

    /// Which outputs were stopped, in order. Each output's closure adds its own name.
    @MainActor
    final class Stops {
        private(set) var stopped: [Output] = []

        func closure(for output: Output) -> @MainActor () -> Void {
            { self.stopped.append(output) }
        }

        func clear() { stopped = [] }
    }

    /// The outputs that are running: each stop closure takes its own out.
    @MainActor
    final class Running {
        private(set) var outputs: Set<Output>

        init(_ outputs: Set<Output>) { self.outputs = outputs }

        func stop(_ output: Output) { outputs.remove(output) }
    }

    /// What the coordinator says at the moment a stop closure runs.
    @MainActor
    final class Seen {
        private(set) var currents: [Output?] = []
        private(set) var recordings: [Bool] = []

        func note(_ coordinator: ChatAudioCoordinator) {
            currents.append(coordinator.current)
            recordings.append(coordinator.isRecording)
        }
    }

    private let coordinator = ChatAudioCoordinator()
    private let stops = Stops()

    private func registerAll() {
        for output in Output.allCases {
            coordinator.register(output, stop: stops.closure(for: output))
        }
    }

    // MARK: - Starting an output stops the others

    @Test func startingAVoiceMessageStopsSpeechAndNotItself() {
        registerAll()

        coordinator.willStart(.voiceMessage)

        #expect(stops.stopped.contains(.speech))
        #expect(stops.stopped.contains(.recording))
        #expect(!stops.stopped.contains(.voiceMessage))
        #expect(stops.stopped.filter { $0 == .speech }.count == 1)
    }

    @Test func startingSpeechStopsTheVoiceMessageAndNotItself() {
        registerAll()

        coordinator.willStart(.speech)

        #expect(stops.stopped.contains(.voiceMessage))
        #expect(!stops.stopped.contains(.speech))
        #expect(stops.stopped.filter { $0 == .voiceMessage }.count == 1)
    }

    @Test func startingARecordingStopsBothAndNotItself() {
        registerAll()

        coordinator.willStart(.recording)

        #expect(Set(stops.stopped) == [.voiceMessage, .speech])
        #expect(stops.stopped.count == 2)
    }

    /// The closures have run when `willStart` returns, with no waiting: Task 10 calls `willStart(.recording)` and then
    /// `recorder.start()`, and nothing may still be playing or speaking by then. Every check above reads the stops right
    /// after the call for that reason; this one does it with a closure that does real work.
    @Test func theOthersAreStoppedByTheTimeWillStartReturns() {
        let running = Running(Set(Output.allCases))
        coordinator.register(.voiceMessage) { running.stop(.voiceMessage) }
        coordinator.register(.speech) { running.stop(.speech) }

        coordinator.willStart(.recording)

        #expect(running.outputs == [.recording])
    }

    /// The output that starts is current while the others are being stopped: a stop closure that looks at the
    /// coordinator sees the output that takes over, and `isRecording` already holds when a recording starts.
    @Test func theNewOutputIsCurrentWhileTheOthersAreBeingStopped() {
        let coordinator = coordinator
        let seen = Seen()
        coordinator.register(.voiceMessage) { seen.note(coordinator) }
        coordinator.register(.speech) { seen.note(coordinator) }

        coordinator.willStart(.recording)

        #expect(seen.currents == [.recording, .recording])
        #expect(seen.recordings == [true, true])
    }

    /// A voice message or speech that is not running anything is still told: the coordinator does not know what the
    /// others are doing, and the closures are idempotent.
    @Test func theOthersAreStoppedWhateverWasStartedBefore() {
        registerAll()

        coordinator.willStart(.recording)
        stops.clear()
        coordinator.willStart(.speech)

        #expect(Set(stops.stopped) == [.voiceMessage, .recording])
    }

    @Test func anOutputWithNoClosureIsSkipped() {
        coordinator.register(.speech, stop: stops.closure(for: .speech))

        coordinator.willStart(.recording)

        #expect(stops.stopped == [.speech])
        #expect(coordinator.isRecording)
    }

    @Test func aSecondRegistrationReplacesTheFirst() {
        let first = Stops()
        coordinator.register(.speech, stop: first.closure(for: .speech))
        coordinator.register(.speech, stop: stops.closure(for: .speech))

        coordinator.willStart(.voiceMessage)

        #expect(first.stopped.isEmpty)
        #expect(stops.stopped == [.speech])
    }

    // MARK: - isRecording

    @Test func isRecordingFollowsWillStartAndDidStop() {
        registerAll()
        #expect(!coordinator.isRecording)

        coordinator.willStart(.recording)
        #expect(coordinator.isRecording)

        coordinator.didStop(.recording)
        #expect(!coordinator.isRecording)
    }

    @Test func startingAnythingButARecordingIsNotRecording() {
        registerAll()

        coordinator.willStart(.voiceMessage)
        #expect(!coordinator.isRecording)

        coordinator.willStart(.speech)
        #expect(!coordinator.isRecording)
    }

    /// A recording that another output took over is not a recording any more: nothing is left to report `didStop`.
    @Test func startingAnotherOutputEndsTheRecordingState() {
        registerAll()
        coordinator.willStart(.recording)

        coordinator.willStart(.voiceMessage)

        #expect(!coordinator.isRecording)
        #expect(coordinator.current == .voiceMessage)
        #expect(stops.stopped.contains(.recording))
    }

    // MARK: - didStop

    @Test func didStopOfAnOutputThatIsNotCurrentChangesNothing() {
        registerAll()
        coordinator.willStart(.recording)

        // The playback and the speaker report that they stopped, a moment after the recording took over.
        coordinator.didStop(.voiceMessage)
        coordinator.didStop(.speech)

        #expect(coordinator.isRecording)
        #expect(coordinator.current == .recording)
    }

    @Test func didStopOfTheCurrentOutputClearsIt() {
        registerAll()
        coordinator.willStart(.voiceMessage)
        #expect(coordinator.current == .voiceMessage)

        coordinator.didStop(.voiceMessage)

        #expect(coordinator.current == nil)
    }

    @Test func didStopWithNothingStartedChangesNothing() {
        coordinator.didStop(.recording)
        coordinator.didStop(.voiceMessage)

        #expect(coordinator.current == nil)
        #expect(!coordinator.isRecording)
    }

    /// The closures of the outputs that are stopped report themselves (the playback calls `didStop(.voiceMessage)` from
    /// its stop). They do so while `willStart` is still running, and they must not end the output that is starting.
    @Test func aStopThatReportsItselfWhileAnotherOutputStartsLeavesTheNewOutputCurrent() {
        let coordinator = coordinator
        coordinator.register(.voiceMessage) { coordinator.didStop(.voiceMessage) }
        coordinator.register(.speech) { coordinator.didStop(.speech) }

        coordinator.willStart(.recording)

        #expect(coordinator.isRecording)
        #expect(coordinator.current == .recording)
    }

    // MARK: - stopAll

    @Test func stopAllCallsAllThreeStoppersOnceEach() {
        registerAll()

        coordinator.stopAll()

        #expect(stops.stopped.count == 3)
        #expect(Set(stops.stopped) == [.voiceMessage, .speech, .recording])
    }

    @Test func stopAllCallsThemWhateverIsCurrent() {
        registerAll()
        coordinator.willStart(.speech)
        stops.clear()

        coordinator.stopAll()

        #expect(Set(stops.stopped) == [.voiceMessage, .speech, .recording])
        #expect(stops.stopped.count == 3)
        #expect(coordinator.current == nil)
    }

    @Test func stopAllEndsTheRecordingState() {
        registerAll()
        coordinator.willStart(.recording)
        #expect(coordinator.isRecording)

        coordinator.stopAll()

        #expect(!coordinator.isRecording)
        #expect(coordinator.current == nil)
    }

    @Test func stopAllWithNothingRegisteredIsHarmless() {
        coordinator.stopAll()

        #expect(!coordinator.isRecording)
        #expect(coordinator.current == nil)
    }

    /// Leaving the conversation twice stops them twice: each closure is idempotent, and the coordinator does not skip
    /// one on a guess.
    @Test func stopAllCanBeCalledAgain() {
        registerAll()

        coordinator.stopAll()
        coordinator.stopAll()

        #expect(stops.stopped.count == 6)
    }

    // MARK: - The screen stays awake while an output is active

    /// What the coordinator asked of the screen, in order.
    @MainActor
    final class KeeperSpy: ScreenAwakeKeeping {
        private(set) var values: [Bool] = []

        func setHeld(_ held: Bool) { values.append(held) }
    }

    private func keptCoordinator() -> (ChatAudioCoordinator, KeeperSpy) {
        let keeper = KeeperSpy()
        let coordinator = ChatAudioCoordinator(screenAwake: keeper)
        for output in Output.allCases {
            coordinator.register(output, stop: stops.closure(for: output))
        }
        return (coordinator, keeper)
    }

    @Test func theScreenIsHeldAtTheFirstStartAndReleasedWhenTheCurrentOutputStops() {
        let (coordinator, keeper) = keptCoordinator()
        #expect(keeper.values.isEmpty)

        coordinator.willStart(.recording)
        #expect(keeper.values == [true])

        coordinator.didStop(.recording)
        #expect(keeper.values == [true, false])
    }

    /// One output taking over from another is neither a release nor a new hold: no flicker of the idle timer.
    @Test func anOutputThatReplacesAnotherKeepsTheHoldWithNoRelease() {
        let (coordinator, keeper) = keptCoordinator()
        coordinator.willStart(.voiceMessage)

        coordinator.willStart(.speech)
        #expect(keeper.values == [true])

        coordinator.didStop(.speech)
        #expect(keeper.values == [true, false])
    }

    /// The stopped output reports its stop a moment after another took over: the screen stays held.
    @Test func aLateStopOfAnOutputThatWasReplacedChangesNothing() {
        let (coordinator, keeper) = keptCoordinator()
        coordinator.willStart(.voiceMessage)
        coordinator.willStart(.speech)

        coordinator.didStop(.voiceMessage)

        #expect(keeper.values == [true])
        #expect(coordinator.current == .speech)
    }

    @Test func aStopWithNothingRunningAsksNothingOfTheScreen() {
        let (coordinator, keeper) = keptCoordinator()

        coordinator.didStop(.voiceMessage)
        coordinator.stopAll()

        #expect(keeper.values.isEmpty)
    }

    @Test func stopAllReleasesTheScreenOnce() {
        let (coordinator, keeper) = keptCoordinator()
        coordinator.willStart(.speech)

        coordinator.stopAll()
        coordinator.stopAll()

        #expect(keeper.values == [true, false])
    }

    /// A coordinator built with no keeper holds nothing and still works.
    @Test func aCoordinatorWithNoKeeperRunsAsBefore() {
        registerAll()
        coordinator.willStart(.recording)
        coordinator.didStop(.recording)
        #expect(coordinator.current == nil)
    }

    // MARK: - Observation

    /// The conversation's views disable Play and Listen while `isRecording`, so a change must reach them.
    @Test func isRecordingIsObserved() {
        let fired = Flag()

        withObservationTracking {
            _ = coordinator.isRecording
        } onChange: {
            fired.raise()
        }
        coordinator.willStart(.recording)

        #expect(fired.isRaised)
    }

    /// Starting a voice message does not change `isRecording`, so a view that only reads it is not redrawn for it.
    @Test func isRecordingIsNotNotifiedWhenItDoesNotChange() {
        let fired = Flag()
        withObservationTracking {
            _ = coordinator.isRecording
        } onChange: {
            fired.raise()
        }

        coordinator.willStart(.voiceMessage)
        coordinator.didStop(.voiceMessage)

        #expect(!fired.isRaised)
    }
}

/// Set from an observation callback, which is `@Sendable`.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false

    var isRaised: Bool { lock.withLock { raised } }

    func raise() { lock.withLock { raised = true } }
}
