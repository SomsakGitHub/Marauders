# The like button is a gold lightning bolt (design)

**Date:** 2026-12-10  
**Size:** a small change (three symbol names, one source rule, one re-measured test, docs).  
**Status:** approved by the owner on 2026-12-10 ("อนุมัติ") and built in the working tree the same day, **not committed**. The size step this design left to the builder's look is `.title`, one step above the heart's `.title2`, and the 27 pt minimum width the plan expected is not in the code: see [ADR-019](../../adr/019-like-bolt.md). The try-out below was made in a scratch copy of the tree.

## Intent

The owner asked what the like heart could become "to be like Harry Potter" ("เปลี่ยนหัวใจเป็นอะไรดี ให้เหมือนแฮรรี่ พอตเตอร์"). That is the only reason he gave. The builder proposed a gold lightning bolt (Harry's scar), tried it on the iOS 27.2 simulator in a scratch copy, and sent pictures; the owner pressed "ลองสายฟ้า" and then said "ย้ายเข้า repo".

Success: the feed's like button and the double-tap burst show a bolt in place of a heart. Unliked it is a white outline, liked it is solid `Color.brandGold`. Everything else about the like is as it was: the count under it, the bounce, the light haptic, the identifier `feed.like`, and "Like" / "Unlike" for VoiceOver.

## Goals, non-goals, anti-goals

- **Goals:** the three places that draw the heart draw a bolt; tests hold it; the docs say bolt.
- **Non-goals:** no new colour, asset, string, dependency or Worker change; no other Harry Potter theming; no custom artwork. The type and variable names that say "heart" (`FeedLikeHeart`, `FeedHeartBurst*`, `heartBursts`, `FeedTapSequence.Outcome.heart`) are **not renamed**: a rename is mechanical, touches the tap-sequence tests too, and nobody asked for it. Their doc comments say the icon is a bolt. It can follow on the owner's word.
- **Anti-goals:** a like that does not read as a like (a bolt can read as "boost"; the count under it, the gold fill and VoiceOver carry the meaning, and it is looked at on the real screen); anything that invites an App Review 5.2 (intellectual property) question: no franchise name, logo or artwork in the app, only a generic SF Symbol.

## Constraints

- The accent is the one gold (ADR-016). The liked state must be in the shape and not only the colour (ADR-016 left it open, ADR-017 closed it with an outline-then-fill heart).
- `FeedLikeHeartTests.likingFillsTheHeartAndNotOnlyColoursIt` requires the liked icon to draw at least 1.5 times the outline's pixels. **A rough count on symbols drawn with AppKit suggests the bolt does not reach that:** heart 2.89, `bolt` 1.25, `bolt.heart` 2.10 (an estimate, not the real test, which has not been run on a bolt).
- Today's release rail has only the like button in its glass capsule (Comments, Choose audio and More are hidden by `AppRuntimeConfiguration`); the UI-test build shows all four.
- Tests run on the iOS 27.2 simulator from a scratch mirror; `swift-format lint --strict` and `Scripts/check-layers.sh --strict` stay clean.

## Approaches

1. **Gold bolt, `bolt` → `bolt.fill` (the owner's pick).** One glance says Harry; an SF Symbol, so no art and no IP trouble; keeps the outline-then-gold-fill rule. Trade-offs: it can read as "boost" at first, and the fill is a smaller change in ink than a heart's, so the shape test has to be re-thought (*Design*).
2. **Heart with a bolt, `bolt.heart` → `bolt.heart.fill`.** Still reads as a like at once and passes the shape test as it is (2.10). Less Harry, and still a heart. The fallback if the bolt does not read as a like on a real screen.
3. **Wand, `wand.and.stars`.** Dropped: its liked state (`.inverse`) is hollow and lighter than the unliked one, so there is no outline-to-fill pair (ratio 0.95).
4. **A Golden Snitch drawn by hand.** Dropped: own artwork, an App Review 5.2 risk, and it may read as a fly at the rail's size.

## Design

- `FeedLikeHeart` draws `bolt` in white and `bolt.fill` in `Color.brandGold`. Size: `.title2` as the heart had. In the try-out the bolt looked narrower and lighter than the comment bubble beside it; the builder looks at `.title2` and one step up in the release rail (the bolt alone in the capsule) and keeps the one that balances. That is a look, not a decision for the owner.
- The double-tap burst is `bolt.fill` at 100 pt with the same gold gradient, tilt and keyframes (the builder's call; in the try-out it popped, floated up and faded, and quick extra taps added more).
- The Large Content Viewer icon in `FeedClipActionRail` is `bolt.fill`.
- **Tests, red first.** A new rule in `PresentationSourceRulesTests`: the three places name a bolt and none names a heart symbol (it fails today). In `FeedLikeHeartTests` the white and gold tests stay. The shape test is re-measured with the real render of the bolt: its threshold is set under the measured ratio with a margin, or it becomes a hollow-centre check (the unliked bolt's middle is empty, the liked one's is gold); the measured numbers go in the test's comment. The rule "the state is in the shape" is not dropped.
- **Docs.** New `docs/adr/019-like-bolt.md` (the decision; it replaces the heart part of ADR-017), a note on ADR-017's heart bullet pointing to it, the ADR index row, `ARCHITECTURE.md` (the rail, the double tap, the look and test lines) and `README.md` (the lines that say "ปุ่มหัวใจ"), and the doc comments in the three Swift files.

## Left to the builder

The shape test's threshold or method, the size step, the wording of the ADR and docs, and which UI tests to run (those that tap the like or double-tap, not the whole 49-minute target, unless the owner asks).

## Verification and the way back

The whole unit target, `swift-format lint --strict` on the changed files, `check-layers.sh --strict`, the UI tests that touch the like, and a look on the simulator: the UI-test build (unliked, liked, double tap) and the Production build, view only (the real feed, nothing liked). **Not checked:** a haptic, a real iPhone, VoiceOver by hand, a TestFlight build. Nothing is committed until the owner says so. The way back is `git revert` of the commit, or the three symbol names.
