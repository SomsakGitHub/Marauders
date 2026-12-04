//
//  ChatOutboxTests.swift
//  MaraudersTests
//

import Foundation
import Testing

@testable import Marauders

@MainActor
struct ChatOutboxTests {
    private static let fixedDate = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeSUT(
        sendResults: [Result<ChatMessage, Error>] = [],
        now: @escaping () -> Date = Date.init
    ) -> (ChatOutbox, StubChatRepository, BackgroundHolds) {
        let repository = StubChatRepository(sendResults: sendResults)
        let holds = BackgroundHolds()
        let outbox = ChatOutbox(
            send: SendChatMessageUseCase(repository: repository),
            sendVoice: SendChatVoiceMessageUseCase(repository: repository),
            voiceFiles: .unused(),
            holdAwake: { holds.begin($0) },
            now: now
        )
        return (outbox, repository, holds)
    }

    /// Holds the send with call number `held` until the gate opens; every other send answers at once.
    private func hold(_ repository: StubChatRepository, call held: Int, on gate: SignOutGate) {
        repository.beforeSendReturns = { call in
            if call == held { await gate.wait() }
        }
    }

    private func waitUntil(_ condition: () -> Bool) async {
        await UploaderKit.waitUntil(condition)
    }

    private func isFailed(_ item: ChatOutbox.Item?) -> Bool {
        if case .failed = item?.state { return true }
        return false
    }

    // MARK: - Sending

    @Test(.timeLimit(.minutes(1)))
    func aSendIsDeliveredAndLeavesTheOutbox() async {
        let (outbox, repository, _) = makeSUT()
        let heard = Heard()
        outbox.setDeliveryHandler({ heard.messages.append($0) }, for: "@alice")

        outbox.send("Hello", to: "@alice")
        let clientID = outbox.items(for: "@alice").first?.clientID
        #expect(outbox.items(for: "@alice").map(\.state) == [.sending])

        await waitUntil { heard.messages.count == 1 }
        await UploaderKit.settle()

        #expect(outbox.items(for: "@alice").isEmpty)
        #expect(heard.messages.count == 1)
        #expect(heard.messages.first?.body == "Hello")
        #expect(heard.messages.first?.clientID == clientID)
        #expect(repository.sends.count == 1)
        #expect(repository.sends.first?.handle == "@alice")
        #expect(repository.sends.first?.body == "Hello")
        #expect(repository.sends.first?.clientID == clientID)
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailedSendStaysNotSentAndRetryReusesItsClientID() async throws {
        let (outbox, repository, _) = makeSUT(sendResults: [
            .failure(ChatError.serverError(503)), .success(ChatMessage(body: "Hi", fromViewer: true)),
        ])

        outbox.send("Hi", to: "@alice")
        await waitUntil { isFailed(outbox.items(for: "@alice").first) }

        let item = try #require(outbox.items(for: "@alice").first)
        #expect(outbox.items(for: "@alice").count == 1)
        #expect(
            item.state == .failed(reason: ChatError.serverError(503).localizedDescription, canRetry: true))

        outbox.retry(item.clientID)
        await waitUntil { outbox.items(for: "@alice").isEmpty }

        #expect(outbox.items(for: "@alice").isEmpty)
        #expect(repository.sends.map(\.clientID) == [item.clientID, item.clientID])
    }

    @Test(.timeLimit(.minutes(1)))
    func aSendOutlivesItsScreen() async {
        let (outbox, repository, _) = makeSUT()
        let gate = SignOutGate()
        hold(repository, call: 1, on: gate)
        let heard = Heard()
        outbox.setDeliveryHandler({ heard.messages.append($0) }, for: "@alice")

        outbox.send("Still going", to: "@alice")
        await waitUntil { repository.sends.count == 1 }
        // The screen goes away while the request is out.
        outbox.setDeliveryHandler(nil, for: "@alice")
        await gate.open()
        await waitUntil { outbox.items(for: "@alice").isEmpty }

        #expect(outbox.items(for: "@alice").isEmpty)
        #expect(heard.messages.isEmpty)
        #expect(repository.sends.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aPermanentFailureCannotBeRetried() async throws {
        let (outbox, repository, _) = makeSUT(sendResults: [.failure(ChatError.notFound)])

        outbox.send("Hello", to: "@alice")
        await waitUntil { isFailed(outbox.items(for: "@alice").first) }
        let item = try #require(outbox.items(for: "@alice").first)
        #expect(item.state == .failed(reason: ChatError.notFound.localizedDescription, canRetry: false))

        outbox.retry(item.clientID)
        await UploaderKit.settle()

        #expect(repository.sends.count == 1)
        #expect(outbox.items(for: "@alice") == [item])

        // Text no reader could see fails the same way, without a request.
        outbox.send("   ", to: "@bob")
        await waitUntil { isFailed(outbox.items(for: "@bob").first) }
        #expect(
            outbox.items(for: "@bob").first?.state
                == .failed(reason: ChatError.invalidBody.localizedDescription, canRetry: false))
        #expect(repository.sends.count == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func messagesOfOneConversationGoOutInTheOrderWritten() async {
        let (outbox, repository, _) = makeSUT(sendResults: [
            .failure(ChatError.serverError(500)), .success(ChatMessage(body: "two", fromViewer: true)),
        ])
        let gate = SignOutGate()
        hold(repository, call: 1, on: gate)

        outbox.send("one", to: "@alice")
        outbox.send("two", to: "@alice")
        await waitUntil { repository.sends.count == 1 }
        await UploaderKit.settle()

        #expect(repository.sends.map(\.body) == ["one"])
        #expect(outbox.items(for: "@alice").map(\.body) == ["one", "two"])

        await gate.open()
        await waitUntil { outbox.items(for: "@alice").count == 1 }

        #expect(repository.sends.map(\.body) == ["one", "two"])
        #expect(outbox.items(for: "@alice").map(\.body) == ["one"])
        #expect(isFailed(outbox.items(for: "@alice").first))
    }

    // MARK: - Drafts

    @Test func draftsAreKeptPerConversation() {
        let (outbox, _, _) = makeSUT()

        outbox.setDraft("half typed", for: "@alice")
        outbox.setDraft("for bob", for: "@bob")

        #expect(outbox.draft(for: "Alice") == "half typed")
        #expect(outbox.draft(for: "@alice") == "half typed")
        #expect(outbox.draft(for: "@bob") == "for bob")
        #expect(outbox.draft(for: "@carol") == "")

        outbox.send("half typed", to: "ALICE")

        #expect(outbox.draft(for: "@alice") == "")
        #expect(outbox.draft(for: "@bob") == "for bob")
        #expect(outbox.items(for: "@alice").map(\.body) == ["half typed"])
    }

    // MARK: - Held awake

    @Test(.timeLimit(.minutes(1)))
    func theAppIsHeldAwakeWhileARequestIsOut() async {
        let (outbox, repository, holds) = makeSUT(sendResults: [
            .success(ChatMessage(body: "one", fromViewer: true)), .failure(ChatError.serverError(500)),
        ])
        let gate = SignOutGate()
        hold(repository, call: 1, on: gate)

        outbox.send("one", to: "@alice")
        await waitUntil { repository.sends.count == 1 }

        #expect(holds.begun == ["chat-send"])
        #expect(holds.released == 0)

        await gate.open()
        await waitUntil { outbox.items(for: "@alice").isEmpty }
        #expect(holds.released == 1)

        outbox.send("two", to: "@alice")
        await waitUntil { isFailed(outbox.items(for: "@alice").first) }

        #expect(holds.begun == ["chat-send", "chat-send"])
        #expect(holds.released == 2)
    }

    // MARK: - Reset

    @Test(.timeLimit(.minutes(1)))
    func resetEmptiesItemsAndDraftsAndIgnoresALateAnswer() async {
        let (outbox, repository, holds) = makeSUT()
        let gate = SignOutGate()
        hold(repository, call: 1, on: gate)
        let heard = Heard()
        outbox.setDeliveryHandler({ heard.messages.append($0) }, for: "@alice")

        outbox.send("one", to: "@alice")
        outbox.setDraft("next", for: "@alice")
        await waitUntil { repository.sends.count == 1 }

        outbox.reset()

        #expect(outbox.items(for: "@alice").isEmpty)
        #expect(outbox.draft(for: "@alice") == "")
        #expect(outbox.unsentItems.isEmpty)

        await gate.open()
        await waitUntil { holds.released == 1 }
        await UploaderKit.settle()

        #expect(heard.messages.isEmpty)
        #expect(outbox.items(for: "@alice").isEmpty)
        #expect(holds.released == 1)
    }

    // MARK: - The inbox's unsent list

    @Test(.timeLimit(.minutes(1)))
    func unsentItemsListsOnlyFailedOnesNewestFirst() async {
        let failure: Result<ChatMessage, Error> = .failure(ChatError.serverError(500))
        let (outbox, repository, _) = makeSUT(sendResults: [
            failure, .success(ChatMessage(body: "b1", fromViewer: true)), failure, failure,
            .success(ChatMessage(body: "d1", fromViewer: true)),
        ])
        let gate = SignOutGate()
        hold(repository, call: 5, on: gate)

        outbox.send("a1", to: "@alice")
        await waitUntil { isFailed(outbox.items(for: "@alice").last) }
        outbox.send("b1", to: "@bob")
        await waitUntil { outbox.items(for: "@bob").isEmpty }
        outbox.send("c1", to: "@carol")
        await waitUntil { isFailed(outbox.items(for: "@carol").last) }
        outbox.send("a2", to: "@alice")
        await waitUntil { isFailed(outbox.items(for: "@alice").last) }
        outbox.send("d1", to: "@dave")
        await waitUntil { repository.sends.count == 5 }

        #expect(outbox.unsentItems.map(\.body) == ["a2", "c1", "a1"])

        // The last send finishes before the test does.
        await gate.open()
        await waitUntil { outbox.items(for: "@dave").isEmpty }
        #expect(outbox.items(for: "@dave").isEmpty)
    }

    // MARK: - Ruling R19

    @Test(.timeLimit(.minutes(1)))
    func discardRemovesRowsAtOnceAndALateAnswerChangesNothing() async {
        let (outbox, repository, holds) = makeSUT()
        let first = SignOutGate()
        let second = SignOutGate()
        repository.beforeSendReturns = { call in
            if call == 1 { await first.wait() }
            if call == 2 { await second.wait() }
        }
        let heard = Heard()
        outbox.setDeliveryHandler({ heard.messages.append($0) }, for: "@alice")
        outbox.setDeliveryHandler({ heard.messages.append($0) }, for: "@bob")

        // One row, by its client id.
        outbox.send("one", to: "@alice")
        await waitUntil { repository.sends.count == 1 }
        let clientID = outbox.items(for: "@alice").first?.clientID
        outbox.discard(clientID ?? UUID())

        #expect(outbox.items(for: "@alice").isEmpty)

        await first.open()
        await waitUntil { holds.released == 1 }
        await UploaderKit.settle()

        #expect(heard.messages.isEmpty)
        #expect(outbox.items(for: "@alice").isEmpty)

        // A whole conversation: the one in flight finishes alone, the one queued behind it never goes out.
        outbox.send("b1", to: "@bob")
        outbox.send("b2", to: "@bob")
        await waitUntil { repository.sends.count == 2 }
        outbox.discard(handle: "Bob")

        #expect(outbox.items(for: "@bob").isEmpty)

        await second.open()
        await waitUntil { holds.released == 2 }
        await UploaderKit.settle()

        #expect(heard.messages.isEmpty)
        #expect(outbox.items(for: "@bob").isEmpty)
        #expect(repository.sends.map(\.body) == ["one", "b1"])
        #expect(holds.begun.count == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func retryGoesToTheBackOfItsConversationsQueueAndKeepsItsPlace() async throws {
        let failure: Result<ChatMessage, Error> = .failure(ChatError.serverError(500))
        let success: Result<ChatMessage, Error> = .success(ChatMessage(body: "ok", fromViewer: true))
        let (outbox, repository, _) = makeSUT(sendResults: [failure, success, failure, success])
        let gate = SignOutGate()
        hold(repository, call: 2, on: gate)

        outbox.send("one", to: "@alice")
        await waitUntil { isFailed(outbox.items(for: "@alice").first) }
        let one = try #require(outbox.items(for: "@alice").first)

        outbox.send("two", to: "@alice")
        await waitUntil { repository.sends.count == 2 }
        outbox.retry(one.clientID)
        await UploaderKit.settle()

        // Behind "two", which is still out; its row stays where it was written.
        #expect(repository.sends.map(\.body) == ["one", "two"])
        #expect(outbox.items(for: "@alice").map(\.body) == ["one", "two"])
        #expect(outbox.items(for: "@alice").first?.state == .sending)

        await gate.open()
        await waitUntil { repository.sends.count == 3 && isFailed(outbox.items(for: "@alice").first) }
        #expect(repository.sends.map(\.body) == ["one", "two", "one"])

        // With nothing queued, a retry goes out at once.
        outbox.retry(one.clientID)
        await waitUntil { outbox.items(for: "@alice").isEmpty }
        let two = repository.sends[1].clientID
        #expect(repository.sends.map(\.clientID) == [one.clientID, two, one.clientID, one.clientID])
    }

    @Test(.timeLimit(.minutes(1)))
    func orderFollowsWhenItemsWereWrittenNotTheirTimestamps() async {
        // The clock goes backwards (a time change, say): each item is stamped earlier than the one before it, so the
        // timestamps run opposite to the written order. Sorted by timestamp ascending, `items(for:)` would come out
        // reversed and fail its assertion; descending would give exactly the written order and pass it, so only the
        // `unsentItems` assertion, which expects the reverse, catches a descending sort.
        let clock = BackwardClock(start: Self.fixedDate)
        let (outbox, repository, _) = makeSUT(
            sendResults: [.failure(ChatError.serverError(500))],
            now: { clock.next() }
        )
        let bodies = (1...12).map { "message \($0)" }

        for body in bodies {
            outbox.send(body, to: "@alice")
        }
        await waitUntil { repository.sends.count == bodies.count && outbox.unsentItems.count == bodies.count }

        let items = outbox.items(for: "@alice")
        #expect(items.map(\.body) == bodies)
        #expect(zip(items, items.dropFirst()).allSatisfy { $0.createdAt > $1.createdAt })
        #expect(outbox.unsentItems.map(\.body) == bodies.reversed())
    }

    @Test(.timeLimit(.minutes(1)))
    func aSenderFromBeforeAResetNeverTakesTheNewSessionsMessages() async {
        let (outbox, repository, holds) = makeSUT()
        let old = SignOutGate()
        let new = SignOutGate()
        repository.beforeSendReturns = { call in
            if call == 1 { await old.wait() }
            if call == 2 { await new.wait() }
        }
        outbox.send("old", to: "@alice")
        await waitUntil { repository.sends.count == 1 }

        // Sign-out and sign-in while the old request is out, then two messages of the new session.
        outbox.reset()
        outbox.send("new 1", to: "@alice")
        outbox.send("new 2", to: "@alice")
        await waitUntil { repository.sends.count == 2 }

        // The old request ends: its sender stops, and "new 2" still waits behind "new 1".
        await old.open()
        await waitUntil { holds.released == 1 }
        await UploaderKit.settle()
        #expect(repository.sends.map(\.body) == ["old", "new 1"])

        await new.open()
        await waitUntil { outbox.items(for: "@alice").isEmpty }

        #expect(outbox.items(for: "@alice").isEmpty)
        #expect(repository.sends.map(\.body) == ["old", "new 1", "new 2"])
    }

    // MARK: - Doubles

    /// A clock that answers a minute earlier each time it is read.
    @MainActor
    private final class BackwardClock {
        private var current: Date

        init(start: Date) {
            current = start
        }

        func next() -> Date {
            defer { current = current.addingTimeInterval(-60) }
            return current
        }
    }

    /// What a conversation's delivery handler heard.
    @MainActor
    private final class Heard {
        var messages: [ChatMessage] = []
    }

    /// Records the background tasks the outbox begins and how many it gives back.
    @MainActor
    private final class BackgroundHolds {
        private(set) var begun: [String] = []
        private(set) var released = 0

        func begin(_ name: String) -> @MainActor () -> Void {
            begun.append(name)
            return { [self] in released += 1 }
        }
    }
}
