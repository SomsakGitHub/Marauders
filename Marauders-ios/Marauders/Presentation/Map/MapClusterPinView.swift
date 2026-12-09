//
//  MapClusterPinView.swift
//  Marauders
//

import SwiftUI

/// A map pin that either previews a single clip or, when several clips are
/// grouped together, shows how many clips the cluster contains.
struct MapClusterPinView: View {
    let cluster: MapClipCluster
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if cluster.isCluster {
                MapClusterCountBadge(count: cluster.clips.count)
            } else if let clip = cluster.clips.first {
                MapClipPinView(clip: clip)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("map.clipPin")
    }
}

/// The round badge of a cluster: how many clips are grouped here.
struct MapClusterCountBadge: View {
    let count: Int

    var body: some View {
        ZStack {
            Circle()
                .fill(.white)
                .frame(width: 62, height: 62)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 3)

            Circle()
                .fill(Color.brandGold)
                .frame(width: 52, height: 52)

            Text("\(count)")
                .font(.headline.weight(.bold))
                .foregroundStyle(Color.onBrandGold)
                .monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) clips grouped here")
    }
}
