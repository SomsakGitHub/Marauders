# Ranked Feed Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Built natively in one session on the branch `ranked-feed` (cut from `8d220f4`) and committed as `8f787dc` (the ADR's status line fixed in `d55ffd0`); merged into `main` as a fast-forward and pushed on 2026-12-12, and the Worker was deployed to production the same day (version `0f44f3d4`, the one before it `76174056`). The record is `docs/adr/022-ranked-feed.md`; the boxes below were not ticked as the work went.

**Goal:** `GET /v1/feed?seed=N` returns a weighted shuffle that is fixed for one launch, the app asks for it on every page of a launch, and a clip the viewer has just uploaded goes first.

**Architecture:** The Worker orders a page by an exponential race: key = `−ln(u) / w`, ascending, then by id; `u` comes from a hash of the post's id and the seed, `w = F × L × R` (new, likes, followed) from rows that do not move inside the hour (the ranking clock). One derived-table statement per page kind, the hidden rule in the outer WHERE as today. The app draws a `UInt32` seed per launch and per session change and sends it with every feed request (never the map's). No seed means today's order, unchanged.

**Tech Stack:** Cloudflare Worker in TypeScript (`@neondatabase/serverless`, `node:test`, esbuild, a fake driver); PostgreSQL on Neon; SwiftUI app (Swift Testing, iOS 27.2 simulator).

**Spec:** `docs/superpowers/specs/2026-12-12-ranked-feed-design.md` (approved 2026-12-12). Read it first: the numbers, the reasons and the owner's calls are there.

## Global Constraints

- **Nothing is committed, pushed or deployed** until the owner says so in words. Each task ends with a checkpoint (`git status`, `git diff --stat`), not a commit; the owner is asked once at the end (Task 7).
- No migration, no new field in the answer, no new user-facing string.
- No seed means today's statements **byte for byte**: installed builds, `/v1/map/clips` and every existing test stay as they are. `/v1/map/clips` ignores `seed` (it is not even validated there). The profile grid is untouched.
- The numbers, in one block `FEED_RANK` in `backend/src/db/feed.ts`: new `F = 1 + 3 × 0.5^(age_hours / 24)`, likes `L = 1 + 0.5 × ln(1 + likes)`, followed `R = 1 + 2` (3 when the signed-in viewer follows the author, else 1; a guest has no follows). A boost of 0 switches its factor off. Age never goes below 0. Likes and follows count only if made at or before the ranking clock.
- The ranking clock is the Worker's time rounded down to the hour, computed in the Worker and bound as a parameter. The app sends no time.
- Seed: an integer 0 to 4294967295 (`UInt32` in the app, the decimal string `"4242"` in the Worker, where `parseFeedSeed` returns it without leading zeros). Ranked order: `ORDER BY rank_key, id`, ascending.
- Statements are written out whole (the driver composes no fragments). A statement that lists a page has no `WITH`, one `LIMIT` at the end, and the hidden rule (`NOT EXISTS` over `user_blocks` and `reports`, the viewer bound in each place) in the WHERE before the final `ORDER BY`; the cursor's own place is read from `feed_videos` without the rule.
- The app seed is sent on feed requests only, never on the map's; `reload()` keeps the seed; a session change (sign-in, sign-out) draws a new one.
- Worker tests: `cd backend && npm run typecheck && npm run test:moderation` (the runner picks up every `test/moderation/*.test.ts` by itself). App tests: Swift Testing on an iOS 27.2 simulator **of the builder's own** (never the owner's Run simulator), through `.superpowers/test-scripts/run-checked.sh` (see its `README.txt`; `SCRATCH` is the session scratchpad, `SIM_UDID` the builder's simulator). The last line it prints is the verdict.

## Review Focus

Failure modes the spec implies and the tasks' main tests do not exercise; each has its test in the task named.

1. **A cursor post that no longer exists or that the viewer has since hidden.** Deleted: an empty page, as today. Hidden: still a place to page from. (Task 2 text test; Task 3 proof.)
2. **A guest.** No viewer means the follow factor is 1 and no SQL error from a null viewer. (Task 2 values test; Task 3 proof.)
3. **A post made after the ranking clock, and a like or follow made after it.** Age is clamped to 0 (a post made 20 minutes after the clock weighs as much as one made at it, not more); the like or follow does not move that launch's order. (Task 2 text test; Task 3 proof.)
4. **A seed at its edges.** `"0"`, `"007"`, `"4294967295"` are valid, `"4294967296"` and 11 digits are not. (Task 1.)
5. **An upload while the feed is not loaded, or when the reload already holds the clip lower down.** The first is left alone, the second is moved to the front, not duplicated. (Task 6.)

---

### Task 1: The seed, the numbers and the clock (Worker, pure functions)

**Files:**
- Modify: `backend/src/validation.ts` (next to `parseFeedCursor`)
- Modify: `backend/src/db/feed.ts` (near `UPLOAD_AUTHOR_NAME`)
- Create: `backend/test/moderation/rankedFeed.test.ts` (Tasks 1 and 2 share it: the hidden-rule helpers live beside it and the runner finds it by itself)

**Interfaces:**
- Produces, in `validation.ts`: `export const FEED_SEED_MAX = 4294967295` and `export function parseFeedSeed(raw: string | null): string | null`. `null` or `""` gives `null`; otherwise only digits, at most 10, at most `FEED_SEED_MAX`, returned as `String(Number(raw))` (no leading zeros); anything else throws `FeedValidationError("seed must be an integer from 0 to 4294967295")`.
- Produces, in `feed.ts`: `export const FEED_RANK = { newBoost: 3, newHalfLifeHours: 24, likeBoost: 0.5, followBoost: 2 } as const` and `export function rankingClock(now: Date): string` (ISO 8601 of `now` rounded down to the hour).

- [ ] **Step 1: Write the failing tests** in `rankedFeed.test.ts`:

```ts
import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { FEED_RANK, rankingClock } from "../../src/db/feed";
import { FeedValidationError, parseFeedSeed } from "../../src/validation";

const SEED_MESSAGE = "seed must be an integer from 0 to 4294967295";

describe("parseFeedSeed", () => {
  it("is null when the seed is absent or empty", () => {
    assert.equal(parseFeedSeed(null), null);
    assert.equal(parseFeedSeed(""), null);
  });
  it("keeps a seed from 0 to 4294967295 and drops leading zeros", () => {
    assert.equal(parseFeedSeed("0"), "0");
    assert.equal(parseFeedSeed("007"), "7");
    assert.equal(parseFeedSeed("4294967295"), "4294967295");
  });
  for (const raw of ["4294967296", "12345678901", "-1", "1.5", "abc", " 5", "5 ", "0x10"]) {
    it(`refuses ${JSON.stringify(raw)} with a 400 and one message`, () => {
      assert.throws(() => parseFeedSeed(raw), (error) => error instanceof FeedValidationError && error.status === 400 && error.message === SEED_MESSAGE);
    });
  }
});

describe("rankingClock and FEED_RANK", () => {
  it("rounds the time down to the hour", () => {
    assert.equal(rankingClock(new Date("2026-12-12T14:59:59.999Z")), "2026-12-12T14:00:00.000Z");
    assert.equal(rankingClock(new Date("2026-12-12T15:00:00.000Z")), "2026-12-12T15:00:00.000Z");
  });
  it("holds the numbers of the design", () => {
    assert.deepEqual({ ...FEED_RANK }, { newBoost: 3, newHalfLifeHours: 24, likeBoost: 0.5, followBoost: 2 });
  });
});
```

- [ ] **Step 2: Run to see it fail.** `cd backend && npm run test:moderation` → fails to build: no matching export `parseFeedSeed`, `FEED_RANK`, `rankingClock`.
- [ ] **Step 3: Implement** `parseFeedSeed` and `FEED_SEED_MAX` in `validation.ts`, then `FEED_RANK` (with a comment that the numbers are first guesses from the spec and a boost of 0 switches a factor off) and `rankingClock` in `feed.ts`.
- [ ] **Step 4: Run to see it pass.** `cd backend && npm run typecheck && npm run test:moderation` → exit 0, every existing moderation test still green.
- [ ] **Step 5: Checkpoint.** `git status --short` shows exactly the three files above; no commit.

---

### Task 2: The ranked statements and the route (Worker)

**Files:**
- Modify: `backend/src/db/feed.ts` (`listFeedVideos` and the ranked statements)
- Modify: `backend/src/index.ts` (`handleFeed`)
- Modify: `backend/test/moderation/rankedFeed.test.ts`
- Modify: `ARCHITECTURE.md` (the `GET /v1/feed` row, line 44) and `README.md` (the `/v1/feed` row near line 175 and the paragraph near line 340): one clause each, saying that `seed` (`/v1/feed` only) gives a weighted shuffle fixed by the seed, what the three weights are, that the clock is the Worker's hour, and that without a seed or on the map the order is newest first as before.

**Interfaces:**
- Consumes: `parseFeedSeed`, `FEED_RANK`, `rankingClock` (Task 1); from `test/moderation/support.ts`: `assertHiddenRule`, `assertPageIsCutAfterTheRule`, `blockRule`, `reportRule`, `folded`, `statement`, `call`, `tokenFor`, `env`, `VIEWER`, `VIDEO`; from `test/fakes/neon.ts`: `queries`, `resetFakeNeon`, `respondWith`, `type Query`.
- Produces: `listFeedVideos(databaseUrl: string, limit: number, cursor: string | null, country?: string | null, viewerId?: string | null, seed?: string | null, now?: Date): Promise<FeedItemJson[]>`. `seed` non-null runs a ranked statement with `rankingClock(now)` (`now` defaults to `new Date()`); null runs today's statements, text unchanged.

**The statement (the algorithm the tests cannot dictate).** `SCORE(p)` is one expression, written out in each place it is used, with `p` the post's alias (`v` in the page, `k` in the cursor's subquery) and nine placeholders in the order they appear below: seed, `newBoost`, clock, `newHalfLifeHours`, `likeBoost`, clock, `followBoost`, viewer, clock:

```sql
-ln(((('x' || substr(md5(p.id::text || ':' || ${seed}::text), 1, 13))::bit(52)::bigint)::float8 + 0.5) / 4503599627370496.0)
  / ( (1 + ${newBoost}::float8 * power(0.5::float8, greatest(0::float8, extract(epoch FROM (${clock}::timestamptz - p.created_at))::float8) / 3600.0 / ${newHalfLifeHours}::float8))
    * (1 + ${likeBoost}::float8 * ln(1 + (SELECT count(*) FROM video_likes l WHERE l.video_id = p.id AND l.created_at <= ${clock}::timestamptz)::float8))
    * (1 + ${followBoost}::float8 * (CASE WHEN EXISTS (SELECT 1 FROM user_follows f WHERE f.follower_user_id = ${viewerId}::uuid AND f.followed_user_id = p.owner_user_id AND f.created_at <= ${clock}::timestamptz) THEN 1 ELSE 0 END)::float8) )
```

The page. Its inner select list is the existing statements' list, expression for expression (copy it from `listFeedVideos`), plus `v.owner_user_id` and `rank_key`. The first page has no cursor line; the cursor line sits between the country line and the `NOT EXISTS` pair, and its alias is `k`, not `c`, which `comment_count` uses:

```sql
SELECT s.id, s.stream_url, s.latitude, s.longitude, s.author_name, s.avatar_url, s.caption, s.audio_assessment, s.photo_urls, s.country, s.like_count, s.comment_count
FROM (
  SELECT v.id, v.stream_url, v.latitude, v.longitude, v.owner_user_id, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
    (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
    (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count,
    SCORE(v) AS rank_key
  FROM feed_videos v
  LEFT JOIN app_users u ON u.id = v.owner_user_id
) s
WHERE (${country}::text IS NULL OR s.country = ${country})
  AND (s.rank_key, s.id) > (SELECT SCORE(k), k.id FROM feed_videos k WHERE k.id = ${cursor}::uuid)
  AND NOT EXISTS (SELECT 1 FROM user_blocks b
    WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = s.owner_user_id)
      OR (b.blocker_user_id = s.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
  AND NOT EXISTS (SELECT 1 FROM reports r
    WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = s.id)
ORDER BY s.rank_key, s.id
LIMIT ${limit}
```

So the values are `[...score, country, country, viewer, viewer, viewer, limit]` for the first page and `[...score, country, country, ...score, cursor, viewer, viewer, viewer, limit]` after a cursor. Only `/v1/feed` is ranked: `handleFeed` parses `seed` (inside the same `try` as the other parameters) when `url.pathname === "/v1/feed"`, and passes `null` on `/v1/map/clips`.

- [ ] **Step 1: Write the failing tests** (added to `rankedFeed.test.ts`). Add `listFeedVideos` to its import from `../../src/db/feed`; import `queries, resetFakeNeon, respondWith, type Query` from `../fakes/neon` and `VIDEO, VIEWER, assertHiddenRule, assertPageIsCutAfterTheRule, blockRule, call, env, folded, reportRule, statement, tokenFor` from `./support`; give each new `describe` a `beforeEach(() => resetFakeNeon())`. The statement tests call `listFeedVideos` directly with a fixed `now`, so they need neither a token nor a mocked clock; the route tests go through `call`:

```ts
const SEED = "4242";
const NOW = new Date("2026-12-12T14:37:12.000Z");
const CLOCK = "2026-12-12T14:00:00.000Z"; // NOW rounded down to the hour
const CURSOR = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const RANKED = /AS rank_key/;
const ORDER = "ORDER BY s\\.rank_key, s\\.id";
const COLUMNS = ["id", "stream_url", "latitude", "longitude", "author_name", "avatar_url", "caption", "audio_assessment", "photo_urls", "country", "like_count", "comment_count"];
// The nine placeholders of one SCORE expression, in the order the SQL above writes them.
const score = (viewer: string | null) => [SEED, FEED_RANK.newBoost, CLOCK, FEED_RANK.newHalfLifeHours, FEED_RANK.likeBoost, CLOCK, FEED_RANK.followBoost, viewer, CLOCK];
// What the two statements bind for listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW).
const valuesOf = (viewer: string | null, cursor: string | null) =>
  cursor === null
    ? [...score(viewer), "TH", "TH", viewer, viewer, viewer, 2]
    : [...score(viewer), "TH", "TH", ...score(viewer), cursor, viewer, viewer, viewer, 2];

const clip = { id: VIDEO, stream_url: "https://media.test/clip.m3u8", latitude: null, longitude: null, country: "TH", author_name: "@alice", avatar_url: null, caption: null, audio_assessment: null, like_count: 0, comment_count: 0 };
/** One clip for any statement that lists clips, ranked or not; nothing for a viewer's likes and author relations. */
function script(): void {
  respondWith((query) => {
    if (/FROM video_likes WHERE user_id/.test(query.text) || /AS posted_by_viewer/.test(query.text)) return [];
    if (/FROM feed_videos v\s+LEFT JOIN/.test(query.text)) return [clip];
    throw new Error(`unexpected statement: ${query.text}`);
  });
}
async function asViewer(path: string, viewer: string | null): Promise<Response> {
  return call("GET", path, viewer === null ? null : await tokenFor(viewer));
}
async function rankedPage(viewer: string | null, cursor: string | null): Promise<Query> {
  resetFakeNeon();
  await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW);
  const found = statement(RANKED);
  assert.ok(found, "no ranked statement was run");
  return found;
}
```

  Tests 1 to 6 run `for` each viewer (`VIEWER`, `null`) and each cursor (`null`, `CURSOR`) against `rankedPage`; each `it(...)` is named as quoted:
  1. `"hides what the viewer cannot see, cuts after the rule, and binds every value in order"`: `assertHiddenRule(feed, { viewer, reports: "clip" })`; `assert.deepEqual(feed.values, valuesOf(viewer, cursor))`; `folded(feed.text)` matches `blockRule("s.owner_user_id")` and `reportRule("clip", "s.id")`; `assertPageIsCutAfterTheRule(feed.text, ORDER)`; the text does not contain `sort_order`.
  2. `"returns every column the mapper reads"`: for each name in `COLUMNS`, the text before the first `FROM (` matches `new RegExp(`\\bs\\.${name}\\b`)`.
  3. `"scores the cursor with the same expression as the page"` (cursor pages only): from `folded(text)` take the first group of `/(-ln\(.+?\)) AS rank_key/` and the first group of `/> \(\s*SELECT (-ln\(.+?\)), k\.id FROM feed_videos k WHERE k\.id = \?::uuid\s*\)/`; after `.replace(/\bk\./g, "v.")` on the second they are equal.
  4. `"reads the cursor's place from feed_videos alone"` (cursor pages only): the second match above contains neither `user_blocks`, `reports` nor `s.`.
  5. `"counts only likes and follows made at or before the ranking clock, and never lets the age go below 0"`: the text contains `l.created_at <= ?::timestamptz`, `f.created_at <= ?::timestamptz` and `greatest(0::float8,`.
  6. `"asks a guest the same text as a viewer, with null where the viewer was"`: for each cursor, the viewer's and the guest's `text` are equal, and `valuesOf(VIEWER, cursor)` with each `VIEWER` replaced by `null` equals `valuesOf(null, cursor)`.
  7. `"runs one statement for a guest and three for a viewer, the seed first among the values"`: `script()`, `asViewer("/v1/feed?limit=2&country=TH&seed=4242", viewer)` answers 200, `queries.length` is 1 (guest) or 3 (viewer), and `statement(RANKED)?.values[0] === "4242"`.
  8. `"leaves today's statements alone without a seed, and on the map even with one"`: for each of `/v1/feed?limit=2`, `/v1/map/clips?limit=2&seed=4242` and `/v1/map/clips?limit=2&seed=abc`: `script()`, a guest's request answers 200 with exactly one statement, whose `folded` text matches `/ORDER BY v\.sort_order DESC, v\.created_at DESC, v\.id DESC LIMIT \?\s*$/` and does not contain `rank_key`.
  9. `"answers 400 for a bad seed on /v1/feed and asks the database nothing"`: `asViewer("/v1/feed?seed=abc", null)` answers 400 with the body `{ error: "seed must be an integer from 0 to 4294967295" }` and `queries.length === 0`.

- [ ] **Step 2: Run to see it fail.** `cd backend && npm run typecheck` fails (`listFeedVideos` takes 5 arguments, not 7) and `npm run test:moderation` fails on "no ranked statement was run" and the 400 test.
- [ ] **Step 3: Implement** `listFeedVideos(..., seed, now)` in `feed.ts`: with `seed !== null` it picks the first-page or the after-cursor ranked statement (each written out whole, as above); with null it runs the existing code, untouched. Extend the doc comment above `listFeedVideos` with what a seed does. Then `handleFeed` in `index.ts` as described. Then the two doc clauses.
- [ ] **Step 4: Run to see it pass.** `cd backend && npm test` (the whole Worker suite, which includes `test:feed`, the guard that the no-seed statements did not change) → exit 0.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit. The SQL has not run on a real PostgreSQL yet: say so in the report.

---

### Task 3: Proof on a real PostgreSQL (held for the owner's yes)

**Files:** none in the repo. Everything lives in `$SCRATCH/pglite-proof/` (the scratchpad is cleared at a restart; keep nothing there that must survive).

**Interfaces:** Consumes `listFeedVideos` and `FEED_RANK` from Task 2.

- [ ] **Step 1: Ask the owner**, in Thai and naming the download: run the PGlite proof of the ranked feed? It installs `@electric-sql/pglite` (about 27 MB) into the scratchpad with `npm install --ignore-scripts`, touches nothing in the repo and sends nothing out. Wait for his yes. If he says no: write "not proven on a real PostgreSQL" into the ADR (Task 7) and the final report, and do not recommend a deploy.
- [ ] **Step 2: Build the harness**, as the proof of migration 028 did: `esbuild` bundles `backend/src/db/feed.ts` with `@neondatabase/serverless` swapped for a shim that sends the statement as `$1, $2…` with its values to PGlite; PGlite loads the `pgcrypto` contrib module and applies `backend/sql/001` to `028` unchanged.
- [ ] **Step 3: Write `proof-ranked.mjs`** and run it. About 120 posts by 8 authors with `created_at` spread over 30 days (some at the ranking clock, some 30 minutes after it), different like counts, a viewer who follows 2 authors, blocks one author and reported one post. Checks (a fixed list of seeds `1…2000`, so the result is the same on every run):
  1. **Coverage:** paging with limit 17 by cursor until a short page returns every visible post exactly once, for the viewer and for a guest; nothing blocked or reported appears.
  2. **Determinism:** the same seed twice gives the same order; seeds 1 and 2 give different orders.
  3. **Weights:** the share of seeds in which each post comes first matches `w / Σw` (with `w` from `FEED_RANK`, the age taken from the clock, likes and follows counted as of the clock) within 5 standard errors, for the five heaviest and the five lightest posts; a post made 30 minutes after the clock weighs the same as one made at it.
  4. **The clock:** a like and a follow made after the clock leave the order of every seed in `1…50` unchanged; the same like and follow made before it change the order of at least one.
  5. **The cursor:** a cursor the viewer has hidden still pages and returns what follows it; a cursor that was deleted returns `[]`.
  6. **Edges:** an empty table answers `[]` without error; a table of one post answers that post once; a guest with a seed raises no error.
  7. **Control:** with no seed the order is `sort_order DESC, created_at DESC, id DESC`.
  Expected: `N checks, 0 failures`, the same over three runs.
- [ ] **Step 4: Report** the output. A failed check is a bug in Task 2's SQL: add a text test that would have caught it where the text can show it, fix, run Task 2's Step 4 and this proof again.

---

### Task 4: The seed reaches the request (app)

**Files:**
- Modify: `Marauders-ios/Marauders/Data/API/APIConfiguration.swift` (`feedRequestURL`)
- Modify: `Marauders-ios/Marauders/Data/API/FeedAPIClient.swift` (`fetchFeed` and the two private functions it calls)
- Modify: `Marauders-ios/Marauders/Domain/Repositories/FeedRepository.swift`
- Modify: `Marauders-ios/Marauders/Data/Repositories/DefaultFeedRepository.swift`
- Modify: `Marauders-ios/Marauders/Domain/UseCases/FetchFeedUseCase.swift`
- Modify: `Marauders-ios/MaraudersTests/Support/TestDoubles.swift` (`RecordingFeedRepository`)
- Test: `Marauders-ios/MaraudersTests/FeedAPIClientTests.swift`, `Marauders-ios/MaraudersTests/FetchFeedUseCaseTests.swift`
- Modify: `ARCHITECTURE.md` (the `FeedAPIClient` row near line 731): `seed` is sent on the feed, never on the map.

**Interfaces:**
- Produces: `APIConfiguration.feedRequestURL(limit:cursor:country:forMap:seed: UInt32? = nil)` adds `seed=<decimal>` only when `seed != nil && !forMap`. `FeedAPIClient.fetchFeed(limit: Int = 20, cursor: UUID? = nil, country: String? = nil, forMap: Bool = false, seed: UInt32? = nil) async throws -> FeedPage`. `FeedRepository` gains the requirement `func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?) async throws -> FeedPage` with an extension default that calls `fetchFeed(limit:cursor:country:)` and drops the seed (so every existing double and `UITestFeedRepository` compile unchanged and ignore it); `DefaultFeedRepository` overrides it to pass the seed on. `FetchFeedUseCase.execute(limit: Int? = nil, cursor: UUID? = nil, country: String? = nil, seed: UInt32? = nil) async throws -> FeedPage` forwards it; `executeMap` never does.
- Produces, in the test double: `RecordingFeedRepository.seeds: [UInt32?]` (one entry per feed request, `private(set)`); its 2- and 3-argument methods forward to the 4-argument one with `seed: nil`, which is the one that records, so `fetchCount` still counts each request once.

- [ ] **Step 1: Write the failing tests.**

```swift
// FeedAPIClientTests, inside the existing struct (it already holds SignedInAuthorization and the stubbed session idiom)
private func requestSent(by call: (FeedAPIClient) async throws -> FeedPage) async throws -> URLRequest? {
    var capturedRequest: URLRequest?
    let session = StubURLSessionFactory.make { request in
        capturedRequest = request
        return (StubURLSessionFactory.httpResponse(for: request, statusCode: 200), Data("{\"items\":[]}".utf8))
    }
    defer { StubURLSessionFactory.reset(session) }
    _ = try await call(FeedAPIClient(session: session, authorization: SignedInAuthorization()))
    return capturedRequest
}
private static func queryValue(_ name: String, in request: URLRequest?) -> String? {
    guard let url = request?.url else { return nil }
    return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
}

@Test func fetchFeedSendsTheSeedWhenGiven() async throws {
    let request = try await requestSent { try await $0.fetchFeed(seed: 4_000_000_000) }
    #expect(request?.url?.path == "/v1/feed")
    #expect(Self.queryValue("seed", in: request) == "4000000000")
}
@Test func fetchFeedSendsNoSeedUnlessItIsGiven() async throws {
    let request = try await requestSent { try await $0.fetchFeed() }
    #expect(Self.queryValue("seed", in: request) == nil)
}
@Test func theMapNeverSendsASeed() async throws {
    let request = try await requestSent { try await $0.fetchFeed(country: "th", forMap: true, seed: 7) }
    #expect(request?.url?.path == "/v1/map/clips")
    #expect(Self.queryValue("seed", in: request) == nil)
}

// FetchFeedUseCaseTests, inside the existing struct
@Test func executeForwardsTheSeed() async throws {
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
    _ = try await FetchFeedUseCase(repository: repository).execute(seed: 99)
    #expect(repository.seeds == [99])
}
@Test func executeSendsNoSeedByDefaultAndTheMapNeverDoes() async throws {
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
    let useCase = FetchFeedUseCase(repository: repository)
    _ = try await useCase.execute()
    _ = try await useCase.executeMap()
    #expect(repository.seeds == [nil, nil])
}
@Test func aRepositoryThatDoesNotRankStillAnswersWhenAskedWithASeed() async throws {
    let page = try await FetchFeedUseCase(repository: OnlyTheBasicMethod()).execute(seed: 5)
    #expect(page.hasMore)
}
// and at file scope in FetchFeedUseCaseTests.swift: a repository with the one method every double has had until now
private struct OnlyTheBasicMethod: FeedRepository {
    func fetchFeed(limit: Int, cursor: UUID?) async throws -> FeedPage { FeedPage(items: [], hasMore: true) }
}
```

- [ ] **Step 2: Run to see them fail.** `SCRATCH=… SIM_UDID=… bash .superpowers/test-scripts/run-checked.sh task4-red.log MaraudersTests/FeedAPIClientTests MaraudersTests/FetchFeedUseCaseTests` → `verdict: FAIL` (compile error: extra argument `seed`).
- [ ] **Step 3: Implement** the signatures above, `seed` passed through `FeedAPIClient`'s private functions, the double's recording, and the one ARCHITECTURE.md clause.
- [ ] **Step 4: Run to see them pass.** Same command, log `task4-green.log` → `verdict: PASS`, and the test count is higher than 0.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit.

---

### Task 5: The view model owns the launch's seed (app)

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Feed/VideoFeedViewModel.swift`
- Test: `Marauders-ios/MaraudersTests/VideoFeedViewModelTests.swift`, `Marauders-ios/MaraudersTests/CachedFeedStartupTests.swift`

**Interfaces:**
- Consumes: `FetchFeedUseCase.execute(limit:cursor:country:seed:)`, `RecordingFeedRepository.seeds` (Task 4).
- Produces: `VideoFeedViewModel.init(fetchFeed: FetchFeedUseCase, pageSize: Int = 20, startupCache: (any FeedStartupCaching)? = nil, seedProvider: @escaping () -> UInt32 = { UInt32.random(in: .min ... .max) })` and `@ObservationIgnored private(set) var feedSeed: UInt32`, drawn in `init` and again in `resetForSessionChange()`. Every feed request of the view model passes it: `reload()`, `loadNextPage()`, `syncHeadWithServer()` and `refreshAfterCachedStart`. `loadMapClips` does not.

- [ ] **Step 1: Write the failing tests.**

```swift
// VideoFeedViewModelTests, inside the existing struct
@Test func everyFeedRequestOfALaunchCarriesTheSameSeed() async {
    let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clip], hasMore: true)))
    let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 1234 })
    await viewModel.reload()
    await viewModel.loadMoreIfNearEnd(currentIndex: 0)
    await viewModel.syncHeadWithServer()
    await viewModel.reload()
    #expect(repository.seeds == [1234, 1234, 1234, 1234])
}
@Test func aSessionChangeDrawsANewSeedAndAReloadKeepsIt() async {
    var drawn: [UInt32] = [1, 2, 3]
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
    let viewModel = VideoFeedViewModel(
        fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { drawn.removeFirst() })
    await viewModel.reload()
    await viewModel.reload()
    viewModel.resetForSessionChange()
    await viewModel.reload()
    #expect(repository.seeds == [1, 1, 2])
}
@Test func theMapPinsAreAskedForWithoutASeed() async {
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
    let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository), seedProvider: { 9 })
    await viewModel.loadMapClips(country: nil)
    #expect(repository.seeds == [nil])
}

// CachedFeedStartupTests, inside the existing struct (it has its own MemoryStartupCache)
@Test func theRefreshAfterACachedStartCarriesTheSeed() async throws {
    let cached = FeedVideo(streamURL: URL(string: "https://example.com/cached.mp4")!)
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [cached], hasMore: false)))
    let viewModel = VideoFeedViewModel(
        fetchFeed: FetchFeedUseCase(repository: repository), startupCache: MemoryStartupCache([cached]), seedProvider: { 77 })
    await viewModel.loadIfNeeded()
    let deadline = ContinuousClock.now + .seconds(2)
    while repository.fetchCount == 0 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
    #expect(repository.seeds == [77])
}
```

(`drawn` is a local `var` captured by an escaping closure that is not `Sendable`, which is fine: the view model calls it on the main actor, in `init` and in `resetForSessionChange()`.)
- [ ] **Step 2: Run to see them fail.** `… run-checked.sh task5-red.log MaraudersTests/VideoFeedViewModelTests MaraudersTests/CachedFeedStartupTests` → `verdict: FAIL` (extra argument `seedProvider`).
- [ ] **Step 3: Implement** the initializer parameter, `feedSeed`, the draw in `resetForSessionChange()`, and `seed: feedSeed` on the four calls to `fetchFeed.execute`.
- [ ] **Step 4: Run to see them pass** → `verdict: PASS`. Also run `MaraudersTests/AppCoordinatorTests` and `MaraudersTests/FetchFeedUseCaseTests` once: they must stay green.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit.

---

### Task 6: An uploaded post goes first (app)

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Feed/VideoFeedViewModel.swift`
- Modify: `Marauders-ios/Marauders/Presentation/Navigation/AppCoordinator.swift` (`handleUploadCompleted`)
- Test: `Marauders-ios/MaraudersTests/VideoFeedViewModelTests.swift`, `Marauders-ios/MaraudersTests/AppCoordinatorTests.swift`

**Interfaces:**
- Consumes: `VideoFeedViewModel.reload()`, `.loadState`, `.requestFocus(on:)`.
- Produces: `func placeFirst(_ video: FeedVideo)` on `VideoFeedViewModel`. When `loadState == .loaded` it moves the post to index 0 (the copy the list already holds wins over the one given; otherwise the given one is inserted); otherwise it does nothing. `handleUploadCompleted(uploaded:)` keeps its signature: after `reload()` it calls `placeFirst(uploaded)` for a non-nil `uploaded` and requests focus only when that post is then first.

- [ ] **Step 1: Write the failing tests.** In `VideoFeedViewModelTests`: `placeFirstMovesAPostTheListHoldsToTheFrontWithoutDuplicatingIt` (list `[a, b, c]`, `placeFirst(c)` gives ids `[c, a, b]`), `placeFirstAddsAPostTheListDoesNotHold` (`[a, b]` and `x` give `[x, a, b]`), `placeFirstLeavesAFeedThatHasNotLoadedAlone` (a repository that fails with `StubError.feedFailed`, `reload()`, `placeFirst(x)`: `videos.isEmpty`). In `AppCoordinatorTests`: **replace** `uploadCompletedDoesNotFocusAClipTheReloadDidNotReturn` (it pins the old rule) with `uploadCompletedPutsTheUploadedClipFirstEvenWhenThePageLeftItOut` (the reload returns `[other]`; afterwards `videos.map(\.id) == [uploaded.id, other.id]` and `focusVideoID == uploaded.id`); add `uploadCompletedMovesAClipTheReloadReturnedLowerDownToTheFront` (the reload returns `[other, uploaded]`; ids `[uploaded.id, other.id]`) and `uploadCompletedLeavesAFeedThatFailedToLoadAlone` (the double's `nextResult` is `.failure(StubError.feedFailed)`; `videos.isEmpty`, `focusVideoID == nil`, `router.selectedTab == .feed`). The other three coordinator tests stay as they are. One of the view model tests in full (the others differ only in the list the repository returns and the post given):

```swift
@Test func placeFirstMovesAPostTheListHoldsToTheFrontWithoutDuplicatingIt() async {
    let a = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
    let b = FeedVideo(streamURL: URL(string: "https://example.com/b.mp4")!)
    let c = FeedVideo(streamURL: URL(string: "https://example.com/c.mp4")!)
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [a, b, c], hasMore: false)))
    let viewModel = VideoFeedViewModel(fetchFeed: FetchFeedUseCase(repository: repository))
    await viewModel.reload()
    viewModel.placeFirst(c)
    #expect(viewModel.videos.map(\.id) == [c.id, a.id, b.id])
}
```
- [ ] **Step 2: Run to see them fail.** `… run-checked.sh task6-red.log MaraudersTests/VideoFeedViewModelTests MaraudersTests/AppCoordinatorTests` → `verdict: FAIL` (no `placeFirst`).
- [ ] **Step 3: Implement** `placeFirst` and the `handleUploadCompleted` change. Doc comment on `placeFirst`: a ranked page may not hold the post just uploaded, so it is put first.
- [ ] **Step 4: Run to see them pass** → `verdict: PASS`.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit.

---

### Task 7: The decision record and the whole-branch check

**Files:**
- Create: `docs/adr/022-ranked-feed.md` (shaped like `021-caption-translation.md`: Status, Date, Scope, Context, Decision, Alternatives, Consequences, Verification)
- Modify: `docs/adr/README.md` (one index row) and `ARCHITECTURE.md` where it describes the feed's paging and the upload hand-off (search `VideoFeedViewModel` and `handleUploadCompleted`): the seed per launch, the post just uploaded first.

- [ ] **Step 1: Write ADR-022.** Decision: the weighted shuffle, the three factors and their numbers, the ranking clock, seed per launch, no seed means newest first, the map and profile unchanged, the upload goes first. Consequences, honestly: the numbers are guesses (5 posts in production on 2026-12-12); every page scores every post (O(posts)); a mid-launch unlike, unfollow, deletion or the clock reaching the next hour can repeat or skip a post for the rest of that launch; a deleted cursor post gives an empty page, as before; opening a map pin may walk more pages; the viewer may meet the same few posts again on a small catalog. Verification: say whether Task 3's proof ran; **not checked:** a real iPhone, a TestFlight build, the order on a real catalog, the UI target.
- [ ] **Step 2: Run the whole check.**
  - `cd backend && npm test` → exit 0.
  - `SCRATCH=… SIM_UDID=… bash .superpowers/test-scripts/run-checked.sh final-unit.log MaraudersTests` → `verdict: PASS`. On this machine a whole run can show `AuthViewModelAccountDeletionTests.itMakesNoCallToTheWorker` or `AuthLogBridgeTests…` red at HEAD too; before blaming this change, run the same target on `git archive HEAD` in another directory and compare.
  - `swift-format lint --strict` on the changed Swift files and `Marauders-ios/Scripts/check-layers.sh --strict` → exit 0; `git diff --check` → exit 0.
  - The UI target is not run (no UI path changes: `UITestFeedRepository` ignores the seed and uploads do not run under UI tests); say so. About 49 minutes if the owner asks.
- [ ] **Step 3: Report to the owner**, in Thai: what is done, what ran and what did not (the SQL on a real PostgreSQL if Task 3 was not run; a phone; TestFlight; the UI target), the numbers he can tune, and the two steps that wait for his words: the commit (suggested: one for the Worker and docs, one for the app, or one together), then the Worker deploy before the app build. Ask with the word *commit* in the question.
