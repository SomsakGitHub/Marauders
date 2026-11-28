//
//  ModerationEnvironment.swift
//  Marauders
//

import SwiftUI

extension EnvironmentValues {
    /// Reports, blocks and the banner that tells the viewer what happened. `AppRootView` installs the real one from the
    /// composition root; `nil` until something does.
    @Entry var moderationViewModel: ModerationViewModel? = nil
}
