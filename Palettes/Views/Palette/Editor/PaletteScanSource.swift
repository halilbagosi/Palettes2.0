//
//  PaletteScanSource.swift
//  Palettes
//
//  The add panel's Scan source. Without a photo: a well with Camera and
//  Library buttons. With one: the photo across the sheet's width, Remove (the
//  photo and the colors it added) and Pick Colors (see PhotoPreview), which opens the
//  full-screen picker (PalettePhotoPicker). A new photo's colors go into the
//  palette by themselves (see PaletteScanSession); this view only shows the
//  photo, moves, adds and removes the colors on it and takes it away. A
//  palette's saved photo (when editing) has no Remove: Pick fills the row.
//

import SwiftUI
import PhotosUI

struct PaletteScanSource: View {
    /// Owned by the panel, so the photo, its points and a load in flight
    /// survive switching sources.
    @ObservedObject var session: PaletteScanSession
    let draft: PaletteDraft
    /// Scan Palette asked for the camera; cleared once acted on.
    var startScan: Binding<Bool> = .constant(false)
    /// What the picker changed: colors moved, added and removed.
    var onPicked: (PalettePhotoPickResult) -> Void
    /// The photo was removed; its colors come out of the palette (with Undo).
    var onRemovePhoto: (PaletteScanSession.Removed) -> Void

    /// What the picker opens with, fixed when it is presented.
    private struct PickerInput: Identifiable {
        let id = UUID()
        let image: UIImage
        /// The picker's colors, selection and zoom, kept here so they
        /// survive the cover rebuilding its content.
        let state: PalettePhotoPickerState
        let capacity: Int
    }

    @State private var photosPickerItem: PhotosPickerItem?
    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var cameraImage: UIImage?
    @State private var didCapture = false
    @State private var showChangeDialog = false
    @State private var pickerInput: PickerInput?
    @State private var showTrueToneAlert = false
    /// Scan Palette arrived while the True Tone alert was up.
    @State private var scanAfterAlert = false
    @AppStorage("didAcknowledgeTrueToneWarning") private var didAcknowledgeTrueToneWarning = false

    private static let cameraAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)

    /// The picker shows only the photo's own colors; with none left it
    /// opens empty, ready for +.
    private var canPick: Bool {
        !session.isLoading && session.sampler != nil
    }

    var body: some View {
        Group {
            if let image = session.image {
                photoState(image)
            } else {
                emptyState
            }
        }
        .onAppear {
            if !didAcknowledgeTrueToneWarning { showTrueToneAlert = true }
        }
        .onChange(of: startScan.wrappedValue, initial: true) { _, wanted in
            guard wanted else { return }
            startScan.wrappedValue = false
            // The True Tone alert comes first; the camera follows "Got It".
            if didAcknowledgeTrueToneWarning { openScanAfterSheet() } else { scanAfterAlert = true }
        }
        .alert("Turn Off True Tone", isPresented: $showTrueToneAlert) {
            Button("Got It") {
                didAcknowledgeTrueToneWarning = true
                if scanAfterAlert {
                    scanAfterAlert = false
                    openScanAfterSheet()
                }
            }
        } message: {
            Text(ScanSession.trueToneMessage)
        }
        .photosPicker(isPresented: $showLibrary, selection: $photosPickerItem, matching: .images)
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker(image: $cameraImage, didCapture: $didCapture, isPresented: $showCamera)
        }
        .fullScreenCover(item: $pickerInput) { input in
            PalettePhotoPicker(
                image: input.image,
                sampler: session.sampler,
                state: input.state,
                capacity: input.capacity
            ) { result in
                session.record(result.points)
                onPicked(result)
            }
        }
        .confirmationDialog("Change Photo", isPresented: $showChangeDialog) {
            if Self.cameraAvailable {
                Button("Take Photo") { showCamera = true }
            }
            Button("Choose from Library") { showLibrary = true }
        }
        .onChange(of: didCapture) { _, captured in
            guard captured else { return }
            didCapture = false
            if let photo = cameraImage { session.load(photo: photo) }
            cameraImage = nil
        }
        .onChange(of: photosPickerItem) { _, item in
            guard let item else { return }
            photosPickerItem = nil
            session.load(item: item)
        }
    }

    // MARK: - Photo

    private func photoState(_ image: UIImage) -> some View {
        // The photo across the sheet's width, filling the room it's given.
        PhotoPreview(
            image: image,
            isLoading: session.isLoading,
            canPick: canPick,
            canRemove: !session.isSavedPhoto,
            onPick: openPicker,
            onRemove: {
                if let removed = session.removePhoto() { onRemovePhoto(removed) }
            },
            onChangePhoto: { showChangeDialog = true }
        )
    }

    private func openPicker() {
        guard canPick, let image = session.image else { return }
        let photo = session.photoColors(in: draft.colors)
        let others = draft.colors.count - photo.colors.count
        pickerInput = PickerInput(
            image: image,
            state: PalettePhotoPickerState(colors: photo.colors, points: photo.points),
            capacity: max(photo.colors.count, PaletteDraft.maximumColors - others)
        )
    }

    // MARK: - Empty

    /// After the sheet has finished presenting: the camera, or the photo
    /// library where there's no camera.
    private func openScanAfterSheet() {
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            if Self.cameraAvailable { showCamera = true } else { showLibrary = true }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.clear)
                    .liquidGlass(.regular, in: .rect(cornerRadius: 20))

                if session.isLoading {
                    ProgressView()
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text("Take or choose a photo to pull its colors")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 24)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 12) {
                if Self.cameraAvailable {
                    sourceButton("Camera", symbol: "camera.fill") { showCamera = true }
                }
                sourceButton("Library", symbol: "photo.on.rectangle") { showLibrary = true }
            }
        }
    }

    private func sourceButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        PhotoSourceButton(title: title, symbol: symbol, action: action)
            .disabled(session.isLoading)
    }
}
