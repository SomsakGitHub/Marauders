# A sex and country filter on the Feed tab (design)

**Date:** 2026-12-15  
**Size:** a small feature of about 25 files and no migration: one optional request header and one more predicate in the six feed statements on the Worker, one more parameter down the app's feed path, a filter state in the feed's view model, and two buttons on the Feed screen. It copies the Map tab's sex filter and reuses the Map's country list.  
**Status:** drafted on 2026-12-15 from the owner's request and his answer "เอาประเทศด้วย" ("country too"). Calls marked *(my call)* are mine and wait for his reading. Built the same day on the branch `feed-filter`, committed there as 6aa15bd, merged into main as 36d4156, pushed, and the Worker is deployed (a01852c3); no TestFlight build yet.

## Intent

The owner wrote "อยากให้ tab feed filter ได้เหมือน tab map" ("I want the Feed tab to be filterable like the Map tab"). The only filter the Map tab shows today is the one by sex (its country filter belongs to the clip pins, which are hidden). Asked which filter he meant, he answered "เอาประเทศด้วย", so the Feed gets both: the sex of a post's author and the country of a post's author.

Success: a viewer, guest or signed in, can choose All, Male, Female or Other and, separately, All countries or one country. The feed then holds only the posts whose author matches both, in the order the ordinary feed would give them (the weighted shuffle, the clips people near the viewer like first), page after page until the matching posts run out. Choosing All on both brings the ordinary feed back.

## Goals, non-goals, anti-goals

- **Goals:** the filter on the Worker; the two buttons and the empty answer on the Feed screen; tests; docs.
- **Non-goals:** remembering a filter after the app closes (the Map does not either); several countries or sexes at once; any other filter (age, distance, status); a filter on profile grids; the Map's clip pins or its country button (hidden, and they stay hidden); a change to how the Map tab behaves (its sex menu moves into a view both tabs use, and looks and acts as before).
- **Anti-goals:** a post that does not match the filter on screen, even for a moment (the viewer's own new upload included); a page that comes back short or empty while matching posts remain; an older Worker that ignores the filter under a button that says it is on (see Constraints); a log line that says which sex; breaking the owner's Run (no new build setting, key, entitlement or dependency).

## Constraints

- The feed is cut into pages of 20 by a cursor and ordered by the Worker, so a filter in the app would give short or empty pages. It has to run in the Worker, before the page is cut. The Map can filter in the app only because it holds a handful of friends.
- Both columns exist: `app_users.sex` (migration 029, nullable) and `app_users.country` (007, nullable, indexed by 008). **No migration.** An author with no sex, or no country, is on the feed only while that filter is All. As far as I know only the test account `dev:simulator` has a sex today (not checkable from here), so the sex filter will look nearly empty until people set one.
- All six statements of `listFeedVideos` (three modes, each with and without a cursor) already filter by `country`, at `backend/src/db/feed.ts` lines 163, 201 (nearest first), 232, 262 (ranked) and 282, 300 (newest first). Sex goes in the same place of each. Where the filter sits decides what "filtered" means, and the rule is: **a filtered feed is the ordinary feed computed over the matching posts alone.** So in the nearest-first statements it sits in the innermost WHERE with the hidden rule and the country filter, and a post that is filtered out takes no lead slot.
- Deploy order: the Worker, then the TestFlight build. A Worker that predates this one ignores the new header without an error, so a new app on it would show the ordinary feed under a button that says Female. An old app on the new Worker is not affected: no header, no change.
- Responses already carry `Cache-Control: private, max-age=0, no-store`, so a new input needs no cache work. The map route (`/v1/map/clips`) runs the same handler and does not read the new header, as it does not read the seed or the position.
- The feed's startup cache keeps unfiltered clips for the next cold start. It is neither read for, nor filled from, a filtered feed.
- The sex is already public on every profile and the country is already in every feed item, so the filter shows nobody anything they could not already open.
- Three new strings, each with a Thai text for the owner to review: "Filter by country" (กรองตามประเทศ), "No posts match this filter" (ไม่มีโพสต์ที่ตรงกับตัวกรองนี้) and "Show all" (แสดงทั้งหมด). The rest exist already ("Filter by sex", "All", "Male", "Female", "Other", "All countries", "Show posts from", "Search country", "Cancel").
- Not decided here (his call, as for the sex field): the privacy policy and the App Privacy answers, and whether App Review reads browsing strangers' posts by sex as a risk.

## Approaches

1. **Where the filter runs.** (a) In the app over the pages it holds: pages come back short, and the cursor cannot skip what the app hides. (b) **In the Worker, before the page is cut (chosen).**
2. **How the sex travels.** (a) A query parameter like `country`: the app prints every feed URL to its own log, and the rule since the sex field is that no log line says which sex. (b) **A request header, `X-Feed-Author-Sex`, the way the viewer's position travels (chosen, my call).** The country stays a query parameter, as it has always been.
3. **The control.** (a) One button with a sheet holding both choices: two taps for each change, and not what the Map looks like. (b) A row of chips: it covers the clip. (c) **Two round buttons at the top right, the Map's pair (chosen):** the sex menu (All, Male, Female, Other, a tick on the current one) and the country button (a flag, or a globe for All countries, opening the Map's searchable country list).
4. **When the filter changes.** (a) Keep the old list until the new first page arrives: for that moment the screen shows posts that do not match. (b) **Clear it at once, show the spinner, then the first page (chosen, my call).**

## Design

**Worker.** `GET /v1/feed` also reads the header `X-Feed-Author-Sex`: `male`, `female` or `other`, exactly, or absent for no filter. `parseFeedAuthorSex(raw)` in `validation.ts` answers `null` for an absent or empty header and a 400 `author sex must be male, female or other` for anything else (the message never repeats the value). `listFeedVideos` takes the value as a new last parameter, `null` by default, and each of the six statements gets `AND (${sex}::text IS NULL OR u.sex = ${sex})` where it already has the country predicate (the two ranked statements filter a derived table, which then also selects `u.sex`). Both filters together are an AND. No new log line, and none names a sex or a country.

**App, data path.** `FeedRepository` gets one more overload, `fetchFeed(limit:cursor:country:sex:seed:position:)`, whose default forwards to the one without the sex, as every earlier parameter did. `FetchFeedUseCase.execute` and `FeedAPIClient.fetchFeed` take `sex: ProfileSex? = nil`. The client sends the header on the feed only, never on the map, and `APIConfiguration.feedRequestURL` does not change. `UITestFeedRepository` answers the filters from its fixture: the one clip is by `@traveler` from TH and is treated as female; any other choice answers an empty page.

**App, the feed's state.** `VideoFeedViewModel` holds `sexFilter` and `countryFilter` (nil is All), `isFiltering`, and `setSexFilter(_:)`, `setCountryFilter(_:)` and `clearFilters()` (all async). A call that changes a value empties `videos` and then calls `reload()`, which bumps the generation, so a page of the old filter that is still on its way is dropped. Every feed request of the view model (the reload, the next page, the head sync, the cache refresh) goes through one `fetchPage(cursor:)` that adds the seed, the position and both filters, so a later call site cannot forget them. The seed and the position of the launch stay, so the order is the ordinary one. The filters are cleared when the viewer signs in or out *(my call)*. `prepareStartupCache` does nothing while a filter is on. An upload that finishes, and a clip opened in the feed from elsewhere, clear the filters first *(my call)*, so the clip the viewer asked for is shown.

**App, the screen.**

```
┌──────────────────────────┐
│                 (≡) (🌐) │  ← new: sex menu, country button
│                          │
│       clip / photos      │
│                       ♡  │
│ @author               💬 │
└──────────────────────────┘
```

Both buttons float at the top right, below the safe area, in the dark glass the feed's other buttons use (`Glass.overVideo`, ADR-018) with the Map's gold edge, thicker while the filter is on, and the filled glyph for the sex. They sit outside the empty and error states, so a filter that finds nothing can still be changed: they show once the first page has loaded, and whenever a filter is on. The choices of the sex menu (All, each sex, a tick on the current one, the identifiers) move out of the Map into one shared view, `SexFilterItems`, whose identifier prefix the caller gives (`feed.sexFilter…`, `map.sexFilter…` as before); each tab draws its own button around them (the Map's plain glass, the Feed's dark glass). The country button opens the Map's `MapCountryFilterSheet`, renamed `CountryFilterSheet` and given an identifier prefix (`feed.country…`). While the sheet is open the clip is held, as for the comments sheet, and plays again when it closes. When a filter leaves no post, the screen says "No posts match this filter" with a "Show all" button that clears both; the ordinary "No clips to show yet" stays for an unfiltered empty feed. VoiceOver reads each button's label and its current choice.

**Tests, red first.** Worker: `parseFeedAuthorSex` (absent, empty, the three codes; a wrong value, a wrong case, a list: all a 400 that never repeats the value); the six statements carry the predicate and bind the value (fake driver; with a sex, with a country, with both, with neither; with and without a cursor); the route reads the header on `/v1/feed` and not on the map, answers 400 before any query, and passes the value on. A proof on a real PostgreSQL engine (PGlite, from the nearest-first feed's harness): for the newest-first, the ranked and the nearest-first statements, every filter combination walked to the end with several page sizes and seeds equals the ordinary feed over the matching posts, with full pages, no repeat and no miss; mutations that drop the predicate from one statement, or move it below the lead slots, must fail. App: the client (header sent only on the feed and only when set; the country query unchanged), the use case, the view model (a change clears and reloads with the same seed and position; the next page and the head sync carry the filters; a stale page of the old filter is dropped; two filters together; the same value twice does nothing; sign-in resets; no write to the startup cache while a filter is on; an upload clears the filters; no log line carries a value), and UI tests in English and in Thai (choose a sex and a country, see the clip stay or go, the empty answer, Show all; the Map's sex-filter tests stay green).

**Docs.** `ARCHITECTURE.md` (the feed rows, the header, the Feed section) and `README.md` (the Thai feed rows). No ADR: the rule "a filtered feed is the ordinary feed over the matching posts" goes in the feed's own comment in `feed.ts`.

## Left to the builder

How each statement spells the predicate; the order of the tasks; the exact size and spacing of the buttons (checked at the largest text size, in Thai, on a small phone, clear of the right-hand rail); the VoiceOver wording of the values; the names of private helpers.

## Verification and the way back

Backend `npm test`; the PGlite proof; the iOS unit target and the new UI tests on the builder's own iOS 27.2 simulator; `swift-format lint --strict`; `Scripts/check-layers.sh --strict`; the screens looked at (the empty answer, both buttons, the sheet; in Thai; at the largest text size). Nothing is committed, pushed or deployed without the owner's words. Deploy: the Worker (the version live today is `8e4f042d`, deployed 2026-12-15, and is the way back), then a TestFlight build, which is the owner's Build Now. There is no migration to undo, and an app build without the buttons never sends the header.
