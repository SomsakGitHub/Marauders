//
//  ProfileView.swift
//  Marauders
//

import PhotosUI
import SwiftUI

struct ProfileView: View {
    @Bindable var viewModel: ProfileViewModel
    let navigation: ProfileNavigation
    /// What the stack has pushed. `ContentView` keeps it, so a profile's Message button can open a conversation here
    /// from the profile sheet too.
    @Binding var path: [ProfileRoute]
    /// A sign out is under way (it first asks the Worker to stop sharing the viewer's location), so a second tap on
    /// the button would start nothing more.
    var isSigningOut = false
    var onSignOut: () -> Void

    @State private var selectedClip: FeedVideo?
    @State private var pendingDeletion: FeedVideo?
    @State private var isEditingHandle = false
    @State private var handleDraft = ""
    @State private var avatarPhotoItem: PhotosPickerItem?

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 2),
        count: 3
    )

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                switch viewModel.state {
                case .idle, .loading:
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let message):
                    errorState(message)
                case .loaded:
                    content
                }
            }
            // The screen a pushed profile pops back to hosts the banner, below the navigation bar, as the follow list does.
            .moderationBanner()
            .confirmationDialog(
                "Delete this clip?",
                isPresented: deletionBinding,
                titleVisibility: .visible,
                presenting: pendingDeletion
            ) { clip in
                Button("Delete", role: .destructive) {
                    Task { await viewModel.delete(clip) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This cannot be undone.")
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: ProfileRoute.self) { route in
                ProfileRouteDestination(route: route, navigation: navigation)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ChatEntryButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Sign Out", action: onSignOut)
                        .disabled(isSigningOut)
                        .accessibilityIdentifier("profile.signOut")
                }
            }
            .alert("Edit handle", isPresented: $isEditingHandle) {
                TextField("@handle", text: $handleDraft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("profile.handleField")
                Button("Save") {
                    Task { await viewModel.updateHandle(handleDraft) }
                }
                .accessibilityIdentifier("profile.handleSave")
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Letters, numbers, dots and underscores.")
            }
            .alert("Couldn't update photo", isPresented: avatarErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.avatarErrorMessage ?? "")
            }
            .alert("Couldn't update handle", isPresented: handleErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.handleErrorMessage ?? "")
            }
            .alert("Couldn't update status", isPresented: readyForSexErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.readyForSexErrorMessage ?? "")
            }
        }
        .accessibilityIdentifier("profile.root")
        .task {
            await viewModel.loadIfNeeded()
        }
        .fullScreenCover(item: $selectedClip) { clip in
            ClipPlayerView(
                clip: clip,
                onClose: { selectedClip = nil },
                onDelete: {
                    selectedClip = nil
                    pendingDeletion = clip
                },
                isSignedIn: navigation.authViewModel.isSignedIn
            )
        }
        .alert("Couldn't delete clip", isPresented: deleteErrorBinding) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.deleteErrorMessage ?? "")
        }
    }

    private var deletionBinding: Binding<Bool> {
        Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        )
    }

    private var deleteErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.deleteErrorMessage != nil },
            set: { if !$0 { viewModel.clearDeleteError() } }
        )
    }

    private var handleErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.handleErrorMessage != nil },
            set: { if !$0 { viewModel.clearHandleError() } }
        )
    }

    private var avatarErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.avatarErrorMessage != nil },
            set: { if !$0 { viewModel.clearAvatarError() } }
        )
    }

    private var readyForSexErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.readyForSexErrorMessage != nil },
            set: { if !$0 { viewModel.clearReadyForSexError() } }
        )
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                if viewModel.clips.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
        }
        .refreshable {
            await viewModel.reload()
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            PhotosPicker(selection: $avatarPhotoItem, matching: .images, photoLibrary: .shared()) {
                AvatarView(url: viewModel.profile?.avatarURL, handle: viewModel.handle, size: 96)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill")
                            .font(.caption)
                            .foregroundStyle(.white)
                            .padding(6)
                            .background(.black.opacity(0.6), in: Circle())
                    }
                    .overlay {
                        if viewModel.isUpdatingAvatar {
                            Circle()
                                .fill(.black.opacity(0.45))
                            ProgressView().tint(.white)
                        }
                    }
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isUpdatingAvatar)
            .accessibilityIdentifier("profile.avatar")
            .accessibilityLabel("Change profile photo")
            .onChange(of: avatarPhotoItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        await viewModel.updateAvatar(rawImageData: data)
                    }
                    avatarPhotoItem = nil
                }
            }

            Button {
                handleDraft = viewModel.handle
                isEditingHandle = true
            } label: {
                HStack(spacing: 6) {
                    Text(viewModel.handle)
                        .font(.title3.weight(.semibold))
                    Image(systemName: "pencil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("profile.handle")

            if let country = viewModel.profile?.country, !country.isEmpty {
                Text("\(Country.flagEmoji(for: country)) \(CountryCatalog.name(for: country))")
                    .font(.headline)
                    .accessibilityIdentifier("profile.country")
            }

            readyForSexSwitch

            HStack(spacing: 24) {
                // This screen is only shown to a signed-in viewer, so the counts always open their lists.
                if let following = viewModel.profile?.followingCount {
                    ProfileCountLink(
                        count: following,
                        label: "Following",
                        route: .followList(handle: viewModel.handle, kind: .following)
                    )
                    .accessibilityIdentifier("profile.followingCount")
                }
                if let followers = viewModel.profile?.followerCount {
                    ProfileCountLink(
                        count: followers,
                        label: "Followers",
                        route: .followList(handle: viewModel.handle, kind: .followers)
                    )
                    .accessibilityIdentifier("profile.followerCount")
                }
                ProfileStat(count: viewModel.profile?.videoCount ?? 0, label: "Clips")
                    .accessibilityIdentifier("profile.clipCount")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    /// "Ready for sex": off until the user turns it on, and then on the profile of everyone who opens it, guests too, which
    /// the line under the switch says. The switch shows the new value at once and waits for the Worker to answer.
    private var readyForSexSwitch: some View {
        VStack(spacing: 4) {
            Toggle(isOn: readyForSexBinding) {
                Text("Ready for sex")
                    .font(.subheadline.weight(.semibold))
            }
            .tint(Color.brandGold)
            .disabled(viewModel.isUpdatingReadyForSex)
            .accessibilityIdentifier("profile.readyForSex")

            Text("Everyone who opens your profile can see this.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 280)
    }

    private var readyForSexBinding: Binding<Bool> {
        Binding(
            get: { viewModel.profile?.readyForSex ?? false },
            set: { isReady in Task { await viewModel.setReadyForSex(isReady) } }
        )
    }

    private var grid: some View {
        LazyVGrid(columns: columns, spacing: 2) {
            ForEach(viewModel.clips) { clip in
                Button {
                    selectedClip = clip
                } label: {
                    ProfileClipThumbnail(clip: clip)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.clip")
                .contextMenu {
                    Button(role: .destructive) {
                        pendingDeletion = clip
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .accessibilityIdentifier("profile.clip.delete")
                }
            }
        }
        .padding(.horizontal, 2)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("No clips yet")
                .font(.headline)
            Text("Clips you upload will show up here.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 40)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button("Try Again") {
                Task { await viewModel.reload() }
            }
            .buttonStyle(.gold)
            .accessibilityIdentifier("profile.retry")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ProfileClipThumbnail: View {
    let clip: FeedVideo

    @State private var thumbnail: UIImage?
    @Environment(\.videoThumbnailLoader) private var installedThumbnailLoader

    private var thumbnails: VideoThumbnailLoader {
        installedValue(installedThumbnailLoader, forKey: "\\.videoThumbnailLoader") { VideoThumbnailLoader() }
    }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Color(white: 0.25)
                        .overlay { ProgressView().tint(.white) }
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: clip.streamURL) {
                thumbnail = await thumbnails.thumbnail(
                    for: clip.streamURL,
                    maxPixelSize: 240
                )
            }
    }
}
