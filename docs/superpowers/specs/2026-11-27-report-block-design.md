# Report and block: design

Date: 2026-11-27. Status: **written after the owner chose "ซ่อนให้คนที่ report" (a report hides the item for the reporter at once and keeps the row for the owner to decide) and "ชุด A สคริปต์" (the owner acts through scripts, not Worker admin routes), then confirmed the report half ("ถูกต้อง ไปต่อที่ block") and the block, ban and rollout half ("ถูกต้อง เขียน design doc") in the conversation. Read by the builder check on 2026-11-27: its three questions (the full-screen player, a failed report request, the "Also block" switch) are settled below as calls of mine, My calls 16 to 18, and call 3 changed with them. Approved by the owner on 2026-11-28 ("อนุมัติ"). Built and merged into main as 1a7621a; ADR-013 (`docs/adr/013-report-and-block.md`) is the record of what was built.**

Size: a project (one migration with three tables, two new Worker route files and about nine changed queries and routes, an operator script, a new flow in the app from four entry points down to Settings, new strings in two languages, tests in all three halves, docs and one ADR; no new Worker secret, no new Worker dependency).

## Intent and why

Marauders shows clips, comments and profiles that other people made, and gives a viewer no way to report any of them or to stop seeing a person. App Review Guideline 1.2 (user-generated content) asks apps like this for four things: a way to filter objectionable material before it is posted, a way to report offensive content with timely responses, the ability to block abusive users, and published contact information; the developer must remove content that breaks the rules. A read-only audit on 2026-11-20 listed this as App Store gap 2 of 3 (gap 1, account deletion, is built; gap 3 is the Privacy and Terms links). It is also the base of any chat: a conversation with strangers needs report and block before it exists, which is why the owner, after asking about WebSockets and chat on 2026-11-27, chose to design this first (the order recommended then was report/block, then push notifications, then a first chat).

What this design covers of Guideline 1.2: **the report mechanism, the block, and the owner's means to remove content and eject an account.** It does not cover filtering before posting or the contact information (see Non-goals), so Guideline 1.2 is not fully met by this change alone.

Decisions the owner has made (quoted so they are not re-opened):

- **A report hides the item for the reporter at once and keeps the row for the owner to decide** ("ซ่อนให้คนที่ report"). Not "store only", not "hide for everyone at N reporters".
- **Package A: the owner acts through scripts** ("ชุด A สคริปต์"), in the style of `db:purge`. No admin routes, no `ADMIN_TOKEN`, no suspension flag. Ejecting an account = a deny list of Apple IDs plus deleting the account.
- **The filtering happens on the server**, in the SQL of each read (the only way that stops the Worker from sending a blocker's location to the person they blocked).
- **The behaviour of report** (entry points, reasons, the "Also block" switch, what the owner's script does) was played back and confirmed ("ถูกต้อง ไปต่อที่ block"), and so was **the behaviour of block, the ban and the rollout** ("ถูกต้อง เขียน design doc"). Where this document says more than those playbacks, the extra is listed under "My calls"; calls 16 and 18 widen what was confirmed (a fourth entry point, the switch on all three sheets), so they are the ones to read first.

## What exists today

Facts from the code, read on 2026-11-27.

- **The only report is "Report this audio"** (`dubbed_audio_reports`, migration 016; `routes/dubbedAudio.ts`; a confirmation dialog in `FeedClipActionRail.swift` and the flow in `ClipPlayerView.swift`; `DubbedAudioReportMemory` on the device). Two different reporters remove the shared machine-made dub. That rule is right for a shared machine translation and wrong for clips and people (a few accounts could remove anyone's clip): it must not be copied.
- **The feed and the map are one query, the same for every viewer, on purpose.** `/v1/feed` and `/v1/map/clips` both run `handleFeed` ([backend/src/index.ts:113](../../../backend/src/index.ts)), which calls `listFeedVideos(databaseUrl, limit, cursor, country)` ([backend/src/db/feed.ts:44](../../../backend/src/db/feed.ts)): two SQL variants, no viewer parameter, and a comment that says "Everyone sees the same clips, the viewer's own included" (`index.ts:135`, `:143`). The viewer's own facts (liked, posted, follows the author) come from two further queries. Block and report make the feed differ by viewer for the first time. Worker answers are `private, max-age=0, no-store` (`jsonResponse`, `index.ts:57`), so no shared cache holds a viewer's feed.
- **The other reads that show people or their content:** a profile's clips (`listUserFeedVideos`, `feed.ts:80`) and account (`getPublicAccountByHandle`, `db/users.ts:198`, called from `routes/publicProfile.ts`), the comments of a clip (`routes/comments.ts:80`), the two follow lists (`routes/followLists.ts`, `readPage` and `handleFollowList`), and the friend pins (`routes/friendLocations.ts:37`, a mutual-follow self-join on `user_follows`, lines 50 to 59).
- **The writes that touch another person or their clip:** follow and unfollow (`routes/follows.ts:24`), like and unlike (`routes/likes.ts:23`), post a comment (`routes/comments.ts:158`).
- **No account status, no deny list.** `app_users` has no status column. A session token is verified without a database lookup (`auth/authenticateRequest.ts`), so it outlives its account until it expires (1 day on a current build, 30 days on an older one: `auth/session.ts`, `auth/accessToken.ts`); every write needs the user row, so a token without a row can write nothing (ADR-011, limit 5). Sign-in reaches the account through `upsertUserByAppleSub` (`routes/authApple.ts:46`), so deleting an offender ejects nobody: the same Apple ID makes a new account. The refresh tokens of an account go with it (`ON DELETE CASCADE`, migration 022).
- **Deleting an account** is already one SQL statement (`deleteUserAndClips`, `db/accountDeletion.ts:42`); every table that points at a person or a clip cascades except `feed_videos.owner_user_id`, which the statement handles. The R2 side is `deleteClipObjects` and `deleteAvatarObject` in the Worker (Worker-side listing by prefix), and, for the scripts, `keysToDeleteForRow` and `deleteR2Object` in `scripts/lib/r2.mjs` (one `wrangler r2 object delete … --remote` per key; there is no prefix listing from the command line).
- **The operator-script pattern** to copy is `scripts/purge-videos.mjs` with `scripts/lib/purge.mjs`: `parseCli` (`--env` required), the database URL from `backend/.dev.vars.<env>` and nowhere else, a banner naming the target, a typed phrase before any write (`confirm`, phrases kept in `backend/environments.json`: `purge production`), the logic in a lib file that takes `sql`, `confirm`, `deleteObject` and `log` as arguments so a test can run it with fakes, and the order objects first, rows last, rows kept when any object delete fails.
- **The app.** The clip rail has Like, Comments, Choose audio (with its "Report this audio" dialog) and the author's avatar with the follow "+" (`Presentation/Feed/FeedClipActionRail.swift`), which has one user (`VideoFeedView.swift:299`). Clips also play full-screen in `Presentation/Common/ClipPlayerView.swift`: from the map's pins (`MapView.swift:131`), from another person's profile grid (`PublicProfileScreen.swift:41`, which passes only `onClose`), from the own-profile grid (`ProfileView.swift:95`, with Delete) and as the feed's audio cover (`VideoFeedView.swift:129`). Its top bar has the author's handle, Delete for own clips and Close; its bottom bar has Choose audio (with its own "Report this audio" dialog), the caption, the distance, Open in Google Maps and, from the map, Play in Feed. It has no way to report the clip. Comment rows are in `Presentation/Comments/CommentsView.swift` and `CommentRow.swift`; the viewer's own comments have a swipe Delete (the Worker's `canDelete` is true for the author **and** the clip's owner, so it does not say who wrote a comment). Another person's profile (`Presentation/Profile/PublicProfileScreen.swift`) has a Follow button and no toolbar. Settings has an Account section, for a signed-in viewer only, with Delete Account (`Presentation/Settings/SettingsView.swift`). The tab bar already holds five tabs.
- **The saved startup copy of the feed** (`Data/Services/FeedStartupCache.swift`): at most 2 clips with their video files, kept up to 6 hours, one folder per account on this iPhone, replaced by `store(_:)` three seconds after playback starts. At a cold start `VideoFeedViewModel.refreshAfterCachedStart` (line 110) shows the saved clips first and **keeps them even when the fresh page omits them** (`cached.map { fresh[$0.id] ?? $0 } + new items`), so a clip the server now hides would still be the first thing a viewer sees. Per-clip removal already exists: `removeClip(id:)` (line 135) takes a clip out of `videos`, `mapFilteredClips` and, through `FeedMediaCaching.invalidate(_:)` (keyed by stream URL), out of the saved copy.
- **Footprint to expect on the app side:** the Follow feature touched 35 app files (Domain, Data with `UITest*` stubs, Presentation, the container). This one has four entry points, a sheet, a settings screen and effects on five existing view models, so about that many or more.

## Goals

1. A signed-in viewer can report a clip, a comment or another person from where they see it, with a reason and an optional note, and the reported item disappears for them at once.
2. A signed-in viewer can block another account. Afterwards neither sees the other's clips, comments, profile or place in follow lists, the blocked person cannot reach the blocker's location, and any follow between them ends.
3. The owner can list reports, remove a reported clip or comment, dismiss a report and eject an account from a terminal, with no new public endpoint and no new Worker secret.
4. An ejected person cannot make a new account with the same Apple ID.
5. A guest's feed, and everyone else's feed, stay as they are: the same clips, except what one signed-in viewer has themself blocked or reported (and what blocks them).
6. Every changed path is tested: Worker tests with fakes, the SQL on a real Postgres engine, script tests with fakes, app unit, UI and accessibility tests; and each production step (migration, Worker, app build) waits for the owner's yes, in that order.
7. The decision and the how-to are written down (ADR-013, ARCHITECTURE.md, README, the Thai deployment guide).

## Non-goals (each stays a separate decision)

- **Filtering objectionable material before it is posted** and **the published contact information** (the other two Guideline 1.2 requirements), plus the Privacy and Terms links. Each is its own piece of work; this one must not be mistaken for full 1.2 compliance.
- **Telling the owner a report arrived** (email, push, webhook). The owner runs the script. A webhook can come later.
- **An admin page or Worker admin routes** (package B of the conversation).
- **Auto-hiding for everyone after N reports** (option c): a few accounts could remove anyone's clip.
- **Undo for a report, and a list of what one reported.** Decided: no undo.
- **Appeals, and telling a reported or blocked person anything.**
- **Chat**, and anything push-based.
- **Blocking the owner-less legacy clips' author** (a clip with no owner account has nobody to block; it can still be reported and the owner can remove it).
- **Filtering likes, comment counts and follower counts** for what a viewer cannot see (see Known limits 1).
- **The App Privacy answers and the privacy manifest** (the manifest's collected-data list is empty today; reports and blocks are more user content to declare, as part of that existing open item).

## Anti-goals (a failure even if it works)

- **A report that takes content away from anyone but the reporter.** Only the owner's `remove` does.
- **A block that tells the other person.** Every refusal between a blocked pair is the same plain "not found" an absent account or clip would give, and nothing is sent to them.
- **A block that still leaks a location.** The blocked person must never receive the blocker's pin, even from a follow row that survived a race. The read filter is the guarantee, the follow removal is cleanup.
- **A new privileged public surface or secret.**
- **A second reason for the feed to be slow or to cost more Worker calls.** On Workers Free each Neon query is a subrequest against a limit of 50 (ADR-011); every filter goes into the SQL that already runs, so no read path gains a query.
- **An ejection that one tap on "Sign in with Apple" undoes.**

## Constraints

- **Apple.** Guideline 1.2 and 1.5 as summarised under "Intent". The text read on 2026-11-27 gives no number of hours for "timely" and does not say users must accept terms (sections after 4.8 were not read). Source link under "Sources".
- **Cloudflare Workers Free** (the owner's plan): 50 subrequests per invocation (each Neon query counts), 10 ms CPU. The scripts run on the owner's computer and have neither limit, which is also why a ban (many R2 deletes) is a script and not a route.
- **Stateless access tokens**: sign-in is the one choke point for a deny list; a token issued before a ban lives until it expires.
- **Migrate before the Worker.** The feed query will reference the new tables, so a Worker deployed before migration 024 answers 500 on every feed request (the same rule as migrations 017 to 019).
- **The app's layers** (`Scripts/check-layers.sh`): Domain protocols, Data clients and repositories with a `UITest*` stub each, Presentation view models, wiring in `AppDependencyContainer`; Presentation never imports Data.
- **Localization**: every new string goes into `Localizable.xcstrings` in English and Thai; the owner reviews the Thai before a build, as with account deletion.
- **Backend scripts** follow `scripts/lib/targets.mjs`: `--env`, the vars file, banner, typed phrase; tests use fakes and a `noHardcodedTargets` test guards names.

## Approaches

**Where the hiding happens.**
1. **On the server, in the SQL of each read (chosen).** A block must stop the Worker sending the blocker's location, the follow lists live in the database, and a device-side hide does not follow a reinstall or a second iPhone. Filtering inside the query also keeps pages full and adds no subrequest.
2. On the device only (the app keeps blocked handles and filters what arrives). Cannot stop the location, leaves short pages and gaps in paging, does not survive a reinstall. Rejected.
3. On the server as a second query after the page (the way `likedVideoIDs` works). One more subrequest on every read, short pages when rows are dropped afterwards. Rejected.

**How the owner acts.**
1. **Scripts (package A, chosen).** In the style of `db:purge`; ejecting = a deny list of Apple IDs plus deleting the account. No new secret and no new public surface; the cost is that the owner needs the computer and that R2 cleanup is the script's one-key-at-a-time (a clip's machine-made dubbed audio under `translations/<id>/` cannot be listed from the command line and stays; see Known limits 5).
2. Worker admin routes behind a new `ADMIN_TOKEN` secret, reusing `deleteClipObjects` and the deletion SQL, ejecting by a `suspended` flag checked at sign-in and refresh. Complete R2 cleanup, but a privileged public endpoint, a secret and more tests. Not chosen by the owner.

**What a report does at once.** (a) store only; **(b) hide for the reporter, row kept for the owner (chosen)**; (c) hide for everyone at N reporters (brigading). 

**How a ban ejects.** **A deny list of Apple IDs checked at sign-in, plus deleting the account (chosen).** Alternatives: a `suspended` flag (needs a status column and a check at sign-in and refresh, and a token issued before it still works until it expires, so it ejects no faster) and deleting only (the same Apple ID signs up again).

**The shape of the report data.** **One `reports` table with three nullable targets and one-row-per-reporter-and-target unique indexes (chosen)**: one list for the owner, cascades remove a report when its clip, comment or person goes. Alternatives: three tables (three lists and three scripts for one job) and extending `dubbed_audio_reports` (different meaning, different primary key). Rejected.

## The design

### 1. Reporting

- **Who.** Signed-in viewers. A guest who taps More or "…" is sent to sign in, as with like and follow.
- **What.** A clip, a comment, or a person. Never one's own: the buttons are not shown on the viewer's own clip or comment or on their own profile, and the Worker answers 422 anyway.
- **Entry points** (each menu offers Report and Block):
  - **Clip rail:** a new "More" button (ellipsis) between "Choose audio" and the author's avatar, hidden when `postedByViewer == true`. Menu: "Report this clip" and, when the clip has an owner account (`authorFollowedByViewer != nil`), "Block @handle". "Report this audio" stays where it is and means something else (the machine dub).
  - **Comment rows:** a "…" button at the trailing end of every row that is not the viewer's own (the viewer's own keep the swipe Delete). Menu: "Report this comment", "Block @handle". The Worker adds `postedByViewer` to each comment (an additive field; the app reads a missing field as false) because `canDelete` cannot tell the viewer's comment from a comment on the viewer's clip.
  - **Another person's public profile:** a "…" menu in the profile's toolbar (it has none today). Menu: "Report @handle", "Block @handle".
  - **The full-screen clip player** (`ClipPlayerView`), where the map's pins and another person's profile grid play clips: a "…" button in its top bar beside Close, shown only for another person's clip, with the same menu as the rail ("Report this clip", and "Block @handle" when the clip has an owner account). The own-profile player (it has Delete instead) and the feed's audio cover (the rail is right behind it) do not get it. Without this, a clip seen from a pin or a profile grid could only be answered by reporting the person, and the owner can act on a person report only by banning the account.
- **The reason sheet.** Seven reasons, one optional note of at most 300 characters. English labels and codes: Spam `spam`; Harassment or bullying `harassment`; Nudity or sexual content `sexual`; Violence or dangerous acts `violence`; Hate `hate`; Shares private information `private_info`; Something else `other`. A switch "Also block @handle" on **all three** sheets whenever the target has an owner account: **on by default for a person report** (as confirmed), **off by default for a clip or a comment** (My calls 18: reporting one clip should not silently block its author, and a viewer who wants both turns the switch on).
- **After "Report" succeeds** (the request answered 2xx; nothing is hidden before that). The sheet closes and the item is gone at once: a clip from the feed, the map pins, the player and the profile grid it was seen in, and the saved copy; a comment from the list. A banner says "Thanks. We hid this for you and will review it." (for a person with the switch off: "Thanks. We'll review it."); when the person was blocked too, the same banner says so.
- **If the request fails** (offline, a timeout, 429, 5xx) the sheet stays open with an error and a button to try again, and nothing is hidden. There is no queue on the device (My calls 17). A 404 (the clip or comment is already gone, or a block hides it) is not an error for the person: the item is dropped from the screen and the banner says "That's no longer available."
- **What a report hides, exactly.** A clip report hides that clip for the reporter; a comment report hides that comment for the reporter; **a person report hides nothing by itself** (the hide for a person is the block the switch adds; see My calls 2). The hide holds for as long as the row exists, whatever the row's status: queries look at the reporter and the target, never at `dismissed_at`.
- **Idempotent, no undo.** One row per (reporter, target); reporting again changes nothing and answers the same. There is no way to take a report back and none to list one's reports.
- **One request, report and block together.** `POST /v1/reports` takes `alsoBlock`; when it is true and the target has an owner account other than the reporter, the same database round trip also writes the block and removes the follows between the two (the block's statement lives in one place that this route and `PUT …/block` both use). The answer says whether a block exists as a result (`blocked`). It is all or nothing: a failed request leaves no report and no block, so the app has one failure path and no state in which a person is reported but not blocked. Reporting and blocking in one request is also the only order that can do both: a block makes its target unreportable (a target hidden by a block answers 404), and a report removes the item and its menu from the screen. The menu's plain "Block @handle" still calls `PUT …/block` alone and tells the owner nothing (Known limits 16).

### 2. Blocking

- **Entry points:** the Block item of the four menus above (a confirmation alert first), the report sheet's "Also block" switch (no alert: the sheet is the confirmation), and Settings › Account › "Blocked accounts" to unblock.
- **The alert:** title "Block @handle?", message "They won't see your clips, comments or location, and you won't see theirs. They won't be told.", buttons Block (destructive) and Cancel. A short banner after: "Blocked @handle. You can undo this in Settings."
- **What a block does, on the server, both ways and at once:**
  - hides each person's clips from the other everywhere clips are listed (feed, map, profile);
  - hides each person's comments from the other on every clip;
  - hides each from the other in follow lists, and a follow list of either answers 404 to the other;
  - answers the other's public profile 404, like an account that does not exist;
  - **removes the follows between them in both directions.** The friend pins are a mutual-follow join, so removing the follows ends location sharing between the two, and the friend-locations query also excludes a blocked pair itself, so a follow row that survives a race still reveals nothing;
  - refuses follow, unfollow, like and comment between them with the same plain 404 an absent account or clip gives (`profile not found` / `video not found`), never a 403 or any word about blocking.
- **Unblock** removes only the block. It does not restore follows, and the other person is told nothing. Item-level report hides stay.
- **Blocking yourself** answers 422. **An unknown handle** answers 404.
- **In the app, a block removes the person from what is already on screen:** their clips from `videos`, `mapFilteredClips` and **the saved startup copy** (including a saved clip that is no longer in `videos`: the copy keeps its clips even when the fresh page omits them, so the first clip of the next cold start would otherwise be the blocked person's), their comments from an open comments list, their rows from loaded follow lists, their pin from the map, a full-screen player showing their clip closes, and the profile screen the viewer was on closes. A clip report does the same for that one clip: through `removeClip(id:)` for the feed, the map pins and the saved copy, by closing the player it was opened from, and by dropping it from another person's profile grid (whose view model holds its clips read-only today, so it needs a way to drop one).
- **Settings › Account › Blocked accounts** (signed-in only, above Delete Account): a list of avatar, handle and an Unblock button, newest block first, an empty state "You haven't blocked anyone.", and the footer "People you block can't see your clips, comments or location, and you can't see theirs. They aren't told."

### 3. Ejecting an account (ban)

- A table `banned_apple_subs` holds the Apple user ids that may not sign in. `POST /v1/auth/apple` checks it after the identity token is verified and **before** `upsertUserByAppleSub`, and answers **403** `{ "error": "account not allowed" }` for a denied id. The sign-in screen shows its own message for it (a new string, "This Apple ID can't be used with Marauders."), not the generic failure. A database error in that check is a 500, never the 401 "invalid apple identity token" that `authApple.ts` gives any error inside its `try` today (the check and its error mapping need care there).
- `/v1/auth/dev` (the debug sign-in, `dev:` ids) and `/v1/auth/refresh` do not check it: a debug id is not an Apple id, and the refresh tokens of a banned account are gone with the account.
- The script's `ban` writes the row, removes the person's files, then deletes the account (section 4). A token issued before the ban still reads until it expires but writes nothing.

### 4. The owner's side: `npm run reports -- --env production <command>`

New files `backend/scripts/reports.mjs` and `backend/scripts/lib/reports.mjs` (the logic takes `sql`, `confirm`, `deleteObject`, `log`, like `purge.mjs`), `test/scripts/reports.test.mjs`, new phrases in `environments.json`. Same rules as `db:purge`: `--env` required, the database URL only from `backend/.dev.vars.<env>`, the banner names the target, nothing printed that is a secret.

| Command | What it does | Confirmation |
|---|---|---|
| `list` | Open reports grouped by target, the oldest waiting first: id (the oldest open report's), kind, reasons with counts, notes, what the target is (a clip: its handle, caption and id; a comment: its text and author; a person: handle, clip and comment counts), and the reporters' handles. `--all` includes dismissed ones. | none (read only) |
| `remove <n>` | Removes the clip or comment report `<n>` points at. A clip: its R2 objects (`keysToDeleteForRow`, one key at a time), then the row; a comment: the row. The reports on it go with it (cascade). A person report is refused ("use ban"). | typed phrase `remove <env>` |
| `dismiss <n>` | Closes every open report on the same target (the decision is about the target): sets `dismissed_at`. Reporters' hides stay. | none |
| `ban @handle` | Shows the account (handle, clips, comments, reports against it), then: writes the `banned_apple_subs` row first (so a half-finished run already blocks sign-in), deletes the person's R2 objects (every clip's and the avatar's), then deletes the account and clips with the same single statement as `deleteUserAndClips`. Safe to re-run: it picks up an account that is still there. | typed phrase `ban <env>` |
| `bans` / `unban @handle` | Lists denied Apple ids by the handle stored at ban time; removes one row. | none |

If any object delete fails during `remove` or `ban`, the rows stay and the run says so (the `purge` rule: the rows are the only list of what to delete, so they go last).

### 5. Data (migration `backend/sql/024_reports_blocks_bans.sql`)

Idempotent like the others (`IF NOT EXISTS`; `db:migrate` is run twice and the second pass must change nothing). Proposed; names may change, the constraints and indexes are the point.

```sql
CREATE TABLE IF NOT EXISTS user_blocks (
    blocker_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    blocked_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (blocker_user_id, blocked_user_id),
    CONSTRAINT user_blocks_not_self CHECK (blocker_user_id <> blocked_user_id)
);
-- "who has blocked this account": the second direction of every check
CREATE INDEX IF NOT EXISTS user_blocks_blocked_idx ON user_blocks (blocked_user_id, blocker_user_id);

CREATE TABLE IF NOT EXISTS reports (
    id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,      -- the number `reports remove 12` takes
    reporter_user_id UUID NOT NULL REFERENCES app_users (id) ON DELETE CASCADE,
    target_video_id UUID REFERENCES feed_videos (id) ON DELETE CASCADE,
    target_comment_id UUID REFERENCES comments (id) ON DELETE CASCADE,
    target_user_id UUID REFERENCES app_users (id) ON DELETE CASCADE,
    reason TEXT NOT NULL,
    note TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    dismissed_at TIMESTAMPTZ,
    CONSTRAINT reports_one_target CHECK (num_nonnulls(target_video_id, target_comment_id, target_user_id) = 1),
    CONSTRAINT reports_reason CHECK (reason IN ('spam','harassment','sexual','violence','hate','private_info','other')),
    CONSTRAINT reports_note_length CHECK (note IS NULL OR char_length(note) <= 300)
);
CREATE UNIQUE INDEX IF NOT EXISTS reports_once_per_clip    ON reports (reporter_user_id, target_video_id)   WHERE target_video_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS reports_once_per_comment ON reports (reporter_user_id, target_comment_id) WHERE target_comment_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS reports_once_per_user    ON reports (reporter_user_id, target_user_id)    WHERE target_user_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS reports_open_idx ON reports (created_at) WHERE dismissed_at IS NULL;

CREATE TABLE IF NOT EXISTS banned_apple_subs (
    apple_sub TEXT PRIMARY KEY,
    handle TEXT NOT NULL,                                    -- at ban time, for the owner's reading
    banned_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
```

Notes: a report cascades away with its reporter, its target clip or comment, or its target person (Known limits 4); the unique indexes are partial because NULLs are distinct in a plain unique index; the `reason` CHECK repeats the Worker's list, so adding a reason later needs a migration (the builder may leave the CHECK out and rely on the Worker). A note is counted in Unicode characters like comments are, trimmed, and an empty note is stored as NULL.

### 6. Worker API

All answers are `no-store` JSON like the neighbouring routes. All routes need a session (401 without one) and use `enforceDatabaseRateLimit` with their own scope.

| Route | Body → answer | Errors |
|---|---|---|
| `POST /v1/reports` | `{ kind: "clip" \| "comment" \| "user", target: "<clip id> \| <comment id> \| <@handle>", reason, note?, alsoBlock? }` → 201 `{ "reported": true, "blocked": <bool> }`; **200 with the same body** when this reporter had already reported this target (`alsoBlock` is applied again, so a block can be repeated). `blocked` is true when `alsoBlock` was set and the target has an owner account other than the reporter, whose block now exists; otherwise false | 400 bad JSON, unknown kind or reason, `alsoBlock` not a boolean, malformed id or handle; 404 target missing **or hidden from the reporter by a block**; 413 body too large; 422 note over 300 characters, or the target is the reporter's own; 429; 503 |
| `PUT /v1/users/{handle}/block` | → `{ "blocked": true }`; idempotent; also removes the follows between the two, in one statement | 404 unknown handle; 422 yourself; 429 |
| `DELETE /v1/users/{handle}/block` | → `{ "blocked": false }`; idempotent | 404 unknown handle; 429 |
| `GET /v1/users/me/blocks` | → `{ items: [{ handle, avatarURL }] }`, newest block first, at most 200, no cursor | 401 |
| `POST /v1/auth/apple` (changed) | unchanged | **403** `{ "error": "account not allowed" }` for a denied Apple id |

Rate limits proposed: `report` 30 an hour per user, `block` 30 a minute per user (the follow limit). `POST /v1/reports` makes one rate-limit query and one database round trip, whether or not it blocks. `GET /v1/users/me/blocks` must be matched before the catch-all `GET /v1/users/` handler of `index.ts` (as `/v1/users/me/friend-locations` is). The body reader that `comments.ts` keeps private (`readBoundedText`) is wanted by the report route too and moves to a shared place.

### 7. Every read and write that changes

"Viewer" is the signed-in viewer, or none for a guest. A clip is **hidden for a viewer** when its owner and the viewer have a block in either direction, or the viewer reported the clip. A comment is hidden when its author and the viewer have a block either way, or the viewer reported the comment. For a guest nothing is hidden: the same SQL with a null viewer finds no rows (a `NOT EXISTS` over `blocker_user_id = NULL` is true), so there is no second query variant.

| Where | Change |
|---|---|
| `db/feed.ts` `listFeedVideos` (both variants) | new last parameter `viewerId: string \| null = null`; `NOT EXISTS` for blocks (both directions against `v.owner_user_id`) and for the viewer's report on `v.id`. `handleFeed` passes `auth?.userId ?? null`, and its comments ("no longer depends on who asks", "everyone sees the same clips") are rewritten. Also serves `/v1/map/clips`. |
| `db/feed.ts` `listUserFeedVideos` | the viewer's report on each clip (a profile of a blocked person is a 404 before this runs) |
| `db/users.ts` `getPublicAccountByHandle` | no row when a block exists between the viewer and the account → the profile answers 404 `profile not found` |
| `routes/followLists.ts` | the owner lookup returns nothing for a blocked pair (404); rows exclude accounts that have a block with the viewer in either direction, in the WHERE before `LIMIT`, so pages stay full |
| `routes/friendLocations.ts` | `NOT EXISTS` block between the viewer and each pin, beside the mutual-follow join |
| `routes/comments.ts` list | the existence check for the clip uses the hidden-clip rule (404); rows exclude hidden comments; each row carries `postedByViewer` |
| `routes/comments.ts` create | the `INSERT … SELECT … FROM feed_videos v WHERE v.id = …` adds the hidden-clip rule for the author, so a refused comment finds no clip and takes the existing 404 path |
| `routes/likes.ts` | the `v` CTE (`SELECT id FROM feed_videos WHERE id = …`) adds the hidden-clip rule, so `video_exists` is 0 and the existing 404 follows |
| `routes/follows.ts` | the `target` CTE (`SELECT id FROM app_users WHERE handle = …`) excludes a blocked pair, so both PUT and DELETE take the existing 404 `profile not found` path |
| `routes/authApple.ts` | the deny-list check of section 3 |
| new `routes/reports.ts`, `routes/blocks.ts`, `db/…` | section 6; the block statement (insert the block, delete the follows between the two) lives in one place and serves both `PUT …/block` and `POST /v1/reports` with `alsoBlock`, which runs the report and the block in one statement or one transaction |
| `index.ts` | the three new route matches with auth and rate limits |

`handleCommentDelete` is unchanged (the author or the clip's owner may delete). Counts (likes, comments, followers, following, a profile's clip count) are not filtered.

### 8. The app

Domain, Data, Presentation, as for Follow. The shape to expect, with the exact names left to the builder:

- **Domain:** entities for a report (kind, reason, note) and a blocked account; protocols `ReportRepository` and `UserBlockRepository`; use cases to report, to block, to unblock and to load the blocked accounts.
- **Data:** API clients for `POST /v1/reports` and the three block routes, repositories, and a `UITest*` stub for each (the UI tests drive the flows without a backend); the container wires them.
- **Presentation:** a report sheet (reasons, note, the "Also block" switch) and its view model; the Blocked accounts screen; the More button, the comment "…", the profile "…" and the player's "…" menus (the player takes closures from its presenters, as it does for `onOpenAuthor` and `onDelete`); the sheet's states (sending, failed with a retry); the block alert and the banners; the sign-in screen's message for the 403.
- **Effects on existing view models** (the removal in section 2): `VideoFeedViewModel` (clips, map clips, the saved copy: `removeClip(id:)` for one clip, and for a person the same for every clip of that author including saved ones; the map's pins for the person), `CommentsViewModel`, `FollowListViewModel`, `FriendLocationsViewModel`, `PublicProfileViewModel` (a way to drop one clip from its grid), the map's presenter, and the profile that closes. How a profile-screen action reaches the feed's view model should follow what deleting one's own clip from Profile does today.
- **Strings:** all new ones in the catalog with Thai; the owner reviews the Thai. Accessibility: identifiers and labels on the new buttons and rows, the reason list usable with VoiceOver, banners announced, the large-content-viewer pattern the rail already uses.

## Rollout

Each step needs the owner's own yes, in this order (the deployment guide `deployment/README.md` is in Thai, so its new section is too):

1. **Migration 024** on production: `npm run db:migrate -- --env production --dry-run`, then without `--dry-run` (the typed `production`). Additive; the running Worker ignores the new tables.
2. **The Worker**: `npm run deploy:production -- --confirm production`. Rollback is `wrangler rollback`; the new routes then answer as unknown routes and the app shows its failure messages. Migration before Worker, always.
3. **The app**: a TestFlight build that the owner starts (nothing builds on a push). An app newer than the Worker gets a 405 from the report and block writes (the old router answers 405 to any non-GET request it has no route for) and a 400 from the blocks list (it reads `me/blocks` as a handle); the app has no case for either, so it shows its generic failure messages and drops nothing from the screen (only a 404 does that). The Worker goes first all the same. The owner writes App Review notes saying where Report and Block are.
4. From then on the owner runs `npm run reports -- --env production list` as often as they want to answer "timely".

## Verification

- **Worker:** a new suite `npm run test:moderation` (`scripts/test-moderation.mjs`, added to `npm test`, built like `test:follows`: esbuild bundle with the fake Neon): every changed statement carries the viewer id and the block and report clauses and a null viewer changes nothing for a guest; the report route (every status, idempotency, own target 422 storing nothing, a target hidden by a block 404, `alsoBlock` all or nothing, no block when the target has no owner account, the rate-limit scope); the block routes (idempotent, self 422, unknown 404, the list); the sign-in check (403 for a denied id, a database error is 500 and not 401, `/v1/auth/dev` untouched). The existing feed, follow, comment and like suites stay green with the new parameter.
- **Scripts:** `test/scripts/reports.test.mjs` with fakes: nothing written before the typed phrase, the order (deny row, objects, rows), a failed object delete keeps the rows, `remove` refuses a person report, `dismiss` closes every report on the target, re-running `ban` finishes an account that is still there; `targets`, `noHardcodedTargets` and `parity` tests stay green.
- **Real Postgres, once** (as ADR-011's evidence): a throwaway PGlite run, outside the repo, needs the owner's yes to install it into a scratch folder. It applies all 24 files in order and 024 twice, then runs the real statements: filters both ways and for guests, the block statement removes follows both ways and the friend join returns nothing, a report hides only for its reporter and survives `dismissed_at`, a report with `alsoBlock` is all or nothing, uniqueness per reporter and target, the cascades (a deleted clip, comment or account takes its reports), the ban statement.
- **The app, on the iOS 27.2 simulator** (the owner's standing order): unit tests for the clients, use cases, view models (removal from `videos`, `mapFilteredClips`, comments, follow lists, pins and the saved copy) and the container wiring; UI tests for reporting a clip (from the rail and from the full-screen player of the map and of a profile grid), a comment and a person, a request that fails and keeps the sheet open, blocking from each entry point, unblocking from Settings, and a guest sent to sign in; the accessibility audit of the new sheet and screen; the localization catalog tests; the layer checker.
- **A real run after deploy, on the owner's yes:** check A on the Simulator with two `dev:` test users against the deployed Worker (report, block, the feed, profile, follow lists and pins from both sides), then the owner runs `reports list`, `dismiss`, `remove` and `ban` on those test users and deletes them (Claude does not delete production data). No real Apple ID check of the 403 is planned (the Worker test uses a fake identity token); the owner can ask for one.

## Known limits

1. **Counts include what a viewer cannot see:** a clip's like and comment counts, a profile's follower, following and clip counts. A comments list can show fewer rows than the rail's number.
2. **R2 files are public by URL.** A block hides links, not bytes; someone who kept a URL can still fetch the file.
3. **A second iPhone's saved copy** (at most 2 clips, at most 6 hours old) can show a clip hidden on the first iPhone once, at the next cold start, until it saves again about 3 seconds into playback. A later fix is to ask for the blocked list at launch and drop saved clips of those authors.
4. **Reports go with their reporter, their target or the target's account.** A person who deletes their own account after being reported escapes `ban` (nothing is left to read their Apple id from), and the evidence of a report on a removed clip is gone. A snapshot table is the way out if it ever matters.
5. **Dubbed audio of a removed clip stays in R2** (`translations/<clip id>/…`, which the command line cannot list); nothing in the app points at it. Removing an HLS clip costs up to 201 deletes, one process each, as `db:purge` does.
6. **A banned person's access token still reads** until it expires (1 day on a current build, 30 on an older one); every write needs the user row, so it posts nothing.
7. **The deny list keeps one Apple user id per banned person after their account is gone.** This is a deliberate exception to ADR-011's "nothing that identifies them stays"; the Privacy Policy (a separate piece) has to say it.
8. **The owner is the only moderator and is not notified.** "Timely" is the owner's habit until a webhook exists.
9. **A race between a follow in flight and a block** can leave a follow row; the read filters make it harmless and a later block repeats the cleanup.
10. **Comments a blocked person wrote on the blocker's clips before the block** stay visible to other viewers, and the blocker cannot see them to delete them (delete them first, or report them). A later option is for the block alert to offer deleting them.
11. **"They aren't told" is not "they can't tell":** a follow that vanished from their list, a profile that answers like a deleted account.
12. **Blocking is by account.** A blocked or banned person with a new Apple ID is a new account.
13. **The list of blocked accounts holds the newest 200** and has no cursor.
14. **A handle that changed** between the list and an action gives a 404; refreshing the list fixes it.
15. **Guideline 1.2 is not fully met** (filter before posting, contact information) until those two pieces exist.
16. **A plain block tells the owner nothing.** "Block @handle" in a menu blocks for the viewer only; the offending clip or comment stays live for everyone until someone reports it. The report sheet's "Also block" switch does both.

## Found while reviewing

- The startup cache already has per-clip removal (`FeedMediaCaching.invalidate`), which `removeClip(id:)` uses, so the "new per-clip remove API" said in conversation is smaller than that: the new part is removing every saved clip of one author, including one that is no longer in `videos`.
- `ARCHITECTURE.md` line 42 (the `/v1/feed` row: "Everyone sees the same clips…", "the list query itself is still the same for every viewer") and the comments at `index.ts:135` and `:143` become false and are rewritten as part of this change. The same text sits in other worktrees under `.claude/worktrees/`; those are not touched.
- `NSPrivacyCollectedDataTypes` in `PrivacyInfo.xcprivacy` is an empty array today; the notes of reports and the blocks are more data to declare, which belongs to the existing App Privacy item.
- The builder check found that clips seen from the map's pins and from another person's profile grid play in `ClipPlayerView`, which had no way to report the clip, and that a failed report request and the "Also block" switch on clip and comment reports were not settled. They are settled in sections 1 and 6 and in My calls 3 and 16 to 18.

## My calls

(Everything here is mine, with the reason; the owner may correct any of it.)

1. **One `reports` table, three nullable targets, `dismissed_at` instead of a status column.** One list for the owner; two states are enough (`remove` deletes the row, `dismiss` sets the time).
2. **A person report hides nothing by itself; the hide for a person is the block that "Also block" adds (on by default for a person report).** A report has no undo and a block has Unblock: if a person report also hid the person, Unblock would not bring them back.
3. **One request, `POST /v1/reports` with `alsoBlock`,** and not report then block as two requests: all or nothing, one failure path, and the only order that works (a block makes its target unreportable). The block's statement is shared with `PUT …/block`. (My first draft had two requests; the builder check's questions 2 and 3 changed it.)
4. **Reasons and their codes**, the 300-character note, the rate limits (30 reports an hour, 30 block changes a minute), 413 for a large body, 201 then 200 on a repeat.
5. **A plain 404 for every refusal between a blocked pair**, and 404 (not 403) for a clip or person hidden from the viewer, so nothing says "blocked".
6. **The hidden-clip rule is also applied to the comments list, comment create and like**, so a clip a viewer cannot see cannot be reached through its id.
7. **Counts are not filtered** (Known limits 1): they stay cheap and the same for everyone.
8. **The blocked list is capped at 200 with no cursor.**
9. **`postedByViewer` on each comment**, an additive field, to hide "…" on the viewer's own comments.
10. **The block alert and Settings footer wording** as the owner confirmed it; the short banner after a block ("Blocked @handle. You can undo this in Settings.") is mine; so is "This Apple ID can't be used with Marauders." and the user-report banner without block.
11. **Script details:** `list` grouped by target and oldest first, `dismiss` closes all reports on the target, `bans` and `unban` exist, phrases only for `remove` and `ban`, the deny row is written first in `ban`, and the script's own copy of the account-deletion statement.
12. **The deny check is at Apple sign-in only** (not `/v1/auth/dev`, not refresh).
13. **No real Apple ID check of the 403**; a fake-token test and the PGlite run instead.
14. **Guideline 1.2's other two requirements stay separate** (and the doc says plainly that this change alone does not meet 1.2).
15. **ADR-013** is the record (ADR-012 is force update); migration number 024; the new suite is `test:moderation`.
16. **The full-screen clip player is a fourth entry point** (a "…" beside Close, for another person's clip, on the map and on a profile grid). That is where those clips are shown, and without it a clip seen there could only be answered by reporting the person, which the owner can only act on by banning. This goes beyond the three entry points you confirmed.
17. **A failed report request hides nothing:** the sheet stays open with an error and a retry. No queue on the device (that would need on-device persistence like the upload store, for a rare case); a 404 drops the item without an error.
18. **"Also block @handle" on all three sheets,** on for a person (as confirmed) and off for a clip or comment, shown only when the target has an owner account. Reporting one clip should not silently block its author, and reporting and blocking together is the only way to do both, because a report removes the item and its menu and a block makes the item unreportable.

## Left to the builder

The exact SQL shape (CTEs or separate statements) as long as each read path gets no extra query and each write is one database round trip (one statement, or one transaction for the report with `alsoBlock`); column and file names beyond the constraints above; the error strings; the layout, icons and haptics of the sheet, the menus and the Blocked accounts screen; how the removal and the player's closures reach each existing view model and presenter, and how a guest who taps the player's "…" is sent to sign in (a sheet cannot be shown under the full-screen cover; the map already waits for the cover's dismissal before it opens a profile); whether the `reason` CHECK stays; the Thai wording (the owner reviews it); the script's output format; the breakdown of the tests; the text of ADR-013 and the doc updates (ARCHITECTURE.md rows and a "Report and block" section, README's scripts tree, the Thai deployment guide's section for `reports` and the rollout order, the ADR index).

## Sources

- App Store Review Guidelines, 1.2 (User-Generated Content), 1.2.1, 1.5 (read on 2026-11-27): https://developer.apple.com/app-store/review/guidelines/
- Cloudflare Workers limits (50 subrequests on Free) as measured in [ADR-011](../../adr/011-account-deletion.md).
- Code read on 2026-11-27: `backend/src/index.ts`, `db/feed.ts`, `db/users.ts`, `db/accountDeletion.ts`, `routes/{authApple,comments,followLists,follows,friendLocations,likes,publicProfile,dubbedAudio}.ts`, `auth/{session,accessToken,authenticateRequest}.ts`, `scripts/purge-videos.mjs`, `scripts/lib/{purge,r2,targets}.mjs`, `environments.json`, `sql/016`, `019`, `022`; the app's `FeedClipActionRail`, `CommentsView`, `CommentRow`, `PublicProfileScreen`, `SettingsView`, `VideoFeedViewModel`, `FeedStartupCache`.
- The 2026-11-20 App Store readiness audit (gap 2 of 3) and the account-deletion design, [2026-11-20-account-deletion-design.md](2026-11-20-account-deletion-design.md), whose format and verification this follows.
