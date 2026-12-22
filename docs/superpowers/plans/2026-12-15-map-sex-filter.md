# Map sex filter and sex on the profile: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** built and checked on 2026-12-15 (executed task by task, subagent-driven, each task reviewed, then one whole-branch review); committed as `cb9149d`, merged into `main` as `64b469a` (`--no-ff`) and pushed to origin and deployed on 2026-12-15 (migration 029 applied to production, then the Worker `8e4f042d`, label `64b469a`, rollback `f0ad8ae6`). Next, the owner's call: a TestFlight build (his Build Now in Jenkins, which builds what is pushed).

**Goal:** A signed-in person can pick Male, Female or Other on their own profile and take it off again; everyone who opens a profile sees it; the Map tab can show only the friends of one sex.

**Architecture:** The Worker gets one nullable column, `app_users.sex` (migration 029), carried by `PATCH /v1/users/me`, `GET /v1/users/me`, `GET /v1/users/{handle}` and every item of `GET /v1/users/me/friend-locations`. The app copies the save path of the "Ready for sex" switch (use case, repository, API client, view model, view) for a three-way value that can be empty, and filters the friend pins it already has inside the Map view, with no new request.

**Tech Stack:** TypeScript on Cloudflare Workers with `@neondatabase/serverless` (tagged-template SQL), `node:test` with the fake driver `backend/test/fakes/neon.ts`, PGlite 0.6.3 (offline npm cache) for the proof; Swift 6.0 / SwiftUI on iOS 27 (`@Observable` view models, Swift Testing, XCTest UI tests, a String Catalog in English and Thai).

**Spec:** `docs/superpowers/specs/2026-12-15-map-sex-filter-design.md` (approved by the owner on 2026-12-15: "ข) ชาย/หญิง/อื่น ๆ" for which sex, "2 โชว์ในโปรไฟล์ด้วย" for who sees it).

## Global Constraints

- Sex codes are exactly `male`, `female`, `other`; empty is `null`; "Prefer not to say" clears it. Nobody has a sex until they pick one: every existing account stays empty.
- Migration `backend/sql/029_app_users_sex.sql`: `sex TEXT`, nullable, `CHECK (sex IS NULL OR sex IN ('male', 'female', 'other'))`, re-runnable (the column `IF NOT EXISTS`, the check dropped and added again). 028 is the newest today.
- `PATCH /v1/users/me` takes `sex` with `handle` and `readyForSex`: a missing key changes nothing, `null` clears, any other value or type is a 400 whose message never repeats the value. It stays ONE `UPDATE` and answers `handle`, `readyForSex` and `sex`.
- `GET /v1/users/me`, `GET /v1/users/{handle}` (guests too) and every item of `friend-locations` carry `sex`: a code or `null`.
- The filter runs in the app over the pins it has, not in the Worker. One menu, one choice: All, Male, Female, Other. `sexFilter` lives in `MapViewModel` and is All at every launch (not remembered). A friend with no sex matches only All.
- Not in this work: the relationship status (stays removed), a filter by the "Ready for sex" status, a prompt that asks people to set a sex, clip pins or the country filter on the Map (`showsMapClips` stays as it is), several choices at once, an age gate.
- New English strings, exactly these 11, each with a Thai text in `Marauders-ios/Marauders/Resources/Localizable.xcstrings`, written in the layout Xcode writes (checked by `LocalizationCatalogTests`): "Sex", "Add sex", "Male", "Female", "Other", "Prefer not to say", "Everyone who opens your profile can see your sex.", "Couldn't update sex", "All", "Filter by sex", "No friends match this filter". "Not set" exists and is reused. "Everyone who opens your profile can see this." is NOT reused: its Thai says "สถานะ". The Thai texts in this plan are proposals; the owner reviews them.
- No log line, in the app or in the Worker, ever says which sex.
- No new build setting, key, entitlement or dependency (the owner's Run must keep working). `Scripts/check-layers.sh --strict` and `swift-format lint --strict` stay clean.
- Swift tests run on the builder's own iOS 27.2 simulator (`SIM_UDID`), never on the phone, from the scratch mirror (`.superpowers/test-scripts/`), so the owner's checkout is never built under him.
- No commit, push or deploy without the owner's own words naming it: each task ends with a checkpoint, not a commit. Stage by explicit path, never `git add -A`; `.superpowers/` and `docs/superpowers/` stay untracked.
- Deploy order, the owner's call later and not part of this plan: migration 029, then the Worker, then TestFlight. Every statement that names `sex` answers 500 until 029 has run: both profile reads, every PATCH (even a handle-only one) and friend-locations.
- Docs: `ARCHITECTURE.md` is English, `README.md` is Thai. Touch only the rows and sentences this feature changes.

## Review Focus

1. A friend with no sex (every existing account) shows under All and under no other choice; the pill "No friends match this filter" shows only when friends exist and none match (with no friend at all, the old pill "No mutual followers are sharing their location yet" stays).
2. A sex code the app does not know (a future value, a wrong case, an empty string) reads as no sex: it never fails a profile or a friend list and never drops a pin.
3. `PATCH`: `null` clears; a missing key changes nothing (a status or handle save leaves the sex alone); a wrong value or type is a 400 that never repeats it; a taken handle leaves the sex as it was.
4. Every place that rebuilds a profile keeps the sex: the own profile's five rebuilds, the public profile's `apply`, the API client's two mappings, the UI-test stand-ins.
5. Saves in flight: a second sex change while one is out is refused; a failure puts the old value back; a sex save and a status save out together keep both; a session change mid-save leaves the next session's profile and message alone.

## File structure

Created (the modified files are listed under their task):

| File | Responsibility |
|---|---|
| `backend/sql/029_app_users_sex.sql` | the column and its check |
| `backend/test/sex.test.ts`, `backend/scripts/test-sex.mjs` | the Worker tests of the sex; `npm run test:sex` |
| `.superpowers/sex-proof/` (untracked) | the proof on a real PostgreSQL engine (PGlite) |
| `Marauders-ios/Marauders/Domain/Entities/ProfileSex.swift` | the value, and the one place where an unknown code becomes "no sex" |
| `Marauders-ios/Marauders/Domain/UseCases/SetSexUseCase.swift` | the save |
| `Marauders-ios/Marauders/Presentation/Profile/ProfileSex+Title.swift` | the localized title of each choice, shared by the profile, the public profile and the Map |
| `Marauders-ios/Marauders/Presentation/Map/FriendSexFilter.swift` | the pure filter over the friend pins |
| `Marauders-ios/MaraudersTests/FriendSexFilterTests.swift` | its tests |

## How the Swift tests are run (used by Tasks 4 to 7)

Once, before Task 4: make a simulator of my own, `xcrun simctl create "Marauders tests (Claude)" com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-27-2` (it prints the udid), boot it with `xcrun simctl boot <udid>`, and `export SCRATCH=<this session's scratchpad> SIM_UDID=<udid>`. If `$SCRATCH/SourcePackages` is missing, `cp -cR` the newest `~/Library/Developer/Xcode/DerivedData/Marauders-*/SourcePackages` there. Then run the whole unit target once on the untouched tree (`bash …/run-checked.sh base.log MaraudersTests`) and note the `Test run with <N> tests` count: it is the baseline Task 7 compares with (and it proves the harness works before any change). Each run is then:

```bash
bash /Users/tiscomacnb2486/Desktop/Marauders/.superpowers/test-scripts/run-checked.sh <log> MaraudersTests/<Suite> MaraudersUITests/MaraudersUITests/<test>
```

Write every `-only-testing` id out as its own argument (a filter that matches nothing still says TEST SUCCEEDED; the script's verdict refuses that). The last line it prints is the verdict; a pass reads `verdict: PASS, exit=0, ** TEST SUCCEEDED **, Swift Testing <N> tests, XCTest <M> tests` with the counts you expect. A lone red in a WHOLE unit run that is `AuthViewModelAccountDeletionTests.itMakesNoCallToTheWorker` or a test that only polls `AppLogStore` is a known load effect: run the target again before calling it a regression. `xcrun simctl delete <udid>` at the end of Task 7.

---

### Task 1: The sex on the account (migration 029 and the three profile routes)

**Files:**
- Create: `backend/sql/029_app_users_sex.sql`
- Create: `backend/test/sex.test.ts`, `backend/scripts/test-sex.mjs`
- Modify: `backend/src/validation.ts`, `backend/src/db/users.ts`, `backend/src/routes/publicProfile.ts`, `backend/src/routes/userProfile.ts` (its comment only)
- Modify: `backend/package.json` (script `test:sex`, appended to the `test` chain after `npm run test:ready-for-sex`)
- Modify: `backend/test/readyForSex.test.ts`, `backend/test/scripts/migrations.test.mjs`
- Modify (docs): `ARCHITECTURE.md`, `README.md`

**Interfaces:**
- Produces, in `validation.ts`: `export const SEX_VALUES = ["male", "female", "other"] as const`, `export type Sex = (typeof SEX_VALUES)[number]`, and `ProfileUpdate.sex?: Sex | null` (a key that is there means "change it"; `null` clears).
- Produces, in `db/users.ts`: `updateUserProfile(databaseUrl, userId, update): Promise<{ handle: string; readyForSex: boolean; sex: Sex | null }>`; `UserProfileJson.sex: Sex | null`; `PublicAccountJson.sex: Sex | null`.
- Produces on the wire: the key `sex` (`"male" | "female" | "other" | null`) in the answers of `PATCH /v1/users/me`, `GET /v1/users/me` and `GET /v1/users/{handle}`.

- [ ] **Step 1: Write the failing Worker tests.** Create `backend/test/sex.test.ts` with the helper block of `backend/test/readyForSex.test.ts` (its first 90 lines: `tokenFor`, `call`, `patch`, `script`, `statement`, `folded`, `databaseError`, `meRow`, `accountRow`; a throwaway signing secret of the same length; `meRow` and `accountRow` default to `sex: null`; `script`'s default `updateRow` is `{ handle: "@mara", ready_for_sex: false, sex: null }`). The `UPDATE`'s values are `[handleFlag, handle, readyFlag, ready, sexFlag, sex, ME]`. Tests, in two `describe` blocks:

  `PATCH /v1/users/me: sex`
  1. *saves a sex and answers it with the handle and the status*: `script({ updateRow: { handle: "@mara", ready_for_sex: false, sex: "female" } })`, `patch({ sex: "female" })` is 200 with `cache-control: private, max-age=0, no-store` and body `{ handle: "@mara", readyForSex: false, sex: "female" }`; the UPDATE's text matches `/RETURNING handle, ready_for_sex, sex/` and its values equal `[false, null, false, null, true, "female", ME]`.
  2. *takes each of the three codes*: for `male`, `female`, `other` the answer is 200 and `values[5]` is that code.
  3. *takes it off with null, which is not the same as leaving it out*: `patch({ sex: null })` is 200 with `sex: null` and values `[false, null, false, null, true, null, ME]`; `patch({ readyForSex: true })` has values `[false, null, true, true, false, null, ME]` (the sex flag is false).
  4. *saves the handle, the status and the sex in one statement*: `patch({ handle: " Mara_X ", readyForSex: true, sex: "other" })` runs exactly one UPDATE with values `[true, "@mara_x", true, true, true, "other", ME]`.
  5. *changes nothing for a value that is not a code, and never repeats it*: each of `{sex:"Female"}`, `{sex:"FEMALE"}`, `{sex:" female"}`, `{sex:"man"}`, `{sex:""}`, `{sex:"robot"}`, `{sex:0}`, `{sex:1}`, `{sex:false}`, `{sex:true}`, `{sex:[]}`, `{sex:["female"]}`, `{sex:{}}`, `{handle:"@fine", sex:"robot"}` is a 400, the JSON answer does not match `/robot/`, and `queries.length` is 0.
  6. *needs a signed-in user*: no token and a bad token are 401, no statement runs.
  7. *answers 500 when the database fails, without its detail*: `updateError: databaseError("42703")` (the column that a Worker deployed before 029 would miss) gives 500 `{ error: "failed to update profile" }` and no `secret-detail` in the text.

  `GET /v1/users/me and GET /v1/users/:handle: sex`
  8. *shows the signed-in user's own sex*: `meRows: [meRow({ sex: "female" })]` gives `sex === "female"`, and the SELECT matches `/u\.sex,/`.
  9. *answers null for a user who never picked one*: the key `sex` is in the body and is `null`.
  10. *shows another account's sex on its public profile, to a guest too*: `accountRows: [accountRow({ sex: "male" })]`, no token, 200, `sex === "male"`, and the SELECT matches `/u\.sex,/`.
  11. *answers null on a public profile where nobody picked one*: the key is there and is `null`.

  Create `backend/scripts/test-sex.mjs` as a copy of `backend/scripts/test-ready-for-sex.mjs` with the test file `sex.test.ts`, the output name `sex.test.mjs`, the temp prefix `marauders-sex-` and the comment lines naming the sex. In `backend/package.json` add `"test:sex": "node scripts/test-sex.mjs"` and append `&& npm run test:sex` after `npm run test:ready-for-sex` in the `test` chain. In `backend/test/scripts/migrations.test.mjs` add `"029_app_users_sex.sql"` to `REAL_NAMES` and a trailing `3` to `REAL_STATEMENT_COUNTS` (029 has three statements), and say so in the comment above the counts.

- [ ] **Step 2: Change the existing expectations that the new statement breaks.** In `backend/test/readyForSex.test.ts` eight assertions spell the UPDATE or its answer, and they must now say the new shape (so they are red before the code and green after): the three answers `{ handle, readyForSex }` gain `sex: null`; the `RETURNING` pattern becomes `/RETURNING handle, ready_for_sex, sex/`; the four value lists gain `false, null` before `ME` (for example `[false, null, true, true, ME]` becomes `[false, null, true, true, false, null, ME]`).

- [ ] **Step 3: Run them red.** `cd backend && npm run test:sex && npm run test:ready-for-sex`. Expected: failures in the new tests (a 200 where a 400 is expected, missing `sex` keys) and in the eight changed assertions; `npm run test:scripts` fails on the missing 029 file.

- [ ] **Step 4: Write the migration.** `backend/sql/029_app_users_sex.sql`, with a comment on top that says what 027's does (who sees it, null until its owner picks, null again when they take it off, re-runnable) and these three statements:

  ```sql
  ALTER TABLE app_users ADD COLUMN IF NOT EXISTS sex TEXT;
  ALTER TABLE app_users DROP CONSTRAINT IF EXISTS app_users_sex_check;
  ALTER TABLE app_users ADD CONSTRAINT app_users_sex_check CHECK (sex IS NULL OR sex IN ('male', 'female', 'other'));
  ```

- [ ] **Step 5: Implement the Worker side.**
  - `validation.ts`: `SEX_VALUES`, `Sex`, `ProfileUpdate.sex?: Sex | null`. In `parseProfileUpdate`, a `sex` key that is not `undefined` is accepted when it is `null` or one of `SEX_VALUES` (an exact string match) and sets `update.sex`; anything else throws `FeedValidationError("sex must be male, female, other or null")`, which never echoes the value. A body of only `{ "sex": null }` counts as a change (the "nothing to update" check counts the key). Update the doc comment above it.
  - `db/users.ts`: `updateUserProfile`'s UPDATE gains `sex = CASE WHEN ${update.sex !== undefined} THEN ${update.sex ?? null} ELSE sex END` after the status line and `RETURNING handle, ready_for_sex, sex`; it answers `sex: row.sex ?? null` (cast to `Sex | null`: the CHECK keeps the column to the three codes). `UserProfileRow`, `UserProfileJson`, `PublicAccountJson` and the public row type gain `sex`; both SELECTs gain `u.sex,` right after `u.ready_for_sex,`; both mappers carry `sex: row.sex ?? null`. Update the doc comment of `updateUserProfile` ("answers the three fields").
  - `routes/publicProfile.ts`: `sex: account.sex,` after `readyForSex`. `routes/userProfile.ts`: the comment of `handleUserProfileUpdate` names the sex (`GET` already spreads the profile, so it carries the key).

- [ ] **Step 6: Run them green.** `cd backend && npm run typecheck && npm run test:sex && npm run test:ready-for-sex && npm run test:scripts`. Expected: every command ends with `# fail 0` (typecheck prints nothing).

- [ ] **Step 7: Docs.** `ARCHITECTURE.md`: the rows of `GET /v1/users/me`, `PATCH /v1/users/me` (its body is now `{ handle?, readyForSex?, sex? }` and its answer carries the three) and `GET /v1/users/{handle}` name `sex`; the migrations line reads `001`…`029`; the `app_users` row adds `sex` (029) with its check; the Worker test list names `npm run test:sex`. `README.md` (Thai): the same three route rows, `001–029` in both places it appears, and a row for `npm run test:sex` in the tests table.

- [ ] **Step 8: Checkpoint.** `git status --short` lists only this task's files, nothing staged. Do not commit.

---

### Task 2: The friend pins carry the sex

**Files:**
- Modify: `backend/src/routes/friendLocations.ts`, `backend/test/friendLocations.test.ts`
- Modify: `backend/test/scripts/migrations.test.mjs` (the text pin for 029, carried over from Task 1's review, Step 6)
- Modify (docs): `ARCHITECTURE.md`, `README.md`

**Interfaces:**
- Consumes: the `sex` column from Task 1.
- Produces on the wire: each item of `GET /v1/users/me/friend-locations` is `{ handle, avatarURL, latitude, longitude, locationUpdatedAt, sex }` with `sex` a code or `null`. The block rule, the mutual-follow rule, the limit and the order do not change.

- [ ] **Step 1: Write the failing tests** in `backend/test/friendLocations.test.ts`. `friendRow()` gains `sex: null` by default. In *lists where the mutual followers who share are, newest first*, make Alice's row `sex: "female"`; her expected item gains `sex: "female"` and Bob's `sex: null`. In *asks only for accounts that follow the viewer back…*, after the existing `doesNotMatch(selected, /\bid\b/)` add `assert.match(selected, /\bu\.sex\b/)` (the select list names the sex and still no id). New test *sends each pin's sex as a code or null and nothing more*: rows with `sex` `"male"`, `"female"`, `"other"` and `null` answer exactly those, and every item's keys are `["handle", "avatarURL", "latitude", "longitude", "locationUpdatedAt", "sex"]`.

- [ ] **Step 2: Run red.** `cd backend && npm run test:follows` (its script, `scripts/test-follows.mjs`, is the one that runs `friendLocations.test.ts`). Expected: the three changed or new tests fail.

- [ ] **Step 3: Implement.** `FriendRow` gains `sex: string | null`; the SELECT list becomes `u.handle, u.avatar_url, u.latitude, u.longitude, u.location_updated_at, u.sex`; each item gains `sex: row.sex ?? null`; the doc comment of `handleFriendLocations` says the pins carry the sex.

- [ ] **Step 4: Run green.** `npm run test:follows`, then `npm run typecheck`, then `npm run test:moderation` (its `people.test.ts` also calls this route). Expected: `# fail 0` each.

- [ ] **Step 5: Docs.** `ARCHITECTURE.md`: the `friend-locations` row lists `sex` in its items. `README.md`: the same row. `ARCHITECTURE.md` also gets a row for 029 in its "Right after a deploy…" table (rows for 024 to 028 are there; model it on the 027 row, about line 891): `GET /v1/users/me`, `GET /v1/users/{handle}`, every `PATCH /v1/users/me` and `friend-locations` answer 500 until `npm run db:migrate` has run 029, and `--dry-run` lists it as `pending:`. This row could not be written in Task 1: it names `friend-locations`, which only this task makes depend on the column. (Added after Task 1's review.)

- [ ] **Step 6: Pin the text of 029** (added after Task 1's review: 026, 027 and 028 each have one, and nothing else guards "nullable, no default", the three codes in the CHECK or the drop-then-add order). In `backend/test/scripts/migrations.test.mjs`, right after the 028 pin and modeled on it (about lines 266 to 288): a test that `statementsFromSql` of `029_app_users_sex.sql` deep-equals the three exact statements of Task 1 Step 4 (the comment-free text), and the same "only its own DROP" `doesNotMatch` the 028 pin has. Run `npm run test:scripts` (expected `# fail 0`), then show the pin is not vacuous: run it once against a scratch copy of `backend/` (never the repository's file) whose 029 has the CHECK changed, and say in the report that it went red.

- [ ] **Step 7: Checkpoint.** Only this task's files changed; do not commit.

---

### Task 3: Prove migration 029 and the changed statements on a real PostgreSQL engine

**Files:**
- Create (untracked, never committed): `.superpowers/sex-proof/` (`db.mjs`, `neon-shim.js`, `bundle-route.mjs` copied from `.superpowers/ranked-feed-proof/`, plus `sex-proof.mjs` and `README.md`)

**Interfaces:**
- Consumes: migrations `backend/sql/001`…`029`, the real router `backend/src/index.ts` (bundled with the Neon shim by `bundle-route.mjs`), Tasks 1 and 2.
- Produces: `.superpowers/sex-proof/proof-final.out` with the result, for the owner's deploy decision.

- [ ] **Step 1: Install PGlite offline.** Read `.superpowers/ranked-feed-proof/README.md` and the memory note `reference-pglite-proof-harness`. Into a NEW EMPTY directory: `npm install --offline --ignore-scripts --no-audit --no-fund --prefix <dir> @electric-sql/pglite@0.6.3`, then `export PGLITE_PKG=<dir>/node_modules/@electric-sql/pglite`. If the cache is gone, STOP and ask the owner before a 27 MB download.

- [ ] **Step 2: Write `sex-proof.mjs`** with these checks, each printing PASS or FAIL, using real `Request`s signed with the Worker's own `signAccessToken`:
  - P1 029 applies on an engine that holds 001 to 028, and its SQL run a second time raises no error.
  - P2 an account created before 029 reads `sex` as NULL afterwards.
  - P3 the CHECK takes `male`, `female`, `other` and NULL and refuses `Female`, `FEMALE`, ` female`, `man` and the empty string.
  - P4 through the real router: `PATCH {sex:"female"}` answers 200 and the row holds it; `{sex:null}` clears it; `{readyForSex:true}` alone leaves it; `{handle, readyForSex, sex}` is one statement; a taken handle answers 409 and leaves the sex as it was.
  - P5 `GET /v1/users/me`, `GET /v1/users/@alice` (no token) and `friend-locations` (two mutual followers who share, one `female`, one with none; a blocked pair stays out) answer the stored values.
  - P6 on an engine with only 001 to 028: the P4 and P5 requests, and a handle-only `PATCH`, answer 500 (the order trap: migration first).

- [ ] **Step 3: Run it.** `node sex-proof.mjs | tee proof-final.out` with the harness folder as the working directory. Expected: every check PASS, and the P6 requests 500.

- [ ] **Step 4: Report** what the proof covered and what it did not: Neon itself is not PGlite (its Postgres version is unknown here), so the owner's deploy still ends with read-only smoke requests.

- [ ] **Step 5: Checkpoint.** Nothing in the repository changed (`git status --short` shows only Tasks 1 and 2 files).

---

### Task 4: The sex in the app's data layer

**Files:**
- Create: `Marauders-ios/Marauders/Domain/Entities/ProfileSex.swift`, `Marauders-ios/Marauders/Domain/UseCases/SetSexUseCase.swift`
- Modify: `Marauders/Domain/Entities/UserProfile.swift`, `PublicUserProfile.swift`, `FriendLocation.swift`; `Marauders/Domain/Repositories/UserProfileRepository.swift`; `Marauders/Data/Repositories/DefaultUserProfileRepository.swift`; `Marauders/Data/API/UserProfileAPIClient.swift`, `LocationSharingAPIClient.swift`; `Marauders/Data/Repositories/UITestUserProfileRepository.swift`, `UITestLocationSharingRepository.swift`
- Modify (tests): `MaraudersTests/Support/TestDoubles.swift` (`StubUserProfileRepository`), `MaraudersTests/ProfileViewModelTests.swift` (the private `GatedProfileRepository`), `MaraudersTests/PublicProfileViewModelTests.swift` (the private `OverlappingProfileRepository`), `MaraudersTests/UserProfileAPIClientTests.swift`, `MaraudersTests/LocationSharingAPIClientTests.swift`
- Modify (docs): `ARCHITECTURE.md` (the API table)

**Interfaces:**
- Consumes: the wire shape of Tasks 1 and 2.
- Produces:
  - `enum ProfileSex: String, CaseIterable, Equatable, Hashable, Sendable { case male, female, other }` with `static func decoded(_ code: String?) -> ProfileSex?` (`nil` for `nil` and for any code that is not exactly one of the three). Declare it like `FollowListKind`; if the compiler objects to main-actor isolation, add `nonisolated` as `ReportReason` has.
  - `UserProfile.sex: ProfileSex?` and `PublicUserProfile.sex: ProfileSex?`, a last init parameter `sex: ProfileSex? = nil`.
  - `FriendLocation.sex: ProfileSex?` with an explicit `nonisolated init(handle: String, avatarURL: URL?, latitude: Double, longitude: Double, updatedAt: Date?, sex: ProfileSex? = nil)` so every existing call site compiles unchanged.
  - `UserProfileRepository.setSex(_ sex: ProfileSex?) async throws -> ProfileSex?` ("what the Worker has afterwards"); `UserProfileAPIClient.setSex(_:)` (PATCH `/v1/users/me`, body `{"sex": "<code>"}` or `{"sex": null}`, the same errors as `setReadyForSex`, the log line `PATCH <host>/v1/users/me (sex)` and never the value); `struct SetSexUseCase { init(repository: UserProfileRepository); func execute(_ sex: ProfileSex?) async throws -> ProfileSex? }`.
  - `StubUserProfileRepository.setSexResult: Result<ProfileSex?, Error>?` (without one, the answer is what was asked) and `private(set) var requestedSexes: [ProfileSex?]`.

- [ ] **Step 1: Write the failing tests.** In `UserProfileAPIClientTests.swift`, a `// MARK: - Sex` section (helpers `scripted`, `sentBody(of:)`, `Self.authorization` are there):
  - `fetchProfileDecodesTheSex`: `{"handle":"@me","sex":"female","videoCount":0,"videos":[]}` gives `profile.sex == .female`.
  - `aProfileWithoutASexOrWithACodeTheAppDoesNotKnowHasNone`: for the payloads with no `sex` key, `"sex":null`, `"sex":"nonbinary"`, `"sex":"Female"`, `"sex":""`, `profile.sex == nil` and the profile still decodes.
  - `aPublicProfileDecodesTheSexAndReadsAnUnknownCodeAsNone`: `"male"` gives `.male`, `"x"` gives `nil`.
  - `setSexSendsOnlyTheSexAndAnswersTheSavedOne`: answer `{"handle":"@me","readyForSex":false,"sex":"female"}`; `setSex(.female)` returns `.female`; the request is a PATCH to a path ending `/v1/users/me` with `Authorization: Bearer test-token` and `Content-Type: application/json`; the sent body has one key, `sent["sex"] as? String == "female"`.
  - `setSexSendsANullToTakeItOff`: answer `"sex":null`; `setSex(nil)` returns `nil`; `sent.count == 1` and `sent["sex"] is NSNull`.
  - `setSexThrowsWhenUnauthenticated`, `setSexMapsAnExpiredSession`, `setSexMapsAnyOtherFailureToItsStatus`: the three failure tests of `setReadyForSex`, once more for `setSex`; the third includes status 400 (what a Worker without sex answers to a body it has nothing to do with).
  In `LocationSharingAPIClientTests.swift`: `aFriendCarriesTheirSexAndAnUnknownCodeNeverDropsAPin`: four items with `"sex":"female"`, `"sex":null`, no key, `"sex":"nonbinary"` give four friends whose `sex` are `[.female, nil, nil, nil]`.

- [ ] **Step 2: Run the build red.** `bash …/run-checked.sh t4.log MaraudersTests/UserProfileAPIClientTests MaraudersTests/LocationSharingAPIClientTests`. Expected: a build error naming `ProfileSex` (a missing type is this language's red).

- [ ] **Step 3: Implement the types and the save path** as listed under Interfaces, plus: `UserProfileAPIClient.Response` and `PublicResponse` gain `let sex: String?` and map it with `ProfileSex.decoded(sex)`; `LocationSharingAPIClient.FriendLocationsResponse.Item` gains `let sex: String?` and passes `ProfileSex.decoded(sex)` to `FriendLocation`; `DefaultUserProfileRepository.setSex` forwards to the client; the three other conformers are `StubUserProfileRepository` (record in `requestedSexes`, return `setSexResult` or the asked value, as `setReadyForSex` does), `GatedProfileRepository` (`try await answered { try await base.setSex(sex) }`) and `OverlappingProfileRepository` (`{ sex }`).

- [ ] **Step 4: Update the UI-test stand-ins.** `UITestUserProfileRepository`: `private var sex: ProfileSex?` (the viewer's own, nil until set); `fetchProfile` passes `sex: sex`; `fetchPublicProfile` passes `sex: isViewer ? sex : (UserHandle.normalized(handle) == UserHandle.normalized("@traveler") ? .female : nil)` (the fixture author is Female, nobody else has one); `setSex` stores and returns it. `UITestLocationSharingRepository`: the friend `@traveler` is built with `sex: .female`, so the pin and the profile agree.

- [ ] **Step 5: Run green.** `bash …/run-checked.sh t4.log MaraudersTests/UserProfileAPIClientTests MaraudersTests/LocationSharingAPIClientTests MaraudersTests/ProfileViewModelTests MaraudersTests/PublicProfileViewModelTests MaraudersTests/FriendLocationsViewModelTests MaraudersTests/AppDependencyContainerWiringTests`. Expected: `verdict: PASS` with the new tests counted and nothing red (the view-model suites prove the doubles still compile and behave).

- [ ] **Step 6: Docs.** `ARCHITECTURE.md` API table: the `PATCH /v1/users/me` row says the client also sends `{ sex }` (a code, or `null` to clear) and reads `sex` from the answer; the `GET /v1/users/me`, `GET /v1/users/{handle}` and `friend-locations` rows say an unknown or missing `sex` reads as none.

- [ ] **Step 7: Checkpoint.** `swift-format lint --strict -r Marauders MaraudersTests MaraudersUITests` (from `Marauders-ios/`) prints nothing; `Scripts/check-layers.sh --strict` exits 0; only this task's files changed; do not commit.

---

### Task 5: Pick a sex on the own profile, read it on every profile

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Profile/ProfileSex+Title.swift`
- Modify: `Marauders/Presentation/Profile/ProfileViewModel.swift`, `ProfileView.swift`, `PublicProfileViewModel.swift`, `PublicProfileScreen.swift`; `Marauders/Composition/AppDependencyContainer.swift`; `Marauders/Resources/Localizable.xcstrings`
- Modify (tests): `MaraudersTests/ProfileViewModelTests.swift`, `MaraudersTests/PublicProfileViewModelTests.swift`, `MaraudersUITests/MaraudersUITests.swift`
- Modify (docs): `ARCHITECTURE.md`, `README.md`

**Interfaces:**
- Consumes: everything Task 4 produced.
- Produces:
  - `extension ProfileSex { var title: LocalizedStringKey }` (a switch over literals: "Male", "Female", "Other"), for Tasks 5 and 6.
  - `ProfileViewModel`: `private(set) var sexErrorMessage: String?`, `private(set) var isUpdatingSex = false`, `func clearSexError()`, `@discardableResult func setSex(_ sex: ProfileSex?) async -> Bool`, and a new last init parameter `setSex: SetSexUseCase`.
  - Accessibility identifiers: `profile.sex` (the menu's button; label "Sex", value the choice's title or "Not set"), `profile.sex.male`, `profile.sex.female`, `profile.sex.other`, `profile.sex.clear` (only while a sex is set), `publicProfile.sex`.

- [ ] **Step 1: Write the failing view-model tests** in a `// MARK: - Sex` section of `ProfileViewModelTests.swift`, each the twin of the "Ready for sex" test named beside it (same `makeSUT`, `ProfileRequestGate` and `endSessionWhileOut` helpers; `makeSUT` passes `setSex: SetSexUseCase(repository: served)`):
  1. `choosingASexShowsItAtOnceAndKeepsWhatTheWorkerAnswers` (turningItOn…): while held, `profile?.sex == .female` and `isUpdatingSex`; after release `repository.requestedSexes == [.female]`, no message, `!isUpdatingSex`.
  2. `takingTheSexOffSavesNilAndShowsNone` (turningItOff…): from `.male`, `setSex(nil)` gives `requestedSexes == [nil]` and `profile?.sex == nil`.
  3. `theSexShownIsWhatTheWorkerAnswers`: `setSexResult = .success(.other)` after asking for `.female` shows `.other`.
  4. `savingASexKeepsEverythingElseOnTheProfile`: the loaded profile (country, avatar, coordinates, clip, counts, `readyForSex: true`) equals itself with only `sex: .female` added.
  5. `aHandleAvatarClipFollowOrStatusChangeKeepsTheSex`: a profile with `sex: .female` still has it after `updateHandle`, `updateAvatar`, `delete`, `applyFollowingCount` and `setReadyForSex(true)`.
  6. `aFailedSexSaveGoesBackAndSurfacesAMessage`: from nil asking `.female`, and from `.male` asking nil, the old value is back, `sexErrorMessage == "feed failed"`, `!isUpdatingSex`, and `clearSexError()` empties the message.
  7. `aSecondSexChangeIsRefusedWhileOneIsStillOut`.
  8. `nothingIsSavedBeforeTheProfileHasLoadedForTheSex`.
  9. `resetClearsTheSexMessageAndFreesTheChipWhileASaveOfTheEndedSessionIsStillOut`.
  10. `aSexSavedAfterTheSessionEndedLeavesTheNextProfileAlone`, and 11. `aSexThatFailsAfterTheSessionEndedLeavesTheNextProfileAndNoMessageBehind`.
  12. `aSexSaveAndAStatusSaveInFlightTogetherKeepBoth`: hold the sex save at the gate, run `setReadyForSex(true)` to its end, release; the profile has `sex == .female` and `readyForSex == true`.
  In `PublicProfileViewModelTests.swift`, `applyingAHiddenClipKeepsTheSex` (the twin of the test there that checks `apply(_:)` keeps `readyForSex`).

- [ ] **Step 2: Write the failing UI tests** in `MaraudersUITests.swift`, next to the two "Ready for sex" ones:

  ```swift
  /// "Sex" is a menu under the country: "Not set" until the person picks, a pick shows at once, and "Prefer not to say" takes it off.
  @MainActor
  func testProfileLetsTheUserPickASexAndTakeItOff() throws {
      let app = launchApp()
      let profileTab = app.tabBars.buttons["Profile"]
      XCTAssertTrue(profileTab.waitForExistence(timeout: 15))
      profileTab.tap()
      let sex = app.buttons["profile.sex"]
      XCTAssertTrue(sex.waitForExistence(timeout: 15), app.debugDescription)
      XCTAssertEqual(sex.label, "Sex")
      XCTAssertEqual(sex.value as? String, "Not set")
      chooseFromMore(app, button: "profile.sex", identifier: "profile.sex.female", label: "Female")
      XCTAssertTrue(waitUntilValue(sex, is: "Female"), app.debugDescription)
      chooseFromMore(app, button: "profile.sex", identifier: "profile.sex.clear", label: "Prefer not to say")
      XCTAssertTrue(waitUntilValue(sex, is: "Not set"), app.debugDescription)
  }

  /// Another person's profile says their sex under the country (the stand-in makes the fixture clip's author, @traveler, Female).
  @MainActor
  func testAPublicProfileShowsTheSexOfAPerson() throws {
      let app = launchApp()
      openTravelersProfile(app)
      let sex = app.staticTexts["publicProfile.sex"]
      XCTAssertTrue(sex.waitForExistence(timeout: 10), app.debugDescription)
      XCTAssertEqual(sex.label, "Female")
  }
  ```

- [ ] **Step 3: Run red.** `bash …/run-checked.sh t5.log MaraudersTests/ProfileViewModelTests MaraudersTests/PublicProfileViewModelTests`. Expected: a build error (`setSex` is not on `ProfileViewModel`).

- [ ] **Step 4: Implement the view model.** `setSex` is the twin of `setReadyForSex`: refuse while `isUpdatingSex` or before the profile has loaded; remember `before`; show the new value at once through a private `profile(_:sex:)` rebuild; one save at a time; the Worker's answer wins (rebuild from the profile as it is NOW, not from the one captured before the `await`, so a status save that finished meanwhile is kept); on failure restore `before` and set `sexErrorMessage` with `userFacingMessage(for:)`; the `sessionGeneration` guards and the `defer` that frees `isUpdatingSex` only for its own session are the same as in `setReadyForSex`; the log lines say `"sex updated"` and `"sex update failed: …"` and never the value. All five existing rebuilds (`profile(_:followingCount:)`, `profile(_:readyForSex:)`, `updateHandle`, `updateAvatar`, `delete`) pass `sex: profile.sex` (or `current.sex`). `resetForSessionChange()` clears `sexErrorMessage` and `isUpdatingSex`. `AppDependencyContainer` passes `setSex: SetSexUseCase(repository: resolveProfileRepository)`. `PublicProfileViewModel.apply(_:)` passes `sex: current.sex`.

- [ ] **Step 5: Implement the views.**
  - `ProfileSex+Title.swift` as in Interfaces.
  - `ProfileView`: between the country line and `readyForSexSwitch`, a menu of Male, Female, Other (a tick on the current one) and, only while a sex is set, "Prefer not to say" (clears it), with the identifiers above; its visible text is "Add sex" while empty and the choice's title once set; it is disabled while `viewModel.isUpdatingSex`; under it a caption "Everyone who opens your profile can see your sex." (`.caption`, secondary, centered, `maxWidth: 280` like the status block); a binding and an alert "Couldn't update sex" on `sexErrorMessage` like the status alert. The look of the chip is the builder's, inside the app's gold and glass rules; whether the two captions merge if they crowd is also the builder's.
  - `PublicProfileScreen.header`: after the country line, only while `viewModel.profile?.sex` is set, a `Text(sex.title)` in `.subheadline` and `.secondary` with identifier `publicProfile.sex` (the gold status line stays below it).

- [ ] **Step 6: Add the strings.** These eight keys, each with its Thai, inserted into `Localizable.xcstrings` by editing the file text at the place the file's own key order puts them (not by re-dumping JSON; `theCatalogsAreInTheLayoutXcodeWrites` names the first wrong line):

  | Key | Thai |
  |---|---|
  | Sex | เพศ |
  | Add sex | เพิ่มเพศ |
  | Male | ชาย |
  | Female | หญิง |
  | Other | อื่น ๆ |
  | Prefer not to say | ไม่ระบุ |
  | Everyone who opens your profile can see your sex. | ทุกคนที่เปิดโปรไฟล์ของคุณเห็นเพศของคุณได้ |
  | Couldn't update sex | บันทึกเพศไม่สำเร็จ |

- [ ] **Step 7: Run green.** `bash …/run-checked.sh t5.log MaraudersTests/ProfileViewModelTests MaraudersTests/PublicProfileViewModelTests MaraudersTests/LocalizationCatalogTests MaraudersTests/StringCatalogLayoutTests MaraudersUITests/MaraudersUITests/testProfileLetsTheUserPickASexAndTakeItOff MaraudersUITests/MaraudersUITests/testAPublicProfileShowsTheSexOfAPerson MaraudersUITests/MaraudersUITests/testProfileLetsTheUserTurnReadyForSexOnAndOff MaraudersUITests/MaraudersUITests/testAPublicProfileShowsReadyForSexWhileItIsOn`. Expected: `verdict: PASS`, XCTest 4 tests.

- [ ] **Step 8: Docs.** `ARCHITECTURE.md`: in the Profile section a "Sex" paragraph next to "Ready for sex" (the menu, the caption that says who sees it, optimistic with the Worker's answer winning, one save at a time, the five rebuilds that carry it) and in the public profile section the secondary line `publicProfile.sex`. `README.md` (Thai): the Profile row names the sex menu, and a short section "เพศบนโปรไฟล์" after the one on the "พร้อมมีเพศสัมพันธ์" status says who sees it, how to take it off, and that it stays empty until the owner of the profile picks.

- [ ] **Step 9: Checkpoint.** `swift-format lint --strict -r …` and `check-layers.sh --strict` clean; only this task's files changed; do not commit.

---

### Task 6: The Map filter

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Map/FriendSexFilter.swift`, `Marauders-ios/MaraudersTests/FriendSexFilterTests.swift`
- Modify: `Marauders/Presentation/Map/MapViewModel.swift`, `MapView.swift`; `Marauders/Resources/Localizable.xcstrings`
- Modify (tests): `MaraudersTests/MapViewModelTests.swift`, `MaraudersUITests/MaraudersUITests.swift`, `MaraudersUITests/MaraudersThaiUITests.swift`
- Modify (docs): `ARCHITECTURE.md`

**Interfaces:**
- Consumes: `FriendLocation.sex`, `ProfileSex`, `ProfileSex.title` (Tasks 4 and 5).
- Produces:
  - `enum FriendSexFilter { static func friends(_ friends: [FriendLocation], matching filter: ProfileSex?) -> [FriendLocation] }`: `nil` (All) keeps everyone; a sex keeps only the friends whose `sex` equals it; the order is kept; a friend with no sex matches only `nil`.
  - `MapViewModel.sexFilter: ProfileSex?` (a settable `var`, `nil` means All, `nil` at every launch).
  - Identifiers: `map.sexFilter` (the button; label "Filter by sex", value "All", "Male", "Female" or "Other"), `map.sexFilter.all`, `map.sexFilter.male`, `map.sexFilter.female`, `map.sexFilter.other` (menu items), `map.friendsNoMatch` (the pill).

- [ ] **Step 1: Write the failing unit tests.** `FriendSexFilterTests.swift` (`@MainActor struct`, a helper `friend(_ handle: String, _ sex: ProfileSex?) -> FriendLocation`, a list `@m` male, `@f` female, `@o` other, `@n` none):
  - `allKeepsEveryFriendEvenOneWithNoSex`: `matching: nil` gives `["@m", "@f", "@o", "@n"]`.
  - `aSexKeepsOnlyTheFriendsWhoPickedIt`: `.male` gives `["@m"]`, `.female` `["@f"]`, `.other` `["@o"]`.
  - `aFriendWithNoSexMatchesNoChoiceButAll`: for each of the three, `@n` is not in the result.
  - `theOrderOfTheFriendsIsKept`: friends `[@f2, @f1]` both female stay `[@f2, @f1]`.
  - `noFriendsGiveNoFriends`: `[]` for every filter in `[nil, .male, .female, .other]`.
  In `MapViewModelTests.swift`: `theSexFilterStartsOnAllAndKeepsWhatIsChosen`: `MapViewModel().sexFilter == nil`, then set to `.female` and read back; a new `MapViewModel()` is `nil` again.

- [ ] **Step 2: Write the failing UI tests** in `MaraudersUITests.swift`, using the existing `followTheFriendAndShareLocation(app)` and `chooseFromMore`:

  ```swift
  /// The Map's filter button narrows the friends to one sex. @traveler (the only friend) is Female: Male takes the pin off and
  /// the pill says why, Female and All bring it back.
  @MainActor
  func testTheMapSexFilterShowsOnlyTheFriendsWhoMatch() throws {
      let app = launchApp()
      _ = followTheFriendAndShareLocation(app)
      let friend = app.descendants(matching: .any)["map.friend"]
      XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
      let filter = app.buttons["map.sexFilter"]
      XCTAssertTrue(filter.waitForExistence(timeout: 10), app.debugDescription)
      XCTAssertEqual(filter.label, "Filter by sex")
      XCTAssertEqual(filter.value as? String, "All")

      chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.male", label: "Male")
      XCTAssertTrue(waitUntilGone(friend), app.debugDescription)
      let none = app.staticTexts["map.friendsNoMatch"]
      XCTAssertTrue(none.waitForExistence(timeout: 5), app.debugDescription)
      XCTAssertEqual(none.label, "No friends match this filter")
      XCTAssertFalse(app.descendants(matching: .any)["map.friendsEmpty"].exists)
      attachFeedScreenshot(app, name: "map-sex-filter-no-match")

      chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.female", label: "Female")
      XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
      XCTAssertTrue(waitUntilGone(none), app.debugDescription)

      chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.all", label: "All")
      XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)
  }
  ```

  ```swift
  /// The camera follows the filter: a friend far away who does not match leaves the view with the pin (the map falls back to
  /// the viewer's surroundings), and is in view again as soon as the filter matches them.
  @MainActor
  func testTheMapFramesTheFriendsWhoMatchWhenTheFilterChanges() throws {
      let app = launchApp(extraArguments: ["UITEST_FAR_FRIEND"])
      _ = followTheFriendAndShareLocation(app)
      let friend = app.descendants(matching: .any)["map.friend"]
      XCTAssertTrue(friend.waitForExistence(timeout: 10), app.debugDescription)

      chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.male", label: "Male")
      XCTAssertTrue(waitUntilGone(friend), app.debugDescription)
      chooseFromMore(app, button: "map.sexFilter", identifier: "map.sexFilter.female", label: "Female")
      XCTAssertTrue(friend.waitForExistence(timeout: 10), "the camera frames the friend again: \(app.debugDescription)")
  }
  ```

  In `MaraudersThaiUITests.swift`, `testTheSexControlsAreThaiAndReachableAtTheLargestTextSize`: `launchInThai` with `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`; the Profile tab (`boundBy: 2`) shows `profile.sex` (scroll as `testThaiHoldsAtTheLargestTextSize` does until it is hittable) with a label that `hasThaiCharacter`; the Map tab (`boundBy: 1`) shows `map.sexFilter`, hittable, with a label that `hasThaiCharacter`.

- [ ] **Step 3: Run red.** `bash …/run-checked.sh t6.log MaraudersTests/FriendSexFilterTests MaraudersTests/MapViewModelTests`. Expected: a build error naming `FriendSexFilter`.

- [ ] **Step 4: Implement.**
  - `FriendSexFilter.swift` and `MapViewModel.sexFilter` as in Interfaces.
  - `MapView`: a computed `shownFriends` = `FriendSexFilter.friends(friendLocations?.friends ?? [], matching: viewModel.sexFilter)`. The pins draw `shownFriends`. In `topControls` a round 44-pt `floatingChrome` button after `sharingButton` (inside the same `friendLocations != nil` condition): a `Menu` with All, Male, Female, Other (a tick on the current one), the identifiers above, `accessibilityLabel("Filter by sex")` and `accessibilityValue` the current choice; the glyph is `line.3.horizontal.decrease.circle`, `.fill` and a `Color.brandGold` edge while a sex is chosen (the exact look is the builder's, checked at the largest text size and in Thai). The pills read: finding location, then (sharing and no friend at all) the existing `map.friendsEmpty`, then (sharing, friends exist, `shownFriends` empty) a new `Text("No friends match this filter")` with `floatingStatusPill()` and identifier `map.friendsNoMatch`.
  - Camera: `applyOverviewCamera()` frames the viewer and `shownFriends` (the viewer alone when there are none); the existing `.onChange(of: friendLocations?.friends ?? [])` becomes `.onChange(of: shownFriends)` with the same "first friends to show" guard; a new `.onChange(of: viewModel.sexFilter) { _, _ in applyOverviewCamera() }`. The tab-entry path already goes through `applyOverviewCamera()`. The clip pins, the country filter and the 60-second refresh are untouched.

- [ ] **Step 5: Add the strings.** These three keys, same method as Task 5:

  | Key | Thai |
  |---|---|
  | All | ทั้งหมด |
  | Filter by sex | กรองตามเพศ |
  | No friends match this filter | ไม่มีเพื่อนที่ตรงกับตัวกรองนี้ |

- [ ] **Step 6: Run green.** `bash …/run-checked.sh t6.log MaraudersTests/FriendSexFilterTests MaraudersTests/MapViewModelTests MaraudersTests/MapOverviewRegionTests MaraudersTests/LocalizationCatalogTests MaraudersTests/StringCatalogLayoutTests MaraudersUITests/MaraudersUITests/testTheMapSexFilterShowsOnlyTheFriendsWhoMatch MaraudersUITests/MaraudersUITests/testTheMapFramesTheFriendsWhoMatchWhenTheFilterChanges MaraudersUITests/MaraudersUITests/testSharingLocationShowsAMutualFollowerOnTheMap MaraudersUITests/MaraudersUITests/testAFriendFarAwayIsInViewAsSoonAsTheyShowOnTheMap MaraudersUITests/MaraudersUITests/testTheMapOpensWithAFriendFarAwayInView MaraudersUITests/MaraudersUITests/testAFriendWhoReportedHoursAgoIsLastSeenAndNotLive MaraudersUITests/MaraudersUITests/testSharingWithoutAMutualFollowShowsNobody MaraudersUITests/MaraudersThaiUITests/testTheSexControlsAreThaiAndReachableAtTheLargestTextSize`. Expected: `verdict: PASS`, XCTest 8 tests.

- [ ] **Step 7: Docs.** `ARCHITECTURE.md`, the Map section: the filter button beside the Share capsule (shown whenever Share is), the single choice, All at every launch, the in-app filtering of the pins the Worker sent, the camera framing the viewer and the shown friends, the pill and its identifier, and that a friend without a sex shows only under All.

- [ ] **Step 8: Checkpoint.** `swift-format lint --strict -r …` and `check-layers.sh --strict` clean; only this task's files changed; do not commit.

---

### Task 7: Check the whole, look at the screens, ask

**Files:** none new. This task reads, runs and reports.

- [ ] **Step 1: The Worker as a whole.** `cd backend && npm test`. Expected: every sub-command passes (`# fail 0`) and the chain ends after `test:sex`. Then run the Task 3 proof once more on the final tree, because it reads the working tree: `cd .superpowers/sex-proof && bash run-all.sh` (its README says how to set `PGLITE_PKG`). Expected: 70 PASS, 0 FAIL, exit 0 (69 at Task 3's review, plus the P6 "the engine has no sex column" check that the tooling pass made a real check; the count grows if a later review adds checks). (Added after Task 3.) Before relying on that exit code, fix the scratch wrapper's gaps that Task 3's review found, in the git-ignored folder: `run-all.sh` must exit with the proof's own status (today its last command is `tail`, so it always exits 0), the README's `| tee` recipe needs `set -o pipefail` or a pointer to `run-all.sh`, `variants/` must be created by the scripts that write to it and the README must say which paths are absolute to this checkout, "the P6 engine has no sex column" must be a check and not a note, and the static claim "only `INSERT INTO app_users` names its columns at HEAD, no `SELECT *` or `u.*`" must be saved in the folder as a `git grep` output. Prove the fixes by running them: the unmutated run exits 0, `MUTATION=friend-no-sex bash run-all.sh` exits non-zero, a clean copy of the folder reruns.

- [ ] **Step 2: The unit target as a whole,** run again if the first run has a known load red: `bash …/run-checked.sh t7-unit.log MaraudersTests`. Expected: `verdict: PASS`, and the `Test run with <N> tests` count is the baseline noted before Task 4 plus 30 (Task 4 adds 11: the nine of its Step 1 and two from the review's fix round, Task 5 adds 13, Task 6 adds 6; the baseline of this run is 2802, so 2832).

- [ ] **Step 3: The UI tests that touch these screens,** run as the background command itself (`run_in_background`), not in the foreground: the four new main-class ones (`testProfileLetsTheUserPickASexAndTakeItOff`, `testAPublicProfileShowsTheSexOfAPerson`, `testTheMapSexFilterShowsOnlyTheFriendsWhoMatch`, `testTheMapFramesTheFriendsWhoMatchWhenTheFilterChanges`), the Thai one, the two "Ready for sex" ones, the five older Map friend tests of Task 6 Step 6, `MaraudersAccessibilityUITests/testTheMapPassesTheStableAudits` and `MaraudersAccessibilityUITests/testProfilePassesTheStableAudits`. Expected: `verdict: PASS`. A red that shows another pid or another account in its element dump is the owner's Run clash: run it again alone.

- [ ] **Step 4: Look at the screens** on my own simulator (the UI-test build with its launch arguments, `xcrun simctl io <SIM_UDID> screenshot <file>`), and read each image: the own profile with no sex, with Female, with the menu open, and with the error alert; a public profile with the sex line; the Map with the filter button, with its menu open, with a sex chosen, and with the "No friends match this filter" pill; each in English, in Thai, and at the largest text size. Report anything crowded or cut.

- [ ] **Step 5: Sweep the docs.** `grep -n "001…028\|001–028" ARCHITECTURE.md README.md` finds nothing; the Status line of this plan says built and uncommitted; update the memory note `project-map-sex-filter.md`. Also (added after Task 1's review): the sentence "The SQL of the sex has not been run on PostgreSQL yet" in the Tests paragraph of `ARCHITECTURE.md` and in the tests row of `README.md` is replaced by what Task 3's proof showed (PGlite 0.6.3, PostgreSQL 19.0, how many checks, and that Neon itself was not part of it), the way 028's docs record theirs; the same closing sentence of the new 029 row in the "Right after a deploy…" table gets the same refresh, and so does the status paragraph of the ready-for-sex feature in `README.md` (about line 355, "ยังไม่ได้ตรวจ / ยังไม่ได้ตัดสินใจ"), which says the `PATCH` UPDATE and the `GET /v1/users/me` SELECT never ran on real PostgreSQL: one more sentence for the proof of 2026-12-15 (those statements now name `sex`; they ran on PGlite 0.6.3, PostgreSQL 19.0; Neon itself was not part of it). Small doc follow-ups from the reviews of Tasks 1 and 2, all in `ARCHITECTURE.md` unless said: the Tests-paragraph sentence "counts the three statements of migration 029" becomes "pins" (as the 025 to 027 sentences say, with what the pin holds: the three statements in order, nothing dropped but its own check); the 029 deploy row gets the counterpart of the 027 row's "the other way round" sentence once the app's alert exists (a new app on the old Worker answers 400 on the sex save and shows "Couldn't update sex"); and "null until it picks one" (the friend-locations row, and the same clause in `README.md`) also says it is null again after they take it off.

- [ ] **Step 6: Clean up.** `xcrun simctl delete <SIM_UDID>`; `.superpowers/sex-proof/` stays (untracked).

- [ ] **Step 7: Ask the owner.** One question: commit these files (list them by path), and in the same question whether to deploy migration 029 and the Worker (`npm run deploy:production -- --confirm production` runs them in that order and needs a clean `backend/`, so the commit comes first); the TestFlight build stays his. Say what was not checked: a real iPhone, VoiceOver by hand, Neon itself before the deploy.

## Not in this plan

The privacy policy and the App Privacy answers (sex is one more item of personal data: the owner's call); setting a sex on a test or real account on production for a demo (a data change: ask first); a TestFlight build; the three-way choice for the "Ready for sex" status; a filter on the hidden clip pins.
