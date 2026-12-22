# A push notification when someone follows you: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** drafted 2026-12-19; built on the branch `follow-push` (committed as `b0b2101`), merged into `main` as `8919ad4`, then rolled out and pushed on 2026-12-20 (ADR-025 records where it stands; no TestFlight build yet). Task 1 (the edge probe) ran on 2026-12-19 on his word and passed; only Task 1's boxes below are ticked. The owner approved the approach and the design ("ทำเลย", 2026-12-19); he has not read this plan. The calls marked *(my call)* in the spec wait for his reading. The builder check of the spec (2026-12-19) found that the local connectivity probe cannot work (workerd has no HTTP/2), so Task 1 became a probe on Cloudflare's edge.

**Goal:** When someone follows an account for the first time, the followed person's iPhone shows a push notification that says who ("@alice started following you"; on a Thai iPhone "@alice เริ่มติดตามคุณ"), and tapping it opens that person's profile.

**Architecture:** The Worker sends straight to APNs with `fetch` (HTTP/2), from `ctx.waitUntil` after the follow has been answered, signing an ES256 provider token from a `.p8` kept as Worker secrets (no secrets, no send). Two new tables hold device tokens and a 24-hour log per follower/followed pair, and two routes register and remove a phone. The app asks for notification permission once after sign-in, registers its token, removes it on sign-out, and an app delegate turns a tap into the public-profile sheet the feed's avatar already opens.

**Tech Stack:** TypeScript on Cloudflare Workers (`jose`, `node:test` with the fake Neon driver, PGlite 0.6.3 for the SQL proof); Swift 6 / SwiftUI on iOS 26.5 (`UserNotifications`, `@Observable` view models, Swift Testing, XCUITest, a String Catalog in English and Thai).

**Spec:** `docs/superpowers/specs/2026-12-19-follow-push-design.md` (the owner asked "ทำ noti แจ้งเตือนเวลามีคนมา follow"). Read it first: this plan fixes names, signatures and tests, and the spec holds the reasons.

## Global Constraints

- **The alert** is exactly `{"aps":{"alert":{"loc-key":"push.follow.body","loc-args":["@alice"]},"sound":"default","thread-id":"follows"},"handle":"@alice"}`; the handle is the stored form (`@`, lowercase) and nothing else about the follower is sent. The text lives in the app: catalog key `push.follow.body`, `en` "%@ started following you", `th` "%@ เริ่มติดตามคุณ", both written out, `extractionState` `manual`.
- **The APNs request:** POST `https://api.push.apple.com/3/device/<token>` (`production`) or `https://api.sandbox.push.apple.com/3/device/<token>` (`sandbox`); headers `authorization: bearer <provider token>`, `apns-topic` = `APPLE_CLIENT_ID`, `apns-push-type: alert`, `apns-priority: 10`, `apns-expiration` = now + 86,400 s. The provider token is ES256 with header `alg` + `kid` and claims `iss` (team id) + `iat` only; `iat` is rounded down to a 1,800-second window; a signed token is reused while it is younger than 50 minutes counted from its `iat`.
- **Results:** 200 is `sent`; 410, or 400 with reason `BadDeviceToken` or `DeviceTokenNotForTopic`, is `gone`; 403 is `badCredentials` (no token is removed); anything else, a network error included, is `failed`.
- **Secrets** `APNS_TEAM_ID`, `APNS_KEY_ID`, `APNS_PRIVATE_KEY`, plus the existing `APPLE_CLIENT_ID`; without all four the sender does nothing. The `.p8` goes in only through stdin (`wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXX.p8`) and is never printed, pasted, logged, committed or put in a test (tests generate a key at run time).
- **Logs and error bodies** never hold a device token, a key, a provider token, a response body or a handle. Apple's `reason` may be logged only when it is 1 to 40 letters or digits.
- **Device routes** `PUT` and `DELETE /v1/users/me/push-device`: body `{"token": lowercase hex of 32 to 400 characters, "environment": "sandbox" | "production"}` (DELETE reads only the token); 200 `{"registered": true}` / `{"registered": false}`; a bad body is 400 `{"error":"invalid push device"}` that never repeats the value; no session is 401; scope `push-device`, 20 per 60 s per account. A token belongs to one account (registering it moves it); an account keeps its 10 most recent tokens; DELETE removes a row only when it is the caller's.
- **Migration `backend/sql/030_push_devices.sql`:** re-runnable (`IF NOT EXISTS`), 3 statements, no `;` or `--` inside a string literal, every key to `app_users` `ON DELETE CASCADE`.
- **Spam:** at most one push per follower-and-followed pair per 24 hours, decided by one statement; an account with no registered phone does not use up the pair's 24 hours. A repeat follow, an unfollow, a self-follow and a blocked pair send nothing.
- **A follow never changes because of the push:** the follow route's status codes, order of checks and bodies stay as they are; no push failure reaches the caller.
- **App:** the permission is asked once, after sign-in, when the app is active, the splash is gone and no sign-in sheet is up; "Don't Allow" is final (no switch in the app); `denied` unregisters the stored token. While the app is open the notice shows as a banner and in the list, without a sound *(my call)*. Environment: the simulator, or a build with an embedded provisioning profile, is `sandbox`; otherwise `production`. Sign-out removes the phone inside `signOutWindow`, after the sharing call and the refresh-token revoke; account deletion and a rejected session ask the Worker nothing.
- **Under `UITEST` nothing runs:** no `UNUserNotificationCenter` call, no `registerForRemoteNotifications`, no push request to the Worker (a launch argument stands in for a tap).
- **The only project-setting change** is `aps-environment` = `development` in `Marauders/Marauders.entitlements`. A device build with it needs Push on the App ID, so it reaches `main` only after the owner has been told (spec, Rollout step 0).
- **Layers (ADR-003):** `Scripts/check-layers.sh --strict` exits 0; a `*View.swift` file names no use case or repository; Domain imports Foundation only and names no Shared type (so Domain code does not log). The module's default isolation is MainActor: mark types `nonisolated` where the sibling files do. New Swift files need no project-file edit (synchronized groups). `swift-format lint --strict` prints nothing. No new SwiftPM or npm dependency, no new build setting.
- **Where tests run:** Swift on `Marauders tests (Claude)` (`SIM_UDID=43BD0F44-0953-4343-A91E-8AEDA88EC88F`, iOS 27.2), never the phone and never the owner's `iPhone 17` simulator; Worker tests with `npm`.
- **The owner's checkout:** work in a worktree; never touch his uncommitted edits in the main checkout (`Marauders.xcodeproj/project.pbxproj`, `ChatVoicePlayer.swift`, `ChatVoiceRecorder.swift`, `Packages/MaraudersAuth/Package.swift`).
- **Nothing talks to Apple** except Task 1's probe and the Rollout's real sends: every test uses a fake `fetch`. The probe creates and deletes one throwaway Worker in the owner's Cloudflare account, and only on his word.
- **No commit, push, migration or deploy without the owner's own words naming it:** each task ends with a checkpoint, not a commit. Stage by explicit path, never `git add -A`; `.superpowers/` and `docs/superpowers/` stay untracked; a commit message ends with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Never read `backend/.dev.vars.production`; no production data is changed.

## Review Focus

1. **Apple answers badly, or the secrets are missing:** a 403, a 5xx, a 429, an HTML body, a network error or an unreadable key must leave the follow's answer untouched and must never delete a device token (only 410, `BadDeviceToken` and `DeviceTokenNotForTopic` do). A bad key must never empty the table. (Tasks 3, 5)
2. **Follow, unfollow, follow again, and two racing requests:** one push per pair in 24 hours, a different follower is independent, and an account with no phone does not burn the allowance. (Tasks 5, 6)
3. **A phone that changes hands:** the same token registered by a second account leaves the first with nothing; a sign-out that cannot reach the Worker, a rejected session and a deleted account leave nothing on the new owner's phone that points at the old one. (Tasks 4, 6, 8, 10)
4. **A hostile or malformed tap, and a tap that arrives early:** a payload with no handle, a non-string, `javascript:`-like text or 64+ characters opens nothing; a tap that arrives during the splash, the location gate or a sheet waits and opens one profile, once. (Tasks 8, 11, 13)
5. **"Don't Allow", and a later denial in iOS Settings:** the app asks once, never again, works in full, and stops holding the phone's token on the Worker. (Tasks 8, 11)

## File structure

| File | Responsibility |
|---|---|
| `backend/sql/030_push_devices.sql` | `push_devices`, `follow_push_log` |
| `backend/src/push/apns.ts` | credentials from the environment, the provider token, one send and its result class |
| `backend/src/push/followPush.ts` | `followAlertPayload`, `notifyNewFollower` |
| `backend/src/routes/pushDevices.ts` | the two device routes |
| `backend/test/push/{apns,pushDevices,followPush}.test.ts`, `backend/scripts/test-push.mjs` | Worker tests; `npm run test:push` |
| `backend/test/scripts/pushDevicesMigration.test.mjs` | static checks of 030 |
| `.superpowers/apns-probe/`, `.superpowers/follow-push-proof/` (untracked) | the reachability probe; the PostgreSQL proof |
| `Marauders/Domain/Entities/PushDevice.swift` | `PushEnvironment`, `PushDeviceError`, `PushPermission`, `PushRegistration`, `PushDeviceToken`, `PushTapPayload` |
| `Marauders/Domain/Repositories/PushDeviceRepository.swift`, `Domain/Services/PushDeviceSystem.swift` | the Worker side and the iPhone side, as protocols |
| `Marauders/Domain/UseCases/RegisterPushDeviceUseCase.swift`, `UnregisterPushDeviceOnSignOutUseCase.swift` | the rules |
| `Marauders/Data/API/PushDeviceAPIClient.swift`, `Data/Repositories/{DefaultPushDeviceRepository,UITestPushDeviceRepository}.swift` | the Worker calls |
| `Marauders/Data/Services/PushRegistrar.swift` | the iPhone side: permission, token request, what the Worker last accepted, environment |
| `Marauders/Presentation/Push/{PushEvents,PushNotificationsViewModel}.swift` | what the delegate hands over, and the main screen's use of it |
| `Marauders/App/AppDelegate.swift` | the token, the foreground banner, the tap |

## Workspace and how the Swift tests are run

Make the worktree from `main` (36d4156): `git worktree add /Users/tiscomacnb2486/Desktop/Marauders/.claude/worktrees/follow-push -b follow-push main` (or `EnterWorktree`). Copy the two ignored things the checkout needs from the main checkout, without reading them: `backend/node_modules` (`cp -cR`) and `Marauders-ios/Marauders/GoogleService-Info.plist`. The spec and this plan stay untracked in the main checkout: read them there by absolute path. Backend commands run from `<worktree>/backend`.

Swift tests: change the `G=` line of `.superpowers/test-scripts/mirror.sh` to `G="${SRC_ROOT:-/Users/tiscomacnb2486/Desktop/Marauders}"` (that folder is untracked) and run with `SRC_ROOT=<worktree> SCRATCH=<the session's scratchpad> SIM_UDID=43BD0F44-0953-4343-A91E-8AEDA88EC88F`. Boot the simulator with `xcrun simctl boot $SIM_UDID`; if `$SCRATCH/SourcePackages` is missing, `cp -cR` the newest `~/Library/Developer/Xcode/DerivedData/Marauders-*/SourcePackages` there. Before Task 7, run the whole unit target once on the untouched worktree (`bash …/run-checked.sh base.log MaraudersTests`) and note the `Test run with <N> tests` count: it is the baseline Task 15 compares with. Each run is then:

```bash
bash /Users/tiscomacnb2486/Desktop/Marauders/.superpowers/test-scripts/run-checked.sh <log> MaraudersTests/<Suite> MaraudersUITests/MaraudersUITests/<test>
```

Write every `-only-testing` id out as its own argument (a filter that matches nothing still says TEST SUCCEEDED; the script's verdict refuses that). A pass ends with `verdict: PASS, exit=0, ** TEST SUCCEEDED **, Swift Testing <N> tests, XCTest <M> tests`. A lone red in a whole unit run that is `AuthViewModelAccountDeletionTests.itMakesNoCallToTheWorker` or a test that only polls `AppLogStore` is a known load effect: run it alone before calling it a regression. A whole UI run takes about 25 minutes: start it as `caffeinate -dims bash <script>` in the background.

---

### Task 1: Prove a deployed Worker can reach APNs, with no key

**Files:** `.superpowers/apns-probe/` only (untracked scratch): `worker.mjs`, `wrangler.toml`, `result.txt`.

**Interfaces:** none. The outcome is yes or no, and a no stops the plan. Why on Cloudflare's edge and not under `wrangler dev`: the builder check measured on 2026-12-19 that the local runtime has no HTTP/2 client (a `fetch` to Apple's sandbox host was rejected with "Network connection lost" while `curl --http2` got the expected 403), so a local run proves nothing about the deployed Worker (spec, Constraints).

- [x] **Step 1: Ask the owner for his word,** naming what changes and what leaves: a Worker named `apns-probe-<8 random hex>` is created in his Cloudflare account (no bindings, no secrets, no routes, only its own workers.dev address), called once and deleted in the same step; one request from Cloudflare's network to Apple's sandbox push host carries a made-up provider token and the generic topic `com.example.probe`, nothing of his or the project's; the production Worker `marauders-api` is not touched. Check the login first and read-only (`wrangler whoami --json` through a tiny `python3 -I` that prints only `loggedIn`, the auth type and the account count, as `reference-wrangler-login-expires` says); if it is dead, renewing it is his step. Without his word, skip this task: Tasks 2 to 15 do not wait for it, and the first real send decides (spec, Rollout step 1).
- [x] **Step 2: Write the probe.** `worker.mjs` answers `GET /<a random path segment>` (any other path is 404) by awaiting a `fetch` POST to `https://api.sandbox.push.apple.com/3/device/` plus 64 hex characters with `authorization: bearer not-a-real-provider-token`, `apns-topic: com.example.probe`, `apns-push-type: alert` and the body `{"aps":{"alert":"probe"}}`, and returns `{"ok": true, "status", "body", "ms"}` or, when `fetch` throws, `{"ok": false, "error": <message>, "ms"}`. `wrangler.toml` holds only `name`, `main = "worker.mjs"`, `compatibility_date = "2024-09-23"` and `workers_dev = true`.
- [x] **Step 3: Deploy, call once, delete.** From `backend`: `./node_modules/.bin/wrangler deploy --config ../.superpowers/apns-probe/wrangler.toml` (it prints the address), then `curl -s https://<that address>/<path>`, then `./node_modules/.bin/wrangler delete <name>` (its flags are `--dry-run` and `--force`; the Worker has no dependents), run even when the call failed. Expected from the call: `"status":403` and `"reason":"InvalidProviderToken"` in the body. Hide the account email in anything printed.
- [x] **Step 4: Decide.** Save the answer (status, Apple's reason, milliseconds, date, wrangler version) in `result.txt`, with no account name or email. Pass: go on, and say in the next report that it shows the connection works and that the first real send after the deploy (Rollout step 5) is the last proof. Anything else (a `fetch` error, another status): stop, make sure the probe is deleted, and report to the owner with the spec's four ways forward (a relay, Firebase Cloud Messaging, the in-app-only version, stop). Checkpoint: the repository is unchanged, and `wrangler deployments list --name <name>` finds no such Worker.

**Done 2026-12-19 on his word ("ทำเลย"): PASS.** One POST from the edge got 403 `InvalidProviderToken` in 967 ms; the probe Worker was deleted at once (its address answers Cloudflare error 1042, wrangler says the Worker does not exist) and `marauders-api` was not touched. Notes in `.superpowers/apns-probe/result.txt`. It shows the connection works; a send from inside `ctx.waitUntil` with a real key is still proved only by the first real send.

---

### Task 2: Migration 030

**Files:**
- Create: `backend/sql/030_push_devices.sql`, `backend/test/scripts/pushDevicesMigration.test.mjs`
- Modify: `backend/test/scripts/migrations.test.mjs` (`REAL_NAMES` gets `"030_push_devices.sql"`, `REAL_STATEMENT_COUNTS` gets `3`, and the comment above it names 030)

**Interfaces:** produces the tables the later Worker tasks name: `push_devices (device_token TEXT PRIMARY KEY, user_id UUID NOT NULL, environment TEXT NOT NULL, created_at, updated_at)` and `follow_push_log (follower_user_id, followed_user_id, last_sent_at)`.

- [ ] **Step 1: Check the number is free.** `ls` the `backend/sql` of every worktree under `.claude/worktrees/` and of `.codex/worktrees/` for a `030_*` file and `docs/adr/` for an `025-*` file; if one exists, stop and tell the owner.
- [ ] **Step 2: Write the failing tests.** `pushDevicesMigration.test.mjs` (`node:test`, in `test/scripts`, reads the file and uses `statementsFromSql` from `scripts/lib/migrations.mjs`): `statementCountIsThree`; `everyCreateIsIfNotExists` (each `CREATE TABLE` and `CREATE INDEX`); `everyKeyToAppUsersCascades` (the number of `REFERENCES app_users (id)` equals the number of `ON DELETE CASCADE`, and is 3: `push_devices.user_id` and both columns of the log; this is also the test that says account deletion needs no change, because it cascades from `app_users`); `theTokenIsLowercaseHexOfThirtyTwoToFourHundred` (the text holds `device_token ~ '^[0-9a-f]+$'` and `char_length(device_token) BETWEEN 32 AND 400`; PostgreSQL refuses a regex repetition count above 255, so `{32,400}` cannot be used: it creates the table and then fails every INSERT with 2201B, proven on PGlite 0.6.3 on 2026-12-19); `theEnvironmentIsSandboxOrProduction` (`IN ('sandbox', 'production')`); `noStatementHasASemicolonOrDashesInAString`. Then the two lists in `migrations.test.mjs`.
- [ ] **Step 3: Run red.** `( cd backend && npm run test:scripts )`. Expected: the new file's tests fail because the SQL file does not exist, and the lists test fails on the missing 030.
- [ ] **Step 4: Write the SQL** as the spec's Data section says: `push_devices` with the token CHECK, the `environment` CHECK, `created_at` and `updated_at` `NOT NULL DEFAULT now()` and `CREATE INDEX IF NOT EXISTS push_devices_user_idx ON push_devices (user_id, updated_at DESC)`; `follow_push_log` with `PRIMARY KEY (follower_user_id, followed_user_id)`. A header comment says what each table is for, in the style of `019_user_follows.sql`.
- [ ] **Step 5: Run green.** `( cd backend && npm run test:scripts )`. Expected: `# fail 0`.
- [ ] **Step 6: Checkpoint.** Only these files changed (`git status --short`); nothing staged. Migration 030 is not run anywhere: that is the owner's word later.

---

### Task 3: The APNs sender

**Files:**
- Create: `backend/src/push/apns.ts`, `backend/test/push/apns.test.ts`, `backend/scripts/test-push.mjs`
- Modify: `backend/src/index.ts` (the `Env` interface gets optional `APNS_TEAM_ID`, `APNS_KEY_ID`, `APNS_PRIVATE_KEY`, documented like the `APPLE_*` three), `backend/package.json` (`"test:push": "node scripts/test-push.mjs"`, and `&& npm run test:push` appended to the `test` chain after `npm run test:feed-filter`)

**Interfaces:**
- Produces in `apns.ts`:
  - `type ApnsEnvironment = "sandbox" | "production"`; `type ApnsCredentials = { teamId: string; keyId: string; privateKeyPem: string; topic: string }`; `type ApnsResult = "sent" | "gone" | "badCredentials" | "failed"`.
  - `apnsCredentialsFromEnv(env: { APNS_TEAM_ID?: string; APNS_KEY_ID?: string; APNS_PRIVATE_KEY?: string; APPLE_CLIENT_ID?: string }): ApnsCredentials | null`: values trimmed; null when any of the four is missing or blank.
  - `createApnsProviderToken(credentials: ApnsCredentials, now?: Date): Promise<string | null>`: null for a key that cannot sign (never throws); reads the key with `\n` escapes turned into newlines, as `appleClient.ts` does.
  - `resetApnsProviderTokenCache(): void` (tests only).
  - `sendApnsAlert(credentials: ApnsCredentials, device: { token: string; environment: ApnsEnvironment }, payload: object, fetchImpl?: typeof fetch, now?: Date): Promise<ApnsResult>`.

- [ ] **Step 1: Write the failing tests** (`node:test`; a key pair made per run with `generateKeyPair("ES256", { extractable: true })` and `exportPKCS8`, as `accountDeletionApple.test.ts` does; a fake `fetch` that records URL, method, headers and body and answers what the test hands it; a capture of `console.error`/`warn`/`log`):
  - `apnsCredentialsFromEnv`: all four give credentials with `topic` = `APPLE_CLIENT_ID` and trimmed values; each one missing, and each one blank or whitespace, gives `null`.
  - `createApnsProviderToken`: the header is exactly `{"alg":"ES256","kid":<key id>}`; the claims are exactly `iss` = team id and `iat` = the start of the 1,800-second window of `now`; the signature verifies with the public key; two calls in one window return the same string; a call 31 minutes later returns the same string (its `iat` is 31 minutes old); a call 51 minutes after the first returns a new token whose `iat` is the new window's start; credentials with another key id do not reuse the cache; a key written with `\n` escapes works; `"not a key"` gives `null` and a good call after it still signs.
  - `sendApnsAlert` requests: sandbox and production URLs; `POST`; `authorization` is `bearer ` plus a token that verifies; `apns-topic`, `apns-push-type: alert`, `apns-priority: 10`, `apns-expiration` = `floor(now / 1000) + 86400`; the body bytes equal `JSON.stringify(payload)`.
  - `sendApnsAlert` results (RF1): 200 `sent`; 410 `gone` (even with a body that is not JSON); 400 `BadDeviceToken` and 400 `DeviceTokenNotForTopic` `gone`; 400 `PayloadEmpty` `failed`; 403 `InvalidProviderToken` `badCredentials`; 429, 500 and 503 `failed`; an HTML body `failed` without throwing; `fetch` rejecting `failed`; a key that cannot sign `badCredentials` with `fetch` never called.
  - No leaks: for every case above the captured log lines contain none of the device token, any 40-character piece of the key, the provider token, the response body text (use a body such as `<html>secret-detail</html>`) or the payload's handle; a 403 logs exactly `apns key rejected`; a `failed` logs the status and, only when it is 1 to 40 letters or digits, Apple's reason.
- [ ] **Step 2: Add the script and register it.** `scripts/test-push.mjs` is `test-follows.mjs` with the entry list `test/push/apns.test.ts` and the temp prefix `marauders-push-` (Tasks 4 and 5 add their files to the list); `package.json` as in Files.
- [ ] **Step 3: Run red.** `( cd backend && npm run test:push )`. Expected: a build error that names `src/push/apns`.
- [ ] **Step 4: Implement** the Interfaces. The provider token is cached in a module variable together with its `iat` and the credentials it was signed for; it is reused while `now - iat < 50 minutes`, and a new one is signed with `iat` = `floor(now / 1800) * 1800`. `sendApnsAlert` logs with `console.error("apns key rejected")` for 403 and `console.error("apns send failed", status, reason)` for the rest.
- [ ] **Step 5: Run green, then typecheck.** `( cd backend && npm run test:push && npm run typecheck )`. Expected: `# fail 0` and no type errors.
- [ ] **Step 6: Checkpoint.** Only this task's files changed; nothing staged.

---

### Task 4: The device routes

**Files:**
- Create: `backend/src/routes/pushDevices.ts`, `backend/test/push/pushDevices.test.ts`
- Modify: `backend/src/index.ts` (two routes right after `location-sharing`, before `followMatch`), `backend/scripts/test-push.mjs` (adds the test file)

**Interfaces:**
- Consumes: `Env`, `authenticateBearerRequest`, `enforceDatabaseRateLimit`, `readBoundedText` (`src/requestBody.ts`).
- Produces: `handlePushDeviceRegister(request: Request, env: Env, userId: string): Promise<Response>` and `handlePushDeviceUnregister(request: Request, env: Env, userId: string): Promise<Response>`; `index.ts` calls them for `PUT` and `DELETE` on `/v1/users/me/push-device` after the same bearer check and the `push-device` limit (20 per 60 s) the neighbouring routes use.

- [ ] **Step 1: Write the failing tests** (`worker.fetch` with the fake Neon driver and an HS256 test token, the style of `follows.test.ts`, statements told apart by their SQL text):
  - Auth and limits: no `Authorization` is 401 and runs no statement; a counter of 21 is 429 with `retry-after` and no device statement; the rate-limit key is `push-device:<user id>`.
  - PUT validation, each a 400 `{"error":"invalid push device"}` whose text does not contain the sent value and with no device statement run: a body that is not JSON, an empty body, one over 4,096 bytes, no `token`, a token that is not a string, uppercase hex, 31 and 401 characters, a non-hex character, `environment` missing, `"staging"`, a number. A token of exactly 32 and of exactly 400 lowercase hex characters is accepted.
  - PUT: answers 200 `{"registered":true}`; runs an `INSERT INTO push_devices` with `ON CONFLICT (device_token) DO UPDATE SET user_id = EXCLUDED.user_id, environment = EXCLUDED.environment, updated_at = now()` binding the token, the caller and the environment; then one `DELETE FROM push_devices` that keeps the caller's 10 newest (the caller's id and the number 10 are bound values, and the statement names only the caller's rows); two identical PUTs answer the same and each run both statements; a foreign-key error `23503` is 401 `account not found`; any other statement error is 500 `failed to save push device` and the body holds nothing of the error (RF3: the same token PUT by a second account is the same statement, which moves it; the proof of Task 6 shows it on an engine).
  - DELETE: the token is validated the same way and `environment` is ignored; it runs one `DELETE FROM push_devices WHERE device_token = ? AND user_id = ?::uuid` and answers 200 `{"registered":false}` whether a row went or not; a statement error is 500 `failed to remove push device`.
  - Without `DATABASE_URL` the handlers answer 503 `service configuration incomplete` and run nothing.
- [ ] **Step 2: Register the test file** in `scripts/test-push.mjs`.
- [ ] **Step 3: Run red.** `( cd backend && npm run test:push )`. Expected: a build error naming `routes/pushDevices`.
- [ ] **Step 4: Implement** `handlePushDeviceRegister` and `handlePushDeviceUnregister`, sharing one `parsePushDeviceBody(text: string, needsEnvironment: boolean): { token: string; environment: ApnsEnvironment } | null`. The body is read with `readBoundedText(request, 4096)`; both a read error and a parse error are the 400. The cap is a constant `MAX_DEVICES_PER_ACCOUNT = 10`, bound as the `LIMIT`.
- [ ] **Step 5: Run green.** `( cd backend && npm run test:push && npm run typecheck && npm run test:follows )`. Expected: all pass (the follow tests prove the new routes did not shadow the old ones).
- [ ] **Step 6: Checkpoint.** Only this task's files changed; nothing staged.

---

### Task 5: A new follow sends the push

**Files:**
- Create: `backend/src/push/followPush.ts`, `backend/test/push/followPush.test.ts`
- Modify: `backend/src/routes/follows.ts` (`handleFollowChange` and its row type), `backend/src/index.ts` (passes `ctx`), `backend/test/follows.test.ts` (new `describe`, helpers), `backend/scripts/test-push.mjs`

**Interfaces:**
- Consumes: `apnsCredentialsFromEnv`, `sendApnsAlert`, `ApnsEnvironment` (Task 3); `push_devices` and `follow_push_log` (Task 2).
- Produces in `followPush.ts`: `type FollowPushEnv = Pick<Env, "DATABASE_URL" | "APNS_TEAM_ID" | "APNS_KEY_ID" | "APNS_PRIVATE_KEY" | "APPLE_CLIENT_ID">`; `followAlertPayload(handle: string): object` (the exact alert of the Global Constraints); `notifyNewFollower(env: FollowPushEnv, followerId: string, followedId: string, fetchImpl?: typeof fetch): Promise<void>` (never rejects). In `follows.ts`: `handleFollowChange(env: Env, rawHandle: string, viewerID: string, following: boolean, ctx?: Pick<ExecutionContext, "waitUntil">): Promise<Response>`; the follow statement's last SELECT also returns `(SELECT count(*) FROM changed)::int AS new_follow`.

- [ ] **Step 1: Write the failing tests for `notifyNewFollower`** (fake Neon plus a fake `fetch`; the claim statement told apart by `follow_push_log`):
  - Order and shape: no credentials runs no statement and no fetch. With credentials it runs one claim statement (`INSERT INTO follow_push_log … ON CONFLICT (follower_user_id, followed_user_id) DO UPDATE SET last_sent_at = now() WHERE … last_sent_at < now() - interval '24 hours' … RETURNING`) that is guarded by `EXISTS` on the followed account's `push_devices` and returns `device_token`, `environment` and `follower_handle`; it binds the follower and the followed ids.
  - Sends: two returned devices get two POSTs in order, each to the host of its environment, each with `followAlertPayload("@alice")`; no rows means no fetch (RF2); the follower's handle is never in a log line.
  - Results (RF1): a `gone` token is deleted with one `DELETE FROM push_devices WHERE device_token = ANY(?::text[])` that lists only the gone ones, after all the sends; a `failed` one is kept and the next device is still sent; a `badCredentials` stops the loop (one fetch for three devices), deletes nothing and logs `apns key rejected` once; a 410 on every device deletes them all in one statement.
  - Swallowing: the claim statement throwing, the delete throwing and `fetch` throwing each resolve `notifyNewFollower` and log `follow push failed` with the error's `code` only (never its message); an error whose message holds a token or key text leaves no trace in the log.
- [ ] **Step 2: Write the failing route tests in `follows.test.ts`.** Extend `script()` so a statement with `follow_push_log` answers `claimRows` and a `DELETE FROM push_devices` answers `[]`; a `recordingContext()` whose `waitUntil` keeps the promise; the APNs secrets and `globalThis.fetch` replaced, and restored in `afterEach`, by a fake that waits on a gate.
  - `aNewFollowSchedulesOnePushAfterTheAnswer`: `followRow` with `new_follow: 1` answers 200 with the body unchanged while the gated fetch has not been released; `waitUntil` was called once; after the gate opens and the promise is awaited the fetch went to the sandbox host with the alert of `@alice`.
  - `noPushIsScheduledOtherwise` (RF2), each with `waitUntil` never called and the status as before: a repeat follow (`new_follow: 0`), a row without the field, an unfollow, a self-follow (422), a missing or blocked target (`followRow: null` and `target_id: null`, 404), a bad handle (400), a statement failure (500), a rate-limited call (429).
  - `aFailingPushNeverReachesTheCaller`: the claim statement throwing leaves the 200 and an awaited promise that resolves.
  - `withoutSecretsTheFollowAnswersAndNothingIsAsked`: `waitUntil` is called but no `follow_push_log` statement and no fetch happen.
  - The statement test: the follow statement's text holds `(SELECT count(*) FROM changed)::int AS new_follow`, and the existing count of `+ (SELECT count(*) FROM changed)` stays 2.
- [ ] **Step 3: Register `followPush.test.ts`** in `scripts/test-push.mjs`.
- [ ] **Step 4: Run red.** `( cd backend && npm run test:push && npm run test:follows )`. Expected: build errors naming `push/followPush`, and the new route tests failing.
- [ ] **Step 5: Implement.** `notifyNewFollower`: credentials or return; the claim statement; sequential sends; one delete; all of it inside one `try`. `handleFollowChange`: the `new_follow` column; after the answer is built, when `following` and `Number(row.new_follow ?? 0) > 0`, call `ctx?.waitUntil(notifyNewFollower(env, viewerID, row.target_id))` and return the same response as before. `index.ts` passes `ctx`.
- [ ] **Step 6: Run green, then the whole Worker.** `( cd backend && npm test )`. Expected: every sub-command passes and the chain ends after `test:push`.
- [ ] **Step 7: Checkpoint.** Only this task's files changed; nothing staged.

---

### Task 6: Prove the new SQL on a real PostgreSQL engine

**Files:** `.superpowers/follow-push-proof/` only (untracked scratch; nothing in the repository changes).

**Interfaces:** none. It bundles the Worker's own router and `notifyNewFollower`, so the SQL that runs is the Worker's.

- [ ] **Step 1: Set up.** Copy `.superpowers/sex-proof/` without `out/`, the `.out` files and `variants/` into the new folder (`db.mjs`, `neon-shim.js`, `bundle-route.mjs`, `seeds.mjs`), point `BACKEND` in `db.mjs` and `root` in `bundle-route.mjs` at the worktree's `backend`, install PGlite into a new empty directory (`npm install --offline --ignore-scripts --no-audit --no-fund --prefix <dir> @electric-sql/pglite@0.6.3`) and `export PGLITE_PKG=<dir>/node_modules/@electric-sql/pglite`. Add a second bundle of `src/push/followPush.ts` the same way. Write a `README.md` with the commands.
- [ ] **Step 2: Write `push-proof.mjs`** (`check(ok, what, detail)` as the harness does; every migration through 030 applied by the repository's own runner; made-up data). Groups:
  - **P1, the claim statement:** a first follow with a registered device returns one row per device and writes one log row; a second within 24 hours returns none and leaves `last_sent_at` alone; with the row set to 25 hours old it returns rows and moves `last_sent_at`, and at 23 hours it returns none (RF2); an account with no device returns none and writes no log row; B following A is independent of A following B, and a second follower of the same account is independent; only the followed account's devices come back, with the follower's handle.
  - **P2, the device routes** (real `Request`s signed with the Worker's own `signAccessToken`): register creates a row; registering the same token again keeps one row and moves `updated_at` and the environment; registering a token that another account holds moves it, leaving one row (RF3); twelve registrations leave the ten newest of that account and never touch another account's; DELETE of another account's token leaves it, DELETE of one's own removes it, and both answer 200 `{"registered":false}`; the engine itself refuses an uppercase, short or over-long token and an environment other than the two.
  - **P3, cascades:** deleting the follower removes their log rows; deleting the followed removes their devices and the log rows pointing at them.
  - **P4, the deleted-account route:** a token whose account is gone gets 401 `account not found` from the foreign key.
- [ ] **Step 3: Prove the proof.** Add a `MUTATION=<name>` table to `neon-shim.js` (as the sex proof's: it edits one statement before it runs, keeping every `$n` referenced) and a `run-all.sh` that runs the proof, then each of these, every one of which must exit 1 with at least one check red: the claim's `WHERE last_sent_at < …` removed; the `EXISTS` on the devices removed; the claim reading the follower's devices instead of the followed's; the upsert leaving `user_id` unchanged on a conflict; the cap raised from 10 to 11 (the bound value); the trim missing its `user_id =`; the DELETE missing its `AND user_id =`.
- [ ] **Step 4: Run it.** `node bundle-route.mjs && node push-proof.mjs` exits 0 with `0 FAIL`; `bash run-all.sh` exits 0 and prints every mutation red. Save the outputs in the folder.
- [ ] **Step 5: Checkpoint.** Report the check count and each mutation's first red check. The repository is unchanged. If a check shows the SQL is wrong, fix the Worker's statement (Task 4 or 5's file) and re-run that task's tests.

---

### Task 7: The app's path to the Worker

**Files:**
- Create: `Marauders-ios/Marauders/Domain/Entities/PushDevice.swift`, `Domain/Repositories/PushDeviceRepository.swift`, `Data/API/PushDeviceAPIClient.swift`, `Data/Repositories/DefaultPushDeviceRepository.swift`, `Data/Repositories/UITestPushDeviceRepository.swift`, `MaraudersTests/PushDeviceAPIClientTests.swift`
- Modify: `Data/API/APIConfiguration.swift` (`static func pushDeviceURL() throws -> URL` beside `locationSharingURL()`: `/v1/users/me/push-device`)

**Interfaces:**
- Produces:
  - `nonisolated enum PushEnvironment: String, Sendable, Equatable { case sandbox, production }` and `enum PushDeviceError: LocalizedError, Equatable { case signInRequired, rateLimited, serverError(Int) }` (its `errorDescription` is plain log text such as `Server responded with status 503`, never a token).
  - `protocol PushDeviceRepository: Sendable { func register(token: String, environment: PushEnvironment) async throws; func unregister(token: String) async throws }`.
  - `struct PushDeviceAPIClient: Sendable` with `init(client: HTTPClient, authorization: APIAuthorization?)` and the same two methods; `struct DefaultPushDeviceRepository: PushDeviceRepository` with `init(apiClient: PushDeviceAPIClient)`; `final class UITestPushDeviceRepository: PushDeviceRepository, @unchecked Sendable` whose methods do nothing.

- [ ] **Step 1: Write the failing tests** (`PushDeviceAPIClientTests`, Swift Testing, `RecordingTransport` and a small `APIAuthorization` double, the style of `LocationSharingAPIClientTests`):
  - `registerPutsTheTokenAndTheEnvironmentWithTheSession`: method `PUT`, path ends `/v1/users/me/push-device`, `Authorization: Bearer test-token`, `Content-Type: application/json`, the body decodes to exactly `{"token": <hex>, "environment": "sandbox"}`.
  - `unregisterDeletesWithJustTheToken`: method `DELETE`, the same URL, the body decodes to exactly `{"token": <hex>}`.
  - `statusesAreMappedLikeTheOtherClients`: 200 passes; 401 throws `signInRequired`; 429 `rateLimited`; 400 and 500 throw `serverError` with that code.
  - `noSessionAsksNothing`: an authorization with no header throws `signInRequired` and the transport saw no request.
  - `theLogNeverHoldsTheToken`: after a call, no `AppLogStore` entry contains the token.
  - `theRepositoryForwardsBoth`: `DefaultPushDeviceRepository` over a recording client sends the same two requests.
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t7.log MaraudersTests/PushDeviceAPIClientTests`. Expected: a build error naming `PushDeviceAPIClient`.
- [ ] **Step 3: Implement** the Interfaces, following `LocationSharingAPIClient` (timeout 15 s, the same status mapping, a log line `PUT <host>/v1/users/me/push-device` without any value).
- [ ] **Step 4: Run green.** The same command. Expected: `verdict: PASS` with the new tests counted.
- [ ] **Step 5: Checkpoint.** `( cd Marauders-ios && swift-format lint --strict -r Marauders MaraudersTests MaraudersUITests )` prints nothing; `sh Marauders-ios/Scripts/check-layers.sh --strict` exits 0; only this task's files changed.

---

### Task 8: The registration rules

**Files:**
- Create: `Marauders-ios/Marauders/Domain/Services/PushDeviceSystem.swift`, `Domain/UseCases/RegisterPushDeviceUseCase.swift`, `Domain/UseCases/UnregisterPushDeviceOnSignOutUseCase.swift`, `MaraudersTests/PushDeviceRulesTests.swift`, `MaraudersTests/RegisterPushDeviceUseCaseTests.swift`, `MaraudersTests/UnregisterPushDeviceOnSignOutUseCaseTests.swift`, `MaraudersTests/Support/PushDoubles.swift`
- Modify: `Domain/Entities/PushDevice.swift`

**Interfaces:**
- Consumes: `PushDeviceRepository`, `PushEnvironment` (Task 7); `TimeBoundedCall`, `UserHandle.normalized`.
- Produces:
  - `nonisolated enum PushPermission: Equatable, Sendable { case notDetermined, denied, allowed }`; `struct PushRegistration: Equatable, Sendable { let token: String; let accountKey: String }`.
  - `nonisolated enum PushDeviceToken { static func hex(from data: Data) -> String }` (lowercase, any length).
  - `nonisolated enum PushTapPayload { static func handle(from userInfo: [AnyHashable: Any]) -> String? }`: `userInfo["handle"]` must be a `String`; it is passed through `UserHandle.normalized` and accepted only when it then is `@` followed by 1 to 63 characters from `a-z 0-9 . _` and nothing else, checked character by character (an ICU `$` would let a trailing newline through).
  - `extension PushEnvironment { nonisolated static func forBuild(isSimulator: Bool, hasEmbeddedProvisioningProfile: Bool) -> PushEnvironment }`: `sandbox` when either is true.
  - `protocol PushDeviceSystem: AnyObject { var environment: PushEnvironment { get }; func permission() async -> PushPermission; func requestPermission() async -> Bool; func requestDeviceToken(); var registration: PushRegistration? { get set } }`.
  - `struct RegisterPushDeviceUseCase` with `init(repository: PushDeviceRepository, system: PushDeviceSystem, accountKey: @escaping () -> String?)`, `enum PermissionOutcome: Equatable { case asked(allowed: Bool), tokenRequested, removedStoredToken, couldNotRemoveStoredToken(reason: String), nothingToDo }`, `enum RegistrationOutcome: Equatable { case registered, alreadyRegistered, notSignedIn, failed(reason: String) }`, `func refreshPermission() async -> PermissionOutcome`, `func register(deviceToken: String) async -> RegistrationOutcome`.
  - `struct UnregisterPushDeviceOnSignOutUseCase` with `init(repository: PushDeviceRepository, system: PushDeviceSystem)`, `enum Outcome: Equatable, Sendable { case removed, nothingToRemove, failed(reason: String), timedOut }`, `func execute(within timeout: Duration) async -> Outcome`.

- [ ] **Step 1: Write the failing tests** (Swift Testing; `PushDoubles.swift` holds a `FakePushDeviceSystem` that counts `requestPermission` and `requestDeviceToken` calls and keeps `registration`, and a `RecordingPushDeviceRepository` that records every call and can fail or hang on a `SignOutGate`):
  - `PushDeviceRulesTests`: `hexIsLowercaseAtAnyLength` (`[0xAB, 0x01, 0xFF]` gives `ab01ff`; 32 bytes give 64 characters; 100 bytes give 200); the four `forBuild` combinations; and for `PushTapPayload` (RF4): `@alice` and `alice` and ` @Alice ` give `@alice`; `@a.b-c` (a dash) and `@alice` followed by a newline give nil; a missing key, a number, an array, an empty string, `@`, `javascript:alert(1)`, a handle with a space, one of 64 and one of 200 characters give nil; 63 characters are accepted.
  - `RegisterPushDeviceUseCaseTests`, permission (RF5): `notDetermined` asks exactly once and, when allowed, asks iOS for a token (`.asked(allowed: true)`); when refused it requests no token (`.asked(allowed: false)`); `allowed` never asks and requests a token on every call (`.tokenRequested`); `denied` never asks and requests no token; `denied` with a stored registration deletes that token once and clears the registration (`.removedStoredToken`); a failing delete keeps the registration (`.couldNotRemoveStoredToken`) so the next foreground tries again; `denied` with nothing stored makes no repository call (`.nothingToDo`).
  - Registration: no account (`accountKey` nil) puts nothing (`.notSignedIn`); a first token puts it with the system's environment and stores the token with the account key (`.registered`); the same token under the same account puts nothing (`.alreadyRegistered`); the same token under another account puts again (RF3); a new token under the same account puts again; a failing put returns `.failed(reason:)` and leaves the stored registration as it was.
  - `UnregisterPushDeviceOnSignOutUseCaseTests`: nothing stored is `.nothingToRemove` with no call; a stored token is deleted once and the registration cleared (`.removed`); a failing delete is `.failed(reason:)` and the registration is cleared anyway; a call that never answers is `.timedOut` at the timeout and the registration is cleared; a slow call is cancelled when it is given up (as `StopLocationSharingOnSignOutUseCaseTests` shows for sharing).
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t8.log MaraudersTests/PushDeviceRulesTests MaraudersTests/RegisterPushDeviceUseCaseTests MaraudersTests/UnregisterPushDeviceOnSignOutUseCaseTests`. Expected: a build error naming `RegisterPushDeviceUseCase`.
- [ ] **Step 3: Implement** the Interfaces in Domain with no import but Foundation. `register(deviceToken:)` compares the stored registration with `PushRegistration(token:accountKey:)` and puts only when they differ; the unregister use case reads the stored token when it runs and clears the registration whatever the outcome (a later account must put the token again).
- [ ] **Step 4: Run green.** The same command. Expected: `verdict: PASS`.
- [ ] **Step 5: Checkpoint.** `swift-format lint --strict` prints nothing, `check-layers.sh --strict` exits 0, only this task's files changed.

---

### Task 9: The iPhone side of registration

**Files:**
- Create: `Marauders-ios/Marauders/Data/Services/PushRegistrar.swift`, `MaraudersTests/PushRegistrarTests.swift`

**Interfaces:**
- Consumes: `PushDeviceSystem`, `PushPermission`, `PushRegistration`, `PushEnvironment.forBuild` (Task 8).
- Produces:
  - `protocol NotificationCenterProviding: Sendable { func permission() async -> PushPermission; func requestAuthorization() async -> Bool }` and `struct SystemNotificationCenter: NotificationCenterProviding` (takes `UNUserNotificationCenter.current()` inside each call, asks for `[.alert, .sound]`, answers false on a refusal or an error), with `static func permission(for status: UNAuthorizationStatus) -> PushPermission`.
  - `final class PushRegistrar: PushDeviceSystem` with `init(center: NotificationCenterProviding = SystemNotificationCenter(), requestToken: @escaping @MainActor () -> Void = { UIApplication.shared.registerForRemoteNotifications() }, defaults: UserDefaults = .standard, environment: PushEnvironment = PushRegistrar.thisBuildsEnvironment())`, `nonisolated static func thisBuildsEnvironment() -> PushEnvironment` (the simulator, or `Bundle.main.path(forResource: "embedded", ofType: "mobileprovision") != nil`, is `sandbox`) and `nonisolated static func accountKey(forUserID userID: String) -> String` (lowercase hex SHA-256, so the Apple user id is never written to defaults).

- [ ] **Step 1: Write the failing tests** (`PushRegistrarTests`, `ThrowawayDefaults` for the suite, a fake center and a counter for `requestToken`): `authorizedProvisionalAndEphemeralAreAllowed`, `deniedIsDenied`, `notDeterminedIsNotDetermined` (through `SystemNotificationCenter.permission(for:)`); `theRegistrarForwardsPermissionAndTheRequest` (and asks the fake center once per `requestPermission()`); `requestDeviceTokenCallsTheClosureOnce`; `aRegistrationSurvivesInTheDefaults` (a second registrar over the same suite reads it; setting nil removes both keys); `aHalfWrittenRegistrationReadsAsNone`; `accountKeyIsStableHexAndHidesTheId` (64 hex characters, equal for equal ids, different for different ids, does not contain the id); `environmentIsWhatItWasGiven`.
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t9.log MaraudersTests/PushRegistrarTests`. Expected: a build error naming `PushRegistrar`.
- [ ] **Step 3: Implement** the Interfaces in `Data/Services` (`import UserNotifications`, `import UIKit`, `import CryptoKit` are allowed there). The registration is two `UserDefaults` keys, `push.registration.token` and `push.registration.account`. Nothing in `init` calls iOS.
- [ ] **Step 4: Run green.** The same command. Expected: `verdict: PASS`.
- [ ] **Step 5: Checkpoint.** Lint, layers, only this task's files changed.

---

### Task 10: Sign-out removes the phone

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Auth/AuthViewModel.swift`
- Create: `MaraudersTests/SignOutPushDeviceTests.swift`
- Modify: `MaraudersTests/Support/PushDoubles.swift` (the repository double also notes the saved access token and a shared sequence number at the moment it is called)

**Interfaces:**
- Consumes: `UnregisterPushDeviceOnSignOutUseCase.execute(within:)` (Task 8).
- Produces: `@ObservationIgnored var removePushDeviceOnSignOut: UnregisterPushDeviceOnSignOutUseCase?` on `AuthViewModel`. `tellTheWorkerTheSessionIsEnding()` runs, in this order and inside the one `signOutWindow`: location sharing off, refresh token revoked, then the phone removed with what is left of the window. Log lines, category `auth`: `push device removed before sign out` (info); `push device not removed before sign out: <reason>`, `…: no answer in time` and `…: no time left` (warning). Nothing logs the token.

- [ ] **Step 1: Write the failing tests** (`SignOutPushDeviceTests`, modelled on `RevokeOnSignOutTests` and `SignOutLocationSharingTests`: `SignOutSessionStorage` from `SignOutSharingDoubles.swift`, a small `AuthAPIClientProtocol` double written like the private `RevokingAuthAPI` at the end of `RevokeOnSignOutTests.swift`, the shared `AppLogStore` polled as they do; a `RecordingPushDeviceRepository` that notes the session's access token and a shared sequence number when it is called):
  - `signingOutRemovesThePhoneWhileTheSessionStillWorks`: one `unregister` with the stored token, the saved access token still present at that moment, the stored registration cleared afterwards, and the info line logged.
  - `thePhoneIsRemovedAfterTheRefreshTokenIsRevoked`: the revoke's sequence number is lower than the removal's.
  - `aSlowRemovalNeverHoldsTheSignOutBack`: a repository that never answers, a window of a few hundred milliseconds: `signOut()` returns within the window, `isSignedIn` is false, the revoke was still made, and the `no answer in time` warning is logged.
  - `aFailedRemovalIsLoggedAndTheSignOutGoesOn`: the warning carries the reason and neither log nor error holds the token.
  - `noTimeLeftIsSaid`: sharing hanging for the whole window leaves the removal with no time and logs `no time left`.
  - `withoutTheHookSigningOutStillWorks`, `aRejectedSessionAsksTheWorkerNothing` (`handleRejectedAccessToken`), `accountDeletionAsksTheWorkerNothing` (`finishAccountDeletion`): no repository call (RF3).
  - Added while building (ruling R19, see the ledger): `AuthViewModel.clearStoredSession()` also calls `removePushDeviceOnSignOut?.forgetRegistration()`, so a rejected session, a deleted account, a revoked Apple credential, an ended session at restore and a sign-out whose removal had no time all leave the phone believing nothing is registered (the use case gains `forgetRegistration()` and a read-only `hasRegistration`).
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t10.log MaraudersTests/SignOutPushDeviceTests`. Expected: a build error naming `removePushDeviceOnSignOut`.
- [ ] **Step 3: Implement** in `AuthViewModel` as the Interfaces say; the existing two steps and their log lines stay as they are.
- [ ] **Step 4: Run green with the neighbours.** `bash …/run-checked.sh t10b.log MaraudersTests/SignOutPushDeviceTests MaraudersTests/SignOutLocationSharingTests MaraudersTests/RevokeOnSignOutTests MaraudersTests/AuthViewModelAccountDeletionTests MaraudersTests/AuthViewModelUploadHooksTests`. Expected: `verdict: PASS`.
- [ ] **Step 5: Checkpoint.** Lint, layers, only this task's files changed.

---

### Task 11: The main screen asks, registers and opens the tapped profile

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Push/PushEvents.swift`, `Presentation/Push/PushNotificationsViewModel.swift`, `MaraudersTests/PushEventsTests.swift`, `MaraudersTests/PushNotificationsViewModelTests.swift`
- Modify: `Presentation/Main/ContentView.swift`, `Presentation/Splash/AppRootView.swift`, `Composition/AppDependencyContainer.swift`, `Shared/Configuration/AppRuntimeConfiguration.swift`, `MaraudersTests/AppDependencyContainerWiringTests.swift`

**Interfaces:**
- Consumes: `RegisterPushDeviceUseCase`, `UnregisterPushDeviceOnSignOutUseCase`, `PushRegistrar`, `DefaultPushDeviceRepository`, `UITestPushDeviceRepository`, `AuthViewModel.removePushDeviceOnSignOut`.
- Produces:
  - `@MainActor @Observable final class PushEvents` with `static let shared`, `init()`, `private(set) var deviceToken: String?`, `private(set) var tappedHandle: String?`, `func receive(deviceToken: String)` (an empty string is ignored), `func park(tappedHandle: String)` (a newer tap replaces an older one) and `func takeTappedHandle() -> String?` (returns it once). This is the spec's "PendingPushTap" plus the token inbox.
  - `@MainActor @Observable final class PushNotificationsViewModel` with `init(events: PushEvents, register: RegisterPushDeviceUseCase, isUITesting: Bool = AppRuntimeConfiguration.isUITesting)`, `var deviceToken: String? { events.deviceToken }`, `var tappedHandle: String? { events.tappedHandle }`, `func mainScreenIsReady() async` (runs `refreshPermission()` and logs the outcome), `func deviceTokenArrived() async` (runs `register(deviceToken:)` for the inbox's token and logs the outcome), `func takeTappedHandle() -> String?`. Under UI testing the first two do nothing. Log category `push`; no line holds a token or a handle.
  - `AppRuntimeConfiguration.uiTestPushTapHandle: String?`: the text after `UITEST_PUSH_TAP=` in a launch argument, only while `isUITesting`.
  - On `AppDependencyContainer`: `let pushNotifications: PushNotificationsViewModel`; three new init parameters `pushDeviceRepository: PushDeviceRepository? = nil`, `pushSystem: PushDeviceSystem? = nil`, `pushEvents: PushEvents = .shared`. The repository is the injected one, else `UITestPushDeviceRepository` under UI testing, else `DefaultPushDeviceRepository(apiClient: PushDeviceAPIClient(client: transport, authorization: apiAuthorization))`; the system is the injected one, else `PushRegistrar(defaults: viewerDefaults)`; `accountKey` is `{ sessionStore.loadUserID().map(PushRegistrar.accountKey(forUserID:)) }`; `authViewModel.removePushDeviceOnSignOut` is set beside `stopSharingOnSignOut`.
  - `ContentView` gets `let pushNotifications: PushNotificationsViewModel` after `chat` (and `AppRootView` and the `#Preview` pass `container.pushNotifications`), and three tasks: (a) `.task(id: pushIsReady)` where `pushIsReady` is signed in, `scenePhase == .active`, `!isSplashShowing`, `!showingSignIn`, calling `mainScreenIsReady()`; (b) a task keyed on the inbox's token and `isSignedIn` calling `deviceTokenArrived()` when both are present; (c) a task keyed on the parked handle and "active, splash gone, no sign-in sheet, no delete-account sheet" that takes the handle and calls `router.openPublicProfile(handle:)`. Each key is a small private `Equatable` struct.

- [ ] **Step 1: Write the failing tests:**
  - `PushEventsTests`: `aTokenIsKept`, `anEmptyTokenIsIgnored`, `aTapIsTakenOnce`, `aNewerTapReplacesAnOlderOne`, `aTapParkedBeforeAnyoneLooksIsStillThere`.
  - `PushNotificationsViewModelTests` (a `FakePushDeviceSystem` and a recording repository from Task 8's doubles, `PushEvents()` of its own): `readyAsksTheUseCaseOnce` (an undecided system is asked once and a token requested); `underUITestingNothingTouchesIOSOrTheNetwork` (`isUITesting: true`: both methods leave every counter at zero); `aTokenFromTheDelegateIsPutOnceWithTheSystemsEnvironment` (the second `deviceTokenArrived()` makes no second put); `aDeniedPermissionRemovesTheStoredToken` (RF5); `takeTappedHandleReturnsItOnce` (RF4); `noLogLineHoldsTheTokenOrTheHandle`.
  - `AppDependencyContainerWiringTests`: `signOutRemovesThePhoneThroughTheInjectedRepository` (a container built with a recording repository, a system holding a registration and `pushEvents: PushEvents()`: `container.authViewModel.removePushDeviceOnSignOut` is set and its `execute(within:)` deletes that token); `underUITestingTheContainerUsesTheNoOpRepository` is not testable from a unit run, so the UI tests of Task 13 cover it.
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t11.log MaraudersTests/PushEventsTests MaraudersTests/PushNotificationsViewModelTests MaraudersTests/AppDependencyContainerWiringTests`. Expected: a build error naming `PushEvents`.
- [ ] **Step 3: Implement** the Interfaces. The view model reads `events.deviceToken` and calls the use case; the container builds one `RegisterPushDeviceUseCase` and one `UnregisterPushDeviceOnSignOutUseCase` over the same repository and system.
- [ ] **Step 4: Run green with the neighbours.** The same command plus `MaraudersTests/PresentationSourceRulesTests`. Expected: `verdict: PASS`.
- [ ] **Step 5: Checkpoint.** Lint, layers, only this task's files changed. The permission dialog and the banner are looked at in Task 15, not here.

---

### Task 12: The delegate, the capability and the alert text

**Files:**
- Create: `Marauders-ios/Marauders/App/AppDelegate.swift`, `MaraudersTests/AppDelegateTests.swift`, `MaraudersTests/PushAlertTextTests.swift`
- Modify: `App/MaraudersApp.swift` (`@UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate`), `Marauders/Marauders.entitlements` (adds `aps-environment` = `development`), `Resources/Localizable.xcstrings` (adds `push.follow.body`)

**Interfaces:**
- Consumes: `PushEvents`, `PushDeviceToken.hex`, `PushTapPayload.handle`, `AppRuntimeConfiguration.uiTestPushTapHandle`, `ClientKey.appMayRun()`.
- Produces: `final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate` with `init(events: PushEvents = .shared, isUITesting: Bool = AppRuntimeConfiguration.isUITesting, uiTestTapHandle: String? = AppRuntimeConfiguration.uiTestPushTapHandle)` and the plain `override init()` the adaptor needs; `static let foregroundPresentation: UNNotificationPresentationOptions` (`[.banner, .list]`, no sound); `func receiveTap(userInfo: [AnyHashable: Any])` (validates with `PushTapPayload` and parks the handle); `didFinishLaunchingWithOptions` (does nothing when `ClientKey.appMayRun()` is false; under UI testing only parks the validated stand-in handle, and never touches the notification center; otherwise sets the center's delegate so a cold-start tap is delivered), `didRegisterForRemoteNotificationsWithDeviceToken` (hands `PushDeviceToken.hex` to `events`, ignoring an empty token), `didFailToRegisterForRemoteNotificationsWithError` (logs `push: iOS could not register this phone`, never the error's text), `willPresent` and `didReceive`. The methods UserNotifications calls off the main actor are `nonisolated` and hop to the main actor.

- [ ] **Step 1: Write the failing tests:**
  - `AppDelegateTests`: `aTokenFromIOSBecomesLowercaseHexInTheInbox` (`Data([0xAB, 0x01])` gives `ab01`; a 100-byte token gives 200 characters); `anEmptyTokenIsIgnored`; `aTapWithAHandleParksIt` and, for RF4, `aTapWithNoHandleOrAHostileOneParksNothing` (missing key, a number, `javascript:alert(1)`, 200 characters); `underUITestingTheStandInTapIsParkedAndNothingElseIsTouched` (`isUITesting: true`, `uiTestTapHandle: "@traveler"` parks `@traveler`; `"javascript:alert(1)"` parks nothing; the center's delegate is not set); `foregroundPresentationHasABannerAndNoSound`.
  - `PushAlertTextTests`: for `en` and `th`, read the built bundle's `th.lproj` / `en.lproj` string for `push.follow.body` and format it with `@alice`: `@alice started following you` and `@alice เริ่มติดตามคุณ`; neither is the key itself.
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t12.log MaraudersTests/AppDelegateTests MaraudersTests/PushAlertTextTests`. Expected: a build error naming `AppDelegate`.
- [ ] **Step 3: Implement.** Write the catalog entry in the layout Xcode writes (`LocalizationCatalogTests` checks it): `extractionState` `manual`, `en` and `th` `stringUnit`s `translated`. Add the entitlement key. Attach the adaptor in `MaraudersApp`; nothing else in `MaraudersApp` changes.
- [ ] **Step 4: Run green with the catalog tests.** The same command plus `MaraudersTests/LocalizationCatalogTests MaraudersTests/StringCatalogAuditTests MaraudersTests/AppBundleLocalizationTests`. Expected: `verdict: PASS`. Then `plutil -p Marauders-ios/Marauders/Marauders.entitlements` lists exactly two keys, `aps-environment` = `development` and `com.apple.developer.applesignin`.
- [ ] **Step 5: Checkpoint.** Lint, layers, only this task's files changed. **Say in the report that this task is the one that can stop his Run on a device** until Push is enabled on the App ID, and that it stays in the worktree until he says to merge (spec, Rollout step 0).

---

### Task 13: UI tests in English and Thai

**Files:**
- Modify: `Marauders-ios/MaraudersUITests/MaraudersUITests.swift`, `MaraudersUITests/MaraudersThaiUITests.swift`

**Interfaces:**
- Consumes: the launch argument `UITEST_PUSH_TAP=<handle>` (Tasks 11 and 12), the existing `launchApp(extraArguments:)` helper and the identifiers `publicProfile.root`, `publicProfile.handle`, `publicProfile.close`, `feed.root`.

- [ ] **Step 1: Write the tests.** English: `testATappedFollowNoticeOpensTheFollowersProfile` (launch with `UITEST_PUSH_TAP=@traveler`, which the delegate parks at launch while the splash is still up, so this is also RF4's early tap; `publicProfile.root` appears and `publicProfile.handle` reads `@traveler`; after `publicProfile.close` the profile does not come back within 3 seconds; then the delete-account sheet is opened and cancelled (`openDeleteAccountSheet`, `deleteAccount.cancel`: that flips a fact the tap task is keyed on and restarts it) and the profile still does not come back within 3 seconds, so the tap was taken once: the first 3-second check alone cannot tell a kept handle from a taken one, because nothing restarts the tap task after the profile closes; added by the Task 13 implementer, proven by the mutation that keeps the handle); `testAHostileTapOpensNothing` (`UITEST_PUSH_TAP=javascript:alert(1)`: `feed.root` shows and `publicProfile.root` does not appear within 5 seconds); `testNoNotificationDialogShowsUnderUITests` (after launch, `XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.count` is 0 after 4 seconds). Thai (`MaraudersThaiUITests`, launched the way its neighbours are): `testATappedFollowNoticeOpensTheProfileInThai` (the profile sheet appears and a control that is Thai there, such as the Follow button, is read in Thai).
- [ ] **Step 2: Run them.** `bash …/run-checked.sh t13.log MaraudersUITests/MaraudersUITests/testATappedFollowNoticeOpensTheFollowersProfile MaraudersUITests/MaraudersUITests/testAHostileTapOpensNothing MaraudersUITests/MaraudersUITests/testNoNotificationDialogShowsUnderUITests MaraudersUITests/MaraudersThaiUITests/testATappedFollowNoticeOpensTheProfileInThai`. Expected: `verdict: PASS` with 4 XCTests. If a test fails because of timing, run it alone before reading it as real.
- [ ] **Step 3: Run the neighbours that open a profile:** `testFeedAvatarOpensPublicProfile`, `testMapClipAuthorOpensPublicProfile`, `testTheAvatarsPlusFollowsTheAuthorAndTheirProfileCanStopIt`. Expected: `verdict: PASS`.
- [ ] **Step 4: Checkpoint.** Lint, only this task's files changed.

---

### Task 14: Docs

**Files:**
- Create: `docs/adr/025-follow-push-notifications.md`
- Modify: `docs/adr/README.md` (one row), `ARCHITECTURE.md`, `README.md`, `backend/wrangler.toml` (comment only)

- [ ] **Step 1: Write ADR-025** in the shape of ADR-024: Status (built on the branch `follow-push`, nothing merged, migrated, deployed or pushed), Date, Scope, Context (ADR-014 declined push for chat; the 2026-11-27 assessment), Decision (the spec's seven approaches as decisions, the data, the sender, the follow route, the app parts, the strings, the 24-hour rule), Alternatives, Known limits (the spec's thirteen), Verification (filled in by Task 15 and the rollout) and the way back.
- [ ] **Step 2: The ADR index and the architecture.** `docs/adr/README.md` gets the 025 row. `ARCHITECTURE.md` (English): the two routes in the Worker's route table, the `push-device` row of the rate-limit table, the push path in the system overview (the follow route, `ctx.waitUntil`, APNs), the sign-out sequence (sharing, revoke, phone), the three new secrets, and the app's push parts. `README.md` (Thai): the same routes, the secrets and the layout rows. Touch only the lines this feature changes.
- [ ] **Step 3: `wrangler.toml`.** In the comment block that lists the Apple secrets add `APNS_TEAM_ID`, `APNS_KEY_ID` and `APNS_PRIVATE_KEY` with the rule that the key goes in through stdin (`wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXX.p8`) and that without all three, and `APPLE_CLIENT_ID`, the Worker sends nothing. `( cd backend && npm run test:scripts )` still passes (the staging parity test reads this file).
- [ ] **Step 4: Check.** Grep the docs for stale claims this feature makes false (for example "no push", "chat has no notifications") and fix only those lines; `git diff --stat` shows only the files above.
- [ ] **Step 5: Checkpoint.** Nothing staged.

---

### Task 15: The whole branch, and looked at on the simulator

**Files:** `.superpowers/follow-push-evidence/` only (untracked: screenshots, logs).

**Interfaces:** none.

- [ ] **Step 1: The Worker.** `( cd backend && npm test )` passes; `bash .superpowers/follow-push-proof/run-all.sh` exits 0 on the final code (rebuild the bundle first).
- [ ] **Step 2: The app.** `swift-format lint --strict -r Marauders MaraudersTests MaraudersUITests` prints nothing; `sh Scripts/check-layers.sh --strict` exits 0; the whole unit target passes with `N` above the baseline by exactly the new tests; a whole UI run (background, under `caffeinate`) passes except the one simulator-only red the memory notes name.
- [ ] **Step 3: The banner and the tap, by hand,** on `Marauders tests (Claude)`, signed in as the dev user, with `xcrun simctl push $SIM_UDID com.somsak.Marauders <payload.json>` where the payload is the spec's alert for `@traveler`: the banner in English, then with the simulator's language set to Thai in Thai (the strings come from the catalog); the tap opens `@traveler`'s profile with the app open and with the app closed (cold launch). Use the simulator control tool for the taps and keep screenshots in the evidence folder; ask before any screenshot of the owner's phone (none is needed).
- [ ] **Step 4: The permission and the token,** same simulator, a build signed in as the dev user: the iOS dialog shows once when the main screen is up and never again after an answer; with "Allow" the app asks iOS for a token. Record whether iOS 27.2's simulator hands the app a token at all (the spec leaves this unmeasured): the log line of the registration outcome shows it, with no token in the line. If no token comes, say so: the real send is then proved only on the owner's phone, with his word. Every build on this simulator talks to the production Worker (ADR-010) and the dev user is a production account: before the deploy the Worker has no device route, so the registration is refused (a 404 is expected), `register(deviceToken:)` logs a failure and nothing is written, and that is the expected result; once the Worker is deployed the same registration writes one row for the dev account, so look at registration only before the deploy, or with his word after it. Sign-out is covered by Task 10's tests.
- [ ] **Step 5: Report.** What passed with counts, what was looked at, what the simulator did about the token, the files changed (`git diff --stat main`), and the rollout list below. Nothing is committed.

---

## Rollout, each step the owner's own word (the spec's Rollout section, same numbers)

Not tasks, except step 1: the plan stops after Task 15 and waits.

0. He is told the entitlement can stop his device Run until Push is enabled on the App ID `com.somsak.Marauders` (Xcode, Signing & Capabilities, Try Again), and says to merge `follow-push` into `main` (`reference-merge-worktree-branch-into-main`).
1. The edge probe: Task 1, which runs first and needs his word.
2. The APNs key, which only he can make: he tells me the key id and the team id (neither is secret) and puts the file in himself with `wrangler secret put APNS_PRIVATE_KEY < AuthKey_XXXX.p8`; I give him the exact lines for it and for the two short secrets and never see the file.
3. Migration 030: `node scripts/migrate.mjs --env production --dry-run` first (masked as `reference-wrangler-login-expires` says), then for real.
4. Deploy the Worker; the live version is read from `wrangler deployments list` first and is the way back.
5. A real push from the Worker to the simulator's sandbox token, then, only if he agrees, to his iPhone. The follow that causes it is made by a second dev account (`MARAUDERS_DEV_LOGIN_LABEL`) following the simulator's dev account: two production test accounts and one follow row, which I name to him first and never delete.
6. `main` is pushed; he presses Build Now for TestFlight.
