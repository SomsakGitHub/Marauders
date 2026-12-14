# Photo posts: several photos in one post (design)

**Date:** 2026-12-10  
**Size:** a project: a Worker route and a migration, the upload pipeline and screen, the feed's pager, thumbnails, a full-screen viewer, tests and docs. Built in three rounds (*Rounds*).  
**Status:** approved by the owner on 2026-12-10 ("อนุมัติ เขียน plan"). He chose the approaches on 2026-12-10 ("ตามนี้เลย" to the three picks in *Approaches*). A reviewer who had not seen the conversation read this document the same day and asked three questions: the builder settled two (*Calls the builder made*) and the owner answered the third (*Rollout*). One detail of an approach changed because of them: photos are removed by the keys their row lists, not as a folder. When it was approved nothing was built, committed, pushed or deployed. Shipped since, in the three rounds of *Rounds*: the plans are `docs/superpowers/plans/2026-12-10-photo-posts-round1-worker.md`, `docs/superpowers/plans/2026-12-10-photo-posts-round2-app-shows.md` and `docs/superpowers/plans/2026-12-10-photo-posts-round3-app-uploads.md`; all three were merged into `main` on 2026-12-11 (round 1 `03aba05`, round 2 `179bdf8`, round 3 `60e4a1d`) and pushed, and migration 028 and the Worker that takes photos (version `76174056`) have been on production since 2026-12-11. The record, with what was checked and what was not, is `docs/adr/020-photo-posts.md`.

## Intent

The owner asked "upload รูปได้ด้วย" (let photos be uploaded too). Asked whether a post holds one photo or several, he answered "หลายรูปสไลด์": several photos in one post, swiped through as a slideshow. He has not said why. The builder's reading, which is not his word: the app shares moments tied to a place, and a photo is the lighter second kind of post beside a clip.

Success: a signed-in viewer picks up to 10 photos in the Upload tab, sets the location as for a clip and taps Upload to Feed. The post shows in the feed (the uploader lands on it, as with a clip), on the map and on their profile. Anyone can swipe sideways through its photos; like, comment, report, block, follow and delete work as for a clip. A clip uploads, shows and plays exactly as it does now.

## What the viewer sees

The builder's picks, shown to the owner on 2026-12-10 and not objected to:

```text
Upload:  [Choose Video] [Choose Photos]     one kind per post, no mixing
         [▣][▣][▣][▣]   thumbnails in picked order, ✕ removes one
         Clip location as today (filled from a photo's GPS when it has one)

Feed:    photo full screen, fit on black, nothing cropped
         swipe ←→ next photo in the post          ● ○ ○ ○
         swipe ↑↓ next post                       like / comments / report as today, no audio
```

## Goals, non-goals, anti-goals

**Goals**
- The Upload tab takes 1 to 10 photos from the library, prepares them on the phone and sends them as one post through the background uploader that clips use ([ADR-008](../../adr/008-background-upload.md)).
- A post is one row of `feed_videos`. Likes, comments, reports, blocks, follows, delete and account deletion work on it as on a clip, and every path that removes a post (the delete route, account deletion, the operator scripts) removes all of its photos.
- The feed, the map's pins, the profile grids (own and public) and the full-screen viewer show it.

**Non-goals**
- A post that mixes photos and a video; sound of any kind (no AI audio, no dubbing); captions (hidden today, and stay hidden); editing a post after upload; drag to reorder (the order is the order of picking); pinch zoom; the camera (the library only, as for video); filters and crops; a badge on grid cells; per-photo descriptions.
- Image work in the Worker (resizing, thumbnails, checks beyond "this is a JPEG") and automated moderation: the report and block paths are the clip's.
- Renaming what says "video" (`feed_videos`, `FeedVideo`, `POST /v1/videos`, `VideoUploadForm`, `UploadVideoView`).
- Hiding photo posts from builds that cannot show them.

**Anti-goals**
- Any change that makes the video path riskier. A clip must upload, show and play as it does now, and the owner's Run must not break.
- A photo's hidden location leaving the phone. What is uploaded carries none of the original's metadata (EXIF, GPS included); the phone reads the GPS only to suggest the clip's location.
- A half-stored post: files in the bucket that no row lists, or a row whose files are missing. The video route's rule holds for several files: a file no row points to is invisible, a row whose file is gone is a broken post in everyone's feed, so when nobody can tell whether the row committed, the files stay.
- A feed that decodes every photo of every neighbouring page at full size. Memory stays bounded.

## Constraints

**Worker and data**
- Neon through the serverless driver, every statement written out in full (no fragments), so each statement that selects feed columns gets the new column by hand. One R2 bucket (`VIDEOS`), which also holds avatars, dubbed audio and chat voice.
- `request.formData()` holds the whole body in memory (128 MB for the Worker). Hence at most 10 photos, 8 MB each, 40 MB a post.
- The migration runs before the Worker is deployed: every feed statement will name `photo_urls`, and until the column exists the feed answers 500 (as with migration 018). `backend/test/scripts/migrations.test.mjs` pins the list of real migrations and their statement counts, so it takes 028.
- The upload rate limit (10 a minute for an account) counts a post once. The idempotency key, its replay and the keyed insert stay as they are.
- Account deletion runs inside Workers Free's 50 subrequests ([ADR-011](../../adr/011-account-deletion.md)): 11 fixed calls and 2 for each clip, which is why a person may have 17 clips at most (`MAX_CLIPS_PER_DELETION`). A folder listing and delete would be 2 calls more for each photo post (17 posts, 3 of them photo posts, would cost 51). A photo post must cost no more than a plain clip, so its photos are removed as exact keys read from its row, in the one batched delete.
- Three operator scripts work out a post's bucket keys from `stream_url` alone: `npm run reports -- remove` and `reports ban` (`scripts/lib/reports.mjs`) and `db:purge` (`scripts/lib/purge.mjs`), through `keysToDeleteForRow` in `scripts/lib/r2.mjs`. For a photo post that is photo 01 only, and `/v1/media/` goes on serving the rest, because it checks a key's shape and never a row. Removing a reported post must take all of its photos.
- `/v1/media/` serves only keys that match a pattern (`assertMediaObjectKey`); the new key shape needs its own.
- A build that knows no photos reads a photo post's `streamURL` (its first photo) as a video and shows "Play Again" on that page.

**App**
- iOS 27.0, Swift 6, default MainActor isolation. `Scripts/check-layers.sh --strict` and `swift-format lint --strict` stay clean: Domain imports Foundation only, Data imports no SwiftUI, Presentation names no Data type, a `*View.swift` names no use case or repository, and the exception list only shrinks.
- The feed is [ADR-001](../../adr/001-feed-playback-dual-player.md)'s: a UIKit paging scroll view in which the clip moves one to one with the finger, two player slots, playback only after a page settles. Pages are keyed by `streamURL`, which stays unique per post (the first photo's key holds the folder's own UUID). `FeedPlayerEngine`, `FeedStartupCache` and the pager assume every page is a video URL.
- The uploader takes one staged multipart body per upload, so a post is one body.
- `FeedVideo` is rebuilt field by field in `VideoFeedViewModel.renamed` and `.withAvatar` (and in the two UI-test repositories). Each must carry the new field, or a handle or avatar change turns a photo post into a broken clip.
- Every text a viewer reads is localizable and has its Thai, or `LocalizationCatalogTests` is red. The library permission text lives twice (the build setting and `InfoPlist.xcstrings`, which must stay equal) and says "video" now. The accessibility pass's rules hold (ARCHITECTURE.md, *Accessibility*): names, roles and hit areas (the audit runs on the feed and Upload screens), announced results, nothing cut off at the largest text size.
- Tests run on the iOS 27.2 simulator, never on the phone unless the owner asks. The backend's `npm test` stays green.

## Approaches

The owner chose the first option of each on 2026-12-10.

1. **How a post is stored and sent**
   - **A. One row, a list of photo URLs, one request (chosen).** A post is one `feed_videos` row with a new column `photo_urls` (null for a clip) and `stream_url` = the first photo, so the NOT NULL and https checks hold and an installed build finds a URL there. All photos go in one `POST /v1/videos`, so the background uploader's record, retry, replay and progress work unchanged. Photos live under `photos/<folder uuid>/01.jpg…`, and every path that removes a post deletes its photos by the keys the row lists. Trade-off: a failure part-way sends the whole set again (after resizing, about 10 to 20 MB, acceptable), and every statement that selects feed columns changes.
   - **B. One row per photo, grouped.** Dropped: likes and comments would be per photo and the feed would show several posts.
   - **C. A separate table, endpoints and list for photo posts.** Dropped: likes, comments, reports, blocks, follows, delete and account deletion would all be written twice, and the feed would merge two lists.
2. **How the feed shows it**
   - **A. A photo page inside the existing UIKit pager (chosen).** The photo moves with the finger like a clip (ADR-001). Cost: the pager and the engine learn that a page is not a video, in the most delicate code of the app.
   - **B. A SwiftUI carousel laid over the pager once a page settles.** Dropped: the photo would not follow the finger, which ADR-001 exists to prevent.
   - **C. Rewrite the feed on a `UICollectionView`.** Dropped: ADR-001 deferred it as too big, and it still is.
   - Map pins and profile grids draw the first photo, reduced. The full-screen viewer is its own view for photos, not the clip player: that one is about 600 lines tied to AI dubbing, and a photo needs none of it. The video path is not touched.
3. **Where the photos are prepared.** On the phone: each photo is reduced to at most 2048 px on its long side and written as a JPEG (a HEIC becomes a JPEG; the orientation is applied; no metadata is written). The Worker accepts JPEG only.

## Design

### Contract

- **Request.** `POST /v1/videos`, multipart, as today: `latitude` and `longitude` required, `caption` optional, `Idempotency-Key` optional, and **either** `file` (one video, as today) **or** `photo` once to ten times (JPEG, in display order). Both together answer 400; neither answers 400 with today's text, "file is required". `audioAssessment` is ignored for photos.
- **Limits.** 10 photos; 8 MB a photo; 40 MB a post; each file must begin with the JPEG bytes `FF D8 FF` (the declared type is not trusted). One bad photo refuses the whole post, and nothing is stored.
- **Answer.** `{ item }` as today, with `item.photoURLs`: the `https` URLs in order for a photo post (`streamURL` equals the first), `null` for a clip. The feed, the map's list, a profile's clips and the replay of a keyed upload all carry it.
- **Storage.** `photos/<folder uuid>/01.jpg` to `10.jpg`, `content-type: image/jpeg`, the video's cache headers. The folder uuid is fresh and lowercase; it is not the row's id, as a video's key is not.
- **Database.** Migration 028: `photo_urls JSONB` on `feed_videos`, null for a clip, otherwise an array of 1 to 10 strings (a check says so; the migration adds the column `IF NOT EXISTS` and drops and adds the check again, the way migrations 005, 007, 009, 011, 014 and 026 do, so it can be run again).

### Worker

- `parsePhotoFiles` in `validation.ts` (the limits above, the JPEG bytes), and a photo branch of `handleVideoUpload` beside the video branch, whose code is not changed. The photo branch writes the photos, then calls `insertFeedVideo` with `photoUrls`. If a write fails, the ones already written are deleted and the answer is 500. If the insert fails, the video branch's decision tree applies as it is (a replay that won answers 200 with its post; when the lookup itself fails the files stay), except that cleanup deletes all of the post's photos, whose keys it knows because it just wrote them.
- `listFeedVideos` (with and without a cursor), `listUserFeedVideos`, `findFeedVideoByUploadKey` and both `insertFeedVideo` statements select or return `photo_urls`; `FeedRow`, `FeedItemJson`, `mapFeedRows` and `mapUploadedRow` carry `photoURLs`.
- `assertMediaObjectKey` takes `photos/<uuid>/<01 to 10>.jpg`. `contentTypeForMediaKey` already answers `image/jpeg` for `.jpg`.
- **Removing a post removes every photo, by the keys its row lists.** `deleteFeedVideo` returns the row's `photo_urls` with its `stream_url`, and `handleVideoDelete` deletes the clip's key and each photo's key (at most ten, all exact, read with `objectKeyFromStreamUrl`) in one bucket call; a clip is still one key. `listClipsForDeletion` selects `photo_urls` too (`ClipForDeletion` gains `photoUrls`), and `runDeletion` hands the photo URLs, with the stream URLs, to the same batched delete of exact keys (up to 1,000 a call: 17 posts of 10 photos are 170 keys, one call; the first photo is both `stream_url` and `photo_urls[0]`, so the key list is made without duplicates). The dubbed-audio cleanup still runs for every post. So a photo post costs a deletion what a plain clip costs, and the cap of 17 and its arithmetic in ADR-011 stand. `planClipObjects` gets no folder rule: a prefix is a listing and a delete, 2 calls a post.
- **The operator scripts.** `lib/purge.mjs`, and the two statements of `lib/reports.mjs` that feed `keysToDeleteForRow` (the reported post's, and the banned account's posts), select `photo_urls`; `keysToDeleteForRow` takes it and returns every photo key as well (an HLS clip's expansion stays as it is). Their pinned tests (`test/scripts/r2.test.mjs`, `purge.test.mjs`, `reports.test.mjs`) change with them. The scripts need migration 028 to have run, as the Worker does.
- Not changed: the dubbed-audio routes (the app never calls them for a photo post), likes, comments, reports, blocks, follows, the rate limits.

### Uploading from the app

- **Domain.** `ClipUploadRequest` carries media as a clip (one file and its type) or as photos (an ordered list of JPEG files), and `FeedVideo` gains `photoURLs: [URL]?` (optional, so a cache or a record written before it still decodes) with `isPhotoPost`; `allowsAIAudio` is false for a photo post. A use case prepares photos beside `PrepareVideoForUploadUseCase`, behind a protocol in Domain with the ImageIO implementation in Data (as `VideoExporting` and `DefaultVideoExporter`).
- **Form and uploader.** `VideoUploadForm` checks and writes photos: `photo` parts in order, each `.fileAt`, no `audioAssessment`; the size check is 1 to 10 JPEGs, 8 MB each, 40 MB in all. `BackgroundClipUploader.start` takes the media from the request; staging, the record, the idempotency key, progress, retry and replay are unchanged (the record keeps no media type, and the free-space check takes the total).
- **Preparation.** Each picked item is copied to a temporary file (as `PickedVideoFile` does) and read with ImageIO as a reduced image, never decoded at full size; the output is a JPEG (quality about 0.85, a builder's pick) without metadata. The location suggestion is read from the original's GPS, from the first photo that has one, and only fills the clip location when the viewer has not set one. A photo that cannot be read says so and leaves the others.
- **Screen.** `UploadVideoView` and its view model keep one location section, one Upload button and one progress. Choose Video is as today; Choose Photos is a `PhotosPicker` for images, up to 10, in the order picked. Choosing one kind discards the other. Thumbnails sit in a strip, each with a remove button that has a name for VoiceOver ("Remove photo 2"). Uploading hands the photos to the uploader and clears the form as a clip does, and the temporary files are deleted.

### Showing a photo post

- **Feed.** The pager gets, for a photo post, a page view at the page's place in the scroll content: a horizontal paging scroll view with one image per photo, fit on black, and page dots. Only the settled page and its two neighbours load images, reduced to the screen's size (a bounded cache); the others let go of theirs. A tap on a photo does nothing; a double tap still likes. The engine is told a photo page is showing: it pauses, shows neither the paused glyph nor a failure, never loads a photo URL as a clip, and warms only video neighbours. `FeedStartupCache` never picks a photo post. A photo that fails to load shows a retry on its page. The dots and the photo's position are exposed to VoiceOver ("Photo 2 of 5", adjustable by swipe).
- **The rail and the other overlays.** The action rail, the caption row and the play or failure chrome are overlays of the feed, bound to the current post and not part of any page, so a photo page needs none of its own. The rail reads the same switches as for a clip and offers no audio button for a photo post (`allowsAIAudio` is false, which `offersDubbing(for:)` checks). Today the feed has no More (`showsMore` is off, the owner's choice of 2026-12-01), so a photo post in the feed has no in-feed Report or Block either, as a clip has none; the full-screen viewer keeps More with both. This design does not change that.
- **Thumbnails.** The map's pins and the profile grids (own and public) get the first photo of a photo post, reduced, from the loader the video frames use today (renamed if the builder wants), with the same cache.
- **Full screen.** `ClipPlayerView` is the entry the four hosts call (the feed's audio route, the map, the own profile, the public profile); for a photo post it shows the photo viewer, so no host changes. The viewer shows what the clip player shows for a clip except what concerns sound: the top bar (handle, country, Delete, More with Report and Block, Close), the distance, Open in Google Maps and Open in Feed where the host gives them, and the photos as a swipeable, dotted slideshow.
- **Words.** A post of either kind is still a "clip" in the app's existing texts ("Delete clip", "Clip location"); new texts are only for what is about photos. The permission text says video or photos.

## Rounds

1. **Worker.** Migration 028; the photo branch; the key pattern; `photoURLs` in every feed statement; removal of every photo by the delete route, account deletion and the three operator scripts; tests; the Data model, Upload, Media and account-deletion sections of ARCHITECTURE.md, ADR-011, and the endpoint row of README. Deployable alone once the migration has run: nothing makes a photo post yet, so no build sees a change.
2. **The app shows.** `FeedVideo.photoURLs` and its rebuild sites; the feed page, engine and startup cache; thumbnails; the viewer; fixtures and tests. It ships harmlessly: the app cannot yet make a photo post.
3. **The app uploads.** Choose Photos, the preparer, request, form and uploader; strings and the permission text; ADR-020, the ADR index and the docs.

The owner decides when each round is committed, pushed, deployed and sent to TestFlight.

## Rollout

An installed build shows a photo post as a failed clip: a "Play Again" page in the feed, an unplayable full-screen view, a placeholder pin. The force-update gate ([ADR-012](../../adr/012-force-update.md)) cannot stop an installed build. It was merged on 2026-11-22, and the newest Jenkins build on disk, #18 (2026-11-21, `0123f0b`), has neither it nor anything since (known limit 1: a build without the gate cannot be stopped; an upload made from Xcode would not show on disk, so the builder cannot see every build that exists). Only a build made from `main` as it is now carries the gate, so round 3's build can be forced later, and ADR-012's known limit 2 says that path is first proved by the first build that holds it.

**The owner's answer, 2026-12-10 ("มีแต่เครื่องผม"): only his own devices run an older build.** So nothing hides photo posts from older builds (the non-goal stands); the first photo post is made after his phone runs round 3's build; there is no staging backend, so that first post is a production post and his to delete; and nothing else is needed. Had other people run an older build, rounds 1 and 2 would have gained an opt-in filter (the feed, map and profile list requests say whether the build can show photo posts, a query parameter only round 2's build sends, and the Worker leaves photo posts out of those lists when it is missing). That was dropped; it would reopen the non-goal and change the `WHERE` of every list statement and its tests.

## Left to the builder

File and type names; the numbers that are only looks (thumbnail size, dot style, JPEG quality, cache sizes); how the pager is told each page's kind; the engine's method for "a photo is showing"; whether the clip player's top bar is moved into a view both players use (a pure move, no change of behaviour) or copied; the Thai wording (for the owner to review, as before); the fixture that lets a UI test show a photo post offline; test names; how the Worker writes its puts (one after another, or together, given the memory limit).

## Calls the builder made

These are not the owner's: 40 MB a post; the JPEG-bytes check instead of the declared type; the check on `photo_urls` is dropped and added again (the repository's own pattern) and not written inside `ADD COLUMN IF NOT EXISTS`, because PostgreSQL is not known to skip a column's check when the column already exists; photos fill the clip location only when none is set; the delete route and account deletion remove photos by the exact keys the row lists, with no folder rule, so a photo post costs what a clip costs and the cap stays 17, and the dubbed-audio cleanup stays for every post (skipping it for photo posts would save 2 calls a post, but the cap is safe without that saving, and the dubbed-audio routes are not told about photo posts, so a deletion should still clear whatever is there); the three operator scripts are in round 1, which widens it; the delete route does nothing new for a clip, so an HLS clip's segments are left as before; the viewer has the clip player's non-sound extras; no pinch zoom, no reorder, no badge; a post of either kind is a "clip" in the existing texts.

## Verification and the way back

- **Worker.** A new test file, run by `npm test`, on the fake Neon and the fake bucket: 1 to 10 JPEGs accepted and written in order under one folder; 0, 11, a non-JPEG, an oversize photo, an oversize post and `file` with `photo` refused with nothing stored; `stream_url` is the first photo and `photo_urls` all of them; a failed write and a failed insert leave nothing; a keyed replay answers the stored post; the media route serves the new keys and refuses near-misses; the delete route and account deletion remove every photo, and account deletion with photo posts among the clips stays inside the 50-call budget at the cap of 17 (the existing tests of the cap count the calls); the operator scripts' key lists hold every photo (their pinned tests change); every list statement returns `photoURLs`; the migrations test takes 028. The video tests stay as they are and stay green.
- **App.** Unit tests on the iOS 27.2 simulator for decoding with and without `photoURLs` and the rebuild sites, the form's parts and limits, the uploader with photos (a fake session; the body holds `photo` parts in order and no `file`), the preparer (a HEIC and a PNG become a JPEG of at most 2048 px, upright, with no GPS), the view model (choose, remove, switch kind, location from the GPS, `canUpload`), the engine and the pager with a photo page, the thumbnail loader, `FeedStartupCache`, and the catalog's Thai. UI tests: a photo post in the feed (swipe across, then to the next post, double tap), Upload with both buttons, the accessibility audit on both screens. `check-layers.sh --strict`, `swift-format lint --strict` and the strings scan.
- **Not checked by any test:** the system photo picker itself, memory with ten large photos on a phone, VoiceOver by hand, a real iPhone, a TestFlight build, the first real upload.
- **Nothing is uploaded to production by the builder without the owner's word.** A test post on production is the owner's to delete; the builder never deletes production data.
- **The way back.** `git revert` of a round's commits. Migration 028 only adds a nullable column and is harmless to leave. After a Worker rollback, photo posts that exist stay in the database and show as failed clips in every build until the owner deletes them.
