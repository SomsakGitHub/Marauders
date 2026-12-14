# Caption Translation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Committed as `8d220f4` and pushed on 2026-12-12. App only: no Worker deploy and no migration. The record is `docs/adr/021-caption-translation.md`; the boxes below were not ticked as the work went.

**Goal:** A clip's caption is shown in the viewer's Listening language, in the feed and on the full-screen player, with a note that says it was translated and a tap that shows the original.

**Architecture:** App only. `CaptionTranslationModel` (Presentation, `@MainActor @Observable`, in memory) decides, for a clip and a language, whether the caption is translated, kept or left as written. It uses the chat's `ChatTranslationEngine` seam (plus one new method that lets the framework detect the language of a caption the recognizer is unsure of) and `CommentTranslation.source`. `CaptionDisplay` is the pure value a screen draws (text and note). One container view, `TranslatedCaption`, wraps each screen's caption drawing, hosts its own `.translationTask` for its own clip and hands the screen the display and three actions. No Worker change.

**Tech Stack:** Swift 6, SwiftUI, Apple Translation (`LanguageAvailability`, `.translationTask`), Swift Testing (unit), XCTest (UI), the string catalog.

**Spec:** `docs/superpowers/specs/2026-12-12-caption-translation-design.md`. Read it first; this plan argues from it.

## Global Constraints

- App only: no Worker, migration or deploy; no caption text leaves the iPhone.
- The target language is `ListeningLanguageStore.effective`, not the iPhone's region.
- Automatic for an installed pair. Apple's download sheet only from a tap on Download, hosted by the screen that was tapped.
- A caption in the viewer's own language, a clip the viewer posted, a caption with no words and an unsupported pair look and behave exactly as today: no note, no spinner.
- Three new strings, with their Thai, in the same change: "Show original" (ดูต้นฉบับ), "Show translation" (ดูคำแปล) and "Couldn't translate this caption." (แปลคำบรรยายนี้ไม่สำเร็จ). Every other text is one the chat already has.
- `check-layers.sh --strict` and `swift-format lint --strict` exit 0; Domain imports Foundation only, Presentation names no Data type, a `*View.swift` names no use case or repository; `find-plain-strings.py` prints what it prints now.
- New buttons are at least 44 pt tall. The feed's touch rules do not change: a closed caption ignores touches, only "more" / "less" and the new note's buttons take them.
- Tests run on the iOS 27.2 simulator, from a scratch mirror, on a simulator of their own. Nothing is committed or pushed without the owner's words.

## Review Focus

1. A caption of only a link, a hashtag, numbers or emoji stays as written, with no note and no failure line. Pinned in Task 1 (`captionsWithNoWordsAreAsWritten`, `anUnsureCaptionTheFrameworkCannotPlaceIsAsWritten`).
2. The viewer swipes away while a caption translates and comes back: it translates again and nothing is stuck. Pinned in Task 1 (`aRunThatNeverAnsweredLeavesNothingBehind`).
3. The viewer downloads the pair elsewhere (Settings, Apple's Translate app) and returns: the next appearance translates. Pinned in Task 1 (`aMissingModelIsWorkedOutAgainWhenTheCaptionAppearsAgain`).
4. A long caption whose translation lands after the original was drawn: the text swaps under the clamp, "more" is still there and opens the translated text, "Show original" keeps an opened block open, and nothing runs under the rail at the largest size. Pinned in Task 6.
5. "Show original", then the next clip and back, or the player closed and opened again: still the original. Pinned in Task 1 (`theChoiceToShowTheOriginalIsPerClip`) and Task 5.

---

## Running the checks

From the repo root. The scripts are in `.superpowers/test-scripts/` (untracked; its `README.txt` explains `SCRATCH`, the session's scratchpad directory, with the SwiftPM cache copied in once). Make a simulator of your own for the work, because the owner's Xcode Run on the iPhone 17 replaces the app under test (memory note `feedback-run-tests-on-simulator`), and delete it at the end:

```bash
export SCRATCH=<the session's scratchpad directory>
export SIM_UDID=$(xcrun simctl create "Marauders tests (Claude)" com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-27-2)
```

- **Unit suites:** `bash .superpowers/test-scripts/run-checked.sh <log> MaraudersTests/<Suite> [...]`. The last line printed is the verdict: `verdict: PASS, exit=0, ** TEST SUCCEEDED **, ...`. A compile error or a red test prints the failing lines, then `verdict: FAIL`.
- **UI tests:** the same script with ids `MaraudersUITests/<Class>/<testName>`, or `MaraudersUITests/<Class>` for a class. The classes: `MaraudersUITests` (main), `MaraudersAccessibilityUITests`, `MaraudersThaiUITests`. A test takes about a minute.
- **Static checks**, all exit 0: `xcrun swift-format lint --strict <the changed .swift files>`, `bash Marauders-ios/Scripts/check-layers.sh --strict`, `git diff --check`. `python3 Marauders-ios/Scripts/find-plain-strings.py` prints the five lines it prints at HEAD (`ChatVoiceComposerView.swift` 348, 367, 397 and 413, `SplashView.swift` 53) and `5 plain strings`; a sixth is yours.
- **Known reds that are not this work's:** the unit test `AuthViewModelAccountDeletionTests.itMakesNoCallToTheWorker` fails under the load of a whole-target run (green alone), and the UI test `testACommentInAnotherLanguageGivesThePageASwitchAndNoButtonOfItsOwn` fails on the simulator at HEAD.
- **Commit steps** are written for the owner's word. Do not commit before he says so, and never push; until then leave the tree as it is and say what changed. A commit message ends with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- The script copies the working tree to a scratch mirror first (`mirror.sh`), uncommitted and untracked files included, so a run never waits for a commit. New Swift files join the targets by themselves (the project uses synchronized folders).

---

### Task 1: The seam's text detection and `CaptionTranslationModel`

**Files:**
- Modify: `Marauders-ios/Marauders/Domain/Services/ChatTranslating.swift` (the protocol)
- Modify: `Marauders-ios/Marauders/Data/Services/AppleChatTranslationEngine.swift`
- Modify: `Marauders-ios/Marauders/Data/Services/UITestChatTranslationEngine.swift`
- Modify: `Marauders-ios/MaraudersTests/Support/FakeChatTranslationEngine.swift`
- Create: `Marauders-ios/Marauders/Presentation/Caption/CaptionTranslationModel.swift`
- Test: `Marauders-ios/MaraudersTests/CaptionTranslationModelTests.swift`

**Interfaces:**
- Produces (Domain): `ChatTranslationEngine.status(forText text: String, to targetCode: String) async -> ChatPairStatus`: whether `text` can be translated into the target now, the engine working out the text's language; `.unsupported` when it cannot place the text.
- Produces (Presentation), used by Tasks 2 to 5:

```swift
@MainActor @Observable
final class CaptionTranslationModel {
    enum Result: Equatable {
        case asWritten
        case translated(text: String, fromCode: String?)
        case notTranslated(Reason)
    }
    enum Reason: Equatable {
        case modelsNotInstalled(fromCode: String?)  // nil: the framework found the language itself, so no pair is named
        case failed
    }
    enum Step: Equatable {
        case settled                                  // nothing for a screen to host; read `result`
        case needsHostedSession(sourceCode: String?)  // a screen's session must translate (nil source: detect), then `complete` or `fail`
    }
    init(engine: any ChatTranslationEngine)
    static func standalone() -> CaptionTranslationModel   // an engine that supports nothing: every caption stays as written
    func result(for clip: FeedVideo, target: ListeningLanguage?) -> Result
    func needsPreparing(_ clip: FeedVideo, target: ListeningLanguage?) -> Bool
    func prepare(_ clip: FeedVideo, target: ListeningLanguage?) async -> Step
    func complete(_ clip: FeedVideo, target: ListeningLanguage, text: String, fromCode: String?)
    func fail(_ clip: FeedVideo, target: ListeningLanguage)
    func showsOriginal(_ clip: FeedVideo) -> Bool
    func toggleOriginal(_ clip: FeedVideo)
}
```

- [ ] **Step 1: Teach the fake the new method.** In `FakeChatTranslationEngine`: `var textStatus: ChatPairStatus = .installed`; `struct TextStatusRequest: Equatable { let text: String; let targetCode: String }`; `private(set) var textStatusRequests: [TextStatusRequest] = []`; `func status(forText text: String, to targetCode: String) async -> ChatPairStatus` records the request and returns `textStatus`. It compiles before the protocol has the method.

- [ ] **Step 2: Write the failing tests** in `CaptionTranslationModelTests` (`@MainActor struct`, Swift Testing). The setup, then one test per bullet:

```swift
private static let url = URL(string: "https://cdn.example.com/a.mp4")!
// The recognizer is sure of these three and unsure of "ok" (see CommentTranslationTests).
private static let thai = "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง"
private static let ukrainian = "Привіт! Дякую за підписку."
private static let english = "Hello, how are you doing today my friend?"
private let en = ListeningLanguage.english
private let th = ListeningLanguage.thai
private func makeSUT() -> (CaptionTranslationModel, FakeChatTranslationEngine) {
    let engine = FakeChatTranslationEngine()
    return (CaptionTranslationModel(engine: engine), engine)
}
private func clip(_ caption: String?, id: UUID = UUID(), postedByViewer: Bool? = nil) -> FeedVideo {
    FeedVideo(id: id, streamURL: Self.url, caption: caption, postedByViewer: postedByViewer)
}
```

  In every test below `video` is `clip(...)` with the caption the bullet names, `step` is `await model.prepare(video, target: …)`, and "untouched" means `engine.calls`, `engine.statusRequests` and `engine.textStatusRequests` are all empty.

  - `aCaptionInTheViewersLanguageIsAsWritten`: english caption, target `en`: `needsPreparing == false`, `step == .settled`, `result == .asWritten`, engine untouched.
  - `noListeningLanguageMeansAsWritten`: thai caption, target `nil`: same.
  - `captionsWithNoWordsAreAsWritten`: for each of `nil`, `""`, `"   "`, `"555"`, `"😀🔥"`: `needsPreparing == false`, `step == .settled`, `result == .asWritten`; engine untouched at the end.
  - `aClipTheViewerPostedIsNeverTranslated`: thai caption with `postedByViewer: true`: `needsPreparing == false`, `.asWritten`, engine untouched; the same caption with `postedByViewer: false` has `needsPreparing == true`.
  - `anInstalledPairIsTranslatedByTheEngineAndKept`: thai caption, target `en`: `needsPreparing == true`; after `prepare`: `step == .settled`, `engine.statusRequests == ["th-en"]`, `engine.calls == [.init(items: [ChatTranslationItem(id: video.id, text: Self.thai)], sourceCode: "th", targetCode: "en")]`, `result == .translated(text: "en:" + Self.thai, fromCode: "th")`; then `needsPreparing == false`, and a second `prepare` leaves `engine.calls.count == 1`.
  - `aTranslationIsKeptPerLanguage`: ukrainian caption prepared for `en` and for `th`: `engine.calls.map(\.targetCode) == ["en", "th"]` and both results stay (`"en:…"` and `"th:…"`, `fromCode: "uk"`).
  - `aDifferentCaptionTextDropsTheKeptTranslation`: translate a ukrainian caption; the same id with the thai caption has `result == .asWritten` and `needsPreparing == true`.
  - `aPairWhoseModelsAreMissingIsNotTranslatedAndSaysWhy`: `engine.setStatus(.downloadable, from: "th", to: "en")`: `step == .settled`, `result == .notTranslated(.modelsNotInstalled(fromCode: "th"))`, `engine.calls.isEmpty`.
  - `anUnsupportedPairIsAsWrittenWithNothingKept`: `.unsupported` for the pair: `.settled`, `result == .asWritten`, `engine.calls.isEmpty`.
  - `aMissingModelIsWorkedOutAgainWhenTheCaptionAppearsAgain`: `.downloadable` then `prepare` gives the not-installed result and `needsPreparing == true`; set the pair `.installed`; `prepare` gives `.translated`.
  - `anEngineThatNeedsAHostedSessionLeavesTheTranslationToTheScreen`: `engine.error = .needsHostedSession`: `step == .needsHostedSession(sourceCode: "th")`, `result == .asWritten`; `model.complete(video, target: en, text: "Hello", fromCode: "th")` gives `.translated(text: "Hello", fromCode: "th")` and `needsPreparing == false`.
  - `aRunThatNeverAnsweredLeavesNothingBehind`: after the hosted step above and no `complete` or `fail`: `result == .asWritten`, `needsPreparing == true`, and `prepare` again answers `.needsHostedSession(sourceCode: "th")`.
  - `aSessionFailureIsKeptAsFailedUntilTheNextPrepare`: after `fail(video, target: en)`: `result == .notTranslated(.failed)` and `needsPreparing == true`; with `engine.error = nil`, `prepare` gives `.translated`.
  - `anEngineFailureIsKeptAsFailed`: `engine.error = .failed`: `step == .settled`, `result == .notTranslated(.failed)`.
  - `aSecondAnswerForTheSameCaptionReplacesTheFirst`: two `complete` calls (two screens showing one clip): the second text is the result.
  - `anUnsureCaptionAsksTheFrameworkToDetectItsLanguage`: caption `"ok"`, target `th`, `engine.detectedCode = "en"`: `engine.statusRequests.isEmpty`, `engine.textStatusRequests == [.init(text: "ok", targetCode: "th")]`, `engine.calls == [.init(items: [ChatTranslationItem(id: video.id, text: "ok")], sourceCode: nil, targetCode: "th")]`, `result == .translated(text: "th:ok", fromCode: "en")`.
  - `anUnsureCaptionWhoseModelsAreMissingHasNoPairToName`: `engine.textStatus = .downloadable`: `result == .notTranslated(.modelsNotInstalled(fromCode: nil))`.
  - `anUnsureCaptionTheFrameworkCannotPlaceIsAsWritten`: `engine.textStatus = .unsupported`: `result == .asWritten`, `engine.calls.isEmpty`.
  - `theChoiceToShowTheOriginalIsPerClip`: `showsOriginal` is false for two clips; `toggleOriginal(first)` makes only the first true; a second toggle makes it false again.
  - `aStandaloneModelLeavesEveryCaptionAsWritten`: `CaptionTranslationModel.standalone()` with the thai caption and `en`: `step == .settled`, `result == .asWritten`.

- [ ] **Step 3: Run them and see them fail.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-model.log MaraudersTests/CaptionTranslationModelTests`
  Expected: `verdict: FAIL`, with `cannot find 'CaptionTranslationModel' in scope`.

- [ ] **Step 4: Add the seam method.** In `ChatTranslating.swift` add `func status(forText text: String, to targetCode: String) async -> ChatPairStatus` to `ChatTranslationEngine`, with a doc comment saying it is for a text whose language the recognizer is unsure of. `AppleChatTranslationEngine` answers with `try await LanguageAvailability().status(for: text, to: Locale.Language(identifier: targetCode))` and `.unsupported` when it throws; move the `switch` that maps `LanguageAvailability.Status` to `ChatPairStatus` into one `private static func pairStatus(_:)` that both status methods use. `UITestChatTranslationEngine` answers `.installed`.

- [ ] **Step 5: Implement `CaptionTranslationModel`** exactly to the signatures above. State: results kept in a dictionary keyed by clip id and target code, the caption's trimmed text stored beside each (the trimmed text is what is detected, translated and compared), and a `Set<UUID>` of clips whose original the viewer chose. `result(for:target:)` is `.asWritten` for no target, no entry, or an entry made for another text. `needsPreparing` is false when the target is nil, the caption is nil, blank or without a visible character (`CommentRules.hasVisibleCharacter`), `clip.postedByViewer == true`, a `.translated` entry exists for this text, or `CommentTranslation.source(forText:declaredLanguage: nil, target:)` is nil; true otherwise. `prepare`:
  1. returns `.settled` unless `needsPreparing`;
  2. drops the entry for the clip and target (only a translated result is final, so anything else is worked out again);
  3. for `.known(code)` asks `engine.status(from:to:)` with the base code (`ListeningLanguage(identifier: code)?.code ?? code`); for `.detectedByTranslation` asks `engine.status(forText:to:)` and has no source code;
  4. `.unsupported` returns `.settled`, keeping nothing; `.downloadable` keeps `.notTranslated(.modelsNotInstalled(fromCode: sourceCode))`; `.installed` calls `engine.translate([ChatTranslationItem(id: clip.id, text: caption)], from: sourceCode, to: target.code)` and keeps `.translated(text:, fromCode: outcome.sourceCode ?? sourceCode)`. A thrown `ChatTranslationEngineError.needsHostedSession` returns `.needsHostedSession(sourceCode:)` and keeps nothing; any other error, or an answer without the clip's outcome, keeps `.notTranslated(.failed)` and logs `AppLog.warning("caption", …)`.
  `complete` and `fail` keep `.translated` and `.notTranslated(.failed)`. `standalone()` builds the model over a private engine in the same file that answers `.unsupported` to both status methods and throws `.failed` from `translate`.

- [ ] **Step 6: Run the new suite and the chat's.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-model.log MaraudersTests/CaptionTranslationModelTests MaraudersTests/ChatTranslationModelTests MaraudersTests/UITestChatRepositoryTests`
  Expected: `verdict: PASS` (the fake changed, so the chat suites run too).

- [ ] **Step 7: Static checks** on the six Swift files above (`swift-format lint --strict`, `check-layers.sh --strict`).

- [ ] **Step 8: Commit (on the owner's word).** `git add` the six files and commit `Add the caption translation model and a text-detecting status on the translation seam`.

---

### Task 2: `CaptionDisplay` and the three strings

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Caption/CaptionDisplay.swift`
- Modify: `Marauders-ios/Marauders/Resources/Localizable.xcstrings`
- Test: `Marauders-ios/MaraudersTests/CaptionDisplayTests.swift`

**Interfaces:**
- Consumes: `CaptionTranslationModel.Result` (Task 1).
- Produces:

```swift
struct CaptionDisplay: Equatable {
    enum Note: Equatable {
        case translating
        case translated(fromCode: String?)          // sentence + "Show original"
        case showTranslation                         // only the "Show translation" button
        case modelsNotInstalled(fromCode: String?)   // sentence + "Download"
        case failed                                  // sentence + "Try Again"
        var sentence: String? { get }
        var buttonTitle: String? { get }
    }
    let text: String
    let note: Note?
    static func make(caption: String, result: CaptionTranslationModel.Result, showsOriginal: Bool, isRunning: Bool) -> CaptionDisplay
}
```

- [ ] **Step 1: Write the failing tests** in `CaptionDisplayTests` (`@MainActor struct`; `caption = "สวัสดีครับ"`; a helper `make(_ result:, showsOriginal: = false, isRunning: = false)`):
  - `aCaptionAsWrittenShowsItsTextAndNoNote`: `make(.asWritten) == CaptionDisplay(text: caption, note: nil)`.
  - `aTranslationShowsTheTranslatedTextAndSaysFromWhere`: `make(.translated(text: "Hello", fromCode: "th")) == CaptionDisplay(text: "Hello", note: .translated(fromCode: "th"))`.
  - `showingTheOriginalKeepsOnlyTheWayBack`: the same result with `showsOriginal: true` gives `CaptionDisplay(text: caption, note: .showTranslation)`.
  - `whileItTranslatesTheOriginalShowsWithASpinner`: `.asWritten` with `isRunning: true` gives `(caption, .translating)`.
  - `aTranslationAlreadyKeptWinsOverTheRunningFlag`: a translated result with `isRunning: true` still shows the translation.
  - `aMissingModelShowsTheOriginalAndTheDownload`: `.notTranslated(.modelsNotInstalled(fromCode: "th"))` gives `(caption, .modelsNotInstalled(fromCode: "th"))`.
  - `aFailureShowsTheOriginalAndTryAgain`, and `aRetryRunningReplacesTheFailureWithTheSpinner` (`.failed` with `isRunning: true` gives `.translating`).
  - `theNoteSentences`, each compared with `String(localized:)` of its key, as `ChatRowDisplayTests` does, so a simulator set to another language cannot turn them red: `.translated(fromCode: "th").sentence == String(localized: "Translated on this iPhone from \(ListeningLanguage.thai.displayName())")`; `.translated(fromCode: nil)` is "Translated on this iPhone", `.modelsNotInstalled(fromCode: nil)` is "Not translated: the language models aren't installed.", `.failed` is "Couldn't translate this caption."; and `nil` for `.translating` and `.showTranslation`.
  - `theNoteButtons` (through `String(localized:)` too): `.translated(fromCode: nil).buttonTitle == "Show original"`, `.showTranslation` is `"Show translation"`, `.modelsNotInstalled(fromCode: nil)` is `"Download"`, `.failed` is `"Try Again"`, `.translating` is `nil`.

- [ ] **Step 2: Run them and see them fail.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-display.log MaraudersTests/CaptionDisplayTests`
  Expected: `verdict: FAIL`, `cannot find 'CaptionDisplay' in scope`.

- [ ] **Step 3: Implement `CaptionDisplay`.** `make` decides in this order: a translated result shows the translation with `.translated(fromCode:)`, or the original with `.showTranslation` when `showsOriginal`; else `isRunning` gives `(caption, .translating)`; else `.notTranslated(.modelsNotInstalled(let code))` gives `(caption, .modelsNotInstalled(fromCode: code))`; `.notTranslated(.failed)` gives `(caption, .failed)`; `.asWritten` gives `(caption, nil)`. The sentences are `String(localized:)` with the keys the chat already has ("Translated on this iPhone from \(name)", "Translated on this iPhone", "Not translated: the language models aren't installed.") plus the new "Couldn't translate this caption."; the button titles are "Show original", "Show translation", "Download", "Try Again". The language name is `ListeningLanguage(identifier: code)?.displayName() ?? ListeningLanguage.interfaceLocale.localizedString(forIdentifier: code) ?? code`, as `ChatRowDisplay.Caption` does (a third copy; extracting it would touch the shipped chat).

- [ ] **Step 4: Add the three catalog entries with their Thai.** In `Localizable.xcstrings`, at their place in key order, in the layout of the neighbouring entries (the `"Try Again"` entry is the model: `"localizations" : { "th" : { "stringUnit" : { "state" : "translated", "value" : "…" } } }`): "Show original" = ดูต้นฉบับ, "Show translation" = ดูคำแปล, "Couldn't translate this caption." = แปลคำบรรยายนี้ไม่สำเร็จ. Or run `xcstringstool sync` as `ARCHITECTURE.md` ("Adding a text") describes and fill in the Thai.

- [ ] **Step 5: Run the display tests and the catalog guards.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-display.log MaraudersTests/CaptionDisplayTests MaraudersTests/LocalizationCatalogTests`
  Expected: `verdict: PASS`. (`LocalizationCatalogTests` is red between Steps 3 and 4: that is its job.)

- [ ] **Step 6: Static checks** on `CaptionDisplay.swift` and the catalog (`git diff --check`; `find-plain-strings.py` unchanged).

- [ ] **Step 7: Commit (on the owner's word).** `Add CaptionDisplay and the three texts of the caption note`.

---

### Task 3: The UI-test fixtures

**Files:**
- Modify: `Marauders-ios/Marauders/Data/Repositories/UITestFeedRepository.swift`
- Modify: `Marauders-ios/Marauders/Data/Services/UITestChatTranslationEngine.swift`
- Test: `Marauders-ios/MaraudersTests/UITestCaptionFixtureTests.swift`

**Interfaces:**
- Produces: `UITestFeedRepository.foreignCaption` = `"ตลาดเช้าที่เชียงใหม่ อร่อยมากเลย"`; `UITestFeedRepository.longForeignCaption` = `String(repeating: foreignCaption + " ", count: 8) + "จบ"`; `UITestFeedRepository.init(mode:includesPhotoPost:arguments: [String] = ProcessInfo.processInfo.arguments)`; the launch argument `UITEST_FOREIGN_CAPTION`, which makes every mock clip's caption `foreignCaption`, or `longForeignCaption` together with `UITEST_LONG_CAPTION`; `UITEST_NO_CAPTION` still wins. The UI-test engine translates `foreignCaption` to `"Morning market in Chiang Mai, so delicious."` from `th`; any other text keeps coming back as `"Translated: <text>"`.

- [ ] **Step 1: Write the failing tests** in `UITestCaptionFixtureTests` (`@MainActor struct`; a helper `captions(_ arguments: [String]) async throws -> [String?]` that fetches `UITestFeedRepository(mode: .mockPopulated, arguments: arguments).fetchFeed(limit: 10, cursor: nil).items.map(\.caption)`):
  - `theForeignFlagGivesTheClipAThaiCaption`: `["UITEST_FOREIGN_CAPTION"]` gives `[UITestFeedRepository.foreignCaption]`.
  - `theForeignFlagWithTheLongFlagGivesTheLongThaiCaption`: `[longForeignCaption]`, and `longForeignCaption.count <= 500`.
  - `noCaptionStillWins`: `["UITEST_FOREIGN_CAPTION", "UITEST_NO_CAPTION"]` gives `[nil]`.
  - `withoutTheFlagsTheClipKeepsItsOwnCaption`: `[]` gives `["UI test clip"]`.
  - `theEnglishViewerIsOfferedATranslationOfBothThaiCaptions`: `CommentTranslation.source(forText: …, declaredLanguage: nil, target: .english) == .known("th")` for both constants (this guards the recognizer's confidence on the fixture text).
  - `theUITestEngineTranslatesTheForeignCaptionToAFixedEnglishText`: `UITestChatTranslationEngine().translate([ChatTranslationItem(id: id, text: foreignCaption)], from: "th", to: "en")` equals `[ChatTranslationOutcome(id: id, text: "Morning market in Chiang Mai, so delicious.", sourceCode: "th")]`.

- [ ] **Step 2: Run them and see them fail.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-fixture.log MaraudersTests/UITestCaptionFixtureTests`
  Expected: `verdict: FAIL` (no `foreignCaption`, no `arguments:` parameter).

- [ ] **Step 3: Implement.** In `UITestFeedRepository` store `arguments` (a new last parameter with the default above) and make `fixtureCaption` read it instead of `ProcessInfo.processInfo.arguments`: `UITEST_NO_CAPTION` first; then, with `UITEST_FOREIGN_CAPTION`, `longForeignCaption` when `UITEST_LONG_CAPTION` is given and `foreignCaption` otherwise; then `UITEST_LONG_CAPTION`; else the clip's own caption. Update the doc comment of `fixtureCaption`. The other reads of `ProcessInfo.processInfo.arguments` in that file stay. Add the pair to `UITestChatTranslationEngine.seeded` (`[String: (text: String, sourceCode: String)]`): `UITestFeedRepository.foreignCaption: ("Morning market in Chiang Mai, so delicious.", "th")`. Both files are allowlisted for the plain-strings scan (`Scripts/plain-strings-allowlist.txt`), so the new English text needs no entry.

- [ ] **Step 4: Run the suite and its neighbours.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-fixture.log MaraudersTests/UITestCaptionFixtureTests MaraudersTests/UITestPhotoFixtureTests MaraudersTests/UITestChatRepositoryTests`
  Expected: `verdict: PASS`.

- [ ] **Step 5: Static checks** on the three files.

- [ ] **Step 6: Commit (on the owner's word).** `Add UITEST_FOREIGN_CAPTION: a Thai caption with a fixed English translation for UI tests`.

---

### Task 4: The feed shows the translation

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Caption/CaptionTranslationEnvironment.swift`
- Create: `Marauders-ios/Marauders/Presentation/Caption/TranslatedCaption.swift`
- Create: `Marauders-ios/Marauders/Presentation/Caption/CaptionTranslationNote.swift`
- Modify: `Marauders-ios/Marauders/Composition/AppDependencyContainer.swift`
- Modify: `Marauders-ios/Marauders/Presentation/Main/ContentView.swift`
- Modify: `Marauders-ios/Marauders/Presentation/Feed/Playback/FeedClipCaptionOverlay.swift`
- Test: `Marauders-ios/MaraudersUITests/MaraudersUITests.swift`

**Interfaces:**
- Consumes: Tasks 1 to 3; `ChatTranslationConfiguration.next(after:source:target:)`; `installedValue(_:forKey:fallback:)`; `\.listeningLanguageStore`.
- Produces (used by Task 5):

```swift
extension EnvironmentValues { @Entry var captionTranslation: CaptionTranslationModel? = nil }

struct CaptionTranslationActions { let toggleOriginal: () -> Void; let download: () -> Void; let retry: () -> Void }

/// Draws `clip`'s caption as this viewer reads it. `content` gets what to show and what the note's buttons do.
struct TranslatedCaption<Content: View>: View {
    init(clip: FeedVideo, @ViewBuilder content: @escaping (CaptionDisplay, CaptionTranslationActions) -> Content)
}

struct CaptionTranslationNote: View {
    init(note: CaptionDisplay.Note, actions: CaptionTranslationActions)
}
```

  Accessibility identifiers: the note's sentence `caption.note`; the spinner `caption.translating`; the button of `.translated` and `.showTranslation` `caption.toggle`; `caption.download`; `caption.retry`. The caption text keeps `feed.caption`.

- [ ] **Step 1: Write the failing UI tests** in `MaraudersUITests` (main class), beside `testTheClipPlayerShowsItsCaption`. Constants: `foreignCaption = "ตลาดเช้าที่เชียงใหม่ อร่อยมากเลย"`, `foreignCaptionInEnglish = "Morning market in Chiang Mai, so delicious."`. Every launch uses `launchApp(extraArguments:)`; the UI-test viewer reads English.
  - `testAForeignCaptionShowsTranslatedInTheFeedWithItsNote`: `["UITEST_FOREIGN_CAPTION"]`; `feed.caption` exists and `waitUntilLabel(caption, is: foreignCaptionInEnglish)`; `caption.note` has the label `Translated on this iPhone from Thai`; `caption.toggle` has the label `Show original`.
  - `testShowOriginalAndShowTranslationSwapTheFeedCaption`: tap `caption.toggle`: the caption's label becomes `foreignCaption`, the toggle's `Show translation`, and `caption.note` goes (`waitUntilGone`); tap it again: the translation and the note are back.
  - `testACaptionInTheViewersLanguageHasNoNoteAndNoSpinner`: plain `launchApp()`: `feed.caption` exists; `caption.note`, `caption.toggle` and `caption.translating` (`app.descendants(matching: .any)`) do not appear within 3 s.

- [ ] **Step 2: Run them and see them fail.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-feed-ui.log MaraudersUITests/MaraudersUITests/testAForeignCaptionShowsTranslatedInTheFeedWithItsNote MaraudersUITests/MaraudersUITests/testShowOriginalAndShowTranslationSwapTheFeedCaption MaraudersUITests/MaraudersUITests/testACaptionInTheViewersLanguageHasNoNoteAndNoSpinner`
  Expected: `verdict: FAIL`; the first two cannot find `caption.note`; the third passes already, and stays as the control.

- [ ] **Step 3: Wire the model.** `CaptionTranslationEnvironment.swift` holds the `@Entry`. In `AppDependencyContainer` add the stored property `let captionTranslation: CaptionTranslationModel` (a doc comment says `ContentView` puts it in the environment) and assign it in `init` right after `chatTranslation` is built (line ~385, whose comment says why UI tests get an engine of their own): `let captionEngine: any ChatTranslationEngine = AppRuntimeConfiguration.isUITesting ? UITestChatTranslationEngine() : AppleChatTranslationEngine()`, then `captionTranslation = CaptionTranslationModel(engine: captionEngine)`. In `ContentView` (line ~260), next to `.environment(\.listeningLanguageStore, …)`, add `.environment(\.captionTranslation, container.captionTranslation)`.

- [ ] **Step 4: Implement `TranslatedCaption`.** It reads the model through `installedValue(…, forKey: "\\.captionTranslation") { CaptionTranslationModel.standalone() }` and the language from the listening store (`installedValue` with `.standalone()`, as `VideoFeedView.listening` does): `target = listening.effective`. State: `isRunning`, `configuration: TranslationSession.Configuration?`, and the run the session should do now (kind `translate` or `download`, source code, a token). Behaviour:
  - `body` builds `CaptionDisplay.make(caption: <trimmed caption or "">, result: model.result(for: clip, target: target), showsOriginal: model.showsOriginal(clip), isRunning: isRunning)` and calls `content(display, actions)`.
  - `.task(id:)` keyed by clip id, target code and caption text runs `prepare()`: with `model.needsPreparing` false it sets `isRunning = false` and returns; otherwise `isRunning = true`, `let step = await model.prepare(…)`, and `.settled` sets `isRunning = false` while `.needsHostedSession(source)` starts a `translate` run.
  - Starting a run sets the configuration with `ChatTranslationConfiguration.next(after: configuration, source: source.map(Locale.Language.init(identifier:)), target: Locale.Language(identifier: target.code))`.
  - `.translationTask(configuration)` runs the current run once. `translate`: `session.translate(caption)`, then `model.complete(clip, target:, text: response.targetText, fromCode: response.sourceLanguage.languageCode?.identifier ?? source)` and `isRunning = false`. `download`: `session.prepareTranslation()`, then `prepare()` again whatever came of it (an error is only logged): the status says whether the models arrived, so a viewer who dismissed Apple's sheet is back at the Download note, not at a failure. For `translate`, an error that is not this task's own cancellation calls `model.fail`, sets `isRunning = false` and logs `AppLog.warning("caption", …)`; a cancelled run answers nothing (the state is the view's own and goes with it).
  - Actions: `toggleOriginal` is `model.toggleOriginal(clip)`; `retry` runs `prepare()` again; `download` reads `.notTranslated(.modelsNotInstalled(fromCode: code))` from the model and starts a `download` run with that source, or a `translate` run with no source when `code` is nil, setting `isRunning = true`.
  - Use `@preconcurrency import Translation`, as `ChatTranslationHost` does.

- [ ] **Step 5: Implement `CaptionTranslationNote`.** `.translating` is a small `ProgressView` (white tint, `caption.translating`). The other notes are the sentence (`caption.note`; none for `.showTranslation`) and a plain-style button with the note's `buttonTitle`: `.caption.weight(.semibold)`, at least 44 pt tall, the shape inside the label so it takes the touch. Sentence and button sit in one `ViewThatFits(in: .horizontal)` row that stacks at large text sizes, as the chat's `ChatMessageRow.reason` does. Text is white with the shadow the caption overlay uses (`.black.opacity(0.3)`, radius 2, y 1), `.caption`, `fixedSize(horizontal: false, vertical: true)`.

- [ ] **Step 6: Wire the overlay.** In `FeedClipCaptionOverlay` wrap the body's `VStack` in `TranslatedCaption(clip: clip) { display, actions in … }`: the caption drawn is `Self.cleaned(display.text)`, and when `display.note` is set `CaptionTranslationNote(note:actions:)` goes directly under the caption block and above the "more" / "less" toggle. Everything else (the padding, the frame, the clamp's measurements, `isOpen`) stays. Update the type's doc comment: the caption is the viewer's language when it was translated.

- [ ] **Step 7: Run the three tests and the control.**
  Run: the command of Step 2 plus `MaraudersUITests/MaraudersAccessibilityUITests/testMoreOpensTheWholeCaptionAndLessClosesIt` and `MaraudersUITests/MaraudersAccessibilityUITests/testAClipWithoutACaptionKeepsTheRailOnTheRight`.
  Expected: `verdict: PASS`.

- [ ] **Step 8: Static checks** on the six Swift files and the UI test file.

- [ ] **Step 9: Commit (on the owner's word).** `Translate the feed's caption on the viewer's iPhone`.

---

### Task 5: The full-screen player shows it too

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Common/ClipPlayerView.swift` (the caption in `bottomBar`, today an `if let caption = clip.caption, …` around a `Text`)
- Test: `Marauders-ios/MaraudersUITests/MaraudersUITests.swift`

**Interfaces:**
- Consumes: `TranslatedCaption`, `CaptionTranslationNote` (Task 4).

- [ ] **Step 1: Write the failing UI tests** (main class; constants as in Task 4; `openMapPlayer(app)` opens the map's player):
  - `testTheClipPlayerShowsAForeignCaptionTranslatedWithItsNote`: `["UITEST_FOREIGN_CAPTION"]`; after `clip.playInFeed` appears, `app.staticTexts[foreignCaptionInEnglish]` exists, `caption.note` reads `Translated on this iPhone from Thai`, `caption.toggle` reads `Show original`.
  - `testTheOriginalCaptionChosenOnThePlayerStaysChosenWhenItOpensAgain`: open the player, tap `caption.toggle`, wait for `app.staticTexts[foreignCaption]`; tap `clip.closeVideo` and `playerClosed(app)` is true; `openMapPlayer(app)` again: `app.staticTexts[foreignCaption]` is shown and `caption.toggle` reads `Show translation`.
  - The existing `testTheClipPlayerShowsItsCaption` ("UI test clip", English) is the control.

- [ ] **Step 2: Run them and see them fail.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-player-ui.log MaraudersUITests/MaraudersUITests/testTheClipPlayerShowsAForeignCaptionTranslatedWithItsNote MaraudersUITests/MaraudersUITests/testTheOriginalCaptionChosenOnThePlayerStaysChosenWhenItOpensAgain`
  Expected: `verdict: FAIL` (no `caption.note` on the player).

- [ ] **Step 3: Wire the player.** Replace the caption block with `TranslatedCaption(clip: clip) { display, actions in … }` holding a small `VStack(alignment: .leading, spacing: 4)`: the caption `Text(display.text)` (when it is not blank), in the style it has now (`.subheadline`, white, and no identifier: `testTheClipPlayerShowsItsCaption` finds the text by its label, which an identifier would hide), and `CaptionTranslationNote(note:actions:)` under it when `display.note` is set. The container is its own subview, so the player's own dubbing `.translationTask` is untouched. If the map's pin clip does not take `UITEST_FOREIGN_CAPTION` (it should: the map reads the same repository), give its fixture the flag.

- [ ] **Step 4: Run the new tests and the control.**
  Run: the command of Step 2 plus `MaraudersUITests/MaraudersUITests/testTheClipPlayerShowsItsCaption`.
  Expected: `verdict: PASS`.

- [ ] **Step 5: Static checks** on `ClipPlayerView.swift` and the UI test file.

- [ ] **Step 6: Commit (on the owner's word).** `Translate the full-screen player's caption too`.

---

### Task 6: Long captions, the largest text size and Thai

**Files:**
- Modify: `Marauders-ios/MaraudersUITests/MaraudersAccessibilityUITests.swift`
- Modify: `Marauders-ios/MaraudersUITests/MaraudersThaiUITests.swift`
- Modify, as the tests demand: `FeedClipCaptionOverlay.swift`, `ClipPlayerView.swift`, `CaptionTranslationNote.swift`

**Interfaces:**
- Consumes: Tasks 3 to 5; the helpers `launch(_:textSize:)` and `assertTheCaptionIsClearOfTheRail` of the accessibility class; `launchInThai(extraArguments:)` of the Thai class. In the accessibility class, `Self.largestText` is the largest size.

- [ ] **Step 1: Write the tests.**
  - `MaraudersAccessibilityUITests.testATranslatedLongCaptionStaysLeftOfTheRail`: `assertTheCaptionIsClearOfTheRail(launch(["UITEST_FOREIGN_CAPTION", "UITEST_LONG_CAPTION"]), endsWith: "จบ")`, where the helper gets the new parameter `endsWith suffix: String = "The end."` in place of its hard-coded suffix (the translated label ends in the original's last word, because the UI-test engine only prefixes it with `Translated: `). Then: wait for `caption.note` (it exists only once the translation has landed); `feed.caption`'s label starts with `Translated: `; `caption.note` and `caption.toggle` end left of the rail (`railButtons(app)`); `feed.captionToggle` reads `more`.
  - `testAnOpenTranslatedCaptionSwapsToTheOriginalAndStaysOpen` (Review Focus 4 and 5): tap `feed.captionToggle` (it reads `less`), then `caption.toggle`: the caption's label no longer starts with `Translated: ` and `feed.captionToggle` still reads `less`; tap `caption.toggle` again: the translation is back.
  - `testATranslatedLongCaptionStaysLeftOfTheRailAtTheLargestTextSize`: the first test with `textSize: Self.largestText`, plus `caption.toggle` is hittable (`waitUntilHittable`) and `railButtons(app)` is not empty.
  - `testAForeignCaptionOnTheMapsPlayerKeepsEveryButtonReachableAtTheLargestTextSize`: move the body of `testEveryButtonOfTheMapsPlayerCanBeReachedAtTheLargestTextSize` into `private func assertEveryButtonOfTheMapsPlayerIsReachable(flags: [String], beforeScrolling: (XCUIApplication) -> Void = { _ in })`, the closure running once Close is hittable and before the swipes. The old test calls it with `["UITEST_LONG_CAPTION"]`. The new one passes `["UITEST_LONG_CAPTION", "UITEST_FOREIGN_CAPTION"]` and a closure that waits for `caption.toggle`, checks it is inside the window and hittable, taps it and sees its label become `Show translation`, then taps it back to `Show original`; the rest of the helper (Play in Feed reached, Close kept) is the same.
  - `MaraudersThaiUITests.testTheTranslationNoteIsThaiAndKeepsClearOfTheRailAtTheLargestTextSize`: `launchInThai(extraArguments: ["UITEST_FOREIGN_CAPTION", "UITEST_LONG_CAPTION", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])`; `caption.note` and `caption.toggle` exist, both labels contain a Thai character (`hasThaiCharacter`, as the other Thai tests use it), the note ends left of the rail (as `testTheCaptionKeepsClearOfTheRailInThaiAtTheLargestTextSize` measures the caption), and tapping the toggle changes its label (`waitUntilLabel(of:isNot:)` of that class), still Thai. The UI-test viewer reads English even when the app is Thai (the store is fixed to `en-US`, `th-TH`), so the Thai caption is translated in this class too.

- [ ] **Step 2: Run them, with the old caption layout tests as controls.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-layout-ui.log` with the ids of the five new tests and of these controls, each as `MaraudersUITests/<Class>/<test>`: in `MaraudersAccessibilityUITests` `testALongCaptionStaysLeftOfTheRail`, `testALongCaptionStaysLeftOfTheRailAtTheLargestTextSize`, `testMoreOpensTheWholeCaptionAndLessClosesIt`, `testAnOpenedCaptionStaysInTheLowerPartAndScrollsAtTheLargestTextSize`, `testAShortCaptionHasNoMoreButton`, `testAClipWithoutACaptionKeepsTheRailOnTheRight` and `testEveryButtonOfTheMapsPlayerCanBeReachedAtTheLargestTextSize`; in `MaraudersThaiUITests` `testTheCaptionKeepsClearOfTheRailInThaiAtTheLargestTextSize`.
  Expected: the new tests may be red at first; read why. If the note pushes the rail, the "more" button or a player button off screen, or runs under the rail, change the layout of the note or of the container it sits in (the tests' thresholds stay) and run again until `verdict: PASS`. The two whole classes run once, in Task 7.

- [ ] **Step 3: Static checks** on the changed files.

- [ ] **Step 4: Commit (on the owner's word).** `Keep the caption note on screen with long captions, the largest text size and Thai`.

---

### Task 7: Docs, counts and the last whole run

**Files:**
- Create: `docs/adr/021-caption-translation.md`
- Modify: `docs/adr/README.md` (one row), `ARCHITECTURE.md`, `README.md`

- [ ] **Step 1: Write ADR-021** in the style of ADR-019 and ADR-020 (Status, Context, Decision, Alternatives, Consequences, Not checked). Context: the owner's request and the on-device rule. Decision: each viewer's iPhone translates, into the Listening language, automatically for an installed pair, never a sheet by itself. The alternatives are the two dropped approaches of the spec. Known limits: the Simulator cannot translate and no automated test runs Apple's engine; a short caption of unsure language goes through the framework's detection; "Show original" is per clip and in memory; two hosted sessions on the player (dubbing and caption) are not proven on a device; map search matches the original text; the Download and Try Again notes are unit-tested as values and no UI test draws them, because the UI-test engine always answers installed (the chat's are the same). Not checked: a real translation on a phone, the download sheet from the feed and the player, VoiceOver by hand, a TestFlight build. Add the index row in `docs/adr/README.md`: `| [021](021-caption-translation.md) | Captions are translated on each viewer's iPhone, into the Listening language |`.

- [ ] **Step 2: Edit `ARCHITECTURE.md`.** The `VideoFeedView` row (the `FeedClipCaptionOverlay` sentence: the caption is the viewer's language when translated, with the note under it); the `ClipPlayerView` description and the bullet about what is hidden (the caption shows translated too); a short caption-translation bullet next to the chat's translation (model, display, container, the seam's new method, the hosting rules, ADR-021); the table of UI-test arguments (a row for `UITEST_FOREIGN_CAPTION`, with how it combines with `UITEST_LONG_CAPTION` and `UITEST_NO_CAPTION`); the accessibility bullet that names the caption's layout rules (the note stays left of the rail and its buttons are at least 44 pt).

- [ ] **Step 3: Edit `README.md`.** The feed row of the feature table: one clause (in Thai, as the row is) saying the caption of a clip is translated on the viewer's iPhone into the Listening language when it is in another one, with a way back to the original.

- [ ] **Step 4: The whole unit target.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-unit-whole.log MaraudersTests`
  Expected: `verdict: PASS`, or one red that is the known `itMakesNoCallToTheWorker` and passes alone (run `MaraudersTests/AuthViewModelAccountDeletionTests` to show it). Write down the test and suite counts from the log's `Test run with N tests in M suites`.

- [ ] **Step 5: The UI tests that touch captions and the player.**
  Run: `bash .superpowers/test-scripts/run-checked.sh caption-ui-final.log MaraudersUITests/MaraudersAccessibilityUITests MaraudersUITests/MaraudersThaiUITests` and the main class's tests whose names contain `Caption` or `ClipPlayer` or `Player` (name them as ids).
  Expected: `verdict: PASS`. Do not run the whole main class unless the owner asks (it takes about 50 minutes and carries the known red).

- [ ] **Step 6: Look at it.** The runs built the app at `$SCRATCH/DerivedData-sim/Build/Products/Debug-iphonesimulator/Marauders.app`. On the simulator of your own (boot it if it is off): `xcrun simctl install $SIM_UDID <that .app>`, then `xcrun simctl launch $SIM_UDID com.somsak.Marauders UITEST UITEST_FOREIGN_CAPTION` (what follows the bundle id is the launch arguments), wait for the translation, `xcrun simctl io $SIM_UDID screenshot $SCRATCH/caption-feed.png`, and read the picture: the note sits under the caption, is legible over the clip and is clear of the rail. Repeat with `UITEST_LONG_CAPTION` added, with the caption opened, at `xcrun simctl ui $SIM_UDID content_size accessibility-extra-extra-extra-large`, and on the Map tab's player. (`look.sh` in that folder is for the owner's iPhone 17: do not use it.) Report what the pictures show; a look is not a test.

- [ ] **Step 7: Record the counts.** Put the whole-target counts of Step 4 and the UI results of Step 5 in the body of the last commit's message, as `01e0303` did. The records in `ARCHITECTURE.md` (the unit and UI lines, `487d6d3`, 2026-12-11) and in ADR-020 are dated and stay as they are; say in the report that they are older than this change.

- [ ] **Step 8: The last checks.** `swift-format lint --strict` on every changed Swift file (`git diff --name-only` and `git ls-files --others --exclude-standard`, filtered to `.swift`), `bash Marauders-ios/Scripts/check-layers.sh --strict`, `git diff --check` (ADR-020's two trailing spaces on line 3 are intentional and not part of this diff), `python3 Marauders-ios/Scripts/find-plain-strings.py` (unchanged), and `npm --prefix backend test` (it reads README and ARCHITECTURE).
  Expected: every command exits 0, except the scan, which exits 1 with the same five lines as at HEAD.

- [ ] **Step 9: Clean up.** `xcrun simctl delete $SIM_UDID`; the iPhone 17 and the two stashes stay untouched; `.superpowers/` and the untracked spec and plans stay uncommitted.

- [ ] **Step 10: Commit (on the owner's word).** `docs: ADR-021 and the docs say captions are translated on the viewer's iPhone`.

---

## Self-review

- **Spec coverage:** Design 1 to 5 and the model's five steps: Tasks 1, 4, 5. The note's four states and the show-original rule: Tasks 2 and 4. Both screens: Tasks 4 and 5. The UI-test seed and the launch argument: Task 3. Strings and Thai: Task 2. Layout, the largest size and Thai: Task 6. ADR, ARCHITECTURE and README, a look at the screens, and the counts for the commit message: Task 7. The calls the builder made are in the tasks they belong to (own clip, silent unsupported pair, unsure captions, per-clip original, one session per screen, the seam method, the ADR). Not checked on a phone: stated in the ADR and the final report.
- **Names:** `CaptionTranslationModel`, `Result`, `Reason`, `Step`, `needsPreparing`, `prepare`, `complete`, `fail`, `showsOriginal`, `toggleOriginal`, `standalone`; `CaptionDisplay`, `Note`, `make`, `sentence`, `buttonTitle`; `TranslatedCaption`, `CaptionTranslationActions`, `CaptionTranslationNote`; `captionTranslation` (environment); `foreignCaption`, `longForeignCaption`, `UITEST_FOREIGN_CAPTION`; identifiers `caption.note`, `caption.toggle`, `caption.download`, `caption.retry`, `caption.translating` (and the feed's existing `feed.caption`, `feed.captionToggle`): the same in every task that names them.
