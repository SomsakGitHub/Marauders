//
//  SettingsView.swift
//  Marauders
//

import SwiftUI
import UIKit

struct SettingsView: View {
    @Bindable var languageModels: LanguageModelsViewModel
    /// The viewer's location sharing; here so it can be turned off even when location access is off and the map closed.
    var friendLocations: FriendLocationsViewModel? = nil
    var isSignedIn = false
    /// Opens the sheet that deletes the viewer's account. `ContentView` presents it, not this screen: the row below goes
    /// with the session, and the sheet's confirmation has to outlive it.
    var onDeleteAccount: () -> Void = {}
    @State private var isConfirmingSharing = false
    @State private var sharingError: String?
    @Environment(\.openURL) private var openURL
    @Environment(\.listeningLanguagePicker) private var installedListeningPicker
    /// Makes the model of the Blocked accounts screen. `nil` until the app root installs the real one, and the row is
    /// not shown without it.
    @Environment(\.moderationViewModel) private var moderation

    private var listeningPicker: ListeningLanguagePickerViewModel {
        installedValue(installedListeningPicker, forKey: "\\.listeningLanguagePicker") {
            ListeningLanguagePickerViewModel(store: .standalone())
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // The app cannot change its own language: iOS does, on the app's page in iOS Settings.
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            openURL(url)
                        }
                    } label: {
                        LabeledContent {
                            Text(InterfaceLanguage.currentName())
                        } label: {
                            Label("App language", systemImage: "globe")
                        }
                    }
                    .accessibilityIdentifier("settings.appLanguage")
                } footer: {
                    // The path is spelled out: the link can land on the first page of iOS Settings (the simulator does).
                    Text(
                        "Marauders uses your iPhone's language. To use another one for Marauders only, choose it in iOS Settings › Apps › Marauders › Language. The app restarts when you do."
                    )
                }

                Section {
                    NavigationLink {
                        ListeningLanguagePickerView(viewModel: listeningPicker)
                    } label: {
                        LabeledContent {
                            Text(listeningPicker.summary)
                        } label: {
                            Label("Listening language", systemImage: "ear")
                        }
                    }
                    .accessibilityIdentifier("settings.listeningLanguage")
                } footer: {
                    Text("Clips in other languages can be dubbed into this language with AI on your iPhone.")
                }

                Section {
                    NavigationLink {
                        LanguageModelsView(viewModel: languageModels)
                    } label: {
                        Label("Language models", systemImage: "character.bubble")
                    }
                    .accessibilityIdentifier("settings.languageModels")
                } footer: {
                    Text("Download on-device models for AI dubbing and language detection.")
                }

                if isSignedIn, let friendLocations {
                    Section {
                        Toggle(isOn: sharingBinding(friendLocations)) {
                            Label("Share location with mutual followers and admins", systemImage: "location.circle")
                        }
                        .tint(Color.brandGold)
                        .disabled(friendLocations.sharing == nil || friendLocations.isChangingSharing)
                        .accessibilityIdentifier("settings.locationSharing")
                        if friendLocations.sharing == true, friendLocations.lacksAlwaysAccess {
                            // Sign-in asks for Always, but it can be lowered in Settings since.
                            Button("Allow location access Always") {
                                if let url = URL(string: UIApplication.openSettingsURLString) {
                                    openURL(url)
                                }
                            }
                            .accessibilityIdentifier("settings.allowAlwaysLocation")
                        }
                    } header: {
                        Text("Location sharing")
                    } footer: {
                        if friendLocations.sharing == true, friendLocations.lacksAlwaysAccess {
                            Text(
                                "Location access isn't set to Always, so they see where you last used the app, not where you are while it's closed."
                            )
                        } else {
                            Text(
                                "People you follow who follow you back see where you are while you both share, and so do Marauders admins, also while Marauders is closed. Turning it off takes you off their maps at once."
                            )
                        }
                    }
                }

                if isSignedIn {
                    Section {
                        if let moderation {
                            NavigationLink {
                                BlockedAccountsView(viewModel: moderation.makeBlockedAccountsViewModel())
                            } label: {
                                Label("Blocked accounts", systemImage: "hand.raised")
                            }
                            .accessibilityIdentifier("settings.blockedAccounts")
                        }
                        Button("Delete Account", role: .destructive) {
                            onDeleteAccount()
                        }
                        .accessibilityIdentifier("settings.deleteAccount")
                    } header: {
                        Text("Account")
                    } footer: {
                        Text("Permanently deletes your account and everything in it.")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Share your location?", isPresented: $isConfirmingSharing) {
                Button("Share location") {
                    Task { sharingError = await friendLocations?.setSharing(true) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    "People you follow who follow you back and share their location too will see where you are, and you'll see where they are. Marauders admins see your location too, to learn which areas users are in for planning the app and marketing. It is sent also while Marauders is closed. You can turn it off any time."
                )
            }
            .alert("Couldn't change location sharing", isPresented: sharingErrorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(sharingError ?? "")
            }
        }
        .accessibilityIdentifier("settings.root")
    }

    /// On asks first, as the map's switch does; off goes through at once.
    private func sharingBinding(_ friendLocations: FriendLocationsViewModel) -> Binding<Bool> {
        Binding(
            get: { friendLocations.sharing == true },
            set: { wantsSharing in
                if wantsSharing {
                    isConfirmingSharing = true
                } else {
                    Task { sharingError = await friendLocations.setSharing(false) }
                }
            }
        )
    }

    private var sharingErrorBinding: Binding<Bool> {
        Binding(
            get: { sharingError != nil },
            set: { if !$0 { sharingError = nil } }
        )
    }
}

#Preview {
    let listening = ListeningLanguageStore.standalone()
    SettingsView(languageModels: LanguageModelsViewModel(manager: NoopLanguageModelManager(), listening: listening))
        .environment(\.listeningLanguagePicker, ListeningLanguagePickerViewModel(store: listening))
        .environment(\.listeningLanguageAvailability, NoopListeningLanguageAvailability())
}
