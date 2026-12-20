//
//  ChatTranslationModelTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatTranslationModelTests {
    /// Every time a test names is a number of seconds after this one.
    private static let start = Date(timeIntervalSince1970: 1_700_000_000)

    // The recognizer is sure of these (Thai, Ukrainian and Spanish at 99% or more) and unsure of "ok".
    private static let thaiGreeting = "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง"
    private static let thaiGlad = "ดีใจที่ได้คุยกัน"
    private static let thaiThanks = "ขอบคุณมากครับ เจอกันพรุ่งนี้"
    private static let ukrainian = "Привіт! Дякую за підписку."
    private static let spanish = "Hola, ¿cómo estás hoy, amigo mío?"
    private static let english = "Hello, how are you doing today my friend?"

    private let english = ListeningLanguage.english
    private let thai = ListeningLanguage.thai

    private func makeSUT(detectsThroughEngine: Bool = false) -> (ChatTranslationModel, FakeChatTranslationEngine) {
        let engine = FakeChatTranslationEngine()
        return (ChatTranslationModel(engine: engine, detectsThroughEngine: detectsThroughEngine), engine)
    }

    private func message(_ body: String, at second: Int = 0, fromViewer: Bool = false) -> ChatMessage {
        ChatMessage(body: body, createdAt: Self.start.addingTimeInterval(TimeInterval(second)), fromViewer: fromViewer)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        await UploaderKit.waitUntil(condition)
    }

    // MARK: - As written

    @Test func ownMessagesAndMessagesInTheReadingLanguageStayAsWritten() async {
        let (model, engine) = makeSUT()
        let own = message(Self.thaiGreeting, at: 1, fromViewer: true)
        let inEnglish = message(Self.english, at: 2)

        await model.prepare([own, inEnglish], from: "@friend", reading: english, allowsHosting: true)

        #expect(model.result(for: own, from: "@friend", reading: english) == .asWritten)
        #expect(model.result(for: inEnglish, from: "@friend", reading: english) == .asWritten)
        #expect(engine.calls.isEmpty)
        #expect(engine.statusRequests.isEmpty)
        #expect(model.hostedRequest == nil)
    }

    @Test func emojiAndNumbersNeedNoTranslationAndNoCaption() async {
        let (model, engine) = makeSUT()
        let laugh = message("555", at: 1)
        let emoji = message("😀👍", at: 2)

        await model.prepare([laugh, emoji], from: "@friend", reading: english, allowsHosting: true)

        #expect(model.result(for: laugh, from: "@friend", reading: english) == .asWritten)
        #expect(model.result(for: emoji, from: "@friend", reading: english) == .asWritten)
        #expect(engine.calls.isEmpty)
        #expect(model.hostedRequest == nil)
    }

    // MARK: - A known source

    @Test func anInstalledPairIsTranslatedInOneEngineCallPerSource() async {
        let (model, engine) = makeSUT()
        let first = message(Self.thaiGreeting, at: 1)
        let second = message(Self.thaiGlad, at: 2)
        let third = message(Self.thaiThanks, at: 3)

        await model.prepare([first, second, third], from: "@friend", reading: english, allowsHosting: true)

        #expect(engine.calls.count == 1)
        #expect(engine.calls.first?.sourceCode == "th")
        #expect(engine.calls.first?.targetCode == "en")
        #expect(engine.calls.first?.items.map(\.id) == [first.id, second.id, third.id])
        for item in [first, second, third] {
            #expect(
                model.result(for: item, from: "@friend", reading: english)
                    == .translated(text: "en:\(item.body)", fromCode: "th"))
        }

        let inUkrainian = message(Self.ukrainian, at: 4)
        let inSpanish = message(Self.spanish, at: 5)
        await model.prepare([inUkrainian, inSpanish], from: "@friend", reading: english, allowsHosting: true)

        #expect(engine.calls.count == 3)
        #expect(Set(engine.calls.dropFirst().compactMap(\.sourceCode)) == ["uk", "es"])
        #expect(
            model.result(for: inUkrainian, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.ukrainian)", fromCode: "uk"))
        #expect(
            model.result(for: inSpanish, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.spanish)", fromCode: "es"))
    }

    @Test func aDownloadablePairKeepsTheOriginalAndSaysModelsAreNotInstalled() async {
        let (model, engine) = makeSUT()
        engine.setStatus(.downloadable, from: "th", to: "en")
        let greeting = message(Self.thaiGreeting, at: 1)

        await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: true)

        #expect(
            model.result(for: greeting, from: "@friend", reading: english)
                == .notTranslated(.modelsNotInstalled(fromCode: "th")))
        #expect(engine.calls.isEmpty)
        #expect(model.hostedRequest == nil)
    }

    @Test func anUnsupportedPairKeepsTheOriginal() async {
        let (model, engine) = makeSUT()
        engine.setStatus(.unsupported, from: "uk", to: "en")
        let hello = message(Self.ukrainian, at: 1)

        await model.prepare([hello], from: "@friend", reading: english, allowsHosting: true)

        #expect(model.result(for: hello, from: "@friend", reading: english) == .notTranslated(.unsupportedPair))
        #expect(engine.calls.isEmpty)
        #expect(model.hostedRequest == nil)
    }

    @Test func aFailedCallKeepsTheOriginalAndRetryTriesAgain() async {
        let (model, engine) = makeSUT()
        engine.error = .failed
        let greeting = message(Self.thaiGreeting, at: 1)

        await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: true)
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .notTranslated(.failed))

        // A second prepare keeps the failure: only a retry tries again.
        await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: true)
        #expect(engine.calls.count == 1)

        engine.error = nil
        let gate = SignOutGate()
        engine.beforeTranslateReturns = { _ in await gate.wait() }
        let retry = Task { await model.retry(greeting, from: "@friend", reading: english) }
        await waitUntil { engine.calls.count == 2 }
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .translating)
        await gate.open()
        await retry.value

        #expect(
            model.result(for: greeting, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.thaiGreeting)", fromCode: "th"))
    }

    // MARK: - An unknown source

    @Test func aMessageWithAnUnknownSourceBecomesAHostedRequest() async throws {
        let (model, engine) = makeSUT()
        let ok = message("ok", at: 1)

        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)

        let request = try #require(model.hostedRequest)
        #expect(request.sourceCode == nil)
        #expect(request.targetCode == "en")
        #expect(request.items == [ChatTranslationItem(id: ok.id, text: "ok")])
        #expect(request.downloadOnly == false)
        #expect(engine.calls.isEmpty)
        #expect(model.result(for: ok, from: "@bob", reading: english) == .translating)

        await model.completeHosted(
            request, outcomes: [ChatTranslationOutcome(id: ok.id, text: "okay", sourceCode: "nl")])

        #expect(model.result(for: ok, from: "@bob", reading: english) == .translated(text: "okay", fromCode: "nl"))
        #expect(model.hostedRequest == nil)

        let lol = message("ok!", at: 2)
        await model.prepare([lol], from: "@bob", reading: english, allowsHosting: true)
        let failing = try #require(model.hostedRequest)
        model.failHosted(failing)

        #expect(model.result(for: lol, from: "@bob", reading: english) == .notTranslated(.failed))
        #expect(model.hostedRequest == nil)
    }

    @Test func allowsHostingFalseLeavesAnUnknownSourceAsWritten() async {
        let (model, engine) = makeSUT()
        let ok = message("ok", at: 1)

        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: false)

        #expect(model.result(for: ok, from: "@bob", reading: english) == .asWritten)
        #expect(model.hostedRequest == nil)
        #expect(engine.calls.isEmpty)
    }

    @Test func detectsThroughEngineSendsANilSourceToTheEngine() async {
        let (model, engine) = makeSUT(detectsThroughEngine: true)
        engine.detectedCode = "nl"
        let ok = message("ok", at: 1)

        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)

        #expect(
            engine.calls == [
                .init(items: [ChatTranslationItem(id: ok.id, text: "ok")], sourceCode: nil, targetCode: "en")
            ])
        #expect(model.result(for: ok, from: "@bob", reading: english) == .translated(text: "en:ok", fromCode: "nl"))
        #expect(model.hostedRequest == nil)
    }

    @Test func anEngineThatNeedsAHostedSessionTurnsItsMessagesIntoHostedRequests() async throws {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let messages = [
            message(Self.thaiGreeting, at: 1), message(Self.thaiGlad, at: 2), message(Self.thaiThanks, at: 3),
        ]

        await model.prepare(messages, from: "@friend", reading: english, allowsHosting: true)

        for (index, item) in messages.enumerated() {
            let request = try #require(model.hostedRequest)
            #expect(request.sourceCode == "th")
            #expect(request.targetCode == "en")
            #expect(request.items == [ChatTranslationItem(id: item.id, text: item.body)])
            #expect(request.downloadOnly == false)
            for waiting in messages[index...] {
                #expect(model.result(for: waiting, from: "@friend", reading: english) == .translating)
            }
            await model.completeHosted(
                request, outcomes: [ChatTranslationOutcome(id: item.id, text: "done \(index)", sourceCode: nil)])
            #expect(
                model.result(for: item, from: "@friend", reading: english)
                    == .translated(text: "done \(index)", fromCode: "th"))
        }
        #expect(model.hostedRequest == nil)
    }

    // MARK: - An unsure message whose models are not installed

    // A host that translates such a message makes iOS open its download sheet unasked, and the model's queue runs one
    // request at a time: every request behind it waits until a person answers the sheet. Measured on an iPhone 16 with
    // iOS 26.5.2 and no language models: two such messages queued ahead made a tap on Download do nothing for good.
    // The same phone cannot place a short text such as "ok thx" at all (the framework throws
    // `unableToIdentifyLanguage`, which the engine answers as `.unsupported`), and a host for it never returned: iOS
    // had put its sheet up and waited for a person, with the Download tap queued behind it.

    @Test func anUnsureMessageWhoseModelsAreMissingShowsTheDownloadNoteAndStartsNoHostedRequest() async {
        let (model, engine) = makeSUT()
        engine.textStatus = .downloadable
        let ok = message("ok", at: 1)

        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)

        #expect(
            model.result(for: ok, from: "@bob", reading: english)
                == .notTranslated(.modelsNotInstalled(fromCode: nil)))
        #expect(model.hostedRequest == nil)
        #expect(engine.textStatusRequests == [.init(text: "ok", targetCode: "en")])
        #expect(engine.calls.isEmpty)

        // The note is kept, so preparing again does not ask the engine again.
        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)
        #expect(engine.textStatusRequests.count == 1)
    }

    @Test func aDownloadTappedBesideUnsureMessagesWhoseModelsAreMissingStartsAtOnce() async throws {
        let (model, engine) = makeSUT()
        engine.textStatus = .downloadable
        engine.setStatus(.downloadable, from: "uk", to: "en")
        // The two short messages come before the Ukrainian one, so no hint names their language.
        let ok = message("ok", at: 1)
        let okAgain = message("ok!", at: 2)
        let hello = message(Self.ukrainian, at: 3)
        await model.prepare([ok, okAgain, hello], from: "@friend", reading: english, allowsHosting: true)
        #expect(model.hostedRequest == nil)

        model.requestDownload(fromCode: "uk", reading: english)

        let request = try #require(model.hostedRequest)
        #expect(request.downloadOnly)
        #expect(request.sourceCode == "uk")
        #expect(request.targetCode == "en")
    }

    @Test func theDownloadOfAnUnsureMessageAsksAHostToTranslateItOnce() async throws {
        let (model, engine) = makeSUT()
        engine.textStatus = .downloadable
        let ok = message("ok", at: 1)
        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)

        // A second tap in the same moment must not queue it twice.
        model.requestHostedTranslation(of: ok, reading: english)
        model.requestHostedTranslation(of: ok, reading: english)

        let request = try #require(model.hostedRequest)
        #expect(request.sourceCode == nil)
        #expect(request.targetCode == "en")
        #expect(request.items == [ChatTranslationItem(id: ok.id, text: "ok")])
        #expect(!request.downloadOnly)
        #expect(model.result(for: ok, from: "@bob", reading: english) == .translating)

        await model.completeHosted(
            request, outcomes: [ChatTranslationOutcome(id: ok.id, text: "okay", sourceCode: "nl")])

        #expect(model.result(for: ok, from: "@bob", reading: english) == .translated(text: "okay", fromCode: "nl"))
        #expect(model.hostedRequest == nil)
    }

    @Test func aDownloadThatFailedOffersTheDownloadAgainAfterTryAgain() async throws {
        let (model, engine) = makeSUT()
        engine.textStatus = .downloadable
        let ok = message("ok", at: 1)
        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)
        model.requestHostedTranslation(of: ok, reading: english)
        let request = try #require(model.hostedRequest)

        model.failHosted(request)

        #expect(model.result(for: ok, from: "@bob", reading: english) == .notTranslated(.failed))
        #expect(model.hostedRequest == nil)

        await model.retry(ok, from: "@bob", reading: english)

        #expect(
            model.result(for: ok, from: "@bob", reading: english)
                == .notTranslated(.modelsNotInstalled(fromCode: nil)))
        #expect(model.hostedRequest == nil)
        #expect(engine.textStatusRequests.count == 2)
    }

    @Test func anUnsureMessageTheEngineCannotPlaceStaysAsWrittenAndStartsNoHostedRequest() async {
        let (model, engine) = makeSUT()
        engine.textStatus = .unsupported
        let ok = message("ok", at: 1)

        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)

        #expect(engine.textStatusRequests == [.init(text: "ok", targetCode: "en")])
        #expect(model.hostedRequest == nil)
        #expect(model.result(for: ok, from: "@bob", reading: english) == .asWritten)

        // It is decided once: preparing again does not ask the engine again, and no request appears later.
        await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true)
        #expect(engine.textStatusRequests.count == 1)
        #expect(model.hostedRequest == nil)
    }

    @Test func aDownloadTappedBesideShortMessagesTheEngineCannotPlaceStartsAtOnce() async throws {
        let (model, engine) = makeSUT()
        // As measured: the framework cannot name the language of the short messages, and the Ukrainian pair is missing.
        engine.textStatus = .unsupported
        engine.setStatus(.downloadable, from: "uk", to: "en")
        let ok = message("ok", at: 1)
        let okAgain = message("ok!", at: 2)
        let hello = message(Self.ukrainian, at: 3)

        await model.prepare([ok, okAgain, hello], from: "@friend", reading: english, allowsHosting: true)

        // Nothing is waiting for a person, so the tap on Download is the first request the host runs.
        #expect(model.hostedRequest == nil)
        #expect(model.result(for: ok, from: "@friend", reading: english) == .asWritten)
        #expect(model.result(for: okAgain, from: "@friend", reading: english) == .asWritten)
        #expect(
            model.result(for: hello, from: "@friend", reading: english)
                == .notTranslated(.modelsNotInstalled(fromCode: "uk")))

        model.requestDownload(fromCode: "uk", reading: english)

        let request = try #require(model.hostedRequest)
        #expect(request.downloadOnly)
        #expect(request.sourceCode == "uk")
        #expect(request.targetCode == "en")
    }

    @Test func anUnsureMessageTheEngineCannotPlaceDoesNotHoldBackOneItCanTranslate() async throws {
        let (model, engine) = makeSUT()
        // Both are too short for the recognizer; the framework can name the language of only the second.
        engine.textStatuses = ["ok": .unsupported, "ok!": .installed]
        let ok = message("ok", at: 1)
        let okAgain = message("ok!", at: 2)

        await model.prepare([ok, okAgain], from: "@bob", reading: english, allowsHosting: true)

        #expect(engine.textStatusRequests.count == 2)
        #expect(model.result(for: ok, from: "@bob", reading: english) == .asWritten)
        #expect(model.result(for: okAgain, from: "@bob", reading: english) == .translating)
        let request = try #require(model.hostedRequest)
        #expect(request.items == [ChatTranslationItem(id: okAgain.id, text: "ok!")])
        #expect(request.sourceCode == nil)
        #expect(!request.downloadOnly)
    }

    @Test func aResetWhileTheEngineWorksOutAnUnsureMessageChangesNothing() async {
        let (model, engine) = makeSUT()
        let ok = message("ok", at: 1)
        let gate = SignOutGate()
        engine.beforeTextStatusReturns = { _ in await gate.wait() }

        let held = Task { await model.prepare([ok], from: "@bob", reading: english, allowsHosting: true) }
        await waitUntil { engine.textStatusRequests.count == 1 }
        #expect(engine.textStatusRequests.count == 1)
        model.reset()
        await gate.open()
        await held.value

        // The answer was out when the reset ran: it queues nothing in the model that was reset.
        #expect(model.hostedRequest == nil)
        #expect(model.result(for: ok, from: "@bob", reading: english) == .asWritten)
    }

    @Test func aResetWhileAnUnsureMessageIsWorkedOutAlsoStopsTheMessagesWithAKnownSource() async {
        let (model, engine) = makeSUT()
        let ok = message("ok", at: 1)
        let hello = message(Self.ukrainian, at: 2)
        let gate = SignOutGate()
        engine.beforeTextStatusReturns = { _ in await gate.wait() }

        let held = Task { await model.prepare([ok, hello], from: "@bob", reading: english, allowsHosting: true) }
        await waitUntil { engine.textStatusRequests.count == 1 }
        #expect(engine.textStatusRequests.count == 1)
        model.reset()
        await gate.open()
        await held.value

        // The call that was reset asks the engine about nothing more: the Ukrainian message is left alone too.
        #expect(engine.statusRequests.isEmpty)
        #expect(engine.calls.isEmpty)
        #expect(model.result(for: hello, from: "@bob", reading: english) == .asWritten)
    }

    // MARK: - The conversation's language hint

    @Test func aShortMessageUsesTheLanguageOfThePersonsLastConfidentMessage() async throws {
        let (model, engine) = makeSUT()
        let greeting = message(Self.thaiGreeting, at: 1)
        let ok = message("ok", at: 2)

        // Handed newest first: the hint still follows the order they were written in.
        await model.prepare([ok, greeting], from: "@Friend", reading: english, allowsHosting: true)

        #expect(engine.calls.count == 1)
        #expect(engine.calls.first?.sourceCode == "th")
        #expect(engine.calls.first?.items.map(\.id) == [greeting.id, ok.id])
        #expect(model.result(for: ok, from: "@friend", reading: english) == .translated(text: "en:ok", fromCode: "th"))
        #expect(model.hostedRequest == nil)

        let bobsOK = message("ok", at: 3)
        await model.prepare([bobsOK], from: "@bob", reading: english, allowsHosting: true)
        #expect(engine.calls.count == 1)
        let request = try #require(model.hostedRequest)
        #expect(request.items.map(\.id) == [bobsOK.id])
        #expect(request.sourceCode == nil)

        let hola = message(Self.spanish, at: 4)
        let laterOK = message("ok", at: 5)
        await model.prepare([hola, laterOK], from: "friend", reading: english, allowsHosting: true)
        #expect(engine.calls.count == 2)
        #expect(engine.calls.last?.sourceCode == "es")
        #expect(
            model.result(for: laterOK, from: "@friend", reading: english) == .translated(text: "en:ok", fromCode: "es"))
    }

    @Test func aConfidentMessageInTheReadingLanguageReplacesAnOlderForeignHint() async throws {
        let (model, engine) = makeSUT()
        let greeting = message(Self.thaiGreeting, at: 1)
        let inEnglish = message(Self.english, at: 2)
        let ok = message("ok", at: 3)

        // The sender wrote Thai, then switched to the reader's English: "ok" is not Thai.
        await model.prepare([greeting, inEnglish, ok], from: "@friend", reading: english, allowsHosting: true)

        #expect(engine.calls.count == 1)
        #expect(engine.calls.first?.items.map(\.id) == [greeting.id])
        #expect(model.result(for: inEnglish, from: "@friend", reading: english) == .asWritten)
        let request = try #require(model.hostedRequest)
        #expect(request.items.map(\.id) == [ok.id])
        #expect(request.sourceCode == nil)
    }

    @Test func textWithNoWordsOrAnUnsureGuessKeepsTheForeignHint() async {
        let (model, engine) = makeSUT()
        let greeting = message(Self.thaiGreeting, at: 1)
        let laugh = message("555", at: 2)
        let emoji = message("😀👍", at: 3)
        let nice = message("nice", at: 4)
        let ok = message("ok", at: 5)

        // Neither digits, emoji nor an unsure English guess say the sender switched language.
        await model.prepare([greeting, laugh, emoji, nice, ok], from: "@friend", reading: english, allowsHosting: true)

        #expect(model.result(for: ok, from: "@friend", reading: english) == .translated(text: "en:ok", fromCode: "th"))
        #expect(engine.calls.allSatisfy { $0.sourceCode == "th" })
        #expect(model.hostedRequest == nil)
    }

    // MARK: - Kept results

    @Test func theResultIsKeptPerMessageAndReadingLanguage() async {
        let (model, engine) = makeSUT()
        let hola = message(Self.spanish, at: 1)

        await model.prepare([hola], from: "@friend", reading: english, allowsHosting: true)
        await model.prepare([hola], from: "@friend", reading: english, allowsHosting: true)
        #expect(engine.calls.count == 1)

        await model.prepare([hola], from: "@friend", reading: thai, allowsHosting: true)
        #expect(engine.calls.count == 2)
        #expect(engine.calls.last?.targetCode == "th")
        #expect(
            model.result(for: hola, from: "@friend", reading: thai)
                == .translated(text: "th:\(Self.spanish)", fromCode: "es"))

        await model.prepare([hola], from: "@friend", reading: english, allowsHosting: true)
        #expect(engine.calls.count == 2)
        #expect(
            model.result(for: hola, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.spanish)", fromCode: "es"))
        #expect(model.result(for: hola, from: "@friend", reading: nil) == .asWritten)
    }

    @Test func afterTheDownloadTheWaitingMessagesAreTranslated() async throws {
        let (model, engine) = makeSUT()
        engine.setStatus(.downloadable, from: "th", to: "en")
        let greeting = message(Self.thaiGreeting, at: 1)
        let glad = message(Self.thaiGlad, at: 2)
        await model.prepare([greeting, glad], from: "@friend", reading: english, allowsHosting: true)

        model.requestDownload(fromCode: "th", reading: english)

        let request = try #require(model.hostedRequest)
        #expect(request.downloadOnly)
        #expect(request.sourceCode == "th")
        #expect(request.targetCode == "en")
        #expect(request.items.isEmpty)
        #expect(
            model.result(for: greeting, from: "@friend", reading: english)
                == .notTranslated(.modelsNotInstalled(fromCode: "th")))

        engine.setStatus(.installed, from: "th", to: "en")
        await model.completeHosted(request, outcomes: [])

        #expect(model.hostedRequest == nil)
        #expect(engine.calls.count == 1)
        #expect(
            model.result(for: greeting, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.thaiGreeting)", fromCode: "th"))
        #expect(
            model.result(for: glad, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.thaiGlad)", fromCode: "th"))
    }

    // MARK: - A prepare that may not host (an inbox row)

    @Test func anInboxPrepareStillInFlightCannotSwallowTheConversationsMessage() async throws {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let greeting = message(Self.thaiGreeting, at: 1)
        let gate = SignOutGate()
        engine.beforeStatusReturns = { call in
            if call == 1 { await gate.wait() }
        }

        let inbox = Task { await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: false) }
        await waitUntil { engine.statusRequests.count == 1 }
        await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: true)
        let request = try #require(model.hostedRequest)
        #expect(request.items.map(\.id) == [greeting.id])
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .translating)

        await gate.open()
        await inbox.value

        // The released inbox call did reach the engine, so what follows is not a vacuous pass.
        #expect(engine.calls.count == 2)
        #expect(model.hostedRequest?.id == request.id)
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .translating)
        await model.completeHosted(
            request, outcomes: [ChatTranslationOutcome(id: greeting.id, text: "Hello", sourceCode: nil)])
        #expect(model.hostedRequest == nil)
        #expect(
            model.result(for: greeting, from: "@friend", reading: english)
                == .translated(text: "Hello", fromCode: "th"))
    }

    @Test func anInboxPrepareAfterTheConversationsPrepareLeavesItsHostedRequest() async throws {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let greeting = message(Self.thaiGreeting, at: 1)
        let gate = SignOutGate()
        engine.beforeStatusReturns = { call in
            if call == 1 { await gate.wait() }
        }

        let conversation = Task {
            await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: true)
        }
        await waitUntil { engine.statusRequests.count == 1 }
        await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: false)
        await gate.open()
        await conversation.value

        let request = try #require(model.hostedRequest)
        #expect(request.items.map(\.id) == [greeting.id])
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .translating)
        await model.completeHosted(
            request, outcomes: [ChatTranslationOutcome(id: greeting.id, text: "Hello", sourceCode: nil)])
        #expect(model.hostedRequest == nil)
    }

    @Test func aPrepareThatMayNotHostShowsNothingWhileItRuns() async {
        let (model, engine) = makeSUT()
        engine.error = .needsHostedSession
        let greeting = message(Self.thaiGreeting, at: 1)
        let gate = SignOutGate()
        engine.beforeStatusReturns = { _ in await gate.wait() }

        let inbox = Task { await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: false) }
        await waitUntil { engine.statusRequests.count == 1 }
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .asWritten)

        await gate.open()
        await inbox.value

        #expect(engine.calls.count == 1)
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .asWritten)
        #expect(model.hostedRequest == nil)
    }

    // MARK: - A message with no text

    private func voiceMessage(_ body: String, language: String? = nil, at second: Int = 0) -> ChatMessage {
        ChatMessage(
            body: body, language: language, createdAt: Self.start.addingTimeInterval(TimeInterval(second)),
            voice: ChatVoice(durationMs: 5_000))
    }

    @Test func aMessageWithABlankBodyIsNeverQueuedNorSentToTheEngineAndStaysAsWritten() async {
        for detectsThroughEngine in [false, true] {
            for allowsHosting in [true, false] {
                let (model, engine) = makeSUT(detectsThroughEngine: detectsThroughEngine)
                let audioOnly = voiceMessage("", at: 1)
                let spaces = voiceMessage("  \n ", at: 2)
                let invisible = voiceMessage("\u{200B}\u{2800}", at: 3)
                // An audio-only message declares no language today; one that did must still not reach the engine.
                let declaredRussian = voiceMessage("", language: "ru", at: 4)
                let blankText = message(" ", at: 5)
                let blank = [audioOnly, spaces, invisible, declaredRussian, blankText]

                await model.prepare(blank, from: "@friend", reading: english, allowsHosting: allowsHosting)

                for item in blank {
                    #expect(model.result(for: item, from: "@friend", reading: english) == .asWritten)
                }
                #expect(engine.calls.isEmpty)
                #expect(engine.statusRequests.isEmpty)
                #expect(model.hostedRequest == nil)
            }
        }
    }

    @Test func aMessageWithNoTextSaysNothingAboutTheConversationsLanguage() async throws {
        let (model, engine) = makeSUT()
        // Were the blank message's declared Thai kept as the hint, the short "ok" after it would be sent as Thai.
        let silent = voiceMessage("", language: "th", at: 1)
        let ok = message("ok", at: 2)

        await model.prepare([silent, ok], from: "@friend", reading: english, allowsHosting: true)

        let request = try #require(model.hostedRequest)
        #expect(request.sourceCode == nil)
        #expect(request.items.map(\.id) == [ok.id])
        #expect(engine.calls.isEmpty)
        #expect(model.result(for: silent, from: "@friend", reading: english) == .asWritten)
        #expect(model.result(for: ok, from: "@friend", reading: english) == .translating)
    }

    @Test func aMessageWithNoTextDoesNotHoldBackTheMessagesAroundIt() async {
        let (model, engine) = makeSUT()
        let first = message(Self.thaiGreeting, at: 1)
        let silent = voiceMessage("", at: 2)
        let third = message(Self.thaiGlad, at: 3)

        await model.prepare([third, silent, first], from: "@friend", reading: english, allowsHosting: true)

        #expect(engine.calls.count == 1)
        #expect(engine.calls.first?.items.map(\.id) == [first.id, third.id])
        #expect(model.result(for: silent, from: "@friend", reading: english) == .asWritten)
        #expect(
            model.result(for: first, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.thaiGreeting)", fromCode: "th"))
    }

    @Test func aVoiceMessageWithTextIsTranslatedAsTextIs() async {
        let (model, engine) = makeSUT()
        let spoken = voiceMessage(Self.thaiGreeting, language: "th", at: 1)

        await model.prepare([spoken], from: "@friend", reading: english, allowsHosting: true)

        #expect(engine.calls.count == 1)
        #expect(engine.calls.first?.sourceCode == "th")
        #expect(
            model.result(for: spoken, from: "@friend", reading: english)
                == .translated(text: "en:\(Self.thaiGreeting)", fromCode: "th"))
    }

    @Test func aVoiceMessageDeclaredInRussianIsTranslatedFromRussianEvenWhenItsTextIsTooShortToRecognize() async throws
    {
        let (model, engine) = makeSUT()
        let declared = voiceMessage("ok", language: "ru", at: 1)

        await model.prepare([declared], from: "@friend", reading: english, allowsHosting: true)

        #expect(engine.calls.count == 1)
        #expect(engine.calls.first?.sourceCode == "ru")
        #expect(engine.calls.first?.items == [ChatTranslationItem(id: declared.id, text: "ok")])
        #expect(model.hostedRequest == nil)
        #expect(
            model.result(for: declared, from: "@friend", reading: english)
                == .translated(text: "en:ok", fromCode: "ru"))

        // The same text with no declared language, from someone else, is left to a host to recognize.
        let undeclared = voiceMessage("ok", at: 2)
        await model.prepare([undeclared], from: "@bob", reading: english, allowsHosting: true)

        let request = try #require(model.hostedRequest)
        #expect(request.sourceCode == nil)
        #expect(request.items == [ChatTranslationItem(id: undeclared.id, text: "ok")])
        #expect(engine.calls.count == 1)
    }

    // MARK: - Reset

    @Test func resetDropsResultsHintsAndTheHostedRequest() async throws {
        let (model, engine) = makeSUT()
        let greeting = message(Self.thaiGreeting, at: 1)
        let bobsOK = message("ok", at: 2)
        await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: true)
        await model.prepare([bobsOK], from: "@bob", reading: english, allowsHosting: true)
        let stale = try #require(model.hostedRequest)

        model.reset()

        #expect(model.hostedRequest == nil)
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .asWritten)
        #expect(model.result(for: bobsOK, from: "@bob", reading: english) == .asWritten)

        // An answer for a request from before the reset changes nothing.
        await model.completeHosted(
            stale, outcomes: [ChatTranslationOutcome(id: bobsOK.id, text: "okay", sourceCode: "nl")])
        #expect(model.result(for: bobsOK, from: "@bob", reading: english) == .asWritten)

        // The hint went with it: a short message from @friend has no known source now.
        let friendsOK = message("ok", at: 3)
        await model.prepare([friendsOK], from: "@friend", reading: english, allowsHosting: true)
        #expect(engine.calls.count == 1)
        #expect(model.hostedRequest?.items.map(\.id) == [friendsOK.id])

        // An engine answer that was out when the reset ran changes nothing.
        model.reset()
        let gate = SignOutGate()
        engine.beforeTranslateReturns = { _ in await gate.wait() }
        let held = Task { await model.prepare([greeting], from: "@friend", reading: english, allowsHosting: true) }
        await waitUntil { engine.calls.count == 2 }
        model.reset()
        await gate.open()
        await held.value
        #expect(model.result(for: greeting, from: "@friend", reading: english) == .asWritten)
    }
}
