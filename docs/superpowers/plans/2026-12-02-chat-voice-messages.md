# Chat Voice Messages Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Built task by task on the branch `worktree-chat-voice-messages`, merged into `main` as `cd937be` on 2026-12-05, migration 026 applied to production on 2026-12-07 and the Worker (version `fdbe6fa8`, rollback `6d80ab13`) deployed the same day; the record is `docs/adr/015-chat-voice-messages.md`.

**Goal:** A person records a voice message in a 1:1 chat, reviews what their iPhone wrote down, and sends it; the listener plays the real voice, reads the message in their own language, and can hear that translation spoken by their iPhone.

**Architecture:** The sender's iPhone records an m4a and writes the speech down on the device (Apple's `DictationTranscriber` for both Thai and Russian: a two-row engine table from Task 0's measurement and the owner's decision of 2026-12-03). One multipart request to a new Worker route stores the audio in R2 under a private key and the text and length in Postgres through the existing one-statement send; a second, authenticated route serves the audio to the two people only. The listener's iPhone translates `body` with the existing chat translation (a declared language wins over guessing) and speaks the result with `AVSpeechSynthesizer`. No audio or text ever goes to a speech or translation service.

**Tech Stack:** Cloudflare Worker (TypeScript, Neon over HTTP, R2 `VIDEOS`), PostgreSQL migration 026, Swift/SwiftUI iOS 27.0 (`@Observable`, Swift Testing, XCUITest), `AVAudioRecorder`/`AVAudioPlayer`/`AVSpeechSynthesizer`, `DictationTranscriber` through `SpeechAnalyzer` and `AssetInventory` (Speech framework; no Speech Recognition permission), `NLTokenizer` (Thai word spaces).

**Spec:** `docs/superpowers/specs/2026-12-02-chat-voice-messages-design.md` (approved by the owner 2026-12-02 and amended 2026-12-03 by its *Amendment R9* after Task 0; the spec wins over this plan where they differ).

## Global Constraints

- iOS deployment target **27.0**; **no new third-party package**; speech recognition **on-device only**: Apple's `DictationTranscriber` with its language pack on the iPhone (the pack is an Apple-managed download; audio and text never leave the iPhone), never a network fallback, and no audio or transcript to any speech or translation service. **Voice messages use no Speech Recognition permission and no Whisper or `SFSpeechRecognizer` code** (spec *Amendment R9*).
- `Scripts/check-layers.sh --strict` passes with **no new exception**: Domain imports Foundation only; Data does not import SwiftUI; Presentation names no Data type; a `*View.swift` names no use case or repository.
- Every new string has an English and a Thai text (`LocalizationCatalogTests`); the implementer writes the Thai, the **owner reviews it before any TestFlight build**.
- Worker: one Neon statement per call (the send stays one CTE); Workers Free = 50 subrequests per invocation (ADR-011); R2 key `chat-audio/<random uuid>.m4a`, never reachable through `GET /v1/media/*`; the audio key never appears in any JSON, header or log line.
- Limits (spec values, verbatim): file 1 to 1,000,000 bytes; request cap 1.25 MB (`1.25 * 1024 * 1024`); `durationMs` integer 1 to 60,000; `body` 0 to 3,000 characters (`''` = audio only); route scope `chat-voice-send` 10 per 60 s; audio reads under `chat-read`; at most 60 s per recording, under 1 s dropped.
- Account deletion **never blocks on voice**: no cap answering 409; 11 fixed calls; `MAX_CLIPS_PER_DELETION` = 17.
- Permission texts (English, verbatim): Microphone "Marauders uses the microphone only when you record a voice message in a chat."; Speech: **unchanged** (it stays about dubbing, because Dictation asks for no Speech Recognition permission); Camera "Marauders never uses the camera. This notice exists only because a library it includes contains code that can ask for camera access, which the app does not call."
- **Test commands.** Worker, from `backend/`: `npm run test:chat`, `npm run test:account-deletion`, `npm run test:scripts`, `npm run typecheck`; everything: `npm test`. App, from the repo root, on the **iOS 27.2 simulator** (never the phone unless the owner asks): `xcodebuild test -project Marauders-ios/Marauders.xcodeproj -scheme "Marauders Production" -destination 'platform=iOS Simulator,id=902C645A-22D9-47F3-86B0-3E4623B6B2A9' -only-testing:MaraudersTests/<Suite>` (UI: `-only-testing:MaraudersUITests/<Class>/<test>`). Write each `-only-testing:` out; read the `Test run with N tests` / `Executed N tests` line, because a filter that matches nothing still says `TEST SUCCEEDED`. A whole UI run takes 15 to 30 minutes: run only the named tests in a task.
- **Commits** go on the worktree branch only. The merge into `main`, the PGlite proof, migration 026, the Worker deploy, the push, the phone and the TestFlight build are the owner's separate yeses (*Rollout*), never a task step.
- New Swift files need no `project.pbxproj` entry (the three source folders are synchronized groups); only the permission texts touch it (Task 16).

## Review Focus

The six failure modes the spec implies and its test list does not name, most likely first; each has a test in the task named.

1. **A recording ends in any way but a clean stop (interruption, cancel, failed start, the app backgrounded) and leaves the audio session in recording mode**, so the feed is silent or ducked afterwards. *Task 7.*
2. **A message with no text** (audio only, `body ''`) reaches code that assumes text: the translation queue, the caption, the VoiceOver label, the inbox preview, the unsent preview. *Tasks 11 and 14.*
3. **A stale or doubled result**: a transcript of an earlier language or recording landing on the current card; Send tapped twice; a retry after a lost answer. *Tasks 10 and 11.*
4. **A person with more than 1,000 voice messages, or a deletion retried after a half-finished one**, blocks or half-deletes the account. *Task 5.*
5. **Chat audio or its key reachable outside the two people**: a block, an unfollow, another conversation's message id, a text message's id, the public media route, a JSON field, a log line. *Tasks 2 and 4.*
6. **A lent speech locale is not given back** (a cancel or chip change mid-span, a throwing or hanging engine, a failed install): dubbing then loses one of its five reserved locales. *Task 8.*

## Decisions this plan makes inside the spec's latitude

1. Message projections (send, inbox, page) select only `audio_duration_ms`; `audio_key` is read by exactly two statements, the audio route's and the deletion listing, so `chatMessageJSON` cannot leak it by construction.
2. The two voice columns are bound with explicit casts (`::text`, `::integer`): an untyped parameter in an `INSERT … SELECT` list is text and Postgres will not assign it to an integer column.
3. The app adds a separate `ChatVoiceRepository` protocol; `DefaultChatRepository` and `UITestChatRepository` conform to both it and `ChatRepository`, so no existing fake of `ChatRepository` changes.
4. **A review card survives leaving the conversation** (composers live in a registry in `ChatServices`, reset at sign-out); a recording still running when the screen goes is stopped into the card, as an interruption is; playback and speech stop. This keeps the spec's list of when the file is deleted (✕, Record again, a successful send, sign-out, the launch sweep) true.
5. While recording, Play and Listen are disabled. Tapping Send while the text is still being written sends the audio only.
6. **Voice messages ask for no Speech Recognition permission** (R9: Dictation needs none), so the card has no permission-denied state and the Speech usage text stays as it is.
7. Recorder settings: AAC-LC, mono, 16,000 Hz, 32,000 bit/s (240,000 bytes per 60 s).
8. On the voice route 400, 413 and 422 all become `ChatError.invalidVoice`, which is not retryable.
9. UI-test seeds for received voice messages sit behind the launch argument `UITEST_CHAT_VOICE_SEED`, so no existing UI test changes.
10. **Nothing downloads without a tap** (R9, spec rule 3): `transcribe(…, installingPack: false)` answers `.packMissing` when the pack is absent; the card's **Download** repeats the call with `installingPack: true`, which installs the pack and writes the file down in one span. There is no download at the start of a recording.
11. **Every writing-down is one span** (R9, spec rule 4) inside `ChatVoiceTranscriber`: lend a locale when the app holds the maximum, reserve, check `installedLocales`, run, release, give the lent one back; spans never overlap, and the cleanup runs in an unstructured task so a cancelled caller still restores.
12. **The Thai word spaces are inserted in Task 8**, in the transcriber's text step, so the card, the stored `body` and the translation all see the same spaced text (spec rule 5). The Task 0 report's label "Task 12" for this was a mis-number.
13. The Speech framework sits behind two small seams (`VoiceSpeechAssets`, `VoiceDictating`) so the unit tests run on the Simulator, which has no speech assets; the real implementations are proven only by the phone check.

## File map

- **Worker (`backend/`)**: `sql/026_chat_voice.sql` (new); `src/db/chats.ts`, `src/routes/chats.ts`, `src/requestBody.ts`, `src/index.ts`, `src/db/accountDeletion.ts`, `src/routes/deleteAccount.ts` (changed); `src/routes/chatVoice.ts` (new: both handlers and their constants); tests `test/chat/voiceReads.test.ts`, `voiceSend.test.ts`, `voiceAudio.test.ts` (new), `test/chat/support.ts`, `test/fakes/bucket.ts`, `test/accountDeletion.test.ts`, `test/scripts/migrations.test.mjs` (changed).
- **App Domain**: `Entities/Chat.swift` (changed), `Entities/ChatVoice.swift`, `Entities/VoiceTranscriptionPlan.swift`, `Repositories/ChatVoiceRepository.swift`, `UseCases/ChatVoiceUseCases.swift`, `Services/{VoiceRecording,VoiceTranscribing,VoicePlaying,SpeechSpeaking}.swift` (new).
- **App Data**: `API/ChatAPIClient.swift`, `API/APIConfiguration.swift`, `Repositories/DefaultChatRepository.swift`, `Repositories/UITestChatRepository.swift` (changed); `Services/{ChatVoiceRecorder,ChatVoiceTranscriber,VoiceTranscriptText,ChatVoicePlayer,ChatSpeechSpeaker,ChatVoiceCache,UITestChatVoiceServices}.swift` (new).
- **App Presentation/Chat**: `ChatAudioCoordinator`, `ChatVoicePlayback`, `ChatVoiceComposer` (+ registry), `ChatSpokenLanguageStore`, `ChatListenModel`, `ChatVoiceBubble`, `ChatVoiceComposerView` (new); `ChatOutbox`, `ChatServices`, `ChatMessageRow`, `ChatRowDisplay`, `ChatConversationView`, `ChatInboxView`, `ChatInboxViewModel`, `ChatTranslationModel` (changed). Composition: `AppDependencyContainer.swift`.

---

### Task 0: The speech gate: DONE 2026-12-03 (run by the controller with the owner, no implementer, no product code)

**Result.** Measured on the owner's iPhone 16 Pro Max (iOS 27.2.1); the report is `.superpowers/sdd/2026-12-02-chat-voice-messages/task-0-report.md`. **The STOP is resolved:** the owner decided "สร้างทั้งสองทิศทาง ใช้ Dictation ทั้งคู่" (build both directions, Dictation for both), recorded as ruling R9 and as the spec's *Amendment R9*, which is binding. Nothing in this task is left to run, and Tasks 1 to 18 are unblocked.

- [x] The owner's yes before the phone was used; the throwaway test code stayed outside the repository.
- [x] Inputs: the owner's Thai voice (11 clips, 9 with a reference text); Russian: 11 clips of public FLEURS read speech (his contact had no voice notes; he said yes to the download), so the Russian gate is the weaker fallback and **the first TestFlight round with his Russian contact is the real Russian gate**.
- [x] Engines run on the phone, online and offline, with the Speech permission on and off: Thai: legacy on-device recognizer, Dictation, Whisper base; Russian: Whisper base, Dictation, legacy.
- [x] Every transcript went through Apple Translation (th→ru, ru→th), online and offline.
- [x] The report is written. Numbers: Dictation Thai CER 7.2 %, Russian 2.8 %; Whisper Thai 33 to 34 %, Russian 5.9 % with non-words in about half the clips; the legacy recognizer keeps only the last segment of a long file.
- [x] **STOP** passed with the owner's decision above.

---

## Part A: the Worker

### Task 1: Migration 026

**Files:**
- Create: `backend/sql/026_chat_voice.sql`
- Modify: `backend/test/scripts/migrations.test.mjs` (pin 026 the way 025 is pinned at lines 160 to 196; the file-count note at line 53 becomes 26)

**Interfaces:**
- Produces: `chat_messages.audio_key TEXT NULL`, `chat_messages.audio_duration_ms INTEGER NULL`, constraint `chat_messages_content_check`: a text row has no key, no length and a body of 1 to 1,000 characters; a voice row has a key, a length of 1 to 60,000 ms and a body of 0 to 3,000 characters. Tasks 2 and 5 read these columns.

- [ ] **Step 1: Write the failing test.** In `migrations.test.mjs`: `026_chat_voice.sql` follows `025_chat.sql`; its statements equal, as exact strings, the six of the spec's *Data (migration 026)* block (`ADD COLUMN IF NOT EXISTS` twice, `DROP CONSTRAINT IF EXISTS` for `chat_messages_body_check` and for `chat_messages_content_check`, then `ADD CONSTRAINT chat_messages_content_check CHECK (…)`); the file contains no `DROP TABLE`, `DROP COLUMN`, `DELETE` or `UPDATE`.
- [ ] **Step 2: Run to verify it fails.** `cd backend && npm run test:scripts` → FAIL (file missing).
- [ ] **Step 3: Create `backend/sql/026_chat_voice.sql`:** a short header comment (additive and re-runnable; the old inline CHECK `chat_messages_body_check` is Postgres's default name, to be confirmed by the PGlite run before production), then the six statements of the spec verbatim.
- [ ] **Step 4: Run to verify it passes.** `npm run test:scripts` → PASS; `npm run typecheck` → clean.
- [ ] **Step 5: Commit.** `git add backend/sql/026_chat_voice.sql backend/test/scripts/migrations.test.mjs && git commit -m "feat(chat): migration 026 adds the voice columns and the content check"`

### Task 2: The chat statements and the message JSON carry voice

**Files:**
- Modify: `backend/src/db/chats.ts` (every place that names `client_id`: the row types at lines 12, 28, 117, 201; `sendChatMessage`'s `existing`, `sent` and final SELECT; the inbox lateral subquery and its mapping; the page statement and its mapping), `backend/src/routes/chats.ts` (`chatMessageJSON`, `handleChatInbox`)
- Create: `backend/test/chat/voiceReads.test.ts`

**Interfaces:**
- Consumes: Task 1's columns.
- Produces (used by Tasks 3, 4):
  - `ChatMessageRow` gains `audio_duration_ms: number | null`.
  - `sendChatMessage(databaseUrl: string, input: { viewerId: string; handle: string; body: string; language: string | null; clientId: string; voice?: { audioKey: string; durationMs: number } | null }): Promise<SendOutcome>`; with `voice` the `sent` insert writes `audio_key` (`::text`) and `audio_duration_ms` (`::integer`); without it, nulls.
  - `export type ChatAudioOutcome = { status: "ok"; audioKey: string } | { status: "no_person" | "no_message" }` and `findChatAudio(databaseUrl: string, input: { viewerId: string; handle: string; messageId: string }): Promise<ChatAudioOutcome>`: one statement: `peer` by handle with the hidden rule (block either way, viewer bound inside the NOT EXISTS), `convo` as the pair's conversation (`LEAST`/`GREATEST` of viewer and peer), then the message `m.id = messageId AND m.conversation_id = convo.id AND m.audio_key IS NOT NULL`. It reads no follow row, so an unfollow does not hide old audio.
  - `chatMessageJSON(row, viewerId)` adds `voice?: { durationMs: number }` when `row.audio_duration_ms != null` and nothing otherwise; the inbox's `lastMessage` carries `voice` too.

- [ ] **Step 1: Write the failing tests** (`voiceReads.test.ts`, the fake Neon driver, `statement`, `folded`, `assertHiddenRule`, `blockRule` from `test/chat/support.ts`):
  - `a text row has no voice key`: the existing JSON shape, `deepEqual`, unchanged.
  - `a voice row answers voice: { durationMs: 12000 }`; `an audio-only row answers body ""`.
  - `the key never leaves`: a row that also carries `audio_key: "chat-audio/x.m4a"` serializes with `JSON.stringify` containing neither `chat-audio`, `audio_key` nor `audioKey`.
  - `the inbox's last message of a voice message carries voice and the transcript in body, and no clientId`.
  - `the send statement writes the voice columns`: for a voice send the recorded values hold the key and `12000`, the text matches `/\?::integer/`; for a text send the same two positions are `null`; the replay and sent branches of the statement both select `audio_duration_ms`.
  - `no statement but the send's insert and the audio lookup names audio_key`: the inbox and page statements do not contain `audio_key`; the send statement has it only inside its `INSERT INTO chat_messages (…)` column list.
  - `findChatAudio is scoped to the pair`: `assert.match(folded(text), blockRule("u.id"))`; `assertHiddenRule(query, { viewer: VIEWER, reports: "none" })`; the text joins `chat_conversations` on `LEAST(?::uuid` and `GREATEST(`, matches `m.conversation_id`, `m.id = ?::uuid` and `audio_key IS NOT NULL`, and does not contain `user_follows`; scripted answers give `ok`, `no_person`, `no_message`.
- [ ] **Step 2: Run to verify they fail.** `cd backend && npm run test:chat` → FAIL.
- [ ] **Step 3: Implement** the signatures above. Add `audio_duration_ms` to each of the places named under Files (the CTE columns, the `UNION ALL` branches, the final SELECT list, the row mapping); write `findChatAudio` as the statement described. Existing fakes that return rows without the column keep working because the JSON helper tests `!= null`.
- [ ] **Step 4: Run to verify they pass.** `npm run test:chat` → PASS (the 61 existing chat tests stay green); `npm run typecheck`.
- [ ] **Step 5: Commit.** `git add backend/src/db/chats.ts backend/src/routes/chats.ts backend/test/chat/voiceReads.test.ts && git commit -m "feat(chat): the chat statements and message JSON carry voice"`

### Task 3: `POST /v1/chats/{handle}/voice`

**Files:**
- Create: `backend/src/routes/chatVoice.ts`, `backend/test/chat/voiceSend.test.ts`
- Modify: `backend/src/requestBody.ts`, `backend/src/routes/chats.ts` (export the text route's catch block), `backend/src/index.ts` (the route, next to the other `chats` matches at lines 418 to 450), `backend/test/fakes/bucket.ts`, `backend/test/chat/support.ts`

**Interfaces:**
- Consumes: Task 2's `sendChatMessage(..., voice)`; `normalizeCommentBody(raw, maxChars)`, `normalizeCommentLanguage`, `withAttempts`, `parseHandle`.
- Produces:
  - `readBoundedBytes(request: Request, maxBytes: number): Promise<Uint8Array>` in `requestBody.ts` (throws `RequestTooLarge` on `Content-Length` or bytes read past the bound); `readBoundedText` is rebuilt on it.
  - `chatSendFailure(error: unknown): Response` exported from `routes/chats.ts`: the existing SQLSTATE mapping (23503 constraint names → 401/404, else logs and 500 `failed to send message`), now shared by both send routes.
  - In `routes/chatVoice.ts`: `CHAT_VOICE_REQUEST_MAX_BYTES = 1.25 * 1024 * 1024`, `CHAT_VOICE_FILE_MAX_BYTES = 1_000_000`, `CHAT_VOICE_MAX_MS = 60_000`, `CHAT_VOICE_BODY_MAX_CHARS = 3000`, and `handleChatVoiceSend(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response>`.
  - Router: `POST /v1/chats/([^/]+)/voice` → Bearer check → `enforceDatabaseRateLimit(env.DATABASE_URL, { scope: "chat-voice-send", limit: 10, windowSeconds: 60 }, userId)` → handler.
  - Test helpers (`test/fakes/bucket.ts`): `FakeBucket.objects: Map<string, string | Uint8Array>`, `failNext(op: "list" | "delete" | "put" | "get", times: number)`, `put(key, value, options?)` (records `{ op: "put", arg: { key, size, options } }` in `calls`), `get(key): Promise<{ body: ReadableStream<Uint8Array>; size: number } | null>`. In `test/chat/support.ts`: `voiceEnv(bucket: FakeBucket): Env` (the shared `env` plus `VIDEOS`), `m4a(size?: number): Uint8Array` (bytes 4 to 7 read `ftyp`), `voiceForm(fields?: Partial<{ file: Blob | null; clientId: string; durationMs: string; body: string; language: string }>): FormData` (valid defaults: `m4a()`, `CLIENT_ID`, `"12000"`, a Thai sentence, `"th"`), `callVoice(path: string, token: string | null, form: FormData | string, bucket: FakeBucket, headers?: Record<string, string>): Promise<Response>`.

Order inside the handler (spec): handle (400) → `Content-Length` over the cap (413) and a bounded byte read → not `multipart/form-data` (400 `expected multipart form data`) → parse (400 `invalid multipart body`) → fields: `file` missing or not a file (400), size 1 to 1,000,000 (422), `audio/mp4` or a `.m4a` name (422), bytes 4 to 7 = `ftyp` (422); `durationMs` not an integer string (400) or outside 1 to 60,000 (422); `clientId` not a UUID (400); `body` absent or blank → `''`, a non-string (400), over 3,000 characters after normalizing (422); `language` through `normalizeCommentLanguage` → `!env.DATABASE_URL` 503 `service configuration incomplete`, `!env.VIDEOS` 503 `storage is not configured` → `env.VIDEOS.put("chat-audio/<crypto.randomUUID()>.m4a", bytes, { httpMetadata: { contentType: "audio/mp4", cacheControl: "private, no-store" } })` (failure: 500 `storage write failed`, no SQL) → `sendChatMessage` with `voice` → the outcome answers exactly as the text route (201 `{ message }`, 200 replay, 404 `profile not found`, 422 `cannot message yourself`, 403 `not mutual`, 409 `try again`, a throw through `chatSendFailure`). On every outcome but `sent`, and on a throw that carries a Postgres SQLSTATE (`error.code` is a string of five characters in `[0-9A-Z]`), the new object is deleted first: `withAttempts(() => env.VIDEOS.delete(key))`, its failure swallowed and logged as one fixed line with no key. **A throw without a SQLSTATE (a timeout, a network or driver error: the statement may have committed and only its answer been lost) keeps the object, logs one fixed line with no key, and still answers 500 `failed to send message` (ruling R15).**

- [ ] **Step 1: Write the failing tests** (`voiceSend.test.ts`; every refusal also asserts the bucket got no `put` and the statements are only the rate limit's counter):
  - `validation matrix` (table-driven): bad handle 400; `Content-Length` over the cap 413 with the body never read; a streamed body with no length over the cap 413; not multipart 400; no file 400; empty file 422; 1,000,001 bytes 422; `audio/mpeg` with `x.mp3` 422; right type, bytes 4 to 7 not `ftyp` 422; `application/octet-stream` with a `.m4a` name accepted; `durationMs` `"abc"` 400, `"0"` 422, `"60001"` 422, `"60000"` accepted; bad `clientId` 400; body of 3,001 characters 422, of 3,000 accepted; body absent and `"   "` both reach the statement as `''`; `language` `"xx"` reaches it as `null`.
  - `a valid request answers 201 with voice: { durationMs: 12000 } and the viewer's clientId`; headers `cache-control: no-store`; **order**: a journal shows `r2:put` before `sql:send`; the put key matches `/^chat-audio\/[0-9a-f-]{36}\.m4a$/`, `contentType` `audio/mp4`, and is the same key bound in the statement's values; two requests put two different keys.
  - `a replay answers 200 with the stored message and deletes the new object` (the bucket's `objects` no longer holds the put key).
  - `every outcome but sent deletes the new object`: `not_found` 404, `self` 422, `not_mutual` 403, `conflict` 409, each with the text route's body.
  - `a thrown statement deletes the object and maps as text does`: `databaseError("23503", "chat_messages_sender_user_id_fkey")` → 401, a conversation FK → 404, any other → 500 `failed to send message`. **R15:** `a throw without a SQLSTATE keeps the object`: a plain `Error` and a `TypeError("fetch failed")` answer 500 `failed to send message`, the bucket still holds the object, and the one logged line contains neither `chat-audio/` nor the transcript.
  - `an R2 put failure answers 500 storage write failed and runs no statement but the rate limit's`.
  - `a cleanup that fails three times does not change the answer`, leaves the object, and no logged line contains `chat-audio/` or the transcript.
  - `the rate limit`: the counter statement carries `chat-voice-send`; a count past 10 answers 429 with `Retry-After`; no token → 401 with nothing else run.
- [ ] **Step 2: Run to verify they fail.** `cd backend && npm run test:chat` → FAIL.
- [ ] **Step 3: Implement** the helpers and the route as specified above; wire the router; `readBoundedBytes` accumulates chunks like `readBoundedText` and the handler parses with `new Request(request.url, { method: "POST", headers: request.headers, body: bytes }).formData()`.
- [ ] **Step 4: Run to verify they pass.** `npm run test:chat` → PASS; `npm run test:account-deletion` (the fake bucket changed) → PASS; `npm run typecheck`.
- [ ] **Step 5: Commit.** `git add backend/src backend/test && git commit -m "feat(chat): POST /v1/chats/{handle}/voice stores the audio first and cleans up when nothing was sent"`

### Task 4: `GET /v1/chats/{handle}/messages/{messageId}/audio`, and the public media route stays shut

**Files:**
- Modify: `backend/src/routes/chatVoice.ts`, `backend/src/index.ts` (a `GET` match on `/^\/v1\/chats\/([^/]+)\/messages\/([^/]+)\/audio$/` under `chat-read`, 120 per 60 s)
- Create: `backend/test/chat/voiceAudio.test.ts`

**Interfaces:**
- Consumes: Task 2's `findChatAudio`; Task 3's `FakeBucket.get`/`callVoice` helpers.
- Produces: `handleChatAudio(request: Request, env: Env, rawHandle: string, rawMessageId: string, viewerId: string): Promise<Response>`: handle 400; message id not a UUID 400 `invalid message id`; no `DATABASE_URL` or `VIDEOS` 503; `no_person` 404 `profile not found`; `no_message` 404 `message not found`; then `env.VIDEOS.get(key)`: null 404 `message not found`, a throw 500 `failed to load audio` (logged without the key), else 200 with `content-type: audio/mp4`, `content-length`, `cache-control: private, no-store`, `x-content-type-options: nosniff`. Never 403. `Range` is ignored (200 whole file); `HEAD` is not routed (405 from the router's fall-through).

- [ ] **Step 1: Write the failing tests** (`voiceAudio.test.ts`):
  - `a participant gets the bytes and the four headers`; the body equals what the fake bucket holds.
  - `no token is 401` and nothing else runs; the counter carries `chat-read`.
  - `no_person` → 404 `profile not found` and `no_message` → 404 `message not found`, each with **no bucket call**; a missing object → 404 `message not found`; across every scripted case the status is never 403.
  - `the statement keeps the hidden rule and the pair scope` (**Review Focus 5**; the same pins as Task 2's `findChatAudio` test, here through the route): a stranger has no conversation row (the pair comes from the viewer's id and the handle's account only), another conversation's message and a text message have no match (`m.conversation_id` and `audio_key IS NOT NULL`), an unfollow changes nothing (no `user_follows`). The fake driver runs no SQL, so each of these is also proven on PostgreSQL in the Rollout's PGlite step.
  - `Range: bytes=0-9` still answers 200 with the whole length; `HEAD` answers 405.
  - `the answer and logs never contain the key`: a failing `get` logs a fixed line and answers 500 without it.
  - `GET and HEAD /v1/media/chat-audio/<uuid>.m4a answer 400 invalid media path` and touch no bucket (**the public route must not learn chat audio**).
- [ ] **Step 2: Run to verify they fail.** `cd backend && npm run test:chat` → FAIL.
- [ ] **Step 3: Implement** `handleChatAudio` and the router entry; do not touch `assertMediaObjectKey`.
- [ ] **Step 4: Run to verify they pass.** `npm run test:chat` → PASS; `npm run typecheck`.
- [ ] **Step 5: Commit.** `git commit -am "feat(chat): an authenticated audio route for the two people of a conversation"` (after `git add backend/test/chat/voiceAudio.test.ts`).

### Task 5: Account deletion removes chat audio and never blocks on it

**Files:**
- Modify: `backend/src/db/accountDeletion.ts`, `backend/src/routes/deleteAccount.ts` (the new step, `MAX_CLIPS_PER_DELETION`, its comment), `backend/test/accountDeletion.test.ts` (the `Scene` responder, the "cap on clips" tests at lines 427 to 510, new tests)

**Interfaces:**
- Consumes: Task 1's columns; `withAttempts`.
- Produces: `listVoiceKeysForDeletion(databaseUrl: string, userId: string, limit: number): Promise<{ keys: string[]; total: number }>`: one statement over every `chat_conversations` row where the person is `user_low` or `user_high`, joined to `chat_messages` with `audio_key IS NOT NULL`, **both directions**, `ORDER BY m.created_at, m.id`, `LIMIT limit`, selecting `m.audio_key` and `count(*) OVER () AS total` (a bigint, so `Number(row.total)`); `export const MAX_VOICE_OBJECTS_PER_DELETION = 1000` and `MAX_CLIPS_PER_DELETION = 17` in `deleteAccount.ts`.

Where it sits: read next to the clip listing, after the 409 check for clips and before Apple (a failure answers 500 `failed to delete account`, before anything outside is touched); the delete runs in `runDeletion`'s file step after the clips' objects, one `withAttempts(() => env.VIDEOS.delete(keys))`, skipped when there are none (a failure there is the existing 502 `failed to remove files`, account kept). When `total > keys.length` one line is logged after the delete succeeds: `account deletion: <leftover> voice messages are left in storage for a later sweep`, with the number and nothing else. Rewrite the cap's comment: 11 fixed calls (the 9 of the comment plus the voice listing and the one R2 delete), 2 per clip, 17 plain clips = 45 calls, 5 spare.

- [ ] **Step 1: Write the failing tests** in `accountDeletion.test.ts`: first extend `Scene` with `voiceKeys: string[] = []` and a responder branch `/FROM chat_messages/` returning `{ audio_key, total }` rows cut at `Number(query.values[1])`; then:
  - `deletes the audio of both directions before the account statement`: a journal shows the audio `r2:delete` before `db:delete`; the keys are gone from the bucket; the statement text names `user_low` and `user_high`, `audio_key IS NOT NULL`, `ORDER BY m.created_at, m.id`, and its limit value is 1000.
  - `a person with 1,205 voice messages is still deleted` (**Review Focus 4**): 204; exactly one `delete` call carrying 1,000 keys; `deleteStatements()` is 1; exactly one logged line, containing `205` and no key and no user id; 205 objects stay.
  - `a deletion retried after a half-finished one completes and repeats the same delete safely` (run twice on a fresh `db` whose final statement failed the first time; **ruling R16**): the second run lists the SAME first 1,000 keys (oldest first, deterministic: nothing records which objects are already gone, so a retry cannot reach the next 1,000), deletes them again (an R2 delete of a missing key is not an error), logs the leftover line again and answers 204. The scene's listing keeps returning the first 1,000 keys of `voiceKeys` on both runs; do not make it forget keys the bucket already dropped.
  - `audio delete failing three times answers 502 and keeps the account` (a scene with no avatar and no clips so the voice delete is the only bucket delete; `failNext("delete", 3)`; `deleteStatements()` is 0).
  - `the voice listing failing answers 500 before Apple is called` (`appleCalls` empty, no bucket call).
  - **Budget:** `FIXED_CALLS = 11`; the cap test seeds at least one voice key and asserts `subrequestsOf(scene) === FIXED_CALLS + 2 * MAX_CLIPS_PER_DELETION` and `<= 50 - ROOM_FOR_RETRIES`; the HLS test follows; a new `a person with no voice messages makes 10 calls` (the delete is skipped); the 409 tests use `MAX_CLIPS_PER_DELETION` as before.
  - `no chat message is ever the reason for a 409`: with 5,000 keys scripted, the answer is 204, never 409.
- [ ] **Step 2: Run to verify they fail.** `cd backend && npm run test:account-deletion` → FAIL.
- [ ] **Step 3: Implement** the signatures above and the step as described. The other `test/accountDeletion*.test.ts` files that run the whole route have scenes that answer statements by pattern; each needs the same `chat_messages` branch (returning `[]`) or it throws "unexpected query".
- [ ] **Step 4: Run to verify they pass.** `npm run test:account-deletion` → PASS (every `accountDeletion*.test.ts`); `npm test` → PASS (the whole Worker suite).
- [ ] **Step 5: Commit.** `git commit -am "feat(account): deleting an account removes its chat audio and never waits on it"`

---

## Part B: the app

### Task 6: Domain and API for voice messages

**Files:**
- Modify: `Marauders-ios/Marauders/Domain/Entities/Chat.swift`, `Data/API/APIConfiguration.swift` (after `chatReadURL`), `Data/API/ChatAPIClient.swift`, `Data/Repositories/DefaultChatRepository.swift`, `Data/Repositories/UITestChatRepository.swift` (a minimal conformance now, seeds in Task 13), `Resources/Localizable.xcstrings`
- Create: `Domain/Repositories/ChatVoiceRepository.swift`, `Domain/UseCases/ChatVoiceUseCases.swift`, `MaraudersTests/ChatVoiceAPITests.swift`, `MaraudersTests/ChatVoiceUseCaseTests.swift`

**Interfaces:**
- Consumes: `HTTPClient.upload(_:multipart:)`, `HTTPMultipartPart.field/.fileAt`, the Worker routes of Tasks 3 and 4.
- Produces (all later tasks):
  - `struct ChatVoice: Hashable, Sendable { let durationMs: Int }` with `var durationText: String` ("0:12"; 1 ms → "0:01", 12,000 → "0:12", 59,600 and 60,000 → "1:00").
  - `ChatMessage.voice: ChatVoice?` (last init parameter, default nil).
  - `struct ChatVoiceRecording: Equatable, Sendable { let fileURL: URL; let durationMs: Int }`; `struct ChatVoiceDraft: Equatable, Sendable { let recording: ChatVoiceRecording; let transcript: String; let language: String? }`.
  - `ChatRules`: `maxVoiceMilliseconds = 60_000`, `minVoiceMilliseconds = 1_000`, `maxVoiceTranscriptCharacters = 3000`, and `static func normalizedVoiceTranscript(_ raw: String) -> String?` (blank → `""`; trimmed text; `nil` when over 3,000 characters).
  - `ChatError.invalidVoice` with `errorDescription` "This voice message can't be sent."
  - `protocol ChatVoiceRepository: Sendable { func sendVoiceMessage(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage; func downloadVoiceAudio(handle: String, messageID: UUID) async throws -> Data }`.
  - `struct SendChatVoiceMessageUseCase { init(repository: ChatVoiceRepository); func execute(handle: String, draft: ChatVoiceDraft, clientID: UUID) async throws -> ChatMessage }` (throws `invalidVoice` for a length outside 1 to 60,000 ms or a transcript `normalizedVoiceTranscript` refuses) and `struct FetchChatVoiceAudioUseCase { init(repository: ChatVoiceRepository); func execute(handle: String, messageID: UUID) async throws -> Data }`.
  - `APIConfiguration.chatVoiceURL(handle: String) throws -> URL` (`v1/chats/<handle>/voice`) and `chatAudioURL(handle: String, messageID: UUID) throws -> URL` (`v1/chats/<handle>/messages/<uuid>/audio`), both percent-encoding the handle as `chatReadURL` does.
  - `ChatAPIClient.sendVoiceMessage(handle:draft:clientID:)` (POST, multipart: `.fileAt(name: "file", filename: "voice.m4a", mimeType: "audio/mp4", url:)`, fields `clientId`, `durationMs`, `body` and, only when the draft has text and a language, `language`; timeout 60 s) and `downloadVoiceAudio(handle:messageID:)` (GET, returns the body). Status mapping as the text route plus 400, 413 and 422 → `invalidVoice` on the voice route. `MessagePayload` decodes an optional `voice: { durationMs }` into `ChatMessage.voice`.

- [ ] **Step 1: Write the failing tests.**
  - `ChatVoiceAPITests`: the multipart body has exactly the parts above (names, filename, mime type, the file part pointing at the draft's URL); `language` is absent for an audio-only draft; the request is POST to `…/voice` with the Bearer header; 201 and 200 decode the message with `voice.durationMs`; statuses 400, 413, 422 → `invalidVoice`, 401 → `signInRequired`, 403 → `notMutual`, 404 → `notFound`, 409 → `tryAgain`, 429 → `rateLimited`, 500 → `serverError(500)`; `downloadVoiceAudio` returns the body for 200 and maps 404 to `notFound`; a page of messages decodes `voice` for one message and nil for another; no sign-in → `signInRequired` and no request.
  - `ChatVoiceUseCaseTests`: the use case refuses a length of `0` and of `60_001` ms and a transcript of 3,001 characters with `invalidVoice`, without calling the repository (the Worker accepts 1 ms; the 1 s floor is the recorder's); it passes `""` through and trims text; `ChatVoice.durationText` for the table above; `normalizedVoiceTranscript` for blank, padded and over-long text.
- [ ] **Step 2: Run to verify they fail.** `xcodebuild test … -only-testing:MaraudersTests/ChatVoiceAPITests -only-testing:MaraudersTests/ChatVoiceUseCaseTests` → FAIL (does not compile).
- [ ] **Step 3: Implement** the types, URL builders, client methods and conformances; `DefaultChatRepository` passes both calls to the client; `UITestChatRepository` gets a minimal `ChatVoiceRepository` (a send appends a voice message, a download returns a tiny fixed m4a). Add the one string with its Thai: "This voice message can't be sent.".
- [ ] **Step 4: Run to verify they pass.** The two suites, then `ChatAPIClientTests`, `ChatUseCaseTests`, `LocalizationCatalogTests`; `Marauders-ios/Scripts/check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): domain and API for voice messages"`

### Task 7: The recorder

**Files:**
- Create: `Domain/Services/VoiceRecording.swift`, `Data/Services/ChatVoiceRecorder.swift`, `MaraudersTests/ChatVoiceRecorderTests.swift`

**Interfaces:**
- Consumes: `ChatVoiceRecording` (Task 6).
- Produces:
  - `enum VoiceRecordingPermission { case undetermined, granted, denied }`; `enum VoiceRecordingEnd { case reachedLimit, interrupted, failed }`; `enum VoiceRecordingError: Error { case cannotStart }`.
  - `@MainActor protocol VoiceRecording: AnyObject { var permission: VoiceRecordingPermission { get }; func requestPermission() async -> Bool; func start() throws; var elapsedMs: Int { get }; func stop() -> ChatVoiceRecording?; func cancel(); func discard(_ recording: ChatVoiceRecording); var onEnded: (@MainActor (VoiceRecordingEnd, ChatVoiceRecording?) -> Void)? { get set } }`.
  - `final class ChatVoiceRecorder: VoiceRecording` over `AVAudioRecorder` and `AVAudioApplication` (permission), with two small internal seams (the recorder engine and the audio session) so tests run without a microphone; `static let settings: [String: Any]` (AAC-LC, 1 channel, 16,000 Hz, 32,000 bit/s); `static func sweepLeftovers(in directory: URL)`. Files live in `<temporaryDirectory>/chat-voice-recordings/<uuid>.m4a`.

Behaviour to build: `start()` remembers the session's category, mode and options, sets `.playAndRecord`, activates, records with `record(forDuration: 60)`; the delegate's finish at the limit calls `onEnded(.reachedLimit, recording)`; an interruption, a route loss or the app backgrounding calls `onEnded(.interrupted, recording)` with what was captured; **every way out restores the remembered category, mode and options**: `stop()`, `cancel()`, an end by the system, a `start()` that throws.

- [ ] **Step 1: Write the failing tests** (`ChatVoiceRecorderTests`, fake engine and fake session):
  - `the settings are speech grade`: format AAC (`kAudioFormatMPEG4AAC`), 1 channel, 16,000 Hz, bit rate × 60 / 8 ≤ 500,000 bytes (240,000); an `AVAudioRecorder(url:settings:)` built from them does not throw and reports 1 channel and 16,000 Hz.
  - `start sets playAndRecord and stop restores the remembered category, mode and options`; the same restore happens after `cancel()`, after `onEnded(.interrupted, …)`, after `onEnded(.reachedLimit, …)` and after a `start()` that throws (**Review Focus 1**).
  - `stop returns the file and the engine's length in ms`; `cancel deletes the file`; `discard deletes a given recording's file`.
  - `permission maps undetermined, granted, denied`; `requestPermission returns false when denied`.
  - `an end by the system hands over what was captured`, and `nil` when the engine captured nothing.
  - `sweepLeftovers deletes every file of the folder` and leaves other folders alone.
- [ ] **Step 2: Run to verify they fail.** `-only-testing:MaraudersTests/ChatVoiceRecorderTests` → FAIL.
- [ ] **Step 3: Implement** `VoiceRecording` and `ChatVoiceRecorder` as above.
- [ ] **Step 4: Run to verify they pass.** The suite; `check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): a voice recorder that always hands the audio session back"`

### Task 8: Writing the speech down

**Files:**
- Create: `Domain/Entities/VoiceTranscriptionPlan.swift`, `Domain/Services/VoiceTranscribing.swift`, `Data/Services/ChatVoiceTranscriber.swift` (the transcriber, its span, its two seams and their Apple implementations), `Data/Services/VoiceTranscriptText.swift`, `MaraudersTests/VoiceTranscriptionPlanTests.swift`, `MaraudersTests/ChatVoiceTranscriberTests.swift`, `MaraudersTests/VoiceTranscriptTextTests.swift`

**Interfaces:**
- Consumes: `ChatVoiceRecording` and `ChatRules.normalizedVoiceTranscript` (Task 6). **Spec *Amendment R9* is binding for this task.** Patterns to follow, not to reuse: `Data/Services/SpeechAnalyzerTranscriber.swift` (how the app drives `SpeechAnalyzer` and reserves a locale with `AssetInventory`) and `Data/Services/AppleLanguageModelManager.swift` (`installSpeechModel`: `assetInstallationRequest`, `downloadAndInstall`, progress from `request.progress.fractionCompleted`). The measured reference for the exact Speech calls is the throwaway probe `/Users/tiscomacnb2486/Desktop/Marauders/.superpowers/sdd/2026-12-02-chat-voice-messages/task-0/tools/probe-src/SpeechProbe.swift`, read-only: `DictationEngine` (line 524) for the analysis, `prepareDictation` (line 1200) for status, reserve, lend and install, `releaseReservations` (line 1352) for the release and the restore. It is not product code and is not copied wholesale.
- Produces:
  - `struct VoiceTranscriptionPlan { struct Entry: Equatable, Sendable { let languageCode: String; let localeIdentifier: String }; static let entries: [Entry]; static func entry(forLanguage code: String) -> Entry?; static var enabledLanguageCodes: [String] }` with **exactly two rows, in this order: `th` → `th-TH`, `ru` → `ru-RU`** (both Dictation, preset `.longDictation`). A language leaves the chip by deleting its row.
  - `enum VoiceTranscriptionOutcome: Equatable, Sendable { case text(String), nothingHeard, notEnabled, packMissing, failed }`.
  - `protocol VoiceTranscribing: Sendable { func transcribe(_ recording: ChatVoiceRecording, languageCode: String, installingPack: Bool, progress: @escaping @Sendable (Double) -> Void) async -> VoiceTranscriptionOutcome }`. `installingPack: false` never downloads (a missing pack answers `.packMissing`); `installingPack: true` installs a missing pack inside the same call and reports `0...1` through `progress`.
  - Two seams over the Speech framework, so the unit tests run on the Simulator, which has no speech assets (the shapes are the plan's; the behaviour in the comments is binding): `protocol VoiceSpeechAssets: Sendable { func supports(_ localeIdentifier: String) async -> Bool` (`DictationTranscriber.supportedLocale(equivalentTo:)` is not nil)`; func isInstalled(_ localeIdentifier: String) async -> Bool` (`DictationTranscriber.installedLocales` lists it, compared by `identifier(.bcp47)`; **not** `AssetInventory.status`, which says "supported" for an installed th-TH until it is reserved)`; var maximumReservedLocales: Int { get }` (`AssetInventory.maximumReservedLocales`)`; func reservedLocaleIdentifiers() async -> [String]; func reserve(_ localeIdentifier: String) async throws -> Bool; func release(_ localeIdentifier: String) async -> Bool; func install(_ localeIdentifier: String, progress: @escaping @Sendable (Double) -> Void) async throws }` and `protocol VoiceDictating: Sendable { func dictate(file: URL, localeIdentifier: String) async throws -> String }` (`DictationTranscriber(locale:, preset: .longDictation)` through `SpeechAnalyzer.analyzeSequence(from: AVAudioFile)` and `finalizeAndFinishThroughEndOfInput()`, result texts joined with a space). Their Apple implementations (`AppleVoiceSpeechAssets`, `AppleVoiceDictation`) live in `ChatVoiceTranscriber.swift` and **never request or read the Speech Recognition authorization**.
  - `final class ChatVoiceTranscriber: VoiceTranscribing` with `init(assets: VoiceSpeechAssets = AppleVoiceSpeechAssets(), dictation: VoiceDictating = AppleVoiceDictation(), deadline: Duration = .seconds(45))`; no Whisper, `SFSpeechRecognizer` or `LanguageDetectionModelManaging` code.
  - `enum VoiceTranscriptText { static func spaced(_ text: String, languageCode: String) -> String }`: for `th` only, split with `NLTokenizer(unit: .word)` (language `.thai`) and join the pieces with single spaces, keeping an existing single space as one space, with no leading or trailing space and no character lost (removing every space gives the same string as removing every space of the input); any other language code returns the input unchanged.

**What `transcribe` does, in order:**
1. No row for `languageCode`, or `assets.supports(row.localeIdentifier)` is false → `.notEnabled`; nothing else is called.
2. The pack is not installed (`isInstalled` false) and `installingPack` is false → `.packMissing`; nothing is reserved, lent or read.
3. Otherwise the rest runs as one **span** behind a FIFO gate: spans never overlap (a second call waits for the first span's cleanup; a call cancelled while it waits leaves the gate as it was; an `actor` alone is not enough, its methods are re-entrant at every `await`).
   a. Read `reservedLocaleIdentifiers()`. If it already holds the target, nothing is lent, reserved or released for it. Otherwise, if its count is at least `maximumReservedLocales`, **lend** the first entry that is not the target (`release`; a failed release → `.failed`); then `reserve(target)`; a `false` answer or a throw → give the lent locale back and answer `.failed`.
   b. If the pack is not installed (`installingPack` is true): `install(target, progress:)`; a throw → cleanup and `.failed`. Then check `isInstalled` again; still false → cleanup and `.failed`.
   c. `dictate(file: recording.fileURL, localeIdentifier: target)` with the `deadline`; a throw or the deadline → cleanup and `.failed`.
   d. **Cleanup, always** (success, throw, deadline, cancellation): release the target if this span reserved it, then reserve the lent locale again. A failed cleanup step is logged with `AppLog` (never the text) and never changes the outcome. It runs in an unstructured task that the call awaits, so it finishes even when the caller was cancelled.
4. Text: `VoiceTranscriptText.spaced(text, languageCode:)`, then `ChatRules.normalizedVoiceTranscript`: `nil` (over 3,000 characters) → `.failed`, never cut; `""` → `.nothingHeard`; otherwise `.text`.
5. A cancelled caller gets `.failed` after its cleanup (the composer ignores a late result, Task 10).

- [ ] **Step 1: Write the failing tests.**
  - `VoiceTranscriptionPlanTests`: the table is exactly `th` → `th-TH` then `ru` → `ru-RU`; `entry(forLanguage:)` finds both and is nil for `en` and `uk`; `enabledLanguageCodes` is `["th", "ru"]`.
  - `VoiceTranscriptTextTests`: "เริ่มงานตอนเที่ยง" gains at least one space and removing spaces gives the input back; "สวัสดี ครับ" has no double, leading or trailing space; applying it twice equals applying it once; "5 โมงครึ่ง iPhone" loses no character; "привет как дела" with `ru`, any text with `en`, and `""` come back unchanged.
  - `ChatVoiceTranscriberTests` (fake assets and fake dictation that record every call in order):
    - no row → `.notEnabled` and no call; `supports` false → `.notEnabled`.
    - installed, a free slot: `reserve(th-TH)`, `dictate`, `release(th-TH)`, outcome `.text`.
    - the app holds 5 of 5 and the target is not reserved: the calls are `release(lent)`, `reserve(target)`, `dictate`, `release(target)`, `reserve(lent)`, and the reserved set afterwards equals the set before (**Review Focus 6**).
    - the target is already reserved: no lend, no reserve and no release; only `dictate`.
    - not installed with `installingPack: false` → `.packMissing`, and no reserve and no `dictate`.
    - not installed with `installingPack: true`: `reserve`, `install` (progress 0.5 then 1.0 forwarded in order), `dictate`, `release`; an `install` that throws → `.failed` and the span still releases and restores; `isInstalled` still false after `install` → `.failed`.
    - `reserve` answering `false` and `reserve` throwing → `.failed`, the lent locale given back, no `dictate`.
    - `dictate` throwing → `.failed`, restored; **cancelling the task while `dictate` waits → the restore has happened before `transcribe` returns** (**Review Focus 6**); a `dictate` that never returns → `.failed` after the injected short `deadline`, restored.
    - two overlapping calls: every call of the first span precedes the first call of the second.
    - text: Thai text from the fake comes back spaced; a result over 3,000 characters → `.failed`; "   " → `.nothingHeard`.
- [ ] **Step 2: Run to verify they fail.** The three suites → FAIL (does not compile).
- [ ] **Step 3: Implement** the table, protocol, seams, router, span and `VoiceTranscriptText` as above. `AppleVoiceSpeechAssets` and `AppleVoiceDictation` are not unit-tested (the Simulator has no speech assets); add one construction test that builds `ChatVoiceTranscriber()` with the real defaults without calling the Speech framework. The real engine is proven by the phone check (Rollout).
- [ ] **Step 4: Run to verify they pass.** The three suites; `check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): write a voice message down on the iPhone with Dictation, one span per call"`

### Task 9: Playback, the audio cache and one output at a time

**Files:**
- Create: `Domain/Services/VoicePlaying.swift`, `Data/Services/ChatVoicePlayer.swift`, `Data/Services/ChatVoiceCache.swift`, `Presentation/Chat/ChatAudioCoordinator.swift`, `Presentation/Chat/ChatVoicePlayback.swift`, `MaraudersTests/ChatVoicePlaybackTests.swift`, `MaraudersTests/ChatAudioCoordinatorTests.swift`, `MaraudersTests/ChatVoiceCacheTests.swift`

**Interfaces:**
- Consumes: `FetchChatVoiceAudioUseCase` (Task 6).
- Produces:
  - `@MainActor protocol VoicePlaying: AnyObject { func play(fileURL: URL) throws; func pause(); func resume(); func stop(); var currentTimeMs: Int { get }; var onFinished: (@MainActor () -> Void)? { get set } }` and `ChatVoicePlayer: VoicePlaying` over `AVAudioPlayer` (session `.playback`, as the feed).
  - `struct ChatVoiceCache { init(directory: URL); func url(forMessage id: UUID) -> URL; func contains(_ id: UUID) -> Bool; func store(_ data: Data, forMessage id: UUID) throws; func adopt(_ file: URL, forMessage id: UUID) throws; func discard(_ file: URL); func clear() }`, default directory `Caches/chat-voice/`.
  - `@MainActor @Observable final class ChatAudioCoordinator { enum Output { case voiceMessage, speech, recording }; func register(_ output: Output, stop: @escaping @MainActor () -> Void); func willStart(_ output: Output); func didStop(_ output: Output); func stopAll(); private(set) var isRecording: Bool }`: starting an output stops the others (a recording stops both playback and speech); `stopAll()` is what leaving the conversation calls.
  - `@MainActor @Observable final class ChatVoicePlayback { enum State: Equatable { case idle, loading, playing(progress: Double), paused(progress: Double), failed }; init(player: VoicePlaying, cache: ChatVoiceCache, fetch: FetchChatVoiceAudioUseCase, coordinator: ChatAudioCoordinator); func state(for messageID: UUID) -> State; func toggle(messageID: UUID, handle: String, durationMs: Int) async; func toggleLocal(file: URL, key: UUID, durationMs: Int); func stop(); func reset() }` (`reset` stops and clears the cache).

- [ ] **Step 1: Write the failing tests.**
  - `ChatVoicePlaybackTests` (fake player, fake fetch): first toggle downloads once, stores in the cache and plays; the second toggle on a playing message pauses, the next resumes; a second play of the same message does not download; **a cached file that was purged downloads again**; a failed download is `.failed` and a new tap retries; starting message B pauses A; the state of a message is unchanged by a page merge with the same message (state is keyed by id); `toggleLocal` plays an outbox file without a download; finishing returns to `.idle`; `reset()` stops and empties the cache.
  - `ChatAudioCoordinatorTests`: starting `.voiceMessage` calls the `.speech` stopper and not its own; starting `.recording` calls both; `isRecording` follows `willStart`/`didStop`; `stopAll()` calls all three.
  - `ChatVoiceCacheTests`: store then `contains`; `adopt` moves a file and removes the source; `clear` empties the directory.
- [ ] **Step 2: Run to verify they fail.** The three suites → FAIL.
- [ ] **Step 3: Implement** the signatures; progress is `currentTimeMs / durationMs` sampled by a task the playback owns.
- [ ] **Step 4: Run to verify they pass.** The three suites; `check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): play voice messages from a private cache, one audio output at a time"`

### Task 10: The voice composer (record, review card, remembered language)

**Files:**
- Create: `Presentation/Chat/ChatVoiceComposer.swift` (the model and the registry), `Presentation/Chat/ChatSpokenLanguageStore.swift`, `MaraudersTests/ChatVoiceComposerTests.swift`, `MaraudersTests/ChatSpokenLanguageStoreTests.swift`

**Interfaces:**
- Consumes: `VoiceRecording` (Task 7: `permission`, `requestPermission() async -> Bool`, `start() throws`, `elapsedMs`, `stop() -> ChatVoiceRecording?`, `cancel()`, `discard(_:)`, `onEnded`); `VoiceTranscribing.transcribe(_:languageCode:installingPack:progress:) async -> VoiceTranscriptionOutcome` and `VoiceTranscriptionPlan.enabledLanguageCodes` (Task 8); `ChatAudioCoordinator.willStart(_:)`, `didStop(_:)`, `stopAll()` (Task 9); `ChatVoiceDraft(recording:transcript:language:)` (Task 6).
- Produces:
  - `final class ChatSpokenLanguageStore { init(defaults: UserDefaults = .standard); var last: String? { get set } }` (per iPhone, key `chat.spokenLanguage`).
  - `@MainActor @Observable final class ChatVoiceComposer` with `enum Phase: Equatable { case idle, recording, review }`, `enum TextState: Equatable { case writing, ready(String), nothingHeard, languageNotEnabled, packMissing(progress: Double?), failed, noLanguageChosen }`, and observable `phase`, `elapsedMs`, `recording: ChatVoiceRecording?`, `languageCode: String?`, `textState`, `showsMicrophoneDenied`. `init(recorder: VoiceRecording, transcriber: VoiceTranscribing, languages: ChatSpokenLanguageStore, readingLanguageCode: @escaping () -> String?, coordinator: ChatAudioCoordinator, submit: @escaping @MainActor (ChatVoiceDraft) -> Void, sleep: @escaping (Duration) async throws -> Void)`. Methods: `startRecording() async`, `stopRecording()`, `cancelRecording()`, `chooseLanguage(_ code: String)`, `retryTranscription()`, `downloadPack() async`, `recordAgain() async`, `send()`, `leave()`.
  - `@MainActor final class ChatVoiceComposerRegistry { init(make: @escaping @MainActor (String) -> ChatVoiceComposer); func composer(for handle: String) -> ChatVoiceComposer; func reset() }` (`reset` cancels recordings and discards every card's file).

Rules (spec, plus the plan's decisions 4 to 6): a mic tap asks for permission when undetermined and, when denied, sets `showsMicrophoneDenied`; a recording under 1,000 ms is dropped (file deleted, back to idle); `onEnded(.reachedLimit | .interrupted)` with at least 1,000 ms goes to the card; the card's language starts as `languages.last` if that code is in `VoiceTranscriptionPlan.enabledLanguageCodes`, else the reading language if it is, else none (`.noLanguageChosen`), and writing starts at once; `chooseLanguage` cancels the running job, stores the choice in `languages.last` and writes the same file again, ignoring a late result of the earlier job; `.packMissing` offers `downloadPack()`, which calls the same `transcribe` with `installingPack: true` and a progress closure (progress shows in `.packMissing(progress:)`) and applies the outcome like any other (text, nothing heard, failed; a `.packMissing` answer returns to `.packMissing(progress: nil)`); the first call of every job uses `installingPack: false`; `send()` hands `submit` a `ChatVoiceDraft` whose `transcript` and `language` are those of a `.ready` text and are `""` and `nil` in every other state, then returns to idle (a second `send()` does nothing); `recordAgain()` deletes the file and starts a new recording; `leave()` stops a running recording into the card and calls `coordinator.stopAll()`.

- [ ] **Step 1: Write the failing tests** (fakes for recorder, transcriber, store on an ephemeral `UserDefaults`):
  - Recording: permission undetermined asks once; denied sets `showsMicrophoneDenied` and starts nothing; start calls `coordinator.willStart(.recording)`; elapsed follows the recorder; `stopRecording` under 1,000 ms → idle and the file deleted; 60 s end and an interruption at 1,000 ms or more → review; cancel → idle and the file deleted.
  - Review: language precedence (remembered, then reading, then none → `.noLanguageChosen` and no transcribe call); `.ready` text, `.nothingHeard`, `.languageNotEnabled`, `.packMissing(progress: nil)`, `.failed` each from the matching outcome; **a chip change while writing ignores the first job's late result** and writes the same file again (**Review Focus 3**); `downloadPack` calls `transcribe` with `installingPack: true`, shows its progress, then the text, and a failed install shows `.failed`; every job's first call uses `installingPack: false`; `retryTranscription` after `.failed`.
  - Sending: `send()` with `.ready("สวัสดี")` hands the draft with transcript and language; with `.nothingHeard`, `.failed`, `.writing` it hands `""` and `nil`; `send()` does not delete the file (the outbox owns it from then on); **`send()` twice submits once**; `recordAgain` deletes the first file.
  - `leave()` mid-recording lands on the card with the capture; the registry returns the same composer for `@Friend` and `@friend` (`UserHandle.normalized`) and `reset()` deletes every file.
  - `ChatSpokenLanguageStoreTests`: persists `last` across instances.
- [ ] **Step 2: Run to verify they fail.** The two suites → FAIL.
- [ ] **Step 3: Implement** as specified; the ticking task samples `recorder.elapsedMs` every 250 ms through the injected `sleep`.
- [ ] **Step 4: Run to verify they pass.** The two suites; `check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): the voice composer, its review card states and the remembered language"`

### Task 11: The outbox sends voice items

**Files:**
- Modify: `Presentation/Chat/ChatOutbox.swift`, `Presentation/Chat/ChatInboxViewModel.swift` (the unsent preview), the four construction sites (`Composition/AppDependencyContainer.swift`, `ChatInboxViewModelTests`, `ChatConversationViewModelTests`, `ChatOutboxTests`), `Resources/Localizable.xcstrings`
- Create: `MaraudersTests/ChatOutboxVoiceTests.swift`

**Interfaces:**
- Consumes: `SendChatVoiceMessageUseCase.execute(handle:draft:clientID:) async throws -> ChatMessage` and `ChatVoiceDraft(recording:transcript:language:)` (Task 6); `ChatVoiceCache.adopt(_:forMessage:) throws` and `discard(_:)` (Task 9); `ChatError.invalidVoice`.
- Produces: `ChatOutbox.Item` gains `let voice: Voice?` where `struct Voice: Equatable { let fileURL: URL; let durationMs: Int; let language: String? }` (`body` is the transcript, `""` for audio only); `ChatOutbox.init(send:sendVoice:voiceFiles:holdAwake:now:)` where `voiceFiles` is `ChatVoiceCache` (adopts the file on success, discards it otherwise); `func sendVoice(_ draft: ChatVoiceDraft, to handle: String)`; `Item.previewText: String` (the body for text; `String(localized: "Voice message \(durationText)")` for voice, whatever its body), which the inbox view model uses for `unsentPreview`.

Behaviour: voice and text items of one conversation share its queue and go out one at a time in the order written; `deliver` calls the voice use case with the same `clientID` on a retry and the same file; on success the file is **adopted** into the cache under the message id and the item is removed; `canRetry` is false for `.notFound`, `.notMutual`, `.invalidBody` and `.invalidVoice`; `discard(_:)`, `discard(handle:)` and `reset()` delete the item's file.

- [ ] **Step 1: Write the failing tests** (`ChatOutboxVoiceTests`): a voice item is delivered, removed, handed to the delivery handler and its file adopted under the message's id; a failure leaves `.failed` and the file; **a retry sends the same `clientID` and the same file**; `invalidVoice`, `notMutual`, `notFound` are not retryable; a text and a voice item in one conversation go out in written order, one at a time; `discard`, `discard(handle:)` and `reset()` delete files; **an audio-only item's `previewText` is "Voice message 0:12", not an empty string** (Review Focus 2) and the inbox's `unsentPreview` equals it; the existing outbox, conversation and inbox suites still pass with the new initializer.
- [ ] **Step 2: Run to verify they fail.** `-only-testing:MaraudersTests/ChatOutboxVoiceTests` → FAIL.
- [ ] **Step 3: Implement** and update the four construction sites; add the string "Voice message %@" with its Thai.
- [ ] **Step 4: Run to verify they pass.** `ChatOutboxVoiceTests`, `ChatOutboxTests`, `ChatConversationViewModelTests`, `ChatInboxViewModelTests`, `LocalizationCatalogTests`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): the outbox sends voice messages and keeps their files until they are delivered"`

### Task 12: Listen (the spoken translation)

**Files:**
- Create: `Domain/Services/SpeechSpeaking.swift`, `Data/Services/ChatSpeechSpeaker.swift`, `Presentation/Chat/ChatListenModel.swift`, `MaraudersTests/ChatListenModelTests.swift`
- Modify: `Resources/Localizable.xcstrings`

**Interfaces:**
- Consumes: `ChatAudioCoordinator.register(_:stop:)`, `willStart(_:)`, `didStop(_:)` (Task 9); `NarrationVoiceChoosing.voiceLanguageTag(for: ListeningLanguage) -> String?`; `ChatRowDisplay` (`text`, `caption`, `Caption.translatedFrom`) and `ChatMessage` (`fromViewer`).
- Produces: `@MainActor protocol SpeechSpeaking: AnyObject { func speak(_ text: String, languageTag: String); func stop(); var onFinished: (@MainActor () -> Void)? { get set } }`, `ChatSpeechSpeaker` over `AVSpeechSynthesizer` (session `.playback`); `struct ChatListenOffer: Equatable { let languageTag: String; let languageName: String }`; `@MainActor @Observable final class ChatListenModel { init(speaker: SpeechSpeaking, voices: NarrationVoiceChoosing, coordinator: ChatAudioCoordinator); func offer(for message: ChatMessage, display: ChatRowDisplay, readingLanguage: ListeningLanguage?) -> ChatListenOffer?; func isSpeaking(_ id: UUID) -> Bool; func toggle(messageID: UUID, text: String, offer: ChatListenOffer); func stop() }`.

Rule: an offer exists only when the display shows a translation (its caption is `.translatedFrom`, so "Show originals" and an untranslated message offer nothing), `voices.voiceLanguageTag(for:)` is not nil for the reading language, and the message is not the viewer's own.

- [ ] **Step 1: Write the failing tests:** an offer for a translated message of someone else with a voice installed; none when the message is the viewer's, when there is no voice (nil tag), when the display is as written or shows originals, when the caption is `.failed`/`.modelsNotInstalled`/`.unsupportedPair`; `toggle` speaks exactly the translated text with the offer's tag, again stops it, finishing resets `isSpeaking`; starting speech stops playback through the coordinator and the other way round; `stop()` is idempotent.
- [ ] **Step 2: Run to verify they fail.** `-only-testing:MaraudersTests/ChatListenModelTests` → FAIL.
- [ ] **Step 3: Implement.** Strings with Thai: "Listen in %@", "Stop".
- [ ] **Step 4: Run to verify they pass.** The suite; `LocalizationCatalogTests`; `check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): speak a message's translation aloud on the listener's iPhone"`

### Task 13: Composition and the test doubles

**Files:**
- Modify: `Presentation/Chat/ChatServices.swift`, `Composition/AppDependencyContainer.swift` (the chat block at lines 348 to 376), `Data/Repositories/UITestChatRepository.swift`, `MaraudersTests/ChatCompositionTests.swift`, the construction sites of `ChatServices` in tests
- Create: `Data/Services/UITestChatVoiceServices.swift`

**Interfaces:**
- Consumes: the types and initializers built in Tasks 6 to 12 (read them in the tree). The registry's `make` closure builds each composer with `submit: { outbox.sendVoice($0, to: handle) }`, `readingLanguageCode` from the reading-language store, the shared `ChatSpokenLanguageStore`, recorder, transcriber and coordinator.
- Produces: `@MainActor struct ChatVoiceServices { let composers: ChatVoiceComposerRegistry; let playback: ChatVoicePlayback; let listen: ChatListenModel; let coordinator: ChatAudioCoordinator; func resetForSessionChange() }` (stops every output, resets the registry and the playback, which clears the cache); `ChatServices.voice: ChatVoiceServices`, and `ChatServices.resetForSessionChange()` also resets it. Real wiring outside UI tests (`ChatVoiceRecorder`, `ChatVoiceTranscriber`, `ChatVoicePlayer`, `ChatSpeechSpeaker`, `ChatVoiceCache(Caches/chat-voice)`, `ChatVoiceRecorder.sweepLeftovers` at launch). UI-test doubles: `UITestVoiceRecorder` (writes a tiny fixed m4a, reports 3 s), `UITestVoiceTranscriber` (canned text per language: Thai `"สวัสดี วันนี้เป็นอย่างไรบ้าง"`, Russian `"Привет, как дела сегодня?"`; `UITEST_VOICE_TRANSCRIBE_FAILS` makes it answer `.failed`; `UITEST_VOICE_PACK_MISSING` makes Russian answer `.packMissing` while `installingPack` is false and, when it is true, report progress 0.5 then 1.0 and answer the canned Russian text), `UITestSpeaker` (records what it was asked to say and shows it in an accessibility element `chat.spoken` while UI tests run), a voices double (`UITEST_NO_SPEECH_VOICE` answers nil), and under `UITEST_CHAT_VOICE_SEED` `UITestChatRepository` adds to `@friend` a received Thai voice message (declared `th`, 12 s, Thai text) and a received audio-only voice message (body `""`, 5 s).

- [ ] **Step 1: Write the failing tests** (`ChatCompositionTests`): outside UI tests the container's voice services are the real types, and in UI tests the doubles; `resetForSessionChange()` leaves no composer, no cached file, no output running; each launch argument changes the double as listed; the seeded conversation holds the two voice messages only under `UITEST_CHAT_VOICE_SEED`; `UITestChatRepository` sends a voice message back as a viewer message with the draft's text and `voice`; the download returns the fixed bytes.
- [ ] **Step 2: Run to verify they fail.** `-only-testing:MaraudersTests/ChatCompositionTests` → FAIL.
- [ ] **Step 3: Implement** the wiring and doubles as listed.
- [ ] **Step 4: Run to verify they pass.** `ChatCompositionTests`, `UITestChatRepositoryTests`, `AppDependencyContainerWiringTests`; `check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): wire the voice services and the UI-test doubles"`

### Task 14: Receiving: the voice bubble, the row display, Listen and the inbox row

**Files:**
- Create: `Presentation/Chat/ChatVoiceBubble.swift`
- Modify: `Presentation/Chat/ChatMessageRow.swift` (`ChatMessageRow`, `ChatPendingRow`), `Presentation/Chat/ChatRowDisplay.swift`, `Presentation/Chat/ChatTranslationModel.swift`, `Presentation/Chat/ChatConversationView.swift`, `Presentation/Chat/ChatInboxView.swift`, `Resources/Localizable.xcstrings`, `MaraudersTests/ChatRowDisplayTests.swift`, `MaraudersTests/ChatTranslationModelTests.swift`

**Interfaces:**
- Consumes: `ChatVoicePlayback.state(for:)`, `toggle(messageID:handle:durationMs:) async`, `toggleLocal(file:key:durationMs:)` (Task 9); `ChatListenModel.offer(for:display:readingLanguage:)`, `isSpeaking(_:)`, `toggle(messageID:text:offer:)` (Task 12); `ChatAudioCoordinator.isRecording`, `stopAll()`; `ChatServices.voice` (Task 13); `ChatVoice.durationText` (Task 6).
- Produces: `ChatInboxRow.previewText(translated: String?) -> String` (the inbox view calls it: "Voice message 0:12" for a last message with `voice`, whatever its body or translation; otherwise the translated text, else the body); `ChatRowDisplay.make(message:result:showsOriginals:)` returns, for a voice message whose `body` is empty, the text "No text for this message." marked as a placeholder (`isPlaceholder: Bool`) with no caption; `ChatTranslationModel` never queues a message whose body is blank and answers it `.asWritten`; a view `ChatVoiceBubble` (play/pause, `durationText`, a thin progress bar, a loading and a "Couldn't load this voice message. Tap to try again." state), used by `ChatMessageRow` for delivered voice messages and by `ChatPendingRow` for an outbox item (it plays the local file); under a translated voice message the Listen button `[🔊 Listen in <language>]` when `ChatListenModel.offer` is non-nil; the inbox row shows a `waveform` symbol and "Voice message 0:12" for a last message with `voice` (never the text), and the row's accessibility label uses the same. While `coordinator.isRecording` Play and Listen are disabled. The conversation's `onDisappear` calls `coordinator.stopAll()` (Task 15 replaces it with the composer's `leave()`, which also does).

- [ ] **Step 1: Write the failing tests.** `ChatRowDisplayTests`: a voice message with an empty body shows the placeholder and no caption in every translation result; a voice message with text behaves as text; **a message with a blank body is never queued for translation** (`ChatTranslationModelTests`) and is `.asWritten`; **a voice message declared `ru` is translated from `ru` even when its text is too short for the detector**; a page merge during playback leaves `ChatVoicePlayback` state unchanged (`ChatVoicePlaybackTests`, extended); **`ChatInboxRow.previewText` is "Voice message 0:12" for a voice last message, also when its body has text and when a translation exists, and the text otherwise** (`ChatInboxViewModelTests`, Review Focus 2). View checks are in Task 17.
- [ ] **Step 2: Run to verify they fail.** `ChatRowDisplayTests`, `ChatTranslationModelTests` → FAIL.
- [ ] **Step 3: Implement** the model changes and the views. Accessibility: the bubble is one element, label "Voice message", value its length and state ("Playing" or "Paused"), identifier `chat.voice.bubble`, the play button `chat.voice.play`, Listen `chat.listen`, the retry state tappable; every target at least 44 × 44. Strings with Thai: "No text for this message.", "Voice message", "Play", "Pause", "Playing", "Paused", "Couldn't load this voice message. Tap to try again.".
- [ ] **Step 4: Run to verify they pass.** The suites above plus `ChatConversationViewModelTests`, `ChatInboxViewModelTests`, `LocalizationCatalogTests`; build the app target; `check-layers.sh --strict`.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): show, play and listen to received voice messages"`

### Task 15: Sending: the microphone, the recording bar and the review card

**Files:**
- Create: `Presentation/Chat/ChatVoiceComposerView.swift`
- Modify: `Presentation/Chat/ChatConversationView.swift` (the composer region at lines 283 to 336), `Resources/Localizable.xcstrings`

**Interfaces:**
- Consumes: `ChatVoiceComposerRegistry.composer(for:)` and the composer's API and observable state (Task 10: `startRecording()`, `stopRecording()`, `cancelRecording()`, `chooseLanguage(_:)`, `retryTranscription()`, `downloadPack()`, `recordAgain()`, `send()`, `leave()`; `phase`, `elapsedMs`, `recording`, `languageCode`, `textState`, `showsMicrophoneDenied`); `VoiceTranscriptionPlan.enabledLanguageCodes` (Task 8); `ChatVoicePlayback.toggleLocal(file:key:durationMs:)` (Task 9).
- Produces: `ChatVoiceComposer.TextState.copy(languageName: String) -> String?` (the card's words for every state but `.ready`, which shows the transcript) and `static func ChatVoiceComposer.showsMicrophone(fieldIsEmpty: Bool, canSend: Bool) -> Bool`; the conversation's `onDisappear` now calls the composer's `leave()`; in the composer region, a microphone button (`chat.voice.record`) where the send arrow is while the field is empty and `canSend` is true; text in the field shows the send arrow as today; `canSend` false replaces the whole composer as for text. Recording state: ✕ (`chat.voice.cancel`), a pulsing dot (static under Reduce Motion), `0:12 / 1:00`, stop (`chat.voice.stop`). Review card (`chat.voice.card`): replay (`chat.voice.replay`, through `ChatVoicePlayback.toggleLocal`), length, the language chip (`chat.voice.language`, a menu of `enabledLanguageCodes` by display name), the text area for the seven states (spec table, English texts verbatim; **Download** `chat.voice.download` with progress for the pack; **Try again** for failed), **Record again** (`chat.voice.recordAgain`) and **Send** (`chat.voice.send`, always enabled). A denied microphone shows an alert with **Open Settings**. The view model of the conversation stays text-only; the card submits through the composer's `submit` closure wired to `outbox.sendVoice`.

Strings with Thai (English): "Record a voice message", "Stop recording", "Cancel recording", "Recording, %@ of 1:00", "Replay", "Spoken language", "Record again", "Send voice message", "Writing it down…", "No words heard.", "Can't write down this language yet.", "To write down %@, this iPhone needs a speech pack from Apple.", "Download", "Couldn't write this down.", "Try again", "Choose the language you spoke.", "Microphone Access Is Off", "To record a voice message, allow the microphone for Marauders in Settings.", "Open Settings".

- [ ] **Step 1: Write the failing tests.** Views are covered by the UI tests of Task 17; here pin the pure parts: a unit test for the text-state copy (`ChatVoiceComposer.TextState` → the localized string, with the pack text carrying the language name and no number) and for the mic visibility rule (`field empty && canSend`).
- [ ] **Step 2: Run to verify they fail.** The new test file (`ChatVoiceCardCopyTests`) → FAIL.
- [ ] **Step 3: Implement** the views and wiring; accessibility labels and values on every control (record, stop, cancel, replay, send, record again, the chip with its current language, Download, Try again), Dynamic Type must wrap the card (no clipping at the largest accessibility size).
- [ ] **Step 4: Run to verify they pass.** The new suite, `LocalizationCatalogTests`, build the app target, `check-layers.sh --strict` (no `*View.swift` names a use case or a repository).
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): record, review and send a voice message from the composer"`

### Task 16: The permission texts

**Files:**
- Modify: `Marauders-ios/Marauders.xcodeproj/project.pbxproj` (`INFOPLIST_KEY_NSCameraUsageDescription` and `INFOPLIST_KEY_NSMicrophoneUsageDescription`, in both build configurations: lines 496, 499 and 542, 545; the Speech key at 501 and 547 stays untouched, R9), `Marauders/Resources/InfoPlist.xcstrings` (English and Thai for the two keys)

- [ ] **Step 1: Write the failing test.** Edit the English of the camera and microphone keys in `InfoPlist.xcstrings` to the texts in *Global Constraints*; `LocalizationCatalogTests.theEnglishPermissionTextsOfTheCatalogAreTheBuildSettings` now fails because the build settings differ.
- [ ] **Step 2: Run to verify it fails.** `-only-testing:MaraudersTests/LocalizationCatalogTests` → FAIL on that test only.
- [ ] **Step 3: Change** the two `INFOPLIST_KEY_…` values in both configurations to the same English text; write the Thai of both (the owner reviews); leave the Speech key, its build setting and its Thai as they are.
- [ ] **Step 4: Run to verify it passes.** `LocalizationCatalogTests`, `AppBundleLocalizationTests` → PASS.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "feat(chat): honest camera and microphone permission texts"`

### Task 17: UI tests (simulator, doubles)

**Files:**
- Modify: `MaraudersUITests/MaraudersUITests.swift`, `MaraudersUITests/MaraudersThaiUITests.swift`, `MaraudersUITests/MaraudersAccessibilityUITests.swift`

**Interfaces:**
- Consumes: the identifiers and launch arguments of Tasks 13 to 15 (`UITEST_CHAT_VOICE_SEED`, `UITEST_CHAT_SEND_FAILS_ONCE`, `UITEST_VOICE_TRANSCRIBE_FAILS`, `UITEST_VOICE_PACK_MISSING`, `UITEST_NO_SPEECH_VOICE`).

- [ ] **Step 1: Write the tests** (they fail until Tasks 13 to 15 are in; run them as the proof):
  - `testRecordingAVoiceMessageShowsTheCardAndSendsIt`: open `@friend`, tap `chat.voice.record`, `chat.voice.stop`, the card shows the canned text, tap `chat.voice.send`, a `chat.voice.bubble` appears and no `chat.unsent` remains.
  - `testCancellingARecordingLeavesNothing`: record, `chat.voice.cancel`, the composer is back and there is no bubble.
  - `testAVoiceMessageThatFailedToSendCanBeRetried`: with `UITEST_CHAT_SEND_FAILS_ONCE`, the bubble shows `chat.unsent`, tapping it sends.
  - `testAReceivedVoiceMessageShowsItsTranslationAndListen`: with `UITEST_CHAT_VOICE_SEED` the Thai voice message has a bubble, the English translation and `chat.listen`; tapping it makes `chat.spoken` hold the translation; the audio-only one shows "No text for this message." and no Listen.
  - `testNoVoiceInstalledHidesListen` (`UITEST_NO_SPEECH_VOICE`); `testTheCardOffersTheSpeechPackWhenRussianNeedsIt` (`UITEST_VOICE_PACK_MISSING`: choose Russian on the chip, `chat.voice.download` is shown and Send still works; tapping Download makes the card show the canned Russian text); `testTheCardSaysItFailedAndSendStillWorks` (`UITEST_VOICE_TRANSCRIBE_FAILS`).
  - Thai: `testTheVoiceCardIsThai` (`MaraudersThaiUITests`): the card's strings are Thai.
  - Accessibility: `testTheVoiceControlsAreAtLeast44PointsAndLabelled` (`MaraudersAccessibilityUITests`): record, stop, cancel, replay, chip, send, record again, play and Listen each have a label and a frame of at least 44 × 44.
- [ ] **Step 2: Run to verify they fail or pass as expected.** Each by name: `-only-testing:MaraudersUITests/MaraudersUITests/<test>` (and the Thai and accessibility classes). The one known simulator-only red (`testACommentInAnotherLanguage…`) is the baseline, not a regression.
- [ ] **Step 3: Fix** whatever the tests find in Tasks 13 to 15 (identifiers, states), not the tests, unless a test is wrong.
- [ ] **Step 4: Run again** until the named tests pass.
- [ ] **Step 5: Commit.** `git add -A Marauders-ios && git commit -m "test(chat): UI tests for recording, reviewing, sending and listening to voice messages"`

### Task 18: Docs

**Files:**
- Create: `docs/adr/015-chat-voice-messages.md`
- Modify: `README.md`, `ARCHITECTURE.md` (the routes and the flow, as chat's lines are written), `docs/adr/011-account-deletion.md` (the cap numbers: 11 fixed calls, 17 clips, 45 calls, 5 spare, and that chat audio is removed and never blocks), `docs/adr/014-chat-with-translation.md` (one cross-reference line)

- [ ] **Step 1: Write ADR-015** in the style of ADR-014: status; the decision and the alternatives that did not fit (spec *Approaches considered*); the two routes, the key, the migration; **Task 0's numbers and the engine table that was built** (Dictation for both languages; why Whisper and the legacy recognizer were dropped, with their numbers; the span that lends a speech locale; the pack and its limits; the Thai word spaces; what only the phone can prove); account deletion never blocks and the orphan rule; the privacy residue and the owner's steps (App Store privacy answers "Audio Data" and "Other User Content", a Privacy Policy sentence, the separate privacy-manifest job); known limits (the spec's *Risks*); the rollout order. Leave the PGlite and phone-check results as "not run yet" lines to be filled in at those steps.
- [ ] **Step 2: Update** README and ARCHITECTURE and the two ADRs as listed.
- [ ] **Step 3: Check** that the documents name no stale number: `grep -rn "MAX_CLIPS_PER_DELETION\|18 clips\|9 calls" docs README.md ARCHITECTURE.md` shows 17 and 11 where it should.
- [ ] **Step 4: Commit.** `git add docs README.md ARCHITECTURE.md && git commit -m "docs: ADR-015 and the voice routes"`

---

## Rollout (the owner's separate yes at every step; none of these is a task)

1. Task 0 and its STOP are done (2026-12-03: both directions, Dictation for both). 2. The whole-branch review, then the branch merged into `main` locally. 3. **The PGlite proof of the changed SQL** is run again (PGlite installed again as ADR-014 describes, outside the repository), extended with: the replaced CHECK (a voice row with text of 0 and of 3,000 characters passes; a text row with a key, a voice row without a length or with 60,001 ms, and a text row of 1,001 characters are rejected); the old constraint's name is what the migration assumes; migration 026 twice is a no-op; the send with a voice row (`::integer` binds); `findChatAudio` for a participant, a stranger, a block each way, another conversation's message and a text message; the deletion listing's both directions and its `total`. 4. Migration 026: `npm run db:migrate -- --env production --dry-run`, read it, then the real run, **before** the Worker. 5. The Worker: `npm run deploy:production -- --confirm production` (rollback `wrangler rollback` to `6d80ab13`). 6. Push. 7. The phone check, asked first (a throwaway test; it includes a clip playing with sound after a recording, silent switch on and off, and one Thai and one Russian recording written down by the real Dictation, because the Simulator has no speech assets). 8. The owner reviews the Thai strings and permission texts. 9. The TestFlight build (the Jenkins credential `marauders-firebase-plist` first). 10. The owner's App Store Connect and Privacy Policy steps and the separate manifest job.
