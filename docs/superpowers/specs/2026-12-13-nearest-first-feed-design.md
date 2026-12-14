# Nearest first, with the popular posts near you in front (design)

**Date:** 2026-12-13. **Status:** APPROVED by the owner on 2026-12-13 ("อนุมัติ เริ่มเลย"). He picked the rule ("เอาแบบรวม ก") from two merged designs put to him the same day, gave its radii as "(รัศมี 5, 10, 20 กม.)" and, when approving, said how the lead list is sorted: "รายการนำ เรียงวงในก่อน 5 กม และใน 5 กม เรียงยอดไลน์" (the inner ring first, then likes inside a ring), which is the builder's reading of the three numbers as rings, written in *Calls the builder made*. Shipped the same day: built on the branch `nearest-first-feed` (from `346afbb`) and committed as `ba58a0b`; merged into `main` as a fast-forward and pushed, and the Worker was deployed to production (version `f0ad8ae6`, the one before it `7a3e0891`). The plan is `docs/superpowers/plans/2026-12-13-nearest-first-feed.md` and the record is `docs/adr/024-nearest-first-feed.md`.

## Intent

On 2026-12-13 the owner looked at the feed on his iPhone and said the order was wrong: he saw bff1c3a4 then f8b61d9b and expected bff1c3a4 then 342f2707, "because 342f2707 is nearer to the user than f8b61d9b" (ลำดับการแสดง feed ยังไม่ถูกต้อง). He wants the nearer post first, and still the popular posts near him in front (his 2026-12-12 pick, ADR-023 approach B). He gave no further reason.

Why the order was "wrong": distance decides one thing today, who is a lead (up to 5 posts with at least one like within 50 km). Everything after the leads is ADR-022's weighted shuffle, which never looks at distance. Checked on production on 2026-12-13 with 24 seeds and no coordinates printed: a viewer standing at either end of the area sees the identical order (24 of 24), the liked post leads every time (24 of 24), and 342f2707 comes before f8b61d9b in 13 of 24 launches (chance). So this is a new rule, not a bug in the shipped one.

Success, for a viewer who has a position: the first posts are the liked posts that are near, then everything else from near to far. On the seven production posts, a viewer by bff1c3a4 sees bff1c3a4, 342f2707, Hello (a9c04f4e, the only liked post), f8b61d9b, c5a19a52, 28ec1c18, d2bef4dc.

## What is there today

- `listFeedVideos` (`backend/src/db/feed.ts`): with a seed and a position, two near statements (the first page and the page after a cursor, each written out whole) sort by `(lead_slot, rank_key, id)`. The slot is 1 to 5 for up to 5 leads (at least `minLikes` likes now and within `radiusKm`, numbered by likes, newest, id) and 6 for everyone else; `rank_key` is ADR-022's shuffle score. `FEED_NEAR = { leadCount: 5, radiusKm: 50, minLikes: 1 }`.
- Without a position, ADR-022's shuffle (seed only); without a seed, newest first. The map's pins (`/v1/map/clips`) and the profile grid never use any of this.
- The app already sends the position (two decimals) with the seed on every non-map feed request, cursor pages included (`FeedAPIClient`). Nothing in the app has to change.
- Production holds 7 posts, 1 of them liked; two are about 10,000 and 12,700 km from the other five.

## Goals, non-goals, anti-goals

- **Goals:** with a seed and a position the page order is the lead list (near and liked), then every other post by distance, nearest first; it is one total order, so keyset paging holds for any page size with no repeats or skips on stable data; a feed without a position or a seed is unchanged.
- **Non-goals:** any change in the app; a label, section or picker in the feed; the map, the profile grid and the feed without a position; a notion of "popular" beyond likes; tuning the numbers on real data (7 posts, 1 like); keeping the position anywhere.
- **Anti-goals:** one bad row failing a page (the distance clamp stays); a post with no coordinates vanishing from the feed; a repeat or a skip between two pages; a position finer than about 1 km leaving the phone (unchanged); a broken Run for the owner.

## Constraints

- The Neon driver composes no SQL fragments, so each statement is written out whole. The moderation helpers (`backend/test/moderation/support.ts`) require, in every statement that lists a page, the hidden rule before the final `ORDER BY`, no `WITH`, exactly one `LIMIT`, and the page cut by `ORDER BY … LIMIT ?` at the end.
- The hidden rule (blocks, reports) applies before the lead list is chosen, so a post the viewer hid takes no slot.
- Likes for the lead list are counted now, not at the ranking clock (as in ADR-023).
- The position is rounded to two decimals (about 1 km) before the Worker sees it, so ring edges are fuzzy by about a kilometre.
- PostgreSQL's `asin` raises for an argument above 1, so the distance keeps its clamps.

## Approaches

1. **Nearest for everything** (the owner's earlier option 1): likes only break ties. *Dropped:* the "popular near you" of 2026-12-12 goes.
2. **Likes lead within 50 km, then nearest** (his earlier option 2): *Dropped:* Hello, 22 km away, would come before bff1c3a4, the opposite of his example.
3. **Merged ก: the lead list limited to near posts, the rest nearest first.** *Chosen by the owner.*
4. **Merged ข: one score, distance ÷ (1 + b × likes).** *Dropped:* on his posts no b gives both his example and a like that shows (it needs b < 1.645 and b > 1.649).

## Design

**The order** (a request with a seed and a position; everything else as today):

1. **The lead list:** up to `leadCount` (5) posts that have coordinates, lie within the outer ring and have at least `minLikes` (1) likes now. They are numbered by ring (within 5 km, then 10, then 20), then more likes first, then nearer, then newer, then the larger id.
2. **Everyone else:** by distance, nearest first. A post without coordinates comes after every post that has them.
3. The page is cut from one total order, `(lead slot, distance key, tie-breaks, id)`, with the cursor's own place read from `feed_videos` and the same window as today.

| viewer | order on the seven production posts (* = one like) |
|---|---|
| by bff1c3a4 | bff1c3a4, 342f2707, a9c04f4e*, f8b61d9b, c5a19a52, 28ec1c18, d2bef4dc |
| by 342f2707 | a9c04f4e*, 342f2707, bff1c3a4, f8b61d9b, c5a19a52, 28ec1c18, d2bef4dc |
| at the c5a19a52 / f8b61d9b pin | a9c04f4e*, f8b61d9b, c5a19a52, 342f2707, bff1c3a4, 28ec1c18, d2bef4dc |

**The numbers:** `FEED_NEAR = { leadCount: 5, ringsKm: [5, 10, 20], minLikes: 1 }`. The rings are a tuple of three, because each statement is written out whole. Three equal numbers make one radius.

**The seed:** with a position, the near statements no longer read the seed, the ranking clock or the boosts of ADR-022, so nothing in the order depends on the launch or the hour: two launches from the same place show the same order until a like or a post changes it. The seed still decides whether the ranked path is taken at all.

**The app:** no change. One interplay is known and left alone here: the startup cache (6 hours, up to 2 video clips) shows a cached clip before the Worker's first post on a launch that restores it.

**Docs:** a new ADR-024 records the rule and where it comes from; ADR-022 and ADR-023 get a note that the lead list and the order after it are superseded in part; README.md (the `/v1/feed` row) and ARCHITECTURE.md (the feed rows and the position and launch-gate paragraphs) are brought in line. Both of those files hold the owner's own uncommitted edits, so only the builder's hunks are staged.

## Calls the builder made

- **"5, 10, 20" is read as three rings, not as three values to compare and not as one value to pick.** A closer ring comes first and likes decide inside a ring. A single radius is the same code with three equal numbers.
- The cap of 5 leads and the minimum of one like are unchanged.
- Likes order the leads only. They are not a tie-break for the rest, so a like arriving mid-scroll does not move the rest of the feed.
- Without a position nothing changes, and the seed is unused when there is one.
- A post with no coordinates goes last instead of being dropped.

## Left to the builder

The SQL shape (the distance computed once in the innermost select, the ring as a `CASE`), the keyset tuple that gives newest-first ties if that stays simple (otherwise the id), the test names, and the ADR-024 text.

## Known limits

- With a position the feed is stable: a viewer who stays put sees the same posts on top at every launch. A new post far away sinks, and ADR-022's new, liked and followed boosts no longer apply.
- A like moves a post only if the post is within 20 km, and then only into the lead list.
- A liked post within 20 km comes before a nearer unliked one. That is the merge. On the owner's data a viewer about 3 km from bff1c3a4 toward 342f2707 is inside Hello's 20 km ring and sees Hello first; lowering the outer ring is one number.
- The lead list can move between two pages when someone likes or unlikes a post (accepted in ADR-023).
- Posts about a kilometre apart can swap, because the position is rounded.
- A launch that restores the startup cache starts with the cached clip, not with the nearest post.
- Nothing is tuned on real data.

## Verification and the way back

- `backend/test/moderation/nearFeed.test.ts` rewritten for the new statements, then the whole backend suite (1127 tests when ADR-023's Worker was deployed).
- The near-feed PGlite proof (`.superpowers/near-feed-proof/proof-near.mjs`, a real PostgreSQL engine with a JS oracle) for the new order: several positions, page sizes from 1 up, the cursor pages equal to the first page cut, the hidden rule, likes counted now, posts without coordinates, ring edges, and mutation runs.
- After a deploy (only on his word): the guest smoke against production, then a Run on his iPhone to see the first post.
- The way back after a deploy: `npx wrangler rollback 7a3e0891-efba-4538-a021-5ebe800391f4 --name marauders-api` (the version that is live today). Renewing the wrangler login is his step.
