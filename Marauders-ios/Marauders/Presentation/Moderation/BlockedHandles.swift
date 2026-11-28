//
//  BlockedHandles.swift
//  Marauders
//

import Foundation
import Observation

/// The accounts the viewer has blocked since the app opened, by `UserHandle.normalized`, so one account is one entry
/// whatever the spelling of its handle. `ModerationViewModel` writes it and the screens that list people read it, so a
/// list that was asked for before a block does not show the person after it.
@MainActor
@Observable
final class BlockedHandles {
    private var handles: Set<String> = []

    func hide(_ handle: String) {
        handles.insert(UserHandle.normalized(handle))
    }

    func unhide(_ handle: String) {
        handles.remove(UserHandle.normalized(handle))
    }

    func isHidden(_ handle: String) -> Bool {
        handles.contains(UserHandle.normalized(handle))
    }

    /// Forgets every handle: after a sign-in or sign-out the blocks of the person before are not the new viewer's.
    func reset() {
        handles = []
    }
}
