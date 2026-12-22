# A person's sex on the profile, and a sex filter on the Map tab (design)

**Date:** 2026-12-15  
**Size:** a feature of about 30 files, one migration included. It copies the shape of the "ready for sex" switch (migration 027, Worker, profile, tests) with a three-way value in place of a yes/no, and adds a filter to the Map tab.  
**Status:** approved by the owner on 2026-12-15 in the conversation (his "2 โชว์ในโปรไฟล์ด้วย" to the visibility question under *Approaches*). Built and checked on 2026-12-15 (the plan next to it records how); the code is committed as `cb9149d`, merged into `main` as `64b469a` (`--no-ff`) and pushed to origin and deployed on 2026-12-15 (migration 029 applied to production, then the Worker `8e4f042d`, label `64b469a`); no TestFlight build yet.

## Intent

The owner wrote "tab map filter เพศได้ด้วย" ("the Map tab's filter can filter by sex too"; "เพช" in his message is a typo for "เพศ"). The builder found that nobody has a sex on file (only the yes/no status "Ready for sex") and that the Map tab shows no filter today: the country filter hides together with the clip pins. Asked which "เพศ" he meant, he chose **male / female / other** ("ข) ชาย/หญิง/อื่น ๆ"), not the status. Asked who may see a person's sex, he chose **everyone who opens the profile, and the filter too** ("2 โชว์ในโปรไฟล์ด้วย"). The reason, as the builder read it and the owner did not correct: to see on the map only the people who match what he is looking for, not every friend at once.

Success: a signed-in user can pick their sex on their own profile and take it off again. Everyone who opens a profile, guests too, sees it under the country. On the Map tab a viewer can choose All, Male, Female or Other: the pins of the friends who do not match go away and the camera frames the viewer with whoever is left.

## Goals, non-goals, anti-goals

- **Goals:** the field and its three places in the Worker (the user's own profile, the public profile, the friend pins); the profile menu and the public line; the Map filter; tests; docs.
- **Non-goals:** the relationship status of the 2026-12-10 design (it stays removed); a filter by the "Ready for sex" status; a prompt that asks people to set a sex; a filter on the hidden clip pins or a return of the country filter; several choices at once; remembering the filter between launches; an age gate.
- **Anti-goals:** a sex that is shown or sent without its owner having picked it (it stays empty until they do); a value outside the three codes in the database; breaking the owner's Run (no new build setting, key or entitlement); a profile that is rebuilt field by field and silently loses the sex.

## Constraints

- Nobody has a sex today: the column does not exist. The newest migration is 028, so the new one is **029**. Existing accounts stay empty, so the Male / Female / Other filters find only friends who have set one; "All" shows everyone, as the map does now.
- The friend pins come from `GET /v1/users/me/friend-locations`, which sends only handle, avatar, position and time. It must send `sex`. The map's friends are mutual followers who share their location, usually few.
- Every statement that names `sex` answers 500 until migration 029 has run: both profile reads, the profile PATCH and friend-locations. Order: migration, Worker, TestFlight (the deploy script does the first two in that order). An old app on the new Worker is safe (it ignores the key). A new app on the old Worker reads fine (no sex), but its save answers 400 and the alert says so.
- The disclosure is explicit: the line under the menu says everyone who opens the profile can see it. Because the profile is public, the filter shows nobody anything they could not already open.
- Several places rebuild a profile field by field (the profile view model's handle, avatar, follow-count and status changes; the public profile's `apply`; the API client's mapping). Each must carry `sex` over, with a test per place.
- The 2026-12-10 patch (`.superpowers/discarded-edits/2026-12-10-profile-sex-and-relationship-status.patch`) is a template only: it creates a migration 027 (taken) and edits files that the status work changed since.
- About ten new strings, each with a Thai translation for the owner to review. The Thai of the status caption says "สถานะ", so that caption is not reused for the sex.
- Sex is one more item of personal data for the privacy policy and the App Privacy answers. That is the owner's call and not part of this build.

## Approaches

1. **Who sees a sex.** (a) Only through the Map filter: smaller, and shown to fewer people. (b) Also on the public profile, guests included. **Chosen: (b)**, the owner's pick.
2. **Where the filter runs.** (a) **In the app (chosen):** the Worker sends each pin's sex and the app filters at once, with no new request and no clash with the map's 60-second refresh. (b) In the Worker (a query parameter and a WHERE): every change reloads the pins, and it hides nothing, because a filter reveals the sex anyway. Dropped.
3. **Starting point.** (a) Apply the 2026-12-10 patch: not possible as it stands (see *Constraints*). (b) **Sex only, in the shape of the status feature (chosen):** codes `male` / `female` / `other`, a nullable column with a CHECK, `null` clears, a menu with "Prefer not to say", one save at a time.
4. **The Map control.** (a) **One menu, one choice (chosen).** (b) Chips with several choices at once: more to build, and nobody asked.

## Design

**Database and Worker.** Migration `029_app_users_sex.sql`: `sex TEXT`, nullable, `CHECK (sex IS NULL OR sex IN ('male', 'female', 'other'))`, re-runnable (the column `IF NOT EXISTS`, the check dropped and added again). In `validation.ts`: `SEX_VALUES` and `ProfileUpdate.sex?: Sex | null` (a missing key changes nothing, `null` clears, any other value or type is a 400). `PATCH /v1/users/me` takes `sex` with `handle` and `readyForSex` and answers all three; `updateUserProfile` stays one statement. `GET /v1/users/me`, `GET /v1/users/{handle}` (public, guests too) and every item of `friend-locations` carry `sex`, a code or `null`.

**Profile screen (own).** Under the country, a chip: "Add sex" while empty, the choice once set. It opens a menu with Male, Female and Other (a tick on the current one) and, while a value is set, "Prefer not to say", which clears it. A line under the chip says who sees it. The chip is off while a save is out; the screen shows the Worker's answer; a failure puts the old value back and the alert "Couldn't update sex" says why. The log never says which value.

**Public profile.** One line in the secondary colour with the sex, under the country, only when it is set (the gold status line stays below it).

**Map tab.** A round button beside the Share capsule, shown whenever the Share button is. It opens a menu: All, Male, Female, Other; the button looks filled while a sex is chosen, and VoiceOver reads its label and the current choice. The state is `sexFilter` in the map's view model, and it is All at every launch. The pins drawn are the friends who match; a friend with no sex matches only All. When the choice changes, and each time the tab opens, the camera frames the viewer and the friends who are drawn (the viewer alone when there are none). When friends exist and none match, a pill says "No friends match this filter". The clip pins stay hidden.

**Tests, red first.** Worker: the parser (valid codes, `null`, a wrong value or type is a 400), the UPDATE's text and values, the answers of the three routes and the pins, and a proof of 029 and of the changed statements on a real PostgreSQL engine (PGlite, from the offline cache). App: the API client (request body, decode, an unknown code reads as empty), the profile view model (save, a failure restores, one at a time, a session change, every rebuild keeps the sex), the filter as a pure function, the Map's pill and camera, and UI tests for the profile menu, the public line and the Map filter. The Thai is checked through the catalog.

**Docs.** `ARCHITECTURE.md` (route rows, `app_users`, migrations 001–029, the Map section, the test-flag rows) and `README.md` (the Thai rows).

## Left to the builder

The look of the chip and the filter button (inside the app's gold and glass rules; checked at the largest text size and in Thai), whether the two captions on the profile merge if they crowd, the order of the tasks, and the wording of the docs.

## Verification and the way back

Backend `npm test`; the iOS unit target and the new UI tests on the iOS 27.2 simulator (the builder's own simulator); `swift-format lint --strict` on the changed files; `Scripts/check-layers.sh --strict`; the screens looked at (own profile, public profile, Map; English and Thai). **Not checked:** a real iPhone, VoiceOver by hand, a TestFlight build, and Neon itself before the deploy. Nothing is committed, pushed or deployed until the owner says so. The way back is `git revert`; the column is additive (an old Worker ignores it) and the Worker has a rollback version.
