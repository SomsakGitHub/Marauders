# The launch location gate and "popular near you" (design)

**Date:** 2026-12-12  
**Size:** a project, a little larger than the ranked feed (ADR-022): a launch gate with a block screen and a position reader in the app, one request header and one lead rule in the two ranked statements of the Worker, their tests, a proof on a real PostgreSQL, an ADR and the docs. No migration. The Worker deploy and the app build are separate steps.  
**Status:** approved by the owner ("อนุมัติ ไป ต่อ"). He chose what happens on Don't Allow ("บล็อกจนกว่าจะเปิดใน Settings", from two options put to him) and approach B ("เอา B", from the two put to him) on 2026-12-12. Everything else is the builder's call and is listed in *Calls the builder made*. A fresh reader checked the draft against the code and found nothing that needed the owner; its small notes are folded in. Shipped since: built natively on the branch `launch-location-gate` and committed as `220ceda`; merged into `main` as a fast-forward and pushed on 2026-12-13, and the Worker was deployed to production the same day (version `7a3e0891`, since replaced as the live Worker by `f0ad8ae6` of `docs/adr/024-nearest-first-feed.md`). The plan is `docs/superpowers/plans/2026-12-12-launch-location-gate.md` and the record is `docs/adr/023-launch-location-gate.md`.

## Intent

On 2026-12-12 the owner wrote "เข้าแอปมาบังคับถามตำแหน่งผู้ใช้ เพื่อหาคลิปยอดนิยมมาแสดงให้ดู" (on entering the app, force asking for the viewer's location, to find popular clips and show them). He gave no further reason. The builder's reading, which he has not corrected: a new viewer's first screen should feel alive, with the clips people like most around them first.

Success: a viewer who has allowed location opens the app and the first clips are the most liked ones within 50 km of where they are, then the feed goes on as it does today. A viewer who has not allowed it cannot use the app until they do.

## What is there today

Read from the code at `d55ffd0` (2026-12-12).

- **The app never asks for location at launch.** The system prompt is raised in three places only: the sign-in sheet (`SignInLocationViewModel`: it needs Always, to find the viewer's country before Sign in with Apple), the Map tab (`MapViewModel`: signed-in viewers only, While Using, behind `MapLocationRequiredView`) and the upload flow (`UploadVideoViewModel`). A guest who only watches the feed is never asked.
- **The launch path.** `MaraudersApp.body` shows `ClientKeyBlockedView` or `UpdateRequiredView` instead of `AppRootView` when the build is not the pass or is too old. `AppRootView` holds the splash, which goes once the first feed load is over and `SplashHold.minimum` (1.5 s) has passed (`presentSplash`). `VideoFeedViewModel.loadIfNeeded` starts that load as soon as anything asks (the feed screen's `.task`, the splash): it restores the clips saved by the last launch first when there are some (`FeedStartupCache`) and refreshes behind them, otherwise it calls `reload()`.
- **The feed already carries one launch value.** Every feed request has the launch's `feedSeed`: `VideoFeedViewModel`, `FetchFeedUseCase`, `FeedRepository` (a requirement with a default), `DefaultFeedRepository`, `FeedAPIClient`, `APIConfiguration.feedRequestURL`. `GET /v1/feed?seed=` runs the two ranked statements of `listFeedVideos` (`backend/src/db/feed.ts`): the first page and the page after a cursor, ordered by `rank_key, id` (the weighted shuffle of ADR-022: new, liked, followed). It knows nothing about where the viewer is. The map's pins and the profile grid are newest first and never ranked.
- **"Popular" can only mean likes** (`video_likes`). Comments are hidden and nothing records views.
- **Every upload has coordinates** (the upload route requires a latitude and a longitude, stored on `feed_videos`); a row from before the columns existed may have none.
- **A guest has no account**, so no row to keep a position on. The feed works for guests, and so must this.
- **Production held 5 posts from 2 accounts** on 2026-12-12.

## Goals, non-goals, anti-goals

- **Goals:** the app asks for While Using location at launch and blocks until it is allowed; the feed request carries a coarse position; the first page leads with up to 5 popular posts near the viewer and the ADR-022 shuffle goes on after them with no repeats; an installed build (no position) sees no change.
- **Non-goals:** a notion of "popular" beyond likes; a label, section or picker in the feed ("Popular near you", a radius); moving the leads around on the phone; keeping the position (the Map tab's once-per-session report and location sharing already keep one for signed-in viewers; this adds none); tuning the numbers on real data; any change to the map's pins, the profile grid or the Sign in flow; Always for every viewer.
- **Anti-goals:** a stuck screen for someone who allowed location but has no fix (a Simulator with no location set, a bad signal); a clip playing or heard behind the block screen; a feed that repeats or skips posts inside a launch because the lead list and the shuffle disagree between two pages; a position finer than about 1 km leaving the phone; a broken UI test or a broken Run for the owner.

## Constraints

- **App Store review.** Guideline 5.1.1(iv) says an app must not force people to consent to data access it does not need, and the feed works without location, so blocking the whole app is a risk at App Review, and at the beta review an external TestFlight group needs (internal testers have none). The owner chose the block knowingly, after being told, on 2026-12-12. The review notes that explain the gate are his.
- **The Worker keeps nothing between requests and the app pages by the id of the last post it holds**, so the order of a launch must be a pure function of what the app sends (the seed and the position) and of rows that do not move during it.
- **The Neon driver composes no fragments**, so each statement is written out whole. The moderation helpers (`backend/test/moderation/support.ts`) require, in every statement that lists a page, the hidden rule (a `NOT EXISTS` pair, the viewer bound in each group, before the final `ORDER BY`), no `WITH`, exactly one `LIMIT` and the page cut by `ORDER BY … LIMIT ?` at the end. A lead list written with a window function or a derived table meets that; one written with a second `LIMIT` or a CTE does not.
- **The hidden rule applies before the lead list is chosen**, so a post the viewer blocked or reported never takes one of the 5 places.
- **PostgreSQL's `asin` raises for an argument above 1**, which rounding in the haversine can produce (two nearly antipodal points); one such post would fail every ranked page for everyone, as the age's `power` could before ADR-022's cap. The distance expression clamps it, and the proof runs it.
- **A permission change is outside the app.** Once the viewer has answered Don't Allow the system will not ask again; the only way back is Settings. Allow Once ends after the app has been out of use for a while, so a later launch, or a return to the foreground, asks again.
- **Location texts.** `NSLocationWhenInUseUsageDescription` (English and Thai, `InfoPlist.xcstrings`) must say what the location is now used for; the Thai wording is the owner's to review, as for every new Thai string.

## Approaches

**What the viewer sees:**

1. **A. A "near" weight inside the shuffle.** The same feed; posts that are near and liked come first more often; a far, unliked post can still come first, rarely. Never empty, tunable in one block. *Offered; the owner did not take it:* "popular near you" is a tilt, not a promise.
2. **B. A leading list.** The 5 most liked posts within a radius always come first, most liked first, then the shuffle. **The owner's pick.** Literal and easy to explain; every viewer in one area sees the same first posts on every launch (which gives back part of the "not in sequence" he asked for the same day), and the list is empty where nothing near is liked. A radius and a minimum of likes have to be chosen.
3. **The phone re-sorts each page by distance.** *Dropped:* it sorts 20 posts at a time, so a popular post on page 5 never comes first, and it ends the one order per launch that the paging relies on.

**How the order is made (the owner's B, built):**

1. **In the Worker, as one total order: the lead list, then the rest** (chosen). Keyset paging keeps working for any page size, with no repeats and no skips on stable data.
2. **In the Worker, as a second request for the leads, merged by the app.** *Dropped:* two orders to keep consistent across pages and a merge with duplicates on the phone.

**When the first page is asked for:**

1. **It waits for the permission, then for the position (2 s at most for the position)** (chosen). The feed is right from the first frame; the splash already waits for the first page.
2. **It loads at once and reloads when the position arrives.** *Dropped:* a reload under the viewer's thumb, two requests, and no gain once a gate exists.

**Where the gate is:** the whole app, as he asked, and not per tab as the Map tab does.

## Design

### The gate (app)

- **`LaunchLocationGate`** (Presentation, `@MainActor @Observable`, over the `LocationManaging` seam and `LocationManagerDelegateBridge`, in the way `SignInLocationViewModel` is built). States: `checking` (before the first read), `asking` (the system dialog is up), `blocked` (denied or restricted), `ready(position)` where the position is a coarse coordinate or nil.
- **At launch**, once `AppRootView` appears (so after the update screen): `notDetermined` asks `requestWhenInUseAuthorization()`, once for as long as the status stays `notDetermined` (Allow Once can lapse inside a running process, so the status can go back to `notDetermined` while the app runs, and the gate then asks again when the app is next in the foreground); While Using or Always reads one position; `denied` and `restricted` are `blocked`. While Using is enough: finding clips near the viewer needs no Always.
- **Reading the position:** `desiredAccuracy = kCLLocationAccuracyKilometer`, `requestLocation()`, rounded to two decimals. An error, or 2 s without an answer counted from the `requestLocation()` that follows the permission, gives `ready(nil)`: **the gate checks the permission, not the fix.** The system dialog itself has no time limit, and nothing blocks on a missing fix.
- **It reads the status again** when the app comes to the foreground and when the system reports a change, the two triggers the sign-in sheet uses. A viewer who allows it in Settings and comes back passes with no tap; one who turns it off while the app is open meets the block screen when they return.
- **The block screen** (`LocationRequiredView`) follows `UpdateRequiredView`: black, one gold symbol, a title (a header for VoiceOver), one sentence, one gold *Open Settings* button, no dismiss and no "later"; it scrolls so the largest text size stays reachable. It **replaces** the app (not a sheet over it), so no clip plays or is heard behind it, and the splash goes when the gate blocks, without waiting for the feed. While the gate is `checking` or `asking` the splash stays up, on a start with saved clips too: `loadIfNeeded`, the restore of the saved clips included, waits for the gate, so nothing plays or is heard behind the system dialog either.
- **Sign in and the Map tab are left alone.** Sign in still needs Always; its first step is shorter, since While Using is already granted. The Map tab's own gate stays; it can no longer be reached without location, except in UI tests.
- **UI tests:** under `UITEST` the gate passes at once with the Bangkok coordinate the map's tests use (`MapViewModel.uiTestCoordinate`, private today: the gate takes a copy of it, or the constant gets a wider access level). A new launch argument, `UITEST_LAUNCH_LOCATION_DENIED`, shows the block screen. It is a new name because `UITEST_LOCATION_DENIED` already means "denied" on the sign-in sheet and would change those tests.

### The position and the request

- The app rounds to two decimals (about 1 km) and sends `X-Viewer-Position: <lat>,<lng>` on the `/v1/feed` requests that carry a seed. A header, not a query item, because URLs are logged by proxies and analytics and a header is not. Never on the map's request. The app keeps it for the launch and nowhere else, and its log never prints it (the feed's request line prints the URL, which does not carry it).
- **The first feed load is held** (the request, and the restore of the saved clips before it) until the gate has passed and the position is known or given up on. Every request of the launch then carries the same position: the first page, the next pages, `reload()`, `syncHeadWithServer()`, the refresh after a cached start, and the reload after a sign-in or sign-out (the position is not tied to the session). A position that arrives after the 2 s is not used until the next launch.
- **The Worker** (`parseViewerPosition` in `validation.ts`, read in `handleFeed`): absent or empty is no position; two decimal numbers in range are one; anything else on `/v1/feed` is a 400 (`position must be "lat,lng"`). **It rounds again to two decimals**, so nothing finer reaches a statement, and writes it nowhere. A position without a seed is ignored (the statements without a seed stay as they are), and the map path never reads it.

### The order (Worker)

One total order: **the lead list, then everybody else.**

- **The lead list:** up to `FEED_NEAR.leadCount` (5) posts, chosen among the posts the viewer can see (the same country filter and hidden rule as the page), that have coordinates within `FEED_NEAR.radiusKm` (50 km) of the rounded position by great-circle distance, and at least `FEED_NEAR.minLikes` (1) like, counted now (the `like_count` the answer carries, not at the ranking clock). Ordered by likes descending, then newest first, then id descending. A post without coordinates cannot lead.
- **Everybody else:** today's weighted shuffle, unchanged, without the posts on the lead list. With no position (or no seed) the order is exactly ADR-022's.
- **Paging:** the page after a cursor is everything after the cursor post's own place in this order. Its place is read from the cursor post alone, as today, except that whether it is on the lead list is read from the current list; a cursor post that is not on the list (it has been hidden since, or other posts have gained more likes than it) is placed as an ordinary post. With the app's page size of 20 a cursor is on the lead list only if fewer than 20 posts exist, and then there is no next page, so this matters to a page size below 5 (the proof runs 1 to 50) and to nobody else.
- **The numbers are one block,** `FEED_NEAR` in `backend/src/db/feed.ts`, next to `FEED_RANK`. A lead count of 0 switches the list off.

### Strings and docs

`NSLocationWhenInUseUsageDescription` (en, th) says the location is used to show the clips people like most near the viewer, and the map; the Always text is unchanged. The block screen's title, sentence and button are new catalog keys in English and Thai (`LocalizationCatalogTests` pin the keys). New `docs/adr/023-launch-location-gate.md` with its index row, the `/v1/feed` row and the launch flow in `ARCHITECTURE.md`, and the README lines on the feed and on location.

## Calls the builder made

1. **5 posts, 50 km, at least one like, ties newest.** The 5 is in the owner's B. 50 km is the largest "near me" radius the map already has (5, 25, 50) and the catalog is tiny, so a small radius would lead with nothing. A post nobody likes is not popular. Newest first on a tie is the map's own tie-break for the most liked post at one spot.
2. **Likes count now for the lead list, not at the ranking clock.** ADR-022's clock froze the shuffle because a post's age moves every second; nothing moves like that here, and the owner will test this by liking a clip and opening the app again, which an hour's delay would make look broken. The cost: a like made during a launch can move a post onto the list between two pages, and that post may then be left out for the rest of that launch (ADR-022's effect, and rarer). The shuffle part keeps the clock.
3. **While Using passes the gate.** Always for every viewer is a much bigger ask than he made; Always stays at Sign in.
4. **The gate checks the permission, not the fix, and gives up on the fix after 2 s.**
5. **The position is a header, rounded in the app and again in the Worker, sent only on seeded `/v1/feed` requests, and stored nowhere.**
6. **The first page waits (2 s at most)** instead of loading and reloading.
7. **The block screen replaces the app,** copies the update screen's look, and the splash does not wait for the feed when the gate blocks.
8. **The viewer's own posts can lead.** The feed already shows them (decision of 2026-10-27), and a post just uploaded still goes first for its author (ADR-022).
9. **The saved-clips start is kept** (see *Known limits*).
10. **The gate sits inside `AppRootView`,** after the update screen: a build that is too old is told to update before it is asked for anything.
11. **Deploy order:** the Worker first (an installed build sends no header and sees no change), then read-only requests with and without the header that must all answer 200, then the app build.
12. **A new ADR (023),** not a change to 022: the shuffle's numbers and the lead list are tuned apart.

## Left to the builder

The text of the two statements (the shape above is the contract, as a window function in a derived table or as a second small statement whose ids the page statement takes; the moderation helpers decide which fits), the names, how the feed model holds its first request, the layout and copy of the block screen within the update screen's look, which UI tests to run (those that launch the app, the Map tab's location gate and the new block screen, not the whole target unless the owner asks), and the wording of the ADR and docs.

## Known limits

- **A saved-clips start puts last launch's clips first.** The startup cache restores the one or two clips it saved (the posts after the one playing, last launch) before the fresh page, and only for six hours after it was filled (`FeedStartupCache`'s lifetime). They come from the top of last launch's order, so they are usually leads, but they can be out of order, or from the viewer's old city. If the owner wants the leads strictly first, skip the saved list on a launch that has a position, which makes the first frame slower.
- **A lead list can move between two pages** when someone likes or unlikes a post, a post is deleted or hidden, or the hour changes (the shuffle part); the effect is ADR-022's (a post twice, or left out for the rest of that launch). A like leads from the next launch: the app never re-sorts the list it holds.
- **With 5 posts in production** the lead list is most of the feed, and the effect is hard to see until there are more.
- **No position, no leads:** a launch that gave up on the fix has ADR-022's order.
- **A Simulator has no location until one is set** (Features, Location): the gate lets the feed through after 2 s, without leads.
- **App Privacy.** Apple's own definition of collected data leaves out data that is sent off the device and used only while the request is answered, which is how the Worker uses this position. Whether the App Store Connect answers change is the owner's. The app already stores a location in other flows (the Map tab's once-per-session report, location sharing), which the privacy manifest does not list (open since 2026-11-20).

## Verification and the way back

**Tests, red first.** Worker: `parseViewerPosition` (absent, empty, the edges ±90 and ±180, rounding of `13.756331,100.501762` to `13.76,100.5`, garbage, out of range, a third number, too long); both statements (the position, radius, lead count, minimum likes and clock as bound values, the viewer in every hidden-rule group, one `LIMIT`, no `WITH`); no position or no seed leaves ADR-022's statements as they are; the map ignores the header; a bad header is a 400 on the feed and nothing on the map. App: the gate (`notDetermined` asks once and not again until the status has changed and come back, denied and restricted block, While Using and Always pass, the position is rounded, no fix in 2 s passes with none, a change in Settings is read again), the request (the header with a seed and a position, none otherwise, never on the map), the feed model (the first request is held until the gate has decided, the same position on every request, `reload()` and a session change keep it), the root (a blocked gate shows the block screen and no player, a passed one shows the feed), the catalog keys.

**Proof on a real PostgreSQL**, with the harness in `.superpowers/ranked-feed-proof/` (PGlite; its package came from the owner's npm cache without a download last time; if that fails, a download is held for his yes). About 200 posts around several cities, some without coordinates, with likes before and after the ranking clock (the shuffle ignores the later ones, the lead list counts them), blocks and reports. The lead list equals a JavaScript oracle for several positions, including one exactly at the radius, one just inside and one just outside, one near a pole and one across the antimeridian; a blocked author's post never takes a place and the next post does; the leads, then the oracle's shuffle, are the order for 11 seeds; the pages hold every post exactly once for pages of 1, 3, 5, 7, 20 and 50, with the 5 leads cut by a page edge; a cursor on a lead, and on a post that has stopped being one; no position gives ADR-022's order exactly; two nearly antipodal points do not raise; and at least six deliberately broken statements each turn it red.

**Also:** `npm test` in `backend`, the app's unit target on the builder's own simulator (never the owner's Run), `swift-format lint --strict` on the changed Swift files, `Scripts/check-layers.sh --strict`, `git diff --check`, the UI tests named above.

**Not checked:** a real iPhone's dialogs, a TestFlight build, App Review, and how the leads feel on a real catalog. Nothing is committed, pushed or deployed until the owner says so. The way back is `npx wrangler rollback` for the Worker (an app that sends the header to a Worker without this change is ignored) and `git revert` for the code.
