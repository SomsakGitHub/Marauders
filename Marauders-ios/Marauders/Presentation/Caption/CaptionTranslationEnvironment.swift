//
//  CaptionTranslationEnvironment.swift
//  Marauders
//

import SwiftUI

extension EnvironmentValues {
    /// What this iPhone translated of the clips' captions, which the feed and the full-screen player share.
    /// `AppRootView` installs the composition root's; `nil` until something does.
    @Entry var captionTranslation: CaptionTranslationModel? = nil
}
