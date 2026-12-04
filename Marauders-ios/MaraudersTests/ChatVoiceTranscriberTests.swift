//
//  ChatVoiceTranscriberTests.swift
//  MaraudersTests
//

import Foundation
import Synchronization
import Testing

@testable import Marauders

/// The transcriber over a fake speech system: the Simulator has no speech assets.
///
/// What these tests guard most is that writing a message down never takes a speech locale away from dubbing. The app
/// may hold only a few reserved locales and dubbing holds them all, so a span lends one, uses the target and gives the
/// lent one back. Every test checks the FINAL reserved set against the set before, whatever way the span ended, and the
/// exact order of the calls the transcriber made, from ONE list the fake writes every call to.
@Suite
struct ChatVoiceTranscriberTests {
    // MARK: - The fake speech system

    /// Every call the transcriber makes, in order.
    enum Call: Equatable, Sendable {
        case supports(String)
        case isInstalled(String)
        case reservedLocales
        case release(String)
        case reserve(String)
        case install(String)
        case dictate(String, file: String)

        /// A call that changes the system or uses the engine, as opposed to one that only asks.
        var isEffect: Bool {
            switch self {
            case .supports, .isInstalled, .reservedLocales: false
            case .release, .reserve, .install, .dictate: true
            }
        }
    }

    enum Refused: Error { case reserve, install, dictate, letGo }

    /// What one `dictate` does.
    enum Dictation: Sendable {
        case text(String)
        case fails
        /// Waits until the test lets it go, and does not notice a cancellation: an engine that hangs.
        case hangsIgnoringCancellation
        /// Waits for a long time, and gives up as soon as it is cancelled.
        case hangsHonouringCancellation
        /// Waits until the test lets it go, then answers this text.
        case waitsForLetGo(String)
    }

    /// How `reserve` answers for one locale.
    enum ReserveAnswer: Sendable {
        case refuses
        case throwsError
    }

    /// How `install` behaves.
    enum Install: Sendable {
        case installs
        case throwsError
        case leavesItMissing
        /// Reports 0.3, then waits until the test lets it go, and does not notice a cancellation: a download that
        /// `downloadAndInstall()` would not give up. Let go, it reports 1.0 and the pack is installed.
        case parksIgnoringCancellation
    }

    struct World: Sendable {
        var supported: Set<String> = ["th-TH", "ru-RU"]
        var installed: Set<String> = ["th-TH", "ru-RU"]
        var reserved: [String] = []
        var maximum = 5
        var reserveAnswers: [String: ReserveAnswer] = [:]
        var failingReleases: Set<String> = []
        var install: Install = .installs
        var dictations: [Dictation] = []
        var defaultText = "hello"
        var calls: [Call] = []
        var parked: [(text: String?, continuation: CheckedContinuation<String, any Error>)] = []
        var parkedInstalls: [CheckedContinuation<Void, Never>] = []
    }

    final class FakeSpeech: VoiceSpeechAssets, VoiceDictating {
        let world: Mutex<World>
        let dictateStarted: AsyncStream<Void>
        private let started: AsyncStream<Void>.Continuation
        let installStarted: AsyncStream<Void>
        private let installing: AsyncStream<Void>.Continuation

        init(_ world: World = World()) {
            self.world = Mutex(world)
            (dictateStarted, started) = AsyncStream.makeStream(of: Void.self)
            (installStarted, installing) = AsyncStream.makeStream(of: Void.self)
        }

        var calls: [Call] { world.withLock { $0.calls } }
        var effects: [Call] { calls.filter(\.isEffect) }
        var reserved: Set<String> { Set(world.withLock { $0.reserved }) }

        private func record(_ call: Call) {
            world.withLock { $0.calls.append(call) }
        }

        func supports(_ localeIdentifier: String) async -> Bool {
            world.withLock {
                $0.calls.append(.supports(localeIdentifier))
                return $0.supported.contains(localeIdentifier)
            }
        }

        func isInstalled(_ localeIdentifier: String) async -> Bool {
            world.withLock {
                $0.calls.append(.isInstalled(localeIdentifier))
                return $0.installed.contains(localeIdentifier)
            }
        }

        var maximumReservedLocales: Int { world.withLock { $0.maximum } }

        func reservedLocaleIdentifiers() async -> [String] {
            world.withLock {
                $0.calls.append(.reservedLocales)
                return $0.reserved
            }
        }

        func reserve(_ localeIdentifier: String) async throws -> Bool {
            let answer: Result<Bool, Refused> = world.withLock {
                $0.calls.append(.reserve(localeIdentifier))
                switch $0.reserveAnswers[localeIdentifier] {
                case .refuses: return .success(false)
                case .throwsError: return .failure(.reserve)
                case nil: break
                }
                if $0.reserved.contains(localeIdentifier) { return .success(true) }
                // The system's own rule: one more than the maximum throws (`tooManyAssetLocalesAllocated`).
                guard $0.reserved.count < $0.maximum else { return .failure(.reserve) }
                $0.reserved.append(localeIdentifier)
                return .success(true)
            }
            return try answer.get()
        }

        func release(_ localeIdentifier: String) async -> Bool {
            world.withLock {
                $0.calls.append(.release(localeIdentifier))
                guard !$0.failingReleases.contains(localeIdentifier),
                    let index = $0.reserved.firstIndex(of: localeIdentifier)
                else { return false }
                $0.reserved.remove(at: index)
                return true
            }
        }

        func install(_ localeIdentifier: String, progress: @escaping @Sendable (Double) -> Void) async throws {
            let behaviour = world.withLock {
                $0.calls.append(.install(localeIdentifier))
                return $0.install
            }
            switch behaviour {
            case .throwsError:
                throw Refused.install
            case .leavesItMissing:
                progress(1.0)
            case .installs:
                progress(0.5)
                progress(1.0)
                world.withLock { _ = $0.installed.insert(localeIdentifier) }
            case .parksIgnoringCancellation:
                progress(0.3)
                await withCheckedContinuation { continuation in
                    world.withLock { $0.parkedInstalls.append(continuation) }
                    installing.yield()
                }
                progress(1.0)
                world.withLock { _ = $0.installed.insert(localeIdentifier) }
            }
        }

        /// Lets every parked install finish.
        func letInstallsGo() {
            let parked = world.withLock {
                let parked = $0.parkedInstalls
                $0.parkedInstalls = []
                return parked
            }
            for continuation in parked { continuation.resume() }
        }

        /// Waits until an install has parked.
        func waitForInstall() async {
            var iterator = installStarted.makeAsyncIterator()
            _ = await iterator.next()
        }

        func dictate(file: URL, localeIdentifier: String) async throws -> String {
            let dictation = world.withLock {
                $0.calls.append(.dictate(localeIdentifier, file: file.lastPathComponent))
                return $0.dictations.isEmpty ? Dictation.text($0.defaultText) : $0.dictations.removeFirst()
            }
            started.yield()
            switch dictation {
            case .text(let text):
                return text
            case .fails:
                throw Refused.dictate
            case .hangsHonouringCancellation:
                try await Task.sleep(for: .seconds(30))
                return "too late"
            case .hangsIgnoringCancellation:
                return try await park(answering: nil)
            case .waitsForLetGo(let text):
                return try await park(answering: text)
            }
        }

        /// Waits for `letGo()`, whatever happens to the task meanwhile: a continuation does not notice a cancellation.
        private func park(answering text: String?) async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                world.withLock { $0.parked.append((text, continuation)) }
            }
        }

        /// Lets every waiting `dictate` answer: its text, or an error for one that hangs.
        func letGo() {
            let parked = world.withLock {
                let parked = $0.parked
                $0.parked = []
                return parked
            }
            for (text, continuation) in parked {
                if let text {
                    continuation.resume(returning: text)
                } else {
                    continuation.resume(throwing: Refused.letGo)
                }
            }
        }

        /// Waits until `dictate` has been entered `count` more times.
        func waitForDictation(count: Int = 1) async {
            var iterator = dictateStarted.makeAsyncIterator()
            for _ in 0..<count { _ = await iterator.next() }
        }
    }

    final class ProgressLog: Sendable {
        private let values = Mutex<[Double]>([])
        var all: [Double] { values.withLock { $0 } }
        func add(_ value: Double) { values.withLock { $0.append(value) } }
    }

    // MARK: - Helpers

    /// The dubbing locales an iPhone may hold, five of five, none of them a voice message's.
    static let dubbingLocales = ["en-US", "es-ES", "fr-FR", "de-DE", "ja-JP"]

    private func recording(_ name: String = "a") -> ChatVoiceRecording {
        ChatVoiceRecording(
            fileURL: FileManager.default.temporaryDirectory.appending(path: "\(name).m4a"), durationMs: 3_000)
    }

    private func makeTranscriber(_ fake: FakeSpeech, deadline: Duration = .seconds(30)) -> ChatVoiceTranscriber {
        ChatVoiceTranscriber(assets: fake, dictation: fake, deadline: deadline)
    }

    private func transcribe(
        _ transcriber: ChatVoiceTranscriber, _ name: String = "a", language: String = "th",
        installingPack: Bool = false, progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async -> VoiceTranscriptionOutcome {
        await transcriber.transcribe(
            recording(name), languageCode: language, installingPack: installingPack, progress: progress)
    }

    /// Waits, a few milliseconds at a time and two seconds at most, until `condition` holds.
    private func waitUntil(_ condition: () -> Bool) async {
        let limit = ContinuousClock.now + .seconds(2)
        while !condition(), ContinuousClock.now < limit {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - No row, no support

    @Test func aLanguageWithNoRowIsNotEnabledAndNothingIsCalled() async {
        let fake = FakeSpeech()

        let outcome = await transcribe(makeTranscriber(fake), language: "en")

        #expect(outcome == .notEnabled)
        #expect(fake.calls.isEmpty)
    }

    @Test func aLocaleTheIPhoneDoesNotSupportIsNotEnabled() async {
        var world = World()
        world.supported = []
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake), installingPack: true)

        #expect(outcome == .notEnabled)
        #expect(fake.calls == [.supports("th-TH")])
    }

    // MARK: - The span

    @Test func anInstalledPackWithAFreeSlotIsReservedUsedAndReleased() async {
        var world = World()
        world.reserved = ["en-US"]
        world.defaultText = "привет как дела"
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake), language: "ru")

        #expect(outcome == .text("привет как дела"))
        #expect(
            fake.calls == [
                .supports("ru-RU"), .isInstalled("ru-RU"), .reservedLocales, .reserve("ru-RU"),
                .dictate("ru-RU", file: "a.m4a"), .release("ru-RU"),
            ])
        #expect(fake.reserved == ["en-US"])
    }

    @Test func aFullSetLendsTheFirstLocaleAndGivesItBack() async {
        var world = World()
        world.reserved = Self.dubbingLocales
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake))

        #expect(outcome == .text("hello"))
        #expect(
            fake.effects == [
                .release("en-US"), .reserve("th-TH"), .dictate("th-TH", file: "a.m4a"), .release("th-TH"),
                .reserve("en-US"),
            ])
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    @Test func aTargetAlreadyReservedIsNeitherLentNorReservedNorReleased() async {
        var world = World()
        world.reserved = ["en-US", "es-ES", "th-TH", "fr-FR", "de-DE"]
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake))

        #expect(outcome == .text("hello"))
        #expect(fake.effects == [.dictate("th-TH", file: "a.m4a")])
        #expect(fake.reserved == ["en-US", "es-ES", "th-TH", "fr-FR", "de-DE"])
    }

    // MARK: - The pack

    @Test func aMissingPackWithoutInstallingIsPackMissingAndTouchesNothing() async {
        var world = World()
        world.installed = []
        world.reserved = Self.dubbingLocales
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake), installingPack: false)

        #expect(outcome == .packMissing)
        #expect(fake.calls == [.supports("th-TH"), .isInstalled("th-TH")])
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    @Test func aMissingPackIsInstalledInTheSameCallWithItsProgress() async {
        var world = World()
        world.installed = []
        let fake = FakeSpeech(world)
        let progress = ProgressLog()

        let outcome = await transcribe(
            makeTranscriber(fake), language: "ru", installingPack: true, progress: { progress.add($0) })

        #expect(outcome == .text("hello"))
        #expect(
            fake.effects == [
                .reserve("ru-RU"), .install("ru-RU"), .dictate("ru-RU", file: "a.m4a"), .release("ru-RU"),
            ])
        #expect(progress.all == [0.5, 1.0])
        #expect(fake.reserved.isEmpty)
    }

    @Test func anInstalledPackIsNotInstalledAgainWhenInstallingIsAllowed() async {
        let fake = FakeSpeech()

        let outcome = await transcribe(makeTranscriber(fake), installingPack: true)

        #expect(outcome == .text("hello"))
        #expect(!fake.calls.contains(.install("th-TH")))
    }

    @Test func anInstallThatThrowsFailsAndTheSpanStillReleasesAndRestores() async {
        var world = World()
        world.installed = []
        world.reserved = Self.dubbingLocales
        world.install = .throwsError
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake), language: "ru", installingPack: true)

        #expect(outcome == .failed)
        #expect(
            fake.effects == [
                .release("en-US"), .reserve("ru-RU"), .install("ru-RU"), .release("ru-RU"), .reserve("en-US"),
            ])
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    /// R98: an install that ignores its cancellation (nobody has shown that `downloadAndInstall()` honours one) is
    /// abandoned when the caller is cancelled: the call returns, the span cleans up, the gate is free for another
    /// conversation, and the install's late progress is dropped. A failure here fails within ten seconds, never hangs.
    @Test func aCancelledCallAbandonsAnInstallThatIgnoresItsCancellationAndFreesTheGate() async throws {
        var world = World()
        world.installed = ["th-TH"]
        world.reserved = Self.dubbingLocales
        world.install = .parksIgnoringCancellation
        let fake = FakeSpeech(world)
        let transcriber = makeTranscriber(fake)
        let progress = ProgressLog()
        // Whatever happens, nothing is left parked when the test ends.
        defer { fake.letInstallsGo() }

        let call = Task {
            await transcribe(
                transcriber, "a", language: "ru", installingPack: true, progress: { progress.add($0) })
        }
        await fake.waitForInstall()
        call.cancel()
        let outcome = try await withDeadline(.seconds(10)) { await call.value }

        // Read at the moment the call returned, with the install still parked.
        let reservedWhenReturned = fake.reserved
        let effectsWhenReturned = fake.effects
        #expect(outcome == .failed)
        #expect(fake.world.withLock { $0.parkedInstalls.count } == 1, "the install has not ended")
        #expect(reservedWhenReturned == Set(Self.dubbingLocales))
        #expect(
            effectsWhenReturned == [
                .release("en-US"), .reserve("ru-RU"), .install("ru-RU"), .release("ru-RU"), .reserve("en-US"),
            ])

        // Another conversation's recording is admitted by the gate and written down.
        let next = try await withDeadline(.seconds(10)) { await transcribe(transcriber, "b", language: "th") }
        #expect(next == .text("hello"))
        #expect(fake.reserved == Set(Self.dubbingLocales))

        // The abandoned install ends now; its last report reaches nobody.
        fake.letInstallsGo()
        await waitUntil { fake.world.withLock { $0.installed.contains("ru-RU") } }
        #expect(fake.world.withLock { $0.installed.contains("ru-RU") })
        #expect(progress.all == [0.3])
    }

    @Test func aPackStillMissingAfterItsInstallFailsWithoutDictating() async {
        var world = World()
        world.installed = []
        world.reserved = Self.dubbingLocales
        world.install = .leavesItMissing
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake), language: "ru", installingPack: true)

        #expect(outcome == .failed)
        #expect(
            fake.effects == [
                .release("en-US"), .reserve("ru-RU"), .install("ru-RU"), .release("ru-RU"), .reserve("en-US"),
            ])
        #expect(fake.calls.filter { $0 == .isInstalled("ru-RU") }.count == 2)
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    // MARK: - Reserving fails

    @Test(arguments: [ReserveAnswer.refuses, .throwsError])
    func aTargetThatCannotBeReservedFailsAndTheLentLocaleIsGivenBack(answer: ReserveAnswer) async {
        var world = World()
        world.reserved = Self.dubbingLocales
        world.reserveAnswers = ["th-TH": answer]
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake))

        #expect(outcome == .failed)
        #expect(fake.effects == [.release("en-US"), .reserve("th-TH"), .reserve("en-US")])
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    @Test func aLocaleThatCannotBeLentFailsAndNothingElseHappens() async {
        var world = World()
        world.reserved = Self.dubbingLocales
        world.failingReleases = ["en-US"]
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake))

        #expect(outcome == .failed)
        #expect(fake.effects == [.release("en-US")])
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    @Test func aRestoreThatFailsDoesNotChangeTheOutcome() async {
        var world = World()
        world.reserved = Self.dubbingLocales
        world.failingReleases = ["th-TH"]
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake))

        // The target could not be released, so the lent locale has no room to come back: logged, never fatal.
        #expect(outcome == .text("hello"))
        #expect(
            fake.effects == [
                .release("en-US"), .reserve("th-TH"), .dictate("th-TH", file: "a.m4a"), .release("th-TH"),
                .reserve("en-US"),
            ])
    }

    // MARK: - Dictation fails, is cancelled or never answers

    @Test func aDictationThatThrowsFailsAndRestores() async {
        var world = World()
        world.reserved = Self.dubbingLocales
        world.dictations = [.fails]
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake))

        #expect(outcome == .failed)
        #expect(
            fake.effects == [
                .release("en-US"), .reserve("th-TH"), .dictate("th-TH", file: "a.m4a"), .release("th-TH"),
                .reserve("en-US"),
            ])
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    @Test(arguments: [Dictation.hangsIgnoringCancellation, .hangsHonouringCancellation])
    func cancellingWhileDictatingRestoresBeforeTheCallReturns(dictation: Dictation) async {
        var world = World()
        world.reserved = Self.dubbingLocales
        world.dictations = [dictation]
        let fake = FakeSpeech(world)
        let transcriber = makeTranscriber(fake)

        let call = Task { await transcribe(transcriber) }
        await fake.waitForDictation()
        call.cancel()
        let outcome = await call.value

        // Read at the moment the call returned: the restore is not left for later.
        let reservedWhenReturned = fake.reserved
        let effectsWhenReturned = fake.effects
        fake.letGo()
        #expect(outcome == .failed)
        #expect(reservedWhenReturned == Set(Self.dubbingLocales))
        #expect(
            effectsWhenReturned == [
                .release("en-US"), .reserve("th-TH"), .dictate("th-TH", file: "a.m4a"), .release("th-TH"),
                .reserve("en-US"),
            ])
    }

    @Test(arguments: [Dictation.hangsIgnoringCancellation, .hangsHonouringCancellation])
    func aDictationThatNeverAnswersFailsAtTheDeadlineAndRestores(dictation: Dictation) async {
        var world = World()
        world.reserved = Self.dubbingLocales
        world.dictations = [dictation]
        let fake = FakeSpeech(world)
        let transcriber = makeTranscriber(fake, deadline: .milliseconds(50))

        // No wall clock (one failed under load): the deadline is proven by the outcome, `.failed` while the parked engine
        // never answers and the sleeping one would answer "too late" after 30 s; the restore is checked below.
        let outcome = await transcribe(transcriber)

        #expect(outcome == .failed)
        #expect(fake.reserved == Set(Self.dubbingLocales))
        #expect(
            fake.effects == [
                .release("en-US"), .reserve("th-TH"), .dictate("th-TH", file: "a.m4a"), .release("th-TH"),
                .reserve("en-US"),
            ])

        // The gate is free again: the next call runs. The abandoned dictation's late answer is dropped.
        let next = await transcribe(transcriber, "b")
        fake.letGo()
        #expect(next == .text("hello"))
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    // MARK: - One span at a time

    @Test func overlappingCallsNeverOverlapTheirSpans() async {
        var world = World()
        world.dictations = [.waitsForLetGo("первый")]
        let fake = FakeSpeech(world)
        let transcriber = makeTranscriber(fake)

        let first = Task { await transcribe(transcriber, "a", language: "ru") }
        await fake.waitForDictation()
        let second = Task { await transcribe(transcriber, "b", language: "th") }
        // The second call has asked its questions and is waiting at the gate.
        await waitUntil { transcriber.gate.waitingCount == 1 }
        #expect(transcriber.gate.waitingCount == 1)
        #expect(fake.effects == [.reserve("ru-RU"), .dictate("ru-RU", file: "a.m4a")])

        fake.letGo()
        let firstOutcome = await first.value
        let secondOutcome = await second.value

        #expect(firstOutcome == .text("первый"))
        #expect(secondOutcome == .text("hello"))
        #expect(
            fake.effects == [
                .reserve("ru-RU"), .dictate("ru-RU", file: "a.m4a"), .release("ru-RU"),
                .reserve("th-TH"), .dictate("th-TH", file: "b.m4a"), .release("th-TH"),
            ])
        #expect(fake.reserved.isEmpty)
    }

    @Test func waitingCallsRunInTheOrderTheyCame() async {
        var world = World()
        world.dictations = [.waitsForLetGo("first")]
        let fake = FakeSpeech(world)
        let transcriber = makeTranscriber(fake)

        let first = Task { await transcribe(transcriber, "a", language: "th") }
        await fake.waitForDictation()
        let second = Task { await transcribe(transcriber, "b", language: "ru") }
        // Each call is in the gate's queue before the next one starts: the order is the queue's, not a sleep's.
        await waitUntil { transcriber.gate.waitingCount == 1 }
        #expect(transcriber.gate.waitingCount == 1)
        let third = Task { await transcribe(transcriber, "c", language: "ru") }
        await waitUntil { transcriber.gate.waitingCount == 2 }
        #expect(transcriber.gate.waitingCount == 2)

        fake.letGo()
        _ = await (first.value, second.value, third.value)

        let files = fake.calls.compactMap { call -> String? in
            if case .dictate(_, let file) = call { return file }
            return nil
        }
        #expect(files == ["a.m4a", "b.m4a", "c.m4a"])
        #expect(fake.reserved.isEmpty)
    }

    @Test func aCallCancelledWhileWaitingFailsChangesNothingAndLeavesTheGateWorking() async {
        var world = World()
        world.reserved = Self.dubbingLocales
        world.dictations = [.waitsForLetGo("first")]
        let fake = FakeSpeech(world)
        let transcriber = makeTranscriber(fake)

        let first = Task { await transcribe(transcriber, "a", language: "th") }
        await fake.waitForDictation()
        let cancelled = Task { await transcribe(transcriber, "b", language: "ru") }
        await waitUntil { transcriber.gate.waitingCount == 1 }
        let third = Task { await transcribe(transcriber, "c", language: "ru") }
        await waitUntil { transcriber.gate.waitingCount == 2 }
        #expect(transcriber.gate.waitingCount == 2, "both wait in the queue: the cancel takes one out of it")

        cancelled.cancel()
        // It answers while the first span still holds the gate: it never held it.
        let cancelledOutcome = await cancelled.value
        let effectsWhenCancelled = fake.effects
        fake.letGo()
        let firstOutcome = await first.value
        let thirdOutcome = await third.value

        #expect(cancelledOutcome == .failed)
        #expect(effectsWhenCancelled == [.release("en-US"), .reserve("th-TH"), .dictate("th-TH", file: "a.m4a")])
        #expect(firstOutcome == .text("first"))
        #expect(thirdOutcome == .text("hello"))
        #expect(!fake.calls.contains(.dictate("ru-RU", file: "b.m4a")))
        #expect(
            fake.effects == [
                .release("en-US"), .reserve("th-TH"), .dictate("th-TH", file: "a.m4a"), .release("th-TH"),
                .reserve("en-US"),
                // The restored en-US is now last in the system's list, so the next span lends es-ES.
                .release("es-ES"), .reserve("ru-RU"), .dictate("ru-RU", file: "c.m4a"), .release("ru-RU"),
                .reserve("es-ES"),
            ])
        #expect(fake.reserved == Set(Self.dubbingLocales))
    }

    @Test func aCallCancelledBeforeItStartsFailsAndTouchesNoReservation() async {
        let fake = FakeSpeech()
        let transcriber = makeTranscriber(fake)

        let call = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await transcribe(transcriber)
        }
        let outcome = await call.value

        #expect(outcome == .failed)
        #expect(fake.effects.isEmpty)
        #expect(fake.reserved.isEmpty)
        // And the gate is free.
        #expect(await transcribe(transcriber) == .text("hello"))
    }

    // MARK: - The text

    @Test func thaiTextComesBackWithWordSpaces() async {
        var world = World()
        world.defaultText = "เริ่มงานตอนเที่ยง"
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake))

        guard case .text(let text) = outcome else {
            Issue.record("expected text, got \(outcome)")
            return
        }
        #expect(text.contains(" "))
        #expect(text.replacingOccurrences(of: " ", with: "") == "เริ่มงานตอนเที่ยง")
    }

    @Test func textOverTheLimitFailsAndIsNeverCut() async {
        var world = World()
        world.defaultText = String(repeating: "а", count: ChatRules.maxVoiceTranscriptCharacters + 1)
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake), language: "ru")

        #expect(outcome == .failed)
        #expect(fake.reserved.isEmpty)
    }

    @Test func onlyWhitespaceIsNothingHeard() async {
        var world = World()
        world.defaultText = "   "
        let fake = FakeSpeech(world)

        let outcome = await transcribe(makeTranscriber(fake), language: "ru")

        #expect(outcome == .nothingHeard)
    }

    // MARK: - The real defaults

    @Test func theRealTranscriberIsBuiltWithoutTouchingTheSpeechFramework() {
        let transcriber: any VoiceTranscribing = ChatVoiceTranscriber()
        _ = transcriber
    }
}
