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
    /// from one that was already stopped, and changes nothing.
    private(set) var current: Output?

    /// One closure per output: a second registration replaces the first.
    @ObservationIgnored private var stoppers: [Output: @MainActor () -> Void] = [:]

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
    /// redrawn when a voice message starts.
    private func setCurrent(_ output: Output?) {
        if current != output { current = output }
        let recording = output == .recording
        if isRecording != recording { isRecording = recording }
    }
}
