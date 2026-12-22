# Architecture Decision Records (ADR)

Short, durable notes on **why** we chose a design—not only what the code does.

| ADR | Title |
|-----|--------|
| [001](001-feed-playback-dual-player.md) | Vertical feed: UIKit paging + dual `AVPlayer` |
| [002](002-ios-concurrency.md) | Swift 6: MainActor UI, `actor` media prep, `Sendable` API |
| [003](003-mvvm-clean-architecture.md) | MVVM + Clean Architecture folder layers |
| [004](004-single-app-target.md) | Single app target (no SPM split yet) |
| [005](005-coordinator-router.md) | Coordinator + Router for tab flows |
| [006](006-feed-get-retry.md) | Retry transient failures on GET feed only |
| [007](007-token-refresh.md) | Rotating refresh tokens and a refresh under every 401 |
| [008](008-background-upload.md) | A background upload session, and an idempotency key for the clip |
| [009](009-session-core-package.md) | The session core as a local Swift package |
| [010](010-environments.md) | Environments: scripts that name their target, one backend for now, staging ready |
| [011](011-account-deletion.md) | Account deletion: Apple first, then the files, then the rows |
| [012](012-force-update.md) | Force update: a minimum build read from Firebase Remote Config |
| [013](013-report-and-block.md) | Report and block: hide for the reporter, act by script, deny the Apple ID |
| [014](014-chat-with-translation.md) | Chat between people who follow each other: REST and polling, each reader's iPhone translates |
| [015](015-chat-voice-messages.md) | Voice messages in chat: the sender's iPhone writes the words down, the listener's iPhone translates and speaks them |
| [016](016-luxury-theme.md) | A luxury look: black and one champagne gold, always dark |
| [017](017-luxury-with-instagram.md) | Luxury with a little Instagram: gold story rings, an outline heart, rounded buttons, a grey Following and outline tab icons |
| [018](018-liquid-glass.md) | A more modern look: Liquid Glass on what floats, rolling digits and soft haptics |
| [019](019-like-bolt.md) | The like is a gold lightning bolt: an outline until liked, then solid gold |
| [020](020-photo-posts.md) | Photo posts: several photos in one post, one row, one request |
| [021](021-caption-translation.md) | Captions are translated on each viewer's iPhone, into the Listening language |
| [022](022-ranked-feed.md) | The feed is a weighted shuffle fixed for one launch: new, liked and followed posts come first more often |
| [023](023-launch-location-gate.md) | The app asks for location at launch and blocks until it is allowed; the feed leads with the most liked posts near the viewer |
| [024](024-nearest-first-feed.md) | With a position the feed is nearest first, and the liked posts within 5, 10 and 20 km lead it |
| [025](025-follow-push-notifications.md) | A push notification tells a person when someone follows them: sent straight to APNs from the Worker, at most once a day per pair |
| [026](026-admin-map.md) | An admin can see, on the Map, everyone who shares their location and accepted that Marauders admins see it |

System overview: [ARCHITECTURE.md](../../ARCHITECTURE.md)
