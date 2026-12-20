//
//  FakeChatTranslationEngine.swift
//  MaraudersTests
//

import Foundation

@testable import Marauders

/// A `ChatTranslationEngine` that answers from a script and remembers what it was asked. A pair with no scripted status
/// is installed. A translation is "<target>:<text>" from the source it was given, else from `detectedCode`. A
/// scripted error is thrown by every `translate` until the test clears it. `beforeTranslateReturns` runs while a call
/// is "in flight" (after it was recorded, before it answers) with the number of calls made so far;
/// `beforeStatusReturns` does the same for `status`, with the number of status requests made so far. A text whose
/// language the engine works out itself (`status(forText:to:)`) is answered with `textStatuses[text]`, else with
/// `textStatus`; `beforeTextStatusReturns` holds that answer the same way, with the number of such requests made so
/// far.
final class FakeChatTranslationEngine: ChatTranslationEngine, @unchecked Sendable {
    struct Call: Equatable {
        let items: [ChatTranslationItem]
        let sourceCode: String?
        let targetCode: String
    }

    struct TextStatusRequest: Equatable {
        let text: String
        let targetCode: String
    }

    /// Keyed "<source>-<target>", "th-en".
    var statuses: [String: ChatPairStatus] = [:]
    /// What `status(forText:to:)` answers for a text with no entry in `textStatuses`.
    var textStatus: ChatPairStatus = .installed
    /// What `status(forText:to:)` answers for one exact text.
    var textStatuses: [String: ChatPairStatus] = [:]
    /// `.failed` or `.needsHostedSession`, thrown by every call while it is set.
    var error: ChatTranslationEngineError?
    /// The language a call with no source says it detected.
    var detectedCode: String?
    var beforeTranslateReturns: (@Sendable (Int) async -> Void)?
    var beforeStatusReturns: (@Sendable (Int) async -> Void)?
    var beforeTextStatusReturns: (@Sendable (Int) async -> Void)?
    private(set) var statusRequests: [String] = []
    private(set) var textStatusRequests: [TextStatusRequest] = []
    private(set) var calls: [Call] = []

    func setStatus(_ status: ChatPairStatus, from sourceCode: String, to targetCode: String) {
        statuses["\(sourceCode)-\(targetCode)"] = status
    }

    func status(from sourceCode: String, to targetCode: String) async -> ChatPairStatus {
        let key = "\(sourceCode)-\(targetCode)"
        statusRequests.append(key)
        await beforeStatusReturns?(statusRequests.count)
        return statuses[key] ?? .installed
    }

    func status(forText text: String, to targetCode: String) async -> ChatPairStatus {
        textStatusRequests.append(TextStatusRequest(text: text, targetCode: targetCode))
        await beforeTextStatusReturns?(textStatusRequests.count)
        return textStatuses[text] ?? textStatus
    }

    func translate(_ items: [ChatTranslationItem], from sourceCode: String?, to targetCode: String) async throws
        -> [ChatTranslationOutcome]
    {
        calls.append(Call(items: items, sourceCode: sourceCode, targetCode: targetCode))
        await beforeTranslateReturns?(calls.count)
        if let error { throw error }
        return items.map {
            ChatTranslationOutcome(id: $0.id, text: "\(targetCode):\($0.text)", sourceCode: sourceCode ?? detectedCode)
        }
    }
}
