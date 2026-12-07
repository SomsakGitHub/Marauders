# Chat with Per-Reader Translation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Built task by task on the branch `worktree-chat-translation`, merged into `main` as `e53e547` on 2026-12-02, migration 025 applied and the Worker (version `6d80ab13`) deployed to production the same day; the record is `docs/adr/014-chat-with-translation.md`.

**Goal:** Two people who follow each other can write to one another, each in their own language, and each reads the other's messages on their own iPhone in the language they chose; a person sees new messages when they open the app.

**Architecture:** Migration 025 adds `chat_conversations` and `chat_messages`; five routes under `/v1/chats` run one SQL statement each and store only the sender's original text; the public profile gains `followsViewer`. The app adds Domain and Data for chat, an app-wide in-memory outbox that owns every send, view models that poll (5 s inside an open conversation, 60 s for the unread count), a chat-only reading language, and one app-wide translation model that translates what is shown on the iPhone (view-less for installed pairs, hosted for downloads and automatic detection) behind a seam that tests and UI tests fake. Task 1 measures what Apple Translation does before the translation tasks are built.

**Tech Stack:** Cloudflare Worker (TypeScript, Neon HTTP driver), node:test with esbuild runners, PGlite (a scratch proof only); iOS 27 SwiftUI, MVVM + Clean Architecture, Swift Testing, XCUITest, Apple Translation and NaturalLanguage.

**Spec:** `docs/superpowers/specs/2026-12-01-chat-translation-design.md` (approved by the owner on 2026-12-01 as written, with its 18 calls). Read it first; this plan cites it by section name and does not repeat it. Where the code differs from the spec, the plan follows the code: the spec says `followsViewer` goes into "both profile queries", and the code has one public-profile query, `getPublicAccountByHandle`.

## Global Constraints

- **Scope:** one migration (025); no Worker secret, binding or dependency; no Swift package; no new layer-checker exception (`Marauders-ios/Scripts/check-layers.sh --strict` stays clean at its existing entries, so the recognizer code stays in `CommentTranslation.swift`, the one Domain file that may import `NaturalLanguage`); every JSON field added is additive; `deleteAccount` does not change (the cascade does the work); the spec's Non-goals stay out (push, live channel, disk cache, per-message report, Ukrainian strings); nothing in the feed's or the map's request path changes; the feature ships visible, with no `AppRuntimeConfiguration` switch (call 15).
- **Who may write:** a signed-in person to someone they follow who follows them back, no block either way, not themself; the send statement decides, never the app. A person who does not exist or is blocked either way is 404 `profile not found` on every chat route, never 403. After an unfollow the history is still read and a send is 403 `not mutual`. No chat route accepts a guest (401).
- **Routes, all under `/v1/chats`, addressed by the other person's handle through `parseHandle`:** `GET /v1/chats`, `GET /v1/chats/unread`, `GET` and `POST /v1/chats/{handle}/messages`, `POST /v1/chats/{handle}/read`. The two exact paths are matched before the handle patterns. Every response goes through `withCors` and carries `cache-control: no-store`.
- **Text:** a message is trimmed, 1 to 1,000 characters counted as Unicode code points (Worker `[...body].length`, Postgres `char_length`, app `unicodeScalars.count`: `ที่` is 3, `😀` is 1 code point and 2 UTF-16 units), with the comments' rule for invisible text and for line breaks (the first 10 are kept) and no unpaired surrogate. A request body over `CHAT_REQUEST_MAX_BYTES = 32 * 1024` is 413.
- **Send:** `{ body, language?, clientId }`. `clientId` is a UUID the app makes (the Worker lowercases it), unique with the conversation and the sender. A repeat answers the stored message with 200 and writes nothing, even when the pair has stopped following each other since; a new message is 201. The app sends no `language` in this version; the Worker accepts one through `normalizeCommentLanguage`.
- **Limits** through `enforceDatabaseRateLimit`, per user id: `{ scope: "chat-send", limit: 30, windowSeconds: 60 }` and `{ scope: "chat-read", limit: 120, windowSeconds: 60 }`; the inbox, the unread count, the message list and the read marker share the second.
- **Unread:** a conversation is unread for a person when its last message is from the other person and newer than that person's read marker; the marker moves to the message the app shows and never backward.
- **Polling:** 5 s inside an open conversation, only while it is on screen and the app is active; 60 s for the unread count, while signed in and the app is active, and at once when the app becomes active; nothing runs in the background.
- **Reading language:** starts as `ListeningLanguageStore.effective`, is kept on its own under the defaults key `chatReadingLanguage`, is chosen from all 22 `ListeningLanguage.all` with no voice or dubbing filter, and never writes the listening language, the dubbing setting or the Settings model list.
- **Translation:** on the reader's iPhone only. A message that is not translated shows its original with the reason; the viewer's own messages and messages already in the reading language show as written with no caption. The caption of a translated message is the comments' existing key "Translated on this iPhone from %@", and the toolbar toggle uses the comments' keys "Show originals" and "Translate all".
- **App rules:** Presentation names no Data type; a `*View.swift` file names no use case or repository; every new string has Thai with matching placeholders in `Marauders/Resources/Localizable.xcstrings` (`LocalizationCatalogTests`, `Scripts/find-plain-strings.py`); every new Domain error case has a row in `LocalizedErrorTextTests`; test doubles are `final class … @unchecked Sendable`, never `actor`; new files go into the synchronized folders, so `project.pbxproj` is not edited; the app's default isolation is MainActor; new Swift files pass `swift-format lint --strict`.
- **Copy:** all new wording is mine, not the owner's (spec call 17: English labels for every reader). The exact English a test asserts is written in its task; the Thai is the builder's, and the owner reviews it before a TestFlight build.
- **Process:** a worktree branch cut from main at `7a4de9e` (named `claude/chat-translation` here); one commit per task with a short imperative subject; the spec and this plan are untracked files of the main checkout, so builders read them by absolute path; no push, merge, deploy, migration run, secret or production call without the owner's explicit yes, and nothing deletes production data. A phone is touched only on the owner's yes (Tasks 1 and 16). The Worker half (Tasks 2 to 5) and the app's non-screen half (Tasks 6 to 11) share no file and can run in either order.
- **Test commands.** Worker: `cd backend && npm run test:chat` (this feature) and `npm test` (typecheck, script tests and every suite; **exit 0, 741 cases, measured 2026-12-01 at `7a4de9e`**). App, on the iOS 27.2 simulator only:
  ```bash
  xcodebuild test -project Marauders-ios/Marauders.xcodeproj -scheme "Marauders Production" -destination 'platform=iOS Simulator,id=902C645A-22D9-47F3-86B0-3E4623B6B2A9' -derivedDataPath <scratchpad>/DerivedData-sim -clonedSourcePackagesDirPath <scratchpad>/SourcePackages -IDEBuildingContinueBuildingAfterErrors=YES -only-testing:MaraudersTests/<Suite>
  ```
  One `-only-testing:` per suite, each written out; a run counts only when it prints `Test run with N tests` with the N you expect. Last measured unit baseline (2026-12-01, before `7a4de9e`): 1626 tests in 157 suites, all passing; re-measure first. The UI target is 123 tests with one known simulator-only red, `testACommentInAnotherLanguageGivesThePageASwitchAndNoButtonOfItsOwn`, and takes about 25 minutes: start it as `caffeinate -dims bash <script>` in the background and wait for its notice. An Xcode Run onto the same simulator during a whole UI run kills the app under test: ask the owner not to press Run on the iPhone 17 meanwhile.

## Review Focus

Five inputs or conditions the spec implies and a person will meet, most likely first. Each is pinned by the test tagged with its number in the tasks named.

1. **A message at the length limit, in Thai or with emoji:** 1,000 code points go through, 1,001 do not, and the app, the Worker and Postgres count the same thing. Tasks 2, 3, 6, 8.
2. **A send whose answer is lost, or that is tapped twice or retried:** one tap is one request, a retry reuses its client id and gets the stored message back, the message appears once, and an unsent one stays visible after the person leaves the screen. Tasks 3, 7, 8, 15.
3. **The other person blocks, unfollows or deletes their account while a conversation is open:** the poll's 404 closes the conversation with "That's no longer available."; after an unfollow the history stays and the composer says why it is off; an unsent message to someone who is gone says so and can only be removed. Tasks 4, 7, 8, 15 (the cascade itself in 16).
4. **A message that cannot be translated** (pair unsupported, models not installed, source unknown and too short, only emoji): the original is shown with the reason, nothing blocks reading or sending, and an emoji-only message has no caption. Tasks 11, 12, 15.
5. **Another account on the same iPhone, or the reading language changed mid-conversation:** a sign-in or sign-out empties the outbox, the drafts, the translations and the unread count; changing the reading language re-translates what is on screen and never touches dubbing. Tasks 7, 9, 10, 11, 14.

---

## Task 1: Measure Apple Translation before building on it

**Files:**
- Create: `docs/superpowers/notes/2026-12-01-chat-translation-spike.md`
- Scratch only, never committed: `.superpowers/run-records/chat-translation-spike.patch` (a DEBUG-only view added on a scratch mirror of the app; that folder is git-ignored)

**Interfaces:**
- Produces: the note holds one answer line per question (`Q2: A`) that Tasks 11, 12 and 13 read. **Q2** picks how a hosted session translates: A one batch for the screen; B one session per detected source; C one `.translationTask` per message, as `CommentRow` does. **Q3** says whether a conversation pushed inside the profile sheet can host a session (yes, or no: Task 13 then builds the sheet fallback). **Q4** says whether the view-less session works (yes, or no: every translation is hosted and `AppleChatTranslationEngine.translate` always throws `needsHostedSession`).

The questions:
- **Q1 (simulator):** on the iOS 27.2 simulator, what do `LanguageAvailability().status(from:to:)` (th to uk, uk to th, th to en, a made-up language), a view-less `TranslationSession(installedSource:target:)` and a hosted `.translationTask` do? Expected, from the known red UI test: the system says translation is not supported on simulated devices. Then every unit and UI test here uses the fake seam of Task 11, and only the phone checks (here and in Task 16) touch real translation.
- **Q2 (phone):** with Thai and Ukrainian installed, one hosted `.translationTask` with `source: nil` and `target: th` translating a batch of three requests (`clientIdentifier` "uk": a Ukrainian sentence; "th": a Thai sentence; "en": the English word "ok"). Does each response carry its own `sourceLanguage` and a correct translation, with no sheet? A when all three are right in one call; B when the two sentences are right and only the short word is wrong or missing (the model then sends each message with a known source in a session for that source, and each unknown one alone); C otherwise.
- **Q3 (phone):** the same hosted session from a screen pushed in the stack of `PublicProfileView` (the sheet the feed and the map open) and from one pushed in the Profile tab: does it run in both?
- **Q4 (phone):** `TranslationSession(installedSource: uk, target: th)` plus `translations(from:)`, app in the foreground, pair installed, nothing hosting it: does it translate?
- **Q5 (phone):** the size and the time of the Thai and Ukrainian downloads as the system shows them, for the owner's hand-off.

- [ ] **Step 1: Write the diagnostic.** On a scratch mirror of the tree add `Presentation/Debug/ChatTranslationSpikeView.swift`, DEBUG only, reached from a temporary toolbar button on the Profile screen: one button per question that runs it and prints each result (status names, response texts and `sourceLanguage`, errors, seconds) on screen and through `AppLog`. Save the diff as the patch above.
- [ ] **Step 2: Run Q1** on the simulator and write its answer into the note.
- [ ] **Step 3: Ask the owner for a yes** to run Q2 to Q5 on their iPhone, and to download Thai and Ukrainian first. Never attach a console to the phone; ask before taking a screenshot of it. Copy the results into the note and choose A, B or C.
- [ ] **Step 4: Clean up.** Check that `git status` of the real checkout shows only the note, then commit it ("Record what Apple Translation does for the chat", the owner's yes).

If the owner does not want the phone touched yet, Tasks 2 to 10 do not need the note; Tasks 11 to 13 then build the fallback (Q2: C, Q3: no, Q4: no) and Task 16 asks again.

## Task 2: Migration 025

**Files:**
- Create: `backend/sql/025_chat.sql`
- Modify: `backend/test/scripts/migrations.test.mjs`

**Interfaces:**
- Produces the tables (the names are the contract of Tasks 3 and 4): `chat_conversations (id uuid pk default gen_random_uuid(), user_low uuid, user_high uuid, created_at, last_message_at, last_sender_user_id uuid, low_read_at timestamptz null, high_read_at timestamptz null)` and `chat_messages (id uuid pk default gen_random_uuid(), conversation_id uuid, sender_user_id uuid, body text, language text null, client_id uuid, created_at)`. Pinned: `CHECK (user_low < user_high)`; `UNIQUE (user_low, user_high)`; `CHECK (last_sender_user_id IN (user_low, user_high))`; `CHECK (char_length(body) BETWEEN 1 AND 1000)`; `UNIQUE (conversation_id, sender_user_id, client_id)`; `ON DELETE CASCADE` on `user_low`, `user_high`, `conversation_id` and `sender_user_id` (inline `REFERENCES`, so Postgres names them `chat_conversations_user_low_fkey`, `chat_conversations_user_high_fkey`, `chat_messages_conversation_id_fkey`, `chat_messages_sender_user_id_fkey`); indexes `(user_low, last_message_at DESC)`, `(user_high, last_message_at DESC)` and `(conversation_id, created_at DESC, id DESC)`.

- [ ] **Step 1: Write the failing tests** in `migrations.test.mjs`: append `"025_chat.sql"` to `REAL_NAMES` and `5` to `REAL_STATEMENT_COUNTS`, retitle the listing test "lists the 24 real files in numeric order and never 004", and add "025 is five idempotent statements": `statementsFromSql` over the file gives 5 (2 `CREATE TABLE`, 3 `CREATE INDEX`), each containing `IF NOT EXISTS`; the text holds `user_low < user_high` and `char_length(body) BETWEEN 1 AND 1000` (RF 1) and exactly four `ON DELETE CASCADE`.
- [ ] **Step 2: Run** `cd backend && node --test test/scripts/migrations.test.mjs`. Expected: FAIL (the file is missing).
- [ ] **Step 3: Create the file** in the style of `017_comments.sql` and `024_reports_blocks_bans.sql`: a header saying only the original text is stored, rows go with either person's account, and what unread means. The runner splits on `;`, so no comment may contain one.
- [ ] **Step 4: Run** `npm run test:scripts`. Expected: pass.
- [ ] **Step 5: Commit** (the two files): "Add migration 025: chat_conversations and chat_messages".

Applying the migration to a database is Rollout and the owner's; no step here runs `db:migrate`.

## Task 3: Sending a message

**Files:**
- Create: `backend/src/db/chats.ts`, `backend/src/routes/chats.ts`, `backend/scripts/test-chat.mjs`, `backend/test/chat/support.ts`, `backend/test/chat/send.test.ts`
- Modify: `backend/src/routes/comments.ts` (`normalizeCommentBody` takes the length), `backend/src/index.ts` (the send match), `backend/package.json` (script `test:chat`, appended to the `test` chain after `test:moderation`)

**Interfaces:**
- Produces:
  ```ts
  // routes/comments.ts: the default keeps every comment test as it is
  export function normalizeCommentBody(raw: unknown, maxChars: number = COMMENT_MAX_CHARS): string | null;
  // db/chats.ts
  export const CHAT_BODY_MAX_CHARS = 1000;
  export type ChatMessageRow = { id: string; body: string; language: string | null; created_at: string; sender_user_id: string; client_id: string };
  export type SendOutcome =
    | { status: "sent" | "replayed"; message: ChatMessageRow }
    | { status: "not_found" | "not_mutual" | "self" | "conflict" };
  export async function sendChatMessage(databaseUrl: string, input: { viewerId: string; handle: string; body: string; language: string | null; clientId: string }): Promise<SendOutcome>; // ONE statement
  // routes/chats.ts
  export const CHAT_REQUEST_MAX_BYTES = 32 * 1024;
  export function chatMessageJSON(row: ChatMessageRow, viewerId: string): { id: string; body: string; language: string | null; createdAt: string; fromViewer: boolean; clientId?: string }; // clientId only on the viewer's own
  export async function handleChatSend(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response>;
  // test/chat/support.ts: re-exports VIEWER, ALICE, BOB, env, tokenFor, call, statement, folded, databaseError and assertHiddenRule from ../moderation/support, and adds CLIENT_ID and MESSAGE_ID.
  ```
- The statement is one data-modifying-CTE statement, as `setBlock` and `createReport` are (the Neon tagged template composes no fragments). CTEs: `peer` (the account of the handle with no block either way, in a `NOT EXISTS` that binds the viewer); `mutual` (a follow row each way); `existing` (a stored message of this pair, sender and `clientId`, found through `peer` only, so a replay answers even after an unfollow); `convo` (insert the pair ordered in SQL with `LEAST` and `GREATEST`, `ON CONFLICT (user_low, user_high) DO UPDATE` setting `last_message_at = now()` and `last_sender_user_id`, only when `mutual` is non-empty and `existing` is empty); `sent` (insert the message `ON CONFLICT (conversation_id, sender_user_id, client_id) DO NOTHING RETURNING …`). The outer SELECT answers one row. The route reads it: no peer is `not_found`; the peer is the viewer is `self`; a message from `existing` is `replayed`; not mutual is `not_mutual`; a message from `sent` is `sent`; mutual with no message is `conflict`.

- [ ] **Step 1: Create the runner and the support file.** `test-chat.mjs` is `scripts/test-moderation.mjs` reading `test/chat/*.test.ts`, with the temp-dir prefix `marauders-chat-` and both swaps kept; add `"test:chat": "node scripts/test-chat.mjs"`.
- [ ] **Step 2: Write the failing tests** in `send.test.ts` (fake Neon, the statement's row scripted per case; each case records exactly two statements, the rate-limit one and one more, unless it says none):
  - **Statuses:** a new message is 201 `{ message }` with `fromViewer: true`, the `clientId` echoed and an ISO `createdAt`; a scripted replay is 200 with the same shape, also when the scripted row says not mutual (RF 2); peer null is 404 `profile not found`; peer equal to VIEWER is 422; not mutual is 403 `not mutual`; mutual with no message is 409 `try again`.
  - **Text (RF 1):** `"ที่".repeat(333)` (999 code points) is accepted and `"ที่".repeat(334)` (1,002) is refused; `"😀".repeat(1000)` is accepted and `"😀".repeat(1001)` is refused, both as 422 with no statement beyond the rate-limit one; blank, invisible-only and unpaired-surrogate bodies are 422; the 11th line break is stored as a space; `normalizeCommentBody("x".repeat(501))` with the default is still null.
  - **Input:** bad JSON and a non-object body are 400; `clientId` missing or not a UUID is 400; an uppercase `clientId` reaches the statement lowercased; `language: "th"` reaches it as `"th"`, `"xx"` and absent as null; a body over 32 KiB is 413 (by `content-length` and by streamed bytes); `@Alice` reaches the statement as `@alice`; `%E0` and `@me` are 400.
  - **Statement:** its values hold VIEWER, the handle, the body, the language and the client id; its text holds `ON CONFLICT`, `LEAST` and `GREATEST` and reads `user_follows` in both directions; `assertHiddenRule(query, { viewer: VIEWER, reports: "none" })` passes.
  - **Edges:** no token is 401; the rate-limit statement over its count is 429 with `Retry-After`, its values holding `"chat-send"` and 60; no `DATABASE_URL` is 503; `23503` on `chat_messages_sender_user_id_fkey` is 401 `account not found`, on `chat_conversations_user_low_fkey` or `chat_conversations_user_high_fkey` 404; any other database error is 500 with a body free of the error's message and of the message text.
- [ ] **Step 3: Run** `cd backend && npm run test:chat`. Expected: FAIL.
- [ ] **Step 4: Implement** the length parameter, `sendChatMessage`, `chatMessageJSON` and `handleChatSend` (order: handle, then the body read with `readBoundedText`, then JSON, then fields, then the statement). In `index.ts` match `POST /^\/v1\/chats\/([^/]+)\/messages$/` after authentication and the `chat-send` limit; the handle goes through `decodeURIComponent` and `parseHandle` as in the follow route.
- [ ] **Step 5: Run** `npm run test:chat`, `npm run test:comments`, then `npm test`. Expected: pass.
- [ ] **Step 6: Commit** (the files above): "Add POST /v1/chats/{handle}/messages and the chat test runner".

## Task 4: The inbox, the unread count, a conversation and the read marker

**Files:**
- Modify: `backend/src/db/chats.ts`, `backend/src/routes/chats.ts`, `backend/src/index.ts`
- Create: `backend/test/chat/reads.test.ts`

**Interfaces:**
- Consumes: Task 3's `ChatMessageRow`, `chatMessageJSON` and support file.
- Produces:
  ```ts
  // db/chats.ts
  export const CHAT_INBOX_LIMIT = 50, CHAT_PAGE_DEFAULT = 30, CHAT_PAGE_MAX = 50;
  export type InboxRow = { handle: string; avatar_url: string | null; message: ChatMessageRow; unread: boolean };
  export async function listChatInbox(databaseUrl: string, viewerId: string): Promise<{ rows: InboxRow[]; unreadCount: number }>; // ONE statement
  export async function countUnreadChats(databaseUrl: string, viewerId: string): Promise<number>; // ONE statement
  export type MessagesResult = { status: "ok"; canSend: boolean; rows: ChatMessageRow[] } | { status: "not_found" };
  export async function listChatMessages(databaseUrl: string, input: { viewerId: string; handle: string; limit: number; before: string | null; after: string | null }): Promise<MessagesResult>; // ONE statement; `limit + 1` rows are asked for
  export async function markChatRead(databaseUrl: string, input: { viewerId: string; handle: string; throughMessageId: string }): Promise<"read" | "no_person" | "no_message">; // ONE statement
  // routes/chats.ts: each answers JSON as in the tests below
  export async function handleChatInbox(env: Env, viewerId: string): Promise<Response>;
  export async function handleChatUnread(env: Env, viewerId: string): Promise<Response>;
  export async function handleChatMessages(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response>;
  export async function handleChatRead(request: Request, env: Env, rawHandle: string, viewerId: string): Promise<Response>;
  ```
- The reads carry the hidden rule as the follows do: a blocked pair is out of the inbox, the unread count and every route by a `NOT EXISTS` on `user_blocks` before the `LIMIT`. `canSend` is true when the pair follows each other now.

- [ ] **Step 1: Write the failing tests** in `reads.test.ts`:
  - **Inbox:** `GET /v1/chats` is `{ items: [{ handle, avatarURL, unread, lastMessage: { id, body, language, createdAt, fromViewer } }], unreadCount }` in the statement's order (newest first, at most 50, no cursor); `unreadCount` counts every unread conversation, not only the 50 listed; the statement orders by `last_message_at DESC` and its values hold 50; its text holds `last_sender_user_id <>`; `assertHiddenRule(…, { viewer: VIEWER, reports: "none" })` passes.
  - **Unread:** `GET /v1/chats/unread` is `{ unreadCount }`, one statement, hidden rule passes, and the path is not taken as a handle.
  - **Messages:** `GET /v1/chats/@alice/messages` is `{ items, nextCursor, canSend }`: rows newest first; `fromViewer` per row from the sender; `clientId` on the viewer's own rows only; `nextCursor` is the id of the last row when the statement returned `limit + 1` rows, else null; its values hold `limit + 1` (31 when no `limit` is given: the default is 30, the most 50), `before` and `after`; its text restricts the `before` and `after` lookup to this conversation, so an id from another one answers an empty page; both together are 400; `limit` 0, 51 and `abc` are 400; a non-UUID cursor is 400; peer null is 404 `profile not found`; no conversation yet is 200 `{ items: [], nextCursor: null, canSend }`; after an unfollow the history is still answered with `canSend: false` (RF 3); the hidden rule passes.
  - **Read marker:** `POST /v1/chats/@alice/read` with `{ throughMessageId }` is 200 `{ status: "read" }`; its text holds `GREATEST` (the marker never moves back) and its values hold VIEWER, the handle and the id; no person is 404 `profile not found`, a message not in the conversation 404 `message not found`; a missing body or a non-UUID id is 400; the hidden rule passes.
  - **Edges for all four routes:** no token is 401; the rate-limit statement over its count is 429 with its values holding `"chat-read"` and 60; no `DATABASE_URL` is 503; any database error is 500 with a body free of the error's message; each route records the rate-limit statement plus exactly one.
- [ ] **Step 2: Run** `npm run test:chat`. Expected: FAIL.
- [ ] **Step 3: Implement** the four functions and handlers and the matches in `index.ts`: `GET /v1/chats` and `GET /v1/chats/unread` as exact paths, `GET /^\/v1\/chats\/([^/]+)\/messages$/` (beside the send match) and `POST /^\/v1\/chats\/([^/]+)\/read$/`, all under the `chat-read` limit.
- [ ] **Step 4: Run** `npm run test:chat` and `npm test`. Expected: pass.
- [ ] **Step 5: Commit**: "Add the chat inbox, unread, message list and read routes".

## Task 5: The profile says whether they follow you back

**Files:**
- Worker: Modify `backend/src/db/users.ts` (`getPublicAccountByHandle`), `backend/src/routes/publicProfile.ts`; Create `backend/test/chat/profile.test.ts`; Modify as the run demands: the existing profile tests that pin a parameter position.
- App: Modify `Marauders/Domain/Entities/PublicUserProfile.swift`, `Marauders/Data/API/UserProfileAPIClient.swift`, `Marauders/Data/Repositories/UITestUserProfileRepository.swift`, `Marauders/Presentation/Profile/PublicProfileViewModel.swift`, `MaraudersTests/PublicProfileViewModelTests.swift`, `MaraudersTests/UserProfileAPIClientTests.swift`

**Interfaces:**
- Produces: the profile answer's `followsViewer: boolean` (does this person follow the viewer; false for a guest); Swift `PublicUserProfile.followsViewer: Bool?` (nil from a Worker that predates it; an init parameter with default nil) and `PublicProfileViewModel.canMessage: Bool`: `canFollow` and the viewer follows them now (`isFollowing`, which includes a follow made on this screen) and `followsViewer == true`.

- [ ] **Step 1: Write the failing tests.** Worker (`profile.test.ts`): `GET /v1/users/@alice` as VIEWER answers `followsViewer: true` when the scripted account row says so and false when it says false or omits it; as a guest it is false and the statement's values hold null where the viewer goes; the values hold the viewer one more time than before (the existing `NOT EXISTS` and `followed_by_viewer` ones stay). App: `canMessage` is true only when the viewer follows them and `followsViewer` is true; false when `followsViewer` is nil, when it is the viewer's own profile, and after the viewer unfollows on this screen; `fetchPublicProfile` decodes `followsViewer` true, false and absent.
- [ ] **Step 2: Run** `npm run test:chat` and `-only-testing:MaraudersTests/PublicProfileViewModelTests`, `-only-testing:MaraudersTests/UserProfileAPIClientTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the added `EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = u.id AND f.followed_user_id = <viewer>) AS follows_viewer`, the type and the field of `PublicAccountJson`, the response field, the Swift property and decode, `canMessage`, and `followsViewer: !isViewer` in the UI-test repository (every other account follows the viewer back, so a Follow makes Message appear).
- [ ] **Step 4: Run** the same suites, then `npm test` and the whole unit target. Expected: pass; an existing test that fails now pins the old parameter position or the old initializer call: update that expectation and nothing else.
- [ ] **Step 5: Commit**: "Tell a profile whether they follow the viewer back".

## Task 6: The chat Domain and Data layers

**Files:**
- Create: `Marauders/Domain/Entities/Chat.swift`, `Marauders/Domain/Repositories/ChatRepository.swift`, `Marauders/Domain/UseCases/ChatUseCases.swift`, `Marauders/Data/API/ChatAPIClient.swift`, `Marauders/Data/Repositories/DefaultChatRepository.swift`, `Marauders/Data/Repositories/UITestChatRepository.swift`, `MaraudersTests/Support/StubChatRepository.swift`, `MaraudersTests/ChatRulesTests.swift`, `MaraudersTests/ChatAPIClientTests.swift`, `MaraudersTests/ChatUseCaseTests.swift`, `MaraudersTests/UITestChatRepositoryTests.swift`
- Modify: `Marauders/Domain/Entities/Comment.swift` (`CommentRules.normalized` takes the length), `Marauders/Data/API/APIConfiguration.swift`, `MaraudersTests/LocalizedErrorTextTests.swift`

**Interfaces:**
- Produces:
  ```swift
  // Domain/Entities/Chat.swift
  struct ChatMessage: Identifiable, Hashable, Sendable {
      let id: UUID; let body: String; let language: String?; let createdAt: Date
      let fromViewer: Bool; let clientID: UUID?   // clientID only on the viewer's own
      init(id: UUID = UUID(), body: String, language: String? = nil, createdAt: Date = Date(), fromViewer: Bool = false, clientID: UUID? = nil)
  }
  struct ChatConversation: Identifiable, Hashable, Sendable {
      let handle: String; let avatarURL: URL?; let lastMessage: ChatMessage; let isUnread: Bool
      var id: String { UserHandle.normalized(handle) }
  }
  struct ChatInbox: Equatable, Sendable { let items: [ChatConversation]; let unreadCount: Int }
  struct ChatMessagePage: Equatable, Sendable { let items: [ChatMessage]; let hasMore: Bool; let canSend: Bool }  // items newest first
  nonisolated enum ChatRules {
      static let maxCharacters = 1000, pageSize = 30
      static let openConversationPollInterval: Duration = .seconds(5), unreadPollInterval: Duration = .seconds(60)
      static func normalized(_ raw: String) -> String?   // CommentRules.normalized(raw, maxCharacters: 1000)
  }
  enum ChatError: LocalizedError, Equatable { case signInRequired, notFound, notMutual, invalidBody, rateLimited, tryAgain, invalidResponse, serverError(Int) }
  // Domain/Repositories/ChatRepository.swift
  protocol ChatRepository: Sendable {
      func fetchInbox() async throws -> ChatInbox
      func fetchUnreadCount() async throws -> Int
      func fetchMessages(handle: String, before: UUID?, after: UUID?, limit: Int) async throws -> ChatMessagePage
      func sendMessage(handle: String, body: String, clientID: UUID) async throws -> ChatMessage
      func markRead(handle: String, throughMessageID: UUID) async throws
  }
  // Domain/UseCases/ChatUseCases.swift: each `init(repository: ChatRepository)`
  struct LoadChatInboxUseCase { func execute() async throws -> ChatInbox }
  struct LoadChatUnreadCountUseCase { func execute() async throws -> Int }
  struct LoadChatMessagesUseCase { func execute(handle: String, before: UUID? = nil, after: UUID? = nil, limit: Int = ChatRules.pageSize) async throws -> ChatMessagePage }
  struct SendChatMessageUseCase { func execute(handle: String, body: String, clientID: UUID) async throws -> ChatMessage }  // normalizes; `.invalidBody` without a request
  struct MarkChatReadUseCase { func execute(handle: String, throughMessageID: UUID) async throws }
  // Data
  struct ChatAPIClient: Sendable { init(client: HTTPClient, authorization: APIAuthorization? = nil); init(session: URLSession = .shared, authorization: APIAuthorization? = nil) } // the five repository methods
  struct DefaultChatRepository: ChatRepository { init(apiClient: ChatAPIClient) }
  final class UITestChatRepository: ChatRepository, @unchecked Sendable { init(failsOnce: Bool = false) }
  // APIConfiguration: chatsURL(), chatUnreadURL(), chatMessagesURL(handle:limit:before:after:), chatReadURL(handle:) — the handle percent-encoded as followURL does
  // MaraudersTests/Support/StubChatRepository.swift: like StubCommentRepository: scripted fetch and send results, beforeFetchReturns and beforeSendReturns hooks that can suspend, recorded fetches, sends (handle, body, clientID) and reads.
  ```
- `ChatError` English texts (`LocalizedErrorTextTests` rows): `signInRequired` "Sign in required"; `notFound` "That's no longer available."; `notMutual` "You can't message this person right now."; `invalidBody` "A message must be 1 to 1000 characters"; `rateLimited` "Too many messages, try again shortly"; `tryAgain` "Couldn't send. Please try again."; `invalidResponse` "Invalid server response"; `serverError(503)` "Server responded with status 503".
- Status mapping in the client: 401 `signInRequired`; 404 `notFound`; 403 `notMutual`; 400, 413 and 422 `invalidBody`; 409 `tryAgain`; 429 `rateLimited`; other non-2xx `serverError(code)`; an undecodable 2xx `invalidResponse`. Chat has no guest: with no session every method throws `signInRequired` without a request.
- `UITestChatRepository` seeds two conversations: `@friend` (unread; the friend's Thai "สวัสดีครับ วันนี้เป็นอย่างไรบ้าง" ten minutes ago, the viewer's English "Hi! I'm good, thanks." eight minutes ago, the friend's Thai "ดีใจที่ได้คุยกัน" the last and unread) and `@olena` (read; one Ukrainian "Привіт! Дякую за підписку."). Any other handle is an empty conversation that can be written to; `markRead` clears unread; `sendMessage` appends and answers the stored message; with `failsOnce` the first send throws `serverError(503)`. All conversations answer `canSend: true`.

- [ ] **Step 1: Write the failing tests.**
  - `ChatRulesTests`: `normalizedTrimsAndKeepsInnerLineBreaks`; `aThousandCodePointsFitAndOneMoreDoesNot` (RF 1: `"ที่"` × 333 passes and × 334 is nil, `"😀"` × 1000 passes and × 1001 is nil, and `CommentRules.normalized("x" × 501)` is still nil); `textNobodyCanSeeIsRefused`; `theIntervalsAreFiveAndSixtySeconds`.
  - `ChatAPIClientTests` (with `StubURLSessionFactory`, as `CommentsAPIClientTests`): the inbox, the unread count and a message page decode (`hasMore` from a non-null `nextCursor`, `clientID` on the viewer's own); the messages request is a GET to `/v1/chats/@alice/messages?limit=30&before=<uuid>` with the bearer header; send POSTs `{"body":…,"clientId":"<uuid>"}` with no `language` key and decodes the stored message; read POSTs `{"throughMessageId":"<uuid>"}`; every status of the mapping above; no session throws `signInRequired` and sends nothing.
  - `ChatUseCaseTests`: send trims, passes the client id, and a blank or 1,001-code-point body throws `invalidBody` with no repository call; the other use cases pass their arguments through.
  - `UITestChatRepositoryTests`: the seeded inbox (`@friend` unread, `@olena` read, unread total 1); `markRead` clears it; a send is returned and listed; `failsOnce` fails only the first send.
- [ ] **Step 2: Run** the four suites by `-only-testing:` plus `LocalizedErrorTextTests` and `CommentRulesTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the files above and the `maxCharacters` parameter of `CommentRules.normalized` (default `CommentRules.maxCharacters`, so every comment test passes unchanged).
- [ ] **Step 4: Run** the same suites. Expected: pass. Run `Scripts/check-layers.sh --strict`: clean.
- [ ] **Step 5: Commit**: "Add the chat Domain and Data layers".

## Task 7: The in-memory outbox

**Files:**
- Create: `Marauders/Presentation/Chat/ChatOutbox.swift`, `MaraudersTests/ChatOutboxTests.swift`

**Interfaces:**
- Consumes: `SendChatMessageUseCase`, `ChatMessage`, `ChatError` (Task 6); `BackgroundExecution.begin`.
- Produces:
  ```swift
  @MainActor @Observable final class ChatOutbox {
      struct Item: Identifiable, Equatable { let clientID: UUID; let handle: String; let body: String; let createdAt: Date; var state: State; var id: UUID { clientID } }
      enum State: Equatable { case sending; case failed(reason: String, canRetry: Bool) }
      init(send: SendChatMessageUseCase, holdAwake: @escaping @MainActor (String) -> @MainActor () -> Void = BackgroundExecution.begin)
      func items(for handle: String) -> [Item]          // oldest first; handles compare by UserHandle.normalized
      func draft(for handle: String) -> String
      func setDraft(_ text: String, for handle: String)
      func send(_ body: String, to handle: String)       // new Item with a new clientID; its request runs in a Task the outbox owns; clears the draft
      func retry(_ clientID: UUID)                       // the same clientID
      func discard(_ clientID: UUID)
      func discard(handle: String)
      var unsentItems: [Item] { get }                    // every failed item, newest first (the inbox)
      func setDeliveryHandler(_ handler: ((ChatMessage) -> Void)?, for handle: String)
      func reset()                                        // drops items and drafts; an answer that lands later changes nothing
  }
  ```
- A failure is `canRetry: false` for `notFound`, `notMutual` and `invalidBody` (it cannot succeed later) and `true` for anything else; `reason` is the error's `localizedDescription`. A delivered message leaves the outbox and goes to the handler of its conversation, if one is set. Requests of one conversation go out one at a time in the order written; a failed one does not hold the ones behind it.

- [ ] **Step 1: Write the failing tests** (`StubChatRepository`, hooks that suspend):
  - `aSendIsDeliveredAndLeavesTheOutbox`: after the answer `items(for:)` is empty and the handler heard the stored message once; the stub saw the body, the handle and a client id.
  - `aFailedSendStaysNotSentAndRetryReusesItsClientID` (RF 2): `serverError(503)` leaves one `.failed(…, canRetry: true)` item; `retry` makes the stub see the same client id twice and the item goes on success.
  - `aSendOutlivesItsScreen` (RF 2): no handler set, the send still completes and the item still goes.
  - `aPermanentFailureCannotBeRetried` (RF 3): `notFound` gives `canRetry: false`; `retry` makes no second request.
  - `messagesOfOneConversationGoOutInTheOrderWritten`: while the first request is suspended the second has not started; finishing the first starts it; a failed first does not hold the second.
  - `draftsAreKeptPerConversation`: `@alice` and `Alice` are one key, `@bob` another, `send` clears that conversation's draft.
  - `theAppIsHeldAwakeWhileARequestIsOut`: the injected `holdAwake` is begun once per request and released on success and on failure.
  - `resetEmptiesItemsAndDraftsAndIgnoresALateAnswer` (RF 5): after `reset()` the handler is never called and nothing is added when the suspended request answers.
  - `unsentItemsListsOnlyFailedOnesNewestFirst`.
- [ ] **Step 2: Run** `-only-testing:MaraudersTests/ChatOutboxTests`. Expected: FAIL.
- [ ] **Step 3: Implement** `ChatOutbox`: a per-conversation serial queue of `Task`s the outbox owns, a generation counter that `reset()` moves on, and `holdAwake("chat-send")` taken before each request and released when it ends.
- [ ] **Step 4: Run** the suite. Expected: pass.
- [ ] **Step 5: Commit**: "Add the in-memory chat outbox".

## Task 8: The conversation view model

**Files:**
- Create: `Marauders/Presentation/Chat/ChatConversationViewModel.swift`, `MaraudersTests/ChatConversationViewModelTests.swift`

**Interfaces:**
- Consumes: `LoadChatMessagesUseCase`, `MarkChatReadUseCase`, `ChatRules`, `ChatOutbox` (Task 7).
- Produces:
  ```swift
  @MainActor @Observable final class ChatConversationViewModel {
      enum LoadState: Equatable { case idle, loading, loaded, failed(String), unavailable }
      let handle: String
      private(set) var state: LoadState
      private(set) var messages: [ChatMessage]       // newest first
      private(set) var canSend: Bool
      private(set) var hasMore: Bool
      var draft: String { get set }                   // the outbox's draft for this conversation
      var pending: [ChatOutbox.Item] { get }          // unsent and in flight, oldest first, minus any whose message the list holds (same clientID)
      var canPost: Bool { get }                       // loaded, canSend, and ChatRules.normalized(draft) != nil
      var remainingCharacters: Int { get }            // 1000 minus the draft's code points
      @ObservationIgnored var onUnreadChanged: () -> Void
      init(handle: String, loadMessages: LoadChatMessagesUseCase, markRead: MarkChatReadUseCase, outbox: ChatOutbox,
           pollInterval: Duration = ChatRules.openConversationPollInterval,
           sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) })
      func loadIfNeeded() async
      func reload() async
      func loadOlder() async                           // before: the oldest shown message
      func poll() async                                // after: the newest shown message; merges by id, never replaces
      func runPolling() async                          // poll() every pollInterval until cancelled or `.unavailable`
      func send()
      func retry(_ item: ChatOutbox.Item)
      func remove(_ item: ChatOutbox.Item)
      func setVisible(_ visible: Bool)                 // on screen and the app active: sets and clears the outbox delivery handler, marks read
  }
  ```
- Answers carry a sequence number: an answer older than the newest one applied is dropped (`canSend` and `hasMore` come from the newest). A 404 makes the state `.unavailable` and ends polling. Read is marked through the newest message of the other person that is shown, only while visible and only when that message changed since the last mark, and `onUnreadChanged` is called after it.

- [ ] **Step 1: Write the failing tests** (`StubChatRepository`, `StubChatRepository.beforeFetchReturns` to interleave):
  - `loadShowsTheNewestPageAndCanSend` (`state == .loaded`, `messages`, `canSend`, one fetch with `before == nil`, `after == nil`, limit 30).
  - `pollAsksOnlyForNewerMessagesAndMergesThem`: `after` is the newest id, `before` nil; a message already held is not doubled; the list stays newest first.
  - `anOldAnswerNeverOverwritesANewerOne`: a reload held back while a poll answers first; when the old answer lands, `messages` and `canSend` keep the newer.
  - `aPollThatFindsNothingChangesNothing`.
  - `aPollThatIsNotFoundEndsTheConversation` (RF 3): `.unavailable`, `runPolling()` returns, no further fetch.
  - `afterAnUnfollowTheHistoryStaysAndSendingIsOff` (RF 3): `canSend == false` from the answer, messages kept, `canPost == false` with a valid draft.
  - `aThousandCodePointsCanBePostedAndOneMoreCannot` (RF 1): `"ที่"` × 333 and `"😀"` × 1000 give `canPost`; × 334 and × 1001 do not and `remainingCharacters` is negative.
  - `sendingClearsTheDraftAndShowsAPendingRow` and `aPendingRowGoesWhenThePollAlreadyHoldsItsMessage` (RF 2: the polled message carries the same `clientID`; the row shows once); `aDeliveredMessageIsMergedOnceEvenIfThePollAlsoReturnsIt`.
  - `readIsMarkedThroughTheOtherPersonsNewestMessageOnlyWhileVisibleAndOnlyOnce`: nothing while hidden; one call with that id when visible; none again until a poll brings a newer message from them; none when the newest shown message is the viewer's own and nothing of theirs is newer; `onUnreadChanged` after each.
  - `pollingRunsEveryIntervalUntilCancelled`: an injected `sleep` counts, the third poll cancels, no fourth; the default interval is `.seconds(5)`.
  - `loadOlderPagesFromTheOldestShownMessage`, `aFailedLoadOlderKeepsTheListAndAnotherTryIsAllowed`, `aFailedLoadShowsFailedAndReloadRecovers`.
- [ ] **Step 2: Run** `-only-testing:MaraudersTests/ChatConversationViewModelTests`. Expected: FAIL.
- [ ] **Step 3: Implement** `ChatConversationViewModel` (merge by id; the sequence number as in `CommentsViewModel`'s generation).
- [ ] **Step 4: Run** the suite. Expected: pass.
- [ ] **Step 5: Commit**: "Add the conversation view model with polling".

## Task 9: The unread count and the inbox view models

**Files:**
- Create: `Marauders/Presentation/Chat/ChatUnreadViewModel.swift`, `Marauders/Presentation/Chat/ChatInboxViewModel.swift`, `MaraudersTests/ChatUnreadViewModelTests.swift`, `MaraudersTests/ChatInboxViewModelTests.swift`

**Interfaces:**
- Consumes: `LoadChatUnreadCountUseCase`, `LoadChatInboxUseCase`, `ChatOutbox`, `BlockedHandles`.
- Produces:
  ```swift
  @MainActor @Observable final class ChatUnreadViewModel {
      private(set) var count: Int
      init(load: LoadChatUnreadCountUseCase)
      func refresh() async        // a failure keeps the old count; an older answer never overwrites a newer one
      func set(_ count: Int)      // the inbox's answer
      func reset()                // 0, and an answer still out changes nothing
  }
  struct ChatInboxRow: Identifiable, Equatable {
      let handle: String; let avatarURL: URL?
      let lastMessage: ChatMessage?     // nil for a conversation that exists only as unsent messages
      let unsentPreview: String?        // the newest unsent text, when there is one
      let isUnread: Bool
      var id: String { UserHandle.normalized(handle) }
  }
  @MainActor @Observable final class ChatInboxViewModel {
      enum LoadState: Equatable { case idle, loading, loaded, failed(String) }
      private(set) var state: LoadState
      private(set) var rows: [ChatInboxRow]   // the Worker's conversations minus blocked handles, plus a row for each handle with only unsent messages, newest first
      init(load: LoadChatInboxUseCase, outbox: ChatOutbox, blocked: BlockedHandles, unread: ChatUnreadViewModel)
      func loadIfNeeded() async
      func reload() async                     // keeps the rows on screen while it refreshes; sets the unread count from its answer
  }
  ```

- [ ] **Step 1: Write the failing tests.** `ChatUnreadViewModelTests`: `refreshSetsTheCount`; `aFailedRefreshKeepsTheCount`; `anOlderAnswerIsDropped`; `resetZeroesTheCountAndIgnoresALateAnswer` (RF 5). `ChatInboxViewModelTests`: `loadShowsConversationsAndSetsTheUnreadCount`; `aBlockedHandleIsLeftOutEvenIfTheWorkerListedIt`; `aConversationWithOnlyAnUnsentMessageIsListed` (the anti-goal: an unsent message never vanishes); `anUnsentMessageMarksItsConversation` (`unsentPreview` set); `aFailedReloadKeepsTheRowsAndSaysSo`; `anEmptyInboxIsLoadedAndEmpty`.
- [ ] **Step 2: Run** the two suites. Expected: FAIL.
- [ ] **Step 3: Implement** both view models (the 60 s loop lives in `ContentView`, Task 14, like the friend-location task).
- [ ] **Step 4: Run** the suites. Expected: pass.
- [ ] **Step 5: Commit**: "Add the unread count and the inbox view models".

## Task 10: The reading language and the source rules

**Files:**
- Create: `Marauders/Presentation/Chat/ChatReadingLanguageStore.swift`, `MaraudersTests/ChatReadingLanguageStoreTests.swift`
- Modify: `Marauders/Domain/Entities/CommentTranslation.swift`, `MaraudersTests/CommentTranslationTests.swift`

**Interfaces:**
- Produces:
  ```swift
  // CommentTranslation.swift: the comment overload now calls this one
  static func source(forText text: String, declaredLanguage: String?, target: ListeningLanguage?) -> Source?
  // ChatReadingLanguageStore.swift
  @MainActor @Observable final class ChatReadingLanguageStore {
      static func forApp(defaults: UserDefaults = .standard, listening: ListeningLanguageStore) -> ChatReadingLanguageStore  // UI tests: a suite of their own, cleared
      private(set) var explicit: ListeningLanguage?
      var language: ListeningLanguage? { get }    // explicit ?? listening.effective; nil when neither is one of the 22
      var choices: [ListeningLanguage] { get }    // ListeningLanguage.all, no voice or dubbing filter
      func choose(_ language: ListeningLanguage?)
  }
  ```

- [ ] **Step 1: Write the failing tests.** Store: the default is `listening.effective`; `choose` is kept under `chatReadingLanguage`, survives a new store on the same defaults, and leaves `listening.explicit` untouched (RF 5); `choose(nil)` returns to the default; `choices` holds the 22 codes; `language` is nil when the iPhone has no supported language. `CommentTranslationTests` (chat cases of the new overload): a Thai sentence read in English is `.known("th")`; "ok" read in Thai is `.detectedByTranslation` and "nice" read in English is nil (as the comment tests already pin); text in the target's own language is nil; emoji-only and digits-only are nil; a declared language wins over the recognizer; `source(for: comment, target:)` answers as before for every existing case.
- [ ] **Step 2: Run** the two suites. Expected: FAIL.
- [ ] **Step 3: Implement** the overload (move the body of `source(for:target:)`, which now passes `comment.body` and `comment.language`) and the store.
- [ ] **Step 4: Run** the suites and `Scripts/check-layers.sh --strict`. Expected: pass, clean.
- [ ] **Step 5: Commit**: "Add the chat reading language and source rules".

## Task 11: The on-device translation model

**Files:**
- Create: `Marauders/Domain/Services/ChatTranslating.swift`, `Marauders/Data/Services/AppleChatTranslationEngine.swift`, `Marauders/Data/Services/UITestChatTranslationEngine.swift`, `Marauders/Presentation/Chat/ChatTranslationModel.swift`, `MaraudersTests/Support/FakeChatTranslationEngine.swift`, `MaraudersTests/ChatTranslationModelTests.swift`

**Interfaces:**
- Consumes: `CommentTranslation.source(forText:declaredLanguage:target:)` (Task 10), `ChatMessage`.
- Produces:
  ```swift
  // Domain/Services/ChatTranslating.swift (codes are BCP-47 base codes; no Translation import here)
  enum ChatPairStatus: Equatable, Sendable { case installed, downloadable, unsupported }
  struct ChatTranslationItem: Equatable, Sendable { let id: UUID; let text: String }
  struct ChatTranslationOutcome: Equatable, Sendable { let id: UUID; let text: String; let sourceCode: String? }
  enum ChatTranslationEngineError: Error, Equatable { case needsHostedSession, failed }
  protocol ChatTranslationEngine: Sendable {
      func status(from sourceCode: String, to targetCode: String) async -> ChatPairStatus
      /// Only for an installed pair. A nil source asks the engine to detect each text; an engine that cannot throws `needsHostedSession`.
      func translate(_ items: [ChatTranslationItem], from sourceCode: String?, to targetCode: String) async throws -> [ChatTranslationOutcome]
  }
  // Data: AppleChatTranslationEngine (LanguageAvailability for status; the view-less TranslationSession(installedSource:target:) and translations(from:) for translate; a nil source or Task 1's Q4 "no" throws needsHostedSession), UITestChatTranslationEngine (every pair installed; the seeded Thai and Ukrainian messages of Task 6 map to "Hello! How are you today?", "Glad to talk with you." and "Hi! Thanks for following."; any other text becomes "Translated: <text>"; a nil source is accepted)
  // Presentation/Chat/ChatTranslationModel.swift
  @MainActor @Observable final class ChatTranslationModel {
      enum Result: Equatable { case asWritten, translating, translated(text: String, fromCode: String?), notTranslated(Reason) }
      enum Reason: Equatable { case modelsNotInstalled(fromCode: String), unsupportedPair, failed }
      struct HostedRequest: Equatable, Identifiable { let id: UUID; let sourceCode: String?; let targetCode: String; let items: [ChatTranslationItem]; let downloadOnly: Bool }
      init(engine: any ChatTranslationEngine, detectsThroughEngine: Bool = false)  // true under UI tests: a nil source goes to the engine, never to a host
      private(set) var hostedRequest: HostedRequest?
      func result(for message: ChatMessage, from handle: String, reading: ListeningLanguage?) -> Result  // synchronous
      func prepare(_ messages: [ChatMessage], from handle: String, reading: ListeningLanguage?, allowsHosting: Bool) async
      func retry(_ message: ChatMessage, from handle: String, reading: ListeningLanguage?) async
      func requestDownload(fromCode: String, reading: ListeningLanguage)
      func completeHosted(_ request: HostedRequest, outcomes: [ChatTranslationOutcome]) async
      func failHosted(_ request: HostedRequest)
      func reset()
  }
  ```
- The rules: the viewer's own messages, messages in the reading language (`CommentTranslation.source` nil) and emoji or digits are `.asWritten`. Each other message gets its source from the rules, or, for `.detectedByTranslation`, from the language of that person's last confident message when one was seen (a per-conversation hint that a later confident message replaces). A known source asks `status`: `installed` joins one engine call per source; `downloadable` is `notTranslated(modelsNotInstalled)`; `unsupported` is `notTranslated(unsupportedPair)`. An unknown source becomes a `HostedRequest` (or goes to the engine when `detectsThroughEngine`); with `allowsHosting: false` it stays `.asWritten`. Results are kept in memory by message id and reading code. How a `HostedRequest` is run (one batch, one session per source, one task per message) is the choice Task 1's Q2 recorded; the model only builds the request and takes the outcomes. When a download-only request completes, the messages that waited for that source are prepared again.

- [ ] **Step 1: Write the failing tests** (`FakeChatTranslationEngine`: scripted status per pair, recorded `translate` calls, scripted failure):
  - `ownMessagesAndMessagesInTheReadingLanguageStayAsWritten`; `emojiAndNumbersNeedNoTranslationAndNoCaption` (RF 4).
  - `anInstalledPairIsTranslatedInOneEngineCallPerSource`: three Thai messages make one call with three items and source `th`; each result is `.translated(text:, fromCode: "th")`; two sources make two calls.
  - `aDownloadablePairKeepsTheOriginalAndSaysModelsAreNotInstalled` and `anUnsupportedPairKeepsTheOriginal` (RF 4); neither calls `translate`.
  - `aFailedCallKeepsTheOriginalAndRetryTriesAgain` (RF 4): `.notTranslated(.failed)`, then `.translating`, then `.translated`.
  - `aMessageWithAnUnknownSourceBecomesAHostedRequest`: source nil, the reading code as target, the item; the result is `.translating` until `completeHosted`, then `.translated(…, fromCode: <outcome's sourceCode>)`; `failHosted` gives `.notTranslated(.failed)`.
  - `allowsHostingFalseLeavesAnUnknownSourceAsWritten` and `detectsThroughEngineSendsANilSourceToTheEngine`.
  - `aShortMessageUsesTheLanguageOfThePersonsLastConfidentMessage`: after a confident Thai message from `@friend`, "ok" from `@friend` is translated from `th` through the engine; "ok" from `@bob` is hosted; a later confident message in another language replaces the hint.
  - `theResultIsKeptPerMessageAndReadingLanguage` (RF 5): a second `prepare` makes no engine call; switching the reading language from English to Thai translates again with the new target; switching back makes no call.
  - `afterTheDownloadTheWaitingMessagesAreTranslated`: `requestDownload` sets a hosted request with `downloadOnly == true`; after `completeHosted` with the pair now installed the waiting messages are `.translated`.
  - `resetDropsResultsHintsAndTheHostedRequest` (RF 5).
- [ ] **Step 2: Run** `-only-testing:MaraudersTests/ChatTranslationModelTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the seam, the model and the two engines.
- [ ] **Step 4: Run** the suite and `Scripts/check-layers.sh --strict`. Expected: pass, clean.
- [ ] **Step 5: Commit**: "Add the on-device chat translation model".

## Task 12: The conversation screen

**Files:**
- Create: `Marauders/Presentation/Chat/ChatRowDisplay.swift`, `Marauders/Presentation/Chat/ChatConversationView.swift`, `Marauders/Presentation/Chat/ChatMessageRow.swift`, `Marauders/Presentation/Chat/ChatTranslationHost.swift`, `MaraudersTests/ChatRowDisplayTests.swift`
- Modify: `Marauders/Resources/Localizable.xcstrings`

**Interfaces:**
- Consumes: Tasks 7, 8, 10, 11, and `ModerationMenu`, `moderationPresentations(report:block:onHidden:)`, `ReportRoute`, `BlockRoute`, `ModerationEffect`.
- Produces:
  ```swift
  struct ChatRowDisplay: Equatable {
      enum Caption: Equatable { case translating, translatedFrom(code: String?), modelsNotInstalled(fromCode: String), unsupportedPair, failed }
      let text: String; let caption: Caption?
      static func make(message: ChatMessage, result: ChatTranslationModel.Result, showsOriginals: Bool) -> ChatRowDisplay
  }
  struct ChatConversationView: View { init(viewModel: ChatConversationViewModel, translation: ChatTranslationModel, reading: ChatReadingLanguageStore, authViewModel: AuthViewModel) }
  extension View { func chatTranslationHost(_ model: ChatTranslationModel) -> some View }  // `.translationTask` for `model.hostedRequest`, run as Task 1's Q2 chose, answering `completeHosted` or `failHosted`
  ```
- Identifiers: `chat.conversation` (root), `chat.message` (each row, label = the text shown), `chat.translatedFrom`, `chat.notTranslated`, `chat.unsent`, `chat.composer`, `chat.send`, `chat.showOriginals`, `chat.readingLanguage`, `chat.cannotSend`, `chat.more`, `chat.download`.
- New strings (Thai in the same task), as the English the tests read: "Reading in: %@", "Write a message", "Not sent. Tap to retry.", "Not sent", "You can't send messages until you follow each other again.", "No messages yet. Say hello!", "Not translated: the language models aren't installed.", "This language pair can't be translated on this iPhone.", "Couldn't translate this message.". Already in the catalog and reused: "Translated on this iPhone from %@", "Show originals", "Translate all", "Try Again", "Send", "Remove", "Download", "Report %@", "Block %@", "That's no longer available.". The "…" menu is `ModerationMenu(reportTitle: "Report \(handle)", blockHandle: handle, isSignedIn:, onRequireSignIn:, onReport:, onBlock:, label:)`.

- [ ] **Step 1: Write the failing tests** (`ChatRowDisplayTests`): a translated message shows the translated text with `translatedFrom`; with `showsOriginals` it shows the original and no caption; `.asWritten` shows the original and no caption (RF 4: also for an emoji-only message); each `notTranslated` reason shows the original with its caption; `.translating` shows the original with `.translating`.
- [ ] **Step 2: Run** `-only-testing:MaraudersTests/ChatRowDisplayTests`. Expected: FAIL.
- [ ] **Step 3: Implement** `ChatRowDisplay`, then the screen, thin over the view models: messages oldest at the top and the newest at the bottom, the pending rows after them; the composer (disabled with the `chat.cannotSend` text when `canSend` is false, counter near the limit); a header button "Reading in: <name>" opening a menu of `reading.choices` that calls `choose`; a toolbar toggle "Show originals" and "Translate all"; the "…" menu through `ModerationMenu` (Report and Block of this person) with `.moderationPresentations`, closing the screen when the effects hide the account; the screen closes when `viewModel.state` becomes `.unavailable` (the banner "That's no longer available." is the existing text) and when the session ends; a failed pending row is a button (retry when it can, a context menu to remove); a "Download" button on a `modelsNotInstalled` caption that calls `translation.requestDownload`, and a "Try Again" button on a `failed` caption that calls `translation.retry`. `.task(id: scenePhase == .active)` loads, calls `setVisible(true)`, prepares the shown messages with `translation.prepare(…, allowsHosting: true)` whenever the messages or the reading language change, and runs `runPolling()`; `onDisappear` calls `setVisible(false)`. 44 pt targets and an accessibility label on every control; the layout follows the largest text size.
- [ ] **Step 4: Add the strings** above with Thai to `Localizable.xcstrings` (in the layout Xcode writes) and run `-only-testing:MaraudersTests/LocalizationCatalogTests`, `python3 Scripts/find-plain-strings.py` and `Scripts/check-layers.sh --strict`. Expected: pass, nothing new.
- [ ] **Step 5: Run** `ChatRowDisplayTests`; **commit**: "Add the conversation screen".

## Task 13: The inbox, its entry points and the Message button

**Files:**
- Create: `Marauders/Presentation/Chat/ChatInboxView.swift`, `Marauders/Presentation/Chat/ChatEntryButton.swift`, `Marauders/Presentation/Chat/ChatEnvironment.swift`
- Modify: `Marauders/Presentation/Navigation/ProfileRoute.swift`, `Marauders/Presentation/Profile/ProfileView.swift`, `Marauders/Presentation/Profile/PublicProfileScreen.swift`, `Marauders/Resources/Localizable.xcstrings`

**Interfaces:**
- Consumes: Tasks 5, 9, 12.
- Produces:
  ```swift
  // ProfileRoute.swift
  enum ProfileRoute: Hashable { case followList(handle: String, kind: FollowListKind), profile(handle: String), chat(handle: String), chatInbox }
  struct ChatNavigation { let makeConversationViewModel: (String) -> ChatConversationViewModel; let makeInboxViewModel: () -> ChatInboxViewModel; let translation: ChatTranslationModel; let reading: ChatReadingLanguageStore }
  // ProfileNavigation gains: let chat: ChatNavigation
  // ChatEnvironment.swift
  extension EnvironmentValues { @Entry var chatUnreadViewModel: ChatUnreadViewModel? = nil }
  ```
- Identifiers: `chat.inboxButton` (label "Messages", value the unread count), `chat.inbox`, `chat.inbox.row` (label the handle and preview), `chat.inbox.unread`, `chat.inbox.empty`, `publicProfile.message`. New strings (Thai in the same task): "Messages" (the button and the screen title), "No messages yet", "Open the profile of someone who follows you back and tap Message.", "Message"; "Not sent" is Task 12's. `ChatEntryButton` reads the count from `chatUnreadViewModel` in the environment, and `ProfileRouteDestination` hands `navigation.authViewModel` to the conversation screen.
- `ProfileRouteDestination` opens `.chat(handle:)` as a `ChatConversationView` and `.chatInbox` as a `ChatInboxView`, each keeping its view model in `@State` as `PublicProfileDestination` does. An inbox row shows the other person's last message translated when it is not the viewer's (`translation.prepare(…, allowsHosting: false)`: an unknown source or a missing model leaves it as written) and `unsentPreview` with "Not sent" when there is one.

- [ ] **Step 1: Implement** the routes and `ChatNavigation`; `ChatEntryButton` (an envelope with a dot when the unread count is above 0) at the leading side of `ProfileView`'s navigation bar, pushing `.chatInbox`; `ChatInboxView` (pull to refresh, empty state, rows push `.chat(handle:)`); and the Message button in `PublicProfileScreen.header`, beside Follow, shown when `viewModel.canMessage` and pushing `ProfileRoute.chat(handle:)` with a `NavigationLink(value:)`, so it works in the Profile stack and in the profile sheet alike. **If Task 1's Q3 is no:** the button instead calls an `onMessage` closure and `ContentView` closes the sheet, selects the Profile tab and appends `.chat(handle:)` to that stack's path.
- [ ] **Step 2: Add the strings** with Thai; run `LocalizationCatalogTests`, `find-plain-strings.py` and `Scripts/check-layers.sh --strict`. Expected: pass, nothing new.
- [ ] **Step 3: Build** for the simulator (`xcodebuild build-for-testing`, same project, scheme and destination). Expected: BUILD SUCCEEDED with no new warning. This task's behaviour is covered by Task 15's UI tests; the whole unit target runs in Task 14.
- [ ] **Step 4: Commit**: "Add the inbox, its entry points and the Message button".

## Task 14: Wire chat into the composition root and the app shell

**Files:**
- Create: `Marauders/Presentation/Chat/ChatServices.swift`, `MaraudersTests/ChatCompositionTests.swift`
- Modify: `Marauders/Composition/AppDependencyContainer.swift`, `Marauders/Presentation/Main/ContentView.swift`, `Marauders/Presentation/Splash/AppRootView.swift`

**Interfaces:**
- Consumes: everything above.
- Produces:
  ```swift
  @MainActor struct ChatServices {
      let unread: ChatUnreadViewModel; let outbox: ChatOutbox; let translation: ChatTranslationModel; let reading: ChatReadingLanguageStore
      func resetForSessionChange()   // unread, outbox (items and drafts), translation (results and hints); the reading language is the iPhone's and stays
  }
  // AppDependencyContainer: init parameter `chatRepository: ChatRepository? = nil`; `let chat: ChatServices`;
  //   func makeChatConversationViewModel(handle: String) -> ChatConversationViewModel; func makeChatInboxViewModel() -> ChatInboxViewModel;
  //   `profileNavigation` fills `ProfileNavigation.chat`.
  // ContentView: new parameter `chat: ChatServices`.
  ```
- Composition: the repository is the injected one, else `UITestChatRepository(failsOnce: arguments.contains("UITEST_CHAT_SEND_FAILS_ONCE"))` under UI tests (not for the rejected-session test), else `DefaultChatRepository(apiClient: ChatAPIClient(client: transport, authorization: apiAuthorization))`. The engine is `UITestChatTranslationEngine` with `detectsThroughEngine: true` under UI tests, else `AppleChatTranslationEngine`. The container's `moderationViewModel.onAccountBlocked` also calls `outbox.discard(handle:)` and `Task { await unread.refresh() }`.
- `ContentView`: `.badge(chat.unread.count)` on the Profile tab item; a `.task(id: authViewModel.isSignedIn && scenePhase == .active)` that, while signed in and active, calls `chat.unread.refresh()` and sleeps `ChatRules.unreadPollInterval` in a loop (the friend-location task's pattern); `chat.resetForSessionChange()` in the `onChange(of: authViewModel.isSignedIn)` handler. `AppRootView` passes `chat: container.chat`, and puts `container.chat.unread` in the environment; both `#Preview`s are updated.

- [ ] **Step 1: Write the failing tests** (`ChatCompositionTests`, a container built with `chatRepository: StubChatRepository`): `theChatScreensTalkToTheRepositoryTheContainerWasGiven` (a conversation view model's load and the outbox's `send` reach the stub); `aSessionChangeEmptiesWhatBelongsToTheViewer` (RF 5: an outbox item, a draft, an unread count and a translation result are gone after `resetForSessionChange()`, and the reading language is unchanged); `blockingAPersonDropsTheirUnsentMessagesAndRefreshesTheUnreadCount` (call `moderationViewModel.apply(_:)` with an outcome whose effects are `[.account("@alice")]`: no outbox item for `@alice`, one more unread fetch); `theProfileNavigationCarriesTheChatFactories`.
- [ ] **Step 2: Run** `-only-testing:MaraudersTests/ChatCompositionTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the wiring above.
- [ ] **Step 4: Run** `ChatCompositionTests`, then the whole unit target (`-only-testing:MaraudersTests`; count the N it prints against the baseline plus this feature's new tests), `Scripts/check-layers.sh --strict` and `swift-format lint --strict` on the new files. Expected: pass, clean.
- [ ] **Step 5: Commit**: "Wire chat into the composition root and the app shell".

## Task 15: UI tests on the mock chat

**Files:**
- Modify: `MaraudersUITests/MaraudersUITests.swift`, `MaraudersUITests/MaraudersThaiUITests.swift`, `MaraudersUITests/MaraudersAccessibilityUITests.swift`

**Interfaces:**
- Consumes: Tasks 6 (the seeds), 11 (the fake engine), 12 to 14 (the identifiers); each file's own launch helper (`launchApp(extraArguments:)` in `MaraudersUITests`, `launchInThai(extraArguments:)` in the Thai file, `launch(_:textSize:)` in the accessibility file; all `private`, so each test lives in the file whose helper it uses). The viewer is signed in, reads in English (`UITEST` fixes the iPhone's languages to English and Thai, region US), and the fake engine makes the seeded messages read "Hello! How are you today?", "Glad to talk with you." and "Hi! Thanks for following.".

- [ ] **Step 1: Write the tests** (all in `MaraudersUITests` unless said):
  - `testTheInboxListsConversationsAndTheProfileTabCountsWhatIsUnread`: the Profile tab's value is "1"; the envelope opens an inbox with `@friend` (one `chat.inbox.unread`) and `@olena`; opening `@friend` and going back clears the dot and the tab's value. (If XCUITest exposes the badge somewhere else, read what the element dump shows.)
  - `testAConversationShowsTheOtherPersonsMessageInTheReadersLanguageAndTheOriginalOnRequest` (RF 4): `@friend`'s rows read the English fakes with a `chat.translatedFrom` caption "Translated on this iPhone from Thai"; the viewer's own row has none; `chat.showOriginals` shows the Thai and no captions; again shows the English.
  - `testSendingShowsTheMessageAndAFailedSendStaysUntilItIsRetried` with `UITEST_CHAT_SEND_FAILS_ONCE` (RF 2): sending "On my way" shows a `chat.unsent` row "Not sent. Tap to retry."; going back to the inbox shows `@friend` marked "Not sent"; opening it again still shows the row; tapping it sends it, and "On my way" is there once.
  - `testAMutualFollowsProfileOffersMessageAndTheChatOpensInsideTheSheet`: feed avatar, `publicProfile.follow`, then `publicProfile.message` opens `chat.conversation` while `publicProfile.root` still exists (this is Task 1's Q3 in the app); send "Hi from the sheet"; it shows once; close the sheet.
  - `testBlockingFromTheConversationClosesItAndDropsItFromTheInbox` (RF 3): `chat.more`, Block, confirm: the conversation closes, `moderation.banner` shows, and the inbox has no `@friend`.
  - `testTheReadingLanguageCanBeChangedFromTheConversation`: `chat.readingLanguage` reads "Reading in: English"; choosing Thai shows the Thai originals with no captions; choosing English shows the translations again.
  - Thai (`MaraudersThaiUITests`): `testTheChatScreensAreThai`: the envelope's label, the inbox title and the composer's placeholder have Thai characters.
  - Accessibility (`MaraudersAccessibilityUITests`): `testTheChatControlsAreAtLeast44PointsAndLabelled`: the envelope, send and reading-language controls have a non-empty label and a frame of at least 44 by 44; at the largest text size (as the other tests of this file set it) the composer stays on screen.
- [ ] **Step 2: Run** each new test alone by `-only-testing:MaraudersUITests/MaraudersUITests/<name>` (and the Thai and accessibility ones). Expected: pass. A failure whose element dump shows a different pid or `@somsak` is the Xcode-Run clash described above: run it again alone.
- [ ] **Step 3: Run the whole UI target** under `caffeinate -dims` in the background. Expected: every test passes except the one known simulator-only red.
- [ ] **Step 4: Commit**: "Cover chat with UI tests".

## Task 16: Record the design, verify the whole branch, hand off the rollout

**Files:**
- Create: `docs/adr/014-chat-with-translation.md`
- Modify: `docs/adr/README.md` (one row), `ARCHITECTURE.md` (one line where it lists what the app does, if it lists features)

- [ ] **Step 1: Write ADR-014** in the shape of ADR-013: Status (built and tested; every production step is the owner's), Scope, Context, Decision (the 18 calls, shortly), Alternatives (the spec's A to F), Consequences with the rollout order of Step 5 and these known limits: nothing arrives while the app is closed; a force-quit loses an unsent message; messages are stored as plain text the operator can read; no per-message report; Guideline 1.2 is only partly met; translation quality and download size are what Task 1's note records; a message committed out of order by a few milliseconds can miss one `after` poll and appears at the next reload; the privacy manifest's collected-data list is still empty (an existing gap, not chat's alone); the 409 answer exists for two sends of one client id at the same instant.
- [ ] **Step 2: Verify the whole branch:** `cd backend && npm test` (exit 0; 741 cases plus this feature's); the whole unit target; the whole UI target (Task 15's run is the proof if nothing changed since); `Scripts/check-layers.sh --strict`; `find-plain-strings.py`; `swift-format lint --strict` on every new Swift file. Record the counts in the ADR.
- [ ] **Step 3: Prove the SQL on a real Postgres**, with the owner's yes to install PGlite from the offline cache: a scratch script (not committed) applies `backend/sql/*.sql` in order and runs the statements of `db/chats.ts` for a first send that creates the pair and the message, a replay that returns the stored message and writes nothing, not mutual, blocked each way, self, the inbox, the unread count, a page with `before` and with `after`, a read marker that never moves back, and the cascade (deleting one `app_users` row leaves no conversation and no message, RF 3). Record the result in the ADR.
- [ ] **Step 4: The phone check, on the owner's yes** (a Thai and a Ukrainian account, or the owner's and a test one): each reads the other's message translated; the originals toggle; the reading language change; a conversation opened inside the profile sheet; the first-use download; and ask the owner to have a Ukrainian speaker read a few translated Thai messages (quality is unmeasured: spec Risks). Record what happened in the ADR.
- [ ] **Step 5: Hand the rollout to the owner, each step their own yes and in this order:** merge into `main`; migration 025 with `--dry-run`, then for real; deploy the Worker (migration before the Worker); push `main` before any TestFlight build; the owner reviews the Thai of the new strings (the list is in Tasks 6, 12 and 13); Jenkins Build Now; App Review notes that say where chat, Report and Block are; the Privacy Policy and the App Store privacy answers say that chat text is stored readable by the operator.
- [ ] **Step 6: Commit** the docs: "Record the chat design in ADR-014".
