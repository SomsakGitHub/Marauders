//
//  ChatTranslationModel.swift
//  Marauders
//

import Foundation
import Observation

/// Decides, for each chat message a reader sees, whether it shows as written, is being translated, is translated, or
/// is not translated and why, and translates it on the reader's iPhone through the engine or through a session a
/// screen hosts. Results are kept in memory by message id and reading language, and dropped on `reset()`.
@MainActor
@Observable
final class ChatTranslationModel {
    enum Result: Equatable {
        case asWritten
        case translating
        case translated(text: String, fromCode: String?)
        case notTranslated(Reason)
    }

    enum Reason: Equatable {
        /// The pair's language models are not on the iPhone. `fromCode` is nil when only the framework can say which
        /// language the message is in, so no pair is named to download.
        case modelsNotInstalled(fromCode: String?)
        case unsupportedPair
        case failed
    }

    /// Work only a session a screen hosts can do: translate these items (a nil source asks it to detect the language),
    /// or, when `downloadOnly`, download the pair's language models. The host answers each request exactly once.
    struct HostedRequest: Equatable, Identifiable {
        let id: UUID
        let sourceCode: String?
        let targetCode: String
        let items: [ChatTranslationItem]
        let downloadOnly: Bool
    }

    /// The request a host should run now: the head of the queue, nil when nothing waits.
    private(set) var hostedRequest: HostedRequest?

    private var results: [Key: Result] = [:]

    /// The requests waiting for a host, oldest first; the first one is `hostedRequest`.
    @ObservationIgnored private var queue: [HostedRequest] = []
    /// Per conversation (normalized handle), the language of the other person's newest confident message, the reading
    /// language included (a hint in it means "no foreign hint").
    @ObservationIgnored private var hints: [String: Hint] = [:]
    /// The messages that said "models not installed", per pair, to prepare again once the pair is downloaded.
    @ObservationIgnored private var waitingForModels: [Pair: [Waiting]] = [:]
    /// Moved by `reset()`: an engine answer that was out when it ran changes nothing.
    @ObservationIgnored private var generation = 0

    private let engine: any ChatTranslationEngine
    private let detectsThroughEngine: Bool

    private struct Key: Hashable {
        let messageID: UUID
        let readingCode: String
    }

    private struct Pair: Hashable {
        let sourceCode: String
        let targetCode: String
    }

    private struct Hint {
        let code: String
        let createdAt: Date
    }

    private struct Waiting {
        let message: ChatMessage
        let handle: String
    }

    /// `detectsThroughEngine` is true under UI tests: a message with no known source goes to the engine with a nil
    /// source, never to a host.
    init(engine: any ChatTranslationEngine, detectsThroughEngine: Bool = false) {
        self.engine = engine
        self.detectsThroughEngine = detectsThroughEngine
    }

    /// What the reader sees for this message now: the kept result, else as written.
    func result(for message: ChatMessage, from handle: String, reading: ListeningLanguage?) -> Result {
        guard let reading, !message.fromViewer else { return .asWritten }
        return results[Key(messageID: message.id, readingCode: reading.code)] ?? .asWritten
    }

    /// Translates the messages that need it and have no kept result, oldest first. The viewer's own messages, messages
    /// in the reading language and text with no words stay as written; a message with no text to read (an audio-only
    /// voice message) never reaches the engine or a host and says nothing about the conversation's language, whatever
    /// language it declares. A message with a known source (declared, recognized with confidence, or the
    /// conversation's hint for a short one) is translated when its pair is installed, in one engine call per source; a
    /// message with no known source becomes a hosted request, unless the framework says its language models must be
    /// downloaded first (it then shows the Download note and waits for the reader's tap, `requestHostedTranslation`)
    /// or cannot place it (it then stays as written), or stays as written when `allowsHosting` is false. A call that
    /// may host claims `.translating` for what it sends to the engine or a host before its first await; a call that
    /// may not host claims nothing and shows nothing until it has a translation or a recorded reason.
    func prepare(_ messages: [ChatMessage], from handle: String, reading: ListeningLanguage?, allowsHosting: Bool)
        async
    {
        guard let reading else { return }
        let generation = self.generation
        let conversation = UserHandle.normalized(handle)
        var bySource: [(code: String, messages: [ChatMessage])] = []
        var unknown: [ChatMessage] = []

        for message in chronological(messages) where !message.fromViewer && message.hasVisibleText {
            guard
                let source = CommentTranslation.source(
                    forText: message.body, declaredLanguage: message.language, target: reading)
            else {
                // A message surely in the reading language says the sender writes it now: it replaces an older foreign
                // hint, so a later short message is not translated from a language they left. Text with no words or
                // an unsure guess says nothing and leaves the hint.
                let written = CommentTranslation.confidentLanguage(
                    ofText: message.body, declaredLanguage: message.language)
                if written == reading.code { remember(reading.code, for: conversation, at: message.createdAt) }
                continue
            }
            let code: String?
            switch source {
            case .known(let declared):
                let base = ListeningLanguage(identifier: declared)?.code ?? declared
                remember(base, for: conversation, at: message.createdAt)
                code = base
            case .detectedByTranslation:
                // A hint in the reading language says nothing about a text the recognizer found to be in another one.
                code = hints[conversation].map(\.code).flatMap { $0 == reading.code ? nil : $0 }
            }
            let key = Key(messageID: message.id, readingCode: reading.code)
            guard results[key] == nil else { continue }
            if let code {
                if let index = bySource.firstIndex(where: { $0.code == code }) {
                    bySource[index].messages.append(message)
                } else {
                    bySource.append((code, [message]))
                }
            } else if detectsThroughEngine || allowsHosting {
                unknown.append(message)
            } else {
                continue
            }
            // Only a call that may host claims the message: a call that may not could find it needs a host and would
            // have to give the slot back empty, swallowing a hosting call that skipped the message meanwhile.
            if allowsHosting { results[key] = .translating }
        }

        if !unknown.isEmpty, !detectsThroughEngine {
            await hostUnsure(unknown, reading: reading, generation: generation)
            guard generation == self.generation else { return }
        }
        for group in bySource {
            let status = await engine.status(from: group.code, to: reading.code)
            guard generation == self.generation else { return }
            switch status {
            case .installed:
                await translate(
                    group.messages, from: group.code, handle: handle, reading: reading, allowsHosting: allowsHosting,
                    generation: generation)
                guard generation == self.generation else { return }
            case .downloadable:
                let pair = Pair(sourceCode: group.code, targetCode: reading.code)
                for message in group.messages {
                    results[Key(messageID: message.id, readingCode: reading.code)] = .notTranslated(
                        .modelsNotInstalled(fromCode: group.code))
                    var waiting = waitingForModels[pair, default: []]
                    waiting.removeAll { $0.message.id == message.id }
                    waiting.append(Waiting(message: message, handle: handle))
                    waitingForModels[pair] = waiting
                }
            case .unsupported:
                for message in group.messages {
                    results[Key(messageID: message.id, readingCode: reading.code)] = .notTranslated(.unsupportedPair)
                }
            }
        }
        if !unknown.isEmpty, detectsThroughEngine {
            await translate(
                unknown, from: nil, handle: handle, reading: reading, allowsHosting: allowsHosting,
                generation: generation)
        }
    }

    /// Forgets this message's result and translates it again.
    func retry(_ message: ChatMessage, from handle: String, reading: ListeningLanguage?) async {
        guard let reading else { return }
        results[Key(messageID: message.id, readingCode: reading.code)] = nil
        await prepare([message], from: handle, reading: reading, allowsHosting: true)
    }

    /// Asks a host to download the models that translate `fromCode` into the reading language. It waits its turn
    /// behind the requests already queued; once it completes, the messages that waited for the pair are prepared again.
    func requestDownload(fromCode: String, reading: ListeningLanguage) {
        let alreadyQueued = queue.contains {
            $0.downloadOnly && $0.sourceCode == fromCode && $0.targetCode == reading.code
        }
        guard !alreadyQueued else { return }
        queue.append(
            HostedRequest(id: UUID(), sourceCode: fromCode, targetCode: reading.code, items: [], downloadOnly: true))
        hostedRequest = queue.first
    }

    /// The Download of a message whose language only the framework can name, so no pair is known to download: a host
    /// translates it, and iOS asks about the download as part of that. It does nothing unless the message shows that
    /// note, so a second tap does not queue it twice.
    func requestHostedTranslation(of message: ChatMessage, reading: ListeningLanguage) {
        let key = Key(messageID: message.id, readingCode: reading.code)
        guard results[key] == .notTranslated(.modelsNotInstalled(fromCode: nil)) else { return }
        results[key] = .translating
        enqueueHosted([message], sourceCode: nil, targetCode: reading.code)
    }

    /// The host's answer to `request`. An answer for a request that is no longer the head changes nothing.
    func completeHosted(_ request: HostedRequest, outcomes: [ChatTranslationOutcome]) async {
        guard request.id == hostedRequest?.id else { return }
        advanceQueue()
        if request.downloadOnly {
            await prepareWaiting(after: request)
        } else {
            apply(outcomes, to: request.items.map(\.id), from: request.sourceCode, readingCode: request.targetCode)
        }
    }

    /// The host could not run `request`. A failed download leaves its messages waiting, as not installed.
    func failHosted(_ request: HostedRequest) {
        guard request.id == hostedRequest?.id else { return }
        advanceQueue()
        guard !request.downloadOnly else { return }
        for item in request.items {
            results[Key(messageID: item.id, readingCode: request.targetCode)] = .notTranslated(.failed)
        }
    }

    /// Drops every result, hint and hosted request, for a session change.
    func reset() {
        generation += 1
        results = [:]
        hints = [:]
        waitingForModels = [:]
        queue = []
        hostedRequest = nil
    }

    // MARK: - Helpers

    /// Oldest first by `createdAt`; messages written at the same moment keep the order they were given in.
    private func chronological(_ messages: [ChatMessage]) -> [ChatMessage] {
        messages.enumerated()
            .sorted { lhs, rhs in
                lhs.element.createdAt != rhs.element.createdAt
                    ? lhs.element.createdAt < rhs.element.createdAt : lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    /// Keeps `code` as the conversation's hint unless a newer confident message already set one.
    private func remember(_ code: String, for conversation: String, at createdAt: Date) {
        if let hint = hints[conversation], hint.createdAt > createdAt { return }
        hints[conversation] = Hint(code: code, createdAt: createdAt)
    }

    private func translate(
        _ messages: [ChatMessage], from sourceCode: String?, handle: String, reading: ListeningLanguage,
        allowsHosting: Bool, generation: Int
    ) async {
        let items = messages.map { ChatTranslationItem(id: $0.id, text: $0.body) }
        do {
            let outcomes = try await engine.translate(items, from: sourceCode, to: reading.code)
            guard generation == self.generation else { return }
            apply(outcomes, to: items.map(\.id), from: sourceCode, readingCode: reading.code)
        } catch ChatTranslationEngineError.needsHostedSession {
            guard generation == self.generation else { return }
            // A call that may not host claimed nothing, so it has nothing to give back.
            if allowsHosting {
                enqueueHosted(messages, sourceCode: sourceCode, targetCode: reading.code)
            }
        } catch {
            guard generation == self.generation else { return }
            AppLog.warning("chat", "translation failed: \(error.localizedDescription)")
            for message in messages {
                results[Key(messageID: message.id, readingCode: reading.code)] = .notTranslated(.failed)
            }
        }
    }

    /// Sets each id's result from its outcome; an id the answer left out failed.
    private func apply(
        _ outcomes: [ChatTranslationOutcome], to ids: [UUID], from sourceCode: String?, readingCode: String
    ) {
        let byID = Dictionary(outcomes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for id in ids {
            let key = Key(messageID: id, readingCode: readingCode)
            if let outcome = byID[id] {
                results[key] = .translated(text: outcome.text, fromCode: outcome.sourceCode ?? sourceCode)
            } else {
                results[key] = .notTranslated(.failed)
            }
        }
    }

    /// Hands the messages whose language only the framework can name to a host, except those it would make iOS ask
    /// about unasked. A host for a message whose models must be downloaded, or whose language the framework cannot
    /// place, makes iOS put its Translation sheet up and wait for a person, and the queue runs one request at a time,
    /// so every request behind it waits too, a tap on Download included. Measured on an iPhone 16 with iOS 26.5.2 and
    /// no models: a host for "ok thx" (the framework throws `unableToIdentifyLanguage`) never returned. A message that
    /// needs a download shows the Download note instead, and the person's tap asks the host
    /// (`requestHostedTranslation`); one the framework cannot place stays as written, as a caption does.
    private func hostUnsure(_ messages: [ChatMessage], reading: ListeningLanguage, generation: Int) async {
        var toHost: [ChatMessage] = []
        for message in messages {
            let status = await engine.status(forText: message.body, to: reading.code)
            guard generation == self.generation else { return }
            let key = Key(messageID: message.id, readingCode: reading.code)
            switch status {
            case .installed:
                toHost.append(message)
            case .downloadable:
                results[key] = .notTranslated(.modelsNotInstalled(fromCode: nil))
            case .unsupported:
                results[key] = .asWritten
            }
        }
        if !toHost.isEmpty { enqueueHosted(toHost, sourceCode: nil, targetCode: reading.code) }
    }

    /// One request per message, so a host translates each in its own session.
    private func enqueueHosted(_ messages: [ChatMessage], sourceCode: String?, targetCode: String) {
        for message in messages {
            queue.append(
                HostedRequest(
                    id: UUID(), sourceCode: sourceCode, targetCode: targetCode,
                    items: [ChatTranslationItem(id: message.id, text: message.body)], downloadOnly: false))
        }
        hostedRequest = queue.first
    }

    private func advanceQueue() {
        if !queue.isEmpty { queue.removeFirst() }
        hostedRequest = queue.first
    }

    /// Prepares again the messages that waited for the pair `request` downloaded, per conversation.
    private func prepareWaiting(after request: HostedRequest) async {
        guard let sourceCode = request.sourceCode, let reading = ListeningLanguage(identifier: request.targetCode)
        else { return }
        let waiting =
            waitingForModels.removeValue(forKey: Pair(sourceCode: sourceCode, targetCode: reading.code)) ?? []
        var byConversation: [(handle: String, messages: [ChatMessage])] = []
        for entry in waiting {
            results[Key(messageID: entry.message.id, readingCode: reading.code)] = nil
            let conversation = UserHandle.normalized(entry.handle)
            if let index = byConversation.firstIndex(where: { UserHandle.normalized($0.handle) == conversation }) {
                byConversation[index].messages.append(entry.message)
            } else {
                byConversation.append((entry.handle, [entry.message]))
            }
        }
        for group in byConversation {
            await prepare(group.messages, from: group.handle, reading: reading, allowsHosting: true)
        }
    }
}
