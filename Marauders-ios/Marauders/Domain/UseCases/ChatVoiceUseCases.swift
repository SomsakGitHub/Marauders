//
//  ChatVoiceUseCases.swift
//  Marauders
//

import Foundation

struct SendChatVoiceMessageUseCase {
    private let repository: ChatVoiceRepository

    init(repository: ChatVoiceRepository) {
        self.repository = repository
    }

    /// Sends `draft` with its transcript normalized (`ChatRules.normalizedVoiceTranscript`). Throws
    /// `ChatError.invalidVoice` without a request when the recording is not 1 to `ChatRules.maxVoiceMilliseconds` long,
    /// which is what the Worker takes (the recorder's own floor, `ChatRules.minVoiceMilliseconds`, is not judged here),
    /// or the transcript fails the rule.
    func execute(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage {
        guard
            (1...ChatRules.maxVoiceMilliseconds).contains(draft.recording.durationMs),
            let transcript = ChatRules.normalizedVoiceTranscript(draft.transcript)
        else {
            throw ChatError.invalidVoice
        }
        let checked = ChatVoiceDraft(recording: draft.recording, transcript: transcript, language: draft.language)
        return try await repository.sendVoiceMessage(handle: handle, draft: checked, clientID: clientID)
    }
}

struct FetchChatVoiceAudioUseCase {
    private let repository: ChatVoiceRepository

    init(repository: ChatVoiceRepository) {
        self.repository = repository
    }

    /// The audio (an m4a file) of the voice message `messageID` of the conversation with `handle`.
    func execute(handle: String, messageID: UUID) async throws -> Data {
        try await repository.downloadVoiceAudio(handle: handle, messageID: messageID)
    }
}
