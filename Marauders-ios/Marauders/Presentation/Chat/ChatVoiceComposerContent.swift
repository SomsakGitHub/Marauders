//
//  ChatVoiceComposerContent.swift
//  Marauders
//

import Foundation

/// What the recording bar says of a recording that runs, as a plain value its view is drawn from.
///
/// The recorder is read every 250 ms and the bar shows whole seconds, so every word here follows the text that is shown:
/// the label and the value VoiceOver is given change when that text changes and not before.
struct ChatVoiceRecordingContent: Equatable {
    /// How long the recording is, from 0 to the longest a recording can be.
    let elapsedMs: Int

    init(elapsedMs: Int) {
        self.elapsedMs = min(max(elapsedMs, 0), ChatRules.maxVoiceMilliseconds)
    }

    /// "0:12": the length formatted as the card and the bubble of the sent message format it (whole seconds, rounded
    /// up), so the timer never reads less than the length the card shows after Stop.
    var elapsedText: String { ChatVoice(durationMs: elapsedMs).durationText }

    /// "1:00": the longest a recording can be.
    var limitText: String { ChatVoice(durationMs: ChatRules.maxVoiceMilliseconds).durationText }

    /// "0:12 / 1:00": what the bar shows.
    var timerText: String { "\(elapsedText) / \(limitText)" }

    /// "Recording, 0:12 of 1:00": what VoiceOver says of the timer. The limit is written in the catalog's key, so a
    /// change of the limit changes the key as well.
    var timerLabel: String { String(localized: "Recording, \(elapsedText) of 1:00") }

    /// What the Stop button reports besides its name: how long the recording is so far.
    var stopValue: String { elapsedText }
}

/// What the review card says and offers for the recording on it, as a plain value its view is drawn from: the replay and
/// its length, the language chip, the words of the text area and the buttons that belong to its state.
///
/// There is no progress in it (R55): the replay's bar is not part of this card, and `ChatVoiceBubbleContent`, which the
/// replay is drawn from, has none. The names of languages come from `locale`, the viewer's language.
struct ChatVoiceCardContent: Equatable {
    /// One language the chip offers.
    struct LanguageChoice: Equatable, Identifiable {
        /// What `ChatVoiceComposer.chooseLanguage(_:)` takes.
        let code: String
        /// The language's name in the viewer's language, as a list shows it.
        let name: String
        let isCurrent: Bool

        var id: String { code }
    }

    private let bubble: ChatVoiceBubbleContent
    private let languageCode: String?
    private let textState: ChatVoiceComposer.TextState
    private let isSendPending: Bool
    private let enabledLanguageCodes: [String]
    private let locale: Locale

    /// - Parameters:
    ///   - durationMs: how long the recording on the card is.
    ///   - languageCode: the language the card is written down in, nil until one is chosen.
    ///   - textState: what the text area shows. It means something only while the card is on screen.
    ///   - replay: what the card's replay is doing.
    ///   - isSendPending: true while a Send waits for the text that is being written (`ChatVoiceComposer.isSendPending`).
    ///   - enabledLanguageCodes: the languages the chip offers, in the order it offers them.
    ///   - locale: the language the names of languages are in.
    init(
        durationMs: Int, languageCode: String?, textState: ChatVoiceComposer.TextState, replay: ChatVoicePlayback.State,
        isSendPending: Bool = false,
        enabledLanguageCodes: [String] = VoiceTranscriptionPlan.enabledLanguageCodes,
        locale: Locale = ListeningLanguage.interfaceLocale
    ) {
        bubble = ChatVoiceBubbleContent(voice: ChatVoice(durationMs: durationMs), state: replay, subject: .unsent)
        self.languageCode = languageCode
        self.textState = textState
        self.isSendPending = isSendPending
        self.enabledLanguageCodes = enabledLanguageCodes
        self.locale = locale
    }

    // MARK: - A Send that waits for the text (R95)

    /// Send while the text is being written waits for it (at most `ChatVoiceComposer.sendWaitLimit`), and nothing may
    /// change the card meanwhile: Send, Record again, the language chip and Try again are disabled until it has gone. A
    /// dimmed Send beside the "Writing it down…" spinner is all the card says of it.
    var sendIsEnabled: Bool { !isSendPending }
    var recordAgainIsEnabled: Bool { !isSendPending }
    var chipIsEnabled: Bool { !isSendPending }
    var tryAgainIsEnabled: Bool { !isSendPending }

    // MARK: - The replay

    /// "0:12", as the bubble of the sent message shows it.
    var lengthText: String { bubble.durationText }

    /// Pause while the replay plays, Play otherwise.
    var replaySymbol: String { bubble.playSymbol }

    /// What the replay button is called, whatever it is doing.
    var replayLabel: String { String(localized: "Replay") }

    /// The recording's length for VoiceOver and, while it plays or is paused, the state: the same words the Play button of
    /// the sent message says.
    var replayValue: String { bubble.playValue }

    // MARK: - The language chip

    /// What the chip is called for VoiceOver.
    var chipLabel: String { String(localized: "Spoken language") }

    /// What the chip shows: the language of the card, or the placeholder until one is chosen.
    var chipTitle: String { currentName ?? String(localized: "Spoken language") }

    /// What the chip reports for VoiceOver: the language of the card, or that none is set.
    var chipValue: String { currentName ?? String(localized: "Not set") }

    /// True while no language is chosen: the chip is drawn stronger, because it is what the sender has to press.
    var chipNeedsChoice: Bool { textState == .noLanguageChosen }

    /// The languages the chip offers, in the order they are given. A code that is not a language the app knows is left
    /// out and never shown as a code.
    var choices: [LanguageChoice] {
        enabledLanguageCodes.compactMap { code in
            guard let language = ListeningLanguage(identifier: code) else { return nil }
            return LanguageChoice(code: code, name: language.displayName(in: locale), isCurrent: code == languageCode)
        }
    }

    /// The name of the card's language, or nil when it has none or is not one the app knows.
    private var currentName: String? {
        languageCode.flatMap { ListeningLanguage(identifier: $0) }?.displayName(in: locale)
    }

    // MARK: - The text area

    /// What the text area says: the transcript when it is ready, the words of the state otherwise.
    var words: String {
        if case .ready(let transcript) = textState { return transcript }
        return textState.copy(languageName: sentenceName) ?? ""
    }

    /// True when `words` is the text written down from the recording, which is shown as text and not as a note.
    var isTranscript: Bool {
        if case .ready = textState { return true }
        return false
    }

    /// True while the recording is being written down.
    var showsSpinner: Bool { textState == .writing }

    /// True when Try again is offered: only when writing it down failed. A recording with no words and a language that is
    /// not enabled offer no retry.
    var offersTryAgain: Bool { textState == .failed }

    /// True when the language's speech pack is missing, with the button that installs it and, once the install runs, its
    /// bar.
    var offersDownload: Bool {
        if case .packMissing = textState { return true }
        return false
    }

    /// True while the Download button can be pressed: the offer is up and no install runs yet.
    var downloadIsEnabled: Bool { textState == .packMissing(progress: nil) }

    /// How far the install has come, from 0 to 1, nil while no install runs.
    var downloadProgress: Double? {
        guard case .packMissing(progress: let progress?) = textState else { return nil }
        return progress.isFinite ? min(max(progress, 0), 1) : 0
    }

    /// What Download reports besides its name while an install runs: "50%".
    var downloadValue: String? {
        downloadProgress.map { $0.formatted(.percent.precision(.fractionLength(0)).locale(locale)) }
    }

    /// The card's language as a sentence names it ("Russian"): the speech pack's words are the only ones that say it.
    private var sentenceName: String {
        guard let languageCode else { return "" }
        return ListeningLanguage(identifier: languageCode)?.sentenceName(in: locale) ?? languageCode
    }
}
