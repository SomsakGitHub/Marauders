//
//  PhotoPostViewer.swift
//  Marauders
//

import CoreLocation
import SwiftUI

/// Shows a photo post full-screen: its photos as a slideshow on black, with the clip player's bars over them. A photo
/// post offers no audio, so there is no audio button, no status line and no caption. `ClipPlayerView` shows it in
/// place of the video player for a photo post.
struct PhotoPostViewer: View {
    let clip: FeedVideo
    var userCoordinate: CLLocationCoordinate2D?
    let onClose: () -> Void
    var onOpenInFeed: (() -> Void)?
    /// When set, the author's handle opens their profile.
    var onOpenAuthor: ((String) -> Void)?
    var onDelete: (() -> Void)?
    /// Whether the viewer is signed in: a guest's tap on the "…" never opens its menu, and nothing is sent.
    let isSignedIn: Bool
    /// When set, another person's post has a "…" beside Close, with Report and, for a post with an owner account, Block.
    /// It hears what a finished report or block took off the screen, and the viewer closes right after.
    var onHidden: (([ModerationEffect]) -> Void)?
    /// What a guest's tap on the "…" does instead of opening its menu, such as asking them to sign in.
    var onRequireSignIn: (() -> Void)?

    /// The report sheet and the block alert of the "…".
    /// How much of the space under the top bar the bottom bar may take when it has to scroll: the rest stays photo,
    /// which a swipe reaches.
    private static let scrollingBarShare: CGFloat = 0.6

    /// The least black kept between the page dots and the bottom bar's last button (more at the smaller text sizes,
    /// where the dots' row is lower).
    private static let dotsClearance: CGFloat = 16

    @State private var reportRoute: ReportRoute?
    @State private var blockRoute: BlockRoute?
    @Environment(\.videoThumbnailLoader) private var installedThumbnailLoader

    private var photoLoader: VideoThumbnailLoader {
        installedValue(installedThumbnailLoader, forKey: "\\.videoThumbnailLoader") { VideoThumbnailLoader() }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            PhotoSlideshowView(photoURLs: clip.photoURLs ?? [], loader: photoLoader)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                // As in the clip player: the bar sits at the bottom of the screen, and scrolls when its lines need more
                // room than is left (the largest text sizes). Unlike the clip player, the scrolling bar is bounded and
                // anchored at the bottom: a scroll view takes every touch in its frame, so one that filled the space
                // under the top bar would keep every swipe from the photos under it. The spacer above takes no touches.
                ViewThatFits(in: .vertical) {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        bottomBar
                    }
                    GeometryReader { proxy in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            ScrollView { bottomBar }
                                .frame(height: proxy.size.height * Self.scrollingBarShare)
                        }
                    }
                }
            }
        }
        // A finished report or block took the post, or its author, off the screen: the screen that opened the viewer
        // hears what, and the viewer closes.
        .moderationPresentations(
            report: $reportRoute, block: $blockRoute,
            onHidden: { effects in
                onHidden?(effects)
                onClose()
            }
        )
    }

    // The bars below mirror `ClipPlayerContent.topBar` and `bottomBar` in ClipPlayerView.swift (copied, not shared):
    // the video player is left untouched by the photo viewer, which is worth a copy. A change to either bar there
    // belongs here too, minus the audio, the status line and the caption.
    private var topBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let authorName = clip.authorName {
                    if let onOpenAuthor {
                        Button {
                            onOpenAuthor(authorName)
                        } label: {
                            Text(authorName)
                                .font(.headline)
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("clip.author")
                    } else {
                        Text(authorName)
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                }
                if let country = clip.country {
                    Text("\(Country.flagEmoji(for: country)) \(CountryCatalog.name(for: country))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                }
            }
            // Takes every line it needs, like the buttons below: with the bar below no longer giving way, the stack
            // handed this one half of what was left and cut the handle ("@marau…") where it used to wrap.
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .accessibilityLabel("Delete clip")
                .accessibilityIdentifier("clip.delete")
            }
            if onHidden != nil, clip.postedByViewer != true {
                moreMenu
            }
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(.black.opacity(0.4), in: Circle())
            }
            .accessibilityLabel("Close photos")
            .accessibilityIdentifier("clip.closeVideo")
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 16)
        .background(alignment: .top) {
            // Keeps the white handle readable over a bright photo and gives it room below the top edge.
            LinearGradient(colors: [.black.opacity(0.5), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    /// "…" beside Close: Report this clip and, when the post has an owner account, Block its author. A guest's tap asks
    /// them to sign in instead.
    private var moreMenu: some View {
        ModerationMenu(
            reportTitle: LocalizedStringKey("Report this clip"),
            blockHandle: clip.ownerHandle,
            isSignedIn: isSignedIn,
            onRequireSignIn: { onRequireSignIn?() },
            onReport: openReport,
            onBlock: openBlock
        ) {
            Image(systemName: "ellipsis")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(.black.opacity(0.4), in: Circle())
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("clip.more")
    }

    private func openReport() {
        guard reportRoute == nil, blockRoute == nil else { return }
        reportRoute = ReportRoute(target: .clip(clip.id), ownerHandle: clip.ownerHandle)
    }

    private func openBlock() {
        guard reportRoute == nil, blockRoute == nil, let handle = clip.ownerHandle else { return }
        blockRoute = BlockRoute(handle: handle)
    }

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let userCoordinate,
                let meters = MapClipProximity.distanceMeters(from: userCoordinate, to: clip)
            {
                Text(MapClipProximity.formattedDistance(meters))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityIdentifier("clip.distance")
            }
            if let coordinate = clip.mapCoordinate,
                let mapsURL = URL(
                    string:
                        "https://www.google.com/maps/search/?api=1&query=\(coordinate.latitude),\(coordinate.longitude)"
                )
            {
                Link(destination: mapsURL) {
                    Label("Open in Google Maps", systemImage: "map")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white.opacity(0.2))
                .roundedButtonShape()
                .foregroundStyle(.white)
                .accessibilityIdentifier("clip.openGoogleMaps")
            }
            if let onOpenInFeed {
                Button(action: onOpenInFeed) {
                    Label("Play in Feed", systemImage: "list.bullet.rectangle")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.gold)
                .accessibilityIdentifier("clip.playInFeed")
            }
        }
        .padding(.horizontal, 20)
        // The slideshow's page dots sit just above the home indicator, where this bar's last button would end: with two
        // or more photos (the only time there are dots) the bar ends above the dots' space and a clearance, so no
        // button covers them, whichever buttons the bar has.
        .padding(
            .bottom,
            (clip.photoURLs?.count ?? 0) >= 2 ? FeedPhotoPageView.dotsSpaceAboveSafeArea + Self.dotsClearance : 24
        )
        .background(
            LinearGradient(
                colors: [.black.opacity(0.0), .black.opacity(0.55)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
    }
}
