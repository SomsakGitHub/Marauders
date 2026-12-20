# Chat with per-reader translation: design

Date: 2026-12-01. Status: **approved by the owner on 2026-12-01 ("อนุมัติ เขียนแผนต่อ"), none of the 18 calls overruled; the plan is `docs/superpowers/plans/2026-12-01-chat-translation.md`. When it was approved nothing was built, committed, migrated or deployed. Shipped since: merged into `main` as `e53e547` on 2026-12-02, migration 025 applied and the Worker (version `6d80ab13`) deployed to production the same day; the record of how it was built and rolled out is `docs/adr/014-chat-with-translation.md`.** Written after the owner asked for "สร้างระบบแชท พิมพ์ภาษาของตัวเอง อีกฝ่ายอ่านรู้เรื่อง" and answered two questions (who talks to whom and why; what happens when the app is closed). A fresh reader checked the draft against the code the same day and its corrections are folded in. A decision the owner made is marked **Owner**. Anything else is my call and is marked **Call**, to be overruled where the owner disagrees (all of them are listed again at the end).

Size: a project. One migration with two tables, one new Worker route file plus one added field on the public profile read, a new flow in the app (two entry points, an inbox, a conversation screen, on-device translation, an outbox for unsent messages), new strings in two languages, tests in all three halves, one ADR. My estimate is 16 to 18 plan tasks, a little more than report/block.

## Intent and why

Two people who follow each other in Marauders, one Thai who types Thai and one Ukrainian who types Ukrainian, should be able to talk and each understand the other in their own language. The owner's goal, quoted: "ให้คุยกันเข้าใจด้วยภาษาที่ตัวเองเข้าใจ".

The app already promises this for content: a viewer hears a clip in their own language (on-device dubbing) and reads a comment in their own language (on-device translation). Chat extends the promise from content to conversation. The follow-back is the consent: nobody can write to a person who has not followed them back.

Decisions the owner has made (quoted so they are not re-opened):

- **Who:** one-to-one, between two people who follow each other ("ติดตามกันและกัน").
- **Languages:** each person types in their own language and reads every message in their own language.
- **Delivery:** "เห็นตอนเปิดแอปเอง". A person sees a new message when they open the app. No push notification and no live socket in this version.
- **Standing decisions that apply here:** all AI and translation stay on the iPhone (the Worker stores only the original text, as for comments). Comments translate the whole page by default with one "Show originals / Translate all" toggle and no per-row buttons. A block in either direction hides each person from the other. Every commit, push, deploy and migration is the owner's separate yes. Tests run on the iOS 27.2 simulator.

## What exists today

Facts read from the code on 2026-12-01.

- **Mutual follow** is a self-join on `user_follows` ([backend/src/routes/friendLocations.ts:55](../../../backend/src/routes/friendLocations.ts)), the same rule that decides who sees whose map pin. Following is open to anyone (`PUT /v1/users/{handle}/follow`), so "mutual" means both sides chose it.
- **Block** (`user_blocks`, migration 024) hides each person from the other in either direction, and `setBlock` ends every follow between the two in one statement ([backend/src/db/blocks.ts:17](../../../backend/src/db/blocks.ts)). Reads add `NOT EXISTS (SELECT 1 FROM user_blocks ...)` before their `LIMIT`. Deleting an account is one SQL statement and every table that points at a person cascades, so a chat table with `ON DELETE CASCADE` is deleted with the account for free.
- **Report** (`reports`, migration 024) has exactly one target: a clip, a comment or a person (`reports_one_target`). A message target would need a migration of its own.
- **Comments** are the pattern to copy. The Worker stores the original text and a nullable base language (`normalizeCommentLanguage`, limited to the 22 listening languages). The app sends no language (`CommentsViewModel.swift:229` posts only the body), so only the reader's iPhone works out the language (`CommentTranslation.source`: `NLLanguageRecognizer` at 0.6 confidence or more, else Apple Translation detects it) and translates, with one `.translationTask` per row in `CommentRow.swift`. The page translates by default and a toolbar button shows the originals. The comment rules (visible characters, controls, line breaks) are mirrored in the Worker and the app (`normalizeCommentBody`, `CommentRules`).
- **Two different "languages I read in" exist, and neither is made for chat.** Comments open in the language of the iPhone's region and fall back to the listening language only when the app cannot translate into it (`commentLanguage`, `VideoFeedView.swift:58`). The listening language (`ListeningLanguageStore.effective`) is the explicit choice in Settings, else "automatic" = the first language of the iPhone, except an English-first iPhone in a country whose own language is also on its list. It is the **dubbing** setting: its picker is titled "Listening language", its footer says clips are dubbed into it, a choice there changes every clip's dubbing and the Settings language-model list, and it greys out any language with no system voice or no dubbing source (`ListeningLanguagePickerViewModel`, `SystemListeningLanguageAvailability`). A Ukrainian living in Thailand with an English iPhone gets Thai comments (region) and English as the listening language.
- **The public profile** answers `followedByViewer` and `isViewer` but not whether that person follows the viewer back ([backend/src/db/users.ts:198](../../../backend/src/db/users.ts)). The Follow button lives in `PublicProfileScreen.swift:215`.
- **A public profile opens in two ways:** as a sheet over the whole app from the feed and the map (`ContentView.swift:164`), and as a pushed screen from the Profile tab and the follow lists. A Message button will sit inside a sheet as often as inside the Profile tab's stack.
- **The language-download flow does not cover this pair.** `LanguageModel.translationModels` builds only pairs from the dubbing sources (English, Spanish, Dutch) into the listening languages, and its session is hosted on the Settings screen. Thai to Ukrainian is not in it.
- **The tab bar already holds five tabs** (Feed, Map, Profile, Upload, Settings, `ContentView.swift:30`). A sixth makes iOS fold the fifth and sixth into "More". The Profile screen's navigation bar has Sign Out on the trailing side and nothing on the leading side.
- **No push and no live channel exist.** Nothing in the app, the project settings or the Worker mentions APNs; `backend/wrangler.toml` has R2 and rate limits only; the Worker is a plain `fetch` handler.
- **Apple Translation offers Thai and Ukrainian directly.** A read-only probe on this Mac (macOS 26.7) asked `LanguageAvailability`: uk to th and th to uk answer `supported` (downloadable, not installed). The control pairs da, sv and nb to th and a made-up language answer `unsupported`, so the probe can say no. Not measured: the iPhone's own answer, the quality of the translation, the size of the downloads.
- **Rollout facts** (report/block): the owner presses every production step; the migration runs before the Worker; Jenkins is stopped, so a TestFlight build is the owner's step; the repo is public.

## Goals

1. A signed-in person can open a conversation with someone they follow and who follows them back, write in any language, and read the other person's messages in the language they chose to read in. Their own messages show as typed. The original of any translated message is one toggle away.
2. Translation runs on the reader's iPhone. The Worker never sees a translation and nothing is sent to an AI service.
3. A person sees a new message when they open the app: a count on the Profile tab, an inbox, and a conversation that refreshes itself while it is open.
4. Block, report (of the person), account deletion and the hidden rule work in chat as everywhere else.

## Non-goals (this version)

Push notifications, a WebSocket or any live channel, typing indicators, read receipts, groups, photos, voice, stickers, clips shared in chat, editing or deleting a message, deleting a conversation, search, message requests from people who are not mutual followers, a per-message report, a preview of what the other person will read, end-to-end encryption, a message translation kept on disk, an unsent message that survives a force-quit, Ukrainian (or any new) language for the app's own labels.

## Anti-goals (a failure even if it technically works)

- A message the reader cannot read with no explanation: every failure to translate (model not installed, pair unsupported, session failed) shows the original text and says why.
- A person who is not a mutual follower, or who is blocked either way, being able to send, or to see that the conversation exists.
- A message sent twice because an answer was lost, or an unsent message that vanishes while the app runs: it stays visible as "Not sent" with a retry wherever the person navigates. (A force-quit loses it; see the Calls.)
- Messages that outlive the account of either person.
- A chat that makes the feed or the map slower: nothing here runs in the feed's path.
- Chat changing how clips are dubbed, or the reverse.

## Constraints

- The Worker is a plain `fetch` handler on Cloudflare with Neon over HTTP: each SQL call is one statement, so a multi-step write is one statement with CTEs (as `setBlock`). Cloudflare's free-plan limit of subrequests per request is far from this design's needs.
- The app is MVVM + Clean with a layer checker, hand-made dependency injection through `AppDependencyContainer`, deployment target iOS 27.
- Apple Translation: a SwiftUI view hosts the session (`.translationTask`) when a download sheet or automatic source detection is needed. The iOS 27.2 SDK also has a view-less `TranslationSession(installedSource:target:)` with `translations(from:)` for a batch (each request carries a `clientIdentifier`, each response its `sourceLanguage`), for pairs that are already installed. Hosted sessions already run in production inside a sheet (comments) and a full-screen cover (the player). An earlier device-test harness hung when its hosted session was presented modally or with `.lowLatency`; that is not in the repo and was never shown to affect the app, but a conversation pushed inside the profile sheet is new ground, so the plan's first task proves it on the owner's phone. The first translation of a pair needs its language models, which Apple's own sheet downloads.
- New strings need Thai in the catalog (checked by `LocalizationCatalogTests` and `find-plain-strings.py`), and the owner reviews the Thai before a TestFlight build.
- Whether Apple Translation runs on the simulator is unverified. The plan's first task finds out. If it does not, tests use a fake translation seam and one real check runs on the owner's phone, on the owner's yes.

## Approaches considered

**A. REST chat, translation on the reader's iPhone (chosen).** Messages go through ordinary HTTP routes into Neon. The app asks for new messages when a conversation is open (every few seconds) and for an unread count when the app opens and every minute while it is active. Each reader's iPhone translates what it shows. Smallest, matches the owner's two answers, reuses the comment machinery. Trade-off: a person who never opens the app never learns of a message.

**B. A plus push.** Needs an APNs key from the owner's Apple developer account, a device-token table, a sender in the Worker, the push entitlement, a permission prompt and a real phone to test. Declined by the owner for this version ("เห็นตอนเปิดแอปเอง"). It can be added later without changing A: a push could only say "new message from @handle", never show the text, because the Worker holds only the sender's original and the reader may not read that language.

**C. A plus a live channel (Durable Objects with WebSockets).** Instant delivery inside an open conversation. A new kind of Worker (a Durable Object binding, which `wrangler.toml` must repeat for staging), and a socket dies when the app is suspended. Nothing the owner asked for needs it. Later, if wanted.

**D. Translate on the Worker with an AI service.** Same text for both readers, no model download, and a push could show it. Rejected: it breaks the owner's rule that translation stays on the iPhone, sends private conversations to a third party, and costs money per message.

**E. Translate on the sender's iPhone before sending.** Rejected: both people send and read, so each iPhone needs the same two languages installed anyway; it needs the reader's language known to the sender in advance, stores a translation that a modified app can falsify, and cannot follow a reader who changes language later.

**F. Chat on Firebase (Firestore).** Real-time and push for free, but a second database, a second login to bridge, and the block and report rules written as SQL would not apply. Rejected.

## Design

### Who can talk

- **Open and send:** the sender and the recipient follow each other, no block either way, not the same person. Checked by the server on every send, not by the app.
- **Unfollow later (Call):** the history stays readable by both; sending answers 403 "not mutual" until they follow each other again. The composer says so.
- **Block:** the conversation disappears for both. A blocked pair answers 404 as if the person did not exist (the hidden rule; no way to tell "blocked" from "no such person").
- **Account deletion:** conversations and messages cascade away, including the other person's copy.

### Data (migration 025)

Two tables, the builder's to refine:

- `chat_conversations`: one row per pair. `user_low` and `user_high` (`user_low < user_high`, unique pair, both `ON DELETE CASCADE`), `created_at`, `last_message_at`, `last_sender_user_id`, and one read marker per side (`low_read_at`, `high_read_at`). Unread for a person means: the last message is from the other person and is newer than their marker. That makes the inbox and the unread count single index reads with no scan of messages.
- `chat_messages`: `id`, `conversation_id` (cascade), `sender_user_id` (cascade), `body` (1 to 1,000 characters), `language` (nullable base code, not sent by the app in this version), `client_id` (a UUID made by the app, unique with the conversation and sender, so a retry after a lost answer cannot post twice), `created_at`. Index `(conversation_id, created_at DESC, id DESC)`.

### Worker routes (all need a session; a conversation is addressed by the other person's handle, never by a user id, as follows are)

- `GET /v1/chats`: the inbox, newest first, at most 50: the other person's handle and avatar, the last message (original text, its language, time, who wrote it) and whether it is unread. Also the total unread count.
- `GET /v1/chats/unread`: only the count of unread conversations, for the 60-second poll.
- `GET /v1/chats/{handle}/messages`: newest first with a cursor, plus an "only newer than this" form for the 5-second poll. Answers `canSend` (they follow each other right now) so the composer is right.
- `POST /v1/chats/{handle}/messages`: `{ body, language?, clientId }`. One statement with CTEs: check mutual and no block, upsert the conversation, insert the message, update `last_message_at` and `last_sender_user_id`. Answers 404 (no such person, or blocked), 403 (not mutual), 422 (self, or a body that fails the text rules), 429, 413 (request cap).
- `POST /v1/chats/{handle}/read`: moves the caller's marker to the newest message the app showed (a timestamp or message id from the app, not "now", so a message that arrived while the screen was open is not marked read unseen).
- Text rules: the comment rules generalised with a maximum of 1,000 characters (the Worker's `normalizeCommentBody` and the app's `CommentRules` each get a length parameter instead of a copy). Language, when one is sent: `normalizeCommentLanguage`.
- Rate limits (Call): sending 30 per minute, reading 120 per minute, each its own scope through `enforceDatabaseRateLimit`.
- The routes live under `/v1/chats`, so they avoid the `/v1/users/` catch-all in `index.ts`.
- **Public profile:** one added field, `followsViewer` (viewer-relative, false for a guest), in both profile queries and the response, so the app shows "Message" only when `followedByViewer && followsViewer`. Additive, so older apps ignore it.

### The app

- **Domain:** `ChatMessage`, `ChatConversation`, a `ChatRepository` protocol and use cases (inbox, messages, send, mark read, unread count).
- **Data:** an HTTP implementation next to the other API clients, and in-memory `UITest*` stubs.
- **Presentation:** an inbox screen, a conversation screen with a composer, and one app-wide unread view model that polls every 60 seconds while the app is active and when it becomes active. The conversation view model polls every 5 seconds only while it is on screen and the app is active, and asks for messages newer than its newest. It sends optimistically.
- **Outbox (Call):** one app-wide outbox in memory holds every unsent message and every half-typed draft, per conversation, so leaving the screen loses neither. A failed send stays in the conversation as "Not sent. Tap to retry" and reuses its `client_id`; the inbox marks a conversation that has one; a send in flight is finished after the app goes to the background with the existing `BackgroundExecution` helper; sign-out empties the outbox and the drafts. A force-quit loses what is in it. Persisting it (private text on disk, a resend on the next open, an "unsent" mark that survives, and a renamed handle breaking the address, ADR-013 known limit 14) is about three more plan tasks and is left out.
- **Entry points (Call):** an envelope button at the leading side of the Profile screen's navigation bar with a dot or count when something is unread, a `.badge` on the Profile tab item, and a "Message" button next to Follow on the profile of someone who follows the viewer back. No new tab. The conversation screen has to work both pushed in the Profile tab's stack (a new case in `ProfileRoute`) and pushed inside the profile sheet that the feed and the map open. If hosting translation inside that sheet proves unworkable, the Message button closes the sheet and opens the conversation in the Profile tab.
- **Composition:** the repository, the outbox and the view models are built in `AppDependencyContainer` and passed down, as comments and follows are; Presentation does not import Data.
- **Moderation:** the conversation's "..." menu reuses the existing person report sheet and block alert through `ModerationViewModel`; blocking closes the conversation and the banner tells the viewer.

### Language rules

- **Sender (Call):** the app sends no language, exactly as comments do. The column and the route's optional `language` field stay for later (a sender's phone could send its keyboard's language, which the reader's phone cannot know). *Changed 2026-12-20: a typed message now carries the language its sender's iPhone reports, see ADR-014 ("Translation, as built").* The reader works the language out: `NLLanguageRecognizer` at 0.6 confidence or more is taken as the source, anything shorter or mixed is left to Apple Translation to detect. Chat messages are often very short, so the builder should consider keeping, per conversation, the language of the other person's last confident message and using it as the source hint for their short ones.
- **Reader (Call): a chat-only reading language.** It starts as `ListeningLanguageStore.effective`, is **shown at the top of the conversation** ("Reading in: Thai") and is changed there from a small menu of the 22 languages with no voice or dubbing rule. It is stored on its own and never touches dubbing, the listening language or the Settings model list. It is a third rule next to the comments' (region first) and dubbing's, chosen because a chat read in the wrong language is useless and because the listening language is a dubbing setting.
- **Display:** a message in the reader's own language, and the reader's own messages, show as written. Any other message shows translated, with the small caption the comments use ("Translated on this iPhone from Thai") and one toolbar button to show all originals, as comments do. Inbox previews are translated the same way, best effort, falling back to the original.
- **Mechanics (Call):** one translation session per screen, not one per row, translating the shown messages as a batch keyed by message id (a view-less session when the pair is installed, a hosted one for downloads and automatic detection). Translations are kept in memory by message id and reading language and are done again after a relaunch.

### When translation cannot happen

The original is always shown. The caption says which of three things happened: the language models are not installed (with a button that hosts the download of this pair on the conversation screen; the Settings list does not hold Thai to Ukrainian, so the button cannot just open it), the pair is unsupported on this iPhone, or the translation failed (with a retry). Nothing blocks reading or sending.

### Moderation, deletion, privacy

- Report: the person report and block that exist. A per-message report is a small later slice (one migration adding a target and a unique index, one more reason in the sheet).
- Messages are stored as plain text in the database and the operator can read them. They are not end-to-end encrypted. The Privacy Policy and the App Store privacy answers must say so before outside testers, and `PrivacyInfo.xcprivacy` (whose collected-data list is empty today) needs the user-content entry.
- App Review Guideline 1.2 (user-generated content) is only partly met: report and block exist, filtering before posting and a contact address do not (same gap as report/block). The App Review notes should say where Report and Block are.

### Tests

- **Worker:** a `test:chat` runner modelled on `test:comments` and `test:moderation`, added to `npm test`: the text rules, the mutual rule, blocks in both directions, unfollow, paging and the "newer than" form, the idempotent retry, rate limits, deletion cascades. A real-Postgres proof on PGlite, as for report/block (needs the owner's yes to install it from the offline cache).
- **App:** unit tests for the view models with fakes (polling start and stop, optimistic send and retry, the rule that an old answer never overwrites a newer one), for the outbox (a send outlives its screen, a retry reuses its client id, sign-out empties it), for the language rules, and for the translation state machine behind a fake seam; UI tests on a mock chat; the Thai catalog tests. All on the iOS 27.2 simulator.
- **Real translation** of a Thai and a Ukrainian message on the owner's phone, once, on the owner's yes, including a conversation opened inside the profile sheet.

### Rollout (each step the owner's separate yes)

Commit the work; run migration 025 with `--dry-run` first, then for real; deploy the Worker (migration before Worker); push `main` before any TestFlight build; the owner reviews the new Thai strings, starts Jenkins and presses Build Now; App Review notes mention chat, Report and Block. The delete-account route needs no change.

## Calls I made (for the owner to check while reading)

1. **The reading language is chat-only.** It starts as the listening language, is shown and changeable inside the chat from its own menu, and never changes dubbing. (Comments use the region first; dubbing uses its own picker; this is a third rule.)
2. **Unsent messages and drafts live in an app-wide outbox in memory.** They survive leaving the screen but not a force-quit. Persisting costs about three more tasks and puts private text on disk.
3. No new tab: an inbox button on the Profile screen, a badge on the Profile tab, a Message button on a mutual follower's profile. The conversation must also work inside the profile sheet; if it cannot, Message closes the sheet and opens the chat in the Profile tab.
4. After an unfollow the history stays readable and sending stops until they follow each other again.
5. Text only, up to 1,000 characters (comments allow 500), the comment line-break rule.
6. Report is the person report plus block; a per-message report comes later.
7. Polling: 5 seconds inside an open conversation, 60 seconds for the unread count and when the app becomes active; nothing while the app is in the background.
8. A blocked pair answers 404, not 403.
9. Conversations are addressed by handle; no user ids leave the Worker.
10. Deleting an account deletes the whole conversation for the other person too.
11. Each send carries a client-made id so a retry cannot post twice.
12. Translations live in memory only.
13. The app sends no message language in this version (as comments do); the reader detects it.
14. Inbox previews are translated too, best effort.
15. The feature ships visible, with no hiding switch (one line to add, as for comments, if wanted).
16. Messages are kept until an account is deleted; no deleting a message or a conversation.
17. A Ukrainian reader sees English labels around the translated messages: the app has no Ukrainian strings.
18. The routes live under `/v1/chats`, the read marker is per side on the conversation row, and the sending and reading rate limits are 30 and 120 per minute.

## Risks and open items

- **Quality is unmeasured.** Apple offers the pair, but nobody has judged its Thai and Ukrainian output. A zero-cost check: type a few Thai sentences into the Translate app on the iPhone and let a Ukrainian speaker read them. If it is poor, approach D or a pivot through English comes back to the table.
- **First-use friction.** Every reader's iPhone downloads the language models before the first translation (size unknown). The conversation shows the originals until then.
- **A batch of mixed-language messages with no known source** may not translate in one call. The plan's first task proves the batch behaviour (or its limit) before the screens are built.
- **A conversation pushed inside the profile sheet** is new ground for hosting a translation session (comments use a sheet and the player a full-screen cover, not a pushed screen inside a sheet). The same first task covers it on the owner's phone.
- **Without push, a conversation depends on people opening the app.** The owner accepted this.
- **Polling cost** is small for a few users (a 5-second request per open conversation) and is the reason to revisit a live channel if chat becomes popular.

## Left to the builder

Exact column types, constraint and index names; the cursor format; the route status codes beyond the ones above; how the translation seam is shaped so it can be faked; the layout, colours, empty states and accessibility labels of the two screens; the Thai wording; the polling intervals if measurement says otherwise; the per-conversation language hint; the order of the plan's tasks.
