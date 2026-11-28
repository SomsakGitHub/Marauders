//
//  ModerationPresentations.swift
//  Marauders
//

import SwiftUI

extension View {
    /// Everything a screen that offers Report and Block shows when the viewer takes one up: the report sheet for `report`,
    /// the block alert for `block`, and the banner that tells the viewer what was done. The routes are the host's, so it
    /// can pause what it plays while either is set. It reads `moderationViewModel` from the environment; without one
    /// nothing is shown.
    ///
    /// The banner belongs to a container, not to a screen: a tab's root or a navigation stack, or a sheet or cover of
    /// its own. A screen's banner leaves with the screen, and a report or a block often takes the screen with it. So a
    /// screen that lives inside a container which hosts `moderationBanner()` passes `showsBanner: false`, and the
    /// container's is the only one.
    ///
    /// `onHidden` hears what a finished report or block took off the screen, for the host's own screen only (a comment
    /// list drops the row, a profile closes). It never writes anything global: the feed, the map's pins, the saved
    /// copy and `BlockedHandles` are already handled by `ModerationViewModel`.
    func moderationPresentations(
        report: Binding<ReportRoute?>,
        block: Binding<BlockRoute?>,
        onHidden: @escaping ([ModerationEffect]) -> Void = { _ in },
        showsBanner: Bool = true
    ) -> some View {
        modifier(ModerationPresentations(report: report, block: block, onHidden: onHidden, showsBanner: showsBanner))
    }

    /// The banner that tells the viewer what a report or a block did, over the top of the view it is applied to. Host
    /// it once per container (a tab's root, a navigation stack), as the outermost modifier, so it stays up while a
    /// screen inside the container closes. It reads `moderationViewModel` from the environment, which clears the text
    /// after a few seconds; without one nothing is shown.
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
    /// Constant for a host, so the view's identity never changes under it.
    let showsBanner: Bool
    @Environment(\.moderationViewModel) private var moderation

    @ViewBuilder
    func body(content: Content) -> some View {
        let presenting =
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
        if showsBanner {
            presenting.moderationBanner()
        } else {
            presenting
        }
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

/// The pill at the top of its container that says what a report or a block did. It never takes a tap.
private struct ModerationBanner: ViewModifier {
    @Environment(\.moderationViewModel) private var moderation

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                ZStack {
                    if let banner = moderation?.banner {
                        Text(banner)
                            .floatingStatusPill()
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
