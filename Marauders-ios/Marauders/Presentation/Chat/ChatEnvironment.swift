//
//  ChatEnvironment.swift
//  Marauders
//

import SwiftUI

/// Opens the conversation with a handle in the Profile tab, whichever screen asks: a profile's Message button and the
/// inbox's rows.
struct OpenChatAction {
    let open: (String) -> Void

    func callAsFunction(_ handle: String) {
        open(handle)
    }
}

extension EnvironmentValues {
    /// The unread count of the inbox button. `AppRootView` installs the composition root's; `nil` until something does,
    /// when the button shows no dot.
    @Entry var chatUnreadViewModel: ChatUnreadViewModel? = nil

    /// `ContentView` installs it; `nil` until something does, when a profile shows no Message button.
    @Entry var openChat: OpenChatAction? = nil
}
