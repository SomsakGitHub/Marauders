# Captions are translated into the viewer's language (design)

**Date:** 2026-12-12  
**Size:** a small change: the app only (one model, one hosting modifier, one note view, two screens, one method on an existing seam), its tests, three Thai strings, an ADR and the docs. No Worker change, no migration, no deploy.  
**Status:** approved by the owner on 2026-12-12 ("ใช้") to the design as put to him in the conversation: points 1 to 5 of *Design* and the *Approaches*. This document writes it down and adds the calls in *Calls the builder made*, which he has not seen. No reviewer read it (a small change). Shipped since: built as `docs/superpowers/plans/2026-12-12-caption-translation.md` says and committed as `8d220f4` on 2026-12-12 (pushed the same day); the record is `docs/adr/021-caption-translation.md`. App only, so there was no Worker deploy and no migration.

## Intent

The owner wrote "caption แปลภาษาเป็นภาษาที่ตัวเองเข้าใจ" (captions translated into the language one understands) on 2026-12-12, the day the captions came back. He gave no further reason. The project gives it: the app exists so that people who share no language still understand each other (chat and comments already translate on the reader's iPhone; the real pair is Thai and Russian). A caption is the one text an author writes for every viewer, and it is still shown exactly as typed.

Success: a viewer opens a clip whose caption is in another language than the one they read in, and reads it in theirs, with a small note that it was translated and one tap to see the original. That holds in the feed and on the full-screen player. A caption already in the viewer's language looks and behaves exactly as it does today.

## What is there today

- The Worker stores the caption as typed (500 characters at most, `parseUploadCaption`), with no language beside it, and returns it with the feed. Nothing translates it.
- Two views draw it: `FeedClipCaptionOverlay` (one for the current clip, re-created for each clip by `.id(video.id)`) and the caption line in the bottom bar of `ClipPlayerView`, which the feed's audio route, the map, the profile and a public profile open. The photo viewer draws none. Map search (`MapClipSearch`) matches the original text.
- Comments and chat translate on the reader's iPhone with Apple Translation, and the Worker keeps only the original: the owner's rule is that all AI and translation stay on the device. A caption can reuse what they share: `CommentTranslation.source(forText:declaredLanguage:target:)` (is the text in another language, and which), the `ChatTranslationEngine` seam with its Apple and UI-test implementations (a pair is installed, downloadable or unsupported), `ChatTranslationConfiguration.next`, and the texts "Translated on this iPhone from %@", "Not translated: the language models aren't installed.", "Download" and "Try Again", all of which have Thai.
- The app has three "language I read in" settings: the Listening language (Settings, dubbing, and the default of the chat's "Reading in"), the iPhone's region (comments) and the chat's own.
- Apple Translation does not translate in this app without a view that hosts a session (`AppleChatTranslationEngine.translate` throws `needsHostedSession`; a view-less session was never proven on a phone). A pair whose models are not installed makes the system show its download sheet, and the Simulator cannot translate at all (`LanguageAvailability` answers unsupported there).

## Goals, non-goals, anti-goals

**Goals**
- The caption in the feed and on the full-screen player shows in the viewer's Listening language when it is written in another one and the iPhone can translate that pair now. A note says so and names the language it came from; a tap shows the original, and a tap again the translation.
- A pair whose models are not installed shows the original and says why, with a Download button. Only that tap opens Apple's sheet.
- It works for a guest too: a caption is public and the translation needs no account.

**Non-goals**
- Any Worker, migration, shared cache or server-side translation; translated map search; translating anything else (a bio, a handle, a place name); a Settings switch or a caption language of its own; remembering the choice between launches; the photo viewer (it draws no caption).
- Renaming the `Chat…` seam types (`ChatTranslationEngine`, `ChatPairStatus`, …). They are shared by name only; a rename touches the shipped chat and nobody asked for it.

**Anti-goals**
- Apple's download sheet appearing by itself over the feed or the player.
- A caption's text leaving the iPhone for any translation service.
- Any change to the feed's touch rules (a closed caption ignores touches, only "more" and "less" take them), to the rail's place, to playback, or to how a caption in the viewer's own language looks.
- A "translating" state that outlives the view that was translating, so a caption stays stuck.

## Constraints

- On-device only (the owner's rule above). Every translation needs a view that hosts a `.translationTask`; the UI-test engine is the only one that translates by itself.
- The Simulator cannot translate, so UI tests run with the UI-test engine and the real Apple path is not exercised by any automated test.
- A hosted `.translationTask` has hung when presented modally in an old device-test harness (the dubbing notes), and the download sheet comes through the hosting view. The builder's reading, not proven: a download is hosted by the screen whose button was tapped, never by one behind it.
- `Scripts/check-layers.sh --strict` and `swift-format lint --strict` stay clean (Domain imports Foundation only; a `*View.swift` names no use case or repository). `find-plain-strings.py` finds nothing new. Every new string gets its Thai in the same change, or `LocalizationCatalogTests` is red.
- The accessibility UI tests keep the controls of the feed and of the map's player reachable at the largest text size with a long caption. The new note must not push the rail or the player's controls off screen; its buttons are at least 44 pt tall.
- The SDK has `LanguageAvailability.status(for:to:)`, which detects the language of a text itself (read in the iPhoneOS 27.2 SDK interface; not run on a phone).

## Approaches

1. **On the viewer's iPhone, as comments and chat do (the owner's pick).** No backend; nothing leaves the phone; the first caption of a new pair needs the language download. Trade-off: every viewer translates every caption again, and the Simulator cannot show it.
2. **On the iPhone, plus a shared translation on the Worker** (the way the dubbing text is shared). Later viewers would skip the work and the download. Dropped for now: a Worker route, a table, a migration and a deploy, and the first writer's translation is pinned for everyone (the known open risk of the dubbing cache); the first viewer still needs approach 1.
3. **Translated on the server.** Works on the Simulator and for pairs Apple lacks, and needs no download. Dropped: it breaks the on-device rule, costs money for every caption and language, and still needs a cache and a deploy.

## Design

1. **App only.** Nothing changes in the Worker or the database.
2. **The language is the Listening language** (`ListeningLanguageStore.effective`, read from the environment in both screens): the language the clip's dubbed audio is in. Comments use the iPhone's region instead; in the usual case the two agree (an English iPhone in Thailand with Thai on its list reads Thai), and a viewer who chose a Listening language gets that one.
3. **Automatic for an installed pair, never a sheet by itself.** When the pair is installed the caption is translated as it appears and shown in place of the original. When it is not, the original stays and a Download button offers the models.
4. **The note.** One line under the caption: a spinner while it translates; "Translated on this iPhone from Russian" with a "Show original" button, and, while the original is showing, only a "Show translation" button; "Not translated: the language models aren't installed." with "Download"; "Couldn't translate this caption." with "Try Again". Nothing when the caption is as written. The line and its buttons take touches (a control row like "more"); the caption itself keeps ignoring them while closed. Line and button stack at large text sizes, as the chat's rows do.
5. **Both screens, a cache in memory.** The result is kept for the session by clip and language, so swiping back does not translate again.

Behind those:

- **`CaptionTranslationModel`** (Presentation, `@MainActor @Observable`, in memory), built by the composition root with the Apple engine (the UI-test engine under UI tests) and put in the environment beside the listening store. For a clip and the viewer's language, `prepare` decides in this order:
  1. No Listening language, no visible text, or a clip the viewer posted themself (they wrote it): as written.
  2. `CommentTranslation.source(forText:declaredLanguage: nil, target:)` is nil (the text is in the viewer's language, or has no words): as written.
  3. A known source: the engine's `status(from:to:)`. Installed: translate. Downloadable: `modelsNotInstalled(fromCode)`. Unsupported: as written, with no note (a note on every Danish caption for a Thai viewer would be noise).
  4. An unsure source: a new method on the same seam, `status(forText:to:)`, which Apple's engine answers with `LanguageAvailability.status(for:to:)`; then as step 3. If detection throws, as written.
  5. Translate through the engine. An engine that answers `needsHostedSession` (Apple's) leaves the request to the view; the UI-test engine answers by itself.
  Only a translated result is final. A failure, a missing model or an unsupported pair is worked out again each time the caption appears, so a language downloaded meanwhile is picked up. The text of the caption is kept beside each entry: a different text drops it. The choice "show original" is kept per clip, in memory. A synchronous `needsPreparing` says whether any of this is needed at all (steps 1 and 2, or a translation kept already), so a screen shows a spinner only when there is work and a caption in the viewer's language never flickers.
- **`CaptionDisplay`**, a pure value made from the clip, the result and that choice: the text to show and the note to draw (as `ChatRowDisplay.make` does for a message). The overlay's clamp and its "more" and "less" work on the text shown, so they re-measure when the translation lands.
- **Hosting.** The caption view of each screen hosts its own `.translationTask` for its own clip, and answers once: the model gets a translation, or a failure. A run that is cancelled (the view went away) answers nothing and leaves nothing behind. There is no queue across screens: a caption is one short text, and two screens showing the same clip (the feed behind its own player) may both translate it, which does no harm. The configuration comes from `ChatTranslationConfiguration.next`, so a retry and a download followed by a translation of one pair still run. A download is `prepareTranslation()` in the session of the screen that was tapped, and when it ends the caption is prepared again; for an unsure caption there is no pair to name, so that tap runs the translation itself with no source and Apple asks for the models then. One container view, `TranslatedCaption`, does the hosting for both screens and hands each the display and three actions (show original, download, try again).
- **Under UI tests**, `UITEST_FOREIGN_CAPTION` gives the fixtures' clip a Thai caption (the UI-test viewer reads English), and the UI-test engine has an exact English translation for it, so a test reads the translated text and the note "Translated on this iPhone from Thai".
- **Strings.** Three new, with their Thai: "Show original" (ดูต้นฉบับ), "Show translation" (ดูคำแปล) and "Couldn't translate this caption." (แปลคำบรรยายนี้ไม่สำเร็จ). The rest are the chat's. The owner reviews the three before any TestFlight build.
- **Docs.** `docs/adr/021-caption-translation.md` (the decision and the two dropped approaches), the ADR index row, `ARCHITECTURE.md` (the feed row, the `ClipPlayerView` bullet, a caption-translation bullet, the new UI-test argument) and `README.md` (the feed row). Counts the docs pin are re-measured from a clean run.

**Tests, red first.** Unit (Swift Testing, a fake engine): every step of `prepare` above, including "the viewer's own clip is as written", "unsupported leaves no note", "only a translated result is final", "a different caption text drops the entry", the unsure path and a detection that throws; `CaptionDisplay` for each state and for "show original"; the configuration after a retry and after a download. UI: a translated caption in the feed, "Show original" and back; the same on the player, and the choice still there when the player opens again; every existing caption test is the control, since its captions are English for an English viewer (the clip the viewer posted is covered by unit tests only: no UI fixture posts a captioned clip as the viewer); the note and its buttons at the largest text size in the feed and on the player, and once in Thai at the largest size.

## Calls the builder made

Points 1 to 5 above were shown to the owner and approved. These were not:

- A clip the viewer posted is never translated, as in chat.
- An unsupported pair is silent. The chat shows a note there; a feed would show it on every clip of that language.
- An unsure source goes through the framework's own detection rather than being left as written, so a short caption is not skipped for being short. If detection fails the caption stays as written.
- "Show original" is per clip and in memory. A viewer who always wants originals taps on every clip; a global switch is a follow-up if he wants it.
- Each screen hosts its own session, no queue across screens.
- The Listening language, not the region, is the target (point 2; he was told and may overrule it).
- The new method goes on the chat's seam, and the `Chat…` names stay.
- An ADR for a small change: the decision has two real alternatives and the repo keeps one for each such decision.

## Left to the builder

The model's exact shape and names, the identifiers of the new controls, the note's look (small, white on the video like the caption, with the shadow the overlay uses) and its place relative to "more", how the UI-test engine is seeded, the wording of the ADR and docs, and which UI tests to run (those that touch captions and the player, not the whole target unless the owner asks).

## Verification and the way back

The whole unit target on a simulator of its own, `swift-format lint --strict` on the changed files, `check-layers.sh --strict`, `find-plain-strings.py`, the UI tests that touch captions and the player (the old ones as controls, the new ones), the catalog test, and `npm test` in `backend/` (it reads README and ARCHITECTURE). A look on the simulator with the UI-test build.

**Not checked by any of that:** Apple's real translation of a caption on a phone, the download sheet from the feed and from the player, whether a second hosted session beside the dubbing one in the player behaves on a device, VoiceOver by hand, a real Russian or Thai caption, and a TestFlight build (none holds the captions yet either). A throwaway UI test on the owner's phone can check the first three, only on his yes.

Nothing is committed until the owner says so; it reaches users with a TestFlight build, which is his to start. The way back is `git revert` of the commit: no data and no server change to undo.
