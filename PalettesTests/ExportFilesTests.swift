//
//  ExportFilesTests.swift
//  PalettesTests
//

import XCTest
@testable import Palettes

final class ExportFilesTests: XCTestCase {

    override func tearDown() {
        ExportFiles.removeAll()
        super.tearDown()
    }

    func testWriteStaysInsideExportDirectory() throws {
        let url = try ExportFiles.write(Data("x".utf8), baseName: "../../etc/passwd", ext: "svg")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL,
                       ExportFiles.directory.standardizedFileURL)
        XCTAssertEqual(url.pathExtension, "svg")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testUnsafeOrEmptyNameFallsBackToPalette() throws {
        let url = try ExportFiles.write(Data(), baseName: "/:..", ext: "pdf")
        XCTAssertEqual(url.lastPathComponent, "palette.pdf")
    }

    func testUnicodeNameIsKept() throws {
        let url = try ExportFiles.write(Data(), baseName: "café-noir", ext: "ase")
        XCTAssertEqual(url.lastPathComponent, "café-noir.ase")
    }

    func testVeryLongNameIsCappedAndWrites() throws {
        let url = try ExportFiles.write(Data("x".utf8), baseName: String(repeating: "a", count: 300), ext: "json")
        XCTAssertLessThanOrEqual(url.deletingPathExtension().lastPathComponent.count, 80)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testBatchNumbersRepeatedNamesInOneFolder() throws {
        let batch = try ExportFiles.writeBatch([
            (data: Data("a".utf8), baseName: "sunset"),
            (data: Data("b".utf8), baseName: "Sunset"),
            (data: Data("c".utf8), baseName: "../ocean"),
        ], ext: "png")
        XCTAssertEqual(batch.files.map(\.lastPathComponent), ["sunset.png", "Sunset-2.png", "ocean.png"])
        XCTAssertTrue(batch.files.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == batch.folder.standardizedFileURL })
        XCTAssertEqual(batch.folder.deletingLastPathComponent().standardizedFileURL, ExportFiles.directory.standardizedFileURL)
        ExportFiles.remove(batch.folder)
        XCTAssertFalse(FileManager.default.fileExists(atPath: batch.folder.path))
    }

    func testSlugLowercasesAndHyphenates() {
        XCTAssertEqual(ExportFiles.slug("Kyoto Dusk!"), "kyoto-dusk")
        XCTAssertEqual(ExportFiles.slug("?!"), "palette")
        XCTAssertEqual(ExportFiles.slug("Sage & Clay"), "sage-clay")
        XCTAssertEqual(ExportFiles.slug(" Neon -- Arcade "), "neon-arcade")
    }

    func testRemoveAllDeletesEverything() throws {
        let url = try ExportFiles.write(Data("x".utf8), baseName: "a", ext: "json")
        ExportFiles.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
