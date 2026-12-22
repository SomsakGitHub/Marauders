# ADR-026: An admin can see every consenting user on the Map

**Status:** Accepted on the owner's word: the design was approved and the plan built on 2026-12-22. **Where it stands (2026-12-23):** built and tested on the branch `worktree-admin-map` (made from `8467f00`), then committed, merged into `main` and pushed. Migration 031 was run and the Worker deployed the same day (version `7a2335a2`, label `a6087f1`; the way back is `d3be084e`, which leaves the migration in place). After the deploy the new route and the friend pins answered 401 without a token; no signed-in request has been seen. There is no TestFlight build.
**Date:** 2026-12-22
**Scope:** migration `backend/sql/031_admin_map.sql`; `GET /v1/admin/user-locations` (`src/routes/adminLocations.ts`); `isAdmin` and `adminConsent` on `GET /v1/users/me/friend-locations` and `adminConsent` on `PUT /v1/users/me/location-sharing` (`src/routes/friendLocations.ts`, `src/index.ts`); in the app the **Everyone** mode of the Map tab, a one-time question for people who already share, and every text that says who sees a location.

## Context

The owner wrote "อยากให้เครื่องที่ต้องการเป็นระดับ admin เห็นผู้ใช้ในระบบได้ทุกคนแบบแผนที่" (chosen devices are admins and see every user in the system on a map). He chose per person rather than counts per area ("เอาแบบรายคน"), the purpose "ดูว่าผู้ใช้อยู่แถวไหน" (which areas users are in, for planning the app and marketing), and one consent for friends and admin ("ผูกรวมกัน"). He was told that a separate friends-only choice would be safer under PDPA and App Review 5.1.1.

What shaped the answer:

- There was no admin role. Moderation is the `reports` script on the owner's Mac.
- `app_users` holds the last location of every signed-in viewer who opened the Map tab, sharing or not, and turning sharing off keeps it. So a query for "everyone with a location" would be wrong.
- The texts promised that only mutual followers see a shared location, and everyone who shared had agreed to that and no more.
- The repository is public and an app can be taken apart, so only the Worker can decide who is an admin.
- Installed builds keep working against the new Worker, and they can turn sharing on without showing the new wording.

Not chosen: a web page behind Cloudflare Access on a Worker of its own; a script on the Mac that draws a local map; counts per area; a friends-only choice beside the consent.

## Decision

1. **Admin is a property of an account:** `app_users.is_admin` (default false). No route writes it. The owner grants it in the Neon SQL editor and takes it back the same way; it applies from the next request.

   ```sql
   UPDATE app_users SET is_admin = true WHERE handle = '@...';   -- false takes it back
   ```

   A dev-login account (`apple_sub` starting `dev:`) is never an admin, even with the flag, so the dev-login secret cannot open the list. An admin account covers "chosen devices": the phone signed in with it is an admin phone. Binding to one physical phone (App Attest) is not built.
2. **The yes is stored apart from the switch:** `app_users.admin_consent_at`. `PUT /v1/users/me/location-sharing` takes an optional boolean `adminConsent` (anything else is 400): sharing on with `true` records the time (an earlier one is kept); sharing off, or on without it (an installed build), clears it.
3. **The new app sends the yes every time it turns sharing on.** So every place that turns it on shows the admin wording first: the alerts of the Map capsule and of the Settings switch, and the question of point 5.
4. **A later change of purpose is a new consent:** clear `admin_consent_at` and send a new field, so a yes to the old words does not count.
5. **People who already share are asked**, once per session, when the friend pins say `sharing: true, adminConsent: false`: **Allow** (the app first asks the Worker that sharing is still on, then records it, so sharing switched off meanwhile, on this phone or another, stays off) or **Stop sharing location**. Until they answer, friends see them and the admin does not. An answer that fails changes nothing and is asked again at the next launch.
6. **On the list:** `shares_location`, `admin_consent_at`, a latitude and longitude, and no block with the admin in either direction; never the admin. Newest report first, at most 500 (`truncated` says there were more), coordinates to 3 decimals (about 100 m), no age limit.
7. **The route:** `GET /v1/admin/user-locations`, Bearer, 30 requests per 60 s; 401 `account not found`, 403 `admin only`. Every list first writes a row in `admin_location_views` (admin, time, number of people); without that row the answer is 500 and carries no list. No handle or coordinate is logged.
8. **The app:** an admin gets an **Everyone** button on the Map tab, off at every launch. On, the pins are the friends plus the list, one per handle, and the sex filter applies; the list is asked again every 60 s while the map is on screen and lives in memory only. A 403 switches it off. A list that cannot be refreshed is kept for 5 minutes, then dropped, and the pill says it could not load. A block takes the pin off at once.

## Known limits

- One consent for both: someone who does not want the admin to see them has to stop sharing with friends too.
- Turning sharing off and on again with an installed build takes the yes back until the new app asks again.
- No age limit: an old position stays on the admin map until sharing is turned off, also for someone who deleted the app or whose session ran out (as for friends, see `ARCHITECTURE.md`, *Location sharing*, *Known limits*).
- The admin screen ships in every build, so App Review has to be told about it (guideline 2.3.1).
- At most 500 people, to about 100 m. About 1 km would answer "which area" and show less.

## Not in this build (the owner's)

The App Store Connect privacy answers and `PrivacyInfo.xcprivacy` (precise location, linked to the person, for analytics and possibly marketing; the manifest lists no collected data today), a privacy policy that names the admin's access, App Review notes that describe the admin view, and a review of the new Thai texts.

## Rollout (each step on the owner's word)

Migration 031, then the Worker (`npm run deploy:production` runs the migrations before the deploy; a Worker deployed without 031 answers 500 to the friend pins and to the sharing switch), then the grant for the owner's account, then an app build, then people update and answer. **The admin map stays empty until people answer on the new build.** An installed app on the new Worker is safe; a new app on an old Worker shows no button and asks nothing.

## Testing

Worker: `backend/test/adminLocations.test.ts`, `backend/test/friendLocations.test.ts` (both in `npm run test:follows`) and `backend/test/scripts/adminMapMigration.test.mjs`. The list, the consent and the log were also run on a real PostgreSQL engine (PGlite 0.6.3) through the Worker's own router, 18 of 18 checks, and each of five broken variants of the SQL made checks fail (a throwaway harness that is not kept in the repo). App: unit tests of the API client and the view model, and UI tests of Everyone, of a viewer who is not an admin and of both answers of the question.
