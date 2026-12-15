//
//  ProfileViewModel.swift
//  Marauders
//

import Foundation
import Observation

@MainActor
@Observable
final class ProfileViewModel {
    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    private(set) var state: LoadState = .idle
    private(set) var profile: UserProfile?
    private(set) var deleteErrorMessage: String?
    private(set) var handleErrorMessage: String?
    private(set) var avatarErrorMessage: String?
    private(set) var isUpdatingAvatar = false
    private(set) var readyForSexErrorMessage: String?
    /// A save of the "ready for sex" status is out: its switch stays off until it answers.
    private(set) var isUpdatingReadyForSex = false
    private(set) var sexErrorMessage: String?
    /// A save of the sex is out: its menu stays off until it answers.
    private(set) var isUpdatingSex = false

    /// Bumped whenever the session ends, so a request that was still out then can tell its answer is stale.
    private var sessionGeneration = 0
    /// How many accounts the viewer follows, from the latest follow or unfollow the Worker answered, and how many such
    /// answers came in: a load that was out while one did brings an older count than this.
    private var followingCountFromFollows: Int?
    private var followingCountChanges = 0

    /// Called with (oldHandle, newHandle) after a @handle change succeeds, so other tabs can update.
    var onHandleChanged: ((_ oldHandle: String, _ newHandle: String) -> Void)?
    /// Called with (newAvatarURL, handle) after a successful avatar change.
    var onAvatarChanged: ((_ avatarURL: URL, _ handle: String) -> Void)?
    /// Called with the clip's ID after the server deleted it, so the feed and the map stop showing it.
    var onClipDeleted: ((_ clipID: UUID) -> Void)?

    private let loadProfile: LoadUserProfileUseCase
    private let deleteClip: DeleteUserClipUseCase
    private let changeHandle: UpdateUserHandleUseCase
    private let changeAvatar: UpdateAvatarUseCase
    private let changeReadyForSex: SetReadyForSexUseCase
    private let changeSex: SetSexUseCase

    init(
        loadProfile: LoadUserProfileUseCase,
        deleteClip: DeleteUserClipUseCase,
        updateHandle: UpdateUserHandleUseCase,
        updateAvatar: UpdateAvatarUseCase,
        setReadyForSex: SetReadyForSexUseCase,
        setSex: SetSexUseCase
    ) {
        self.loadProfile = loadProfile
        self.deleteClip = deleteClip
        self.changeHandle = updateHandle
        self.changeAvatar = updateAvatar
        self.changeReadyForSex = setReadyForSex
        self.changeSex = setSex
    }

    var clips: [FeedVideo] {
        profile?.videos ?? []
    }

    var handle: String {
        profile?.handle ?? "@marauders"
    }

    func clearDeleteError() {
        deleteErrorMessage = nil
    }

    func clearHandleError() {
        handleErrorMessage = nil
    }

    func clearAvatarError() {
        avatarErrorMessage = nil
    }

    func clearReadyForSexError() {
        readyForSexErrorMessage = nil
    }

    func clearSexError() {
        sexErrorMessage = nil
    }

    func loadIfNeeded() async {
        guard state == .idle else { return }
        await reload()
    }

    func reload() async {
        let generation = sessionGeneration
        let changes = followingCountChanges
        state = .loading
        do {
            var loaded = try await loadProfile.execute()
            guard generation == sessionGeneration else { return }
            if changes != followingCountChanges, let count = followingCountFromFollows {
                loaded = Self.profile(loaded, followingCount: count)
            }
            profile = loaded
            state = .loaded
        } catch {
            guard generation == sessionGeneration else { return }
            state = .failed(Self.userFacingMessage(for: error))
            AppLog.warning("profile", "load failed: \(error.localizedDescription)")
        }
    }

    /// Shows how many accounts the viewer follows after a follow or an unfollow, without a reload.
    func applyFollowingCount(_ count: Int) {
        followingCountChanges += 1
        followingCountFromFollows = count
        guard let current = profile else { return }
        profile = Self.profile(current, followingCount: count)
    }

    private static func profile(_ profile: UserProfile, followingCount: Int) -> UserProfile {
        UserProfile(
            handle: profile.handle,
            country: profile.country,
            avatarURL: profile.avatarURL,
            latitude: profile.latitude,
            longitude: profile.longitude,
            videoCount: profile.videoCount,
            videos: profile.videos,
            followerCount: profile.followerCount,
            followingCount: followingCount,
            readyForSex: profile.readyForSex,
            sex: profile.sex
        )
    }

    private static func profile(_ profile: UserProfile, readyForSex: Bool) -> UserProfile {
        UserProfile(
            handle: profile.handle,
            country: profile.country,
            avatarURL: profile.avatarURL,
            latitude: profile.latitude,
            longitude: profile.longitude,
            videoCount: profile.videoCount,
            videos: profile.videos,
            followerCount: profile.followerCount,
            followingCount: profile.followingCount,
            readyForSex: readyForSex,
            sex: profile.sex
        )
    }

    private static func profile(_ profile: UserProfile, sex: ProfileSex?) -> UserProfile {
        UserProfile(
            handle: profile.handle,
            country: profile.country,
            avatarURL: profile.avatarURL,
            latitude: profile.latitude,
            longitude: profile.longitude,
            videoCount: profile.videoCount,
            videos: profile.videos,
            followerCount: profile.followerCount,
            followingCount: profile.followingCount,
            readyForSex: profile.readyForSex,
            sex: sex
        )
    }

    /// Forgets what the ended session loaded, so the next sign-in fetches its own profile, and drops the answer of
    /// any request that was still out.
    func resetForSessionChange() {
        sessionGeneration += 1
        followingCountFromFollows = nil
        profile = nil
        state = .idle
        deleteErrorMessage = nil
        handleErrorMessage = nil
        avatarErrorMessage = nil
        isUpdatingAvatar = false
        readyForSexErrorMessage = nil
        isUpdatingReadyForSex = false
        sexErrorMessage = nil
        isUpdatingSex = false
    }

    private static func userFacingMessage(for error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return String(localized: "Could not load your profile.")
    }

    /// Saves a new @handle; returns true on success.
    @discardableResult
    func updateHandle(_ newHandle: String) async -> Bool {
        let generation = sessionGeneration
        let previousHandle = profile?.handle
        do {
            let saved = try await changeHandle.execute(newHandle)
            guard generation == sessionGeneration else { return true }
            if let current = profile {
                profile = UserProfile(
                    handle: saved,
                    country: current.country,
                    avatarURL: current.avatarURL,
                    latitude: current.latitude,
                    longitude: current.longitude,
                    videoCount: current.videoCount,
                    videos: current.videos,
                    followerCount: current.followerCount,
                    followingCount: current.followingCount,
                    readyForSex: current.readyForSex,
                    sex: current.sex
                )
            }
            handleErrorMessage = nil
            onHandleChanged?(previousHandle ?? "", saved)
            return true
        } catch {
            guard generation == sessionGeneration else { return false }
            handleErrorMessage = Self.userFacingMessage(for: error)
            AppLog.warning("profile", "handle update failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Uploads a new avatar from raw picked image data; returns true on success.
    @discardableResult
    func updateAvatar(rawImageData: Data) async -> Bool {
        guard !isUpdatingAvatar else { return false }
        let generation = sessionGeneration
        isUpdatingAvatar = true
        avatarErrorMessage = nil
        defer { isUpdatingAvatar = false }

        do {
            let url = try await changeAvatar.execute(rawImageData: rawImageData)
            guard generation == sessionGeneration else { return true }
            if let current = profile {
                profile = UserProfile(
                    handle: current.handle,
                    country: current.country,
                    avatarURL: url,
                    latitude: current.latitude,
                    longitude: current.longitude,
                    videoCount: current.videoCount,
                    videos: current.videos,
                    followerCount: current.followerCount,
                    followingCount: current.followingCount,
                    readyForSex: current.readyForSex,
                    sex: current.sex
                )
            }
            onAvatarChanged?(url, profile?.handle ?? "")
            AppLog.info("profile", "avatar updated")
            return true
        } catch {
            guard generation == sessionGeneration else { return false }
            avatarErrorMessage = Self.userFacingMessage(for: error)
            AppLog.warning("profile", "avatar update failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Turns "ready for sex" on or off; returns true on success. The profile shows the new value at once, so the switch does
    /// not jump back while the request is out; the Worker's answer is what stays, and a failure turns it back. One save at
    /// a time: a second is refused while one is out, because their answers could come back in the other order and the
    /// older one would then be what is shown. Nothing is saved before the profile has loaded. The log never says which way.
    @discardableResult
    func setReadyForSex(_ isReady: Bool) async -> Bool {
        guard !isUpdatingReadyForSex, let current = profile else { return false }
        let generation = sessionGeneration
        let before = current.readyForSex
        isUpdatingReadyForSex = true
        readyForSexErrorMessage = nil
        profile = Self.profile(current, readyForSex: isReady)
        // After a session change the flag belongs to the next session's save, which this one must not free.
        defer { if generation == sessionGeneration { isUpdatingReadyForSex = false } }

        do {
            let saved = try await changeReadyForSex.execute(isReady)
            guard generation == sessionGeneration else { return true }
            if let shown = profile {
                profile = Self.profile(shown, readyForSex: saved)
            }
            AppLog.info("profile", "status updated")
            return true
        } catch {
            guard generation == sessionGeneration else { return false }
            if let shown = profile {
                profile = Self.profile(shown, readyForSex: before)
            }
            readyForSexErrorMessage = Self.userFacingMessage(for: error)
            AppLog.warning("profile", "status update failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Picks the sex the profile shows, or takes it off with nil; returns true on success. It works like the status
    /// above, for a value that can be empty: the profile shows the new sex at once, the Worker's answer is what stays
    /// (it is put on the profile as it is by then, so a status saved meanwhile is kept), and a failure puts the old one
    /// back. One save at a time, and nothing is saved before the profile has loaded. The log never says which sex.
    @discardableResult
    func setSex(_ sex: ProfileSex?) async -> Bool {
        guard !isUpdatingSex, let current = profile else { return false }
        let generation = sessionGeneration
        let before = current.sex
        isUpdatingSex = true
        sexErrorMessage = nil
        profile = Self.profile(current, sex: sex)
        // After a session change the flag belongs to the next session's save, which this one must not free.
        defer { if generation == sessionGeneration { isUpdatingSex = false } }

        do {
            let saved = try await changeSex.execute(sex)
            guard generation == sessionGeneration else { return true }
            if let shown = profile {
                profile = Self.profile(shown, sex: saved)
            }
            AppLog.info("profile", "sex updated")
            return true
        } catch {
            guard generation == sessionGeneration else { return false }
            if let shown = profile {
                profile = Self.profile(shown, sex: before)
            }
            sexErrorMessage = Self.userFacingMessage(for: error)
            AppLog.warning("profile", "sex update failed: \(error.localizedDescription)")
            return false
        }
    }

    /// Deletes a clip the user owns, removing it optimistically on success.
    func delete(_ clip: FeedVideo) async {
        let generation = sessionGeneration
        deleteErrorMessage = nil
        do {
            try await deleteClip.execute(id: clip.id)
            onClipDeleted?(clip.id)
            guard generation == sessionGeneration, let current = profile else { return }
            profile = UserProfile(
                handle: current.handle,
                country: current.country,
                avatarURL: current.avatarURL,
                latitude: current.latitude,
                longitude: current.longitude,
                videoCount: max(0, current.videoCount - 1),
                videos: current.videos.filter { $0.id != clip.id },
                followerCount: current.followerCount,
                followingCount: current.followingCount,
                readyForSex: current.readyForSex,
                sex: current.sex
            )
        } catch {
            guard generation == sessionGeneration else { return }
            deleteErrorMessage = Self.userFacingMessage(for: error)
            AppLog.warning("profile", "delete failed: \(error.localizedDescription)")
        }
    }
}
