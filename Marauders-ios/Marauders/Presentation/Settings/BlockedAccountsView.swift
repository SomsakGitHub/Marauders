//
//  BlockedAccountsView.swift
//  Marauders
//

import SwiftUI

/// Settings › Account › Blocked accounts: who the viewer has blocked, newest block first, each with an Unblock. It
/// shows what `BlockedAccountsViewModel` says and decides nothing.
struct BlockedAccountsView: View {
    /// Kept for the screen's whole life: the link that opens it builds a new model whenever Settings updates, and a new
    /// one would have forgotten the list and the requests in flight.
    @State private var viewModel: BlockedAccountsViewModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.dismiss) private var dismiss

    init(viewModel: BlockedAccountsViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    var body: some View {
        // The list is always there, so pulling it down asks again in every state; the waiting and the failure are drawn
        // over it, and its rows and footer come once it has loaded.
        List {
            if case .loaded = viewModel.state {
                Section {
                    if viewModel.accounts.isEmpty {
                        Text("You haven't blocked anyone.")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("blockedAccounts.empty")
                    } else {
                        ForEach(viewModel.accounts) { account in
                            row(account)
                        }
                    }
                } footer: {
                    Text(
                        "People you block can't see your clips, comments or location, and you can't see theirs. They aren't told."
                    )
                }
            }
        }
        // A list with no rows is drawn on the plain background; the grouped one it has once it shows rows is set here,
        // so the waiting and the failure are not on a different colour from the list that replaces them.
        .scrollContentBackground(.hidden)
        .background(Color(.systemGroupedBackground))
        // On the list alone: an identifier set over the overlay and the bar below would replace theirs.
        .accessibilityIdentifier("blockedAccounts.root")
        .overlay { stateOverlay }
        .safeAreaInset(edge: .bottom, spacing: 0) { errorBar }
        .navigationTitle("Blocked accounts")
        .navigationBarTitleDisplayMode(.inline)
        .task { await viewModel.loadIfNeeded() }
        .refreshable { await viewModel.reload() }
        .onChange(of: viewModel.errorMessage) { _, message in
            // Focus stays on the button that was tapped, so VoiceOver would otherwise never mention a failed unblock.
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
        .onChange(of: viewModel.viewerIsCurrent, initial: true) { _, isCurrent in
            // The screen stays up when the viewer signs out and the Settings row that opened it goes: closed here, the
            // next viewer finds Settings and not the list of the one before. Also on `initial`: a screen that is built
            // already for a gone viewer asks for nothing, so it would wait for ever; it closes at once instead.
            if !isCurrent { dismiss() }
        }
    }

    private func row(_ account: BlockedAccount) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Side by side, the handle and the button squeeze each other at these sizes until the button's word
                // breaks in the middle and the handle is cut to its first and last letter: stacked, each has the whole
                // width.
                VStack(alignment: .leading, spacing: 10) {
                    person(account)
                    unblockButton(account)
                }
            } else {
                HStack(spacing: 12) {
                    person(account)
                    Spacer(minLength: 8)
                    unblockButton(account)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("blockedAccounts.row")
    }

    /// The avatar and the handle: on one line, with the middle cut out of a handle that is too long, until the text is
    /// so large that what is left would not tell the accounts apart.
    private func person(_ account: BlockedAccount) -> some View {
        HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
            AvatarView(url: account.avatarURL, handle: account.handle, size: 44)
            Text(account.handle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .truncationMode(.middle)
        }
    }

    private func unblockButton(_ account: BlockedAccount) -> some View {
        Button("Unblock") {
            Task { await viewModel.unblock(account) }
        }
        .buttonStyle(.bordered)
        .roundedButtonShape()
        // Never squeezed by a long handle: the handle gives way, not the button.
        .fixedSize(horizontal: true, vertical: false)
        .disabled(viewModel.isUnblocking(account))
        // VoiceOver reads "Unblock, @handle, button": every row's button is the same word otherwise.
        .accessibilityValue(account.handle)
        .accessibilityIdentifier("blockedAccounts.unblock")
    }

    /// What stands in for the list until it has loaded: a spinner while it is asked for, and the failure with a way to
    /// ask again.
    @ViewBuilder
    private var stateOverlay: some View {
        switch viewModel.state {
        case .idle, .loading:
            ProgressView()
                .accessibilityIdentifier("blockedAccounts.loading")
        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                Button("Try Again") {
                    Task { await viewModel.reload() }
                }
                .buttonStyle(.gold)
                .accessibilityIdentifier("blockedAccounts.retry")
            }
        case .loaded:
            EmptyView()
        }
    }

    /// Why the last unblock or refresh failed, pinned under the list so it is seen wherever the list is scrolled to.
    /// The words keep the label colour, which the bar shows better than it shows red text; the icon carries the red.
    @ViewBuilder
    private var errorBar: some View {
        if let message = viewModel.errorMessage {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(message)
                    .accessibilityIdentifier("blockedAccounts.error")
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }
}
