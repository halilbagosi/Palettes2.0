//
//  PhotoLibrarySaver.swift
//  Palettes
//
//  Adds exported palette images to the photo library. Asks only for
//  add-only access, which can't read the library, and saves the PNG bytes
//  themselves so the photo stays a lossless PNG.
//

import Photos
import UIKit

enum PhotoLibrarySaver {
    enum SaveError: LocalizedError {
        case denied

        var errorDescription: String? {
            "Allow Palettes to add photos in Settings"
        }
    }

    /// Saves each PNG as its own photo, all in one change.
    nonisolated static func save(pngs: [Data]) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw SaveError.denied }
        try await PHPhotoLibrary.shared().performChanges {
            for data in pngs {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
        }
    }

    /// Saves the PNGs and reports how it went in a toast.
    @MainActor
    static func saveWithToast(pngs: [Data]) {
        guard !pngs.isEmpty else {
            ToastManager.shared.show("Unable to create PNG", icon: "exclamationmark.triangle")
            return
        }
        Task {
            do {
                try await save(pngs: pngs)
                ToastManager.shared.show(
                    pngs.count == 1 ? "Saved to Photos" : "Saved \(pngs.count) images to Photos",
                    icon: "checkmark.circle.fill")
            } catch {
                ToastManager.shared.show(error.localizedDescription, icon: "exclamationmark.triangle")
            }
        }
    }
}
