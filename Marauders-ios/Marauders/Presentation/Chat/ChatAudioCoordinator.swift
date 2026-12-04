//
//  ChatAudioCoordinator.swift
//  Marauders
//

import Foundation
import Observation

/// Lets one thing play, speak or record at a time across the chat: a voice message, a spoken translation, or a
/// recording. Starting an output stops the others (a recording stops both of the other two), and `stopAll()` is what
/// leaving the conversation calls.
///
/// Each output registers a closure that stops it, and tells the coordinator before it starts (`willStart`) and after it
/// stops (`didStop`). The coordinator keeps no audio of its own and knows nothing of what the outputs do.
///
/// The order a caller can rely on: `willStart(_:)` has run the stop closures of the OTHER outputs by the time it
/// returns, so a recording can call `willStart(.recording)` and then start its recorder, with no playback or speech
/// still running.
@MainActor
@Observable
final class ChatAudioCoordinator {
    enum Output: CaseIterable {
        case voiceMessage
        case speech
        case recording
    }

    /// True from `willStart(.recording)` until the recording stops (`didStop(.recording)`), another output starts, or
    /// `stopAll()`. The conversation's views disable Play and Listen while it is true.
    private(set) var isRecording = false

    /// The output that started last and has not stopped since, if any. A `didStop` of any other output is a late word
    /// from one that was already stopped, and changes nothing. A paused voice message is not current (R111): the
    /// playback reports `didStop` when it pauses and `willStart` when it resumes.
    private(set) var current: Output?

    /// One closure per output: a second registration replaces the first.
    @ObservationIgnored private var stoppers: [Output: @MainActor () -> Void] = [:]

    /// Held while an output is active (from its `willStart` until its `didStop`, a message that is still loading
    /// included), so that Auto-Lock does not end a recording or cut a message or a Listen. A paused message is not
    /// active and holds nothing, so the screen may lock on it.
    @ObservationIgnored private let screenAwake: any ScreenAwakeKeeping

    /// - Parameter screenAwake: What keeps the screen from locking while an output is active. The default holds nothing.
    init(screenAwake: any ScreenAwakeKeeping = NoScreenAwakeKeeper()) {
        self.screenAwake = screenAwake
    }

    /// Registers how `output` is stopped. The closure must be harmless when its output is not running.
    func register(_ output: Output, stop: @escaping @MainActor () -> Void) {
        stoppers[output] = stop
    }

    /// `output` is about to start: it becomes the current output and every other output is stopped, now, before this
    /// returns. An output that has registered no closure is skipped.
    func willStart(_ output: Output) {
        // The new output is current first, so a stop closure that looks sees the output that is taking over, and the
        // `didStop` it may report for itself is for an output that is no longer current: it changes nothing.
        setCurrent(output)
        for other in Output.allCases where other != output {
            stoppers[other]?()
        }
    }

    /// `output` has stopped. It changes nothing when `output` is not the current one.
    func didStop(_ output: Output) {
        guard current == output else { return }
        setCurrent(nil)
    }

    /// Stops every output, whatever is current: leaving the conversation, or signing out. Every closure that is
    /// registered runs, once, in the order of `Output.allCases`.
    func stopAll() {
        setCurrent(nil)
        for output in Output.allCases {
            stoppers[output]?()
        }
    }

    /// Both published values change together, and only when they change, so a view that reads `isRecording` is not
    /// redrawn when a voice message starts. The screen is held when an output starts with none running and released
    /// when the last one stops (a pause counts as a stop): one output replacing another of another kind is neither. A
    /// voice message replaced by another one releases and holds again within one synchronous call (the playback stops
    /// the first before it starts the second), which the idle timer cannot see.
    private func setCurrent(_ output: Output?) {
        let wasRunning = current != nil
        if current != output { current = output }
        if wasRunning != (output != nil) { screenAwake.setHeld(output != nil) }
        let recording = output == .recording
        if isRecording != recording { isRecording = recording }
    }
}
