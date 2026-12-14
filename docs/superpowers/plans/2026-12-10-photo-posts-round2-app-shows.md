# Photo Posts, Round 2: The App Shows Them Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Status:** done. Built on the branch `claude/funny-poincare-37b398` (the app's own name for the worktree; this plan calls it `worktree-photo-posts-shows`) and merged into `main` as `179bdf8` on 2026-12-11; pushed with round 3 the same day. The record is `docs/adr/020-photo-posts.md`; the boxes below were not ticked as the work went.

**Goal:** The app decodes a photo post and shows it: a swipeable, dotted page inside the feed's vertical pager, the first photo on the map's pins and in both profile grids, and a full-screen photo viewer behind `ClipPlayerView`. The app cannot make a photo post yet (round 3), so a build of this round changes nothing for anyone until a photo post exists.

**Architecture:** `FeedVideo` gains `photoURLs`. The pager learns a page kind (`FeedPagerPage`) and draws a photo page itself (`FeedPhotoPageView`: UIKit, horizontal paging, only a bounded window of photos decoded). `FeedPlayerEngine` gets `showPhoto(prefetchNeighbors:)`, and a pure `FeedPlaybackTarget` decides what the engine is asked for, so a photo URL is never loaded as a clip. `VideoThumbnailLoader` also loads photos (reduced with ImageIO) for the feed page, the thumbnails and the viewer. `ClipPlayerView` shows a new `PhotoPostViewer` for a photo post; its hosts do not change.

**Tech Stack:** Swift 6 (default MainActor), SwiftUI, UIKit, ImageIO, Swift Testing (unit), XCTest (UI), `xcrun swift-format`, `Marauders-ios/Scripts/check-layers.sh`.

**Spec:** `docs/superpowers/specs/2026-12-10-photo-posts-design.md` (approved by the owner on 2026-12-10, "อนุมัติ เขียน plan"). This is round 2 of 3. Round 1 (`2026-12-10-photo-posts-round1-worker.md`) is the Worker; this round needs only its JSON contract, not its code. Round 3 (`2026-12-10-photo-posts-round3-app-uploads.md`) builds on `FeedVideo.photoURLs` and `hasSecureMediaURLs` from Task 1.

## Global Constraints

- **Contract from round 1.** A feed, map, profile or upload answer carries `photoURLs` on each item: the post's photos as `https` URL strings in display order, `streamURL` equal to the first, `null` or absent for a clip. An older cache or record without the key must still decode.
- **The video path is not touched.** A clip pages, loads, plays, pauses, gets its thumbnail and opens in the player exactly as now. Every test that exists stays green, and the existing test files this plan edits only get tests added. Where an engine method gets a new condition, it is a condition that is false for every clip.
- **The feed is ADR-001's.** A UIKit paging scroll view in which the page moves one to one with the finger. Pages are keyed by `streamURL`, which is unique per post (the first photo's key holds its folder's own uuid). Playback starts only after a page settles.
- **What a photo page does, from the spec.** A horizontal paging scroll view with one image per photo, fit on black (nothing cropped), page dots. Photo pages exist only for the settled page and the page on each side of it. On the settled page the selected photo and the one on each side of it hold a decoded image; a photo page on either side holds its selected photo only. Images are reduced to the screen's size. A tap on a photo does nothing; a double tap still likes. A photo that fails to load shows a retry on its page. The dots and the position are exposed to VoiceOver ("Photo 2 of 5", adjustable by swipe).
- **What the engine does for a photo page, from the spec.** It pauses, shows neither the paused glyph nor a failure nor a spinner (`phase == .idle`), never loads a photo URL as a clip, and is told only video neighbours. `FeedStartupCache` never picks a photo post. `allowsAIAudio` is false for a photo post, so the rail and the viewer offer no audio (`ListeningLanguageStore.offersDubbing(for:)` already checks it).
- **Layers.** `Scripts/check-layers.sh --strict` and `xcrun swift-format lint --strict --configuration Marauders-ios/.swift-format <files>` stay clean. Domain imports Foundation only; Data imports no SwiftUI and names no Presentation type; Presentation names no Data type; a `*View.swift` names no use case or repository. The composition root may name anything.
- **Words.** Every text a viewer reads is localizable and has its Thai (`LocalizationCatalogTests`); the owner reviews the Thai before any TestFlight build. New: `Photos` / `รูปภาพ`, `Photo %lld of %lld` / `รูปที่ %lld จาก %lld`, `Couldn’t load this photo` / `โหลดรูปนี้ไม่ได้`, `Close photos` / `ปิดรูปภาพ`. `Try Again` exists. A post of either kind is still a "clip" in every existing text. Catalog entries are written by hand in the layout Xcode writes (`"Key" : {` with a space before the colon, as the neighbouring entries), never with a JSON dump script (`theCatalogsAreInTheLayoutXcodeWrites`).
- **Accessibility pass rules** (ARCHITECTURE.md, *Accessibility*): names, roles, hit areas of at least 44 pt, announced results, nothing cut off at the largest text size.
- **Identifiers the UI tests pin:** `feed.photos` (the slideshow as one element: label `Photos`, value `Photo N of M`, adjustable), `feed.photoRetry`, `viewer.photos` (the viewer's slideshow, same label and value), and the clip player's own `clip.author`, `clip.delete`, `clip.more`, `clip.closeVideo`, `clip.distance`, `clip.openGoogleMaps`, `clip.playInFeed` in the viewer.
- **Workspace.** The owner's Xcode Run builds the main checkout, and this round edits the pager and the engine for hours, so by default work in a worktree branch (`worktree-photo-posts-shows`), as the owner approved when he approved the plan, or in `main` if he said so. In a worktree session every git command is its own call and a heredoc is never mixed with other commands.
- **Tests run on the iOS 27.2 simulator (iPhone 17, `902C645A-22D9-47F3-86B0-3E4623B6B2A9`), never on the owner's phone.** `export SCRATCH=/private/tmp/claude-502/s/128663448954/scratchpad` and, once, `cp -cR ~/Library/Developer/Xcode/DerivedData/Marauders-*/SourcePackages $SCRATCH/SourcePackages` (newest one). From the main checkout (repo root): `bash .superpowers/test-scripts/run-checked.sh <log> MaraudersTests/<Suite> …`. `mirror.sh` copies the main checkout only, so from a worktree run its `rsync` line by hand with the worktree's `Marauders-ios/` and then `bash .superpowers/test-scripts/run-tests.sh <log> <ids>`. Read the verdict line (`Swift Testing N tests`, `XCTest N tests`): a filter that matches nothing still says TEST SUCCEEDED. UI test ids are written out one each: `MaraudersUITests/MaraudersUITests/<test>`. A lone red in a whole unit run (for example `AuthLogBridgeTests`) is run again before it is called a regression.
- **Commits** go on the branch the owner chose. Stage files by name, never `git add -A` (`.superpowers/` stays untracked). Trailer: `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. Merging, `git push`, a TestFlight build and anything on production are the owner's separate yeses, never a task step.

## Review Focus

The input classes the spec implies and its own test list does not name, most likely first; each has its test in the task named.

1. **Two photo posts in a row, a photo post first or last in the feed.** The engine is told only video neighbours and never a photo URL; with a photo post on top nothing buffers and nothing says "Play Again". *Tasks 2, 6 and 8.*
2. **A clip still loading (or failing, or finished loading) when the viewer swipes to a photo post.** Its late spinner, failure or first frame must not show or play behind the photo, and swiping back plays the clip. *Task 2.*
3. **The feed reloads or grows while a photo page is on screen** (load more, a delete, a block, a new post on top): the indexes shift, and the page keeps its images and its selected photo. *Task 5.*
4. **A photo that cannot be loaded** (404, offline, not an image): that photo shows a retry, the other photos and the rest of the feed work, and a retry loads it. *Tasks 3 and 4.*
5. **A handle or avatar change, a feed cached before this change, a post with an `http` photo URL.** The rebuilt post keeps its photos, an older record decodes, an insecure answer is refused like an insecure `streamURL`. *Task 1.*

## File map

| File | Change |
|------|--------|
| `Domain/Entities/FeedVideo.swift` | `photoURLs`, `isPhotoPost`, `hasSecureMediaURLs`, `allowsAIAudio` |
| `Data/API/FeedAPIClient.swift`, `Data/Services/FeedStartupCache.swift` | the https check covers photos; `store` skips photo posts |
| `Presentation/Feed/VideoFeedViewModel.swift` | `renamed` and `withAvatar` keep `photoURLs`; the startup-cache candidates skip photo posts |
| `Presentation/Feed/Playback/FeedPlayerEngine.swift` | `showPhoto(prefetchNeighbors:)` and the guards |
| `Presentation/Feed/Playback/FeedPlaybackTarget.swift` | create: what the engine is asked for, per page |
| `Presentation/Feed/Playback/FeedPhotoLoading.swift`, `FeedPhotoPageView.swift` | create: the loader protocol; the slideshow page |
| `Presentation/Feed/Playback/VerticalPagingFeedScrollView.swift` | `FeedPagerPage`, `setPages`, photo pages, taps |
| `Presentation/Feed/VideoFeedView.swift` | `applyPlayback`, `warmInitialVideos`, the pager call |
| `Presentation/Map/VideoThumbnailLoader.swift`, `MapClipPinView.swift`, `Presentation/Profile/ProfileView.swift` | photos in the loader; thumbnails of a photo post |
| `Presentation/Common/PhotoPostViewer.swift`, `PhotoSlideshowView.swift`, `ClipPlayerView.swift` | create / create / the one `if` |
| `Data/Repositories/UITestPhotoFixture.swift`, `UITestFeedRepository.swift`, `UITestUserProfileRepository.swift`, `Composition/AppDependencyContainer.swift` | a photo post under `UITEST_PHOTO_POST` |
| `Resources/Localizable.xcstrings` | the four texts above |
| `MaraudersTests/*`, `MaraudersUITests/*` | named per task |
| `ARCHITECTURE.md` | Task 9 |

---

### Task 1: `FeedVideo` knows its photos

**Files:**
- Modify: `Marauders-ios/Marauders/Domain/Entities/FeedVideo.swift`, `Marauders-ios/Marauders/Data/API/FeedAPIClient.swift` (the https loop in `performFetchFeed`), `Marauders-ios/Marauders/Presentation/Feed/VideoFeedViewModel.swift` (`renamed`, `withAvatar`), `Marauders-ios/Marauders/Data/Repositories/UITestUserProfileRepository.swift` (`authored(by:followedByViewer:clip:)`)
- Test: create `Marauders-ios/MaraudersTests/FeedVideoPhotoFieldsTests.swift`; add to `FeedAPIClientTests.swift` and `VideoFeedViewModelTests.swift`

**Interfaces:**
- Produces: `FeedVideo.photoURLs: [URL]?` (a `let`, declared after `authorFollowedByViewer`); the memberwise `init` gains `photoURLs: [URL]? = nil` as its **last** parameter, so every existing call compiles; `var isPhotoPost: Bool` (true when the list is not nil and not empty); `var hasSecureMediaURLs: Bool` (`streamURL` and every photo URL are `https`); `allowsAIAudio` is `false` for a photo post and as before otherwise.

- [ ] **Step 1: Write the failing tests.** In `FeedVideoPhotoFieldsTests` (pattern of `FeedVideoFollowFieldsTests`: a private `decode(_ json: String)`, `@MainActor struct`):
  - `thePhotoListIsDecodedInOrder`: `"photoURLs":["https://cdn.example.com/photos/a/01.jpg","https://cdn.example.com/photos/a/02.jpg"]` decodes to those two URLs in that order; `isPhotoPost`; `!allowsAIAudio`.
  - `aClipHasNoPhotos`: `"photoURLs":null` and the key absent both give `nil`, `!isPhotoPost`, `allowsAIAudio`.
  - `anEmptyListIsNotAPhotoPost`: `"photoURLs":[]` gives `!isPhotoPost` and `allowsAIAudio` (the Worker never sends it; a page must not break on it).
  - `thePhotosSurviveTheStartupCacheRoundTrip`: encode then decode equals the original (the cache stores whole `FeedVideo`s).
  - `everyPhotoMustBeSecure`: all `https` gives `hasSecureMediaURLs`; one `http` photo, or an `http` `streamURL`, gives `false`.
  In `FeedAPIClientTests` (beside the existing non-HTTPS test; copy its stub and expectation): `aPhotoPostDecodesWithItsPhotos` (the page's first item has the two photo URLs) and `aPhotoPostWithAnInsecurePhotoIsRefusedLikeAnInsecureStream` (same error as the existing test). In `VideoFeedViewModelTests`, next to `renameAndAvatarChangeKeepTheAudioAdvisory`: `renameAndAvatarChangeKeepThePhotos` (a photo post by `@old`; after `replaceAuthorName(from:to:)` and `applyAuthorAvatar(url:for:)` its `photoURLs`, `isPhotoPost`, `streamURL` and `id` are unchanged).

- [ ] **Step 2: Run them red.** `bash .superpowers/test-scripts/run-checked.sh t1-red.log MaraudersTests/FeedVideoPhotoFieldsTests MaraudersTests/FeedAPIClientTests MaraudersTests/VideoFeedViewModelTests`. Expected: the build fails on `photoURLs` (a compile error is the red of a first step).

- [ ] **Step 3: Implement** the interface above. `FeedAPIClient.performFetchFeed`: replace the `item.streamURL.scheme … == "https"` guard by `item.hasSecureMediaURLs` (same log line and `FeedAPIError.invalidResponse`). `renamed` and `withAvatar` pass `photoURLs: video.photoURLs`; `authored(by:…)` in the UI-test profile repository passes `photoURLs: clip.photoURLs`.

- [ ] **Step 4: Run green**, the same command. Expected: `** TEST SUCCEEDED **`, N tests, 0 failures.

- [ ] **Step 5: Commit.**

```bash
git add Marauders-ios/Marauders/Domain/Entities/FeedVideo.swift Marauders-ios/Marauders/Data/API/FeedAPIClient.swift Marauders-ios/Marauders/Presentation/Feed/VideoFeedViewModel.swift Marauders-ios/Marauders/Data/Repositories/UITestUserProfileRepository.swift Marauders-ios/MaraudersTests/FeedVideoPhotoFieldsTests.swift Marauders-ios/MaraudersTests/FeedAPIClientTests.swift Marauders-ios/MaraudersTests/VideoFeedViewModelTests.swift
git commit -m "feat(app): FeedVideo carries the photos of a photo post" -m "Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>"
```

---

### Task 2: The engine stands down for a photo page

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Feed/Playback/FeedPlayerEngine.swift`
- Create: `Marauders-ios/Marauders/Presentation/Feed/Playback/FeedPlaybackTarget.swift`
- Test: add to `Marauders-ios/MaraudersTests/FeedPlayerEngineTests.swift`; create `Marauders-ios/MaraudersTests/FeedPlaybackTargetTests.swift`

**Interfaces:**
- Consumes: `FeedVideo.isPhotoPost`, `FeedVideo.streamURL`, `FeedPlayerEngine.previewTargets(currentURL:neighbors:)`.
- Produces:
  - `FeedPlayerEngine.showPhoto(prefetchNeighbors: [URL])` and `private(set) var isShowingPhoto: Bool` (false until `showPhoto`, false again from the next `settle(on:prefetchNeighbors:)`).
  - `enum FeedPlaybackTarget: Equatable { case clip(url: URL, neighbors: [URL]); case photos(neighbors: [URL]) }` with `static func target(in videos: [FeedVideo], at pageIndex: Int) -> FeedPlaybackTarget?` (nil for an empty list; `pageIndex` clamped into range; neighbours are the **video** posts at index + 1 then index − 1) and `static func warmableURLs(in videos: [FeedVideo]) -> [URL]` (the video posts among the first three).

- [ ] **Step 1: Write the failing tests.**
  `FeedPlaybackTargetTests` (pure; helper `clip(_ n)` / `photo(_ n)` build `FeedVideo`s): 
  - `aClipIsPlayedWithItsNextAndPreviousClip`: `[c0, c1, c2]` at 1 gives `.clip(url: c1.streamURL, neighbors: [c2.streamURL, c0.streamURL])`.
  - `aPhotoPostIsNeverANeighbourAndGetsNoClipTarget`: `[c0, p1, c2, p3]`: at 0 `.clip(c0, neighbors: [])`; at 1 `.photos(neighbors: [c2, c0])`; at 2 `.clip(c2, neighbors: [])`; at 3 `.photos(neighbors: [c2])`.
  - `twoPhotoPostsInARow`: `[p0, p1, c2]`: at 0 `.photos(neighbors: [])`, at 1 `.photos(neighbors: [c2])`.
  - `anIndexOutOfRangeIsClampedAndAnEmptyFeedHasNoTarget`: 99 is the last, −1 the first, `[]` is `nil`.
  - `onlyVideoPostsAmongTheFirstThreeAreWarmed`: `[p, c1, c2, c3]` gives `[c1.streamURL, c2.streamURL]`.
  Add to `FeedPlayerEngineTests` (same style as its neighbours; `https://example.com/…` URLs):
  - `aPhotoPageLeavesTheEngineIdle`: `play(url:)` (buffering), then `showPhoto(prefetchNeighbors: [])`: `phase == .idle`, `showsBufferingIndicator == false`, `isShowingPhoto`, `mayPlayVisible == false` (a clip whose load finishes late must not start behind the photo).
  - `aPauseOnAPhotoPageIsNotAPausedClip`: after `showPhoto`, `pause()` and `pause(byUser: true)` leave `phase == .idle` (the paused glyph reads `.paused`).
  - `retryOnAPhotoPageDoesNothing`: after `play`, `showPhoto`, `retry()` leaves `.idle`.
  - `aClipAfterAPhotoPageBuffersAgain`: `showPhoto`, then `play(url:)` gives `.buffering`, `!isShowingPhoto`, `mayPlayVisible`; an insecure URL after a photo page still gives `.failed("URL is not secure")` (the flag is cleared before the guard).
  - `theNeighboursOfAPhotoPageArePreparedAsAnyOther`: `showPhoto(prefetchNeighbors: [a, b, http-url])`: `Set(engine.presentations.compactMap(\.url)) == [a, b]`.
  - `theClipThatWasShowingIsAMereNeighbourOnAPhotoPage`: `play(url: a)`, then `showPhoto(prefetchNeighbors: [a])` (the clip the viewer left is now a neighbour held in the visible slot) leaves `phase == .idle` and `showsBufferingIndicator == false`.

- [ ] **Step 2: Run them red.** `bash .superpowers/test-scripts/run-checked.sh t2-red.log MaraudersTests/FeedPlaybackTargetTests MaraudersTests/FeedPlayerEngineTests`. Expected: build failure on `showPhoto`, `FeedPlaybackTarget`.

- [ ] **Step 3: Implement.** `FeedPlaybackTarget` is a plain enum with the two statics. In `FeedPlayerEngine`:
  - `showPhoto(prefetchNeighbors:)`: `isShowingPhoto = true`; pause the visible slot's player; `currentURL = nil`; `pausedByUser = false`; `playbackEnabled = true`; `neighbors = Self.previewTargets(currentURL: nil, neighbors: prefetchNeighbors)`; `phase = .idle`; `hideBufferingIndicator()`; `prepareNeighbors()`.
  - `settle(on:prefetchNeighbors:)`: first statement `isShowingPhoto = false` (before its https guard).
  - `mayPlayVisible` adds `&& !isShowingPhoto`; `pause(byUser:)` sets `phase = isShowingPhoto ? .idle : .paused`; `failPlayback(message:)` returns at once when `isShowingPhoto`; `updatePhaseFromVisiblePlayer()` adds `!isShowingPhoto` to its first guard; in `load(into:url:)` the `if index == visibleSlotIndex` block also needs `!isShowingPhoto`.
  Every added condition is false for a clip, so a clip's path through each method is the one it had.

- [ ] **Step 4: Run green**, the same command, then the whole of `MaraudersTests/FeedPagingGestureTests` and `MaraudersTests/CachedFeedStartupTests` (they use the engine). Expected: all pass.

- [ ] **Step 5: Commit** `FeedPlayerEngine.swift`, `FeedPlaybackTarget.swift`, `FeedPlayerEngineTests.swift`, `FeedPlaybackTargetTests.swift` with `feat(app): the feed engine stands down for a photo page`.

---

### Task 3: Loading photos, and thumbnails of a photo post

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Feed/Playback/FeedPhotoLoading.swift`
- Modify: `Marauders-ios/Marauders/Presentation/Map/VideoThumbnailLoader.swift`, `Marauders-ios/Marauders/Presentation/Map/MapClipPinView.swift`, `Marauders-ios/Marauders/Presentation/Profile/ProfileView.swift` (`ProfileClipThumbnail`, at the bottom)
- Test: create `Marauders-ios/MaraudersTests/VideoThumbnailLoaderPhotoTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated protocol FeedPhotoLoading: Sendable { func photo(at url: URL, maxPixelSize: CGFloat) async -> UIImage? }` (the image reduced so its long side is at most `maxPixelSize` pixels; nil when it cannot be loaded). It is `nonisolated` because the module's default isolation is MainActor and an actor cannot conform to a MainActor protocol (see `ClipUploading`, `BackgroundUploadSession`).
  - `VideoThumbnailLoader: FeedPhotoLoading`, with `init(photoData: @escaping @Sendable (URL) async throws -> Data = VideoThumbnailLoader.downloadPhoto)` and `nonisolated static func downloadPhoto(_ url: URL) async throws -> Data` (a `URLSession` whose `URLCache` can hold the photos: 16 MB memory, 128 MB disk, a builder's pick, because the default cache refuses an entry over 5 % of its disk size; status other than 200 throws).
  - `func thumbnail(of clip: FeedVideo, maxPixelSize: CGFloat = 128) async -> UIImage?`: the first photo, reduced, for a photo post; the existing `thumbnail(for:maxPixelSize:)` (a video frame) for a clip.
- Consumes: `FeedVideo.photoURLs`, `isPhotoPost`.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct`; a helper makes a JPEG of a given size with `UIGraphicsImageRenderer(...).jpegData(withCompressionQuality: 0.8)`, and a counting `@Sendable` fake for `photoData`):
  - `aPhotoIsReducedToTheRequestedLongSide`: a 400×300 JPEG at `maxPixelSize: 200` gives a `cgImage` of 200×150.
  - `aPhotoSmallerThanTheLimitIsNotEnlarged`: the same at 1000 gives 400×300.
  - `aPhotoThatIsNotHTTPSIsRefusedWithoutAFetch`: `http://…` gives nil and the fetch count is 0.
  - `aFailedFetchOrUnreadableDataGivesNilAndIsNotRemembered`: a throwing fetch gives nil; data that is not an image gives nil; a later call with a working fetch returns the image (no negative caching).
  - `aThumbnailIsFetchedOnceAndAScreenSizedPhotoIsNot`: two calls at `maxPixelSize: 128` make one fetch; two at 2000 make two (the page that shows a big photo holds it, the loader does not).
  - `theThumbnailOfAPhotoPostIsItsFirstPhoto`: `thumbnail(of:)` on a photo post fetches `photoURLs[0]` only.

- [ ] **Step 2: Run them red**: `bash .superpowers/test-scripts/run-checked.sh t3-red.log MaraudersTests/VideoThumbnailLoaderPhotoTests`. Expected: build failure on `photoData`.

- [ ] **Step 3: Implement** in `VideoThumbnailLoader.swift`. `photo(at:maxPixelSize:)`: refuse a non-https URL; return a cached thumbnail when one exists; fetch with `photoData`; reduce with ImageIO (`CGImageSourceCreateWithData`, then `CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceCreateThumbnailFromImageAlways`, `kCGImageSourceCreateThumbnailWithTransform`, `kCGImageSourceShouldCacheImmediately` and `kCGImageSourceThumbnailMaxPixelSize` set), never decoding the full image first; only a result with `maxPixelSize <= 512` is cached (key: URL and the size as an integer; its own dictionary of at most 40 entries, so the video-frame cache is untouched). The video-frame method keeps its code. `MapClipPinView`: `thumbnails.thumbnail(of: clip)`; while there is no image its placeholder shows `photo` instead of `play.fill` for a photo post. `ProfileClipThumbnail`: `thumbnails.thumbnail(of: clip, maxPixelSize: 240)`. Both tasks keep `.task(id: clip.streamURL)`.

- [ ] **Step 4: Run green**, then `MaraudersTests/MapViewModelTests` and `MaraudersTests/ProfileViewModelTests` (they drive the screens whose pins and grid cells changed). Expected: pass.

- [ ] **Step 5: Commit** the five files with `feat(app): photos load and thumbnail through the thumbnail loader`.

---

### Task 4: `FeedPhotoPageView`, the slideshow of one post

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Feed/Playback/FeedPhotoPageView.swift`
- Modify: `Marauders-ios/Marauders/Resources/Localizable.xcstrings` (`Photos`, `Photo %lld of %lld`, `Couldn’t load this photo`)
- Test: create `Marauders-ios/MaraudersTests/FeedPhotoPageViewTests.swift`

**Interfaces:**
- Consumes: `FeedPhotoLoading` (Task 3).
- Produces:

```swift
enum FeedPhotoWindow {
    /// The photos of a post that hold a decoded image: the one on screen, and on the settled page of the feed the one
    /// either side of it too. `selected` is clamped into `0..<count`; no photos gives an empty set.
    static func indexes(selected: Int, count: Int, isSettledPage: Bool) -> Set<Int>
}

@MainActor final class FeedPhotoPageView: UIView {
    init(frame: CGRect)
    func configure(photoURLs: [URL], loader: any FeedPhotoLoading)   // the same URLs again keep the images and the selection
    var isSettledPage: Bool { get set }                               // false until the pager says so
    private(set) var selectedIndex: Int
    var loadedIndexes: Set<Int> { get }                               // photos holding an image now
    var failedIndexes: Set<Int> { get }                               // photos showing the retry
    var showsDots: Bool { get }                                       // false for a single photo
    let slideshowElement: UIView                                      // the one accessibility element of the slideshow (tests read it)
    var slideshowIdentifier: String { get set }                       // "feed.photos" until a host sets another ("viewer.photos")
    func select(_ index: Int, animated: Bool)                         // sets the selection at once, then scrolls
    func retry(_ index: Int)                                          // what the retry button does
    func settleLoads() async                                          // returns when every load started so far has finished (tests)
}
```
  Accessibility: `slideshowElement` is a transparent view that passes touches through, with identifier `slideshowIdentifier`, label `Photos`, value `Photo N of M`, trait adjustable; `accessibilityIncrement()` and `accessibilityDecrement()` select the next and the previous photo and stop at the ends. The retry button (identifier `feed.photoRetry`, at least 44 pt high, text `Try Again`, with the message `Couldn’t load this photo` above it) is its own element and is reachable.

- [ ] **Step 1: Write the failing tests** (a `FakePhotoLoader: FeedPhotoLoading` records the URLs asked for, returns a solid-colour `UIImage` except for URLs in a `failing` set, and can hold an answer until the test releases it; the view is `FeedPhotoPageView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))` with `layoutIfNeeded()` called):
  - `theWindowIsTheSelectedPhotoAndOneEitherSideOnTheSettledPage`: `indexes(selected: 2, count: 5, isSettledPage: true) == [1, 2, 3]`; `(0, 5, true) == [0, 1]`; `(4, 5, true) == [3, 4]`; `(0, 1, true) == [0]`; `(2, 5, false) == [2]`; `(9, 3, true) == [1, 2]`; `(0, 0, true)` is empty.
  - `aPostOfTenLoadsOnlyItsWindow`: ten URLs, `isSettledPage = true`: after `settleLoads()` `loadedIndexes == [0, 1]` and the loader was asked for exactly those two; `select(5, animated: false)` and `settleLoads()` give `[4, 5, 6]`, the others released, and `loadedIndexes.count` never exceeds 3.
  - `aPageThatIsNotTheSettledOneLoadsOnlyItsSelectedPhoto`: `loadedIndexes == [0]`; setting `isSettledPage = true` gives `[0, 1]`.
  - `theSameURLsKeepTheImagesAndTheSelection`: `configure` twice with the same URLs after `select(1)`: no new request, `selectedIndex == 1`.
  - `aFailedPhotoShowsTheRetryAndTheOthersLoad` (Review Focus 4): the loader fails the second URL; after `select(1)` and `settleLoads()`: `failedIndexes == [1]`, `loadedIndexes == [0, 2]`; make the loader work, `retry(1)`, `settleLoads()`: `failedIndexes` empty, `loadedIndexes == [0, 1, 2]`.
  - `aLateAnswerForAPhotoThatLeftTheWindowIsIgnored`: hold the answer for photo 0, `select(5, animated: false)`, release: `loadedIndexes` does not contain 0.
  - `theSlideshowIsOneAdjustableElementThatSaysWhereItIs`: `slideshowElement` has identifier `feed.photos` (and the one set through `slideshowIdentifier` after that), label `Photos`, value `Photo 1 of 3`, traits containing `.adjustable`; `accessibilityIncrement()` makes `selectedIndex == 1` and the value `Photo 2 of 3`; `accessibilityDecrement()` twice stops at 0.
  - `aSinglePhotoHasNoDots`: `showsDots == false` for one URL and `true` for three.

- [ ] **Step 2: Run them red**: `bash .superpowers/test-scripts/run-checked.sh t4-red.log MaraudersTests/FeedPhotoPageViewTests`. Expected: build failure.

- [ ] **Step 3: Implement** `FeedPhotoPageView` and add the three catalog entries with their Thai (see *Global Constraints*; insert each in the alphabetical place of its neighbours). Layout: a horizontal `UIScrollView` (paging, no indicators, `isDirectionalLockEnabled`, no horizontal bounce on a single photo, `contentInsetAdjustmentBehavior = .never`) on black, one aspect-fit `UIImageView` per photo at `x = index × width`, a white `UIActivityIndicatorView` on a photo whose load is in flight, a non-interactive `UIPageControl` at the bottom (above the safe area; a looks number, checked on a screenshot in Task 9), `showsDots` when there are two or more photos. The selection follows the scroll offset when a drag or a scripted scroll ends and on a resize. Photos are requested at `min(2048, max(bounds.width, bounds.height) × traitCollection.displayScale)` pixels, one `Task` per photo, cancelled and its image dropped when the photo leaves the window; an answer is applied only if the photo is still in the window and its URL is still the one asked for. The view takes no taps: the pager's recognizer sees them.

- [ ] **Step 4: Run green**, then `MaraudersTests/LocalizationCatalogTests`. Expected: pass.

- [ ] **Step 5: Commit** `FeedPhotoPageView.swift`, `Localizable.xcstrings`, `FeedPhotoPageViewTests.swift` with `feat(app): the slideshow page of a photo post`.

---

### Task 5: The pager draws photo pages

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Feed/Playback/VerticalPagingFeedScrollView.swift`; the two pager calls in `Marauders-ios/Marauders/Presentation/Feed/VideoFeedView.swift` (`feedScroll(videos:)` and `VideoFeedPreviewView`), by one mechanical line each
- Test: create `Marauders-ios/MaraudersTests/FeedPhotoPagingTests.swift` (the existing `FeedPagingGestureTests.swift` is not edited and must stay green)

**Interfaces:**
- Consumes: `FeedPhotoPageView`, `FeedPhotoLoading`, `FeedTapSequence`.
- Produces:
  - `struct FeedPagerPage: Equatable { let url: URL; var photoURLs: [URL]? = nil; var isPhotoPage: Bool }` (`url` is the post's `streamURL` and keys the page; `isPhotoPage` is true for a non-empty list).
  - On `VerticalFeedPagingView`: `var photoLoader: (any FeedPhotoLoading)?`; `func setPages(_ pages: [FeedPagerPage], scrollToIndex: Int)`; `func setVideos(_ urls: [URL], scrollToIndex: Int)` keeps its signature and becomes `setPages(urls.map { FeedPagerPage(url: $0) }, scrollToIndex:)`; `var photoPageViews: [FeedPhotoPageView]` (those that exist now, in page order; for tests).
  - `VerticalPagingFeedScrollView`: `let pages: [FeedPagerPage]` replaces `streamURLs`, and `var photos: (any FeedPhotoLoading)? = nil` is new. The two call sites pass `pages: videos.map { FeedPagerPage(url: $0.streamURL, photoURLs: $0.photoURLs) }`; the feed's also passes `photos:` in Task 6.

- [ ] **Step 1: Write the failing tests** (`@MainActor struct`; `VerticalFeedPagingView(frame: CGRect(x: 0, y: 0, width: 320, height: 640))`, the `FakePhotoLoader` of Task 4 copied or shared as a file-private helper; `scroll` is the view's one `UIScrollView`):
  - `aPhotoPageIsDrawnByThePagerAtItsPlace`: pages `[clip0, photo1 (3 photos), clip2]`, `setPages(…, scrollToIndex: 1)`: exactly one photo page view, its `frame.minY == 640` and size 320×640, `isSettledPage`; after its `settleLoads()` `loadedIndexes == [0, 1]`.
  - `onlyPagesNearTheSettledOneHavePhotoViews`: five photo posts, settled 0: views for 0 and 1; `setPages(…, scrollToIndex: 2)`: views for 1, 2 and 3, and none for 0 or 4.
  - `aPhotoPageKeepsItsPhotosWhenThePagesShift` (Review Focus 3): `[p0, p1]` settled 0, `select(1, animated: false)` on its view; then `setPages([cNew, p0, p1], scrollToIndex: 1)`: the view of `p0` is the same instance (`===`), `selectedIndex == 1`, `frame.minY == 640`, and the loader got no second request for a photo it had.
  - `aPhotoPageThatLeavesThePagesIsRemoved`: `setPages([c0], …)` leaves `photoPageViews` empty.
  - `aSingleTapOnAPhotoPageDoesNothingButADoubleTapLikes`: with `onTap` and `onDoubleTap` counters, `handleTap(at:time:)` once on a settled photo page and a wait of `FeedTapSequence.doubleTapInterval + 0.1` s leaves `onTap` at 0; two taps 0.1 s apart call `onDoubleTap` once. On a clip page the same single tap does call `onTap` (the behaviour that exists).
  - `withoutALoaderAPhotoPageDoesNotCrash`: `photoLoader == nil` and a photo page: no photo view, no crash.

- [ ] **Step 2: Run them red**: `bash .superpowers/test-scripts/run-checked.sh t5-red.log MaraudersTests/FeedPhotoPagingTests`. Expected: build failure on `setPages`.

- [ ] **Step 3: Implement.** `setPages` keeps what `setVideos` did (the `changed` check, the target clamp, `scrollToSettledPage`, `positionSurfaces`) with `pages.map(\.url)` where it used `streamURLs`. New private `updatePhotoPages()`, called from `setPages`, `settle()` and `layoutSubviews`: the desired set is the photo pages whose index is within one of `settledIndex`; views are keyed by page URL, created lazily as subviews of the scroll view, configured with the page's photos and `photoLoader`, framed at `y = index × height` and full size, given `isSettledPage = (index == settledIndex)`, and removed when no longer desired. A single tap whose settled page is a photo page does not reach `onTap`, in both the no-double-tap path and the waiting task; double taps are unchanged. `positionSurfaces` and the player hosts are not changed apart from `streamURLs` becoming `pages.map(\.url)`.

- [ ] **Step 4: Run green**: `bash .superpowers/test-scripts/run-checked.sh t5-green.log MaraudersTests/FeedPhotoPagingTests MaraudersTests/FeedPagingGestureTests MaraudersTests/FeedTapSequenceTests`. Expected: pass.

- [ ] **Step 5: Commit** the pager, `VideoFeedView.swift` (the two lines) and the new test with `feat(app): the feed pager draws photo pages`.

---

### Task 6: The feed plays clips and shows photo posts

**Files:**
- Modify: `Marauders-ios/Marauders/Presentation/Feed/VideoFeedView.swift` (`applyPlayback`, `warmInitialVideos`, the pager call in `feedScroll(videos:)`), `Marauders-ios/Marauders/Presentation/Feed/VideoFeedViewModel.swift` (`prepareStartupCache`), `Marauders-ios/Marauders/Data/Services/FeedStartupCache.swift` (`store`)
- Test: add to `Marauders-ios/MaraudersTests/FeedStartupCacheTests.swift` and `CachedFeedStartupTests.swift`

**Interfaces:**
- Consumes: `FeedPlaybackTarget` (Task 2), `VerticalPagingFeedScrollView(pages:photos:…)` (Task 5), `VideoThumbnailLoader` and `@Environment(\.videoThumbnailLoader)`.
- Produces: `static func startupCacheCandidates(in videos: [FeedVideo], currentIndex: Int) -> [FeedVideo]` on `VideoFeedViewModel` (the next two **video** posts after `currentIndex`; when there are none, the current post if it is a video post; otherwise empty).

- [ ] **Step 1: Write the failing tests.** `CachedFeedStartupTests`: `theCacheFillPicksVideoPostsOnly` calls the new static: `[c0, p1, p2, c3, c4]` at 0 gives `[c3, c4]`; `[c0, p1]` at 0 gives `[c0]`; `[p0, p1]` at 0 gives `[]`; `[c0, p1, c2]` at 1 gives `[c2]`. `FeedStartupCacheTests` (its `cache(_:…)` helper's `download` closure gets a counter): `aPhotoPostIsNeverStored`: `store([photo, clip])` makes one download and `cachedVideos() == [clip]`; `store([photo])` makes none; `store([photo, clipA, clipB])` stores `clipA` and `clipB` (the photo does not use one of the two places).

- [ ] **Step 2: Run them red**: `bash .superpowers/test-scripts/run-checked.sh t6-red.log MaraudersTests/CachedFeedStartupTests MaraudersTests/FeedStartupCacheTests`. Expected: build failure on `startupCacheCandidates`.

- [ ] **Step 3: Implement.**
  - `FeedStartupCache.store`: iterate `videos.filter { !$0.isPhotoPost }.prefix(2)`.
  - `VideoFeedViewModel.prepareStartupCache`: `let candidates = Self.startupCacheCandidates(in: videos, currentIndex: currentIndex)` in place of the two lines that compute `upcoming` and `candidates`; the one-shot flag, the 3 s delay and the log stay.
  - `VideoFeedView.applyPlayback`: after the existing guards and the empty check, `switch FeedPlaybackTarget.target(in: videos, at: pageIndex)`: `.clip(url, neighbors)` calls `playerEngine.warmURLs(neighbors)` then `playerEngine.settle(on: url, prefetchNeighbors: neighbors)` (what the code did, for the same inputs); `.photos(neighbors)` calls `playerEngine.warmURLs(neighbors)` then `playerEngine.showPhoto(prefetchNeighbors: neighbors)`; `nil` calls `playerEngine.pause()`.
  - `warmInitialVideos`: `playerEngine.warmURLs(FeedPlaybackTarget.warmableURLs(in: viewModel.videos))`.
  - `feedScroll`: add `@Environment(\.videoThumbnailLoader) private var installedThumbnailLoader` and pass `photos: installedValue(installedThumbnailLoader, forKey: "\\.videoThumbnailLoader") { VideoThumbnailLoader() }`.

- [ ] **Step 4: Run green**, then the unit suites that drive the feed: `MaraudersTests/VideoFeedViewModelTests MaraudersTests/FeedPlayerEngineTests MaraudersTests/FeedPagingGestureTests MaraudersTests/FeedPhotoPagingTests`. Expected: pass.

- [ ] **Step 5: Commit** the three sources and two test files with `feat(app): the feed shows photo posts and keeps them out of the startup cache`.

---

### Task 7: The photo viewer behind `ClipPlayerView`

**Files:**
- Create: `Marauders-ios/Marauders/Presentation/Common/PhotoSlideshowView.swift`, `Marauders-ios/Marauders/Presentation/Common/PhotoPostViewer.swift`
- Modify: `Marauders-ios/Marauders/Presentation/Common/ClipPlayerView.swift` (`ClipPlayerView.body`, nothing else), `Marauders-ios/Marauders/Resources/Localizable.xcstrings` (`Close photos`)
- Test: the UI tests of Task 8 (the viewer is composition of tested parts: the slideshow of Task 4, the moderation menu and presentations that exist)

**Interfaces:**
- Consumes: `FeedPhotoPageView`, `FeedPhotoLoading`, `ModerationMenu`, `.moderationPresentations(report:block:onHidden:)`, `ReportRoute`, `BlockRoute`, `MapClipProximity`, `CountryCatalog`, `installedValue`.
- Produces:
  - `struct PhotoSlideshowView: UIViewRepresentable { let photoURLs: [URL]; let loader: any FeedPhotoLoading }`: a `FeedPhotoPageView` with `isSettledPage = true` and `slideshowIdentifier = "viewer.photos"`.
  - `struct PhotoPostViewer: View` with the inputs of `ClipPlayerView` except `requestDubbingTarget`: `clip: FeedVideo`, `userCoordinate: CLLocationCoordinate2D?`, `onClose`, `onOpenInFeed`, `onOpenAuthor`, `onDelete`, `isSignedIn`, `onHidden`, `onRequireSignIn`.

- [ ] **Step 1: Implement.** `PhotoPostViewer`: black background; `PhotoSlideshowView` over the whole screen; a top bar that mirrors the clip player's (copied, not moved, because the design's anti-goal is any risk to the video path; one comment in the new file says it mirrors `ClipPlayerContent.topBar` and why): the author's handle (button `clip.author` when `onOpenAuthor` is set), the country line, Delete (`clip.delete`, label `Delete clip`) when `onDelete` is set, More (`clip.more`, with Report this clip and Block, only when `onHidden != nil` and the post is not the viewer's) with the report sheet and block alert the player uses and the same close-after-hidden behaviour, and Close (`clip.closeVideo`, label `Close photos`); a bottom bar with the distance (`clip.distance`), Open in Google Maps (`clip.openGoogleMaps`) and Play in Feed (`clip.playInFeed`, only when `onOpenInFeed` is set), as the clip player draws them, and no audio, no status line, no caption. Add `Close photos` / `ปิดรูปภาพ` to the catalog. `ClipPlayerView.body` becomes: `if clip.isPhotoPost` then `PhotoPostViewer(…)` else the existing `ClipPlayerContent(…)` expression untouched (so `makeDubbing()` and its Debug assertion run for clips only).

- [ ] **Step 2: Build and look.** `bash .superpowers/test-scripts/run-checked.sh t7.log MaraudersTests/LocalizationCatalogTests MaraudersTests/FeedPhotoPageViewTests`. Expected: pass (this builds the app target with the viewer). The look is Task 9.

- [ ] **Step 3: Commit** the four files with `feat(app): a photo post opens in a photo viewer`.

---

### Task 8: A photo post in the UI-test fixtures, and the UI tests

**Files:**
- Create: `Marauders-ios/Marauders/Data/Repositories/UITestPhotoFixture.swift`, `Marauders-ios/MaraudersTests/UITestPhotoFixtureTests.swift`
- Modify: `Marauders-ios/Marauders/Data/Repositories/UITestFeedRepository.swift`, `Marauders-ios/Marauders/Data/Repositories/UITestUserProfileRepository.swift`, `Marauders-ios/Marauders/Composition/AppDependencyContainer.swift` (line 104), `Marauders-ios/MaraudersUITests/MaraudersUITests.swift`, `Marauders-ios/MaraudersUITests/MaraudersAccessibilityUITests.swift`

**Interfaces:**
- Produces: `nonisolated enum UITestPhotoFixture { static let postID: UUID; static let photoURLs: [URL] (https://example.com/ui-test-photo-1.jpg, -2, -3); static func post(by handle: String) -> FeedVideo; nonisolated static func data(for url: URL) throws -> Data }` (`data` is a 600×800 JPEG whose colour and large number tell the photo apart; an unknown URL throws; `post(by:)` is the photo post: id `postID`, `streamURL` = the first photo, `photoURLs`, location 13.7563, 100.5018, country TH, `postedByViewer: false` and `authorFollowedByViewer: false`, `commentCount: 0`). The two repositories gain an init parameter `includesPhotoPost: Bool = ProcessInfo.processInfo.arguments.contains("UITEST_PHOTO_POST")` (`UITestFeedRepository.init(mode:includesPhotoPost:)`, `UITestUserProfileRepository.init(follows:includesPhotoPost:)`), so a unit test can ask for it without launch arguments. With it, the feed (its default populated branch; the `UITEST_STREAMING_FEED` branch is left alone) answers `[post(by: "@traveler"), the usual clip]` and the viewer's own profile lists `[post(by: "@marauders"), the usual clip]`. The container builds `VideoThumbnailLoader(photoData: AppRuntimeConfiguration.isUITesting ? UITestPhotoFixture.data(for:) : VideoThumbnailLoader.downloadPhoto)`.

- [ ] **Step 1: Write the failing unit test** `UITestPhotoFixtureTests`: each photo URL's data decodes to a `UIImage` of 600×800 and the three differ; an unknown URL throws; `UITestFeedRepository(mode: .mockPopulated, includesPhotoPost: true).fetchFeed(limit: 20, cursor: nil)` answers the photo post first and the usual clip second, and with `includesPhotoPost: false` only the clip; `UITestUserProfileRepository(includesPhotoPost: true).fetchProfile().videos` lists the photo post (by `@marauders`) first.

- [ ] **Step 2: Write the UI tests** (`launchApp(extraArguments: ["UITEST_PHOTO_POST"])`; `let photos = app.descendants(matching: .any)["feed.photos"]`; helpers `waitUntilValue(_:is:)` and `clipArea(app)` exist in the class):
  - `testAPhotoPostShowsItsFirstPhotoAndSwipesThroughTheRest`: `photos` exists, value `Photo 1 of 3`, label `Photos`; `swipeLeft()` gives `Photo 2 of 3`, again `Photo 3 of 3`, once more stays `Photo 3 of 3`; there is no button `Play Again` and no `app.descendants(matching: .any)["feed.pausedIndicator"]` at any point (the neighbouring clip loads in the background and must not show its failure here).
  - `testAClipsFailureDoesNotFollowTheViewerBackToThePhotoPost` (Review Focus 1 and 2): the fixture clip cannot be played (`example.com` serves no video), so after `app.otherElements["feed.root"].swipeUp()` its `Play Again` card appears (`waitForExistence(timeout: 30)`, as `testLikeAndCommentsStayReachableUnderTheFailureCardAtTheLargestTextSize` does) and `photos.isHittable == false`; after `swipeDown()` `photos` is hittable again with the value it had and `Play Again` does not exist.
  - `testATapOnAPhotoDoesNotPauseAndADoubleTapLikesThePost`: `clipArea(app).tap()` then a 1 s wait: no `feed.pausedIndicator`; `clipArea(app).doubleTap()`: `feed.like` label `Unlike`, value `1`.
  - `testTheProfileGridOpensAPhotoPostInTheViewer`: Profile tab, the first `profile.clip` (the photo post), tap: `viewer.photos` exists with value `Photo 1 of 3`, `swipeLeft()` gives `Photo 2 of 3`, `clip.author` and `clip.delete` exist, `clip.closeVideo` has label `Close photos`; tapping it removes `viewer.photos`.
  Accessibility class (helpers `launch([...])`, `toFeed`, `audit`): `testTheFeedWithAPhotoPostPassesTheStableAudits` (`launch(["UITEST_PHOTO_POST"])`, wait for `feed.photos`, `audit(app)`), `testThePhotoViewerPassesTheStableAudits` (open it from the profile as above, `audit(app)`), and `testThePhotoViewerKeepsItsButtonsReachableAtTheLargestTextSize` (`launch(["UITEST_PHOTO_POST"], textSize: Self.largestText)`, open the viewer; `clip.closeVideo` is hittable and `clip.author` is not cut off: its frame lies inside the screen).

- [ ] **Step 3: Run the unit test and the UI tests red**: `bash .superpowers/test-scripts/run-checked.sh t8-red.log MaraudersTests/UITestPhotoFixtureTests MaraudersUITests/MaraudersUITests/testAPhotoPostShowsItsFirstPhotoAndSwipesThroughTheRest`. Expected: build failure on `UITestPhotoFixture` and `includesPhotoPost`.

- [ ] **Step 4: Implement** the fixture (a `UIGraphicsImageRenderer` image with the number drawn, `jpegData`), the two repository branches and the container line. The fixture is Data code (it imports UIKit, not SwiftUI), the composition root names it.

- [ ] **Step 5: Run green**, each UI test written out as one id: the four tests above in `MaraudersUITests/MaraudersUITests/`, the three in `MaraudersUITests/MaraudersAccessibilityUITests/`, and `MaraudersTests/UITestPhotoFixtureTests`. Expected: `Test run with N tests` for the unit suite and `Executed 7 tests, with 0 failures`. If an element is not found, the cause is usually its element type: query through `descendants(matching: .any)` as written. Then `MaraudersUITests/MaraudersUITests/testSmokeFeedTabVisibleWithMockData` (no argument: the usual one-clip feed is unchanged).

- [ ] **Step 6: Commit** with `test(app): a photo post in the UI-test fixtures and its UI tests`.

---

### Task 9: Look at it, then verify the tree that stays, and the docs

**Files:** `ARCHITECTURE.md`; no code unless the look finds a fault.

**Interfaces:**
- Consumes: everything above. Produces: the test counts and the screens the owner sees.

- [ ] **Step 1: Look at it** on the iPhone 17 simulator with the UI-test build. After the last test run `$SCRATCH/DerivedData-sim/Build/Products/Debug-iphonesimulator/Marauders.app` is the tree under test: `xcrun simctl install 902C645A-22D9-47F3-86B0-3E4623B6B2A9` that app, then `SIMCTL_CHILD_UITEST=1 xcrun simctl launch --terminate-running-process 902C645A-22D9-47F3-86B0-3E4623B6B2A9 com.somsak.Marauders UITEST UITEST_PHOTO_POST -AppleLanguages "(en)" -AppleLocale en_US`. Take screenshots with the simulator tool of the feed's photo page (a photo fit on black, the dots clear of the rail and the home indicator, the rail on top), after a swipe to photo 2, after a swipe up to the clip, the profile grid's first cell, the viewer, and the viewer and the feed at the largest text size. Judge whether the dots and the retry read well; correct only looks numbers (dot margin, dot colour) in `FeedPhotoPageView`, then re-run Task 4's suite.

- [ ] **Step 2: Docs.** `ARCHITECTURE.md` (find each by grep): the feed playback table rows `VerticalPagingFeedScrollView` and `FeedPlayerEngine` say the pager draws photo pages and the engine has `showPhoto`; add rows for `FeedPhotoPageView`, `FeedPlaybackTarget` and `PhotoPostViewer`; the *Startup cache* bullet says it never stores a photo post; the `Feed/Playback/` file list names the new files; one short paragraph *Photo posts* under *iOS — feed playback* states what a photo page does and does not do (the engine idles, a tap does nothing, a double tap likes, the window of decoded photos); the unit and UI test bullets get the new suites and counts from Step 3. The ADR for the whole feature is written in round 3.

- [ ] **Step 3: Verify the whole tree.** `bash .superpowers/test-scripts/run-checked.sh unit.log MaraudersTests`. Expected: PASS and a count above the 2534 of `ARCHITECTURE.md` (note the exact number); a lone red is run again before it is believed. Then the UI tests that touch what this round changed, one id each: `testSmokeFeedTabVisibleWithMockData`, `testFeedClipCanBeLikedAndUnliked`, `testDoubleTapOnTheClipLikesItAndNeverTakesTheLikeBack`, `testProfileCanDeleteOwnClip` (`MaraudersUITests/MaraudersUITests/`), `testTheFeedPassesTheStableAudits`, `testTheRailStopsGrowingAtTheLargestNonAccessibilitySize` (`MaraudersUITests/MaraudersAccessibilityUITests/`). Then the whole UI suite once, in the background (about 49 minutes, no foreground sleep, nothing else pressing Run on that simulator): `bash .superpowers/test-scripts/run-checked.sh ui.log MaraudersUITests`. Expected: the baseline of 145 of 146, the one known simulator-only red being `testACommentInAnotherLanguageGivesThePageASwitchAndNoButtonOfItsOwn`.

- [ ] **Step 4: Lint, layers and the string scan.** `xcrun swift-format lint --strict --configuration Marauders-ios/.swift-format $(git diff --name-only <base> -- '*.swift')` prints nothing; `Marauders-ios/Scripts/check-layers.sh --strict` exits 0 (no entry is added to `layer-exceptions.txt`); `python3 Marauders-ios/Scripts/find-plain-strings.py` reports nothing new (a text a viewer reads gets `String(localized:)`; one nobody reads goes into `Scripts/plain-strings-allowlist.txt` with its reason).

- [ ] **Step 5: Commit** `ARCHITECTURE.md` (and any looks fix) with `docs: the feed shows photo posts`.

---

### Hand-over (no merge, no push)

- [ ] `git status --short` and `git log --oneline <base>..HEAD` list exactly this round's files and commits, and the untouched `?? .superpowers/`.
- [ ] Update the memory note `project-photo-posts.md` and its `MEMORY.md` line: round 2 built, what is tested, what is not (the first real photo on a phone, VoiceOver by hand, memory with ten large photos), nothing merged or pushed.
- [ ] Report to the owner, in Thai: what changed, the numbers from Task 9, what was not checked, the four new Thai strings for his review, and ask whether to merge the branch into `main`; push, a TestFlight build and round 3 are separate words.
