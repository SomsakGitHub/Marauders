//
//  LocationRequiredView.swift
//  Marauders
//

import SwiftUI
import UIKit

/// What the window shows in place of the app while the viewer has not allowed location
/// (docs/adr/023-launch-location-gate.md): one screen with one way out, the app's page in Settings. No dismiss and no
/// "later", and no player behind it: the app is not under this screen, it is replaced by it. It copies the update
/// screen's look. The content scrolls, so the largest text size stays reachable; VoiceOver reads the title (a header),
/// the text and the button.
struct LocationRequiredView: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 16) {
                        Image(systemName: "location.fill")
                            .font(.largeTitle)
                            .foregroundStyle(Color.brandGold)
                            .accessibilityHidden(true)

                        Text("Location required")
                            .font(.title2.bold())
                            .foregroundStyle(.white)
                            .accessibilityAddTraits(.isHeader)

                        Text(
                            "Marauders uses your location to show the clips people like most near you. Turn on location for Marauders in Settings to continue."
                        )
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.7))

                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        } label: {
                            Text("Open Settings")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.gold)
                        .padding(.top, 8)
                    }
                    .multilineTextAlignment(.center)
                    .padding(32)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }
}

#Preview {
    LocationRequiredView()
}
