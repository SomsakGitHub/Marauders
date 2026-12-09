//
//  FeedClipActionRail.swift
//  Marauders
//

import SwiftUI

/// Right-edge action rail for the current clip (TikTok-style). It hosts the like and comments buttons, the audio choice
/// and More (report the clip, or block its author), together in one Liquid Glass capsule, and under it the creator's
/// avatar, which opens their public profile when tapped and carries a "+" to follow them.
struct FeedClipActionRail: View {
    let clip: FeedVideo
    /// Called with the language the viewer picked to hear the clip in.
    var onChooseAIAudio: ((ListeningLanguage) -> Void)? = nil
    var onAuthorTap: ((String) -> Void)?

    var canChooseAudio = true
    var onRequireSignIn: (() -> Void)? = nil
    var onAudioSelectionChanged: (Bool) -> Void = { _ in }
    /// Set only while an AI dubbed track is playing for this clip; the dialog then offers to report it.
    /// The feed itself plays the original audio, so it leaves this nil.
    var onReportAudio: (() -> Void)? = nil
    /// Whether the rail has the Choose audio button. Off, it has none, whatever the clip says about dubbing.
    var showsChooseAudio = true
    /// Opens the clip's comments. Without it the rail has no comments button.
    var onOpenComments: (() -> Void)? = nil
    /// How many comments the clip has, shown under the comments button; without it the button says "Comments".
    var commentCount: Int? = nil
    /// What the viewer sees on the like button. Without it, or without `onToggleLike`, the rail has no like button.
    var like: ClipLikeState? = nil
    var onToggleLike: (() -> Void)? = nil
    /// Goes up each time the viewer likes the clip, from the heart or a double tap: the heart bounces then.
    var likePops = 0
    /// Whether the viewer follows the clip's author. Without it, or without `onFollowAuthor`, the avatar has no "+": the
    /// clip is the viewer's own, or the feed comes from a Worker that predates follows.
    var followsAuthor: Bool? = nil
    var onFollowAuthor: (() -> Void)? = nil
    /// Opens the report sheet for the clip. Without it the rail has no More control: the clip is the viewer's own, or
    /// the feed has More hidden.
    var onReportClip: (() -> Void)? = nil
    /// Asks to block the clip's author, through an alert. Without it More offers Report only: the clip has no owner
    /// account.
    var onBlockAuthor: (() -> Void)? = nil
    /// A guest's tap on More goes to `onRequireSignIn` instead of opening the menu.
    var isSignedIn = true

    /// The author the viewer has just followed from here: their "+" turns into a tick for a moment, then goes.
    @State private var justFollowed: String?
    private static let followDotSize: CGFloat = 22
    /// Room around the dot that still counts as a tap on it.
    private static let followHitPadding: CGFloat = 8

    /// The rail is icons with a short label, so, like the tab bar, it stops growing at the largest size that is not an
    /// accessibility size; a long press shows a button at full size in the Large Content Viewer. The cap is on each
    /// button's label, not on the whole rail: the language sheet hangs off the audio button and would inherit it.
    private static let largestRailSize = DynamicTypeSize.xxxLarge

    @State private var choosingAudio = false
    @State private var showingLanguagePicker = false
    @Environment(\.listeningLanguageStore) private var installedListening
    @Environment(\.listeningLanguagePicker) private var installedLanguagePicker

    private var listening: ListeningLanguageStore {
        installedValue(installedListening, forKey: "\\.listeningLanguageStore") { .standalone() }
    }

    private var languagePicker: ListeningLanguagePickerViewModel {
        installedValue(installedLanguagePicker, forKey: "\\.listeningLanguagePicker") {
            ListeningLanguagePickerViewModel(store: .standalone())
        }
    }

    var body: some View {
        VStack(spacing: 20) {
            actionCapsule
            avatarWithFollow
        }
        .padding(.trailing, 16)
        .padding(.bottom, 28)
        // The "+" turning into a tick is felt as well as seen.
        .sensoryFeedback(.success, trigger: justFollowed) { _, followed in followed != nil }
        .onChange(of: FollowBadgeKey(handle: clip.authorName, following: followsAuthor)) { old, new in
            // Only a follow of the author already on screen: a swipe to someone the viewer follows shows no tick.
            guard let handle = new.handle, old.handle == handle, old.following == false, new.following == true else {
                return
            }
            withAnimation(.snappy) { justFollowed = handle }
            Task {
                try? await Task.sleep(for: .seconds(1))
                withAnimation(.snappy) { if justFollowed == handle { justFollowed = nil } }
            }
        }
    }

    /// Whether the rail has a button above the avatar. Keep it in step with the buttons in `actions`.
    private var hasActions: Bool {
        (like != nil && onToggleLike != nil) || onOpenComments != nil
            || (showsChooseAudio && onChooseAIAudio != nil && listening.offersDubbing(for: clip))
            || onReportClip != nil
    }

    /// The buttons in one Liquid Glass capsule, drawn only when there is a button to hold. The avatar stays outside it:
    /// the "+" hangs over the avatar's lower edge.
    @ViewBuilder
    private var actionCapsule: some View {
        if hasActions {
            actions
                .padding(.vertical, 16)
                .padding(.horizontal, 10)
                .glassEffect(.overVideo, in: Capsule())
        }
    }

    private var actions: some View {
        VStack(spacing: 20) {
            if let like, let onToggleLike {
                Button(action: onToggleLike) {
                    VStack(spacing: 4) {
                        // An outline in white until the viewer likes the clip, then a filled gold heart.
                        FeedLikeHeart(liked: like.liked)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                            .symbolEffect(.bounce, value: likePops)
                            .animation(.snappy, value: like.liked)
                        Text(like.count.formatted(.number.notation(.compactName))).font(.caption)
                            // The digits roll up or down when the count changes, and do not swap.
                            .contentTransition(.numericText(value: Double(like.count)))
                            .animation(.snappy, value: like.count)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    }
                    .foregroundStyle(.white)
                    .dynamicTypeSize(...Self.largestRailSize)
                }
                .accessibilityIdentifier("feed.like")
                .accessibilityLabel(like.liked ? Text("Unlike") : Text("Like"))
                .accessibilityValue(like.count.formatted())
                .accessibilityShowsLargeContentViewer {
                    Label {
                        like.liked ? Text("Unlike") : Text("Like")
                    } icon: {
                        Image(systemName: "heart.fill")
                    }
                }
            }

            if let onOpenComments {
                Button(action: onOpenComments) {
                    VStack(spacing: 4) {
                        Image(systemName: "bubble.right").font(.title2)
                        if let commentCount {
                            Text(commentCount.formatted(.number.notation(.compactName))).font(.caption)
                                .contentTransition(.numericText(value: Double(commentCount)))
                                .animation(.snappy, value: commentCount)
                                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        } else {
                            Text("Comments").font(.caption)
                                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        }
                    }
                    .foregroundStyle(.white)
                    .dynamicTypeSize(...Self.largestRailSize)
                }
                .accessibilityIdentifier("feed.comments")
                .accessibilityLabel(Text("Comments"))
                .accessibilityValue(commentCount?.formatted() ?? "")
                .accessibilityShowsLargeContentViewer {
                    Label("Comments", systemImage: "bubble.right")
                }
            }

            if showsChooseAudio, let onChooseAIAudio, listening.offersDubbing(for: clip) {
                Button {
                    onAudioSelectionChanged(true)
                    if canChooseAudio { choosingAudio = true } else { onRequireSignIn?() }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "waveform").font(.title2)
                        Text("Choose audio").font(.caption)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    }
                    .foregroundStyle(.white)
                    .dynamicTypeSize(...Self.largestRailSize)
                }
                .accessibilityIdentifier("feed.chooseAudio")
                .accessibilityShowsLargeContentViewer {
                    Label("Choose audio", systemImage: "waveform")
                }
                .onChange(of: choosingAudio) { _, open in
                    // The language sheet keeps the feed paused, so it reports the close itself.
                    if !open, !showingLanguagePicker { onAudioSelectionChanged(false) }
                }
                .onChange(of: showingLanguagePicker) { _, open in
                    if !open { onAudioSelectionChanged(false) }
                }
                .confirmationDialog(
                    "Choose audio for this clip", isPresented: $choosingAudio, titleVisibility: .visible
                ) {
                    // No "Original audio" button: the feed always plays it, so the button would do nothing.
                    // The full-screen player, where an AI track can be playing, has one.
                    ForEach(listening.targets(for: clip)) { target in
                        Button("Listen in \(target.sentenceName()) (AI)") { onChooseAIAudio(target) }
                    }
                    if let onReportAudio {
                        Button("Report this audio", role: .destructive) { onReportAudio() }
                    }
                    Button("Change listening language…") { showingLanguagePicker = true }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("AI dubbing is created on your iPhone and saved so other viewers can reuse it.")
                }
                .sheet(isPresented: $showingLanguagePicker) {
                    NavigationStack {
                        ListeningLanguagePickerView(viewModel: languagePicker) {
                            showingLanguagePicker = false
                            // Choosing a language starts dubbing in it, unless it is the clip's own.
                            if let chosen = listening.targets(for: clip).first { onChooseAIAudio(chosen) }
                        }
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close") { showingLanguagePicker = false }
                            }
                        }
                    }
                }
            }

            if let onReportClip {
                ModerationMenu(
                    reportTitle: LocalizedStringKey("Report this clip"),
                    blockHandle: onBlockAuthor == nil ? nil : clip.ownerHandle,
                    isSignedIn: isSignedIn,
                    onRequireSignIn: { onRequireSignIn?() },
                    onReport: onReportClip,
                    onBlock: { onBlockAuthor?() }
                ) {
                    VStack(spacing: 4) {
                        Image(systemName: "ellipsis").font(.title2)
                        Text("More").font(.caption)
                            .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    }
                    .foregroundStyle(.white)
                    .dynamicTypeSize(...Self.largestRailSize)
                }
                .accessibilityIdentifier("feed.more")
                .accessibilityLabel(Text("More"))
                .accessibilityShowsLargeContentViewer {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
    }

    /// The creator's avatar, which opens their profile, with the "+" that follows them.
    @ViewBuilder
    private var avatarWithFollow: some View {
        if let handle = clip.authorName {
            Button {
                onAuthorTap?(handle)
            } label: {
                AvatarView(url: clip.authorAvatarURL, handle: handle, size: 48)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("feed.avatar")
            .accessibilityLabel("Open \(handle) profile")
            .accessibilityShowsLargeContentViewer {
                Label("Open \(handle) profile", systemImage: "person.crop.circle")
            }
            // Half over the avatar's lower edge, as on TikTok.
            .overlay(alignment: .bottom) {
                followBadge(for: handle)
                    .offset(y: Self.followDotSize / 2 + Self.followHitPadding)
            }
        }
    }

    private struct FollowBadgeKey: Equatable {
        let handle: String?
        let following: Bool?
    }

    /// The extra room to tap goes to the sides and below the dot only: above it is the avatar, whose tap opens the profile.
    @ViewBuilder
    private func followBadge(for handle: String) -> some View {
        if justFollowed == handle, followsAuthor == true {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(Color.onBrandGold)
                .frame(width: Self.followDotSize, height: Self.followDotSize)
                .background(Color.brandGold, in: Circle())
                .padding([.horizontal, .bottom], Self.followHitPadding)
                .transition(.scale.combined(with: .opacity))
                // A tap on the tick is a tap on the avatar under it.
                .allowsHitTesting(false)
                .accessibilityLabel(Text("Following"))
                .accessibilityIdentifier("feed.followed")
        } else if followsAuthor == false, let onFollowAuthor {
            Button(action: onFollowAuthor) {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color.onBrandGold)
                    .frame(width: Self.followDotSize, height: Self.followDotSize)
                    .background(Color.brandGold, in: Circle())
                    // Keeps the gold dot apart from the gold ring of the avatar it sits on.
                    .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                    .padding([.horizontal, .bottom], Self.followHitPadding)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .transition(.scale.combined(with: .opacity))
            .accessibilityIdentifier("feed.follow")
            .accessibilityLabel(Text("Follow \(handle)"))
        }
    }
}
