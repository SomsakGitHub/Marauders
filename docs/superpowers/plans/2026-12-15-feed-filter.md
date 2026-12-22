# Feed filter by author's sex and country: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** executed 2026-12-15 subagent-driven on the branch `feed-filter` (six tasks, a whole-branch review and one fix wave); the work is COMMITTED on that branch as 6aa15bd (34 files, after the owner's "commit" of the same day) and MERGED into main as 36d4156 (a --no-ff merge commit, after the owner's "merge" of the same day), then PUSHED to origin/main (after his "push") and DEPLOYED to production as Worker a01852c3 (after his "deploy"; rollback 8e4f042d). No TestFlight build yet. When it is deployed, the Worker goes first and the TestFlight build after it.

**Goal:** On the Feed tab a viewer (guest too) can narrow the posts to one author's sex and, separately, one author's country; together they are an AND, and choosing All on both brings the ordinary feed back.

**Architecture:** The Worker reads one optional header, `X-Feed-Author-Sex`, and adds one predicate beside the country predicate in each of the six statements of `listFeedVideos`, so the filter runs before the page is cut. The app carries a `sex` parameter down its existing feed path, `VideoFeedViewModel` holds the two filters and reloads from the first page when one changes, and `VideoFeedView` gets two round buttons at the top right (the Map's pair: the sex menu and the country button) plus an empty answer with a "Show all" button.

**Tech Stack:** TypeScript on Cloudflare Workers with `@neondatabase/serverless` (tagged-template SQL), `node:test` with the fake driver `backend/test/fakes/neon.ts`, PGlite 0.6.3 (offline npm cache) for the proof; Swift 6.0 / SwiftUI on iOS 27 (`@Observable` view models, Swift Testing, XCTest UI tests, a String Catalog in English and Thai).

**Spec:** `docs/superpowers/specs/2026-12-15-feed-filter-design.md` (the owner asked "อยากให้ tab feed filter ได้เหมือน tab map" and answered "เอาประเทศด้วย" to which filter; the calls marked *(my call)* there wait for his reading).

## Global Constraints

- The filter value of the sex is exactly `male`, `female` or `other`; absent is no filter. It travels in the request header `X-Feed-Author-Sex` (never in the URL); the country stays the query parameter `country`. `APIConfiguration.feedRequestURL` does not change. A bad header on `/v1/feed` is a 400 whose message is exactly `author sex must be male, female or other` and never repeats the value, sent before any query, whether or not the request carries a seed. `/v1/map/clips` does not read the header, and the app never sends it there.
- **A filtered feed is the ordinary feed computed over the matching posts alone.** In the nearest-first statements the predicate sits in the innermost WHERE with the hidden rule and the country filter (a post filtered out takes no lead slot); in the two ranked statements it filters the derived table `s`, which then also selects `u.sex`; in the two newest-first ones it sits where `u.country` does. Both filters together are an AND. An author with no sex (or no country) is on the feed only while that filter is All.
- No migration: `app_users.sex` (029) and `app_users.country` (007) exist.
- Filters are All at every launch, are cleared when the viewer signs in or out, and are cleared by an upload that finishes and by a clip opened in the feed from elsewhere. While a filter is on, nothing is written to the startup cache. (The first load never runs with a filter on: the filters start at All and the buttons exist only once the first page has loaded, so the cache needs no read guard.) When a filter changes the old list is emptied at once (the spinner shows) and the first page of the new filter is loaded with the launch's seed and position.
- No log line, in the app or in the Worker, says which sex or which country is chosen.
- New English strings, exactly these 3, each with a Thai text in `Marauders-ios/Marauders/Resources/Localizable.xcstrings`, written in the layout Xcode writes (checked by `LocalizationCatalogTests`): "Filter by country" (กรองตามประเทศ), "No posts match this filter" (ไม่มีโพสต์ที่ตรงกับตัวกรองนี้), "Show all" (แสดงทั้งหมด). Existing and reused: "Filter by sex", "All", "Male", "Female", "Other", "All countries", "Show posts from", "Search country", "Cancel". The Thai texts are proposals; the owner reviews them.
- The Map tab keeps looking and acting as before: the choices of its sex menu move into a shared view (`SexFilterItems`; each tab draws its own button around them) and its tests stay green. Its country button and clip pins stay hidden (`showsMapClips` stays as it is).
- No new build setting, key, entitlement or dependency (the owner's Run must keep working). `Scripts/check-layers.sh --strict` and `swift-format lint --strict` stay clean.
- Swift tests run on my own iOS 27.2 simulator ("Marauders tests (Claude)", `SIM_UDID=43BD0F44-0953-4343-A91E-8AEDA88EC88F`), never on the phone and never on the owner's iPhone 17 simulator (`902C645A-…`; `look.sh` targets it, so it is not used), from the scratch mirror (`.superpowers/test-scripts/`), so the owner's checkout is never built under him.
- No commit, push or deploy without the owner's own words naming it: each task ends with a checkpoint, not a commit. Stage by explicit path, never `git add -A`; `.superpowers/` and `docs/superpowers/` stay untracked. Never read `backend/.dev.vars.production`; no production data is changed.
- Deploy order, the owner's call later and not part of this plan: the Worker, then TestFlight. A Worker without this change ignores the header, so a new app on it would show the ordinary feed under a button that says Female.
- Docs: `ARCHITECTURE.md` is English, `README.md` is Thai. Touch only the rows and sentences this feature changes.

## Review Focus

1. A filter that matches nothing: the first page is `[]`, the screen says "No posts match this filter", both buttons stay, "Show all" brings the ordinary feed back; the ordinary "No clips to show yet" stays for an unfiltered empty feed. (Task 2 P4, Task 4, Task 5.)
2. A page is never short because of the filter: while matching posts remain every page but the last is full, and the cursor never repeats or skips a matching post, in all three modes. (Task 2 P1 to P3.)
3. A stale answer: choosing a filter while a page of the old one is on its way never puts the old posts under the new filter, and two quick choices end on the last one. (Task 4.)
4. Authors with no sex or no country (every existing account) show only under All, the viewer's own posts follow the same rule, and an upload clears the filters first. (Tasks 2 and 4.)
5. The startup cache: never read for, nor written from, a filtered feed; the next cold start is unfiltered. (Task 4.)

## File structure

Created (the modified files are listed under their task):

| File | Responsibility |
|---|---|
| `backend/test/feedFilter.test.ts`, `backend/scripts/test-feed-filter.mjs` | the Worker tests of the filter; `npm run test:feed-filter` |
| `.superpowers/feed-filter-proof/` (untracked) | the proof on a real PostgreSQL engine (PGlite), copied from `.superpowers/nearest-feed-proof/` |
| `Marauders-ios/Marauders/Presentation/Common/SexFilterItems.swift` | the choices of a sex filter menu, shared by the Map and the Feed |
| `Marauders-ios/Marauders/Presentation/Common/CountryFilterSheet.swift` | `MapCountryFilterSheet` renamed (a plain `mv`), with an identifier prefix |
| `Marauders-ios/Marauders/Presentation/Feed/FeedFilterBar.swift` | the two buttons over the Feed |

## How the Swift tests are run (used by Tasks 3 to 6)

`export SCRATCH=<the scratchpad of the session that runs this plan> SIM_UDID=43BD0F44-0953-4343-A91E-8AEDA88EC88F`, boot it with `xcrun simctl boot $SIM_UDID` (if it is gone, `xcrun simctl create "Marauders tests (Claude)" com.apple.CoreSimulator.SimDeviceType.iPhone-17 com.apple.CoreSimulator.SimRuntime.iOS-27-2`). If `$SCRATCH/SourcePackages` is missing, `cp -cR` the newest `~/Library/Developer/Xcode/DerivedData/Marauders-*/SourcePackages` there. Before Task 3, run the whole unit target once on the untouched tree (`bash …/run-checked.sh base.log MaraudersTests`) and note the `Test run with <N> tests` count (2832 when the sex filter was checked): it is the baseline Task 6 compares with. Each run is then:

```bash
bash /Users/tiscomacnb2486/Desktop/Marauders/.superpowers/test-scripts/run-checked.sh <log> MaraudersTests/<Suite> MaraudersUITests/MaraudersUITests/<test>
```

Write every `-only-testing` id out as its own argument (a filter that matches nothing still says TEST SUCCEEDED; the script's verdict refuses that). The last line it prints is the verdict; a pass reads `verdict: PASS, exit=0, ** TEST SUCCEEDED **, Swift Testing <N> tests, XCTest <M> tests`. A lone red in a WHOLE unit run that is `AuthViewModelAccountDeletionTests.itMakesNoCallToTheWorker` or a test that only polls `AppLogStore` is a known load effect: run the target again before calling it a regression.

---

### Task 1: The Worker filters the feed by the author's sex

**Files:**
- Create: `backend/test/feedFilter.test.ts`, `backend/scripts/test-feed-filter.mjs`
- Modify: `backend/src/validation.ts`, `backend/src/db/feed.ts` (the six statements and the comment above `listFeedVideos`), `backend/src/index.ts` (`handleFeed`), `backend/package.json` (script `test:feed-filter`, appended to the `test` chain after `npm run test:sex`), `backend/test/moderation/rankedFeed.test.ts`, `backend/test/moderation/nearFeed.test.ts` (and any other test the red run shows)
- Modify (docs): `ARCHITECTURE.md`, `README.md`

**Interfaces:**
- Produces: `export function parseFeedAuthorSex(raw: string | null): Sex | null` in `validation.ts` (`Sex` is the exported type of 029); `listFeedVideos(databaseUrl, limit, cursor, country, viewerId, seed, now, position, near, sex: Sex | null = null)`: the new parameter is last, so every existing call stays valid; the route reads `X-Feed-Author-Sex` on `/v1/feed` only.

- [ ] **Step 1: Write the failing tests** in `feedFilter.test.ts` (`node:test`, `resetFakeNeon`/`respondWith`/`queries` of the fake driver, the helpers of `test/moderation/support.ts`; the style of `nearFeed.test.ts`):
  - `parseFeedAuthorSex`: `null` and `""` give `null`; `"male"`, `"female"`, `"other"` give themselves; each of `"Male"`, `"FEMALE"`, `" female"`, `"female "`, `"female,male"`, `"woman"`, `"1"`, `"x".repeat(40)` throws a `FeedValidationError` with status 400, the message exactly `author sex must be male, female or other`, and a message that does not contain the input.
  - The six statements: for each of newest first (`seed` null), ranked (`seed` `"4242"`, no position) and nearest first (`seed` `"4242"` and a position), with the cursor `null` and with a cursor, and for each of the filters `{sex: "female", country: null}`, `{sex: null, country: "TH"}`, `{sex: "female", country: "TH"}`, `{sex: null, country: null}`: the one recorded statement holds exactly one sex predicate (`u.sex = $n`, or `s.sex = $n` in the ranked ones) next to the country one, the value list holds `"female"` at the placeholder the text names and `null` when no sex is given (read the placeholder numbers from the text, not from positions you counted), and in every one of the six the sex predicate sits in the same WHERE as the country predicate: between the two predicate texts (whichever comes first) there is no `SELECT`, `FROM`, `WHERE` or `OVER (`. In the two nearest-first statements that is the innermost WHERE, which comes AFTER the lead slots' `row_number() OVER (` in the statement text (the window numbers the rows of the subquery that WHERE filters), so do not assert "before `OVER (`"; the PGlite proof of Task 2 is what shows the placement is right.
  - The route: `GET /v1/feed` with `X-Feed-Author-Sex: female` binds `"female"`; without the header it binds `null`; a bad header answers 400 with `{"error":"author sex must be male, female or other"}` and no query is recorded, with and without `seed`; `GET /v1/map/clips` binds `null` with the header present and answers 200 even when the header is bad.
- [ ] **Step 2: Add the script and register it.** `scripts/test-feed-filter.mjs` is `test-sex.mjs` with the test file `feedFilter.test.ts` and the temp prefix `marauders-feed-filter-`; `package.json` gets `"test:feed-filter": "node scripts/test-feed-filter.mjs"` and the chain grows by `&& npm run test:feed-filter` after `npm run test:sex`.
- [ ] **Step 3: Run red.** `( cd backend && npm run test:feed-filter )`. Expected: a build error naming `parseFeedAuthorSex`.
- [ ] **Step 4: Implement** `parseFeedAuthorSex` next to `parseFeedCountry` (it reuses `isSex`), the predicate `AND (${sex}::text IS NULL OR u.sex = ${sex})` in the six statements as the Global Constraints place it, the rule as a comment above `listFeedVideos`, and in `handleFeed` `sex = url.pathname === "/v1/feed" ? parseFeedAuthorSex(request.headers.get("X-Feed-Author-Sex")) : null` inside the existing `try`, passed as the last argument (`undefined` for `near`).
- [ ] **Step 5: Run green, then the whole Worker.** `( cd backend && npm run test:feed-filter && npm test )`. The pinned statements and value lists of `rankedFeed.test.ts` and `nearFeed.test.ts` fail first: update each so it keeps its meaning (the new bound value sits where the predicate sits). Expected: every sub-command passes (`# fail 0`) and the chain ends after `test:feed-filter`; the total is 1153 tests plus the new ones.
- [ ] **Step 6: Docs.** `ARCHITECTURE.md`: the `GET /v1/feed` row (line 44: the header, its three values, the 400, the join on the uploader's `app_users.sex`, both filters an AND), the `/v1/map/clips` row (line 45: it does not read the header either), the client row (line 736) and the Tests paragraph (the new file). `README.md`: the same rows in Thai (find them where `X-Viewer-Position` is described).
- [ ] **Step 7: Checkpoint.** Only this task's files changed (`git status --short`); nothing staged or committed.

---

### Task 2: Prove the six statements on a real PostgreSQL engine

**Files:** `.superpowers/feed-filter-proof/` only (untracked scratch; nothing in the repository changes).

**Interfaces:** none. It bundles the Worker's own `listFeedVideos` (the harness' `bundle.mjs`) so the SQL that runs is the Worker's.

- [ ] **Step 1: Set up.** Copy `.superpowers/nearest-feed-proof/` without `out/` and the logs into the new folder, rename `proof-nearest.mjs` to `proof-filter.mjs`, install PGlite into a new empty directory (`npm install --offline --ignore-scripts --no-audit --no-fund --prefix <dir> @electric-sql/pglite@0.6.3`) and `export PGLITE_PKG=<dir>/node_modules/@electric-sql/pglite`. `bundle.mjs` reads `BACKEND_ROOT` (default: the main checkout): point it at the tree being proved. Write a `README.md` in the folder with the commands.
- [ ] **Step 2: Extend the data.** In `data.mjs` give the authors a spread of `sex` (male, female, other, NULL) and of `country` (three or more codes and NULL), independent of each other, so every combination has matching and non-matching posts, some authors have neither, and at least one combination matches nothing. The migrations apply unchanged, so the column exists.
- [ ] **Step 3: Write the checks** (`check(name, ok)` as the harness does), for the filters {each sex, each country, each sex with each country, none} and for several seeds and page sizes:
  - **P1, newest first** (no seed) and **P2, ranked** (seed, no position): walk the unfiltered feed to its end to get the order `O`; the filtered walk with the cursor equals `O` restricted to the matching posts, in order, every page but the last is full, no id repeats, and the last page is the only short one.
  - **P3, nearest first** (seed and position): the filtered walk equals the harness' nearest-first oracle computed over the dataset restricted to the matching posts (the leads come from matching posts only).
  - **P4:** a filter that matches nothing gives `[]` on the first page; a filter every author satisfies gives the unfiltered feed.
  - **P5:** the hidden rule (blocks and reports, both directions) still holds under a filter: the harness' existing hidden-rule checks run with a filter on.
  - **P6:** with the neon shim (text parameters) the `::text` casts work for a `NULL` sex and for a `NULL` country.
- [ ] **Step 4: Run it and its mutations.** `node bundle.mjs && node proof-filter.mjs` exits 0 with `0 FAIL`. `OLD=1 node bundle.mjs && OLD=1 node proof-filter.mjs` (the `feed.ts` of HEAD, which ignores the sex) must FAIL on the sex filters. `MUTATION=<name> node proof-filter.mjs` must FAIL (non-zero) for each of: one run per statement with its sex predicate removed (six); the predicate moved above the lead slots' window in a nearest-first statement (outer WHERE); `OR` in place of `AND` between the two filters; the sex predicate always true. Remember the harness' trap: a mutation that removes a condition keeps its `$n` referenced, or the engine fails for the wrong reason. Save every output in the folder.
- [ ] **Step 5: Checkpoint.** Report the check count, the OLD run's failures and each mutation's first failing check. Nothing in the repository changed.

---

### Task 3: The sex in the app's data path

**Files:**
- Modify: `Marauders-ios/Marauders/Domain/Repositories/FeedRepository.swift`, `Domain/UseCases/FetchFeedUseCase.swift`, `Data/API/FeedAPIClient.swift`, `Data/Repositories/DefaultFeedRepository.swift`, `Data/Repositories/UITestFeedRepository.swift`
- Modify (tests): `MaraudersTests/FeedAPIClientTests.swift`, `MaraudersTests/FetchFeedUseCaseTests.swift`

**Interfaces:**
- Produces:
  - `FeedRepository`: `func fetchFeed(limit: Int, cursor: UUID?, country: String?, sex: ProfileSex?, seed: UInt32?, position: ViewerPosition?) async throws -> FeedPage`, a requirement whose extension default forwards to `fetchFeed(limit:cursor:country:seed:position:)` (the sex dropped), as every earlier parameter did.
  - `FetchFeedUseCase.execute(limit:cursor:country:sex:seed:position:)` with `sex: ProfileSex? = nil` between `country` and `seed`; `executeMap` is unchanged.
  - `FeedAPIClient.fetchFeed(limit:cursor:country:sex:forMap:seed:position:)` with `sex: ProfileSex? = nil` after `country`, carried through the retry and deadline wrappers to `performFetchFeed`, which sets `X-Feed-Author-Sex` to `sex.rawValue` only when `sex != nil && !forMap`.
  - `DefaultFeedRepository` implements the new overload. `UITestFeedRepository` implements it too: the fixture's posts are by `@traveler` from TH and count as female, so `sex` other than nil or `.female`, or `country` other than nil or `"TH"`, answers `FeedPage(items: [], hasMore: false)`.

- [ ] **Step 1: Write the failing tests.**
  - `FeedAPIClientTests`: `fetchFeedSendsTheAuthorSexAsAHeaderAndNeverInTheURL` (header `X-Feed-Author-Sex: female`; the URL holds no `sex` and no `female`); `fetchFeedSendsNoSexHeaderUnlessItIsGiven`; `theMapNeverSendsTheSexHeader` (`forMap: true` with a sex); `aSexAndACountryTravelTogether` (query `country=TH` and the header); `theRepositoryPassesTheSexOnToTheWorker` (through `DefaultFeedRepository`); `theGuestRetryKeepsTheSexHeader` (like `aRejectedSessionReadsTheFeedAsAGuest`: the second request, without the token, still carries the header). Use the file's `requestSent(by:)` and `queryValue` helpers.
  - `FetchFeedUseCaseTests`: `executeForwardsTheSex`; `executeSendsNoSexByDefaultAndTheMapNeverDoes`; `aRepositoryThatDoesNotFilterStillAnswersWhenAskedWithASex` (`OnlyTheBasicMethod`).
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t3.log MaraudersTests/FeedAPIClientTests MaraudersTests/FetchFeedUseCaseTests`. Expected: a build error naming the `sex:` parameter.
- [ ] **Step 3: Implement** the Interfaces. The logged URL in `performFetchFeed` is unchanged, and no new log line names the sex.
- [ ] **Step 4: Run green.** The same command. Expected: `verdict: PASS` with the new tests in the counts.
- [ ] **Step 5: Checkpoint.** `swift-format lint --strict -r Marauders MaraudersTests MaraudersUITests` (from `Marauders-ios/`) prints nothing; `Scripts/check-layers.sh --strict` exits 0; only this task's files changed; do not commit.

---

### Task 4: The feed's view model filters

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Feed/VideoFeedViewModel.swift`, `Presentation/Navigation/AppCoordinator.swift`
- Modify (tests): `MaraudersTests/VideoFeedViewModelTests.swift`, `MaraudersTests/AppCoordinatorTests.swift`

**Interfaces:**
- Consumes: `FetchFeedUseCase.execute(limit:cursor:country:sex:seed:position:)` (Task 3).
- Produces on `VideoFeedViewModel`: `private(set) var sexFilter: ProfileSex?`, `private(set) var countryFilter: String?`, `var isFiltering: Bool`, `private(set) var hasLoadedFirstPage: Bool` (true from the moment `loadState` first becomes `.loaded`, from the network or from the startup cache, until `resetForSessionChange()`; it stays true through every later reload, failure and filter change, so the two buttons stay up while a filter change empties the list and reloads), `func setSexFilter(_ sex: ProfileSex?) async`, `func setCountryFilter(_ code: String?) async`, `func clearFilters() async`. A call whose value equals the current one does nothing; otherwise it stores the value, sets `videos = []`, and `await reload()`. One `private func fetchPage(cursor: UUID?) async throws -> FeedPage` adds `seed: feedSeed`, `position: viewerPosition`, `country: countryFilter` and `sex: sexFilter` and is the only call to `fetchFeed.execute` from `reload`, `loadNextPage`, `syncHeadWithServer` and `refreshAfterCachedStart`. `resetForSessionChange()` also clears both filters; `prepareStartupCache(currentIndex:)` returns at once while `isFiltering`. `AppCoordinator.handleUploadCompleted` and `openClipInFeed` begin with `await feedViewModel.clearFilters()`.

- [ ] **Step 1: Write the failing tests.** In `VideoFeedViewModelTests`, with a recording repository like the one the seed tests use (`// MARK: The seed of the launch`), extended to record `country` and `sex` of every call:
  - `choosingASexEmptiesTheFeedAndReloadsItWithTheSameSeedAndPosition` (the first request after the choice has `cursor` nil, `sex` set, the launch's seed and position; `videos` was `[]` while it was out);
  - `choosingACountryAndASexAsksForBoth`;
  - `theNextPageAndTheHeadSyncCarryTheFilters`;
  - `aPageOfTheOldFilterThatArrivesLateIsDropped` and `twoQuickChoicesEndOnTheLastOne` (the delayed-repository pattern of `DelayedRepository`);
  - `choosingTheSameValueTwiceMakesNoSecondRequest`;
  - `clearFiltersShowsEverythingAgainAndDoesNothingWhenNoneIsOn`;
  - `aSessionChangeClearsTheFilters` (`resetForSessionChange()` and `restartForSessionChange()`);
  - `aFilterThatMatchesNothingEndsLoadedAndEmptyWithTheFilterOn`;
  - `theFirstPageLatchSurvivesFiltersAndReloadsAndResetsWithTheSession` (`hasLoadedFirstPage` is false before the first load and true after it; still true while a filtered reload is out (`videos` is `[]`, `loadState` is `.loading`), after choosing back to All while that reload is out (`isFiltering` is false then), and after a filtered reload that failed; false again after `resetForSessionChange()`);
  - `aFailedFilteredReloadKeepsTheFilterForTryAgain`;
  - `noClipIsSavedForTheNextLaunchWhileAFilterIsOn` (the `RecordingCache` of this file: `store` is never called) and `theStartupCacheStillAnswersAnUnfilteredFirstLoad` (a first load with a saved cache and no filter still restores it, as today);
  - `noLogLineNamesTheFilter` (after choosing female and `"TH"`, no `AppLogStore.shared.entries` message contains `female` or `TH` as a value of the filter; read the log the way `AccountDeletionAPIClientTests` does).
  In `AppCoordinatorTests`: `uploadCompletedClearsTheFeedFilters` and `openClipInFeedClearsTheFilters` (a recording repository; after the call `isFiltering` is false and the last request carries no filter).
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t4.log MaraudersTests/VideoFeedViewModelTests MaraudersTests/AppCoordinatorTests`. Expected: a build error naming `setSexFilter`.
- [ ] **Step 3: Implement** the Interfaces. The log lines say only that a filter changed (no value).
- [ ] **Step 4: Run green.** The same command, plus `MaraudersTests/FeedStartupCacheTests` and `MaraudersTests/CachedFeedStartupTests`. Expected: `verdict: PASS`.
- [ ] **Step 5: Checkpoint.** `swift-format lint --strict` and `check-layers.sh --strict` clean; only this task's files changed; do not commit.

---

### Task 5: The Feed screen

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Common/SexFilterItems.swift`, `Presentation/Feed/FeedFilterBar.swift`
- Rename: `Presentation/Map/MapCountryFilterSheet.swift` to `Presentation/Common/CountryFilterSheet.swift` (a plain `mv`, so nothing is staged; the type becomes `CountryFilterSheet`)
- Modify: `Presentation/Map/MapView.swift`, `Presentation/Profile/ProfileSex+Title.swift`, `Presentation/Feed/VideoFeedView.swift`, `Resources/Localizable.xcstrings`
- Modify (tests): `MaraudersUITests/MaraudersUITests.swift`, `MaraudersUITests/MaraudersThaiUITests.swift`, `MaraudersUITests/MaraudersAccessibilityUITests.swift`
- Modify (docs): `ARCHITECTURE.md`, `README.md`

**Interfaces:**
- Consumes: `VideoFeedViewModel.sexFilter`, `countryFilter`, `isFiltering`, `hasLoadedFirstPage`, `setSexFilter`, `setCountryFilter`, `clearFilters` (Task 4); `UITestFeedRepository`'s fixture answers (Task 3).
- Produces:
  - `extension ProfileSex { static func filterTitle(_ sex: ProfileSex?) -> LocalizedStringKey }` (All for nil), replacing the Map's private `sexFilterTitle`.
  - `struct SexFilterItems: View { let selection: ProfileSex?; let identifierPrefix: String; let onSelect: (ProfileSex?) -> Void }`: All and each sex as buttons, a tick on the current one, identifiers `<prefix>.all`, `<prefix>.male`, `<prefix>.female`, `<prefix>.other`. The Map's menu uses it with `map.sexFilter` and behaves as before.
  - `struct CountryFilterSheet: View { init(selection: Binding<String?>, identifierPrefix: String = "map.country") }`: identifiers `<prefix>.list`, `<prefix>.all`, `<prefix>.<CODE>`.
  - `struct FeedFilterBar: View { let sexFilter: ProfileSex?; let countryFilter: String?; let onSelectSex: (ProfileSex?) -> Void; let onOpenCountries: () -> Void }`: two 44-pt circles, sex first and the country button at the far right, 8 pt apart. Sex: a `Menu` of `SexFilterItems(identifierPrefix: "feed.sexFilter")`, glyph `line.3.horizontal.decrease.circle` (`.fill` while filtering), identifier `feed.sexFilter`, label "Filter by sex", value the current choice. Country: a `Button`, the flag of the chosen country or a globe, identifier `feed.countryFilter`, label "Filter by country", value "All countries" or the country's name. Both in the dark glass `Glass.overVideo` with the Map's gold edge (thicker while the filter is on).
  - `VideoFeedView`: the bar as `.overlay(alignment: .topTrailing)` of the body's `Group`, 8 pt below the safe area and 12 pt from the right, shown when `viewModel.hasLoadedFirstPage || viewModel.isFiltering` (not `loadState == .loaded`: every `reload()` sets `.loading`, and the buttons must not blink away while a filter change reloads, the change back to All included); the country sheet (`CountryFilterSheet(selection:identifierPrefix: "feed.country")`, whose binding's setter runs `Task { await viewModel.setCountryFilter($0) }`) holds playback while it is open as the comments sheet does (see `openComments`, `handleCommentsDismissed`, the guard of `applyPlayback`); in the `.loaded` empty state, while `isFiltering`, a `ContentUnavailableView` titled "No posts match this filter" (identifier `feed.noMatch`) with a `Button("Show all")` (identifier `feed.showAll`, `.buttonStyle(.gold)`) that runs `Task { await viewModel.clearFilters() }`; the ordinary "No clips to show yet" stays for an unfiltered empty feed.

- [ ] **Step 1: Write the failing UI tests** in `MaraudersUITests.swift`, with `launchApp()`, `chooseFromMore(app, button:identifier:label:)`, `waitUntilValue`, `waitUntilGone`, `attachFeedScreenshot` (the fixture feed has one clip, by `@traveler` from TH, counted as female; its rail's `feed.like` is there while the clip is):
  - `testTheFeedSexFilterShowsOnlyThePostsWhoseAuthorMatches`: `feed.sexFilter` has label "Filter by sex" and value "All"; choose Male (`feed.sexFilter.male`): value "Male", `feed.like` goes, `feed.noMatch` shows "No posts match this filter", `feed.sexFilter` is still hittable; screenshot; tap `feed.showAll`: the clip is back and the value is "All"; choose Female: the clip stays.
  - `testTheFeedCountryFilterNarrowsThePosts`: tap `feed.countryFilter`; `feed.country.list` exists; search "Japan" and tap `feed.country.JP`: the clip goes, `feed.countryFilter` has value "Japan"; open again and tap `feed.country.TH`: the clip is back; open and tap `feed.country.all`: value "All countries".
  - `testTheTwoFeedFiltersWorkTogether`: Female with Japan shows nothing; Female with Thailand shows the clip.
  - `MaraudersThaiUITests.testTheFeedFilterControlsAreThaiAndReachableAtTheLargestTextSize` (`launchInThai` with the largest accessibility size, as `testTheSexControlsAreThaiAndReachableAtTheLargestTextSize` does): both buttons hittable with Thai labels and values; after choosing Male, `feed.noMatch` and `feed.showAll` have Thai labels.
  - `MaraudersAccessibilityUITests.testTheFeedEmptyAnswerPassesTheStableAudits`: choose Male, then `try audit(app)`; the existing `testTheFeedPassesTheStableAudits` now also covers the two buttons.
- [ ] **Step 2: Run red.** `bash …/run-checked.sh t5.log MaraudersUITests/MaraudersUITests/testTheFeedSexFilterShowsOnlyThePostsWhoseAuthorMatches`. Expected: a failure that `feed.sexFilter` does not exist.
- [ ] **Step 3: Implement** the Interfaces: move the Map's menu items into `SexFilterItems` and `filterTitle`, rename the sheet (the Map passes no prefix), build `FeedFilterBar`, wire `VideoFeedView`. The exact look is the builder's (checked at the largest text size, in Thai, on a small phone, clear of the right-hand rail and the safe area).
- [ ] **Step 4: Add the strings.** The three keys with their Thai, inserted into `Localizable.xcstrings` by editing the file text at the place the file's own key order puts them (not by re-dumping JSON; `theCatalogsAreInTheLayoutXcodeWrites` names the first wrong line). Then run `python3 Marauders-ios/Scripts/find-plain-strings.py` from the repository root (by hand, not part of the build): it must print no line from a file this task changed.
- [ ] **Step 5: Run green.** `bash …/run-checked.sh t5.log MaraudersTests/LocalizationCatalogTests MaraudersTests/StringCatalogLayoutTests` plus the UI tests of Step 1, and the Map's that must not change: `testTheMapSexFilterShowsOnlyTheFriendsWhoMatch`, `testTheMapFramesTheFriendsWhoMatchWhenTheFilterChanges`, `MaraudersThaiUITests/testTheSexControlsAreThaiAndReachableAtTheLargestTextSize`, `MaraudersAccessibilityUITests/testTheMapPassesTheStableAudits` and `testTheFeedPassesTheStableAudits`. Expected: `verdict: PASS`.
- [ ] **Step 6: Docs.** `ARCHITECTURE.md`: the Feed section (the two buttons, the single choice each, All at every launch, the filters cleared at sign-in, sign-out, upload and open-in-feed, the empty answer and its identifiers, the shared sex menu and the renamed sheet, the Worker header). `README.md`: the Thai feed rows.
- [ ] **Step 7: Checkpoint.** `swift-format lint --strict` and `check-layers.sh --strict` clean; only this task's files changed; do not commit.

---

### Task 6: Check the whole, look at the screens, ask

**Files:** none new. This task reads, runs and reports.

- [ ] **Step 1: The Worker as a whole.** `( cd backend && npm test )`: every sub-command passes (`# fail 0`). Then the proof once more on the final tree: Task 2's commands. Expected: `0 FAIL`; the OLD run and every mutation still fail.
- [ ] **Step 2: The unit target as a whole,** run again if the first run has a known load red: `bash …/run-checked.sh t6-unit.log MaraudersTests`. Expected: `verdict: PASS`, and the `Test run with <N> tests` count is the baseline plus the tests of Tasks 3 and 4 (count them from the diffs).
- [ ] **Step 3: The UI tests that touch these screens,** as a background command (`run_in_background`): every UI test named in Task 5 Steps 1 and 5, and the Feed's older ones that the bar could disturb (`testFeedAvatarOpensPublicProfile`, `testFeedClipCanBeLikedAndUnliked`, `testFeedCommentsCanBeReadPostedAndDeleted`). Expected: `verdict: PASS`. A red that shows another pid or another account in its element dump is the owner's Run clash: run it again alone.
- [ ] **Step 4: Look at the screens** on my own simulator (the UI-test build with its launch arguments, `xcrun simctl io $SIM_UDID screenshot <file>`), and read each image: the Feed with both buttons, with the sex menu open, with a sex chosen and the empty answer, with the country sheet open and with a country chosen; each in English, in Thai and at the largest text size, and once on the smallest phone size the simulator offers. Report anything crowded, cut, or under the right-hand rail.
- [ ] **Step 5: Sweep the docs.** `grep -n "X-Feed-Author-Sex" ARCHITECTURE.md README.md` finds every row Tasks 1 and 5 changed and no row that still says the feed has no sex filter; the Status line of this plan says built and uncommitted; write the memory note for the Feed filter.
- [ ] **Step 6: Clean up.** Shut my simulator down (`xcrun simctl shutdown $SIM_UDID`); `.superpowers/feed-filter-proof/` stays (untracked).
- [ ] **Step 7: Ask the owner.** One question: commit these files (list them by path). Deploying the Worker and the TestFlight build are separate decisions of his; say that the Worker goes first. Say what was not checked: a real iPhone, VoiceOver by hand, Neon itself before the deploy, and the Thai texts (his to review).

## Not in this plan

The privacy policy and the App Privacy answers (browsing posts by sex is one more thing for them: the owner's call); App Review's view of it; deploying the Worker; a TestFlight build; remembering a filter after the app closes; several countries or sexes at once; filters on profile grids; the Map's clip pins and country button; any change to production data.
