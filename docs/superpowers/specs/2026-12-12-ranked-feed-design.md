# The feed is a weighted shuffle, not a list sorted by time (design)

**Date:** 2026-12-12  
**Size:** a small change in two layers: one optional query parameter and two ranked statements in the Worker, one per-launch value and one placement rule in the app, their tests, an ADR and the docs. No migration. The Worker deploy and the app build are separate steps.  
**Status:** approved by the owner on 2026-12-12 ("อนุมัติ ไปต่อ"). He picked the approach first ("เอา B", from the three options put to him in the conversation), then approved this design as put to him in Thai: the weights and their numbers, the ranking clock, the seed per launch, the upload rule and the calls in *Calls the builder made*. No reviewer read it (a small change). Shipped since: run as `docs/superpowers/plans/2026-12-12-ranked-feed.md` says on the branch `ranked-feed`, committed as `8f787dc` (the ADR's status line fixed in `d55ffd0`), merged into `main` as a fast-forward and pushed on 2026-12-12, and the Worker was deployed to production the same day (version `0f44f3d4`, the one before it `76174056`). The record is `docs/adr/022-ranked-feed.md`. Since 2026-12-13 a request that carries a position is ordered as `docs/adr/024-nearest-first-feed.md` says; this shuffle still orders a request with a seed and no position.

## Intent

On 2026-12-12 the owner wrote "algorithm ในการแสดงวีดีโอ ไม่อยากให้เรียงเป็นลำดับ" (the algorithm that shows the videos should not be an ordered list) and asked which way to go. He gave no further reason. The builder's reading, which he has not corrected: older posts should be seen too, and a viewer should not meet the same posts in the same order on every launch. The options were (A) a shuffle fixed per launch, (B) the same shuffle with weights, (C) a real recommender. He picked B, described to him as: new posts, accounts the viewer follows, and posts with many likes get a better chance to come first.

Success: the main feed has a different order on each launch and no repeats inside one launch. A post made today, one by an account the viewer follows, or one that people like tends to come earlier than an old, unliked post by a stranger, and any post can still come first. Nothing else changes: the map pins, the profile grid, installed app builds, the UI tests.

## What is there today

Read from the code at `8d220f4`; the count of posts was read from the guest feed of production on 2026-12-12.

- `GET /v1/feed` and `GET /v1/map/clips` run one function, `listFeedVideos` (`backend/src/db/feed.ts`). It sorts by `sort_order DESC, created_at DESC, id DESC`; `sort_order` is `MAX + 10` at every upload, so this is newest first. The page after a cursor is `(sort_order, created_at, id) < (the cursor clip's)`, and the app's cursor is the id of the last clip it holds. The profile grid has its own statement (`listUserFeedVideos`), also newest first.
- The app asks for 20 at a time, appends a page without repeats (`appendUnique`), and after an upload calls `reload()` and focuses the new clip **only if it is on that first page** (`AppCoordinator.handleUploadCompleted`). Tapping a map pin walks pages until the clip is found (`ensureVideoLoaded`, at most 50 pages). The startup cache shows the two clips it saved last launch before the fresh page; it needs no change.
- Production holds 5 posts from 2 accounts. No view, skip or watch-time data exists anywhere in the app or the Worker.

## Goals, non-goals, anti-goals

- **Goals:** `/v1/feed` can return a weighted shuffle that is fixed for one launch; the app asks for it on every page of a launch; a clip the viewer has just uploaded is first for them; the tests hold all of it.
- **Non-goals:** a recommender (needs watch data and users); "seen" tracking (on a small catalog the viewer meets the same posts again in another order, and this does not change that); "no two in a row from one author"; a re-shuffle button or pull-to-refresh; a new field in the answer; a migration; the map pins' order; using `sort_order` in the ranked order (nothing sets it by hand).
- **Anti-goals:** a feed that repeats or skips posts inside a launch because the order moved between two pages; a few posts that take every first place (the likes factor is logarithmic, so it flattens); anything that breaks an installed build or makes a UI test random.

## Constraints

- The Worker keeps nothing between requests and the app pages by the last clip's id, so the order of a launch must be a pure function of what the app sends (`seed`) and of rows that do not move.
- The Neon driver composes no fragments: each statement is written out whole, as `listFeedVideos` does today. The ranked page therefore has two statements (first page, page after a cursor).
- No `seed` means today's statements, unchanged: installed builds, the map and the existing ORDER BY tests stay valid.
- The hidden rule (blocks, reports) stays in the WHERE of every statement that lists posts; the cursor's own place is read without it, as today.
- Every page scores every post: the cost grows with the number of posts. Fine for thousands; the sign that it is not is a slow feed, and the answer then is to rank only a bounded candidate set. Not built now.
- The Worker's tests use a fake driver, so they can pin statement text and bound values but not the order. The order can only be shown on a real PostgreSQL: a PGlite run in a scratch directory, which downloads a package and **is held for the owner's yes**, as the proof of migration 028 was.

## Approaches

1. **A. Seeded shuffle, equal weights.** Simplest. New posts sink as easily as old ones. It is B with every weight 1, so nothing built for A is wasted.
2. **B. Seeded weighted shuffle (the owner's pick).** One statement orders by a random draw whose odds depend on how new a post is, whether the viewer follows the author, and how many likes it has. Trade-offs: numbers to tune, which cannot be tuned yet on 5 posts; a little more SQL.
3. **C. A real recommender.** Dropped: it learns from watch time and skips, which nothing records, and from enough people, which there are not yet.
4. **Shuffle each page in the app.** Dropped: it mixes only inside a page, and the pages stay newest first.
5. **`ORDER BY random()` on each request.** Dropped: every page is a new draw, so pages repeat and skip posts.

## Design

**The order.** Every post gets a weight `w = F × L × R` and a number `u` strictly between 0 and 1 taken from a hash of its id and the launch's seed. Posts are sorted by `−ln(u) / w` ascending, then by id. This is a weighted draw without replacement: every post can come first, and a post of weight 4 comes first four times as often as one of weight 1.

- `u = ((('x' || substr(md5(id::text || ':' || seed), 1, 13))::bit(52)::bigint) + 0.5) / 2^52`.
- **F, new:** `1 + 3 × 0.5^(age_hours / 24)`, the age running from `created_at` to the ranking clock and never below 0: 4 for a post just made, 2.5 after a day, 1.4 after three days, about 1 after a week.
- **L, likes:** `1 + 0.5 × ln(1 + likes)`, counting the likes made at or before the ranking clock: 1 with none, 1.7 with 3, 2.2 with 10, 3.3 with 100.
- **R, followed:** 3 when the signed-in viewer follows the author (a follow made at or before the ranking clock), 1 for everyone else and for a guest.
- The numbers are one block of constants (`FEED_RANK`, in `backend/src/db/feed.ts`); a boost of 0 switches its factor off.
- **The ranking clock** is the Worker's time rounded down to the hour, computed in the Worker and bound as a parameter so a test can pin it. The app sends no time, so there is no client clock to trust. Inside an hour nothing time-based moves, and a like or a follow made in the middle of a launch does not move the rest of that launch. What can still move a page boundary is an unlike, an unfollow, a deleted post, or the clock reaching the next hour during a launch. The effect is a post shown twice (the app drops repeats) or one left out for the rest of that launch.

**The request.** `GET /v1/feed?seed=<integer 0 to 4294967295>` with the usual `limit`, `cursor` and `country`. `parseFeedSeed` (in `validation.ts`) accepts digits only, at most 10 of them and at most 4294967295, and answers 400 otherwise. `/v1/map/clips` ignores `seed`. The answer has the same shape as today's.

**The Worker.** `listFeedVideos` takes an optional seed. With one it runs a ranked statement: a derived table scores every post (not a `WITH`: the moderation tests forbid a CTE in a statement that lists a page, so that no LIMIT can cut a page before the hidden rule), and the outer query keeps the posts inside the country filter, past the cursor's `(key, id)`, that the hidden rule does not hide (the same `NOT EXISTS` pair as today's statements), ordered by `key, id`, limited. The cursor's key is computed by the same expression from `feed_videos` alone, so a post that became hidden since it was served is still a place to page from. A cursor post that was deleted gives an empty page, as today. (Clarified when the plan was written; the behaviour is the one the owner approved.)

**The app.**
- The seed travels from `APIConfiguration.feedRequestURL` (a `seed` item on the feed, never on the map) through `FeedAPIClient`, `FeedRepository` and `FetchFeedUseCase`.
- `VideoFeedViewModel` makes a `UInt32` seed when it is created and again in `resetForSessionChange()` (sign-in and sign-out). Every feed request of the launch carries it: the first page, the next pages, `reload()`, the refresh after a cached start, `syncHeadWithServer`. `reload()` keeps it, so "try again" gives the same order. The seed comes from an injectable closure so tests can fix it.
- After an upload, `handleUploadCompleted` reloads, then makes the uploaded post the first of the list (removing it from wherever the reload put it) and focuses it. Without this the focus would be skipped whenever the post is not on the first page.
- The map pins and the profile grid are unchanged. Tapping a pin still walks pages until the clip is found; with a ranked feed that can take more pages once the catalog is large (a deferred minor, not built now).
- `UITestFeedRepository` ignores the seed, so the UI tests stay deterministic.

**Docs.** `ARCHITECTURE.md` (the `/v1/feed` row and the feed line), a new `docs/adr/022-ranked-feed.md` and its index row, and any README line that says the feed is newest first.

## Calls the builder made

1. A new seed on every launch and on every sign-in or sign-out, not when the app returns from the background (the feed does not reload then today either).
2. The ranking clock is the Worker's hour, not a time the app sends.
3. The numbers (new ×4 with a one-day half-life, likes logarithmic, followed ×3) are first guesses: 5 posts cannot tune them. They sit in one block so changing them is one edit.
4. The viewer's own posts rank like anyone's, except that a post uploaded just now goes first.
5. The map and the profile stay newest first, and so does any build that sends no seed.
6. A guest has no follows, so R is 1 for a guest.
7. A deleted cursor post gives an empty page, as today; it is not fixed here.

## Left to the builder

The text of the two statements (the shape above is the contract), the names (`FEED_RANK`, `feedSeed`, the seed closure), how the seed reaches the repository (a parameter on the protocol with the test doubles updated, or an extension that keeps them compiling), the wording of the ADR and the docs, and which UI tests to run (those that upload and open a clip, not the whole target, unless the owner asks).

## Verification and the way back

**Tests, red first.** Worker: `parseFeedSeed`; the ranked statements (text and bound values: seed, ranking clock, viewer, cursor, country, limit; the hidden rule in both); no seed leaves today's statements unchanged; a seed on `/v1/map/clips` is ignored; a bad seed is a 400. App: the feed URL has `seed` and the map URL has none; every page of a launch sends the same seed; a new seed after a session change; `reload()` keeps it; an uploaded post is first, once.

**Proof on a real PostgreSQL (held for the owner's yes, about 27 MB to download into the scratchpad).** With about 200 posts of different ages, likes and follows: the pages together hold every post exactly once; the same seed gives the same order; two seeds give different orders; fresh, followed and liked posts come first more often, in about the ratio of their weights; a hidden post never appears, and a cursor that became hidden still pages.

Also `npm test` in `backend`, the app's unit target on the iOS 27.2 simulator (the builder's own, never the owner's Run), `swift-format lint --strict` on the changed files and `Scripts/check-layers.sh --strict`.

**Not checked:** a real iPhone, a TestFlight build, and how the order feels on a real catalog (production has 5 posts). Nothing is committed, pushed or deployed until the owner says so. The Worker goes first, since an installed build sends no seed and sees no change; the app build follows. The way back is `npx wrangler rollback` for the Worker and `git revert` for the code.
