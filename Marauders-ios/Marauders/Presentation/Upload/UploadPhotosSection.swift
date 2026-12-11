//
//  UploadPhotosSection.swift
//  Marauders
//

import PhotosUI
import SwiftUI
import UIKit

/// The upload form's Photos section: the button that picks photos from the library, a spinner while they are
/// prepared, and the strip of the photos the post holds, each with its remove button.
struct UploadPhotosSection: View {
    @Bindable var viewModel: UploadVideoViewModel
    /// Called once photos were added, so the form can let go of a video they replaced.
    var onPhotosAdded: () -> Void

    /// What the picker gave. It is emptied as soon as it is read, so the picker opens empty each time.
    @State private var items: [PhotosPickerItem] = []

    var body: some View {
        // Read here, not in the label: the label is a Sendable closure, which must not read the view model, and may
        // capture only a Sendable value (a Bool; a LocalizedStringKey is not Sendable).
        let holdsPhotos = !viewModel.photoFileURLs.isEmpty
        Section {
            PhotosPicker(
                selection: $items,
                // The picker is told how many places are left; the button is disabled when there are none.
                maxSelectionCount: max(1, viewModel.photoRoom),
                selectionBehavior: .ordered,
                matching: .images,
                photoLibrary: .shared()
            ) {
                Label(holdsPhotos ? "Add Photos" : "Choose Photos", systemImage: "photo.on.rectangle")
            }
            .accessibilityIdentifier("upload.pickPhotos")
            .disabled(viewModel.isUploading || viewModel.isPreparing || viewModel.photoRoom == 0)

            if viewModel.isPreparingPhotos {
                HStack {
                    ProgressView()
                    Text("Preparing photos…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !viewModel.photoFileURLs.isEmpty {
                strip
            }
        } header: {
            Text("Photos")
        } footer: {
            Text("Up to 10 photos in one post")
        }
        .onChange(of: items) { _, picked in
            guard !picked.isEmpty else { return }
            items = []
            Task { await add(picked) }
        }
    }

    private var strip: some View {
        let urls = viewModel.photoFileURLs
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(urls.enumerated()), id: \.element) { index, url in
                    UploadPhotoCell(
                        url: url,
                        number: index + 1,
                        count: urls.count,
                        canRemove: !viewModel.isPreparing && !viewModel.isUploading
                    ) {
                        viewModel.removePhoto(at: index)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("upload.photos")
        .listRowInsets(EdgeInsets())
    }

    /// Loads the picked items one after another, in the order picked, and hands them to the view model. An item that
    /// cannot be loaded is counted, so the viewer is told that some were left out.
    private func add(_ picked: [PhotosPickerItem]) async {
        await viewModel.addPhotos {
            var sources = UploadVideoViewModel.PhotoSources(urls: [], unreadableCount: 0)
            for item in picked {
                do {
                    if let file = try await item.loadTransferable(type: PickedPhotoFile.self) {
                        sources.urls.append(file.url)
                    } else {
                        sources.unreadableCount += 1
                        AppLog.error("upload", "photo loadTransferable returned nil")
                    }
                } catch {
                    sources.unreadableCount += 1
                    AppLog.error("upload", "photo loadTransferable failed: \(error.localizedDescription)")
                }
            }
            return sources
        }
        if !viewModel.photoFileURLs.isEmpty { onPhotosAdded() }
    }
}

/// One photo of the strip: its image, filled and clipped to a square, read as "Photo N of M", with a remove button
/// over its top-trailing corner.
private struct UploadPhotoCell: View {
    let url: URL
    let number: Int
    let count: Int
    let canRemove: Bool
    let remove: () -> Void

    @State private var image: UIImage?

    private static let side: CGFloat = 88

    var body: some View {
        ZStack(alignment: .topTrailing) {
            thumbnail
                .frame(width: Self.side, height: Self.side)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Photo \(number) of \(count)"))
                .accessibilityAddTraits(.isImage)
                .accessibilityIdentifier("upload.photo.\(number)")

            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    // A glyph on a photo of any colour: white on a dark disc keeps its contrast on both. Its size is
                    // fixed, as the cell's is, so the largest text size cannot push it out of the cell.
                    .font(.system(size: 24))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.7))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            // A plain style in a form row would make the whole row one button.
            .buttonStyle(.borderless)
            .disabled(!canRemove)
            .accessibilityLabel(Text("Remove photo \(number)"))
            .accessibilityIdentifier("upload.removePhoto.\(number)")
        }
        .task(id: url) {
            image = await LocalPhotoThumbnail.image(at: url, maxPixelSize: 264)
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Rectangle()
                .fill(Color(.secondarySystemFill))
        }
    }
}
