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
            .alert("Couldn't update sex", isPresented: sexErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(viewModel.sexErrorMessage ?? "")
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

    private var sexErrorBinding: Binding<Bool> {
        Binding(
            get: { viewModel.sexErrorMessage != nil },
            set: { if !$0 { viewModel.clearSexError() } }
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

            sexMenu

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

    /// The sex: a menu of Male, Female and Other, a tick on the current one, and while there is one "Prefer not to
    /// say", which takes it off. It is empty until the user picks, and then on the profile of everyone who opens it,
    /// guests too, which the line under it says. A pick shows at once and the menu waits, off, for the Worker.
    private var sexMenu: some View {
        VStack(spacing: 4) {
            Menu {
                ForEach(ProfileSex.allCases, id: \.self) { sex in
                    Button {
                        Task { await viewModel.setSex(sex) }
                    } label: {
                        if sex == viewModel.profile?.sex {
                            Label(sex.title, systemImage: "checkmark")
                        } else {
                            Text(sex.title)
                        }
                    }
                    .accessibilityIdentifier("profile.sex.\(sex.rawValue)")
                }
                if viewModel.profile?.sex != nil {
                    Button("Prefer not to say") {
                        Task { await viewModel.setSex(nil) }
                    }
                    .accessibilityIdentifier("profile.sex.clear")
                }
            } label: {
                sexChip
            }
            .disabled(viewModel.isUpdatingSex)
            .accessibilityLabel("Sex")
            .accessibilityValue(sexValue)
            .accessibilityIdentifier("profile.sex")

            Text("Everyone who opens your profile can see your sex.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 280)
    }

    /// What the menu shows: "Add sex" while there is none, the choice once there is, and a chevron. A menu's label is
    /// measured on one line and cannot grow taller afterwards, so at the largest text sizes the text shrinks to fit the
    /// chip instead of wrapping out of it.
    private var sexChip: some View {
        HStack(spacing: 6) {
            sexTitle
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Image(systemName: "chevron.down")
                .font(.caption)
                .accessibilityHidden(true)
        }
        .font(.subheadline.weight(.semibold))
        // The vertical padding keeps the marks above Thai letters inside the chip at the largest text sizes.
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var sexTitle: Text {
        if let sex = viewModel.profile?.sex { Text(sex.title) } else { Text("Add sex") }
    }

    /// What the menu says to VoiceOver after its name: the choice, or "Not set".
    private var sexValue: Text {
        if let sex = viewModel.profile?.sex { Text(sex.title) } else { Text("Not set") }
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
                thumbnail = await thumbnails.thumbnail(of: clip, maxPixelSize: 240)
            }
    }
}
