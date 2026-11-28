//
//  Moderation.swift
//  Marauders
//

import Foundation

/// Why a viewer reports something, in the order the report sheet lists them. The raw value is the code the Worker takes.
nonisolated enum ReportReason: String, CaseIterable, Identifiable, Sendable {
    case spam
    case harassment
    case sexual
    case violence
    case hate
    case privateInfo = "private_info"
    case other

    var id: String { rawValue }
}

/// What a report is about: a clip, a comment, or a person.
nonisolated enum ReportTarget: Hashable, Sendable {
    case clip(UUID)
    case comment(UUID)
    /// The handle as the app has it (`@` and the name). The Worker reads it the way it reads any handle.
    case user(handle: String)
}

/// One report as the viewer filled it in.
nonisolated struct ReportSubmission: Equatable, Sendable {
    let target: ReportTarget
    let reason: ReportReason
    /// What the viewer wrote, trimmed by `ReportContentUseCase`; nil for none. At most `ModerationRules.noteLimit`
    /// characters: the Worker refuses more (422).
    let note: String?
    /// Block the owner of the target in the same request, so that either both happen or neither does.
    let alsoBlock: Bool
}

/// The Worker's answer to a report that it took.
nonisolated struct ReportReceipt: Equatable, Sendable {
    /// Whether the owner of the target is blocked now because of this report: only when `alsoBlock` was asked for and
    /// the target has an owner account other than the reporter's.
    let blocked: Bool
}

/// An account the viewer has blocked, as the list in Settings shows it.
nonisolated struct BlockedAccount: Equatable, Identifiable, Sendable {
    let handle: String
    /// Nil when the account has no picture, or the Worker sent something that is not a web address.
    let avatarURL: URL?

    /// The same key `UserFollowsViewModel` uses, so a row and every other place that shows the account agree.
    var id: String { UserHandle.normalized(handle) }
}

nonisolated enum ModerationRules {
    /// The Worker refuses a longer note (422).
    static let noteLimit = 300

    /// Counted in Unicode scalars because the Worker counts code points (`[...note].length`) and Postgres does too
    /// (`char_length`): what fits here fits there. `String.count` counts what a reader sees as one character (`ที่` is
    /// one and has three scalars), and a UTF-16 length counts `😀` as two.
    static func noteLength(_ note: String) -> Int {
        note.unicodeScalars.count
    }

    /// The note to send: surrounding whitespace and newlines removed. Nil when nothing is left. A note over
    /// `noteLimit` is not cut: the sheet stops it before it is sent, and the Worker refuses it.
    static func normalizedNote(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

nonisolated enum ModerationError: LocalizedError, Equatable {
    case signInRequired
    /// The clip, the comment or the account is gone, or a block hides it from the viewer (404). Not a failure to the
    /// person: what they tried to act on is dropped from the screen.
    case notFound
    /// The Worker will not take it (422): the target is the viewer's own, or the note is too long. No screen sends such a
    /// request (a viewer's own content has no "…", and the report sheet stops a note that is too long), so it has no text
    /// of its own: it reads as any other status.
    case refused
    case rateLimited
    case invalidResponse
    case serverError(Int)

    var errorDescription: String? {
        switch self {
        case .signInRequired:
            return String(localized: "Sign in required")
        case .notFound:
            return String(localized: "That's no longer available.")
        case .refused:
            return Self.serverError(422).errorDescription
        case .rateLimited:
            return String(localized: "Too many requests, try again shortly")
        case .invalidResponse:
            return String(localized: "Invalid server response")
        case .serverError(let code):
            return String(localized: "Server responded with status \(code)")
        }
    }
}
