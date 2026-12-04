//
//  ChatVoiceTranscriber.swift
//  Marauders
//

import AVFoundation
import Foundation
import Speech
import os

// MARK: - The two seams

/// The speech assets of this iPhone, as the transcriber uses them. Locales are named by their BCP-47 identifier
/// ("th-TH"). The Simulator has no speech assets, so the tests stand a fake in its place.
nonisolated protocol VoiceSpeechAssets: Sendable {
    /// Whether Dictation supports the locale on this iPhone.
    func supports(_ localeIdentifier: String) async -> Bool
    /// Whether the locale's Dictation pack is on this iPhone.
    func isInstalled(_ localeIdentifier: String) async -> Bool
    /// How many locales the app may hold reserved at once.
    var maximumReservedLocales: Int { get }
    /// The locales the app holds reserved now, in the order the system lists them.
    func reservedLocaleIdentifiers() async -> [String]
    /// Reserves the locale for the app. False, or a throw, when it was not reserved.
    func reserve(_ localeIdentifier: String) async throws -> Bool
    /// Gives up the app's reservation of the locale. False when it was not given up.
    func release(_ localeIdentifier: String) async -> Bool
    /// Installs the locale's Dictation pack, reporting its progress from 0 to 1.
    func install(_ localeIdentifier: String, progress: @escaping @Sendable (Double) -> Void) async throws
}

/// The Dictation engine: writes a whole audio file down in a locale that is installed and reserved.
nonisolated protocol VoiceDictating: Sendable {
    func dictate(file: URL, localeIdentifier: String) async throws -> String
}

// MARK: - The transcriber

/// Writes a voice message down on the sender's iPhone with Apple's Dictation recognizer, for the languages of
/// `VoiceTranscriptionPlan`.
///
/// The app's dubbing may already hold every speech locale the system lets an app reserve
/// (`AssetInventory.maximumReservedLocales`), and a locale must be reserved to be used. So the work is one span:
/// lend one of the app's locales when the set is full, reserve the message's locale, install its pack when the person
/// asked for that, write the file down, then release the message's locale and reserve the lent one again. That cleanup
/// runs whatever happened (success, a failure, the deadline, a cancellation): it runs in a task of its own that the call
/// waits for, so a cancelled caller cannot cut it short, and a failed cleanup step is logged and never changes the
/// answer. Spans never overlap: a gate lets one run at a time, in the order the calls came, and is let go only once a
/// span's cleanup has finished.
///
/// The engine gets `deadline` to answer. An engine that does not answer in time is cancelled and left behind, even one
/// that never notices the cancellation, so a hung engine cannot keep a lent locale away from dubbing. A pack install has
/// no deadline (a long download is fine), but a cancelled caller abandons it the same way (R98): the span cleans up and
/// the gate is let go even when the install never notices the cancellation, and its late answer and progress are dropped.
nonisolated final class ChatVoiceTranscriber: VoiceTranscribing {
    private let assets: any VoiceSpeechAssets
    private let dictation: any VoiceDictating
    private let deadline: Duration
    /// Not private only so that a test can see how many calls wait at it (`VoiceSpanGate.waitingCount`).
    let gate = VoiceSpanGate()

    init(
        assets: any VoiceSpeechAssets = AppleVoiceSpeechAssets(),
        dictation: any VoiceDictating = AppleVoiceDictation(),
        deadline: Duration = .seconds(45)
    ) {
        self.assets = assets
        self.dictation = dictation
        self.deadline = deadline
    }

    @concurrent
    func transcribe(
        _ recording: ChatVoiceRecording, languageCode: String, installingPack: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async -> VoiceTranscriptionOutcome {
        guard let entry = VoiceTranscriptionPlan.entry(forLanguage: languageCode),
            await assets.supports(entry.localeIdentifier)
        else { return .notEnabled }
        let target = entry.localeIdentifier
        let installed = await assets.isInstalled(target)
        guard installed || installingPack else { return .packMissing }

        // A call cancelled while it waits leaves the queue without ever holding the gate, and has changed nothing.
        guard await gate.enter() else { return .failed }
        var written: String?
        if !Task.isCancelled {
            written = await span(
                target: target, installing: !installed, file: recording.fileURL, progress: progress)
        }
        gate.leave()

        guard let written, !Task.isCancelled else { return .failed }
        return Self.outcome(of: written, languageCode: languageCode)
    }

    // MARK: The span

    /// Makes the target locale ready, writes the file down and cleans up. Nil when nothing usable came of it.
    private func span(
        target: String, installing: Bool, file: URL, progress: @escaping @Sendable (Double) -> Void
    ) async -> String? {
        var lent: String?
        let reserved = await assets.reservedLocaleIdentifiers()
        guard !reserved.contains(target) else {
            // Already the app's: nothing is lent, reserved or released for it.
            return await use(target, installing: installing, file: file, progress: progress)
        }
        if reserved.count >= assets.maximumReservedLocales, let lender = reserved.first(where: { $0 != target }) {
            guard await assets.release(lender) else {
                await AppLog.error(Self.logCategory, "a reserved speech locale could not be lent")
                return nil
            }
            lent = lender
        }
        var reservedTarget = false
        do {
            reservedTarget = try await assets.reserve(target)
            if !reservedTarget { await AppLog.error(Self.logCategory, "speech locale reservation refused") }
        } catch {
            await AppLog.error(Self.logCategory, "speech locale not reserved: \(Self.describe(error))")
        }
        guard reservedTarget else {
            await cleanUp(release: nil, restore: lent)
            return nil
        }
        let written = await use(target, installing: installing, file: file, progress: progress)
        await cleanUp(release: target, restore: lent)
        return written
    }

    /// Installs the pack when asked to, then writes the file down within the deadline. Nil when either fails.
    private func use(
        _ target: String, installing: Bool, file: URL, progress: @escaping @Sendable (Double) -> Void
    ) async -> String? {
        if installing {
            guard !Task.isCancelled else { return nil }
            let assets = assets
            // Once the caller is cancelled, the install is abandoned (left running, its late answer dropped) and its
            // progress reaches nobody: nobody has shown that a download honours its cancellation, and one that does not
            // would otherwise hold the gate, and a lent locale, until a relaunch. No deadline: a long download is fine.
            let abandoned = OSAllocatedUnfairLock(initialState: false)
            do {
                try await withTaskCancellationHandler {
                    try await withAbandonOnCancel {
                        try await assets.install(target) { fraction in
                            if !abandoned.withLock({ $0 }) { progress(fraction) }
                        }
                    }
                } onCancel: {
                    abandoned.withLock { $0 = true }
                }
            } catch is CancellationError {
                return nil
            } catch {
                await AppLog.error(Self.logCategory, "speech pack not installed: \(Self.describe(error))")
                return nil
            }
            guard await assets.isInstalled(target) else {
                await AppLog.error(Self.logCategory, "speech pack still missing after its install")
                return nil
            }
        }
        guard !Task.isCancelled else { return nil }
        let dictation = dictation
        do {
            // The engine runs in a task of its own, raced against a timer: the first to answer wins, and an engine
            // that overruns is cancelled and left behind even when it never notices.
            return try await withDeadline(deadline) {
                try await dictation.dictate(file: file, localeIdentifier: target)
            }
        } catch is DeadlineExceededError {
            await AppLog.error(Self.logCategory, "dictation passed its deadline")
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            await AppLog.error(Self.logCategory, "dictation failed: \(Self.describe(error))")
            return nil
        }
    }

    /// Releases the locale the span reserved, then reserves the lent one again. It runs in a task of its own, which a
    /// cancelled caller does not cancel, and the caller waits for it.
    private func cleanUp(release target: String?, restore lent: String?) async {
        let assets = assets
        await Task {
            if let target, await !assets.release(target) {
                await AppLog.error(Self.logCategory, "speech locale not released after use")
            }
            if let lent {
                do {
                    if try await !assets.reserve(lent) {
                        await AppLog.error(Self.logCategory, "lent speech locale not reserved again")
                    }
                } catch {
                    await AppLog.error(
                        Self.logCategory, "lent speech locale not reserved again: \(Self.describe(error))")
                }
            }
        }.value
    }

    // MARK: Helpers

    private static let logCategory = "voice.transcribe"

    /// The text as the sender will see it: Thai gets word spaces, then the transcript's rule. Never cut: a text over
    /// the limit fails.
    private static func outcome(of written: String, languageCode: String) -> VoiceTranscriptionOutcome {
        let spaced = VoiceTranscriptText.spaced(written, languageCode: languageCode)
        guard let text = ChatRules.normalizedVoiceTranscript(spaced) else { return .failed }
        return text.isEmpty ? .nothingHeard : .text(text)
    }

    /// The domain and code of an error: enough to find it again, and no text, path or name.
    private static func describe(_ error: any Error) -> String {
        let nsError = error as NSError
        return "\(nsError.domain) \(nsError.code)"
    }
}

// MARK: - The gate

/// Lets one span run at a time, in the order the calls asked.
///
/// An actor alone would not do: its methods let others in at every `await`. So the gate is a lock over an explicit
/// queue of waiting continuations. `enter()` takes the gate at once when it is free, or joins the end of the queue;
/// `leave()` hands the gate straight to the first waiter, or frees it. A waiter that is cancelled is taken out of the
/// queue and told no, without ever holding the gate, and the gate goes on working for the others.
nonisolated final class VoiceSpanGate: Sendable {
    private struct Waiter: Sendable {
        let ticket: UInt64
        let continuation: CheckedContinuation<Bool, Never>
    }

    private struct State: Sendable {
        var isHeld = false
        var nextTicket: UInt64 = 0
        /// Tickets not answered yet: in `queue`, or about to join it.
        var unanswered: Set<UInt64> = []
        var queue: [Waiter] = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// How many calls wait in the queue now, in the order they came. A test waits on it instead of sleeping.
    var waitingCount: Int { state.withLock { $0.queue.count } }

    /// True once the caller holds the gate; it must then `leave()`. False when the caller was cancelled first: it
    /// never held the gate and must not leave it.
    func enter() async -> Bool {
        let ticket = state.withLock { state in
            let ticket = state.nextTicket
            state.nextTicket += 1
            state.unanswered.insert(ticket)
            return ticket
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let answer: Bool? = state.withLock { state in
                    // Cancelled before it could join the queue.
                    guard state.unanswered.contains(ticket) else { return false }
                    // The gate is free only when nobody waits: `leave()` hands it over while anyone does.
                    if !state.isHeld {
                        state.isHeld = true
                        state.unanswered.remove(ticket)
                        return true
                    }
                    state.queue.append(Waiter(ticket: ticket, continuation: continuation))
                    return nil
                }
                if let answer { continuation.resume(returning: answer) }
            }
        } onCancel: {
            let waiting: CheckedContinuation<Bool, Never>? = state.withLock { state in
                // Already answered: it holds the gate, and leaves it in the usual way.
                guard state.unanswered.remove(ticket) != nil else { return nil }
                // Not in the queue yet: it sees it was cancelled when it comes to join.
                guard let index = state.queue.firstIndex(where: { $0.ticket == ticket }) else { return nil }
                return state.queue.remove(at: index).continuation
            }
            waiting?.resume(returning: false)
        }
    }

    /// Hands the gate to the first waiter, or frees it when nobody waits.
    func leave() {
        let next: CheckedContinuation<Bool, Never>? = state.withLock { state in
            guard !state.queue.isEmpty else {
                state.isHeld = false
                return nil
            }
            let waiter = state.queue.removeFirst()
            state.unanswered.remove(waiter.ticket)
            return waiter.continuation
        }
        next?.resume(returning: true)
    }
}

// MARK: - Apple's side of the seams

nonisolated enum AppleVoiceSpeechError: Error, Equatable {
    /// Dictation does not support the locale on this iPhone.
    case unsupportedLocale
}

/// `DictationTranscriber` and `AssetInventory` behind `VoiceSpeechAssets`. It never requests or reads the Speech
/// Recognition authorization: Dictation through `SpeechAnalyzer` needs none.
nonisolated struct AppleVoiceSpeechAssets: VoiceSpeechAssets {
    func supports(_ localeIdentifier: String) async -> Bool {
        await Self.dictationLocale(localeIdentifier) != nil
    }

    /// From `DictationTranscriber.installedLocales`, compared by BCP-47 identifier. Not `AssetInventory.status`: it
    /// says "supported" for an installed th-TH until th-TH is reserved.
    func isInstalled(_ localeIdentifier: String) async -> Bool {
        guard let locale = await Self.dictationLocale(localeIdentifier) else { return false }
        let wanted = locale.identifier(.bcp47)
        return await DictationTranscriber.installedLocales.contains { $0.identifier(.bcp47) == wanted }
    }

    var maximumReservedLocales: Int { AssetInventory.maximumReservedLocales }

    func reservedLocaleIdentifiers() async -> [String] {
        await AssetInventory.reservedLocales.map { $0.identifier(.bcp47) }
    }

    func reserve(_ localeIdentifier: String) async throws -> Bool {
        try await AssetInventory.reserve(locale: Locale(identifier: localeIdentifier))
    }

    /// Releases the very `Locale` the system lists for the identifier, because it may be a variant of the one that was
    /// reserved.
    func release(_ localeIdentifier: String) async -> Bool {
        let listed = await AssetInventory.reservedLocales.first { $0.identifier(.bcp47) == localeIdentifier }
        return await AssetInventory.release(reservedLocale: listed ?? Locale(identifier: localeIdentifier))
    }

    func install(_ localeIdentifier: String, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let locale = await Self.dictationLocale(localeIdentifier) else {
            throw AppleVoiceSpeechError.unsupportedLocale
        }
        let module = DictationTranscriber(locale: locale, preset: .longDictation)
        guard let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) else {
            // Nothing to install.
            progress(1)
            return
        }
        let ticker = Task {
            while !Task.isCancelled {
                progress(min(max(request.progress.fractionCompleted, 0), 1))
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        do {
            // A cancelled install stops its ticker at once, even if the download itself does not give up.
            try await withTaskCancellationHandler {
                try await request.downloadAndInstall()
            } onCancel: {
                ticker.cancel()
            }
        } catch {
            ticker.cancel()
            await ticker.value
            throw error
        }
        // The ticker has stopped before the last report, so no earlier fraction can follow it.
        ticker.cancel()
        await ticker.value
        progress(1)
    }

    /// Dictation's own locale for the identifier, or nil when Dictation does not support it.
    private static func dictationLocale(_ identifier: String) async -> Locale? {
        await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier))
    }
}

/// `DictationTranscriber` with the `.longDictation` preset, fed the whole file through `SpeechAnalyzer`. The results are
/// joined with a space. It never requests or reads the Speech Recognition authorization.
nonisolated struct AppleVoiceDictation: VoiceDictating {
    @concurrent
    func dictate(file: URL, localeIdentifier: String) async throws -> String {
        guard
            let locale = await DictationTranscriber.supportedLocale(
                equivalentTo: Locale(identifier: localeIdentifier))
        else { throw AppleVoiceSpeechError.unsupportedLocale }
        let transcriber = DictationTranscriber(locale: locale, preset: .longDictation)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let results = Task {
            var parts: [String] = []
            for try await result in transcriber.results {
                parts.append(String(result.text.characters))
            }
            return parts.joined(separator: " ")
        }
        do {
            return try await withTaskCancellationHandler {
                let audio = try AVAudioFile(forReading: file)
                _ = try await analyzer.analyzeSequence(from: audio)
                try await analyzer.finalizeAndFinishThroughEndOfInput()
                return try await results.value
            } onCancel: {
                results.cancel()
                Task { await analyzer.cancelAndFinishNow() }
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            results.cancel()
            throw error
        }
    }
}
