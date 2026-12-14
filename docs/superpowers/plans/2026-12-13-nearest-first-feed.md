# Nearest first, with the popular posts near you in front: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Built on the branch `nearest-first-feed` (cut from `346afbb`) and committed as `ba58a0b`; merged into `main` as a fast-forward and pushed on 2026-12-13, and the Worker was deployed to production the same day (version `f0ad8ae6`, the one before it `7a3e0891`). The record is `docs/adr/024-nearest-first-feed.md`; the boxes below were not ticked as the work went.

**Goal:** A feed request that carries a seed and a position is ordered as a lead list (up to 5 liked posts within 20 km, inner ring first, then more likes) followed by every other post from near to far.

**Architecture:** The Worker's two "near" statements in `backend/src/db/feed.ts` (first page, page after a cursor) change their order and their numbers; nothing else in the Worker or in the app changes. One total order `(lead_slot, dist_key, recent_key, id)` keeps keyset paging exact for any page size. A real PostgreSQL engine (PGlite) proves the SQL, a fake driver pins its text and values.

**Tech Stack:** TypeScript on Cloudflare Workers, `@neondatabase/serverless` (tagged-template SQL, no fragments), `node:test` with the fake driver `backend/test/fakes/neon.ts`, PGlite 0.6.3 for the proof.

**Spec:** `docs/superpowers/specs/2026-12-13-nearest-first-feed-design.md` (approved by the owner: "อนุมัติ เริ่มเลย"; he added that the lead list sorts the inner ring first and, inside a ring, by likes: "รายการนำ เรียงวงในก่อน 5 กม และใน 5 กม เรียงยอดไลน์", which is what the spec already says).

## Global Constraints

- Worker only. No change in the app, in `X-Viewer-Position`, in `parseViewerPosition`, or in the route's reading of the header.
- `FEED_NEAR = { leadCount: 5, ringsKm: [5, 10, 20], minLikes: 1 }`; type `FeedNear = { readonly leadCount: number; readonly ringsKm: readonly [number, number, number]; readonly minLikes: number }`. Three equal rings are one radius.
- The lead list: up to `leadCount` posts that have both coordinates, lie within `ringsKm[2]` and have at least `minLikes` likes NOW (not at the ranking clock). Numbered by ring (distance <= ring 1 is ring 1, <= ring 2 is ring 2, <= ring 3 is ring 3), then more likes, then nearer, then newer, then the larger id.
- Everyone else (slot `leadCount + 1`): by distance, nearest first; a post without both coordinates after all that have them; ties newest first, then the smaller id (one keyset direction). Likes are not a tie-break for the rest.
- With a seed and a position the near statements do not read the seed, the ranking clock, `FEED_RANK`, `user_follows` or any `created_at` of a like. The seed only gates entry to the ranked path.
- No position, no seed, or `leadCount` 0: today's statements stay byte for byte as they are.
- The Neon driver composes no fragments: each statement is written out whole. In every statement that lists a page: the hidden rule (blocks both ways, the viewer's own reports) in the innermost WHERE below the window, no `WITH`, exactly one `LIMIT`, the page cut by `ORDER BY ... LIMIT ?` at the end (`backend/test/moderation/support.ts` pins these).
- The distance keeps its clamps (`asin(least(1::float8, sqrt(greatest(0::float8, ...))))`) and is computed only when BOTH coordinates exist (`greatest()` ignores NULL, so an unguarded one-NULL row would read as distance 0).
- A cursor that was deleted gives an empty page; a cursor the viewer hid, or one that stopped being a lead, pages from its ordinary place; one that became a lead pages from its lead place. The cursor's own distance and age are read from `feed_videos` alone, with the same expressions as the page.
- No commit, push or deploy without the owner's words naming it: the work stays uncommitted on the branch `nearest-first-feed`. His four uncommitted files (`ARCHITECTURE.md`, `README.md`, `Marauders-ios/Marauders/Presentation/Map/MapClipClustering.swift`, `Marauders-ios/MaraudersTests/MapClipClusteringTests.swift`: `git diff --stat` 4 files, 157 insertions, 35 deletions) must come out of this work byte for byte as they went in, except for my own hunks in `README.md` and `ARCHITECTURE.md`.
- Specs and plans under `docs/superpowers/` and everything under `.superpowers/` stay untracked, never committed.
- Docs are English except `README.md`, which is Thai; chat with the owner is Thai.

## Review Focus

1. A post with only one coordinate (latitude set, longitude NULL, or the reverse) must read as "no coordinates": never a lead, last in the order, never distance 0.
2. A post the viewer hid (blocked author, an author who blocked the viewer, reported) takes no lead slot and no place, on the first page and on every cursor page; a guest sees them.
3. Cursor cases: deleted gives an empty page; hidden pages from its ordinary place and is never returned; a lead that lost its likes pages from its ordinary place; a post that gained likes between two pages pages from its lead place.
4. Two posts at one pin (equal distance): newest first, and a page size of 1 neither skips nor repeats either.
5. Ring edges: a post at exactly a ring's distance is inside it; a 1-like post at 4 km leads a 100-like post at 6 km (ring before likes); a post beyond ring 3 never leads however liked; a liked post that is the sixth candidate falls into the ordinary order by distance.
6. A different seed or a different hour gives the same order when there is a position.

---

### Task 1: The Worker's two near statements, test first

**Files:**
- Modify: `backend/test/moderation/nearFeed.test.ts`
- Modify: `backend/src/db/feed.ts` (the type `FeedNear`, `FEED_NEAR`, the doc comments above them and above `listFeedVideos`, the near branch of `listFeedVideos`)
- Modify: `backend/src/index.ts` (the comment at about line 138 that says the position "only leads the ranked feed")

**Interfaces:**
- Consumes: `listFeedVideos(databaseUrl, limit, cursor, country, viewerId, seed, now, position, near = FEED_NEAR)`, `parseViewerPosition`, and the helpers of `backend/test/moderation/support.ts` (`assertHiddenRule`, `assertPageIsCutAfterTheRule`, `blockRule`, `reportRule`, `folded`, `statement`, `env`, `tokenFor`, `VIEWER`, `VIDEO`). The `describe("parseViewerPosition")` block and the route tests that do not name the near numbers stay as they are.
- Produces: `export type FeedNear = { readonly leadCount: number; readonly ringsKm: readonly [number, number, number]; readonly minLikes: number }`; `export const FEED_NEAR: FeedNear = { leadCount: 5, ringsKm: [5, 10, 20], minLikes: 1 }`; `listFeedVideos` keeps its signature.

**The statements** (the first page and the page after a cursor, each written out whole; levels from the inside out; intermediate levels pass columns on with `x.*`, the outermost names the twelve columns the mapper reads):

| level | adds | placeholders (in text order) |
|---|---|---|
| `s` (innermost, over `feed_videos v LEFT JOIN app_users u`) | `like_count`, `comment_count` as today, and `dist_km`: `CASE WHEN v.latitude IS NOT NULL AND v.longitude IS NOT NULL THEN <haversine with the clamps> END`; the country filter and the hidden rule in its WHERE | latitude, latitude, longitude, then country, country, viewer, viewer, viewer |
| `n` | `is_candidate`: `COALESCE(s.dist_km <= ring3 AND s.like_count >= minLikes, false)` | ring3, minLikes |
| `t` | `candidate_rank`: `CASE WHEN n.is_candidate THEN row_number() OVER (PARTITION BY n.is_candidate ORDER BY (CASE WHEN n.dist_km <= ring1 THEN 1 WHEN n.dist_km <= ring2 THEN 2 ELSE 3 END), n.like_count DESC, n.dist_km, n.created_at DESC, n.id DESC) END`; `dist_key`: `COALESCE(n.dist_km, 'Infinity'::float8)`; `recent_key`: `-extract(epoch FROM n.created_at)` | ring1, ring2 |
| `p` | `lead_slot` and (cursor page only) `cursor_slot`, written as today | leadCount twice; cursor page: leadCount, cursor, leadCount x3 |
| final | `ORDER BY p.lead_slot, p.dist_key, p.recent_key, p.id LIMIT ?`; cursor page adds `WHERE (p.lead_slot, p.dist_key, p.recent_key, p.id) > (SELECT p.cursor_slot, COALESCE(CASE WHEN k.latitude IS NOT NULL AND k.longitude IS NOT NULL THEN <the same haversine over k> END, 'Infinity'::float8), -extract(epoch FROM k.created_at), k.id FROM feed_videos k WHERE k.id = ?::uuid)` | cursor page: latitude, latitude, longitude, cursor; then limit |

Text order of the placeholders, which the tests pin: first page `[L, L, R1, R2, R3, MIN, lat, lat, lng, country, country, viewer, viewer, viewer, limit]`; page after a cursor `[L, L, cursor, L, L, L, R1, R2, R3, MIN, lat, lat, lng, country, country, viewer, viewer, viewer, lat, lat, lng, cursor, limit]` (L = leadCount, R1 to R3 = the rings, MIN = minLikes).

- [ ] **Step 1: Rewrite `backend/test/moderation/nearFeed.test.ts`** (keep `parseViewerPosition`, the route tests that do not name the numbers, `script`, `getFeed`, `onlyStatement`; drop the `score` helper and `FEED_RANK`). New constants: `NEAR_ORDER = "ORDER BY p\\.lead_slot, p\\.dist_key, p\\.recent_key, p\\.id"`, `[R1, R2, R3] = FEED_NEAR.ringsKm`, `base(viewer) = [R1, R2, R3, FEED_NEAR.minLikes, 13.76, 13.76, 100.5, "TH", "TH", viewer, viewer, viewer]`, `valuesOfNear(viewer, cursor)` as the table above. Tests, each run for the first page and the page after a cursor, for a viewer and a guest, unless it says otherwise:
  - `FEED_NEAR holds the numbers of the design`: `assert.deepEqual({ ...FEED_NEAR }, { leadCount: 5, ringsKm: [5, 10, 20], minLikes: 1 })`.
  - the existing "hides what the viewer cannot see before the lead list is chosen, cuts the page after the rule, and binds every value in order" (`assertHiddenRule`, `blockRule("v.owner_user_id")`, `reportRule("clip", "v.id")`, `assertPageIsCutAfterTheRule(text, NEAR_ORDER)`, `values` equal `valuesOfNear`, no `owner_user_id IS DISTINCT FROM`), and "returns every column the mapper reads".
  - `numbers the candidates by ring, then likes, then distance, then newest, then id, and only the candidates`: the folded text includes `CASE WHEN n.is_candidate THEN row_number() OVER (PARTITION BY n.is_candidate ORDER BY (CASE WHEN n.dist_km <= ?::float8 THEN 1 WHEN n.dist_km <= ?::float8 THEN 2 ELSE 3 END), n.like_count DESC, n.dist_km, n.created_at DESC, n.id DESC) END AS candidate_rank`.
  - `counts likes now, with no clock`: the text includes `(SELECT count(*) FROM video_likes l WHERE l.video_id = v.id)::int AS like_count` and `s.like_count >= ?::int` and has no `l.created_at`.
  - `clamps the distance and computes it only for a post with both coordinates`: includes `CASE WHEN v.latitude IS NOT NULL AND v.longitude IS NOT NULL THEN (2 * 6371.0088::float8 * asin(least(1::float8, sqrt(greatest(0::float8,` and ends that expression with `END AS dist_km`.
  - `orders everyone else by distance with no coordinates last, then newest`: includes `COALESCE(n.dist_km, 'Infinity'::float8) AS dist_key` and `-extract(epoch FROM n.created_at) AS recent_key`.
  - `does not read the seed, the clock or the boosts`: the text has none of `rank_key`, `user_follows`, `md5`, `ln(`, `power(0.5`; the values hold neither the seed nor the clock; two calls with seeds "4242" and "7" and `now` an hour apart give the same text and the same values.
  - cursor page only, for a viewer and a guest: `reads the cursor's place from feed_videos alone with the page's own distance expression`: the text matches `> \(SELECT p\.cursor_slot, (COALESCE\(CASE WHEN k\.latitude IS NOT NULL .+? END, 'Infinity'::float8\)), -extract\(epoch FROM k\.created_at\), k\.id FROM feed_videos k WHERE k\.id = \?::uuid\)`; the `CASE ... END` over `k.` with `k.` read as `v.` equals the page's `CASE ... END AS dist_km`; the matched place text has no `user_blocks`, `reports` or `s.`.
  - the existing "asks a guest the same text as a viewer, with null where the viewer was", "runs today's statement when there is no position, no seed, or a lead count of 0" (ADR-022's `AS rank_key` statement; no position, no seed, leadCount 0 each), and "binds the numbers it is given" with `{ leadCount: 2, ringsKm: [1, 2, 3], minLikes: 3 }`: first page `[2, 2, 1, 2, 3, 3, 13.76, 13.76, 100.5, "TH", "TH", V, V, V, 2]`, cursor page `[2, 2, CURSOR, 2, 2, 2, 1, 2, 3, 3, 13.76, 13.76, 100.5, "TH", "TH", V, V, V, 13.76, 13.76, 100.5, CURSOR, 2]`.
  - route: `reads the header on /v1/feed, rounds it again and binds it`: `near.values.slice(6, 9)` equals `[13.76, 13.76, 100.5]` and the unrounded numbers are not in the values.
- [ ] **Step 2: Watch it fail.** Run `npm --prefix backend run test:moderation`. Expected: `FAIL` in `nearFeed.test.ts` only (the numbers, the statement text and the values of the near tests; `FEED_NEAR` has no `ringsKm`), every other moderation test still passing; read each failure's message and check it fails because the feature is missing, not because of a typo in the test.
- [ ] **Step 3: Implement** the type, the constant, the doc comments (rewrite the two comments to the rule above, in the voice of the file) and the two statements exactly as the table says; fix the comment in `backend/src/index.ts`. Keep the near branch's variables unrelated to the seed: the branch destructures `near` and `position` only.
- [ ] **Step 4: Watch it pass.** `npm --prefix backend run typecheck` and the same `test:moderation` run. Expected: both exit 0, no failures; ledger the test count.

### Task 2: Prove the SQL on a real PostgreSQL engine (scratch, not committed)

**Files:**
- Create (scratch, untracked): `.superpowers/nearest-feed-proof/` with `db.mjs`, `bundle.mjs`, `neon-shim.js`, `data.mjs`, `proof-nearest.mjs` (copies of the launch gate's harness in `.superpowers/near-feed-proof/`, adapted; never edit that folder).
- Read: `backend/src/db/feed.ts` (the real `listFeedVideos` is bundled by esbuild, the driver swapped for the shim), `backend/sql/*.sql` (every migration applied unchanged).

**Interfaces:**
- Consumes: Task 1's `listFeedVideos` and `FEED_NEAR`.
- Produces: a run log with the number of checks and 0 failures, and a table of mutation runs each with failures; the numbers go in the ledger and in ADR-024.

- [ ] **Step 1: Install PGlite offline** into a NEW EMPTY directory (`npm install --offline --ignore-scripts --no-audit --no-fund --prefix <dir> @electric-sql/pglite@0.6.3`), then `export PGLITE_PKG=<dir>/node_modules/@electric-sql/pglite`, and run every script with the harness folder as the working directory.
- [ ] **Step 2: Write `proof-nearest.mjs`** with an oracle in plain JavaScript of the rule in the Global Constraints (great-circle distance with the same constants; lead candidates; ring numbering; the rest by distance, no coordinates last, then newest, then smaller id) and the checks below, over about 200 posts and the 8 positions of the old proof plus ring-edge positions (a post 4.99 km, 5.00 km and 5.01 km from a viewer, the same at 10 and 20 km, found by bisection to the last bit as the old proof does for the radius):
  - the whole walk equals the oracle: 8 positions x viewer and guest x 11 seeds x page sizes 1, 2, 3, 5, 6, 7, 20, 50; no post twice; the first page starts with the leads; a hidden post (blocked author, blocker, reported) never leads or appears for the viewer, and leads for a guest when it is the most liked near one;
  - two seeds, and two ranking hours, give the identical walk with a position;
  - a post with only latitude or only longitude, and a post with neither, is last and never a lead; likes made after the old ranking clock count; a post nobody liked is never a lead; a 6th candidate sits among the ordinary posts at its distance;
  - ring before likes (1 like at 4 km before 100 likes at 6 km); likes before distance inside a ring; nearer before newer on equal likes; newer before the larger id; larger id on a full tie (the lead window); equal distance (one pin): newest first, then the smaller id, page size 1 neither skips nor repeats;
  - other numbers (`leadCount` 2, 8 and 50, rings `[1, 2, 3]`, `[20, 20, 20]` (one radius), `[5, 10, 20]` with `minLikes` 3), the country filter, and no position / no seed / `leadCount` 0 reproducing ADR-022's order exactly;
  - cursors: a cursor that does not exist gives an empty page; a cursor on a reported post, on a blocked author's post and on a blocker's post pages from its ordinary place and never returns itself; a cursor on each lead gives the oracle's next posts; a lead whose likes were deleted between two pages, and an ordinary post that gained likes, page as the Global Constraints say.
- [ ] **Step 3: Run it against Task 1's code.** `node bundle.mjs && node proof-nearest.mjs`. Expected: `N checks, 0 failures`, exit 0. Also run it once with the OLD `feed.ts` (`git stash` is NOT allowed: bundle a copy of `git show HEAD:backend/src/db/feed.ts` instead) to see it fail loudly, so the oracle is shown to discriminate.
- [ ] **Step 4: Mutation runs.** In `neon-shim.js` a `MUTATION=<name>` edits the near statements' text before they run. Each of these must make the proof fail: a reported post not hidden; the reverse block not hidden; the hidden rule applied after the window; the country filter applied after the window; leads ordered by likes before ring; likes ignored in the lead order; ties of the lead window ascending by id; the cursor slot constant; the cursor page inclusive (`>=`); the ring edge exclusive (`<` for `<=`); `minLikes` ignored; no guard on one NULL coordinate; no-coordinates posts first (`'-Infinity'`); `recent_key` ascending (oldest first); the distance flat-earth; `asin` not clamped. Record for each: the number of failures (it must be above 0) and that the shim reports it changed at least one statement. Any mutation with 0 failures is a hole in the proof: add the check that closes it and rerun.

### Task 3: The documents

**Files:**
- Create: `docs/adr/024-nearest-first-feed.md`
- Modify: `docs/adr/022-ranked-feed.md`, `docs/adr/023-launch-location-gate.md` (a "superseded in part" note at the top, and the lines that state the 50 km radius or the shuffle after the leads), `docs/adr/README.md` (a row for 024; the row for 023 says where it was superseded)
- Modify: `README.md` (the `GET /v1/feed` row, about line 175, Thai), `ARCHITECTURE.md` (the feed rows at about lines 44, 170, 523, 732 where they state the lead list, 50 km or the order after the leads)
- Modify, only if a line states a count that changed: the backend test count wherever the docs pin it.

**Interfaces:**
- Consumes: Task 1's final text and Task 2's numbers.
- Produces: ADR-024 (the rule, where it comes from, the owner's words, what is superseded, the known limits of the spec, the proof numbers and the way back `npx wrangler rollback 7a3e0891-efba-4538-a021-5ebe800391f4 --name marauders-api`), no document that still says the lead list is "within 50 km" or that the rest "keeps ADR-022's shuffle" for a request with a position.

- [ ] **Step 1: Snapshot the owner's four files** before editing `README.md` and `ARCHITECTURE.md` (a copy of each in the scratchpad, plus `git diff --stat` and `shasum` of the two Swift files), so the end state can be compared.
- [ ] **Step 2: Write the documents.** `Edit` with exact text, one hunk per stale statement; never touch his lines (README.md about line 214, ARCHITECTURE.md about line 306).
- [ ] **Step 3: Check.** `git diff --stat` shows the four of his files plus my files; his two Swift files are byte-identical to the snapshot; `diff` of each snapshot of `README.md` and `ARCHITECTURE.md` against the file now shows only my hunks; `grep` of the tracked docs for `50 km` and `radiusKm` finds nothing stale.

---

## Closing checks (run after the last task, before the review)

- [ ] `npm --prefix backend test` (the whole suite, as the deploy would). Expected: exit 0; the count is 1127 plus or minus the near tests added or removed, and ADR-024 and any pinned count say the number that was read.
- [ ] The secret scan of the diff (`git diff` and the new files: no token, key, e-mail, or coordinates of a post or of the owner's position), because the repository is public.
- [ ] A hand-built review package (nothing is committed, so `review-package` has no range): the diff of my files plus the new untracked ones, the plan, the spec, and the ledger's rulings, to one fresh reviewer on the most capable model, briefed with this plan's Review Focus verbatim and told to return its report as text.
