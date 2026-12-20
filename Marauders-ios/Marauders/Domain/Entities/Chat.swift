//
//  Chat.swift
//  Marauders
//

import Foundation

/// One message of a conversation, as the Worker stores it: the sender's original text, never a translation.
struct ChatMessage: Identifiable, Hashable, Sendable {
    let id: UUID
    /// What the sender wrote. For a voice message it is the transcript, which is `""` when the message is audio only.
    let body: String
    /// Base language code the sender's iPhone reported for the text, when it did. A text message sent from this version
    /// of the app carries one when the text has words and the app can translate the language
    /// (`CommentTranslation.reportedLanguage`); an older one carries none, and the reader's iPhone works its language
    /// out. A voice message carries the language of its transcript when it has one, and none when it is audio only.
    let language: String?
    let createdAt: Date
    /// True when the signed-in viewer wrote it.
    let fromViewer: Bool
    /// The id the app made for a message it sent, so a retry after a lost answer cannot post twice and the app can tell
    /// its own message when it comes back in a page. Only on the viewer's own messages, and only where the Worker
    /// sends it: the inbox's last message has none.
    let clientID: UUID?
    /// Set when the message is a voice message, and nil for a text message. The audio is not part of the message: it is
    /// fetched by the message's id.
    let voice: ChatVoice?

    init(
        id: UUID = UUID(),
        body: String,
        language: String? = nil,
        createdAt: Date = Date(),
        fromViewer: Bool = false,
        clientID: UUID? = nil,
        voice: ChatVoice? = nil
    ) {
        self.id = id
        self.body = body
        self.language = language
        self.createdAt = createdAt
        self.fromViewer = fromViewer
        self.clientID = clientID
        self.voice = voice
    }
}

/// What makes a message a voice message: how long it plays.
struct ChatVoice: Hashable, Sendable {
    let durationMs: Int

    /// The length as a person reads it on the message: whole seconds, rounded up, as minutes and seconds ("0:12"). So
    /// 1 ms reads "0:01" and 59,600 ms reads "1:00": a message never reads shorter than it plays.
    var durationText: String {
        // Not `(durationMs + 999) / 1000`, which overflows for the largest `Int`.
        let seconds = durationMs <= 0 ? 0 : (durationMs - 1) / 1000 + 1
        let secondsPastTheMinute = seconds % 60
        return "\(seconds / 60):\(secondsPastTheMinute < 10 ? "0" : "")\(secondsPastTheMinute)"
    }
}

/// A recording the recorder finished: the file on this iPhone and how long it plays.
struct ChatVoiceRecording: Equatable, Sendable {
    let fileURL: URL
    let durationMs: Int
}

/// A voice message ready to send: the recording and the text written down from it, which is `""` when the message is
/// audio only.
struct ChatVoiceDraft: Equatable, Sendable {
    let recording: ChatVoiceRecording
    let transcript: String
    /// Base language code of `transcript`, when it is known. It goes with text only: a message that is audio only has
    /// no language to say.
    let language: String?
}

/// One row of the inbox: the other person, and the last message of the conversation with them.
struct ChatConversation: Identifiable, Hashable, Sendable {
    let handle: String
    let avatarURL: URL?
    let lastMessage: ChatMessage
    /// True when the last message is the other person's and the viewer has not read it.
    let isUnread: Bool

    /// The same key every other place that shows the account uses, so a row and the account agree.
    var id: String { UserHandle.normalized(handle) }
}

/// The viewer's conversations, newest first, and how many of them are unread (over all of them, not only the ones listed).
struct ChatInbox: Equatable, Sendable {
    let items: [ChatConversation]
    let unreadCount: Int
}

/// One page of a conversation, newest first.
struct ChatMessagePage: Equatable, Sendable {
    let items: [ChatMessage]
    /// True when the Worker handed back a cursor. For a first page or a `before` page it says older messages exist; for
    /// an `after` page (a poll) it says newer messages were skipped between the cursor and the page, not whether older
    /// pages exist. The app asks for the next page after the oldest message it shows, so it never reads the cursor
    /// itself.
    let hasMore: Bool
    /// True when the two follow each other now. The history is readable either way; only writing needs it.
    let canSend: Bool
}

nonisolated enum ChatRules {
    /// The Worker refuses a longer message (`CHAT_BODY_MAX_CHARS`), and so does the table's CHECK.
    static let maxCharacters = 1000
    /// The Worker's `CHAT_PAGE_DEFAULT`.
    static let pageSize = 30
    /// How often a conversation that is on screen asks for newer messages, while the app is active.
    static let openConversationPollInterval: Duration = .seconds(5)
    /// How often the unread count is asked for, while the viewer is signed in and the app is active.
    static let unreadPollInterval: Duration = .seconds(60)

    /// The longest voice message the Worker takes (`CHAT_VOICE_MAX_MS`), and as long as the recorder lets one run.
    static let maxVoiceMilliseconds = 60_000
    /// The shortest recording the app keeps: the recorder drops anything shorter. The Worker takes a voice message of
    /// any length from 1 ms, so sending does not check this floor.
    static let minVoiceMilliseconds = 1_000
    /// The Worker's `CHAT_VOICE_BODY_MAX_CHARS`: the longest transcript of a voice message, counted in Unicode scalars
    /// as a text message is.
    static let maxVoiceTranscriptCharacters = 3000

    /// The text to send: the comments' rule (surrounding whitespace removed, something a reader can see left, counted
    /// in Unicode scalars as the Worker and Postgres count) with this limit. Nil when it fails the rule.
    static func normalized(_ raw: String) -> String? {
        CommentRules.normalized(raw, maxCharacters: maxCharacters)
    }

    /// The transcript to send with a voice message. Text with nothing in it but whitespace is `""` (the message is audio
    /// only, which the Worker takes), and any other text goes through the same rule as a text message, with the
    /// transcript's limit. Nil when it fails the rule: too long, or nothing a reader can see.
    static func normalizedVoiceTranscript(_ raw: String) -> String? {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        return CommentRules.normalized(raw, maxCharacters: maxVoiceTranscriptCharacters)
    }
}

enum ChatError: LocalizedError, Equatable {
    case signInRequired
    /// The other person or the message is gone, or a block hides them from the viewer (404). Not a failure to the
    /// person: what they tried to open is no longer there.
    case notFound
    /// The two do not follow each other now (403): the history can be read, but nothing can be sent.
    case notMutual
    case invalidBody
    /// The Worker refused a voice message (400, 413 or 422): its recording or its text is not what it takes. Sending the
    /// same message again cannot change that.
    case invalidVoice
    case rateLimited
    /// Another send with the same client id was being stored at that moment (409). Sending again answers it.
    case tryAgain
    case invalidResponse
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .signInRequired:
            return String(localized: "Sign in required")
        case .notFound:
            return String(localized: "That's no longer available.")
        case .notMutual:
            return String(localized: "You can't message this person right now.")
        case .invalidBody:
            return String(localized: "A message must be 1 to \(String(ChatRules.maxCharacters)) characters")
        case .invalidVoice:
            return String(localized: "This voice message can't be sent.")
        case .rateLimited:
            return String(localized: "Too many messages, try again shortly")
        case .tryAgain:
            return String(localized: "Couldn't send. Please try again.")
        case .invalidResponse:
            return String(localized: "Invalid server response")
        case .serverError(let code):
            return String(localized: "Server responded with status \(code)")
        }
    }
}
