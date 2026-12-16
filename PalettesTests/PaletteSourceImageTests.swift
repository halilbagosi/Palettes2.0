//
//  PaletteSourceImageTests.swift
//  PalettesTests
//
//  A palette made from a photo keeps the photo, read back only on demand.
//

import XCTest
import SwiftUI
import SwiftData
@testable import Palettes

@MainActor
final class PaletteSourceImageTests: XCTestCase {
    private func photo(_ color: UIColor = .systemOrange, size: CGSize = CGSize(width: 64, height: 48)) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func palette() -> PaletteViewModel {
        PaletteViewModel(name: "Sunset", paletteColors: [
            PaletteColor(color: .orange, hex: "#FF9500", name: "Orange"),
            PaletteColor(color: .red, hex: "#FF3B30", name: "Red"),
        ])
    }

    /// Saved right after the palette is appended, before its record exists:
    /// readable at once, and on the record once the write-back lands.
    func testAPhotoSavedWithANewPaletteReachesItsRecord() async throws {
        let appData = AppData(inMemory: true)
        let new = palette()
        appData.palettes.append(new)
        appData.setSourceImage(photo(), forPalette: new.id)
        XCTAssertNotNil(appData.sourceImage(forPalette: new.id))

        try await Task.sleep(for: .seconds(1))
        let context = try XCTUnwrap(appData.testContext)
        let records = try context.fetch(FetchDescriptor<StoredPalette>())
        let record = try XCTUnwrap(records.first { $0.id == new.id })
        XCTAssertNotNil(record.sourceImageData)
        XCTAssertNotNil(appData.sourceImage(forPalette: new.id))
    }

    /// A palette saved just after a reload (say, a CloudKit import) is
    /// written once the reload window closes, photo and all.
    func testAPaletteSavedDuringAReloadIsWritten() async throws {
        let appData = AppData(inMemory: true)
        appData.reloadFromStore()
        let new = palette()
        appData.palettes.append(new)
        appData.setSourceImage(photo(), forPalette: new.id)

        try await Task.sleep(for: .seconds(1.2))
        let context = try XCTUnwrap(appData.testContext)
        let record = try XCTUnwrap(try context.fetch(FetchDescriptor<StoredPalette>()).first { $0.id == new.id })
        XCTAssertNotNil(record.sourceImageData)
    }

    func testANewPhotoReplacesTheOldOne() async throws {
        let appData = AppData(inMemory: true)
        let new = palette()
        appData.palettes.append(new)
        try await Task.sleep(for: .seconds(1))

        appData.setSourceImage(photo(.systemRed), forPalette: new.id)
        let first = try XCTUnwrap(appData.sourceImage(forPalette: new.id))
        appData.setSourceImage(photo(.systemBlue, size: CGSize(width: 30, height: 90)), forPalette: new.id)
        let second = try XCTUnwrap(appData.sourceImage(forPalette: new.id))
        XCTAssertNotEqual(first.size, second.size)
    }

    func testPalettesWithoutAPhotoHaveNone() async throws {
        let appData = AppData(inMemory: true)
        let new = palette()
        appData.palettes.append(new)
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(appData.sourceImage(forPalette: new.id))
        XCTAssertNil(appData.sourceImage(forPalette: UUID()))
    }

    /// Big photos are stored at most 2048 px on their long side.
    func testPhotosAreStoredDownsized() throws {
        let big = photo(size: CGSize(width: 4000, height: 3000))
        let data = try XCTUnwrap(AppData.sourceImageJPEG(big))
        let stored = try XCTUnwrap(UIImage(data: data))
        XCTAssertLessThanOrEqual(max(stored.size.width, stored.size.height) * stored.scale, 2048.5)
    }

    func testDeletingThePaletteDropsItsPhoto() async throws {
        let appData = AppData(inMemory: true)
        let new = palette()
        appData.palettes.append(new)
        appData.setSourceImage(photo(), forPalette: new.id)
        try await Task.sleep(for: .seconds(1))
        appData.palettes.removeAll { $0.id == new.id }
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(appData.sourceImage(forPalette: new.id))
    }
}
