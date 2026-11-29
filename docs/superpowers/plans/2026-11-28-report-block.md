# Report and Block Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A signed-in viewer can report a clip, a comment or a person and can block an account; the Worker hides what they reported or blocked from every read; the owner lists reports, removes content, dismisses reports and ejects an account from a terminal.

**Architecture:** Migration 024 adds `user_blocks`, `reports` and `banned_apple_subs`. Three new route groups each run one SQL statement; every existing read and write that touches another person's clip, comment or account gains an inline `NOT EXISTS` clause that carries the viewer id (null for a guest, which hides nothing); Apple sign-in refuses a denied id with 403. The owner's side is `npm run reports`, in the style of `db:purge`. The app adds Domain and Data for report and block, a report sheet, four entry points and a Blocked accounts screen, and drops hidden content from the view models already on screen.

**Tech Stack:** Cloudflare Worker (TypeScript, Neon HTTP driver, R2), node:test with esbuild runners, PGlite (a scratch proof only); iOS SwiftUI, MVVM + Clean Architecture, Swift Testing, XCUITest.

**Spec:** `docs/superpowers/specs/2026-11-27-report-block-design.md` (approved by the owner on 2026-11-28). Read it first. This plan cites the numbered parts of "The design" as §1 to §8, and "Rollout", "Verification", "Known limits" and "My calls" by name; it does not repeat them.

## Global Constraints

- **Scope:** one migration (024); no Worker secret, no Worker dependency, no Swift package; no new layer-checker exception (`Marauders-ios/Scripts/check-layers.sh --strict` stays clean at its nine entries); every new JSON field is additive; `/v1/auth/dev` and `/v1/auth/refresh` do not change.
- **The hidden rule (§7), one definition, written inline in each statement (the Neon tagged template composes no fragments):** for a viewer `$v` (a uuid, or null for a guest) a *clip* is hidden when `user_blocks` holds a row joining `$v` and the clip's `owner_user_id` in either direction, or `reports` holds a row with `reporter_user_id = $v` and `target_video_id = <the clip>`; a *comment* is hidden by the same two tests against its author, or a `reports` row with `target_comment_id`; a *person* is hidden by the block test only. Each statement carries it as `NOT EXISTS (…)` in its WHERE, before ORDER BY and LIMIT, so pages stay full. A null viewer matches nothing, so a guest sees what they saw before: one statement, no second variant. A hidden target answers the 404 its route already has (`video not found`, `profile not found`), never 403 and never a word about blocking. `dismissed_at` is never read by a hide.
- **Statement budget:** no read path gains a query; no write needs more than one. Per request the statement count is today's, plus one rate-limit statement on the writes that have one. Tests assert the count.
- **Routes (§6):** `POST /v1/reports`, `PUT` and `DELETE /v1/users/{handle}/block`, `GET /v1/users/me/blocks` with the statuses and bodies of the §6 table. `target` is a clip uuid, a comment uuid or a handle read by `parseHandle` (`@` plus lowercase). The blocks list is session-only like `friend-locations` (no rate limit), at most 200, newest first, no cursor, matched before the catch-all `GET /v1/users/`.
- **Reasons and note (§1):** reason codes `spam`, `harassment`, `sexual`, `violence`, `hate`, `private_info`, `other`. The note is at most **300 Unicode characters counted as code points**: the Worker counts `[...note].length`, Postgres `char_length`, the app `note.unicodeScalars.count`, never `String.count`; it is trimmed and blank means none. A request body over 4 KiB is 413.
- **Rate limits** through `enforceDatabaseRateLimit`, per user id: `{ scope: "report", limit: 30, windowSeconds: 3600 }` and `{ scope: "block", limit: 30, windowSeconds: 60 }`.
- **Ban (§3, §4):** `POST /v1/auth/apple` answers 403 `{ "error": "account not allowed" }` for a denied id, checked after the identity token is verified and before `upsertUserByAppleSub`; a database error in that check is 500. Script phrases live in `environments.json` as `confirm.remove` and `confirm.ban`: `remove staging`, `ban staging`, `remove production`, `ban production`.
- **Copy the owner fixed (exact English; each key also needs Thai in `Localizable.xcstrings`):** report banner "Thanks. We hid this for you and will review it."; for a person without the block "Thanks. We'll review it."; for a 404 "That's no longer available."; block alert title "Block @handle?" with message "They won't see your clips, comments or location, and you won't see theirs. They won't be told." and buttons Block (destructive) and Cancel; block banner "Blocked @handle. You can undo this in Settings."; Settings row "Blocked accounts", empty state "You haven't blocked anyone.", footer "People you block can't see your clips, comments or location, and you can't see theirs. They aren't told."; sign-in 403 "This Apple ID can't be used with Marauders."; switch "Also block @handle"; menu items "Report this clip", "Report this comment", "Report @handle", "Block @handle"; the seven reason labels of §1. **Mine, not the owner's** (My calls 10): the block banner, the sign-in text and the person-report banner without a block, above; and, for a report that also blocked, "Thanks. We blocked @handle and will review it." (the spec only says the banner "says so").
- **App rules:** Presentation names no Data type; a `*View.swift` names no use case or repository; every new `String(localized:)` key has Thai text with matching placeholders (`LocalizationCatalogTests`) and every new Domain error case has a row in `LocalizedErrorTextTests`; doubles are `final class … @unchecked Sendable`, never `actor`; new files go into the synchronized folders, so `project.pbxproj` is not edited; the app target's default isolation is MainActor; `Marauders-ios/Scripts/check-layers.sh --strict` is run before each app commit.
- **Process:** work in a worktree branch cut from main at 82df2a4 (this plan names it `claude/report-block`; the branch that was built is `worktree-report-block`, because the harness names the branch), one commit per task with a short imperative message like the repo's; while the work was built the spec and this plan were untracked files of the main checkout, so a worktree did not contain them and the builders read them by absolute path (both were committed after the merge); no push, merge, deploy, migration run, secret or production call without the owner's explicit yes, and nothing here deletes production data.
- **Test commands.** Worker: `cd backend && npm run test:moderation` (this feature) and `npm test` (typecheck, script tests and every suite; green on main at 82df2a4). App, on the iOS 27.2 simulator only:
  ```bash
  xcodebuild test -project Marauders-ios/Marauders.xcodeproj -scheme "Marauders Staging" -destination 'platform=iOS Simulator,id=902C645A-22D9-47F3-86B0-3E4623B6B2A9' -derivedDataPath <scratchpad>/DerivedData-sim -clonedSourcePackagesDirPath <scratchpad>/SourcePackages -IDEBuildingContinueBuildingAfterErrors=YES -only-testing:MaraudersTests/<Suite>
  ```
  One `-only-testing:` per suite, each written out. A run counts only when it prints `Test run with N tests` with the N you expect. Baseline measured 2026-11-28 at 82df2a4: **unit 1472 tests in 148 suites, all passing**. The UI target takes about 25 minutes: start it as `caffeinate -dims bash <script>` in the background and wait for its notice; its one known simulator-only red is `testACommentInAnotherLanguageGivesThePageASwitchAndNoButtonOfItsOwn`.

## Review Focus

Five inputs or conditions the spec implies and a person will meet, most likely first. Each is pinned by the test tagged with its number in the task named.

1. **A note in Thai or with emoji** (`ที่` is one character of three scalars, `😀` two UTF-16 units): 300 characters go through, 301 are refused, and the app's counter, the Worker and Postgres count the same thing. Tasks 3, 10 and 11.
2. **A report or block that fails, or is tapped twice:** nothing is hidden, the sheet stays open with an error and "Try Again", and one tap sends one request. Tasks 11 and 13.
3. **The clip being watched is the one reported or blocked** (first, middle, last or only clip): the next clip plays or the feed shows its empty state, with no crash, and the saved copy and the map pins lose it too. Tasks 12 and 13.
4. **The item is already gone, or the viewer is a guest:** a 404 drops the item with "That's no longer available." and no error; a guest who taps More or "…" is sent to sign in and nothing is sent. Tasks 11, 13 and 14.
5. **`ban` stopped halfway, or run again after the account is gone:** one deny row, a failed file delete keeps the rows, the re-run finishes, and a handle already gone says "already banned" and writes nothing. Task 8.

---

## Task 1: Migration 024

**Files:**
- Create: `backend/sql/024_reports_blocks_bans.sql`
- Modify: `backend/test/scripts/migrations.test.mjs`

**Interfaces:**
- Produces: the tables of §5 exactly. Task 3 maps the foreign-key names Postgres gives an inline `REFERENCES`: `reports_reporter_user_id_fkey`, `reports_target_video_id_fkey`, `reports_target_comment_id_fkey`, `reports_target_user_id_fkey`.

- [ ] **Step 1: Write the failing tests** in `migrations.test.mjs`: append `"024_reports_blocks_bans.sql"` to `REAL_NAMES`, retitle the listing test "lists the 23 real files in numeric order and never 004", and add "024 is eight idempotent statements": `statementsFromSql` over the file gives 8 statements (3 `CREATE TABLE`, 5 `CREATE INDEX`), each containing `IF NOT EXISTS`.
- [ ] **Step 2: Run** `cd backend && node --test test/scripts/migrations.test.mjs`. Expected: FAIL (the file is missing).
- [ ] **Step 3: Create the file** from the SQL block of §5, verbatim, keeping the `reason` CHECK. The runner splits on `;`, so no comment may contain one.
- [ ] **Step 4: Run** `npm run test:scripts`. Expected: pass.
- [ ] **Step 5: Commit** (the two files): "Add migration 024: user_blocks, reports and banned_apple_subs".

Applying the migration to a database is Rollout step 1 and the owner's, never a step here.

## Task 2: The block routes, and the runner for this feature's Worker tests

**Files:**
- Create: `backend/src/db/blocks.ts`, `backend/src/routes/blocks.ts`, `backend/scripts/test-moderation.mjs`, `backend/test/moderation/support.ts`, `backend/test/moderation/blocks.test.ts`
- Modify: `backend/src/index.ts` (the three matches), `backend/package.json` (script `test:moderation`, appended to the `test` chain after `test:account-deletion`)

**Interfaces:**
- Produces:
  ```ts
  // db/blocks.ts
  export const BLOCK_LIST_LIMIT = 200;
  export type BlockedAccount = { handle: string; avatarURL: string | null };
  export async function setBlock(databaseUrl: string, viewerId: string, handle: string): Promise<"blocked" | "not_found" | "self">; // ONE statement: the block row and the follows between the two, both ways
  export async function clearBlock(databaseUrl: string, viewerId: string, handle: string): Promise<"unblocked" | "not_found">;
  export async function listBlockedAccounts(databaseUrl: string, viewerId: string): Promise<BlockedAccount[]>;
  // routes/blocks.ts (same shape as handleFollowChange)
  export async function handleBlockChange(env: Env, rawHandle: string, viewerId: string, blocked: boolean): Promise<Response>;
  export async function handleBlockList(env: Env, viewerId: string): Promise<Response>;
  // test/moderation/support.ts, shared by every moderation test file (copy the helpers from test/follows.test.ts)
  export const VIEWER, ALICE, BOB, VIDEO, COMMENT: string;
  export const env: Env;
  export function tokenFor(userId: string): Promise<string>;
  export function call(method: string, path: string, token?: string | null, body?: unknown): Promise<Response>;
  export function statement(pattern: RegExp): Query | undefined;
  export const folded: (text: string) => string;
  export function databaseError(code: string, constraint?: string): Error;
  /** Asserts the §7 rule in one recorded statement: `user_blocks` appears; `reports` appears with `target_video_id` or `target_comment_id` per `reports` ("none" = absent); both come before the statement's final ORDER BY, when it has one; `values` holds `viewer` (for null: holds null). */
  export function assertHiddenRule(query: Query, options: { viewer: string | null; reports: "clip" | "comment" | "none" }): void;
  ```
- The runner bundles every `test/moderation/*.test.ts` found when it runs, so a later task adds a file and nothing else.

- [ ] **Step 1: Create the runner and the support file.** Copy `scripts/test-follows.mjs` (fake Neon, esbuild, `node --test`) with entry points read from `test/moderation/` at run time; add `"test:moderation": "node scripts/test-moderation.mjs"`.
- [ ] **Step 2: Write the failing tests** in `blocks.test.ts`:
  - `PUT /v1/users/@alice/block`: 200 `{ blocked: true }` with `cache-control: no-store`; exactly one statement besides the rate-limit one; its values hold VIEWER and `@alice`; its text holds `INSERT INTO user_blocks`, `ON CONFLICT` and `DELETE FROM user_follows`. `Alice` without the `@` reaches the statement as `@alice`. A second PUT answers the same.
  - Refusals: no account (`target_id` null) 404; `target_id` equal VIEWER 422; `@me` (reserved) and `%E0` (undecodable) 400; no token 401 on all three routes; the rate-limit statement over its count 429, its values holding `"block"` and 60 (the list route runs no rate-limit statement); no `DATABASE_URL` 503.
  - `DELETE`: 200 `{ blocked: false }`, 404 for an unknown handle, 200 for a handle never blocked.
  - Database errors: any error ⇒ 500 whose body does not contain the error's message; `23503` on `user_blocks_blocker_user_id_fkey` ⇒ 401 `account not found`, on `user_blocks_blocked_user_id_fkey` ⇒ 404.
  - `GET /v1/users/me/blocks`: `{ items: [{ handle, avatarURL }] }` in the statement's order; one statement; its values hold VIEWER and 200; its text orders by `created_at DESC`; the path is not taken by the profile catch-all.
- [ ] **Step 3: Run** `npm run test:moderation`. Expected: FAIL.
- [ ] **Step 4: Implement** the three functions, the two handlers and the matches in `index.ts`: `PUT|DELETE /^\/v1\/users\/([^/]+)\/block$/` with scope `block` next to the follow match, and `GET /v1/users/me/blocks` beside `friend-locations` and before the catch-all. The handle goes through `parseHandle` and `decodeURIComponent` as in the follow route.
- [ ] **Step 5: Run** `npm run test:moderation`, then `npm test`. Expected: pass.
- [ ] **Step 6: Commit** (the files above): "Add the block routes and the moderation test runner".

## Task 3: Reporting

**Files:**
- Create: `backend/src/requestBody.ts`, `backend/src/db/reports.ts`, `backend/src/routes/reports.ts`, `backend/test/moderation/reports.test.ts`
- Modify: `backend/src/routes/comments.ts` (import the moved helper), `backend/src/index.ts` (`POST /v1/reports`, scope `report`)

**Interfaces:**
- Consumes: `parseHandle`, `parseVideoId` (`validation.ts`), `enforceDatabaseRateLimit`, the Task 2 support file.
- Produces:
  ```ts
  // requestBody.ts: moved out of comments.ts, behaviour unchanged
  export class RequestTooLarge extends Error {}
  export async function readBoundedText(request: Request, maxBytes: number): Promise<string>;
  // db/reports.ts
  export type ReportKind = "clip" | "comment" | "user";
  export const REPORT_REASONS = ["spam", "harassment", "sexual", "violence", "hate", "private_info", "other"] as const;
  export type ReportInput = { reporterId: string; kind: ReportKind; target: string; reason: (typeof REPORT_REASONS)[number]; note: string | null; alsoBlock: boolean };
  export type ReportResult = { status: "created" | "existing"; blocked: boolean } | { status: "not_found" } | { status: "own_target" };
  export async function createReport(databaseUrl: string, input: ReportInput): Promise<ReportResult>; // ONE statement
  // routes/reports.ts
  export const REPORT_NOTE_MAX_CHARS = 300;
  export const REPORT_REQUEST_MAX_BYTES = 4 * 1024;
  export function normalizeReportNote(raw: unknown): { note: string | null } | { error: 400 | 422 };
  export async function handleReportCreate(request: Request, env: Env, reporterId: string): Promise<Response>;
  ```
- The statement: one data-modifying-CTE statement (`test/fakes/neon.ts` has only the tagged-template call, and `follows.ts` and `likes.ts` already write this way). A `target` CTE resolves the target by kind, applies the **block** clauses of the hidden rule but **not** the viewer's own reports (so a repeat still finds it), and yields `subject_id`: the clip's owner, the comment's author (the comment also needs its clip's owner not blocked), or the person. A `report` CTE inserts from `target` when `subject_id` is null or differs from the viewer, `ON CONFLICT` on the partial unique index of its kind `DO NOTHING RETURNING`; a `blocked` CTE inserts into `user_blocks` when `alsoBlock` is true and `subject_id` is non-null and differs from the viewer; an `unfollowed` CTE deletes the follows between the two both ways under the same conditions. The outer SELECT answers one row: found, own, inserted, blocked. The block and follow CTEs repeat the ones in `setBlock` on purpose: the driver composes no fragments, both statements are pinned by tests, and Task 9 runs both.

- [ ] **Step 1: Move `RequestTooLarge` and `readBoundedText`** from `comments.ts` to `requestBody.ts` and import them there. Run `npm run test:comments`. Expected: still green.
- [ ] **Step 2: Write the failing tests** in `reports.test.ts` (fake Neon, the statement scripted per case):
  - **Statuses:** a created report answers 201 `{ reported: true, blocked: false }` for each of the three kinds; a repeat (nothing inserted) 200 with the same body; `alsoBlock: true` with an owner account `blocked: true`; a clip with no owner account `blocked: false`; own target 422; target missing, or hidden by a block, 404 (`video not found`, `comment not found`, `profile not found` by kind). Every one of these records exactly two statements: the rate-limit one and one more.
  - **Input:** bad JSON, a non-object body, an unknown kind, an unknown reason, `alsoBlock: "yes"`, a malformed uuid, a malformed or reserved handle (`@me`) all 400 with no statement beyond the rate-limit one; a body over 4 KiB 413 (by `content-length` and by streamed bytes); `@Alice` as a user target reaches the statement as `@alice`.
  - **Note (RF 1):** `normalizeReportNote` gives `{ note: null }` for absent, `null` and `"   "`; the trimmed text for 1 to 300 characters, including `"😀".repeat(300)` (600 UTF-16 units); `{ error: 422 }` for 301 characters including `"😀".repeat(301)`; strips C0 control characters before counting like `normalizeCommentBody`; `{ error: 400 }` for a number, an object and a string with an unpaired surrogate. A 422 stores nothing.
  - **Statement:** its values hold the reporter, the target, the reason, the note and the flag; its text holds `ON CONFLICT`; a second request with a different reason and note changes no value of the first (the conflict is the statement's, not the route's).
  - **Edges:** no token 401; the rate-limit statement over its count 429 with its values holding `"report"` and 3600; no `DATABASE_URL` 503; `23503` on `reports_reporter_user_id_fkey` or `user_blocks_blocker_user_id_fkey` 401, on any `reports_target_*_fkey` or `user_blocks_blocked_user_id_fkey` 404; any other database error 500 with a body free of the error's message and of the note.
- [ ] **Step 3: Run** `npm run test:moderation`. Expected: FAIL.
- [ ] **Step 4: Implement** `createReport`, `normalizeReportNote`, `handleReportCreate` (order: body ⇒ JSON ⇒ fields ⇒ note ⇒ statement; read the body with `readBoundedText`) and the match in `index.ts` after authentication and the rate limit. Count characters with `[...text].length`.
- [ ] **Step 5: Run** `npm run test:moderation`, `npm run test:comments`, then `npm test`. Expected: pass.
- [ ] **Step 6: Commit** (the files above): "Add POST /v1/reports with report and block in one statement".

## Task 4: The feed, the map and profiles hide what a viewer cannot see

**Files:**
- Modify: `backend/src/db/feed.ts`, `backend/src/db/users.ts`, `backend/src/routes/publicProfile.ts`, `backend/src/index.ts` (`handleFeed`, and the two comments at lines 135 and 143)
- Create: `backend/test/moderation/feedAndProfile.test.ts`
- Modify as the run demands: the existing feed and profile tests that pin a parameter position or a statement's text

**Interfaces:**
- Produces:
  ```ts
  export async function listFeedVideos(databaseUrl: string, limit: number, cursor: string | null, country?: string | null, viewerId?: string | null): Promise<FeedItemJson[]>;
  export async function listUserFeedVideos(databaseUrl: string, userId: string, limit: number, viewerId?: string | null): Promise<FeedItemJson[]>;
  // getPublicAccountByHandle keeps its signature; it returns null when a block joins the viewer and the account (the route's 404 follows).
  ```

- [ ] **Step 1: Write the failing tests** in `feedAndProfile.test.ts`:
  - **Feed and map:** `GET /v1/feed` and `GET /v1/map/clips`, with and without a cursor, as a guest and as VIEWER: the feed statement passes `assertHiddenRule` (`reports: "clip"`; viewer null for the guest); statement count is 1 for a guest and 3 for VIEWER (feed, likes, relations); a bad session is still 401 `invalid session`.
  - **Profile:** `GET /v1/users/@alice` as VIEWER with the account statement returning no row (a blocked pair): 404 `profile not found` and the clips statement never runs; with a row, the clips statement passes `assertHiddenRule` (`reports: "clip"`); the account statement passes it with `reports: "none"`; as a guest the viewer is null in both.
- [ ] **Step 2: Run** `npm run test:moderation`. Expected: FAIL.
- [ ] **Step 3: Implement** the parameters and clauses in both variants of `listFeedVideos`, in `listUserFeedVideos` and in `getPublicAccountByHandle`; `handleFeed` passes `auth?.userId ?? null` and its two comments are rewritten to say that the feed differs only by what the viewer blocked or reported; `handlePublicProfileGet` passes `viewerID` on.
- [ ] **Step 4: Run** `npm run test:moderation`, `npm run test:feed` and `npm test`. Expected: pass. A test of an existing suite that fails now pins a parameter position or the old statement text: update that expectation and nothing else.
- [ ] **Step 5: Commit**: "Hide blocked and reported clips from the feed, the map and profiles".

## Task 5: Follow lists, friend pins and follow writes

**Files:**
- Modify: `backend/src/routes/followLists.ts`, `backend/src/routes/friendLocations.ts`, `backend/src/routes/follows.ts`
- Create: `backend/test/moderation/people.test.ts`
- Modify as the run demands: `test/follows.test.ts`, `test/followLists.test.ts`, `test/friendLocations.test.ts`

- [ ] **Step 1: Write the failing tests** in `people.test.ts`:
  - **Follow lists** (`/followers` and `/following`, with and without a cursor): the owner lookup passes `assertHiddenRule` (`reports: "none"`, viewer VIEWER) and returning no row answers 404 `profile not found` with the page statement never run; the page statement passes it too; statement count stays 2.
  - **Friend pins:** the pins statement passes `assertHiddenRule` (`reports: "none"`); count stays 2; a viewer who does not share still gets `items: []` from the first statement as before.
  - **Follow writes:** PUT and DELETE `/v1/users/@alice/follow`: the statement passes `assertHiddenRule` (`reports: "none"`); a scripted `target_id: null` answers the existing 404 `profile not found`; count stays 1.
- [ ] **Step 2: Run** `npm run test:moderation`. Expected: FAIL.
- [ ] **Step 3: Implement** the clauses: the owner lookup and both `readPage` variants exclude an account that has a block with the viewer in either direction, in the WHERE before LIMIT; the pins join adds a block `NOT EXISTS` against each pin (a follow row that survived a race reveals nothing); the follow `target` CTE excludes a blocked pair.
- [ ] **Step 4: Run** `npm run test:moderation` and `npm test`. Expected: pass; the three existing suites change only where a parameter position moved.
- [ ] **Step 5: Commit**: "Keep blocked people out of follow lists, friend pins and follows".

## Task 6: Comments and likes

**Files:**
- Modify: `backend/src/routes/comments.ts`, `backend/src/routes/likes.ts`
- Create: `backend/test/moderation/clipActions.test.ts`
- Modify as the run demands: `test/commentsRoutes.test.ts`, `test/likes.test.ts`

- [ ] **Step 1: Write the failing tests** in `clipActions.test.ts`:
  - **Comments list:** with a token and as a guest: the existence statement passes `assertHiddenRule` (`reports: "clip"`) and returning no row is the existing 404 `video not found`; the rows statement passes it with `reports: "comment"`; count stays 2.
  - **`postedByViewer` (§1):** a row written by VIEWER ⇒ `true`; a row written by BOB on VIEWER's own clip (`canDelete` true) ⇒ `false`; a guest gets `false` on every row.
  - **Create:** the insert statement passes `assertHiddenRule` (`reports: "clip"`, viewer VIEWER, the author); no row back is 404 `video not found`; the 201 answer carries `postedByViewer: true`; count stays 1 plus the rate limit.
  - **Likes:** PUT and DELETE: the statement passes `assertHiddenRule` (`reports: "clip"`); a scripted `video_exists: 0` is 404 `video not found`.
- [ ] **Step 2: Run** `npm run test:moderation`. Expected: FAIL.
- [ ] **Step 3: Implement** the clauses and `postedByViewer` in `commentJSON` (the author is the viewer). `handleCommentDelete` does not change.
- [ ] **Step 4: Run** `npm run test:moderation` and `npm test`. Expected: pass.
- [ ] **Step 5: Commit**: "Refuse comments and likes on clips a viewer cannot see".

## Task 7: The deny list at Apple sign-in

**Files:**
- Create: `backend/src/db/bannedAppleSubs.ts`, `backend/test/moderation/banSignIn.test.ts`
- Modify: `backend/src/routes/authApple.ts`, `backend/scripts/test-moderation.mjs` (swap `src/auth/appleIdentityToken` for `test/fakes/appleIdentityToken.ts`, as `scripts/test-auth-refresh.mjs` does)

**Interfaces:**
- Produces: `export async function isAppleSubBanned(databaseUrl: string, appleSub: string): Promise<boolean>;` (one `SELECT … FROM banned_apple_subs WHERE apple_sub = ?` statement). The fake verifier turns identity token `T` into the Apple id `apple:T`.

- [ ] **Step 1: Write the failing tests** after the pattern of `test/authRefresh.test.ts` ("sign-in and the refresh token"): a denied id (the statement returns a row) ⇒ 403 `{ error: "account not allowed" }`, no `app_users` or `refresh_tokens` statement runs and no token comes back; an allowed id signs in exactly as before; the check's values hold `apple:<token>`; an identity token the verifier refuses is still 401 and the check does not run; a database error in the check ⇒ 500 and not 401; `/v1/auth/dev` and `/v1/auth/refresh` run no `banned_apple_subs` statement.
- [ ] **Step 2: Run** `npm run test:moderation`. Expected: FAIL.
- [ ] **Step 3: Implement** `isAppleSubBanned` and split `handleAppleAuth`'s `try` so the verification keeps its 401, the check has its own 500 and 403, and the upsert keeps today's mapping.
- [ ] **Step 4: Run** `npm run test:moderation`, `npm run test:auth-refresh`, then `npm test`. Expected: pass.
- [ ] **Step 5: Commit**: "Refuse a denied Apple ID at sign-in".

## Task 8: The owner's `reports` script

**Files:**
- Create: `backend/scripts/reports.mjs`, `backend/scripts/lib/reports.mjs`, `backend/test/scripts/reports.test.mjs`
- Modify: `backend/environments.json` (`confirm.remove`, `confirm.ban`), `backend/test/scripts/targets.test.mjs` (the two expected tables), `backend/package.json` (`"reports": "node scripts/reports.mjs"`)

**Interfaces:**
- Consumes: `keysToDeleteForRow(streamUrl)`, `mediaKeyFromStreamUrl(url)`, `deleteR2Object` (`scripts/lib/r2.mjs`); the skeleton of `scripts/purge-videos.mjs` (`parseCli`, the banner, the database URL from `backend/.dev.vars.<env>` only, `confirm`).
- Produces (`lib/reports.mjs`, each taking fakes for `sql`, `confirm(phrase)`, `deleteObject(bucket, key)` and `log`, like `purgeVideos`):
  ```js
  export async function listReports({ sql, all, log });                                        // read only
  export async function removeReported({ sql, config, number, confirm, deleteObject, log });   // phrase config.confirm.remove
  export async function dismissReports({ sql, number, log });
  export async function banAccount({ sql, config, handle, confirm, deleteObject, log });       // phrase config.confirm.ban
  export async function listBans({ sql, log });
  export async function unbanAccount({ sql, handle, log });
  ```
  CLI: `npm run reports -- --env <env> list [--all] | remove <n> | dismiss <n> | ban @handle | bans | unban @handle`.

- [ ] **Step 1: Write the failing tests** in `reports.test.mjs` (fake `sql` answering by statement text, a journal of events like `purge.test.mjs`):
  - **`list`:** open reports grouped by target, oldest first, each showing the number, kind, reason counts, notes, the target (clip: handle, caption, id; comment: text, author; person: handle and counts) and the reporters' handles; dismissed ones only with `all`.
  - **`remove`:** asks the phrase `config.confirm.remove` before any DELETE and any `deleteObject`; a clip report deletes each key of `keysToDeleteForRow` one call at a time, then the row; a failed object delete throws and the row statement never runs; a comment report deletes the comment row only; a person report is refused with "use ban" and nothing is asked or written; an unknown number says so.
  - **`dismiss`:** one UPDATE setting `dismissed_at` on every open report of the same target as report `<n>`; asks nothing.
  - **`ban`:** an unknown handle writes nothing and asks nothing; otherwise it shows the account (handle, clips, comments, reports against), asks `config.confirm.ban`, then in this order: the `banned_apple_subs` insert (`ON CONFLICT DO NOTHING`), every object of every clip and of the avatar, one statement deleting clips and account (the text of `deleteUserAndClips`); a failed object delete keeps the account and the clips, keeps the deny row, and says a re-run finishes it; the re-run (account still there) does not duplicate the deny row and finishes; a handle already gone with a deny row says "already banned" and writes nothing (RF 5).
  - **`bans` and `unban`:** `bans` prints the handle stored at ban time and the date; `unban` deletes that one row and says so, or says there is none.
  - **Phrases:** `confirm` is called with the environment's own phrase, so `config.confirm.remove` is `remove production` for production and `remove staging` for staging, and likewise `ban`.
- [ ] **Step 2: Run** `npm run test:scripts`. Expected: FAIL.
- [ ] **Step 3: Implement** the six functions and `scripts/reports.mjs` (parse with `parseCli` and the options `all`; reuse the purge script's banner and database-URL reading); add the two phrases to both environments in `environments.json`; update the two expected tables in `targets.test.mjs`; add the npm script.
- [ ] **Step 4: Run** `npm run test:scripts` (this includes `noHardcodedTargets`, `parity` and `targets`) and `npm test`. Expected: pass.
- [ ] **Step 5: Commit**: "Add the reports script: list, remove, dismiss, ban and unban".

## Task 9: The real-Postgres proof (scratch, never committed)

**Files:** a folder under the session scratchpad only.

- [ ] **Step 1: Ask the owner for a yes** to install PGlite into that scratch folder (Verification, "Real Postgres, once"). Without it, stop and report; nothing in the repo changes either way.
- [ ] **Step 2: Install** `npm install --offline --ignore-scripts @electric-sql/pglite@0.5.8` in the scratch folder (the version of the account-deletion proof); if the offline cache no longer holds it, tell the owner and ask before a network install.
- [ ] **Step 3: Build the harness.** Bundle `backend/src/index.ts` with esbuild, swapping `@neondatabase/serverless` for a shim whose tagged template turns `strings` into `$1…$n` text and runs it on a `new PGlite({ extensions: { pgcrypto } })`; apply `backend/sql/*.sql` in name order skipping `004`, then 024 a second time; create users by SQL, mint HS256 tokens with `jose`, and drive `worker.fetch`, so the proof exercises the real handlers and statements.
- [ ] **Step 4: Assert**, through the routes and by reading the tables: the feed, a profile, both follow lists, the comments list and the friend pins hide a blocked pair in both directions and show everything to a guest and to a third viewer; a report hides only for its reporter and still hides after `dismissed_at` is set; `PUT …/block` removes the follows both ways, the friend pins then return nothing, and they still return nothing with the follow rows put back by hand; a report with `alsoBlock` from a reporter that does not exist leaves no `reports` and no `user_blocks` row; uniqueness per reporter and target (a repeat inserts nothing, another reporter inserts); the cascades (deleting a clip, a comment, the target's account and the reporter's account each take the matching reports); the CHECKs reject two targets, none, a reason outside the list, a 301-character note and a self-block; the ban script's final statement deletes the person and the clips and leaves the deny row; follow, like and comment between a blocked pair are 404 and write nothing.
- [ ] **Step 5: Decide from the proof.** Every assertion passes ⇒ keep the statements. A failure ⇒ fix the statement in its own task's file, add the failing case to that task's test, re-run both, and say so to the owner. Write the PGlite and Postgres versions and the assertion count down for ADR-013 in Task 16. No commit.

**The app tasks (10 to 15).** Paths are relative to `Marauders-ios/`: `Marauders/` is the app target, `MaraudersTests/` the unit target, `MaraudersUITests/` the UI target. Every task adds its new strings to `Marauders/Resources/Localizable.xcstrings` (the English text is the key; `%@` is a handle, which already carries its `@`) with Thai text, and runs each unit suite it touches alone. UI tests of one task run in one invocation with one `-only-testing:MaraudersUITests/MaraudersUITests/<testName>` each; the audits live in `MaraudersAccessibilityUITests`. A menu item is found by its identifier (`moderation.report`, `moderation.block`), by its English label if XCUITest does not expose the identifier; the banner can exist in two hosts at once (the feed under the comments sheet), so tests read `app.staticTexts.matching(identifier: "moderation.banner").firstMatch`. The **owner** of a clip is `authorFollowedByViewer != nil ? authorName : nil` everywhere below: a clip without an owner account offers Report and no Block.

## Task 10: The app's Domain and Data for report and block

**Files:**
- Create: `Marauders/Domain/Entities/Moderation.swift`, `Marauders/Domain/Repositories/{ReportRepository,UserBlockRepository}.swift`, `Marauders/Domain/UseCases/{ReportContentUseCase,SetUserBlockUseCase,LoadBlockedAccountsUseCase}.swift`, `Marauders/Data/API/ModerationAPIClient.swift`, `Marauders/Data/Repositories/{DefaultReportRepository,DefaultUserBlockRepository,UITestReportRepository,UITestUserBlockRepository}.swift`
- Modify: `Marauders/Domain/Entities/Comment.swift`, `Marauders/Data/API/CommentsAPIClient.swift` (`CommentPayload`), `Marauders/Data/Repositories/UITestCommentRepository.swift` (the viewer's seeded comment gets `postedByViewer: true`)
- Test: create `MaraudersTests/{ModerationRulesTests,ModerationAPIClientTests,ModerationUseCaseTests}.swift`; modify `MaraudersTests/{CommentsAPIClientTests,LocalizedErrorTextTests}.swift` and `MaraudersTests/Support/TestDoubles.swift` (`StubReportRepository`, `StubUserBlockRepository`: scripted results, recorded calls, an optional gate that holds a call in flight)

**Interfaces:**
- Produces, all `nonisolated` and declared as `UserFollowError` and `FollowListEntry` are:
  ```swift
  enum ReportReason: String, CaseIterable, Identifiable, Sendable { case spam, harassment, sexual, violence, hate, privateInfo = "private_info", other } // raw values: the Worker's codes
  enum ReportTarget: Hashable, Sendable { case clip(UUID), comment(UUID), user(handle: String) }
  struct ReportSubmission: Equatable, Sendable { let target: ReportTarget; let reason: ReportReason; let note: String?; let alsoBlock: Bool }
  struct ReportReceipt: Equatable, Sendable { let blocked: Bool }
  struct BlockedAccount: Equatable, Identifiable, Sendable { let handle: String; let avatarURL: URL? } // id: UserHandle.normalized(handle)
  enum ModerationRules { static let noteLimit = 300; static func noteLength(_ note: String) -> Int; static func normalizedNote(_ raw: String) -> String? }
  enum ModerationError: LocalizedError, Equatable { case signInRequired, notFound, refused, rateLimited, invalidResponse; case serverError(Int) }
  protocol ReportRepository: Sendable { func report(_ submission: ReportSubmission) async throws -> ReportReceipt }
  protocol UserBlockRepository: Sendable { func setBlocked(_ blocked: Bool, handle: String) async throws; func blockedAccounts() async throws -> [BlockedAccount] }
  struct ReportContentUseCase: Sendable { init(repository: ReportRepository); func execute(_ submission: ReportSubmission) async throws -> ReportReceipt }
  struct SetUserBlockUseCase: Sendable { init(repository: UserBlockRepository); func execute(handle: String, blocked: Bool) async throws }
  struct LoadBlockedAccountsUseCase: Sendable { init(repository: UserBlockRepository); func execute() async throws -> [BlockedAccount] }
  struct ModerationAPIClient: Sendable { init(client: HTTPClient, authorization: APIAuthorization? = nil) } // report, setBlocked, blockedAccounts
  final class UITestReportRepository: ReportRepository, @unchecked Sendable { init(failsOnce: Bool) }
  final class UITestUserBlockRepository: UserBlockRepository, @unchecked Sendable { init(blocked: [BlockedAccount] = []) }
  // Comment gains `postedByViewer: Bool`, the last initializer parameter, default false.
  ```
- `noteLength` is `unicodeScalars.count`; `normalizedNote` trims whitespace and newlines and gives nil for a blank. Error texts: `signInRequired`, `rateLimited`, `invalidResponse`, `serverError` read as `UserFollowError`'s (the same catalog keys); `notFound` "That's no longer available."; `refused` (422) "This can't be reported or blocked." (both new, with Thai).

- [ ] **Step 1: Write the failing tests:**
  - `ModerationRulesTests` **(RF 1)**: `noteLength` is 300 for `"😀"` repeated 300 times and for `"ที่"` repeated 100 times, and 2 for `"e\u{301}"`; `normalizedNote("  hi \n")` is `"hi"`; `""` and `"  \n"` give nil.
  - `ModerationAPIClientTests` (on `StubURLProtocol`, after `FollowsAPIClientTests`): `report` is `POST /v1/reports` with the bearer header and a JSON body `{kind, target, reason, note, alsoBlock}`: `kind` `clip`, `comment` or `user`; `target` the id written as `CommentsAPIClient` writes a clip id, or the handle as given; `reason` the raw code (`private_info`); no `note` key when nil. 201 and 200 with `{"reported":true,"blocked":true}` both give `ReportReceipt(blocked: true)`. `setBlocked(true, …)` is `PUT` and `false` is `DELETE` on `/v1/users/<handle>/block`, the handle written as `FollowsAPIClient` writes it. `blockedAccounts` is `GET /v1/users/me/blocks` and keeps the order and a null `avatarURL`. For all three calls: 401 `.signInRequired`, 404 `.notFound`, 422 `.refused`, 429 `.rateLimited`, 503 `.serverError(503)`, an undecodable 200 `.invalidResponse`; with no authorization nothing is sent and `.signInRequired` is thrown.
  - `ModerationUseCaseTests`: the report use case hands the repository the trimmed note (blank becomes nil) and everything else unchanged, and returns the receipt; each use case passes a thrown error through unchanged.
  - `CommentsAPIClientTests`: `postedByViewer` `true`, `false` and absent read as true, false, false. `LocalizedErrorTextTests`: a row per `ModerationError` case, the four shared ones with the expected text copied from the `UserFollowError` rows.
- [ ] **Step 2: Run** the five suites. Expected: FAIL (the types are missing).
- [ ] **Step 3: Implement** the files. The client builds URLs, its status switch and its `AppLog.info("api.moderation", …)` like `FollowsAPIClient`; the repositories forward to it; `CommentPayload.postedByViewer` is optional and read as `?? false`. `UITestReportRepository` records submissions and, when `failsOnce`, throws `.serverError(503)` on its first call only; `UITestUserBlockRepository` keeps `blocked` newest first.
- [ ] **Step 4: Run** the five suites and `CommentsViewModelTests`. Expected: pass.
- [ ] **Step 5: Commit**: "Add the app's report and block Domain and Data".

## Task 11: The report and block view models, and the container

**Files:**
- Create: `Marauders/Presentation/Moderation/{ReportViewModel,ModerationViewModel,BlockedHandles,ModerationEnvironment}.swift`
- Modify: `Marauders/Composition/AppDependencyContainer.swift`, `Marauders/Presentation/Splash/AppRootView.swift`, `Marauders/Presentation/Main/ContentView.swift`
- Test: create `MaraudersTests/{ReportViewModelTests,ModerationViewModelTests}.swift`; modify `MaraudersTests/AppDependencyContainerWiringTests.swift`

**Interfaces:**
- Consumes: Task 10.
- Produces (Presentation; the classes are `@MainActor @Observable`):
  ```swift
  enum ModerationEffect: Equatable { case clip(UUID), comment(UUID), account(String) } // account: a handle
  struct ModerationOutcome: Equatable { let effects: [ModerationEffect]; let banner: String }
  struct ReportRoute: Identifiable, Equatable { let target: ReportTarget; let ownerHandle: String? } // id: the target's id or normalized handle; nil owner = nobody to block
  struct BlockRoute: Identifiable, Equatable { let handle: String }                                  // id: the normalized handle
  final class BlockedHandles { func hide(_ handle: String); func unhide(_ handle: String); func isHidden(_ handle: String) -> Bool; func reset() } // by UserHandle.normalized
  final class ReportViewModel {
      enum Phase: Equatable { case editing, sending, failed(String), finished(ModerationOutcome) }
      let route: ReportRoute; var reason: ReportReason?; var note: String; var alsoBlock: Bool; private(set) var phase: Phase
      init(route: ReportRoute, report: ReportContentUseCase, apply: @escaping (ModerationOutcome) -> Void) // `makeReportViewModel` passes `ModerationViewModel.apply`
      var offersBlock: Bool { get }; var noteCount: Int { get }; var isOverLimit: Bool { get }; var canSend: Bool { get }
      func send() async
  }
  final class ModerationViewModel {
      private(set) var banner: String?
      var onClipHidden: (UUID) -> Void; var onAccountBlocked: (String) -> Void // @ObservationIgnored; the container sets them in Task 12
      init(report: ReportContentUseCase, setBlock: SetUserBlockUseCase, loadBlocked: LoadBlockedAccountsUseCase, blocked: BlockedHandles, bannerDuration: Duration = .seconds(4))
      func makeReportViewModel(for route: ReportRoute) -> ReportViewModel
      func block(handle: String) async -> ModerationOutcome? // nil: the request failed
      func apply(_ outcome: ModerationOutcome)
      func reset() // a sign-in or sign-out: the banner and the blocked handles go
  }
  extension EnvironmentValues { @Entry var moderationViewModel: ModerationViewModel? = nil }
  ```
- `apply` hides each `.account` handle in `BlockedHandles`, calls `onAccountBlocked` for it and `onClipHidden` for each `.clip`, then shows the banner for `bannerDuration` (a newer banner replaces it and restarts the time) and announces it with `AccessibilityNotification.Announcement`. `ReportViewModel` starts with no reason and `alsoBlock` true only for a `.user` target; `canSend` needs a reason, `noteCount` (`ModerationRules.noteLength` of the trimmed note) within the limit and no request in flight; `send()` reports with `alsoBlock && offersBlock`, builds the outcome below, hands it to `apply` and ends in `.finished`. Any report error other than 404 is `.failed("Couldn't send your report. Please try again.")` (an existing key) and applies nothing.

  | Result | Effects | Banner |
  |---|---|---|
  | report of a clip or comment | that item | "Thanks. We hid this for you and will review it." |
  | report of a person, no block | none | "Thanks. We'll review it." |
  | any report that blocked | the item (clip or comment) and `.account(owner)` | "Thanks. We blocked %@ and will review it." |
  | report answered 404 | the item, or `.account` for a person | "That's no longer available." |
  | block done | `.account(handle)` | "Blocked %@. You can undo this in Settings." |
  | block answered 404 | `.account(handle)` | "That's no longer available." |
  | block failed otherwise | none; `block` answers nil | "Couldn't block %@. Please try again." |

- [ ] **Step 1: Write the failing tests:**
  - `ReportViewModelTests`: a new sheet cannot send until a reason is chosen; the switch starts on for a person and off for a clip or comment; with `ownerHandle` nil `offersBlock` is false and the submission carries `alsoBlock: false` even if the switch was on; `send()` gives the repository the target, reason, trimmed note and flag, once; **(RF 1)** `isOverLimit` is false for `"😀"` × 300 and `"ที่"` × 100, true for 301 emoji and `"ที่"` × 101, and an over-limit note cannot send; **(RF 2)** a second `send()` while the first is held in flight sends nothing, and a 503 leaves `.failed` with that text, applies nothing, and a following `send()` succeeds (two repository calls in all); **(RF 4)** a 404 finishes without an error with the table's outcome for a clip, a comment and a person; one test each for the clip, the person without block and the report that blocked.
  - `ModerationViewModelTests`: `block(handle: "@Alice")` returns its outcome, hides the handle, calls `onAccountBlocked` once and shows its banner; a 503 returns nil, hides and calls nothing and shows the failure banner; a 404 follows the table; a banner clears after `bannerDuration` (50 ms in the test) and a second banner restarts the time instead of being cleared by the first; `reset()` clears banner and handles; a clip report's outcome calls `onClipHidden` with the id.
  - `AppDependencyContainerWiringTests`: the container exposes `moderationViewModel`, and with stub repositories a `block` through it reaches the stub.
- [ ] **Step 2: Run** the three suites. Expected: FAIL.
- [ ] **Step 3: Implement** the four files. The container takes `reportRepository` and `userBlockRepository` (nil by default) in the three-way shape of `commentRepository`: `ModerationAPIClient` on the shared `transport` and `apiAuthorization`, or under `isUITesting, !usesRejectedUITestSession` the UI stubs (`UITestReportRepository(failsOnce:)` from the launch argument `UITEST_REPORT_FAILS_ONCE`); it builds one `BlockedHandles` and the `moderationViewModel`. `AppRootView` installs it with `.environment(\.moderationViewModel, …)`; `ContentView` reads that value and calls `reset()` in its `onChange(of: authViewModel.isSignedIn)`.
- [ ] **Step 4: Run** the three suites and `AuthViewModelTests`. Expected: pass.
- [ ] **Step 5: Commit**: "Add the report and block view models and wire them".

## Task 12: Hidden content leaves the screens already showing it

**Files:**
- Modify: `Marauders/Presentation/Feed/VideoFeedViewModel.swift`, `Marauders/Presentation/Comments/CommentsViewModel.swift`, `Marauders/Presentation/Profile/{PublicProfileViewModel,FollowListViewModel,FollowListView}.swift`, `Marauders/Presentation/Map/FriendLocationsViewModel.swift`, `Marauders/Composition/AppDependencyContainer.swift`
- Test: modify `MaraudersTests/{VideoFeedViewModelTests,CommentsViewModelTests,PublicProfileViewModelTests,FollowListViewModelTests,FriendLocationsViewModelTests,AppDependencyContainerWiringTests}.swift`

**Interfaces:**
- Produces:
  ```swift
  // VideoFeedViewModel
  func removeClips(byAuthor handle: String) async
  // CommentsViewModel and PublicProfileViewModel
  func apply(_ effects: [ModerationEffect])
  // FollowListViewModel: init gains `blocked: BlockedHandles? = nil`; and
  var visibleEntries: [FollowListEntry] { get } // entries minus blocked handles; FollowListView shows it wherever it showed `entries`, its empty state included
  // FriendLocationsViewModel
  func removeFriend(handle: String)
  ```
- `removeClips(byAuthor:)` does what `removeClip(id:)` does for every clip whose `authorName` equals `handle` under `UserHandle.normalized`, in `videos`, `mapFilteredClips` and a pending focus request, and invalidates the files of those clips **and of every saved clip of that author** (`startupCache.cachedVideos()` filtered the same way: it can hold a clip no longer in `videos`). `CommentsViewModel.apply` handles `.comment(id)` (drops the row) and `.account(h)` (drops every row of that author), ignores `.clip`, never calls `onCountChange` (counts are not filtered), keeps a dropped id out of later pages as `deletedIDs` does, and refills when the list empties while more pages exist. `PublicProfileViewModel.apply` drops `.clip(id)` from `clips` and leaves `videoCount`. The container sets `onClipHidden` to `feedViewModel.removeClip(id:)` and `onAccountBlocked` to `feedViewModel.removeClips(byAuthor:)` plus `friendLocationsViewModel.removeFriend(handle:)`, each in `Task { @MainActor in … }` with weak captures as `profileViewModel.onClipDeleted` is, and passes the shared `BlockedHandles` into `makeFollowListViewModel`.

- [ ] **Step 1: Write the failing tests:**
  - `VideoFeedViewModelTests`: `removeClips(byAuthor:)` takes every clip of that person out of the feed, the map clips and a pending focus request and leaves the others in order; `@Alice` removes `@alice`'s clips; **(RF 3)** removing the first, a middle and the last of three clips leaves the other two in order; with the file's `RecordingCache` the invalidated files are exactly that author's listed clips and a saved clip that is not in `videos`, and none of the others.
  - `CommentsViewModelTests`: `apply([.comment(id)])` drops the row and never calls `onCountChange`; `apply([.account("@friend")])` drops every row of that author; a dropped comment does not come back with the next page; emptying the list while `hasMore` loads the next page; `.clip` changes nothing.
  - `PublicProfileViewModelTests`: `apply([.clip(id)])` drops it from `clips`, `videoCount` stays. `FollowListViewModelTests`: `visibleEntries` leaves out an entry the `BlockedHandles` hides and has it back after `unhide`; without `BlockedHandles` it equals `entries`. `FriendLocationsViewModelTests`: `removeFriend` takes that pin out and leaves the rest.
  - `AppDependencyContainerWiringTests`: with a clip in `feedViewModel.videos`, `moderationViewModel.apply` of a `.clip` outcome and of an `.account` outcome each removes it (wait until it is gone), and the `.account` one also takes a friend pin (served by a stub `locationSharingRepository` through `friendLocationsViewModel.refresh()`).
- [ ] **Step 2: Run** the six suites. Expected: FAIL.
- [ ] **Step 3: Implement** the additions above.
- [ ] **Step 4: Run** the six suites. Expected: pass; no existing test changes.
- [ ] **Step 5: Commit**: "Take reported and blocked content off the screens that show it".

## Task 13: The report sheet, the menu, the banner and the clip rail's More

**Files:**
- Create: `Marauders/Presentation/Moderation/{ModerationMenu,ReportSheet,ModerationPresentations}.swift`
- Modify: `Marauders/Presentation/Feed/{FeedClipActionRail,VideoFeedView}.swift`, `MaraudersUITests/{MaraudersUITests,MaraudersAccessibilityUITests}.swift`

**Interfaces:**
- Produces:
  ```swift
  struct ModerationMenu<Label: View>: View { init(reportTitle: LocalizedStringKey, blockHandle: String?, isSignedIn: Bool, onRequireSignIn: @escaping () -> Void, onReport: @escaping () -> Void, onBlock: @escaping () -> Void, @ViewBuilder label: @escaping () -> Label) }
  struct ReportSheet: View { init(viewModel: ReportViewModel, onCancel: @escaping () -> Void, onFinished: @escaping (ModerationOutcome) -> Void) }
  extension View { func moderationPresentations(report: Binding<ReportRoute?>, block: Binding<BlockRoute?>, onHidden: @escaping ([ModerationEffect]) -> Void = { _ in }) -> some View }
  extension Array where Element == ModerationEffect { func hides(account handle: String) -> Bool } // by UserHandle.normalized
  ```
- `ModerationMenu`: for a signed-in viewer a `Menu` with the report item (`moderation.report`) and, only when `blockHandle` is non-nil, a destructive "Block %@" (`moderation.block`); for a guest a plain `Button(action: onRequireSignIn)` with the same label.
- `ReportSheet` (title "Report"): a `NavigationStack` with Cancel (`report.cancel`) and "Send" (`report.send`, titled "Try Again" after a failure), disabled unless `canSend`; the seven reasons of §1 as Buttons (`report.reason.<code>`; the chosen one has a checkmark and the `.isSelected` trait); a vertical `TextField` with the prompt "Add details (optional)" (`report.note`) and the existing "Characters left: %lld" counter (`report.counter`, red when over); when `offersBlock`, a Toggle "Also block %@" (`report.alsoBlock`); the failure text (`report.error`, announced like the comments composer's); no interactive dismissal while sending; `onFinished` fires once on `.finished`. It keeps the view model in `@State` as `PublicProfileView` does, because the presenting closure runs again whenever the host updates.
- The modifier reads `moderationViewModel` from the environment (without it nothing is shown). It presents `ReportSheet(viewModel: moderation.makeReportViewModel(for: route), …)`, closes it on finish and passes `outcome.effects` to `onHidden`; shows the alert "Block %@?" with the owner-fixed message and buttons Block (destructive: `moderation.block(handle:)`, then `onHidden` with the outcome's effects) and Cancel; and overlays the banner at the top: `Text(banner).floatingStatusPill()`, id `moderation.banner`, no hit testing.
- Rail: new `onReportClip: (() -> Void)?`, `onBlockAuthor: (() -> Void)?` (both default nil) and `isSignedIn = true`; between "Choose audio" and the avatar a "More" control built from the row template (ellipsis `.title2` over a `.caption` "More", id `feed.more`, large-content viewer), drawn only when `onReportClip` is non-nil, a guest's tap calling the rail's `onRequireSignIn`.
- `VideoFeedView`: `@State reportRoute` and `blockRoute`; `onReportClip` is nil when `postedByViewer == true`, `onBlockAuthor` nil without an owner; both routes join the `applyPlayback` guard and playback resumes when both are nil, as `handleCommentsDismissed` does.

- [ ] **Step 1: Write the failing UI tests:**
  - `testAClipCanBeReportedFromTheRail`: `feed.more`, then "Report this clip"; `report.send` is disabled until `report.reason.spam` is chosen; after Send the sheet and `feed.more` are gone and `moderation.banner` reads "Thanks. We hid this for you and will review it."
  - `testAFailedReportKeepsTheSheetAndCanBeRetried` (`UITEST_REPORT_FAILS_ONCE`) **(RF 2)**: after Send `report.error` shows and the sheet stays; `report.send` again closes it with the banner.
  - `testReportingAClipCanAlsoBlockItsAuthor`: `report.alsoBlock` is off; switched on, the banner reads "Thanks. We blocked @traveler and will review it."
  - `testBlockingFromTheRailAsksFirst`: "Block @traveler", Cancel keeps the clip; again, Block: `feed.more` is gone and the banner reads "Blocked @traveler. You can undo this in Settings."
  - `testAGuestWhoTapsMoreIsAskedToSignIn` (`UITEST_GUEST`) **(RF 4)**: `feed.more` opens `auth.signIn` and no menu.
  - `testReportingTheClipOnScreenShowsTheNextOne` (`UITEST_STREAMING_FEED`) **(RF 3)**: `feed.avatar`'s label changes from `Open @stream0 profile` to another author's.
  - `MaraudersAccessibilityUITests`: `testReportSheetPassesTheStableAudits` with a `toReportSheet` helper beside `toComments`.
- [ ] **Step 2: Run** the new tests. Expected: FAIL (`feed.more` does not exist).
- [ ] **Step 3: Implement** the three files and the rail and feed edits, with the new strings and their Thai: "More", "Report", "Send", "Block", "Report this clip", "Report %@", "Block %@", "Block %@?", the owner-fixed alert message, "Add details (optional)", "Also block %@", the seven reasons, and the report and block banners of Task 11's table.
- [ ] **Step 4: Run** the new tests, `LocalizationCatalogTests`, `StringCatalogAuditTests` and the rail's size tests (`testTheRailStopsGrowingAtTheLargestNonAccessibilitySize`, `testLikeAndCommentsStayReachableUnderTheFailureCardAtTheLargestTextSize`). Expected: pass.
- [ ] **Step 5: Commit**: "Add the report sheet, the block alert and the clip rail's More".

## Task 14: More on comment rows, on another person's profile and in the player

**Files:**
- Modify: `Marauders/Presentation/Comments/{CommentRow,CommentsView}.swift`, `Marauders/Presentation/Profile/PublicProfileScreen.swift`, `Marauders/Presentation/Common/ClipPlayerView.swift`, `Marauders/Presentation/Map/MapView.swift`, `MaraudersUITests/MaraudersUITests.swift`

**Interfaces:**
- `CommentRow` gains `isSignedIn = true`, `onRequireSignIn`, `onReport: (() -> Void)?` and `onBlock: (() -> Void)?` (both default nil) and draws a `ModerationMenu` (ellipsis, at least 44 × 44, id `comments.more`, label "More") **beside** `commentContent`, outside its combined accessibility element, when `onReport` is non-nil. `CommentsView` passes them for every comment with `postedByViewer == false` (Block only with an `authorName`; a guest's tap is its existing `onSignIn`), owns the routes and applies the modifier with `onHidden: viewModel.apply`.
- `ClipPlayerView` gains `onHidden: (([ModerationEffect]) -> Void)? = nil` and `onRequireSignIn: (() -> Void)? = nil`, added in the three places (`ClipPlayerView`, its forwarding call, `ClipPlayerContent`'s properties and init). A "…" (id `clip.more`, 40 × 40 on the `.black.opacity(0.4)` circle, beside Close) shows when `onHidden` is non-nil and `clip.postedByViewer != true`; a non-nil `onRequireSignIn` means a guest. The player owns the routes (its sheet and alert sit above the cover) and applies the modifier with `onHidden: { onHidden?($0); onClose() }`; it pauses while either route is set and resumes when both are nil.
- Presenters: `MapView` passes `onHidden: { _ in }` (the feed's callbacks already drop the pin); `PublicProfileScreen` passes `hidden` below and, for a guest, an `onRequireSignIn` that parks the sign-in until the cover's `onDismiss` (the `profileHandleAfterDismiss` pattern of `MapView`). The feed's audio cover and the own-profile player pass neither, so they get no "…".
- `PublicProfileScreen`: a trailing toolbar `ModerationMenu` (`publicProfile.more`, "Report %@" and "Block %@" with the profile's handle) once the profile has loaded and `isViewer != true`, a guest's tap opening its own sign-in sheet; it owns the routes and applies the modifier with `hidden`: `viewModel.apply(effects)`, then `dismiss()` (`@Environment(\.dismiss)`: it closes the sheet or pops the pushed profile) when `effects.hides(account: viewModel.handle)`.

- [ ] **Step 1: Write the failing UI tests:**
  - `testACommentCanBeReported`: `comments.more` exists once (the viewer's own row has none); report the friend's comment: their row goes and the viewer's stays.
  - `testBlockingACommentsAuthorDropsTheirRows`: "Block @friend", Block: their rows go and the banner shows.
  - `testAPersonReportBlocksByDefaultAndTheProfileCloses`: avatar, `publicProfile.more`, "Report @traveler": `report.alsoBlock` is on; send: `publicProfile.root` is gone, the banner reads "Thanks. We blocked @traveler and will review it." and the feed's clip is gone.
  - `testAProfileCanBeBlockedFromItsMenu`: "Block @traveler", Block: the profile closes with the block banner.
  - `testAClipOfTheMapCanBeReportedFromThePlayer` and `testAClipOfTheMapCanBeBlockedFromThePlayer`: from a pin, `clip.more`: the player closes and `map.clipPin` is gone.
  - `testAClipOfAProfileGridCanBeReportedFromThePlayer`: `publicProfile.clip`, `clip.more`, report: the player closes and `publicProfile.clip` is gone.
  - `testAGuestWhoTapsMoreInAProfileGridPlayerIsAskedToSignIn` (`UITEST_GUEST`) **(RF 4)**: `auth.signIn` shows once the player has closed.
- [ ] **Step 2: Run** the new tests. Expected: FAIL.
- [ ] **Step 3: Implement** the edits and the new string "Report this comment" with Thai.
- [ ] **Step 4: Run** the new tests, `LocalizationCatalogTests` and the existing comment, public-profile and map-player UI tests (`testFeedCommentsCanBeReadPostedAndDeleted`, `testFeedAvatarOpensPublicProfile`, `testMapClipAuthorOpensPublicProfile`, `testEveryButtonOfTheMapsPlayerCanBeReachedAtTheLargestTextSize`). Expected: pass.
- [ ] **Step 5: Commit**: "Add More to comment rows, public profiles and the clip player".

## Task 15: Blocked accounts in Settings, and the message for a denied Apple ID

**Files:**
- Create: `Marauders/Presentation/Moderation/BlockedAccountsViewModel.swift`, `Marauders/Presentation/Settings/BlockedAccountsView.swift`, `MaraudersTests/BlockedAccountsViewModelTests.swift`
- Modify: `Marauders/Presentation/Moderation/ModerationViewModel.swift`, `Marauders/Presentation/Settings/SettingsView.swift`, `Marauders/Presentation/Auth/AuthViewModel.swift`, `MaraudersTests/AuthViewModelTests.swift`, `MaraudersUITests/{MaraudersUITests,MaraudersAccessibilityUITests}.swift`

**Interfaces:**
- Produces:
  ```swift
  @MainActor @Observable final class BlockedAccountsViewModel {
      enum LoadState: Equatable { case idle, loading, loaded, failed(String) }
      private(set) var state: LoadState; private(set) var accounts: [BlockedAccount]; private(set) var errorMessage: String?
      func loadIfNeeded() async; func reload() async; func unblock(_ account: BlockedAccount) async
  }
  // added to ModerationViewModel, which keeps the two use cases and the BlockedHandles it was given:
  func makeBlockedAccountsViewModel() -> BlockedAccountsViewModel
  struct BlockedAccountsView: View { init(viewModel: BlockedAccountsViewModel) } // keeps it in @State, like ReportSheet
  ```
- `unblock` calls `SetUserBlockUseCase` with `blocked: false`, then removes the row and calls `BlockedHandles.unhide`; a 404 also removes it; any other error keeps the row and sets "Couldn't unblock %@. Please try again."; a second tap while one is in flight does nothing. `BlockedAccountsView`: a pushed `List` titled "Blocked accounts" (`blockedAccounts.root`) of avatar, handle and an "Unblock" button (`blockedAccounts.row`, `blockedAccounts.unblock`), the empty state "You haven't blocked anyone." (`blockedAccounts.empty`), the owner-fixed footer, `.task` and `.refreshable`, a Try Again button on failure (`blockedAccounts.retry`), the error text announced like the comments composer's. `SettingsView`: in the signed-in Account section, above Delete Account, a `NavigationLink` "Blocked accounts" (`settings.blockedAccounts`) to `BlockedAccountsView(viewModel: moderation.makeBlockedAccountsViewModel())`, with `moderation` from the environment. `AuthViewModel.userFacingMessage(for:)` gets `case AuthAPIError.serverError(403)` before the generic `AuthAPIError` case: "This Apple ID can't be used with Marauders."

- [ ] **Step 1: Write the failing tests:**
  - `BlockedAccountsViewModelTests`: load shows the accounts in the order given; none gives `.loaded` with an empty list; a failure gives `.failed`, and `reload()` recovers; `unblock` removes the row and unhides the handle; 404 removes it; 503 keeps it and sets the message; a double tap sends one request. `AuthViewModelTests.completeSignInShowsTheAppsTextForEachFailure`: a row `(AuthAPIError.serverError(403), "This Apple ID can't be used with Marauders.")`.
  - UI: `testBlockedAccountsListsWhoWasBlockedAndUnblockingEmptiesIt` (block @traveler from the rail, then `openSettings`, `settings.blockedAccounts`: one `blockedAccounts.row` showing @traveler; `blockedAccounts.unblock` leaves `blockedAccounts.empty` reading "You haven't blocked anyone."); `testAGuestHasNoBlockedAccountsRow` (`UITEST_GUEST`); `testBlockedAccountsPassesTheStableAudits` with a `toBlockedAccounts` helper.
- [ ] **Step 2: Run** `BlockedAccountsViewModelTests`, `AuthViewModelTests` and the three UI tests. Expected: FAIL.
- [ ] **Step 3: Implement** the files and edits, with the strings "Blocked accounts", "Unblock", "You haven't blocked anyone.", the footer, "Couldn't unblock %@. Please try again." and "This Apple ID can't be used with Marauders." with Thai.
- [ ] **Step 4: Run** the same tests, `LocalizationCatalogTests` and `testSettingsPassesTheStableAudits`. Expected: pass.
- [ ] **Step 5: Commit**: "Add Blocked accounts to Settings and the denied-Apple-ID message".

## Task 16: Write it down, and check the whole branch

**Files:**
- Create: `docs/adr/013-report-and-block.md`
- Modify: `docs/adr/README.md` (index row), `ARCHITECTURE.md` (line 42, the `/v1/feed` row, which becomes false; rows for the new routes; the app's API table, the UI-test launch flags table (`UITEST_REPORT_FAILS_ONCE`) and a "Report and block" section after "Account deletion"), `README.md` (the scripts tree line, the tests line), `deployment/README.md` (a Thai section: the `reports` commands and the rollout order migration, Worker, TestFlight build, then the daily `list`)

- [ ] **Step 1: Write ADR-013** in the format of `docs/adr/011-account-deletion.md`: context (the Guideline 1.2 gap), decision (hide for the reporter, scripts not admin routes, the deny list, one statement per write), the alternatives of "Approaches", the Task 9 evidence (PGlite and Postgres versions, assertion count), and "Known limits" 1 to 16 in short, saying plainly that the deny list keeps one Apple user id per banned person (an exception to ADR-011's "nothing that identifies them stays") and that Guideline 1.2 is not fully met.
- [ ] **Step 2: Update** the other four files as listed; the deployment section is Thai.
- [ ] **Step 3: Check the docs:** `grep -rn "same for everyone\|Everyone sees the same" ARCHITECTURE.md backend/src` finds no claim of an identical feed; `grep -n "013" docs/adr/README.md` finds the row.
- [ ] **Step 4: Check the whole branch.** `cd backend && npm test`; the app's whole unit target (the baseline plus this branch's new tests, nothing red); `Marauders-ios/Scripts/check-layers.sh --strict` clean; the UI target in the background with `caffeinate`, whose only red is the known one; `python3 Marauders-ios/Scripts/find-plain-strings.py` reports nothing new (an allowlist line only for the text of a UI-test stub). Report each number, and every new catalog key with its Thai in one table for the owner to review.
- [ ] **Step 5: Commit** (the docs): "Write down report and block: ADR-013 and the guides".

## Rollout (the owner's steps, not build tasks)

No task above performs any of these; each needs the owner's own yes, in the order of the spec's "Rollout": migration 024 on production (`--dry-run` first), the Worker, a TestFlight build the owner starts with App Review notes saying where Report and Block are, then `npm run reports -- --env production list` as a habit. The owner reviews Task 16's Thai table before the build. After the Worker, "check A" runs on the owner's yes: Claude drives the Simulator with two `dev:` users against the deployed Worker, and the owner removes those two with `reports remove`, `dismiss` and `ban` (Claude deletes no production data).

## Not in this plan

Guideline 1.2's other two pieces (filtering before posting, contact information); the Privacy Policy's sentence about the deny list and the collected-data list of `PrivacyInfo.xcprivacy`, which belong to the existing App Privacy item; the viewer's own follower and following counts on the Profile tab, which a block's follow removal does not adjust until they next load; a second iPhone's saved copy (Known limit 3); any admin route or moderator screen; a live in-app language switch; chat and push notifications.
