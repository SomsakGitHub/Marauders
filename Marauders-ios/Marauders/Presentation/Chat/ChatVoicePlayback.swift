//
//  ChatVoicePlayback.swift
//  Marauders
//

import Foundation
import Observation

/// What each voice message of the chat is doing: idle, loading its audio, playing, paused, or failed to load. The state
/// is kept per message id and nowhere else, so a page merge that replaces message values cannot change it.
///
/// One message at a time (R24). The message that is being worked on is the playback's TURN: its audio is on its way, or
/// it plays, or it is paused. Starting another message ends the turn, whatever it was doing, and returns that message to
/// `.idle`: there is one player and no seeking, so a message that was cut off cannot be resumed in place, and a tap on
/// it plays it from the start. The same holds when something else takes the audio output (`ChatAudioCoordinator`: a
/// spoken translation, a recording, leaving the conversation).
///
/// A turn ends in one of five ways: the person stops it by starting another message, the coordinator stops it, the file
/// plays to its end, it fails, or `reset()` ends it. Each cancels the turn's sampler and its download, stops the player
/// when the player has the file, gives the audio output back, and moves the turn counter on. Every piece of work that
/// was started for a turn and comes back later (the download's answer, a sampler tick) checks that its turn is still the
/// current one before it changes anything, so a late result lands on nothing: it neither plays, nor stores, nor changes
/// the state of the message it was for or of any other.
@MainActor
@Observable
final class ChatVoicePlayback {
    enum State: Equatable {
        case idle
        case loading
        /// `progress` is how far the sound has played, from 0 to 1.
        case playing(progress: Double)
        case paused(progress: Double)
        /// The audio could not be loaded or played. A new tap tries again.
        case failed
    }

    /// The message whose audio is the playback's work, and what was asked of it.
    private struct Turn {
        let id: UUID
        /// Tells this turn from every other one, also another turn of the same message: a download that was started for
        /// an earlier turn must not play under a later one.
        let number: Int
        let durationMs: Int
    }

    /// Only messages that are not idle have an entry.
    private var states: [UUID: State] = [:]
    @ObservationIgnored private var turn: Turn?
    @ObservationIgnored private var turnCount = 0
    /// The current turn's download, while its audio is on its way.
    @ObservationIgnored private var downloadTask: Task<Data, any Error>?
    /// The task that publishes the current turn's progress while it plays. The playback owns it and ends it with the turn.
    @ObservationIgnored private var sampler: Task<Void, Never>?

    private let player: VoicePlaying
    private let cache: ChatVoiceCache
    private let fetch: FetchChatVoiceAudioUseCase
    private let coordinator: ChatAudioCoordinator
    private let sampleInterval: Duration
    private let sleep: @MainActor (Duration) async throws -> Void

    /// - Parameters:
    ///   - player: plays the files. It is the playback's alone: one file at a time.
    ///   - cache: where downloaded audio is kept.
    ///   - fetch: downloads a message's audio.
    ///   - coordinator: the audio output the playback shares with speech and recording. The playback registers itself
    ///     with it.
    ///   - sampleInterval: how often the progress is read while a message plays.
    ///   - sleep: waits for `sampleInterval`; a test replaces it so that no test sleeps for real.
    init(
        player: VoicePlaying,
        cache: ChatVoiceCache,
        fetch: FetchChatVoiceAudioUseCase,
        coordinator: ChatAudioCoordinator,
        sampleInterval: Duration = .milliseconds(100),
        sleep: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.player = player
        self.cache = cache
        self.fetch = fetch
        self.coordinator = coordinator
        self.sampleInterval = sampleInterval
        self.sleep = sleep
        player.onFinished = { [weak self] in self?.playerFinished() }
        coordinator.register(.voiceMessage) { [weak self] in self?.stop() }
    }

    /// A safety net, not a way to end a turn: whoever owns the playback ends it with `stop()` or `reset()` before it lets
    /// go. If it does not, the sampler goes with it and the file does not play on with nobody left to stop it.
    isolated deinit {
        sampler?.cancel()
        downloadTask?.cancel()
        guard let ending = turn else { return }
        if isPlayerEngaged(by: ending) { player.stop() }
        coordinator.didStop(.voiceMessage)
    }

    // MARK: State

    func state(for messageID: UUID) -> State {
        states[messageID] ?? .idle
    }

    // MARK: Toggling

    /// What a tap on a message's Play button does: starts it when it is idle or failed (loading its audio first when the
    /// cache has none), pauses it when it plays, resumes it when it is paused, and does nothing while it loads. Starting
    /// returns whatever else was playing to `.idle`. It returns when the message has started, failed, or has been
    /// abandoned, not when it ends.
    func toggle(messageID: UUID, handle: String, durationMs: Int) async {
        switch state(for: messageID) {
        case .loading: return
        case .playing: pause()
        case .paused: resume()
        case .idle, .failed:
            await start(messageID, handle: handle, durationMs: durationMs)
        }
    }

    /// The same tap for a file the outbox holds, which needs no download: `key` is whatever the caller keeps its state
    /// under (the outbox's client id). The file is the caller's, and the playback never deletes it.
    func toggleLocal(file: URL, key: UUID, durationMs: Int) {
        switch state(for: key) {
        case .loading: return
        case .playing: pause()
        case .paused: resume()
        case .idle, .failed:
            let starting = begin(key, durationMs: durationMs)
            play(file, in: starting, discardingOnFailure: false)
        }
    }

    /// Ends the turn that is under way, if any, and returns its message to `.idle`: what plays stops, what loads is
    /// abandoned. A message that failed stays failed. It is what the coordinator calls when another output starts, and
    /// leaving the conversation.
    func stop() {
        guard let ending = turn else { return }
        let stopsPlayer = isPlayerEngaged(by: ending)
        states[ending.id] = nil
        end(ending, stoppingPlayer: stopsPlayer)
    }

    /// Stops, forgets every message's state, and deletes every cached file: what sign-out calls.
    func reset() {
        stop()
        states.removeAll()
        cache.clear()
    }

    // MARK: Starting

    private func start(_ messageID: UUID, handle: String, durationMs: Int) async {
        let starting = begin(messageID, durationMs: durationMs)
        if !cache.contains(messageID) {
            states[messageID] = .loading
            guard await download(messageID, handle: handle, for: starting) else { return }
        }
        play(cache.url(forMessage: messageID), in: starting, discardingOnFailure: true)
    }

    /// Starts a turn for `id`: whatever was going on is ended first (R24), the turn is the playback's from now on, and
    /// the audio output is taken from speech and recording.
    private func begin(_ id: UUID, durationMs: Int) -> Turn {
        stop()
        turnCount += 1
        let starting = Turn(id: id, number: turnCount, durationMs: durationMs)
        turn = starting
        coordinator.willStart(.voiceMessage)
        return starting
    }

    /// Downloads the message's audio into the cache. False when the turn ended while the audio was on its way (the audio
    /// is dropped, never stored, and nothing is changed) or when the download or the cache failed (the message is
    /// `.failed` then).
    private func download(_ messageID: UUID, handle: String, for waiting: Turn) async -> Bool {
        let fetch = fetch
        let task = Task { try await fetch.execute(handle: handle, messageID: messageID) }
        downloadTask = task
        let result = await task.result
        // The person moved on, or the conversation was left, or the session ended, while the audio was on its way.
        guard isCurrent(waiting) else { return false }
        downloadTask = nil
        do {
            try cache.store(try result.get(), forMessage: messageID)
            return true
        } catch {
            AppLog.error("voice", "a voice message did not load: \(Self.describe(error))")
            fail(waiting)
            return false
        }
    }

    /// Plays `file` for the turn. A file the player cannot play fails the message; one that came from the cache is thrown
    /// away, so that the next tap downloads it again instead of failing on the same bytes.
    private func play(_ file: URL, in starting: Turn, discardingOnFailure: Bool) {
        do {
            try player.play(fileURL: file)
        } catch {
            AppLog.error("voice", "a voice message would not play")
            if discardingOnFailure { cache.discard(file) }
            fail(starting)
            return
        }
        states[starting.id] = .playing(progress: 0)
        startSampling(starting)
    }

    // MARK: Pausing and resuming

    /// Pauses the message that plays. A paused message is not an output that sounds (R111): the coordinator is told it
    /// stopped, so it no longer holds the screen awake. The turn stays, so Play resumes it; anything that starts meanwhile
    /// still ends it through the coordinator's stop closure, and the app leaving the screen ends it through the player.
    private func pause() {
        guard let pausing = turn, case .playing = states[pausing.id] else { return }
        sampler?.cancel()
        sampler = nil
        player.pause()
        // Read after the pause, so that the bar stops where the sound did.
        states[pausing.id] = .paused(progress: progress(of: pausing))
        coordinator.didStop(.voiceMessage)
    }

    /// Plays the paused message on. It takes the output again first (stopping speech or a recording, and holding the
    /// screen awake); a file the player cannot resume ends at once, and that end gives the output back.
    private func resume() {
        guard let resuming = turn, case .paused(let progress) = states[resuming.id] else { return }
        coordinator.willStart(.voiceMessage)
        player.resume()
        // A player that cannot resume the file ends it, and says so at once.
        guard isCurrent(resuming) else { return }
        states[resuming.id] = .playing(progress: progress)
        startSampling(resuming)
    }

    // MARK: Ending

    /// The file ended on its own, or with an error. The player says only that a file ended, and it never says so for one
    /// that was stopped or replaced, so this is the message that is playing now.
    private func playerFinished() {
        guard let ending = turn, isPlayerEngaged(by: ending) else { return }
        states[ending.id] = nil
        end(ending, stoppingPlayer: false)
    }

    private func fail(_ failing: Turn) {
        states[failing.id] = .failed
        end(failing, stoppingPlayer: false)
    }

    /// The one way out of a turn: cancels what runs for it, stops the player when it has the file, gives the audio
    /// output back and is idle. What the message becomes is the caller's to set.
    private func end(_ ending: Turn, stoppingPlayer: Bool) {
        sampler?.cancel()
        sampler = nil
        downloadTask?.cancel()
        downloadTask = nil
        if stoppingPlayer { player.stop() }
        turn = nil
        coordinator.didStop(.voiceMessage)
    }

    // MARK: Progress

    private func startSampling(_ sampled: Turn) {
        sampler?.cancel()
        let interval = sampleInterval
        let sleep = sleep
        // Weak, and ended by the turn: the sampler never keeps the playback alive, nor outlives it.
        sampler = Task { [weak self] in
            while !Task.isCancelled {
                do { try await sleep(interval) } catch { return }
                guard !Task.isCancelled, let self, self.publishProgress(of: sampled) else { return }
            }
        }
    }

    /// Publishes how far `sampled` has played, while it is the turn that plays. False when it is not, which ends the
    /// sampler.
    private func publishProgress(of sampled: Turn) -> Bool {
        guard isCurrent(sampled), case .playing = states[sampled.id] else { return false }
        let progress = progress(of: sampled)
        if states[sampled.id] != .playing(progress: progress) {
            states[sampled.id] = .playing(progress: progress)
        }
        return true
    }

    /// The player's time over the message's length, from 0 to 1. A message with no length has no progress.
    private func progress(of measured: Turn) -> Double {
        guard measured.durationMs > 0 else { return 0 }
        return min(max(Double(player.currentTimeMs) / Double(measured.durationMs), 0), 1)
    }

    // MARK: Helpers

    private func isCurrent(_ other: Turn) -> Bool {
        turn?.number == other.number
    }

    /// Whether the player has the turn's file: it plays or is paused.
    private func isPlayerEngaged(by checked: Turn) -> Bool {
        switch states[checked.id] {
        case .playing, .paused: true
        default: false
        }
    }

    /// The domain and code of an error: enough to find it again, and no path, name or id.
    private static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}
