# Voice messages in chat, translated for the listener: design

Date: 2026-12-02. Status: **approved by the owner on 2026-12-02 ("อนุมัติ เขียนแผนต่อ"), none of the 20 calls overruled; the plan is `docs/superpowers/plans/2026-12-02-chat-voice-messages.md`. When it was approved nothing was built, committed, migrated or deployed. Shipped since: merged into `main` as `cd937be` on 2026-12-05, migration 026 applied to production on 2026-12-07 and the Worker (version `fdbe6fa8`, rollback `6d80ab13`) deployed the same day; the record is `docs/adr/015-chat-voice-messages.md`.** **Amended 2026-12-03 after Task 0 (ruling R9, the owner's "สร้างทั้งสองทิศทาง ใช้ Dictation ทั้งคู่"): both languages are written down by Apple's Dictation recognizer; voice messages use no Whisper route, no 150 MB pack and no Speech Recognition permission. The block *Amendment R9* right after this header is binding, and the passages below it were changed to match; where this header's "20 calls" are named, calls 1, 11 and 17 are the amended ones.** Written after the owner asked for "ส่งข้อความเสียง แล้วแปลในภาษาที่ผู้รับเข้าใจ" and answered five questions. A decision the owner made or confirmed is marked **Owner**. Anything else is my call and is marked **Call**, to be overruled where the owner disagrees (every call is listed again at the end). A fresh reader checked the draft against the code the same day: its two small corrections and three of its four questions are folded in below, each settled as a **Call**, and the fourth, who supplies the real Russian voice for Task 0, the owner has answered (2026-12-02, "ขอได้"): he will ask the person he talks to in Russian.

Size: a project. One migration (two nullable columns and a replaced CHECK on `chat_messages`), two new Worker routes, one changed SQL statement, one changed account deletion, a new record, review and playback flow in the app, a per-language speech-to-text table that has to be measured on real voices before it is built, new strings in two languages, tests in all three halves, one ADR. My estimate is 16 to 18 plan tasks after a measurement gate (Task 0), about the size of chat itself.

## Amendment R9 (2026-12-03): what Task 0 measured and the owner decided

Task 0 ran on the owner's iPhone 16 Pro Max (iOS 27.2.1) with his real Thai voice (9 clips with a reference text) and 11 clips of public Russian read speech (Google FLEURS, because his Russian contact could not supply voice notes). The report is `.superpowers/sdd/2026-12-02-chat-voice-messages/task-0-report.md`. Numbers: Thai through Dictation averages a CER of 7.2%, Russian 2.8%; Whisper base fails Thai (33 to 34%) and passes Russian's CER (5.9%) but writes non-words in about half its clips; the legacy recognizer loses all but the last segment of a long file. **Owner** (2026-12-03, "สร้างทั้งสองทิศทาง ใช้ Dictation ทั้งคู่"): build both directions, Thai to Russian and Russian to Thai, with Dictation for both. These rules are binding and replace whatever the sections below said before:

1. **The engine table has two rows and one engine:** `th` → `DictationTranscriber(locale: th-TH, preset: .longDictation)`, `ru` → `DictationTranscriber(locale: ru-RU, preset: .longDictation)`, fed with the recorded m4a through `SpeechAnalyzer.analyzeSequence(from:)`. There is no Whisper row and no `SFSpeechRecognizer` row. A language leaves the chip by deleting its row; no Worker change is involved.
2. **Voice messages need no Speech Recognition permission** (measured: permission denied, `authorizationRequested` false, 15 of 15 runs fine). The existing Speech usage text stays as it is, about dubbing. The card has no "permission denied" state.
3. **The pack is Apple's, and its size is unknown** (the system reports no byte count). When a language's pack is not on the iPhone the card says so, without a number, and a **Download** button installs it and writes the same recording down in the same step. Nothing is downloaded without the person's tap. Offline with no pack the message goes out as audio only.
4. **Every writing-down (and every install) is one span:** if the app already holds the system's maximum of reserved speech locales (`AssetInventory.maximumReservedLocales`, 5; the owner's iPhone holds 5 of 5 for dubbing), one of them is released for the length of the span; the language's locale is reserved; `DictationTranscriber.installedLocales` says whether the pack is there (`AssetInventory.status` does not: it says "supported" for an installed th-TH until it is reserved); the file is written down; the locale is released; the lent one is reserved again. A failed reserve or a failed restore is never fatal to the message: no transcript, audio only. Spans never overlap, and a cancelled call still ends its span. Measured: six runs of this exact sequence on his phone left his five locales unchanged.
5. **Thai text gets word spaces before it reaches the card** (`NLTokenizer(.word)`, Thai only), because Dictation writes Thai with no spaces and Apple Translation then misreads it: "เริ่มงานตอนเที่ยง" became "Вечером" (evening) and, spaced, "в полдень" (noon). So the text the sender approves is already the text the other side translates. Russian is left as Dictation writes it (no punctuation, lower case): 22 of 22 Russian texts translated fine.
6. **Limits recorded, not hidden:** Russian was measured on clean read speech with no native judge, so **the first TestFlight round with the owner's Russian contact is the real Russian gate**; the owner's Thai "send as is" judgments were never given (my own reading: at best 8 of 10); the Russian pack was gone from the phone after its reservation was released and an offline run could not install it again, so a Russian sender who has never been online with the pack gets audio only; the pack's size is unknown; live microphone capture was not measured (the probe read files); Apple Translation itself slips on perfect references (an ocelot became "การมองเห็นโดยรอบ").

**Where this replaces the sections below:** the engine paragraph and the gate under *The app*; the pack-missing row of the card table; the Speech line of the permission texts; the test list's pack and permission cases; calls 1, 11 and 17; the risks about the 150 MB pack and the permissions; *Left to the builder*; Rollout step 0.

## Intent and why

The owner's real conversation is Thai with a Russian speaker. Chat ([ADR-014](../../adr/014-chat-with-translation.md)) already lets each of them type their own language and read the other's in theirs. Voice messages extend the same promise to speech: speak your own language and the other person understands it without sharing it.

What the listener gets (**Owner**, "ทั้งสองแบบ"): under the voice bubble, the message written in the listener's own language, and a button that speaks that translation aloud in a system voice on the listener's iPhone. The listener can still play the sender's real voice.

What the sender gets (**Owner**, "ดูก่อนส่ง"): recording does not send. A review card appears with a replay, the text of what they said in their own language, and Send or Record again. The text is written while they listen, so the sender's iPhone does the writing-down, and what the sender approves is exactly the text the other side translates.

Decisions already made, quoted so they are not re-opened:

- **The real pair is Thai and Russian, both directions** (**Owner**, "ขอแก้ คู่จริงของไทย↔รัสเซีย"). Ukrainian was only the chat test of 2026-12-01.
- **Standing decisions that apply:** all AI stays on the iPhone (the Worker never hears or translates anything); only two people who follow each other can talk; a block in either direction hides each from the other; a person sees a new message when they open the app (no push, no socket); every commit, push, merge, migration, deploy and TestFlight build is the owner's separate yes; tests run on the iOS 27.2 simulator, not the phone, unless the owner asks.
- **Calls the owner confirmed on 2026-12-02** ("ถูกต้อง ไปต่อ"), all **Owner**: tap the microphone to start and tap to stop, with a live timer and a cancel (✕); at most 60 seconds; the transcript on the review card is read-only (record again to fix it); the spoken language starts as the chat's reading language, a chip on the card changes it and re-writes the text from the same recording, and the last choice is remembered; when no text can be written (language not supported, or the Russian speech pack is not on the iPhone) the card says so and Send still works as audio only, and the listener then gets no translation; a voice message's text may be up to 3,000 characters; one request carries the audio, the text, the language and the message's id; the inbox row says "Voice message 0:12", never the text; no report button per message in this work (a person can still be reported and blocked from the conversation's "…" menu); the app keeps an unsent recording for the app session only, like unsent text; the look follows the existing chat bubbles.
- **The approach below** (the sender's iPhone writes the text, one request, a private audio route) was laid out with the alternatives that do not fit, and the owner said to write it up ("เขียนเลย").

## What exists today

Facts read from the code and the Mac on 2026-12-02.

- **Chat is text only.** `chat_messages.body` is `NOT NULL` with `CHECK (char_length(body) BETWEEN 1 AND 1000)`; `language` is a nullable base language the app does not send yet; `UNIQUE (conversation_id, sender_user_id, client_id)` makes a repeated send harmless ([backend/sql/025_chat.sql](../../../backend/sql/025_chat.sql)). `POST /v1/chats/{handle}/messages` is JSON only, capped at 32 KB, and sits behind the `chat-send` scope (30 per 60 seconds); the reading routes sit behind `chat-read` (120 per 60 seconds) ([backend/src/routes/chats.ts](../../../backend/src/routes/chats.ts)).
- **One statement decides who may write.** `sendChatMessage` ([backend/src/db/chats.ts:44](../../../backend/src/db/chats.ts)) is a single CTE: `peer` (the person, no block either way) → `mutual` (they follow each other) → `existing` (the same `clientId` was already sent: a replay) → `convo` (upsert) → `sent` (insert). Its answer rows carry six columns of a message (`ChatMessageRow`), and the inbox, the message page and the read marker read the same columns.
- **`GET /v1/media/*` is public.** It serves an R2 key only if it matches one of four patterns (clips, HLS, avatars, dubbed audio) and checks no login ([backend/src/validation.ts](../../../backend/src/validation.ts) `assertMediaObjectKey`). Chat audio must never be reachable through it.
- **The avatar route is the precedent for a small private-ish upload:** multipart, size and type checks, `env.VIDEOS.put`, then the SQL, with a delete of the new object when the SQL fails ([backend/src/routes/avatar.ts](../../../backend/src/routes/avatar.ts)).
- **Account deletion** deletes R2 objects first and the rows last, in one retryable sequence with a subrequest budget: `MAX_CLIPS_PER_DELETION = 18`, derived from "9 fixed calls + 2 per clip (+ 2 per HLS clip) must not pass 50", the limit of Workers Free, which ADR-011 records the owner said the Worker is on (2026-11-21), pinned by a test that counts the calls ([backend/src/routes/deleteAccount.ts](../../../backend/src/routes/deleteAccount.ts), [ADR-011](../../adr/011-account-deletion.md)). Every chat row is `ON DELETE CASCADE`, so rows go with the account; R2 objects do not.
- **The app has no recording code.** It only plays: `VideoPlaybackConfigurator` sets the audio session to `.playback` / `.moviePlayback` ([Marauders-ios/Marauders/Presentation/Feed/Playback/VideoPlaybackConfigurator.swift](../../../Marauders-ios/Marauders/Presentation/Feed/Playback/VideoPlaybackConfigurator.swift)). The microphone notice in the project says "Marauders never uses the microphone…" (`project.pbxproj` lines 499 and 545) and the camera notice says the same of "camera or microphone access" (lines 496 and 542); both have Thai twins in `InfoPlist.xcstrings`. The speech-recognition notice (lines 501 and 547) says it recognizes "a clip's speech … to detect its language and dub it". The microphone and camera notices must become true; the speech notice stays true for voice messages (R9: Dictation asks for no Speech Recognition permission).
- **Speech to text in the app today.** `SpeechLanguageCandidate.recognizable` knows de en es fr it ja ko pt th zh (so `th-TH` is there; Russian is not). Dubbing sources are English (the legacy recognizer), Spanish (`SpeechTranscriber`) and Dutch (Whisper). Whisper base runs through `WhisperEngine` (`transcribe(file:languageCode:)`), needs a 150 MB model that `LanguageDetectionModelManaging` downloads, and its output goes through `AcousticTranscriptPolicy`, which already drops hallucinated labels and Russian credit lines.
- **What was measured, and what was not.** On 2026-10-27, Whisper base on system-voice TTS (one voice, clean): Russian CER 0.5% (meaning intact, second best of 22), Ukrainian 4.9%, Thai 14.6% (heavy damage, "do not enable"). On the Mac (macOS 26.7, 2026-12-02): `SpeechTranscriber` has 30 locales and **none** of th, ru, uk; `DictationTranscriber` has 54 and **has** th-TH, ru-RU and uk-UA; Apple Translation answers `supported` (downloadable, none installed) for ru→th, th→ru and each with English. **Not measured:** the iPhone's own locale and translation lists; any real Thai or Russian voice; whether the Dictation route needs the Speech Recognition permission; whether `SFSpeechRecognizer(th-TH)` runs on-device on the iPhone. *(All of these were measured by Task 0 on 2026-12-03: see Amendment R9.)*
- **The reading side already trusts a declared language.** `ChatTranslationModel` translates through `CommentTranslation.source(forText:declaredLanguage:target:)`: a language the sender declared beats guessing ([Marauders-ios/Marauders/Presentation/Chat/ChatTranslationModel.swift](../../../Marauders-ios/Marauders/Presentation/Chat/ChatTranslationModel.swift)). Chat text never declares one today; a voice message always will.
- **Speaking a translation aloud exists in dubbing:** `AVSpeechSynthesizer`, with `SpeechVoiceCatalog` and `SystemNarrationVoices.voiceLanguageTag(for:)` (nil when the iPhone has no voice for the language). Chat has never spoken (a doc comment on `choices` at line 46 of [`ChatReadingLanguageStore`](../../../Marauders-ios/Marauders/Presentation/Chat/ChatReadingLanguageStore.swift) says so).
- **No released app knows chat** (TestFlight build 18 predates it), so the Worker's JSON can grow with no compatibility cost.

## Goals

1. A person records a voice message in a chat, reviews what the iPhone wrote down, and sends it.
2. The listener can play the real voice, read the message in their own language, and hear that translation spoken by their iPhone.
3. Thai to Russian and Russian to Thai both work, proven on real voices before they are switched on.
4. Speech recognition, translation and speech synthesis happen on the iPhones. The Worker stores the audio and the sender's text, nothing else.
5. The audio is private to the two people, follows the same rules as text (mutual follow, block, an idempotent retry), and is deleted with the account (within the limit stated under *Account deletion*).

## Non-goals (this version)

Calls; push notifications or live delivery (unchanged: the app asks every 5 seconds while a conversation is open); a spoken translation in the sender's own voice; any language beyond the measured ones (each is added later, one at a time, after its own measurement); editing the transcript; a report button per message; group chats; keeping an unsent recording across an app restart; a waveform, scrubbing, playback speed, saving or forwarding the audio, a "listened" receipt, searching transcripts.

## Anti-goals (a failure even if it technically works)

- Shipping a direction whose text is mangled without telling the owner (Task 0 exists to prevent this).
- Any audio or transcript sent to a server that is not ours, or to any speech or translation service.
- An audio address that anyone with the link can open.
- A machine translation shown as if the sender had written it (the existing caption says "Translated on this iPhone from …" and stays).
- The sender never seeing the text before it goes out.
- The feed left silent, or ducked, or garbled after a recording.
- Anything that can block an account deletion, or leave a person's rows behind.

## Constraints

- iOS deployment target 27.0, Swift and SwiftUI as the project writes them, no new third-party package (WhisperKit is already in).
- Speech recognition must be **on-device**. If an Apple recognizer cannot run on-device for a language, that language is "unavailable", never a network fallback.
- Cloudflare Worker, R2 bucket `VIDEOS`, Neon over HTTP (one statement per call, so the send stays one CTE), no sockets, nothing that needs the Worker to hear audio.
- `Scripts/check-layers.sh` with no new exception: Domain imports Foundation only, Data does not import SwiftUI, Presentation names no Data type, a `*View.swift` names no use case or repository.
- Every new string has an English and a Thai text (`LocalizationCatalogTests`). The Thai is reviewed by the owner before any TestFlight build.
- The Worker and the app change together but ship in a fixed order (see *Rollout*): migration, Worker, then an app build that records.
- App Review: the person-level report and block already exist; Guideline 1.2 stays a stated gap (*Risks*).

## Approaches considered

How a message travels in the chosen way: **(1)** the sender records an m4a; **(2)** the sender's iPhone writes down the speech on the device, in the language of the chip; **(3)** the review card; **(4)** one multipart request carries audio, text, language, length and the message's id; the Worker stores the audio under a private key in R2 and the text and a reference to the audio in Postgres; **(5)** the listener's iPhone gets the message on its next poll, translates the text (the declared language wins over guessing) and shows it under the bubble; **(6)** play downloads the audio through an authenticated route and plays the local copy; "Listen" speaks the translation with a system voice.

Rejected, with why:

- **The listener's iPhone transcribes the audio.** It would have to guess the language from sound, and it conflicts with the owner's decision that the sender checks the text before it goes ("ดูก่อนส่ง"). It also makes every listener pay the transcription cost again.
- **A server does the speech-to-text or the translation** (a hosted model). It breaks "AI stays on the iPhone", sends private audio to a third party, costs money per message, and Whisper-class models are weakest exactly on Thai.
- **Serve the audio through `/v1/media/…`.** That route is public by design (clips and avatars are public). A private conversation's audio would be open to anyone who sees a link. The audio gets its own authenticated route instead.
- **Store the audio in Postgres (`bytea`) or as base64 in the existing JSON route.** Bloats the database and every message page, runs into the 32 KB JSON cap and Neon's HTTP payload limits.
- **Change the existing send route to accept both JSON and multipart** (instead of a new route). It would force one rate limit and one size cap onto two very different requests and make every send test branch on content type. A separate route is smaller and easier to test.
- **A text-only first version** (no audio kept, the voice only becomes text). It does not meet "ส่งข้อความเสียง", which includes the voice.

## Design

### Who can send and hear

Unchanged from text: the two people follow each other, no block joins them either way, they are not the same person. A person who does not exist or is blocked either way is 404 `profile not found` on every voice route, never 403. After an unfollow the history, including voice messages, can still be read and played; sending is 403 `not mutual`. A guest gets 401.

### Data (migration 026, re-runnable)

```sql
ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS audio_key TEXT;
ALTER TABLE chat_messages ADD COLUMN IF NOT EXISTS audio_duration_ms INTEGER;
ALTER TABLE chat_messages DROP CONSTRAINT IF EXISTS chat_messages_body_check;
ALTER TABLE chat_messages DROP CONSTRAINT IF EXISTS chat_messages_content_check;
ALTER TABLE chat_messages ADD CONSTRAINT chat_messages_content_check CHECK (
    (audio_key IS NULL AND audio_duration_ms IS NULL AND char_length(body) BETWEEN 1 AND 1000)
 OR (audio_key IS NOT NULL AND audio_duration_ms IS NOT NULL
     AND audio_duration_ms BETWEEN 1 AND 60000 AND char_length(body) BETWEEN 0 AND 3000));
```

- A text message is exactly what it was. A voice message has an audio key, a length of 1 ms to 60 s, and a `body` that is the transcript: 0 to 3,000 characters, where `''` means "audio only". `body` stays `NOT NULL`. **Call (R14, found by the review of Task 1):** the voice branch writes `audio_duration_ms IS NOT NULL` out, because a CHECK accepts a NULL result and `BETWEEN` alone would let a row with a key and no length through. **Call:** the name of the old inline constraint (`chat_messages_body_check`) is Postgres's own default and is confirmed by the PGlite run before production, not assumed.
- `audio_key` is `chat-audio/<random uuid>.m4a`, made by the Worker for each upload. **Call:** a random key rather than the message id, because the object must exist before the row does (see *Send*). No index: nothing looks a message up by its key.
- Nothing else changes: the conversation row, the unread rule, the three indexes and every cascade stay. The inbox, the message page and the send statement select two more columns.

### Worker

**`POST /v1/chats/{handle}/voice`** (new route, `multipart/form-data`). Fields: `file` (the m4a), `clientId` (UUID), `durationMs` (integer), `body` (the transcript, may be empty or absent), `language` (optional base language). After the Bearer check and a new rate-limit scope `chat-voice-send` (**Call:** 10 per 60 seconds, the same as `upload`):

1. Refuse early what can be refused without reading: a bad handle (400), `Content-Length` over the request cap (413). Read the body with a byte bound before parsing, so a chunked body without a length cannot be buffered whole. **Call:** request cap 1.25 MB.
2. Validate: `file` present, 1 to 1,000,000 bytes (**Call:** speech-grade mono AAC is about 250 KB for 60 s, so this leaves four times the room), content type `audio/mp4` or a `.m4a` name, and bytes 4 to 7 read `ftyp` (an MP4-family container, so the route never stores HTML or anything else under an audio name); `durationMs` an integer from 1 to 60,000; `clientId` a UUID; `body` through the same normalizer as text but allowed to be empty and capped at 3,000 characters; `language` through `normalizeCommentLanguage`. A malformed request is 400, a broken rule is 422, as for text.
3. `env.VIDEOS.put("chat-audio/<uuid>.m4a", …, { contentType: "audio/mp4" })`. A failure is 500 `storage write failed` and the database is never called.
4. `sendChatMessage` with the new optional `voice: { audioKey, durationMs }`. Still one statement; the `sent` insert writes the two columns and every projection returns them.
5. If the outcome is **not** `sent` (a replay, not found, self, not mutual, conflict, or a thrown error that carries a Postgres SQLSTATE), delete the new object, best effort with `withAttempts`, and then answer exactly as the text route does (201 `{ message }` for a new message, 200 with the stored message for a replay, 404, 422, 403, 409). **Call:** a person who may not write to this handle costs one R2 put and one delete, bounded by the rate limit, and the one statement stays the only authority on who may write; a second "may they?" query before the put was considered and not added. The same SQLSTATE mapping as the text route applies to a thrown error. **Call (R15, raised by the implementer of Task 3):** a thrown error WITHOUT a SQLSTATE (a timeout, a network or driver error) keeps the new object, because the statement may have been committed with only its answer lost, and deleting then would leave a stored message whose audio is gone. The answer is still 500 `failed to send message`, one fixed line is logged (no key, no transcript, no handle), and a retry with the same `clientId` replays the stored message (200) and deletes its own new object. When nothing was stored, the kept object is an unreferenced orphan (a random key, at most 1,000,000 bytes, private), the same kind the spec already accepts when a cleanup fails.

A crash between step 3 and step 5 leaves one unreferenced object of at most 1 MB. That is accepted and listed under *Risks*.

**Message JSON.** `chatMessageJSON` adds `voice: { durationMs }` on a voice message and nothing on a text message. The audio key never leaves the Worker. For an audio-only message `body` is `""`. The inbox's `lastMessage` carries the same field and, for a voice message, the transcript in `body` like any other message (**Call:** no special-casing in SQL; the app shows "Voice message 0:12" and ignores the text there).

**`GET /v1/chats/{handle}/messages/{messageId}/audio`** (new route). After the Bearer check and the existing `chat-read` scope: a UUID check, then one statement that answers only when the viewer is one of the two people of the conversation with `{handle}`, no block joins them either way, the message belongs to that conversation and has an audio key. Anything else is 404 (`profile not found` or `message not found`), never 403. Then `env.VIDEOS.get(key)` and a 200 with `content-type: audio/mp4`, `content-length`, `cache-control: private, no-store`, `x-content-type-options: nosniff`. A missing object is 404 `message not found`. **Call:** no `Range`, no `HEAD` in this version, because the app downloads the whole file (under 1 MB) and plays its own copy; adding them later does not change the contract. The hidden rule of the other chat statements is copied into this one and pinned by the same test helper.

**The public media route must not learn chat audio.** `assertMediaObjectKey` keeps its four patterns; a test pins that `GET /v1/media/chat-audio/<uuid>.m4a` is refused (400 `invalid media path`).

**Account deletion.** Before the rows go, one more step lists the `audio_key` of the voice messages in every conversation the person is part of, **in both directions**, because the conversation rows cascade and with them the other person's messages, whose objects would otherwise stay in R2 with no row pointing at them. At most 1,000 keys are listed (one statement, oldest first) and deleted with one `bucket.delete(keys)` under `withAttempts`, before the account SQL, like clips and the avatar; a failure answers 502 and leaves the account for a retry, as the other file steps do, and every step stays safe to repeat.

**Call: this step never blocks a deletion.** The first draft capped voice messages at 1,000 and answered the clips' 409 above it. The reader who checked the draft saw that this could be used against a person: someone they follow each other with could send a voice message every six seconds (the `chat-voice-send` limit) and in under two hours make their account impossible to delete, which App Store Guideline 5.1.1(v) forbids and the anti-goals above rule out. So there is no such cap. A person with more than 1,000 voice messages in their conversations has the first 1,000 objects removed and the account deleted; the rest stay in R2 as objects that no row points at and no route can serve, and the deletion writes one log line with the count (no key, no id) so the owner can see that a sweep is due. A sweep script (run by the owner, dry run first, deleting `chat-audio/` objects that no row references) is a later job and **not part of this plan**; it would also remove what a crash between the put and the statement leaves behind (*Risks*).

The budget grows by two calls (one list on Neon, one batched delete on R2, counted as the worse case as ADR-011 does), so **the builder recomputes `MAX_CLIPS_PER_DELETION`**: 11 fixed calls plus 2 per clip is 45 at 17 clips and keeps the five spare calls that the comment in `deleteAccount.ts` argues for, and the "cap on clips" test is updated with it. Production's largest owner had 16 clips on 2026-11-21, so 17 locks nobody out. The numbers assume Workers Free, which ADR-011 records; a change of plan is already one of its triggers to recompute.

**Logs.** As in `chats.ts`: SQLSTATE and the database's message, never a key, a transcript or a request.

### The app

**Composer.** The composer's field is empty: a microphone button where the send arrow would be. The field has text: the send arrow, as today. The first tap asks for microphone permission; if it is denied, an alert explains and leads to Settings. When the two no longer follow each other (`canSend` is false) the composer, microphone included, is replaced as it is for text.

```
idle           [ Message…                              ] (mic)
recording      (✕)   ● 0:12 / 1:00                       (■ stop)
review card    ┌─────────────────────────────────────────────┐
               │ (▶)  ▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬▬  0:12      [ ไทย ▾ ]   │   replay · length · spoken language
               │ สวัสดี วันนี้เป็นอย่างไรบ้าง …              │   the text, read-only
               │ [ Record again ]                  [ Send ]  │
               └─────────────────────────────────────────────┘
```

**Recording.** `AVAudioRecorder`, mono AAC in an m4a, speech-grade settings chosen so 60 seconds is well under 0.5 MB. Tap to start, tap to stop, a live timer, ✕ to throw it away. At 60 seconds it stops by itself and goes to the card. **Call:** a recording under one second is dropped as an accidental tap; a phone call, Siri, an alarm or the app going to the background stops the recording and keeps what was captured (if it is at least one second) on the card. While recording the audio session is `.playAndRecord`, and when the card appears or the recording ends the session is returned to what the feed expects, which the builder proves on the phone (a clip plays with sound after a recording, silent switch on and off). The recording lives in a temporary file; it is deleted on ✕, on Record again, after a successful send, at sign-out, and by a sweep at launch.

**The review card** has a replay, the length, the spoken-language chip, the text and two buttons. The text area has these states:

| State | What it shows | Send |
|---|---|---|
| writing | "Writing it down…" with a spinner | allowed (audio-only if it ends up empty) |
| ready | the text, read-only | allowed |
| nothing heard | "No words heard." | allowed, audio only |
| language not enabled | "Can't write down this language yet." | allowed, audio only |
| pack missing (R9: either language) | "To write down Russian, this iPhone needs a speech pack from Apple." with a **Download** button and its progress; no size is shown because the system reports none | allowed, audio only |
| failed | "Couldn't write this down." with **Try again** | allowed, audio only |
| no language chosen | "Choose the language you spoke." | allowed, audio only |

Changing the chip cancels the running job and writes the same file again in the new language. Text over 3,000 characters after normalizing (a looping recognizer) is treated as *failed*, never cut off silently.

**Which language, which engine.** **Owner:** the chip starts as the chat's reading language and remembers the last choice. **Call:** the choice is remembered per iPhone, not per conversation, because the language a person speaks is theirs and not the chat's; and the chip lists only languages whose engine passed Task 0, which in this version (R9) is Thai and Russian. If the reading language is not on that list (an English-first iPhone), nothing is preselected and the card says "Choose the language you spoke."

The engine for each enabled language comes from a table in the Domain layer (`VoiceTranscriptionPlan`): a language and the Dictation locale that writes it down. **R9 (Task 0 measured it; the owner decided it):** the table has two rows, `th` → `th-TH` and `ru` → `ru-RU`, both through `DictationTranscriber` (`.longDictation`), which needs no Speech Recognition permission and, once its pack is on the iPhone, no network. The first draft of this paragraph had Whisper base for Russian and a legacy `SFSpeechRecognizer` or Dictation for Thai; the measurement dropped both: Whisper writes non-words in about half its Russian clips and fails Thai, and the legacy recognizer loses all but the last segment of a long file. The pack is Apple's and its size is unknown (**Call:** the card offers it with a **Download** button, never downloads on its own, and when the install finishes it writes the same recording down in the same step). Adding a language later is one table row after its own measurement.

**The gate: Task 0, a measurement with no product code, run first and with the owner. DONE 2026-12-03: the result and the owner's decision are in Amendment R9 above; what follows is the procedure that was run (the Russian input was public FLEURS speech, the weaker fallback (c), because the owner's contact could not supply voice notes).** Nothing here has ever transcribed a real Thai or Russian voice, and the sender's text is the weakest link of the whole feature, so the plan starts with a measurement. I run it myself with the owner (it needs his phone and voices) and not through an implementer. **Call:** it ends in a stop. I bring the numbers to the owner and he decides which directions go on, including "audio only for the direction that failed" and "none, stop here". Nothing else in the plan starts before that answer, the Worker half included unless the owner says to start it early, so a "stop" wastes nothing. My recommendation at that point: if neither direction passes, stop, because the point of the feature is the translation; if one passes, build it with the other direction audio only and let the owner decide with the numbers in front of him. Everything after the stop is independent of which languages passed except the rows of the engine table.

- *Inputs.* (a) The owner's real Thai voice, about ten utterances of 5 to 20 seconds recorded the way a voice note is recorded (phone microphone, one quiet room, two with background noise), and one of exactly 60 seconds. (b) A real Russian voice of the same kind: about ten voice notes from the person the owner talks to in Russian, with their agreement, and a native reader of Russian (that person, or another) who writes the reference text for at least five of the ten and says whether each transcript is "send as is". **Owner** (2026-12-02, "ขอได้"): he will ask them. (c) Clips of a public speech corpus with reference text in both languages, for numbers that do not depend on two voices (the owner says yes to any download first). **Call:** only if the owner's contact cannot help and no other native reader is found, (c) carries the Russian numbers and the gate for Russian is weaker; the report says so, and the owner decides whether that is enough to switch Russian on.
- *Engines, on the owner's iPhone, not the Mac.* Thai: on-device `SFSpeechRecognizer(th-TH)` (does it say it supports on-device?), `DictationTranscriber(th-TH)`, and Whisper base for the record. Russian: Whisper base, `DictationTranscriber(ru-RU)`, on-device `SFSpeechRecognizer(ru-RU)`.
- *Recorded per engine.* The text; the error against a reference a native reader writes (CER); seconds to write down the 60-second clip (the legacy recognizer's one-minute cap for network requests is checked at exactly 60 s); whether the Speech Recognition prompt appears; model download size and time; and whether it also works in airplane mode, which proves it is on-device.
- *Through the translation.* Each transcript goes through Apple Translation into the other language on the iPhone (th→ru, ru→th) and a native reader of the target says whether the gist survived. This also shows which packs the pair needs (the pair may go through English).
- *Bar.* **Call:** a language is enabled when its best engine averages a CER of 8% or less on the real voices and its native speaker would send at least 8 of 10 transcripts as they are. A language below the bar stays off the chip, and a voice message in it is audio only. The owner can overrule the bar with the numbers in front of them. If a direction fails I come back to the owner with the numbers and the options (another engine; a larger Whisper model, with its download size; audio only for that direction). It is never shipped silently.
- *Output.* A short report in the plan's workspace and the engine table filled in. The throwaway test code stays out of the repository.

**Sending.** The outbox's item becomes text or voice: a voice item holds the recording's file, its length, the text and the language, and `deliver()` sends it through the existing upload path (`client.upload(request, multipart:)`, which re-signs after a refresh and re-sends the whole body). The error mapping is the text route's, plus 413 and 422 on this route, which become a new `ChatError.invalidVoice` ("This voice message can't be sent."). The pending bubble plays the local file. When the send succeeds the app may move that file into the audio cache under the message's id, which saves the sender a download. The outbox is in memory, so an unsent recording does not survive the app being closed (**Owner**, confirmed).

**Receiving.** `ChatMessage` gains `voice: ChatVoice?` (just the length). A message with `voice` draws a voice bubble in the existing bubble style: a play/pause button, the length, a thin progress bar. Under it the same text-and-caption display as any message, over `body`: the translation in the reader's language with "Translated on this iPhone from Russian", or the text as written when there is nothing to translate, and the existing "Show originals" switch still works. A voice message with an empty `body` shows "No text for this message." The sender's own voice bubble behaves like their own text messages today.

```
 ┌────────────────────────────────────────────┐
 │ (▶) ▬▬▬▬▬▬▬▬▬▬▬▬▬▬  0:12                    │   the sender's real voice
 │ Привет, как дела сегодня?                  │   the text, translated for this reader
 │ Translated on this iPhone from Thai        │
 │ [ 🔊 Listen in Russian ]                   │   the translation, spoken by a system voice
 └────────────────────────────────────────────┘
```

Play downloads the audio the first time (`GET …/audio` with the Bearer token, through the same HTTP client and refresh as every other call) into `Caches/chat-voice/<messageId>.m4a` and plays that file with `AVAudioPlayer`. A failed download shows a "Couldn't load this voice message. Tap to try again." state in the bubble; the text and translation still show. **Call:** the cache is deleted at sign-out and when the session changes (the existing `ChatServices` restart path), because a private conversation's audio must not outlive the session; the system may purge `Caches` at any time, so a missing file is simply downloaded again.

**Listen (the spoken translation).** **Owner:** the listener hears the translation spoken. **Call:** live, with `AVSpeechSynthesizer`, no file and no network; the button appears only when (a) there is a translation, (b) the iPhone has a system voice for the reading language (`SystemNarrationVoices.voiceLanguageTag(for:)` is not nil), and (c) the message is not the viewer's own. When the reader's language equals the spoken language there is no translation and no button, because the sender's real voice already is that language. Tapping again stops it. **Call:** only one thing plays or speaks at a time across the whole app (a small coordinator): starting a voice message stops speech and the other way round, starting a recording stops both, and leaving the conversation stops all three.

**Inbox row.** "Voice message 0:12" with a small microphone or waveform symbol; read and unread behave as today.

**Accessibility.** Every new control has a label and a value (record, stop, cancel, replay, send, record again, the chip, play/pause with the length, Listen, the retry state), Dynamic Type works on the card and the bubble, and the accessibility UI test gains a voice case. **Call:** Reduce Motion is respected by the recording indicator.

**Permission texts (drafts, English; the Thai is the owner's to review).**
- Microphone: "Marauders uses the microphone only when you record a voice message in a chat."
- Speech recognition: **unchanged (R9).** Voice messages use Dictation, which asks for no Speech Recognition permission, so the present text, which is about dubbing, stays true: "Recognize a clip's speech on your iPhone to detect its language and dub it into the language you listen in."
- Camera: reworded to name the camera alone, because its present sentence says the app does not call "camera or microphone access", which stops being true.

### Language rules

The transcript is in the language of the chip by construction, so the app sends it as `language` and the listener's iPhone trusts it over guessing. A message with no text sends no language. A language the Worker does not know (outside the 22 listening languages) is stored as null and the listener's iPhone falls back to detecting, which is how text already works. The translation target is the reader's chat reading language, as for text.

### When something cannot happen

| Situation | What happens |
|---|---|
| Microphone permission denied | The mic button leads to an alert with a way to Settings. |
| Nothing heard, language not enabled, pack missing, recognizer failed | The card says so (table above); Send still sends the audio. |
| The listener's iPhone lacks the translation packs, or the pair is unsupported | The existing captions ("Not translated: …"); no Listen button. |
| The listener's iPhone has no voice for its reading language | No Listen button; the text still shows. |
| The audio cannot be downloaded | A retry state in the bubble; text and translation still show. |
| A send fails offline or on a server error | The bubble stays in the outbox with Retry, as text does; not mutual, blocked and gone give the text route's errors. |
| The 60-second limit, an interruption, the app in the background | The recording stops and keeps what it has (if it is at least one second). |

### Moderation, deletion, privacy

- **Report and block** stay person-level (the conversation's "…" menu). There is no per-message report, which the owner accepted for this work; voice makes Guideline 1.2 a larger gap than text did (*Risks*).
- **Deletion:** voice rows go with either person's account by cascade and their audio objects are deleted by the new step above.
- **Stored data:** the audio and the transcript are stored readable by the operator, like chat text. The App Store privacy answers need **Audio Data** and **Other User Content** (collected, linked to the person, for app functionality, not for tracking) and the Privacy Policy gets a sentence for them: the owner's steps in App Store Connect and on the policy page, which the plan lists and does not do. The privacy manifest's collected-data list is empty today by a known gap that is older than this feature and wider than audio ([ADR-014](../../adr/014-chat-with-translation.md), Known limit 6: comments, clips and locations are missing too). **Call:** filling it is a separate job and not a task of this plan, because a list holding only audio would be more wrong than the empty one; this feature adds Audio Data and Other User Content to that job's list, and the owner decides when, preferably before the next TestFlight build, since the manifest ships inside it.
- **No audio is ever sent to any speech or translation service.**

### Tests

- **Worker** (esbuild, the fake Neon driver and the fake bucket, `npm run test:chat` extended): the validation matrix of the voice route (size, type, `ftyp`, length, text length, empty text, bad ids); the happy path with the order pinned (the put happens before the statement); a replay answers 200 and deletes the new object; every outcome that is not `sent` deletes it; an R2 failure answers 500 and calls no SQL; a SQL failure deletes it; the audio route (a participant, a stranger, a block in each direction, a message of another conversation, a text message, an unfollow, the headers); `/v1/media/chat-audio/…` refused; the new rate-limit scope; the JSON shape (`voice` only on voice messages, the key never present); the hidden rule pinned in the new statements; account deletion removes the audio of both directions, still deletes the account of a person with more than 1,000 voice messages (1,000 objects removed, the leftover count logged, no key or id in the line), fails with 502 and keeps the account when the audio delete fails three times, and the budget test is updated; the migration's exact text in `test/scripts/migrations.test.mjs`.
- **SQL on PostgreSQL:** the PGlite proof of ADR-014 is **run again** on the changed statements and the replaced CHECK (a voice row with text of 0 and of 3,000 characters passes; a text row with an audio key, a voice row without a length or with 60,001 ms, and a text row of 1,001 characters are rejected; the migration twice is a no-op; the old constraint's name is what the migration assumes). **Call:** it is a gate before migration 026 reaches production, as before.
- **App, unit** (simulator): the engine table; the view model's states (idle → recording → card → sending, cancel, the 60-second stop, the one-second floor, an interruption, a chip change, pack missing, permission denied); the outbox with voice items (send, fail, retry, discard, file cleanup); the API client's multipart parts and error mapping; decoding a message with and without `voice`; the row display for voice (every caption, and no text); the Listen rules; the one-at-a-time coordinator; the cache cleared at sign-out; the inbox preview; `LocalizationCatalogTests`.
- **App, UI** (simulator, doubles): record, review and send; cancel; a failed send retried; a received voice message with its translation and Listen; no voice installed hides Listen; one Thai-language case; one accessibility case. The doubles are a fake recorder that writes a tiny fixed m4a, a fake transcriber with canned text per language that a launch argument can make fail, a fake speaker that records what it was asked to say, and voice support in `UITestChatRepository`.
- **Real device:** Task 0 and one final check, each after asking the owner, as for chat (a throwaway test, nothing committed).

### Rollout (each step the owner's separate yes, in this order)

0. Task 0 on the owner's iPhone, with the owner's voices, then a stop: the owner decides from the numbers which directions go on, or to stop. **Done 2026-12-03: both directions, Dictation for both (Amendment R9).**
1. The work on a worktree branch, merged into `main` locally.
2. The PGlite proof of the changed SQL (PGlite installed again, as ADR-014 describes).
3. Migration 026: `npm run db:migrate -- --env production --dry-run`, read, then the real run. It is additive: two nullable columns and one CHECK that accepts everything the old one did. Run it **before** the Worker.
4. The Worker deploy. Rollback is `wrangler rollback` to the version before it (today `6d80ab13`); the migration stays and the old Worker still works with it.
5. `main` pushed to GitHub.
6. The phone check (R9: it includes one Thai and one Russian recording through the real Dictation, because the Simulator has no speech assets and the unit tests use fakes for the Speech framework).
7. The owner reads the Thai strings and the permission texts.
8. A TestFlight build (the Jenkins credential `marauders-firebase-plist` must exist first).
9. The owner's steps in App Store Connect and on the policy page, and the separate manifest job (above).

## Calls I made (for the owner to check while reading)

1. The engine table. **Amended by R9:** Thai and Russian both through Apple's Dictation (th-TH, ru-RU), no Whisper row, no legacy recognizer, nothing else in this version.
2. Task 0 comes first and its bar: average CER 8% or less and 8 of 10 transcripts "send as is". The owner can overrule it.
3. A new send route (`POST /v1/chats/{handle}/voice`) instead of a second format on the old one.
4. The audio route returns the whole file with `no-store`, with no `Range` and no `HEAD`; the app plays a downloaded copy.
5. R2 first, then the statement, then a delete of the new object when the outcome is not "sent".
6. The key `chat-audio/<random uuid>.m4a`, and a test that the public media route refuses it.
7. The limits: file 1,000,000 bytes, request 1.25 MB, an `ftyp` check, length 1 to 60,000 ms, text 0 to 3,000 characters, `chat-voice-send` 10 per 60 seconds, audio reads under `chat-read`.
8. `body` is `''` for audio-only; `voice: { durationMs }` in the JSON; the inbox sends the transcript like any message.
9. Account deletion removes up to 1,000 audio objects of the conversations the person is in, in both directions, and **never blocks**: there is no cap that answers 409, the rest stays as orphans for a later sweep script and one log line says so; `MAX_CLIPS_PER_DELETION` is recomputed (17).
10. A recording under one second is dropped; an interruption or the background keeps what was captured.
11. **Amended by R9:** the card offers Apple's speech pack for the language (size unknown, so no number) with a Download button that installs it and writes the same recording down in the same step; nothing downloads without the person's tap.
12. Listen is live with `AVSpeechSynthesizer`, hidden when there is no voice, no translation, or the message is the viewer's own.
13. The audio cache lives in `Caches`, is cleared at sign-out, and the sender's file may be moved into it after a successful send.
14. The spoken language is remembered per iPhone; with no enabled reading language nothing is preselected.
15. One audio output at a time across the app.
16. The PGlite proof is run again as a gate before migration 026.
17. A new `ChatError.invalidVoice`, about 30 new strings, the microphone and camera permission texts as drafted above (**R9:** the speech text is unchanged), and an ADR-015.
18. Task 0 is run by me with the owner before any other task and ends in a stop where the owner decides from the numbers; nothing else starts before that, so a "stop" wastes nothing.
19. The privacy manifest is a separate job, not a task of this plan.
20. The sweep script for unreferenced chat audio is a later job, not part of this plan.

## Risks and open items

- **Real-voice quality is unknown** until Task 0. The October numbers are for one synthetic voice.
- **Two machine steps compound** (speech to text, then translation), and the sender's review covers only the first. The caption says the text was translated, and the real voice is always one tap away.
- **Guideline 1.2:** person-level report and block exist, no per-message report, and voice cannot be screened by the Worker. Accepted by the owner for this work; the next App Review may ask.
- **A crash between the R2 put and the statement leaves an unreferenced object** of at most 1 MB. The rate limit bounds how often. The later sweep script (not in this plan) would remove these too.
- **An unsent recording is lost** if the app is closed (the in-memory outbox, **Owner**).
- **Account deletion** gains two calls of subrequest budget, so the clip cap drops from 18 to 17. A person with more than 1,000 voice messages in their conversations leaves the rest of the audio in R2 as orphans until the sweep script exists (a privacy residue, stated and bounded to that extreme case); the deletion itself is never blocked.
- **A sender needs Apple's speech pack for the language they speak (R9).** Thai is usually on an iPhone already (it was on the owner's); Russian was not. The pack is installed by the person's tap on the card, its size is unknown, and the system may drop a pack that is not installed system-wide once the app's reservation is released (measured: Russian, gone within four minutes), so a Russian sender who is offline and has no pack sends audio only until they are online again, and one who is online may need a tap on Download again for a later message. Someone who dictates in Russian on their iPhone already has the pack installed system-wide, as the owner's Thai pack is; the first TestFlight round with his Russian contact shows how often this happens.
- **A writing-down briefly lends one of the app's five reserved speech locales** (the dubbing's). The span gives it back; if the app is killed inside the span, dubbing reserves the locale again the next time it needs it, as `SpeechAnalyzerTranscriber` already does.
- **The real engine can only be proven on a phone.** The Simulator has no speech assets, so the unit tests use fakes for the Speech framework and the phone check (Rollout 6) is where the real Dictation is exercised.
- **Apple Translation between Thai and Russian** may need two language packs on the listener's iPhone (through English). The first message then shows the existing "models aren't installed" caption.
- **Permissions (R9):** a first recording asks for the microphone only; voice messages never ask for Speech Recognition. The microphone and camera texts must be true.
- **The inbox's last-message preview** shows a voice message as "Voice message 0:12" always, but the message list stays the only place its text is translated (the existing limit that the inbox preview is not translated until the conversation is opened).
- **Owner's inputs for Task 0:** the owner's Thai recordings; the Russian voice notes and the checking, which he said he can ask his contact for (2026-12-02); and his yes before the phone is used. Nothing touches the phone until he says to start.

## Left to the builder

- The two small seams over the Speech framework (assets and dictation) and the exact code of the writing-down span (R9: the behaviour is fixed in Amendment R9, the shape is the builder's).
- The recorder settings that keep 60 seconds well under 0.5 MB, and how interruptions and the audio session are handled.
- The exact SQL of the voice send and audio statements, and the error strings and statuses inside the shapes above.
- Where the audio coordinator, the cache and the recorder live under the layer rules, and how the doubles are wired in the composition root.
- The card's layout and its states inside the existing bubble style, and the Thai of every new string (for the owner to review).
- The recomputed deletion cap and its test, and the exact shape of the PGlite run.
- ADR-015, and the README and ARCHITECTURE lines for the new routes.
