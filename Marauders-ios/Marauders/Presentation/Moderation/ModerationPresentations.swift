//
//  ModerationPresentations.swift
//  Marauders
//

import SwiftUI

extension View {
    /// Everything a screen that offers Report and Block shows when the viewer takes one up: the report sheet for `report`,
    /// the block alert for `block`, and the banner that tells the viewer what was done (`moderationBanner()`). The routes
    /// are the host's, so it can pause what it plays while either is set. It reads `moderationViewModel` from the
    /// environment; without one nothing is shown.
    ///
    /// Inside a navigation stack, apply it to the screen's content, not around the stack, so the banner sits below the
    /// navigation bar.
    ///
    /// `onHidden` hears what a finished report or block took off the screen, for the host's own screen only (a comment
    /// list drops the row, a profile closes). It never writes anything global: the feed, the map's pins, the saved
    /// copy and `BlockedHandles` are already handled by `ModerationViewModel`.
    func moderationPresentations(
        report: Binding<ReportRoute?>,
        block: Binding<BlockRoute?>,
        onHidden: @escaping ([ModerationEffect]) -> Void = { _ in }
    ) -> some View {
        modifier(ModerationPresentations(report: report, block: block, onHidden: onHidden))
    }

    /// The banner that tells the viewer what a report or a block did: a pill at the top of the view, for a few seconds.
    /// A report or a block often closes or pops the screen it was made on, so what the viewer reads is the banner of the
    /// screen they land on, and each screen that can be that screen hosts one. Inside a navigation stack the host is the
    /// screen's own content, below the navigation bar: an overlay around the stack itself is laid out over the bar and
    /// hides its buttons. A screen that a push or a full-screen cover hides shows no copy of it. A sheet leaves the
    /// screen under it in view, though, so that screen's copy can show, dimmed, beside the sheet's own: both read the
    /// same banner, so the viewer still reads one message. It reads `moderationViewModel` from the environment; without
    /// one nothing is shown.
    func moderationBanner() -> some View {
        modifier(ModerationBanner())
    }
}

extension Array where Element == ModerationEffect {
    /// Whether one of the effects takes `handle`'s account off the screen. Handles are compared the way the Worker stores
    /// them (`UserHandle.normalized`), so `@Alice` and `alice` are one account.
    func hides(account handle: String) -> Bool {
        let account = UserHandle.normalized(handle)
        return contains { effect in
            guard case .account(let hidden) = effect else { return false }
            return UserHandle.normalized(hidden) == account
        }
    }
}

extension FeedVideo {
    /// The account that owns the clip, for the Block item and the "Also block" switch: its author, when the Worker said
    /// whether the viewer follows them (`authorFollowedByViewer`), which it does only for a clip with an owner account.
    /// A clip without one offers Report and no Block.
    var ownerHandle: String? {
        authorFollowedByViewer != nil ? authorName : nil
    }
}

private struct ModerationPresentations: ViewModifier {
    @Binding var report: ReportRoute?
    @Binding var block: BlockRoute?
    let onHidden: ([ModerationEffect]) -> Void
    @Environment(\.moderationViewModel) private var moderation

    func body(content: Content) -> some View {
        content
            .sheet(item: reportToPresent) { route in
                if let moderation {
                    ReportSheet(
                        viewModel: moderation.makeReportViewModel(for: route),
                        onCancel: { report = nil },
                        onFinished: { outcome in
                            report = nil
                            onHidden(outcome.effects)
                        }
                    )
                }
            }
            .alert(
                Text("Block \(block?.handle ?? "")?"),
                isPresented: isAskingToBlock,
                presenting: block
            ) { route in
                Button("Block", role: .destructive) {
                    Task { await blockAccount(route) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("They won't see your clips, comments or location, and you won't see theirs. They won't be told.")
            }
            .moderationBanner()
    }

    /// The report to show: none without the model that sends it.
    private var reportToPresent: Binding<ReportRoute?> {
        Binding(get: { moderation == nil ? nil : report }, set: { report = $0 })
    }

    private var isAskingToBlock: Binding<Bool> {
        Binding(
            get: { moderation != nil && block != nil },
            set: { if !$0 { block = nil } }
        )
    }

    /// Blocks the account the alert asked about. A request that failed has said so in the banner, and a block that was
    /// dropped (the viewer signed out meanwhile) says nothing: either way there is nothing to hand the host.
    private func blockAccount(_ route: BlockRoute) async {
        guard let outcome = await moderation?.block(handle: route.handle) else { return }
        onHidden(outcome.effects)
    }
}

/// The pill at the top of its view that says what a report or a block did. It never takes a tap.
///
/// It is its own pill, not the map's `floatingStatusPill()`: that is a system material, which follows the colour scheme,
/// and a banner shows over a black clip, a white sheet and a white list alike. White text on black at 75% reads on all of
/// them: over white the pill is a dark grey, over black it is nearly black.
private struct ModerationBanner: ViewModifier {
    @Environment(\.moderationViewModel) private var moderation

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                ZStack {
                    if let banner = moderation?.banner {
                        Text(banner)
                            // The font and the padding of `floatingStatusPill()`; a banner that wraps stays centred.
                            .font(.subheadline.weight(.medium))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .padding(.top, 8)
                            .padding(.horizontal, 16)
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("moderation.banner")
                            .transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: moderation?.banner)
            }
    }
}
