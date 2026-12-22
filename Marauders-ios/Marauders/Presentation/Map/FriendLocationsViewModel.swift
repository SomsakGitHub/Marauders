//
//  FriendLocationsViewModel.swift
//  Marauders
//

import Foundation
import Observation

/// The viewer's location sharing and the mutual followers it shows on the map. Sharing works both ways: the Worker shows
/// the viewer's last location to the people they follow who follow them back, and theirs to the viewer, only while both
/// share and the viewer's own location is on file. It is off until the viewer turns it on. While on, the viewer's
/// iPhone sends its location while the app is in use (`ForegroundLocationReporter`) and while it is closed
/// (`BackgroundLocationMonitor`).
///
/// An admin can also switch Everyone on, which adds to the friends' pins everyone who shares and has agreed that admins
/// see their location. A viewer who shares from before that view is asked once whether admins may see theirs.
@MainActor
@Observable
final class FriendLocationsViewModel {
    /// Pins older than this without a successful refresh are taken off: the friend may have stopped sharing since.
    static let staleAfter: TimeInterval = 5 * 60

    /// Whether the viewer shares their location; nil until the Worker has said, and again after the session ends.
    private(set) var sharing: Bool?
    /// Whether the viewer's own location is on file. Right after sharing is turned on it is not (the Worker forgets the
    /// one from before), and nobody shows until the viewer's iPhone has sent one.
    private(set) var located = true
    /// The mutual followers who share, with where they were last. Empty while the viewer does not share.
    private(set) var friends: [FriendLocation] = []
    private(set) var isChangingSharing = false
    /// Whether the viewer is an admin, who may switch Everyone on.
    private(set) var isAdmin = false
    private(set) var showsEveryone = false
    /// The last list of everyone who agreed; empty while Everyone is off.
    private(set) var everyone: [FriendLocation] = []
    /// Whether that list left people out, having only the newest reports.
    private(set) var everyoneTruncated = false
    private(set) var hasLoadedEveryone = false
    /// Whether asking for the list has failed and there is none to show.
    private(set) var everyoneFailed = false
    /// Whether to ask the viewer, who shares from before the admin view, if admins may see their location.
    private(set) var needsAdminConsent = false

    private let loadFriends: LoadFriendLocationsUseCase
    private let changeSharing: SetLocationSharingUseCase
    private let loadEveryone: LoadEveryoneLocationsUseCase?
    private let reporter: ForegroundLocationReporter?
    private let backgroundMonitor: BackgroundLocationMonitor?
    private let now: () -> Date
    /// Bumped when the session ends, so an answer that was still out then changes nothing.
    @ObservationIgnored private var generation = 0
    /// Bumped as a sharing change starts and again once it is answered, and when a pin is taken off: a refresh out across
    /// any of them is older than the change and must not undo it.
    @ObservationIgnored private var sharingRevision = 0
    @ObservationIgnored private var lastLoadedAt: Date?
    @ObservationIgnored private var everyoneLoadedAt: Date?
    /// Whether the viewer has answered about admins since the session began.
    @ObservationIgnored private var askedAdminConsent = false

    init(
        loadFriends: LoadFriendLocationsUseCase,
        setSharing: SetLocationSharingUseCase,
        loadEveryone: LoadEveryoneLocationsUseCase? = nil,
        reporter: ForegroundLocationReporter? = nil,
        backgroundMonitor: BackgroundLocationMonitor? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.loadFriends = loadFriends
        self.changeSharing = setSharing
        self.loadEveryone = loadEveryone
        self.reporter = reporter
        self.backgroundMonitor = backgroundMonitor
        self.now = now
        reporter?.shouldSend = { [weak self] in self?.sharing == true }
        reporter?.onReported = { [weak self] in
            // The viewer's first location since sharing went on: the Worker shows them their friends now.
            guard let self, sharing == true, !located else { return }
            Task { await self.refresh() }
        }
    }

    /// Asks the Worker again. A failure keeps what is shown for a while; the map asks again shortly.
    func refresh() async {
        let generation = generation
        let revision = sharingRevision
        do {
            let result = try await loadFriends.execute()
            guard generation == self.generation, revision == sharingRevision else { return }
            sharing = result.sharing
            backgroundMonitor?.setSharing(result.sharing)
            located = result.located
            friends = result.sharing ? result.friends : []
            lastLoadedAt = now()
            isAdmin = result.isAdmin
            if !result.isAdmin { hideEveryone() }
            needsAdminConsent = result.sharing && result.adminConsent == false && !askedAdminConsent
        } catch {
            guard generation == self.generation else { return }
            if let lastLoadedAt, now().timeIntervalSince(lastLoadedAt) > Self.staleAfter { friends = [] }
            AppLog.warning("friends", "friend locations failed: \(error.localizedDescription)")
        }
    }

    /// Turns sharing on or off. Turning it on sends the viewer's location at once and fetches their friends'; turning it
    /// off hides them at once and drops a location still on its way. Returns what went wrong, for the screen that asked
    /// to say so; nil when it went through (or the session ended meanwhile).
    @discardableResult
    func setSharing(_ enabled: Bool) async -> String? {
        guard !isChangingSharing else { return nil }
        let generation = generation
        sharingRevision += 1
        isChangingSharing = true
        needsAdminConsent = false
        if !enabled {
            reporter?.reset()
            backgroundMonitor?.setSharing(false)
        }
        do {
            let stored = try await changeSharing.execute(enabled: enabled)
            guard generation == self.generation else { return nil }
            sharingRevision += 1
            sharing = stored
            backgroundMonitor?.setSharing(stored)
            isChangingSharing = false
            if stored {
                reporter?.reportIfDue(force: true)
                await refresh()
            } else {
                friends = []
            }
            return nil
        } catch {
            guard generation == self.generation else { return nil }
            sharingRevision += 1
            isChangingSharing = false
            AppLog.warning("friends", "sharing change failed: \(error.localizedDescription)")
            return Self.message(for: error)
        }
    }

    /// The pins of the map: the friends, and while Everyone is on, those on its list who are not among them.
    var mapPins: [FriendLocation] {
        guard showsEveryone else { return friends }
        let shown = Set(friends.map { UserHandle.normalized($0.handle) })
        return friends + everyone.filter { !shown.contains(UserHandle.normalized($0.handle)) }
    }

    /// Switches Everyone on, asking for the list at once, or off, forgetting it. Only an admin can switch it on.
    func setShowsEveryone(_ shows: Bool) async {
        guard shows else { return hideEveryone() }
        guard isAdmin else { return }
        showsEveryone = true
        await refreshEveryone()
    }

    /// Asks for the list again while Everyone is on. A failure keeps what is shown for as long as friends' pins are kept;
    /// a refusal means the viewer is no longer an admin.
    func refreshEveryone() async {
        guard showsEveryone, let loadEveryone else { return }
        let generation = generation
        let revision = sharingRevision
        do {
            let result = try await loadEveryone.execute()
            guard generation == self.generation, revision == sharingRevision, showsEveryone else { return }
            everyone = result.people
            everyoneTruncated = result.truncated
            hasLoadedEveryone = true
            everyoneFailed = false
            everyoneLoadedAt = now()
        } catch {
            guard generation == self.generation, showsEveryone else { return }
            AppLog.warning("friends", "everyone's locations failed: \(error.localizedDescription)")
            if error as? LocationSharingError == .serverError(403) {
                isAdmin = false
                hideEveryone()
            } else if let everyoneLoadedAt, now().timeIntervalSince(everyoneLoadedAt) <= Self.staleAfter {
                return
            } else {
                everyone = []
                everyoneTruncated = false
                hasLoadedEveryone = false
                everyoneFailed = true
            }
        }
    }

    private func hideEveryone() {
        showsEveryone = false
        everyone = []
        everyoneTruncated = false
        hasLoadedEveryone = false
        everyoneFailed = false
        everyoneLoadedAt = nil
    }

    /// The viewer's answer to being asked whether admins may see their location: allowing records it, as turning sharing
    /// on does, and refusing turns sharing off. They are asked once a session, whether or not the change goes through.
    /// Returns what went wrong.
    ///
    /// The question can have been up for a while, and allowing is sent as turning sharing on. So the Worker is asked
    /// first: sharing that was switched off since, here or on another phone, stays off.
    func answerAdminConsent(allow: Bool) async -> String? {
        askedAdminConsent = true
        needsAdminConsent = false
        guard allow else { return await setSharing(false) }
        let generation = generation
        do {
            let current = try await loadFriends.execute()
            guard generation == self.generation, sharing == true else { return nil }
            guard current.sharing else {
                await refresh()
                return nil
            }
        } catch {
            guard generation == self.generation else { return nil }
            AppLog.warning("friends", "sharing check failed: \(error.localizedDescription)")
            return Self.message(for: error)
        }
        return await setSharing(true)
    }

    /// What to tell the viewer about a change of sharing that did not go through.
    private static func message(for error: any Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? String(localized: "Couldn't change location sharing")
    }

    /// Takes a person's pin off the map at once, as a block or a report of them hides them. The Worker leaves the pair out
    /// of its next answer, and a refresh that is out now was asked before the block, so it is dropped as older than this
    /// change and cannot bring the pin back. Handles are compared as the Worker stores them, so `@Alice` finds the pin of
    /// `@alice`.
    func removeFriend(handle: String) {
        sharingRevision += 1
        let person = UserHandle.normalized(handle)
        friends.removeAll { UserHandle.normalized($0.handle) == person }
        everyone.removeAll { UserHandle.normalized($0.handle) == person }
    }

    /// Sends the viewer's location if they share it and none went out lately.
    func reportLocationIfDue() {
        guard sharing == true else { return }
        reporter?.reportIfDue()
    }

    /// True while location access is not Always: mutual followers then see where the viewer last used the app, not
    /// where they are while it is closed.
    var lacksAlwaysAccess: Bool {
        backgroundMonitor.map { !$0.isAlwaysAuthorized } ?? false
    }

    /// Forgets the ended session's sharing, friends and admin view, and drops a location still on its way. A sign-out also stops the
    /// location going out while the app is closed. A sign-in leaves that to the refresh that follows: the saved session
    /// coming back at launch is one too, and a launch in the background must keep sending.
    func reset(signedOut: Bool) {
        generation += 1
        sharing = nil
        located = true
        friends = []
        isChangingSharing = false
        lastLoadedAt = nil
        isAdmin = false
        hideEveryone()
        needsAdminConsent = false
        askedAdminConsent = false
        reporter?.reset()
        if signedOut { backgroundMonitor?.setSharing(false) }
    }
}
