//
//  PaletteScanSession.swift
//  Palettes
//
//  The Scan source's state, owned by the add panel so it outlives the source
//  view: the chosen photo, a load in flight, and where each palette color was
//  picked on the photo. A new photo's colors go straight into the palette
//  (replacing the previous photo's); the full-screen picker then moves them.
//  Leaving Scan and coming back keeps all of it; nothing is extracted twice.
//  Editing a palette made from a photo reopens that photo (`openSaved`), with
//  every color of the palette pickable on it.
//

import Combine
import SwiftUI
import PhotosUI

@MainActor
final class PaletteScanSession: ObservableObject {
    /// Not main-actor isolated: the synthesized isolated deinit crashes on
    /// iOS 17/18 (see CLAUDE.md).
    nonisolated deinit {}

    /// Colors found in a new photo, for the editor to put in the palette in
    /// place of the previous photo's colors (`replacing`).
    struct Delivery: Equatable {
        let colors: [PaletteColor]
        let replacing: Set<UUID>
    }

    @Published private(set) var image: UIImage?
    /// The photo is the one saved with the palette being edited, untouched:
    /// there is nothing new to save, and it can't be removed (only changed).
    @Published private(set) var isSavedPhoto = false
    /// A photo is being decoded or its colors found.
    @Published private(set) var isLoading = false
    /// Set when a photo's colors are found; the panel hands it to the editor
    /// and calls `takeDelivery()`.
    @Published private(set) var delivery: Delivery?
    private(set) var sampler: ImageColorExtractor.PixelSampler?

    /// Where each palette color sits on the photo, by the color's id: where it
    /// was found, or where it was last picked.
    private var points: [UUID: CGPoint] = [:]
    /// The colors the current photo put in the palette.
    private var photoColorIDs: Set<UUID> = []

    private var loadTask: Task<Void, Never>?
    private static let longSide: CGFloat = 2048

    /// The photo (and its colors' spots) a new photo took the place of, so
    /// Undo can bring it back; `changedTo` is the photo that replaced it.
    private struct Snapshot {
        let image: UIImage
        let sampler: ImageColorExtractor.PixelSampler?
        let points: [UUID: CGPoint]
        let colorIDs: Set<UUID>
        let isSavedPhoto: Bool
    }
    private var beforeChange: Snapshot?
    private var pendingBeforeChange: Snapshot?
    private weak var changedTo: UIImage?

    /// A library photo is decoded off the main actor, straight to a 2048 px
    /// thumbnail. The load is the session's, not the view's, so it finishes
    /// even if the user switches sources meanwhile.
    func load(item: PhotosPickerItem) {
        let longSide = Self.longSide
        start {
            guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
            return await Task.detached { UIImage.downsampled(from: data, longSide: longSide) }.value
        }
    }

    func load(photo: UIImage) {
        let longSide = Self.longSide
        start { photo.downsampled(longSide: longSide) }
    }

    /// Waits for the photo load, and the extraction that follows it, to finish.
    func waitForLoad() async {
        await loadTask?.value
    }

    func takeDelivery() {
        delivery = nil
    }

    /// A photo chosen in this editing session, to be saved with `palette`;
    /// nil when there is none, it is the palette's saved one, or none of its
    /// colors are left in the palette.
    func photoToSave(keeping palette: [PaletteColor]) -> UIImage? {
        guard !isSavedPhoto, let image,
              palette.contains(where: { photoColorIDs.contains($0.id) }) else { return nil }
        return image
    }

    /// Reopens the photo a palette was made from: every one of `colors` can
    /// be picked again on it, starting where it best matches the photo.
    /// Nothing goes into the palette. Does nothing once a photo is loaded.
    func openSaved(image: UIImage, colors: [PaletteColor]) {
        guard self.image == nil, !isLoading,
              let sampler = ImageColorExtractor.PixelSampler(image: image) else { return }
        let located = PhotoPinLocator.locate(hexes: colors.map(\.hex), in: sampler)
        self.image = image
        self.sampler = sampler
        isSavedPhoto = true
        photoColorIDs = Set(colors.map(\.id))
        points = Dictionary(zip(colors.map(\.id), located)) { first, _ in first }
    }

    /// Colors added in the picker join the photo's colors, at the spots they
    /// were picked.
    func adopt(_ added: [UUID: CGPoint]) {
        points.merge(added) { _, new in new }
        photoColorIDs.formUnion(added.keys)
    }

    /// The palette's colors that came from this photo (in palette order; not
    /// those added by Pick, Library or Harmony), with where each sits on it:
    /// where it was found or last picked.
    func photoColors(in palette: [PaletteColor]) -> (colors: [PaletteColor], points: [UUID: CGPoint]) {
        let colors = palette.filter { photoColorIDs.contains($0.id) && points[$0.id] != nil }
        return (colors, points.filter { id, _ in colors.contains { $0.id == id } })
    }

    /// What Remove took away, so Undo can put it back.
    struct Removed {
        fileprivate let image: UIImage
        fileprivate let sampler: ImageColorExtractor.PixelSampler?
        fileprivate let points: [UUID: CGPoint]
        /// The colors the photo had put in the palette.
        let colorIDs: Set<UUID>
    }

    /// Drops the photo; the caller takes `colorIDs` out of the palette.
    func removePhoto() -> Removed? {
        guard let image, !isSavedPhoto else { return nil }
        loadTask?.cancel()
        let removed = Removed(image: image, sampler: sampler, points: points, colorIDs: photoColorIDs)
        beforeChange = nil
        self.image = nil
        sampler = nil
        points = [:]
        photoColorIDs = []
        isLoading = false
        return removed
    }

    /// Undo of `removePhoto()`, unless another photo has been chosen since.
    func restore(_ removed: Removed) {
        guard image == nil, !isLoading else { return }
        image = removed.image
        sampler = removed.sampler
        points = removed.points
        photoColorIDs = removed.colorIDs
    }

    /// Undo of a photo change: the previous photo comes back with its colors'
    /// spots, unless the photo has changed again or is being changed. The
    /// caller puts the previous colors back in the palette.
    @discardableResult
    func revertPhotoChange() -> Bool {
        guard let before = beforeChange, !isLoading, let image, image === changedTo else { return false }
        self.image = before.image
        sampler = before.sampler
        points = before.points
        photoColorIDs = before.colorIDs
        isSavedPhoto = before.isSavedPhoto
        beforeChange = nil
        changedTo = nil
        return true
    }

    /// Remembers where the colors were picked, for the next time the picker opens.
    func record(_ picked: [UUID: CGPoint]) {
        points.merge(picked) { _, new in new }
    }

    private func start(_ produce: @escaping () async -> UIImage?) {
        loadTask?.cancel()
        // What the new photo will replace, kept for Undo once its colors land.
        // (A load already running keeps what it was going to replace.)
        if !isLoading {
            pendingBeforeChange = image.map {
                Snapshot(image: $0, sampler: sampler, points: points, colorIDs: photoColorIDs, isSavedPhoto: isSavedPhoto)
            }
        }
        isLoading = true
        loadTask = Task {
            let produced = await produce()
            guard !Task.isCancelled else { return }
            guard let produced else {
                isLoading = false
                ToastManager.shared.show("Couldn't open that photo", icon: "exclamationmark.triangle.fill")
                return
            }
            // Let the spinner draw over the new photo before the work starts.
            image = produced
            isSavedPhoto = false
            sampler = nil
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            extract(from: produced)
            isLoading = false
        }
    }

    /// Finds the photo's colors and where each sits, and queues them for the palette.
    private func extract(from image: UIImage) {
        guard let sampler = ImageColorExtractor.PixelSampler(image: image) else {
            fail(AppError.imageProcessingFailed.localizedDescription)
            return
        }
        do {
            let extracted = try ImageColorExtractor.extractColors(from: image, count: 6)
            let colors = extracted.compactMap { item in
                Color(hex: item.hex).map { PaletteColor(color: $0, hex: item.hex, name: item.name) }
            }
            guard !colors.isEmpty else {
                fail("Couldn't find any colors in that photo")
                return
            }
            let located = PhotoPinLocator.locate(hexes: colors.map(\.hex), in: sampler)
            self.sampler = sampler
            beforeChange = pendingBeforeChange
            pendingBeforeChange = nil
            changedTo = image
            delivery = Delivery(colors: colors, replacing: photoColorIDs)
            photoColorIDs = Set(colors.map(\.id))
            points = Dictionary(uniqueKeysWithValues: zip(colors.map(\.id), located))
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func fail(_ message: String) {
        ToastManager.shared.show(message, icon: "exclamationmark.triangle.fill")
        beforeChange = nil
        pendingBeforeChange = nil
        image = nil
        isSavedPhoto = false
        sampler = nil
        points = [:]
        photoColorIDs = []
    }
}
