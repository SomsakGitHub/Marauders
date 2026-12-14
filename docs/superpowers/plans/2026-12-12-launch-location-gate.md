# Launch Location Gate Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Built natively in one session on the branch `launch-location-gate` (cut from `d55ffd0`) and committed as `220ceda`; merged into `main` as a fast-forward and pushed on 2026-12-13, and the Worker was deployed to production the same day (version `7a3e0891`, since replaced as the live Worker by `f0ad8ae6`). The record is `docs/adr/023-launch-location-gate.md`; the boxes below were not ticked as the work went.

**Goal:** The app asks for While Using location at launch and shows nothing else until it is allowed; every feed request of the launch carries a coarse position; the Worker puts up to 5 popular posts within 50 km first and goes on with ADR-022's shuffle.

**Architecture:** In the app, a `LaunchLocationGate` reads the permission and one rounded position; `AppRootView` shows a block screen instead of the app while the permission is denied; the feed model holds its first load until the gate has decided and sends the position as `X-Viewer-Position` with every seeded `/v1/feed` request. In the Worker, `listFeedVideos` runs a second pair of ranked statements when a seed and a position are both present: a window function over the visible candidates picks the lead list, and the order is `(lead slot, rank_key, id)`, one total order, so keyset paging works for any page size.

**Tech Stack:** Cloudflare Worker in TypeScript (`@neondatabase/serverless`, `node:test`, esbuild, a fake driver); PostgreSQL on Neon; SwiftUI app (Swift Testing, XCUITest, iOS 27.2 simulator); CoreLocation.

**Spec:** `docs/superpowers/specs/2026-12-12-launch-location-gate-design.md` (approved 2026-12-12). Read it first: the reasons and the owner's calls are there. `docs/adr/022-ranked-feed.md` is the shuffle this builds on.

## Global Constraints

- **Nothing is committed, pushed or deployed** until the owner says so in words. Each task ends with a checkpoint (`git status --short`, `git diff --stat`), not a commit; the owner is asked once at the end (Task 8), with the word *commit* in the question.
- **The tree is not clean.** `ARCHITECTURE.md`, `README.md`, `Marauders-ios/Marauders/Presentation/Map/MapClipClustering.swift` and `Marauders-ios/MaraudersTests/MapClipClusteringTests.swift` hold the owner's uncommitted map work: never revert, reformat or restage them; add this plan's doc lines with Edit on top of what is there. `.superpowers/` and several specs and plans are untracked on purpose (`.superpowers/` is never committed).
- No migration. No new field in the answer. The CORS header list in `withCors` stays as it is (a native client only).
- **The numbers**, one block `FEED_NEAR = { leadCount: 5, radiusKm: 50, minLikes: 1 }` in `backend/src/db/feed.ts` next to `FEED_RANK`; a lead count of 0 switches the list off.
- **The lead list:** up to 5 posts chosen among the posts the viewer can see (the same country filter and hidden rule as the page, applied **before** the choice), with coordinates within 50 km of the position by great-circle distance, and at least 1 like counted **now** (not at the ranking clock); ordered likes descending, then newest first, then id descending. A post without coordinates cannot lead. Everybody else keeps ADR-022's order. **No position, or no seed, runs ADR-022's statements with their text unchanged.**
- **The position:** header `X-Viewer-Position: <lat>,<lng>`. The app rounds to two decimals and sends it only on `/v1/feed` requests that carry a seed, never on the map's. The Worker rounds again, binds it, stores it nowhere. On `/v1/feed` a malformed header is a 400 `position must be "lat,lng"` (with or without a seed); a valid one without a seed is ignored; `/v1/map/clips` never reads it. No log line, analytics event or error text carries a coordinate (the gate logs state names only).
- **Statements are written out whole** (the driver composes no fragments). A statement that lists a page has no `WITH`, exactly one `LIMIT` at the end, and the hidden rule (`NOT EXISTS` over `user_blocks` and `reports`, the viewer bound in each place) before the final `ORDER BY`. The distance clamps its `asin` argument (`least(1, …)`) and its `sqrt` argument (`greatest(0, …)`), so one bad row cannot fail every page.
- **The gate:** `notDetermined` asks `requestWhenInUseAuthorization()` once for as long as the status stays `notDetermined`; While Using and Always pass; `denied` and `restricted` block. The position is read with `desiredAccuracy = kCLLocationAccuracyKilometer` and `requestLocation()`, rounded to two decimals; an error or 2 s without an answer, counted from that `requestLocation()`, gives `ready(nil)`: **the gate checks the permission, not the fix**. It reads the status again when the app becomes active and when the system reports a change. The block screen **replaces** the app (no player behind it, nothing heard), copies `UpdateRequiredView`'s look, has no dismiss, scrolls, and the gate sits inside `AppRootView`, after the update screen. The first feed load, the restore of the saved clips included, waits for the gate and the splash stays up meanwhile.
- **UI tests:** under `UITEST` the gate passes at once with the Bangkok coordinate 13.7563, 100.5018; the launch argument `UITEST_LAUNCH_LOCATION_DENIED` shows the block screen (not `UITEST_LOCATION_DENIED`, which already means denied on the sign-in sheet).
- **Strings:** English and Thai for every new catalog key; `NSLocationWhenInUseUsageDescription` changes in `InfoPlist.xcstrings` (en, th) **and** in both `INFOPLIST_KEY_NSLocationWhenInUseUsageDescription` lines of `Marauders-ios/Marauders.xcodeproj/project.pbxproj` (a test pins them equal). Catalogs keep Xcode's layout (`"key" : value`). The Thai wording is the owner's to review.
- **Tests.** Worker: `cd backend && npm run typecheck && npm run test:moderation` (the runner picks up every `test/moderation/*.test.ts`). App: Swift Testing and XCUITest on an iOS 27.2 simulator **of the builder's own** (never the owner's Run simulator or his phone), through `.superpowers/test-scripts/run-checked.sh <log> <ids…>` with `SCRATCH` (the session scratchpad) and `SIM_UDID` set; the script mirrors `Marauders-ios/` as it is, edits included, and the last line it prints is the verdict. Ids are `MaraudersTests/<Suite>` or `MaraudersUITests/<Class>/<method>`.

## Review Focus

Failure modes the spec implies and the main tests do not exercise; each has its test in the task named.

1. **A guest with a position.** No viewer: the follow factor is 1, the hidden rule binds null, no SQL error, and the lead list is the same as a viewer's without blocks. (Task 2 text test for both viewers; Task 3 proof.)
2. **A position with nothing liked near it, or fewer than 5 posts that qualify.** The page is ADR-022's order exactly (no empty page, no gap), and with one qualifying post that post leads alone. (Task 3 proof: a position at (−45, 0), and Tokyo.)
3. **The places the distance formula breaks.** A post at the exact antipode (the `asin` argument can round above 1), a position near a pole, a pair of posts either side of the antimeridian, and posts at 49.9 and 50.1 km. (Task 3 proof.)
4. **A cursor on a lead post, or one the viewer has hidden or that was deleted.** Page sizes 1 to 7, where a cursor can be a lead: no post twice, none skipped; a deleted cursor gives an empty page; a hidden one still pages as an ordinary post. (Task 3 proof.)
5. **The gate losing the permission or the fix at the wrong moment.** Revoked while the position is being read, a fix that arrives after the 2 s, a failure, an invalid fix, the system answering twice, Allow Once lapsing back to `notDetermined`. (Task 5.)

---

### Task 1: The position and the numbers (Worker, pure functions)

**Files:**
- Modify: `backend/src/validation.ts` (after `parseFeedSeed`)
- Modify: `backend/src/db/feed.ts` (next to `FEED_RANK`)
- Create: `backend/test/moderation/nearFeed.test.ts` (Tasks 1 and 2 share it)

**Interfaces:**
- Produces, in `validation.ts`: `export type ViewerPosition = { latitude: number; longitude: number }` and `export function parseViewerPosition(raw: string | null): ViewerPosition | null`. `null` or `""` gives `null`. Otherwise `raw` must match `/^-?\d{1,3}(\.\d{1,9})?,-?\d{1,3}(\.\d{1,9})?$/`, the latitude must lie in −90…90 and the longitude in −180…180 (checked on the parsed numbers, before rounding), and the result is both rounded to two decimals with `Math.round(x * 100) / 100`, a −0 turned into 0. Anything else throws `FeedValidationError('position must be "lat,lng"')`.
- Produces, in `feed.ts`: `export type FeedNear = { readonly leadCount: number; readonly radiusKm: number; readonly minLikes: number }` and `export const FEED_NEAR: FeedNear = { leadCount: 5, radiusKm: 50, minLikes: 1 }` with a comment: first guesses (production held 5 posts), a lead count of 0 switches the list off.

- [ ] **Step 1: Write the failing tests** in `nearFeed.test.ts`:

```ts
import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { FEED_NEAR } from "../../src/db/feed";
import { FeedValidationError, parseViewerPosition } from "../../src/validation";

const MESSAGE = 'position must be "lat,lng"';

describe("parseViewerPosition", () => {
  it("is null when the header is absent or empty", () => {
    assert.equal(parseViewerPosition(null), null);
    assert.equal(parseViewerPosition(""), null);
  });
  it("rounds both numbers to two decimals", () => {
    assert.deepEqual(parseViewerPosition("13.756331,100.501762"), { latitude: 13.76, longitude: 100.5 });
    assert.deepEqual(parseViewerPosition("-33.8688,151.2093"), { latitude: -33.87, longitude: 151.21 });
  });
  it("keeps the edges and never answers -0", () => {
    assert.deepEqual(parseViewerPosition("90,180"), { latitude: 90, longitude: 180 });
    assert.deepEqual(parseViewerPosition("-90,-180"), { latitude: -90, longitude: -180 });
    const zero = parseViewerPosition("-0.004,-0.004");
    assert.ok(zero !== null && Object.is(zero.latitude, 0) && Object.is(zero.longitude, 0));
  });
  const refused = ["abc", "13.7", "13.7,", ",100.5", "13.7,100.5,5", " 13.7,100.5", "13.7, 100.5", "+13.7,100.5", "1e1,2", "NaN,1",
    "13.7;100.5", "90.01,0", "-90.01,0", "0,180.01", "0,-180.01", "1.1234567891,2", "1234,5", "1".repeat(40)];
  for (const raw of refused) {
    it(`refuses ${JSON.stringify(raw)} with a 400 and one message`, () => {
      assert.throws(
        () => parseViewerPosition(raw),
        (error) => error instanceof FeedValidationError && error.status === 400 && error.message === MESSAGE,
      );
    });
  }
});

describe("FEED_NEAR", () => {
  it("holds the numbers of the design", () => {
    assert.deepEqual({ ...FEED_NEAR }, { leadCount: 5, radiusKm: 50, minLikes: 1 });
  });
});
```

- [ ] **Step 2: Run to see it fail.** `cd backend && npm run test:moderation` → fails to build: no matching export `parseViewerPosition` or `FEED_NEAR`.
- [ ] **Step 3: Implement** the two exports above.
- [ ] **Step 4: Run to see it pass.** `cd backend && npm run typecheck && npm run test:moderation` → exit 0, every existing moderation test still green.
- [ ] **Step 5: Checkpoint.** `git status --short` shows the three files above (plus the owner's earlier changes); no commit.

---

### Task 2: The near statements and the route (Worker)

**Files:**
- Modify: `backend/src/db/feed.ts` (`listFeedVideos`: a new parameter, two new statements, an extended doc comment)
- Modify: `backend/src/index.ts` (`handleFeed`)
- Modify: `backend/test/moderation/nearFeed.test.ts`

**Interfaces:**
- Consumes: `parseViewerPosition`, `ViewerPosition`, `FeedNear`, `FEED_NEAR` (Task 1); `FEED_RANK`, `rankingClock`, `listFeedVideos` (ADR-022); from `test/moderation/support.ts`: `assertHiddenRule`, `assertPageIsCutAfterTheRule`, `blockRule`, `reportRule`, `folded`, `statement`, `tokenFor`, `env`, `VIEWER`, `VIDEO`; from `test/fakes/neon.ts`: `queries`, `resetFakeNeon`, `respondWith`, `type Query`.
- Produces: `listFeedVideos(databaseUrl: string, limit: number, cursor: string | null, country?: string | null, viewerId?: string | null, seed?: string | null, now?: Date, position?: ViewerPosition | null, near?: FeedNear): Promise<FeedItemJson[]>`. With `seed !== null && position !== null && near.leadCount > 0` it runs a near statement (first page or after a cursor); otherwise exactly what it ran before. `near` defaults to `FEED_NEAR` and is a seam for tests and the proof, as `now` is. `handleFeed` parses `X-Viewer-Position` with `parseViewerPosition` inside the same `try` as `seed`, only when `url.pathname === "/v1/feed"` (`null` on the map's path), and passes it on; the function ignores it without a seed.

**The statements (the algorithm the tests cannot dictate; proven on PGlite in a prototype with 799 checks, 0 failures, and six deliberately broken variants each red: `.superpowers/near-feed-proof/proto.mjs`).** `SCORE(p)` is the existing expression of the ranked statements (the `-ln(…) / ( … )` text with its nine placeholders, `p` = `v` in the page and `k` in the cursor's subquery). `DISTANCE(v)`, with `${lat}` and `${lng}` bound as numbers:

```sql
(2 * 6371.0088::float8 * asin(least(1::float8, sqrt(greatest(0::float8,
   power(sin(radians(v.latitude - ${lat}::float8) / 2), 2)
   + cos(radians(${lat}::float8)) * cos(radians(v.latitude)) * power(sin(radians(v.longitude - ${lng}::float8) / 2), 2))))))
```

The first page (no cursor). The hidden rule and the country filter are in the innermost WHERE, so the window sees only posts the viewer can see; the three levels are `s` (visible posts with `rank_key` and `is_candidate`), `t` (the candidates numbered) and `p` (the lead slot, 1 to `leadCount` for the leads and `leadCount + 1` for everybody else):

```sql
SELECT p.id, p.stream_url, p.latitude, p.longitude, p.author_name, p.avatar_url, p.caption, p.audio_assessment, p.photo_urls, p.country, p.like_count, p.comment_count
FROM (
  SELECT t.id, t.stream_url, t.latitude, t.longitude, t.author_name, t.avatar_url, t.caption, t.audio_assessment, t.photo_urls, t.country, t.like_count, t.comment_count, t.rank_key,
    CASE WHEN t.candidate_rank <= ${leadCount}::int THEN t.candidate_rank ELSE ${leadCount}::int + 1 END AS lead_slot
  FROM (
    SELECT s.id, s.stream_url, s.latitude, s.longitude, s.author_name, s.avatar_url, s.caption, s.audio_assessment, s.photo_urls, s.country, s.like_count, s.comment_count, s.rank_key,
      CASE WHEN s.is_candidate THEN row_number() OVER (PARTITION BY s.is_candidate ORDER BY s.like_count DESC, s.created_at DESC, s.id DESC) END AS candidate_rank
    FROM (
      SELECT v.id, v.stream_url, v.latitude, v.longitude, v.created_at, COALESCE(u.handle, v.author_name) AS author_name, u.avatar_url, v.caption, v.audio_assessment, v.photo_urls, u.country,
        (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count,
        (SELECT count(*) FROM comments c WHERE c.video_id = v.id)::int AS comment_count,
        SCORE(v) AS rank_key,
        (v.latitude IS NOT NULL AND v.longitude IS NOT NULL
          AND DISTANCE(v) <= ${radiusKm}::float8
          AND (SELECT count(*) FROM video_likes l WHERE l.video_id = v.id) >= ${minLikes}::int) AS is_candidate
      FROM feed_videos v
      LEFT JOIN app_users u ON u.id = v.owner_user_id
      WHERE (${country}::text IS NULL OR u.country = ${country})
        AND NOT EXISTS (SELECT 1 FROM user_blocks b
          WHERE (b.blocker_user_id = ${viewerId}::uuid AND b.blocked_user_id = v.owner_user_id)
            OR (b.blocker_user_id = v.owner_user_id AND b.blocked_user_id = ${viewerId}::uuid))
        AND NOT EXISTS (SELECT 1 FROM reports r
          WHERE r.reporter_user_id = ${viewerId}::uuid AND r.target_video_id = v.id)
    ) s
  ) t
) p
ORDER BY p.lead_slot, p.rank_key, p.id
LIMIT ${limit}
```

The page after a cursor differs in two places. The `p` level's select list gets a second column after `lead_slot`, the cursor's slot read from the **current** list (a cursor that is not on it, hidden or no longer a lead, is an ordinary post), and a WHERE sits between `) p` and `ORDER BY`; the cursor's own `rank_key` is read from `feed_videos` alone, without the rule, as in ADR-022:

```sql
    COALESCE(max(CASE WHEN t.id = ${cursor}::uuid THEN CASE WHEN t.candidate_rank <= ${leadCount}::int THEN t.candidate_rank ELSE ${leadCount}::int + 1 END END) OVER (), ${leadCount}::int + 1) AS cursor_slot
  ...
) p
WHERE (p.lead_slot, p.rank_key, p.id) > (p.cursor_slot, (SELECT SCORE(k) FROM feed_videos k WHERE k.id = ${cursor}::uuid), ${cursor}::uuid)
ORDER BY p.lead_slot, p.rank_key, p.id
LIMIT ${limit}
```

A cursor whose post was deleted makes the subquery NULL and the page empty, as today. With `L = near.leadCount`, `score(viewer)` the nine values of one `SCORE` (seed, newBoost, clock, newHalfLifeHours, likeBoost, clock, followBoost, viewer, clock) and `base(viewer) = [...score(viewer), lat, lat, lng, radiusKm, minLikes, country, country, viewer, viewer, viewer]`, the values are, in the order the text above binds them:

- first page: `[L, L, ...base(viewer), limit]`
- after a cursor: `[L, L, cursor, L, L, L, ...base(viewer), ...score(viewer), cursor, cursor, limit]`

- [ ] **Step 1: Write the failing tests** (added to `nearFeed.test.ts`). Copy `SEED`, `NOW`, `CLOCK`, `CURSOR`, `score`, `VIEWERS`, `CURSORS` and `script()` from `rankedFeed.test.ts` (its helpers are file-local; `script()` works unchanged since the near statements also contain `FROM feed_videos v LEFT JOIN`), import `listFeedVideos`, `FEED_RANK` from `../../src/db/feed`, `worker` (default) from `../../src/index` and the helpers above, and give each new `describe` a `beforeEach(() => resetFakeNeon())`:

```ts
const POSITION = { latitude: 13.76, longitude: 100.5 };
const NEAR = /AS lead_slot/;
const NEAR_ORDER = "ORDER BY p\\.lead_slot, p\\.rank_key, p\\.id";
const L = FEED_NEAR.leadCount;
const base = (viewer: string | null) => [...score(viewer), 13.76, 13.76, 100.5, FEED_NEAR.radiusKm, FEED_NEAR.minLikes, "TH", "TH", viewer, viewer, viewer];
const valuesOfNear = (viewer: string | null, cursor: string | null) =>
  cursor === null
    ? [L, L, ...base(viewer), 2]
    : [L, L, cursor, L, L, L, ...base(viewer), ...score(viewer), cursor, cursor, 2];

async function nearPage(viewer: string | null, cursor: string | null): Promise<Query> {
  resetFakeNeon();
  await listFeedVideos(env.DATABASE_URL, 2, cursor, "TH", viewer, SEED, NOW, POSITION);
  const found = statement(NEAR);
  assert.ok(found, "no near statement was run");
  return found;
}
async function getFeed(path: string, headers: Record<string, string>, viewer: string | null = null): Promise<Response> {
  const auth = viewer === null ? {} : { Authorization: `Bearer ${await tokenFor(viewer)}` };
  return worker.fetch(new Request(`https://api.test${path}`, { method: "GET", headers: { ...headers, ...auth } }), env);
}
```

  Tests 1 to 7 run `for` each viewer (`VIEWER`, `null`) and each cursor (`null`, `CURSOR`) against `nearPage`; each `it(...)` is named as quoted:
  1. `"hides what the viewer cannot see before the lead list is chosen, cuts the page after the rule, and binds every value in order"`: `assertHiddenRule(near, { viewer, reports: "clip" })`; `assert.deepEqual(near.values, valuesOfNear(viewer, cursor))`; `folded(near.text)` matches `blockRule("v.owner_user_id")` and `reportRule("clip", "v.id")` (the rule is written against the base rows `v`, which only the innermost level has, so it is applied before the window); `assertPageIsCutAfterTheRule(near.text, NEAR_ORDER)`; and the statement leaves out nobody's own posts: `assert.doesNotMatch(near.text, /owner_user_id\s+(IS DISTINCT FROM|<>|!=)/)` (the viewer's own posts can lead, as they show in the feed).
  2. `"returns every column the mapper reads"`: for each name in `COLUMNS` (copy it from `rankedFeed.test.ts`), the text before the first `FROM (` matches `new RegExp(`\\bp\\.${name}\\b`)`.
  3. `"numbers the candidates by likes, then newest, then id, and only the candidates"`: `folded(text)` contains `CASE WHEN s.is_candidate THEN row_number() OVER (PARTITION BY s.is_candidate ORDER BY s.like_count DESC, s.created_at DESC, s.id DESC) END AS candidate_rank`.
  4. `"counts likes now for the lead list, not at the ranking clock"`: `folded(text)` matches `/\(SELECT count\(\*\) FROM video_likes l WHERE l\.video_id = v\.id\) >= \?::int\) AS is_candidate/` (no `created_at` in that count).
  5. `"clamps the distance so one bad row cannot fail a page"`: the text contains `asin(least(1::float8, sqrt(greatest(0::float8,`.
  6. `"scores the cursor with the same expression as the page and reads its place from feed_videos alone"` (cursor pages only): from `folded(text)` take the first group of `/(-ln\(.+?\)) AS rank_key/` and the first group of `/> \(p\.cursor_slot, \(SELECT (-ln\(.+?\)) FROM feed_videos k WHERE k\.id = \?::uuid\), \?::uuid\)/`; after `.replace(/\bk\./g, "v.")` on the second they are equal, and the second contains neither `user_blocks`, `reports` nor `s.`.
  7. `"asks a guest the same text as a viewer, with null where the viewer was"`: for each cursor, the viewer's and the guest's `text` are equal and `valuesOfNear(VIEWER, cursor)` with each `VIEWER` replaced by `null` equals `valuesOfNear(null, cursor)`.

  Then, not repeated per viewer and cursor:
  8. `"runs today's statement when there is no position, no seed, or a lead count of 0"`: `listFeedVideos(…, SEED, NOW, null)` and `listFeedVideos(…, SEED, NOW, POSITION, { ...FEED_NEAR, leadCount: 0 })` run a statement that matches `/AS rank_key/` and not `NEAR`; `listFeedVideos(…, null, NOW, POSITION)` runs one that matches `/ORDER BY v\.sort_order DESC, v\.created_at DESC, v\.id DESC LIMIT \?\s*$/` after `folded` and has no `rank_key`.
  9. `"binds the numbers it is given"`: `near = { leadCount: 2, radiusKm: 5, minLikes: 3 }` gives `values[0] === 2`, `values[1] === 2` and the values `5` and `3` where `valuesOfNear` has `radiusKm` and `minLikes`.
  10. `"reads the header on /v1/feed, rounds it again and binds it"`: `script()`, `getFeed("/v1/feed?limit=2&country=TH&seed=4242", { "X-Viewer-Position": "13.756331,100.501762" }, viewer)` answers 200 for a guest (one statement) and a viewer (three), the near statement's values hold `13.76` and `100.5` (positions after the score) and never `13.756331`.
  11. `"leaves the feed without a seed and the map alone, whatever the header says"`: for `/v1/feed?limit=2` with the header `13.7,100.5`, `/v1/map/clips?limit=2&seed=4242` with `13.7,100.5` and the same path with `abc`, a guest's request answers 200 and runs the same statement with the same values as the request without the header (`deepEqual` of the two `queries[0]`), and that statement is today's unranked one: its `folded` text matches `/ORDER BY v\.sort_order DESC, v\.created_at DESC, v\.id DESC LIMIT \?\s*$/` and holds neither `lead_slot` nor `rank_key`.
  12. `"answers 400 for a bad position on /v1/feed and asks the database nothing"`: header `abc` with `?seed=4242` and without any seed both answer 400 with the body `{ error: 'position must be "lat,lng"' }` and `queries.length === 0`.

- [ ] **Step 2: Run to see it fail.** `cd backend && npm run typecheck` fails (`listFeedVideos` accepts at most 7 arguments) and `npm run test:moderation` fails on "no near statement was run".
- [ ] **Step 3: Implement** the two statements in `listFeedVideos` (each written out whole, the existing code untouched below them), the doc comment (what the lead list is, why the window sits above the hidden rule, why `max(…) OVER ()` reads the cursor's slot, that the cursor's own score is read without the rule) and the `handleFeed` change.
- [ ] **Step 4: Run to see it pass.** `cd backend && npm test` (the whole Worker suite) → exit 0. `test:feed` (pins the unseeded statement) and `test/moderation/rankedFeed.test.ts` (pins ADR-022's two ranked statements) are not edited by this task and must stay green: that is the check that a request without a position or a seed still runs today's text.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit. The SQL has not run on a real PostgreSQL in this task: Task 3 does that, and the report must say so if it was skipped.

---

### Task 3: Proof on a real PostgreSQL

**Files:** none in the repository. Everything lives in `.superpowers/near-feed-proof/` (untracked scratch, as `.superpowers/ranked-feed-proof/`, whose `db.mjs`, `data.mjs`, `neon-shim.js` and `bundle.mjs` it reuses).

**Interfaces:** Consumes `listFeedVideos`, `FEED_NEAR` from Task 2. `proto.mjs` in that folder is the prototype of exactly these statements (its own copies of them, a 200-post dataset reshaped for the lead list, a JavaScript oracle, 799 checks); it is the starting point, not the proof.

- [ ] **Step 1: Install PGlite from the owner's npm cache, without a download:** With `SCRATCH` the session's scratchpad (it may already hold `pglite-pkg/` from the prototype; check before installing): `mkdir -p "$SCRATCH/pglite-pkg" && npm install --offline --ignore-scripts --no-audit --no-fund --prefix "$SCRATCH/pglite-pkg" @electric-sql/pglite@0.6.3`, then `export PGLITE_PKG="$SCRATCH/pglite-pkg/node_modules/@electric-sql/pglite"` and run the proof from its own folder. If npm answers `ENOTCACHED`, stop and ask the owner, naming the package and its size (27 MB), before any download; if he says no, say "not proven on a real PostgreSQL" in the ADR and the report and do not recommend a deploy.
- [ ] **Step 2: Turn the prototype into `proof-near.mjs`.** Copy the four reused files into the folder; make `bundle.mjs` also export `FEED_NEAR`; in `proof-near.mjs` replace the prototype's own `FIRST_PAGE`, `AFTER_CURSOR`, `compile` and `page` with calls to the bundled `listFeedVideos("proof://db", limit, cursor, country, viewerId, String(seed), NOW, { latitude, longitude }, near)`; keep the dataset shaping, the oracle (`expected`), the walks and the checks. Add the prototype's `MUTATIONS` entries to the table in `neon-shim.js`, their patterns rewritten for `$n` where the prototype has `{{name}}`, and one more, `reverse-block-not-hidden` (the reverse direction of the block taken out of the near statements, as the ranked entry does).
- [ ] **Step 3: Run it** (`node bundle.mjs && node proof-near.mjs`), three times. Expected: `N checks, 0 failures` each time. It must cover: the whole walk equals the oracle for 5 positions (Bangkok, Tokyo, a pole, the antimeridian, one with nothing near) × viewer and guest × the 11 seeds of `SEEDS_G2` in `ranked-feed-proof/proof.mjs` (fewer for the page size 1 and 2 walks if the run takes more than 10 minutes; say so in the report) × page sizes 1, 2, 3, 5, 6, 7, 20 and 50, and no post twice; a request without a position, and one with `leadCount` 0, gives ADR-022's order exactly; four posts tied on likes and `created_at` lead in id-descending order; 49.9 km is a candidate and 50.1 km is not, and a post at exactly the radius is a candidate (bisect `radiusKm` for a post that sits near 50 km and has more likes than any other, down to two neighbouring doubles `lo` and `hi`: it leads at `hi` and not at `lo`, so the comparison is inclusive and no rounding hides the edge); a post liked only after the ranking clock is a candidate and an unliked one is not; a blocked author's post, a blocking author's post and a reported post never lead for the viewer; a post without coordinates never leads; a near, liked post owned by the viewer leads for the viewer; the antipode raises nothing; other numbers (`leadCount` 0, 2, 8 and 50, a 5 km and a 200 km radius, `minLikes` 3); a cursor that does not exist gives an empty page; a cursor the viewer reported still pages; a cursor on a lead, and on a post that has stopped being one between two pages (its likes deleted), pages without a repeat or a gap.
- [ ] **Step 4: Prove the proof can fail.** Run `MUTATION=<name> node proof-near.mjs` for at least these seven, each of which must report failures: `reports-not-hidden`, `reverse-block-not-hidden`, `hidden-after-window` (the rule removed from the innermost level), `tie-id-ascending`, `cursor-slot-constant`, `likes-at-the-clock`, `cursor-inclusive`. Cap the walk at 300 pages when a mutation is set (an inclusive cursor never ends).
- [ ] **Step 5: Report** the outputs. A failed check is a bug in Task 2's SQL: add a text test that would have caught it where the text can show it, fix, run Task 2's Step 4 and this proof again.

---

### Task 4: The position reaches the request (app)

**Files:**
- Create: `Marauders-ios/Marauders/Domain/Entities/ViewerPosition.swift`
- Modify: `Marauders-ios/Marauders/Data/API/FeedAPIClient.swift` (`fetchFeed` and the two private functions it calls)
- Modify: `Marauders-ios/Marauders/Domain/Repositories/FeedRepository.swift`, `Marauders-ios/Marauders/Data/Repositories/DefaultFeedRepository.swift`, `Marauders-ios/Marauders/Domain/UseCases/FetchFeedUseCase.swift`
- Modify: `Marauders-ios/MaraudersTests/Support/TestDoubles.swift` (`RecordingFeedRepository`)
- Test: `Marauders-ios/MaraudersTests/ViewerPositionTests.swift` (new), `FeedAPIClientTests.swift`, `FetchFeedUseCaseTests.swift`

**Interfaces:**
- Produces: `struct ViewerPosition: Equatable, Sendable { let latitude: Double; let longitude: Double; init(latitude: Double, longitude: Double); var headerValue: String }`. `init` rounds both to two decimals (`(x * 100).rounded() / 100`, a −0 turned into 0); `headerValue` is `String(format: "%.2f,%.2f", latitude, longitude)` (never localized: a dot, never a comma). Foundation only.
- Produces: `FeedAPIClient.fetchFeed(limit: Int = 20, cursor: UUID? = nil, country: String? = nil, forMap: Bool = false, seed: UInt32? = nil, position: ViewerPosition? = nil) async throws -> FeedPage`. It sets the request header `X-Viewer-Position` to `position.headerValue` only when `position != nil && seed != nil && !forMap`; the URL never carries it.
- Produces: `FeedRepository` gains the requirement `func fetchFeed(limit: Int, cursor: UUID?, country: String?, seed: UInt32?, position: ViewerPosition?) async throws -> FeedPage` with an extension default that calls the 4-argument one and drops the position (every existing double and `UITestFeedRepository` compile unchanged and ignore it); `DefaultFeedRepository` implements it (it calls the client with `seed:` and `position:`) and its 4-argument method forwards to it with `position: nil`; the client threads `position` through `performFetchFeedWithinDeadline` into `performFetchFeed`. `FetchFeedUseCase.execute(limit: Int? = nil, cursor: UUID? = nil, country: String? = nil, seed: UInt32? = nil, position: ViewerPosition? = nil) async throws -> FeedPage` forwards it; `executeMap` never does.
- Produces, in the test double: `RecordingFeedRepository.positions: [ViewerPosition?]` (`private(set)`, one entry per feed request). The 5-argument method becomes the one that records (`fetchCount`, `seeds` and `positions`); the 4-argument one forwards to it with `position: nil`, so each request is still counted once.

- [ ] **Step 1: Write the failing tests.**
  - `ViewerPositionTests`: `roundsToTwoDecimals` (`ViewerPosition(latitude: 13.756331, longitude: 100.501762)` has latitude `13.76`, longitude `100.5`, `headerValue == "13.76,100.50"`); `keepsTheSignOfASouthernAndWesternPosition` (`-33.8688, -70.6483` gives `"-33.87,-70.65"`); `neverWritesNegativeZero` (`-0.004, -0.004` gives `"0.00,0.00"`); `keepsTheEdges` (`90, 180` gives `"90.00,180.00"`).
  - `FeedAPIClientTests` (the struct has `requestSent(by:)` and `queryValue(_:in:)` from the seed tests):

```swift
@Test func fetchFeedSendsThePositionAsAHeaderWithASeed() async throws {
    let position = ViewerPosition(latitude: 13.756331, longitude: 100.501762)
    let request = try await requestSent { try await $0.fetchFeed(seed: 7, position: position) }
    #expect(request?.value(forHTTPHeaderField: "X-Viewer-Position") == "13.76,100.50")
    #expect(request?.url?.absoluteString.contains("13.7") == false)
}
@Test func fetchFeedSendsNoPositionWithoutASeedOrOnTheMap() async throws {
    let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
    let noSeed = try await requestSent { try await $0.fetchFeed(position: position) }
    #expect(noSeed?.value(forHTTPHeaderField: "X-Viewer-Position") == nil)
    let map = try await requestSent { try await $0.fetchFeed(country: "th", forMap: true, seed: 7, position: position) }
    #expect(map?.url?.path == "/v1/map/clips")
    #expect(map?.value(forHTTPHeaderField: "X-Viewer-Position") == nil)
}
@Test func fetchFeedSendsNoPositionUnlessItIsGiven() async throws {
    let request = try await requestSent { try await $0.fetchFeed(seed: 7) }
    #expect(request?.value(forHTTPHeaderField: "X-Viewer-Position") == nil)
}
```

  - `FetchFeedUseCaseTests`: `executeForwardsThePosition` (`execute(seed: 99, position: p)` → `repository.positions == [p]`), `executeSendsNoPositionByDefaultAndTheMapNeverDoes` (`execute()` then `executeMap()` → `repository.positions == [nil, nil]`), `aRepositoryThatDoesNotRankStillAnswersWhenAskedWithAPosition` (`OnlyTheBasicMethod`, which the file already has, answers `execute(seed: 5, position: p)`).
- [ ] **Step 2: Run to see them fail.** `SCRATCH=… SIM_UDID=… bash .superpowers/test-scripts/run-checked.sh task4-red.log MaraudersTests/ViewerPositionTests MaraudersTests/FeedAPIClientTests MaraudersTests/FetchFeedUseCaseTests` → `verdict: FAIL` (compile errors: no `ViewerPosition`, extra argument `position`).
- [ ] **Step 3: Implement** the signatures above; the header is set next to `Accept` in `performFetchFeed`; no log line prints the header or a coordinate.
- [ ] **Step 4: Run to see them pass.** Same command, log `task4-green.log` → `verdict: PASS` with more than 0 tests; also `MaraudersTests/VideoFeedViewModelTests` once (it still compiles and passes unchanged).
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; `grep -rn "headerValue\|X-Viewer-Position" Marauders-ios/Marauders` shows only the model and the one `setValue` line; no commit.

---

### Task 5: The launch gate (app)

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Splash/LaunchLocationGate.swift`
- Test: `Marauders-ios/MaraudersTests/LaunchLocationGateTests.swift` (new; uses `FakeLocationManager` from `Support/TestDoubles.swift`: `authorizationStatus` (settable), `desiredAccuracy`, `authorizationRequestCount`, `locationRequestCount`, `simulateAuthorizationChange()`, `simulateLocations(_:)`, `simulateFailure(_:)`)

**Interfaces:**
- Consumes: `ViewerPosition` (Task 4); `LocationManaging`, `LocationManagerDelegateBridge`; `AppRuntimeConfiguration.isUITesting`.
- Produces:

```swift
@MainActor @Observable
final class LaunchLocationGate {
    enum State: Equatable { case checking, asking, blocked, ready(ViewerPosition?) }
    private(set) var state: State
    init(manager: any LocationManaging = CLLocationManager(), useUITestState: Bool = AppRuntimeConfiguration.isUITesting,
         launchArguments: [String] = ProcessInfo.processInfo.arguments, fixTimeout: Duration = .seconds(2))
    /// Reads the status again: `AppRootView` calls it when the app becomes active, the delegate when the system reports a change.
    func refresh()
    /// Returns when the state is `.ready` (at once if it already is), and waits while it is `checking`, `asking` or `blocked`.
    func position() async -> ViewerPosition?
}
```

The behavior the tests pin. `init` touches no system API and starts in `.checking` (a container a test, a preview or SwiftUI's `@State` builds and drops must neither prompt nor read); with `useUITestState` it starts in `.ready(ViewerPosition(latitude: 13.7563, longitude: 100.5018))`, or in `.blocked` when `launchArguments` holds `UITEST_LAUNCH_LOCATION_DENIED`, and in that mode `refresh()` does nothing (the manager is never touched). Otherwise the **first `refresh()` installs the delegate bridge** (`manager.delegate = bridge`, as `SignInLocationViewModel.begin()` does: CoreLocation reports the status the moment a delegate is set, so doing it in `init` would make an unseen container prompt) and reads the status; every `refresh()`, by status:
- `notDetermined`: state `.asking`; `requestWhenInUseAuthorization()` once for as long as the status stays `notDetermined` (a second `refresh()` does not ask again; after the status has been something else and returns to `notDetermined`, it asks again).
- `authorizedWhenInUse` / `authorizedAlways`: unless a read is running or the state is already `.ready`, state `.checking`, set `desiredAccuracy = kCLLocationAccuracyKilometer`, call `requestLocation()` once, and start a timer of `fixTimeout`. A location → `.ready(ViewerPosition(latitude:longitude:))` from its coordinate (rounded by that type); an error, an invalid fix (`horizontalAccuracy < 0` or an invalid coordinate) or the timer → `.ready(nil)`. Anything that arrives once the state is `.ready` or `.blocked` is ignored.
- `denied` / `restricted`: state `.blocked` from any state, including `.ready`; a running read is cancelled.
- The gate logs state names only (`AppLog.info("launch.location", "state=…")`), never a coordinate.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct LaunchLocationGateTests`, each with a `FakeLocationManager`; the timer tests pass `fixTimeout: .milliseconds(40)` and wait with `try await Task.sleep(for: .milliseconds(150))`). Two in full:

```swift
@Test func notDeterminedAsksOnceAndWaitsForTheAnswer() {
    let manager = FakeLocationManager(authorizationStatus: .notDetermined)
    let gate = LaunchLocationGate(manager: manager, useUITestState: false)
    gate.refresh()
    #expect(gate.state == .asking)
    #expect(manager.authorizationRequestCount == 1)
    gate.refresh()
    #expect(manager.authorizationRequestCount == 1)
}
@Test func whileUsingReadsOnePositionAndRoundsIt() {
    let manager = FakeLocationManager(authorizationStatus: .authorizedWhenInUse)
    let gate = LaunchLocationGate(manager: manager, useUITestState: false)
    gate.refresh()
    #expect(gate.state == .checking)
    #expect(manager.authorizationRequestCount == 0)
    #expect(manager.locationRequestCount == 1)
    #expect(manager.desiredAccuracy == kCLLocationAccuracyKilometer)
    manager.simulateLocations([CLLocation(latitude: 13.756331, longitude: 100.501762)])
    #expect(gate.state == .ready(ViewerPosition(latitude: 13.76, longitude: 100.5)))
}
```

  The others, each named as quoted:
  - `alwaysPassesToo`: status `.authorizedAlways`, the same as above.
  - `allowingTheDialogReadsThePosition`: start `.notDetermined` and `.asking`; set `.authorizedWhenInUse`, `simulateAuthorizationChange()` → `.checking`, `locationRequestCount == 1`; a location → `.ready`.
  - `deniedAndRestrictedBlockAndRequestNothing`: for each status `.blocked`, `authorizationRequestCount == 0`, `locationRequestCount == 0`.
  - `noFixInTheTimeoutPassesWithNone`: after the wait `.ready(nil)`.
  - `aFailureOfTheFixPassesWithNone`: `simulateFailure` → `.ready(nil)`; an invalid fix (`CLLocation(coordinate:altitude:horizontalAccuracy: -1, verticalAccuracy: -1, timestamp: Date())`) → `.ready(nil)`.
  - `aFixAfterTheTimeoutOrAfterReadyIsIgnored`: after `.ready(nil)` a `simulateLocations` leaves the state alone; the same after `.ready(position)` with a second, different fix.
  - `revokingWhileReadingBlocksAndTheLateFixIsIgnored`: reading; status `.denied` + change → `.blocked`; a later `simulateLocations` → still `.blocked`; the timer firing afterwards changes nothing.
  - `allowingInSettingsLetsABlockedGatePass`: `.denied` → `.blocked`; status `.authorizedWhenInUse`; `refresh()` (the app became active) → `.checking`; a location → `.ready`.
  - `turningLocationOffWhileReadyBlocks`: `.ready(position)`; status `.denied` + change → `.blocked`.
  - `onlyOneReadRunsAtATime`: three `refresh()` while reading and again after `.ready` → `locationRequestCount == 1`.
  - `allowOnceLapsingAsksAgain`: ask (1), allow, `.ready`; status `.notDetermined` + `simulateAuthorizationChange()` → `.asking` and `authorizationRequestCount == 2`.
  - `positionWaitsForTheGateToDecide`: a `Task { await gate.position() }` has not finished while `.asking` or `.blocked`; after `.ready(p)` it returns `p`; after `.ready(nil)` it returns `nil`; on an already ready gate it returns at once. (Collect the result in a small box class so the test can read it after `await task.value`.)
  - `underUITestTheGatePassesAtOnceWithTheBangkokCoordinate`: `useUITestState: true, launchArguments: ["UITEST"]` → `.ready(ViewerPosition(latitude: 13.7563, longitude: 100.5018))`, and `refresh()` leaves `manager.authorizationRequestCount` and `locationRequestCount` at 0; with `["UITEST", "UITEST_LAUNCH_LOCATION_DENIED"]` → `.blocked`.
- [ ] **Step 2: Run to see them fail.** `… run-checked.sh task5-red.log MaraudersTests/LaunchLocationGateTests` → `verdict: FAIL` (no `LaunchLocationGate`).
- [ ] **Step 3: Implement** the gate in the way `SignInLocationViewModel` is built (a `LocationManagerDelegateBridge` whose `onAuthorizationChange` calls `refresh()`, `onLocations` and `onFailure` feed the read); `position()` keeps the waiters' continuations and resumes them all when the state becomes `.ready`.
- [ ] **Step 4: Run to see them pass** → `verdict: PASS`.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit.

---

### Task 6: The feed model waits for the gate and carries the position (app)

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Feed/VideoFeedViewModel.swift`
- Test: `Marauders-ios/MaraudersTests/VideoFeedViewModelTests.swift`, `Marauders-ios/MaraudersTests/CachedFeedStartupTests.swift`

**Interfaces:**
- Consumes: `FetchFeedUseCase.execute(limit:cursor:country:seed:position:)` and `RecordingFeedRepository.positions` (Task 4).
- Produces: `VideoFeedViewModel.init(fetchFeed: FetchFeedUseCase, pageSize: Int = 20, startupCache: (any FeedStartupCaching)? = nil, seedProvider: @escaping () -> UInt32 = { UInt32.random(in: .min ... .max) }, launchPosition: @escaping @MainActor () async -> ViewerPosition? = { nil })` and `@ObservationIgnored private(set) var viewerPosition: ViewerPosition?`. The task inside `loadIfNeeded()` awaits `launchPosition()` **once**, before it reads the startup cache or calls `reload()`, and keeps the answer (even a `nil`) for the launch; a session change keeps it. Every feed request of the model passes `position: viewerPosition`: `reload()`, `refreshAfterCachedStart`, `syncHeadWithServer()`, `loadNextPage()`; `loadMapClips` does not. `reload()` itself does **not** wait for the gate (the first load always goes through `loadIfNeeded()`, and tests that call `reload()` on a container's model must not hang).

- [ ] **Step 1: Write the failing tests.** One in full; the others differ only in the calls made:

```swift
// VideoFeedViewModelTests, inside the existing struct
@Test func theFirstLoadWaitsForTheLaunchPositionAndSendsIt() async throws {
    let clip = FeedVideo(streamURL: URL(string: "https://example.com/a.mp4")!)
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [clip], hasMore: false)))
    let position = ViewerPosition(latitude: 13.76, longitude: 100.5)
    let hold = PositionHold()  // a small test class: `wait()` suspends on a continuation, `release(_:)` resumes it
    let viewModel = VideoFeedViewModel(
        fetchFeed: FetchFeedUseCase(repository: repository), launchPosition: { await hold.wait() })
    let load = Task { await viewModel.loadIfNeeded() }
    try await Task.sleep(for: .milliseconds(30))
    #expect(repository.fetchCount == 0)
    hold.release(position)
    await load.value
    #expect(repository.positions == [position])
}
```

  In `VideoFeedViewModelTests` (names as quoted):
  - `everyFeedRequestOfALaunchCarriesTheSamePosition`: `loadIfNeeded`, `loadMoreIfNearEnd(currentIndex: 0)` (`hasMore: true`), `syncHeadWithServer()`, `reload()` → `repository.positions` is four copies of the position and `seeds` four copies of one seed.
  - `aGivenUpPositionIsKeptAndTheClosureIsAskedOnce`: the closure returns `nil` and counts its calls; `loadIfNeeded()`, `restartForSessionChange().value` and another `loadIfNeeded()` → `positions == [nil, nil]` (two requests) and the closure was called once.
  - `aSessionChangeKeepsThePositionAndDrawsANewSeed`: with `seedProvider` returning 1 then 2, after `restartForSessionChange().value` `positions` are the same position twice and `seeds == [1, 2]`.
  - `theMapPinsAreAskedForWithoutAPosition`: `loadMapClips(country: nil)` → `positions == [nil]`.
  - `withoutALaunchPositionTheLoadDoesNotWait`: the default closure; `loadIfNeeded()` returns and `positions == [nil]`.

  In `CachedFeedStartupTests` (it has its own `MemoryStartupCache`):
  - `theSavedClipsAreNotRestoredBeforeTheGateHasDecided`: `MemoryStartupCache([cached])` and a held `launchPosition`; after the 30 ms `videos.isEmpty` and `restoredStartupCache == false`; after `release` `videos.first?.id == cached.id` and `restoredStartupCache == true`.
  - `theRefreshAfterACachedStartCarriesThePosition`: as the seed's test of the same name, with `positions == [position]`.
- [ ] **Step 2: Run to see them fail.** `… run-checked.sh task6-red.log MaraudersTests/VideoFeedViewModelTests MaraudersTests/CachedFeedStartupTests` → `verdict: FAIL` (extra argument `launchPosition`).
- [ ] **Step 3: Implement** the initializer parameter, `viewerPosition` and the one-time await in `loadIfNeeded`'s task: capture `generation` first, as the task does now, then `await resolveViewerPosition()` (a private function with a flag, so the task a session change cancels and the one `restartForSessionChange` starts both end with the same stored answer, and a later load never waits for the gate again), then `guard !Task.isCancelled, generation == reloadGeneration else { return }` before the saved clips are read; and `position: viewerPosition` on the four calls. The splash needs no change: `awaitInitialLoad()` already waits for this task.
- [ ] **Step 4: Run to see them pass** → `verdict: PASS`. Also run `MaraudersTests/AppCoordinatorTests` and `MaraudersTests/FetchFeedUseCaseTests` once: they must stay green.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit.

---

### Task 7: The block screen, the root and the wiring (app)

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Splash/LocationRequiredView.swift`
- Modify: `Marauders-ios/Marauders/Presentation/Splash/AppRootView.swift`
- Modify: `Marauders-ios/Marauders/Composition/AppDependencyContainer.swift`
- Modify: `Marauders-ios/Marauders/Resources/Localizable.xcstrings`, `Marauders-ios/Marauders/Resources/InfoPlist.xcstrings`, `Marauders-ios/Marauders.xcodeproj/project.pbxproj`
- Test: `Marauders-ios/MaraudersTests/AppDependencyContainerWiringTests.swift`, `Marauders-ios/MaraudersUITests/MaraudersAccessibilityUITests.swift`, `Marauders-ios/MaraudersUITests/MaraudersThaiUITests.swift`

**Interfaces:**
- Consumes: `LaunchLocationGate` (Task 5), `VideoFeedViewModel.init(…launchPosition:)` (Task 6).
- Produces: `struct LocationRequiredView: View` with no parameters: black background, a gold `location.fill` symbol (hidden from VoiceOver), the title `Text("Location required")` (a header), the sentence, one gold full-width button `Text("Open Settings")` that opens `UIApplication.openSettingsURLString` through `@Environment(\.openURL)` (as `SettingsView` does), no dismiss, the whole thing in a `ScrollView` with `.scrollBounceBehavior(.basedOnSize)` and a minimum height of the screen, as `UpdateRequiredView` does. The title and the button reuse the existing catalog keys `Location required` and `Open Settings` (Thai already there); the sentence is the one new key.
- Produces: `AppDependencyContainer.launchLocationGate: LaunchLocationGate`, built before `feedViewModel`, which receives `launchPosition: { [gate] in await gate.position() }`; a new initializer parameter `launchLocationGate: LaunchLocationGate? = nil`, after `clipUploader` and before `viewerDefaults` (a test hands its own; the default builds the real one, which asks nothing until its first `refresh()`).
- `AppRootView.body` becomes a `Group` whose content is `LocationRequiredView()` while `container.launchLocationGate.state == .blocked` and otherwise today's `ZStack` (the content and the splash); every modifier it has now stays on the `Group`. The existing `.onChange(of: scenePhase, initial: true)` also calls `container.launchLocationGate.refresh()` when the phase is `.active`. `MaraudersApp` is untouched: the update screen still comes first.

- [ ] **Step 1: Write the failing tests.**
  - `AppDependencyContainerWiringTests`:

```swift
@Test func theFeedWaitsForTheLaunchLocationGateAndBuildingTheContainerAsksNothing() async throws {
    let manager = FakeLocationManager(authorizationStatus: .notDetermined)
    let gate = LaunchLocationGate(manager: manager, useUITestState: false)
    let repository = RecordingFeedRepository(result: .success(FeedPage(items: [], hasMore: false)))
    let container = AppDependencyContainer(feedRepository: repository, launchLocationGate: gate)
    #expect(manager.authorizationRequestCount == 0)
    let load = Task { await container.feedViewModel.loadIfNeeded() }
    try await Task.sleep(for: .milliseconds(50))
    #expect(repository.fetchCount == 0)
    gate.refresh()
    manager.authorizationStatus = .authorizedWhenInUse
    manager.simulateAuthorizationChange()
    manager.simulateLocations([CLLocation(latitude: 13.756331, longitude: 100.501762)])
    await load.value
    #expect(repository.positions == [ViewerPosition(latitude: 13.76, longitude: 100.5)])
}
```

    Add `aContainerBuiltForUITestsPassesTheGateAtOnce` only if it needs no launch argument of the test process; otherwise leave that to the UI tests.
  - Localization: the existing `LocalizationCatalogTests` must stay green with the new key and the new permission text (they are the test of Step 3's catalog edits; no new test).
  - UI tests, in `MaraudersAccessibilityUITests.swift` next to the update screen's (they use the file's own `launch(_:textSize:)`): `testTheLocationScreenShowsTitleTextAndButtonInPlaceOfTheApp` (`launch(["UITEST_LAUNCH_LOCATION_DENIED"])`; `app.staticTexts["Location required"]` appears within 15 s; the new sentence exists; `app.buttons["Open Settings"]` exists, is hittable and at least 44 pt high; `app.otherElements["feed.root"]` does **not** exist, the app is behind the screen and not under it), `testTheLocationScreenCanBeReachedAtTheLargestTextSize` (as the update screen's: swipe up if the button is not hittable, then `waitUntilHittable`), `testTheLocationScreenPassesTheStableAudits`. In `MaraudersThaiUITests.swift`: `testTheLocationScreenIsThai` (`launchInThai(extraArguments: ["UITEST_LAUNCH_LOCATION_DENIED"])`; `app.staticTexts["ต้องใช้ตำแหน่ง"]` and `app.buttons["เปิดการตั้งค่า"]` exist).
- [ ] **Step 2: Run to see them fail.** `… run-checked.sh task7-red.log MaraudersTests/AppDependencyContainerWiringTests` → `verdict: FAIL` (extra argument `launchLocationGate`).
- [ ] **Step 3: Implement** the view, the container and the root as above, then the strings:
  - `Localizable.xcstrings`: one new key, `Marauders uses your location to show the clips people like most near you. Turn on location for Marauders in Settings to continue.` with the Thai `Marauders ใช้ตำแหน่งของคุณเพื่อแสดงคลิปที่คนใกล้คุณชอบมากที่สุด เปิดสิทธิ์เข้าถึงตำแหน่งให้ Marauders ในการตั้งค่าเพื่อใช้งานต่อ`.
  - `NSLocationWhenInUseUsageDescription`, English, in `InfoPlist.xcstrings` and in **both** `INFOPLIST_KEY_NSLocationWhenInUseUsageDescription` lines of `project.pbxproj` (it must be the same text in all three; only the first clause is new): `Marauders uses your location to show the clips people like most near you, to identify your country before sign-in and to show your position on the map. If you turn on location sharing, people you follow who follow you back see where you are. Sign-in requires Always location permission.` Thai, in `InfoPlist.xcstrings` only: `Marauders ใช้ตำแหน่งของคุณเพื่อแสดงคลิปที่คนใกล้คุณชอบมากที่สุด ระบุประเทศของคุณก่อนเข้าสู่ระบบ และแสดงตำแหน่งของคุณบนแผนที่ หากคุณเปิดการแชร์ตำแหน่ง คนที่คุณติดตามและติดตามคุณกลับจะเห็นว่าคุณอยู่ที่ไหน การเข้าสู่ระบบต้องใช้สิทธิ์ตำแหน่งแบบ “เสมอ”`
- [ ] **Step 4: Run to see them pass.** `… run-checked.sh task7-green.log MaraudersTests/AppDependencyContainerWiringTests MaraudersTests/LocalizationCatalogTests MaraudersTests/StringCatalogAuditTests MaraudersTests/StringCatalogLayoutTests MaraudersTests/AppBundleLocalizationTests` → `verdict: PASS`. Then the UI tests, which launch the app: `… run-checked.sh task7-ui.log MaraudersUITests/MaraudersAccessibilityUITests/testTheLocationScreenShowsTitleTextAndButtonInPlaceOfTheApp MaraudersUITests/MaraudersAccessibilityUITests/testTheLocationScreenCanBeReachedAtTheLargestTextSize MaraudersUITests/MaraudersAccessibilityUITests/testTheLocationScreenPassesTheStableAudits MaraudersUITests/MaraudersThaiUITests/testTheLocationScreenIsThai MaraudersUITests/MaraudersUITests/testSmokeFeedTabVisibleWithMockData MaraudersUITests/MaraudersUITests/testSmokeCanOpenMapTab MaraudersUITests/MaraudersAccessibilityUITests/testTheUpdateScreenShowsTitleTextAndButtonInPlaceOfTheApp MaraudersUITests/MaraudersAccessibilityUITests/testTheWindowSwapsToTheUpdateScreenWhenTheFreshAnswerRaisesTheMinimum` → `verdict: PASS`. The two smoke tests are the proof that the gate passes at once under `UITEST`; the last two that the update screen still comes first.
- [ ] **Step 5: Checkpoint.** `git status --short`, `git diff --stat`; no commit.

---

### Task 8: The decision record, the docs and the whole-branch check

**Files:**
- Create: `docs/adr/023-launch-location-gate.md` (shaped like `022-ranked-feed.md`: Status, Date, Scope, Context, Decision, Alternatives, Consequences, Verification, References)
- Modify: `docs/adr/README.md` (one index row)
- Modify: `ARCHITECTURE.md` and `README.md` (on top of the owner's uncommitted edits)

- [ ] **Step 1: Write ADR-023.** Decision: the gate (While Using, the block screen that replaces the app, permission and not fix, 2 s), the header and its rounding, the first load held, the lead list (5, 50 km, at least 1 like counted now, ties newest, hidden rule first) as one total order by `(lead slot, rank_key, id)`, no position means ADR-022, no migration. Alternatives: A (a near weight in the shuffle, offered, not taken), the phone re-sorting each page, a second request merged by the app, load first and reload on arrival. Consequences, honestly: the block is the owner's accepted App Review risk (5.1.1(iv)); a launch within 6 hours of a cache fill shows 1 or 2 saved clips before the leads; with 5 posts in production the lead list is most of the feed; a like leads from the next launch; the lead list can move between two pages when someone likes, deletes or hides (ADR-022's effect); a Simulator has no location until one is set (Features, Location) and then the gate lets the feed through after 2 s without leads; Location Services switched off for the whole phone is documented as reading `denied`, so the block screen shows and its button opens the app's page in Settings, where the switch for the whole phone is not; this was not run on a device; every page scores every post and sorts the candidates (O(posts)). The way back: `npx wrangler rollback` for the Worker (an app that sends the header to a Worker without this change is ignored) and `git revert` for the code. The App Privacy answers, the review notes and the Thai wording are the owner's. Verification: say what ran and what did not (Task 3's proof, with its numbers and the seven red mutations; **not checked:** a real iPhone's dialogs, a TestFlight build, App Review, Neon itself, how the leads feel on a real catalog).
- [ ] **Step 2: The index and the docs.** Add the row `| [023](023-launch-location-gate.md) | The app asks for location at launch and blocks until it is allowed; the feed leads with the most liked posts within 50 km |` to `docs/adr/README.md`. In `ARCHITECTURE.md` (search for these lines rather than trusting numbers): the `GET /v1/feed` row (the header, the lead list, the 400), the `GET /v1/map/clips` row (it ignores the header too), the *Feed reload* paragraph (the model holds its first load for the gate and keeps the position for the launch), the `FeedAPIClient` row (the header goes with a seed, on the feed only), and the launch flow where `UpdateRequiredView` and `AppRootView` are described (the gate comes after the update screen; the block screen). In `README.md` (the Thai lines): the `/v1/feed` row and the paragraph on the feed, and where location is described, one clause each.
- [ ] **Step 3: Run the whole check.**
  - `cd backend && npm test` → exit 0.
  - `SCRATCH=… SIM_UDID=… bash .superpowers/test-scripts/run-checked.sh final-unit.log MaraudersTests` → `verdict: PASS`. On this machine a whole run can show `AuthViewModelAccountDeletionTests.itMakesNoCallToTheWorker` or `AuthLogBridgeTests…` red at HEAD too; before blaming this change, run the same target on a `git archive HEAD` mirror and compare.
  - `swift-format lint --strict` on the changed Swift files, `Marauders-ios/Scripts/check-layers.sh --strict` and `git diff --check` → exit 0 each.
  - The UI tests of Task 7 once more; the rest of the UI target only if the owner asks (about 49 minutes), and say so.
- [ ] **Step 4: Report to the owner**, in Thai: what is done; what ran and what did not (Task 3's proof, a phone, TestFlight, the whole UI target, App Review); the numbers he can tune (`FEED_NEAR`, in one block, a Worker deploy only); the Thai strings that need his review; the deploy order, **Worker first** (an installed build sends no header and sees no change), then read-only requests with and without `X-Viewer-Position` that must all answer 200, then the app build; and that the commit, the Worker deploy and the TestFlight build each wait for his words. Ask with the word *commit* in the question, and say that `ARCHITECTURE.md` and `README.md` also hold his map work, so a commit of this work stages its hunks only unless he says to commit the map work with it.
