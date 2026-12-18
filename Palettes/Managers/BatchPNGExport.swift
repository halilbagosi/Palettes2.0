//
//  BatchPNGExport.swift
//  Palettes
//
//  Several palettes or colors at once as PNG images, from the libraries'
//  select mode: shared as named files (the share sheet offers Save Images,
//  AirDrop and Files), or added straight to Photos.
//

import UIKit

@MainActor
enum BatchPNGExport {
    /// One PNG per palette, in the order given; a palette that fails to
    /// render is left out.
    static func pngs(for palettes: [PaletteViewModel], includeTags: Bool = ExportPreferences.includeTags) -> [(data: Data, baseName: String)] {
        palettes.compactMap { palette in
            // Each render is dropped as soon as it's encoded, so a large
            // selection never holds every full-size image at once.
            autoreleasepool {
                PaletteImageRenderer.pngData(for: palette, includeTags: includeTags)
                    .map { (data: $0, baseName: ExportFiles.slug(palette.name)) }
            }
        }
    }

    static func share(_ palettes: [PaletteViewModel]) {
        present(pngs(for: palettes))
    }

    static func saveToPhotos(_ palettes: [PaletteViewModel]) {
        PhotoLibrarySaver.saveWithToast(pngs: pngs(for: palettes).map(\.data))
    }

    // MARK: - Colors

    /// One PNG card per color, in the order given.
    static func pngs(for colors: [ColorViewModel]) -> [(data: Data, baseName: String)] {
        colors.compactMap { color in
            autoreleasepool {
                PaletteImageRenderer.renderImage(for: color)?.pngData()
                    .map { (data: $0, baseName: ExportFiles.slug(color.name)) }
            }
        }
    }

    static func share(_ colors: [ColorViewModel]) {
        present(pngs(for: colors))
    }

    static func saveToPhotos(_ colors: [ColorViewModel]) {
        PhotoLibrarySaver.saveWithToast(pngs: pngs(for: colors).map(\.data))
    }

    private static func present(_ images: [(data: Data, baseName: String)]) {
        guard !images.isEmpty, let batch = try? ExportFiles.writeBatch(images, ext: "png") else {
            ToastManager.shared.show("Unable to create PNGs", icon: "exclamationmark.triangle")
            return
        }
        ShareSheetPresenter.present(items: batch.files, cleanup: batch.folder)
    }
}
