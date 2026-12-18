//
//  SharedLinkTests.swift
//  PalettesTests
//

import XCTest
@testable import Palettes

final class SharedLinkTests: XCTestCase {

    private let kyoto = SharedLink.palette(name: "Kyoto Dusk", swatches: [
        .init(hex: "#F2A65A", name: "Lantern Glow", role: "Accent"),
        .init(hex: "#c8553d", name: "Temple Red", role: nil),
        .init(hex: "5B3758", name: "Plum, Shadow / 紫 🌙", role: "Text"),
    ])

    func testPaletteRoundTripsAndNormalizesHex() {
        let read = SharedLink(url: kyoto.url)
        XCTAssertEqual(read?.kind, .palette)
        XCTAssertEqual(read?.name, "Kyoto Dusk")
        XCTAssertEqual(read?.swatches.map(\.hex), ["#F2A65A", "#C8553D", "#5B3758"])
        XCTAssertEqual(read?.swatches.map(\.name), ["Lantern Glow", "Temple Red", "Plum, Shadow / 紫 🌙"])
        XCTAssertEqual(read?.swatches.map(\.role), ["Accent", nil, "Text"])
    }

    func testColorRoundTrips() {
        let link = SharedLink.color(name: "Sea Glass", hex: "#9AD1D4")
        let read = SharedLink(url: link.url)
        XCTAssertEqual(read?.kind, .color)
        XCTAssertEqual(read?.name, "Sea Glass")
        XCTAssertEqual(read?.swatches, [.init(hex: "#9AD1D4", name: "Sea Glass", role: nil)])
    }

    func testURLShape() {
        let url = kyoto.url
        XCTAssertEqual(url.scheme, "https")
        XCTAssertEqual(url.host(), "palettes.halilbagosi.com")
        XCTAssertEqual(url.path(), "/p/")
        let fragment = try! XCTUnwrap(url.fragment())
        // base64url: safe in a fragment, no padding.
        XCTAssertTrue(fragment.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }, fragment)
        XCTAssertEqual(SharedLink.color(name: "A", hex: "#000000").url.path(), "/c/")
    }

    func testAppSchemeFormOpensToo() {
        let fragment = kyoto.url.fragment()!
        let read = SharedLink(url: URL(string: "palettes://p/#\(fragment)")!)
        XCTAssertEqual(read, kyoto.normalizedForComparison)
    }

    func testRejectsOtherHostsKindsAndJunk() {
        let fragment = kyoto.url.fragment()!
        XCTAssertNil(SharedLink(url: URL(string: "https://example.com/p/#\(fragment)")!))
        XCTAssertNil(SharedLink(url: URL(string: "https://palettes.halilbagosi.com/x/#\(fragment)")!))
        XCTAssertNil(SharedLink(url: URL(string: "https://palettes.halilbagosi.com/p/")!))
        XCTAssertNil(SharedLink(url: URL(string: "https://palettes.halilbagosi.com/p/#notbase64!!")!))
        XCTAssertNil(SharedLink(url: URL(string: "https://palettes.halilbagosi.com/support/")!))
        XCTAssertNil(SharedLink(url: WidgetLink.library.url))
    }

    func testDropsBadHexesAndCapsCountAndNames() {
        let long = String(repeating: "x", count: 500)
        var swatches = (0..<30).map { SharedLink.Swatch(hex: String(format: "#%06X", $0), name: long, role: nil) }
        swatches.insert(.init(hex: "#GGGGGG", name: "Bad", role: nil), at: 0)
        // Built links cap at 20; a hand-made payload with more is capped on read.
        let link = SharedLink.palette(name: long, swatches: swatches)
        let read = try! XCTUnwrap(SharedLink(url: link.url))
        XCTAssertEqual(read.swatches.count, 19, "the bad hex is dropped from the 20 kept")
        XCTAssertEqual(read.name.count, SharedLink.maximumNameLength)
        XCTAssertTrue(read.swatches.allSatisfy { $0.name.count == SharedLink.maximumNameLength })
    }

    func testAllBadHexesIsNotALink() {
        let link = SharedLink.palette(name: "Nope", swatches: [.init(hex: "#12", name: "x", role: nil)])
        XCTAssertNil(SharedLink(url: link.url))
    }

    func testEmptyNamesFallBack() {
        let link = SharedLink.palette(name: "  ", swatches: [.init(hex: "#112233", name: "\n", role: " ")])
        let read = try! XCTUnwrap(SharedLink(url: link.url))
        XCTAssertEqual(read.name, "Shared Palette")
        XCTAssertEqual(read.swatches[0].name, "#112233")
        XCTAssertNil(read.swatches[0].role)
    }

    /// A v1 (JSON) link, as Build 3 and earlier shared it, still opens.
    func testReadsVersion1Links() {
        let v1 = "eyJjIjpbeyJoIjoiRjJBNjVBIiwibiI6IkxhbnRlcm4gR2xvdyIsInIiOiJBY2NlbnQifSx7ImgiOiJDODU1M0QiLCJuIjoiVGVtcGxlIFJlZCJ9LHsiaCI6IjVCMzc1OCIsIm4iOiJQbHVtLCBTaGFkb3cgLyDntKsg8J-MmSIsInIiOiJUZXh0In1dLCJuIjoiS3lvdG8gRHVzayIsInYiOjF9"
        let read = SharedLink(url: URL(string: "https://palettes.halilbagosi.com/p/#\(v1)")!)
        XCTAssertEqual(read, kyoto.normalizedForComparison)
    }

    func testLinksAreAtMostHalfTheVersion1Length() {
        let v1Length = 220 // the fixture above
        let fragment = try! XCTUnwrap(kyoto.url.fragment())
        XCTAssertLessThanOrEqual(fragment.count, v1Length / 2, fragment)
    }

    /// The exact v2 bytes. The palettes-app web page decodes this format
    /// too, so a change here must ship there first.
    func testVersion2FormatIsPinned() {
        XCTAssertEqual(kyoto.url.fragment(), "AgpLeW90byBEdXNr8qZaDExhbnRlcm4gR2xvdwPIVT0KVGVtcGxlIFJlZABbN1gXUGx1bSwgU2hhZG93IC8g57SrIPCfjJkG")
        XCTAssertEqual(SharedLink.color(name: "Sea Glass", hex: "#9AD1D4").url.fragment(), "AprR1AlTZWEgR2xhc3MA")
    }

    func testCustomRolesRoundTrip() {
        let link = SharedLink.palette(name: "Brand", swatches: [
            .init(hex: "#010203", name: "Ink", role: "Brand Blue 2"),
            .init(hex: "#FFFFFF", name: "Paper", role: "Border"),
        ])
        XCTAssertEqual(SharedLink(url: link.url)?.swatches.map(\.role), ["Brand Blue 2", "Border"])
    }

    func testLongNamesUseMultiByteLengths() {
        let name = String(repeating: "紫", count: 80) // 240 UTF-8 bytes
        let link = SharedLink.palette(name: name, swatches: [.init(hex: "#123456", name: name, role: nil)])
        let read = try! XCTUnwrap(SharedLink(url: link.url))
        XCTAssertEqual(read.name, name)
        XCTAssertEqual(read.swatches[0].name, name)
    }

    // MARK: - Several palettes or colors

    private let seaGlass = SharedLink.Entry(name: "Sea Glass", swatches: [
        .init(hex: "#9AD1D4", name: "Foam", role: "Background"),
        .init(hex: "#007EA7", name: "Harbor", role: "Brand Blue"),
    ])

    func testSeveralPalettesRoundTrip() throws {
        let kyotoEntry = SharedLink.Entry(name: kyoto.name, swatches: kyoto.swatches)
        let link = SharedLink.palettes([kyotoEntry, seaGlass])
        XCTAssertTrue(link.isCollection)
        XCTAssertEqual(link.url.path(), "/p/")
        let read = try XCTUnwrap(SharedLink(url: link.url))
        XCTAssertTrue(read.isCollection)
        XCTAssertEqual(read.allPalettes.map(\.name), ["Kyoto Dusk", "Sea Glass"])
        XCTAssertEqual(read.allPalettes[0].swatches.map(\.hex), ["#F2A65A", "#C8553D", "#5B3758"])
        XCTAssertEqual(read.allPalettes[1].swatches.map(\.role), ["Background", "Brand Blue"])
        XCTAssertEqual(read.name, "Kyoto Dusk")
    }

    func testOnePaletteMakesAPlainPaletteLink() {
        let link = SharedLink.palettes([seaGlass])
        XCTAssertFalse(link.isCollection)
        XCTAssertEqual(link.url.fragment()?.first, "A", "v2 bytes start 0x02, base64 'A…'")
        XCTAssertEqual(SharedLink(url: link.url)?.allPalettes, [seaGlass])
    }

    func testSeveralColorsRoundTripAsAColorLink() throws {
        let link = SharedLink.colors([(name: "Foam", hex: "#9AD1D4"), (name: "Harbor", hex: "#007ea7"), (name: "Ink", hex: "#111111")])
        XCTAssertEqual(link.url.path(), "/c/")
        let read = try XCTUnwrap(SharedLink(url: link.url))
        XCTAssertTrue(read.isCollection)
        XCTAssertEqual(read.kind, .color)
        XCTAssertEqual(read.swatches.map(\.hex), ["#9AD1D4", "#007EA7", "#111111"])
        XCTAssertEqual(read.swatches.map(\.name), ["Foam", "Harbor", "Ink"])
        XCTAssertTrue(read.allPalettes.isEmpty)
    }

    func testOneColorMakesAPlainColorLink() {
        let link = SharedLink.colors([(name: "Sea Glass", hex: "#9AD1D4")])
        XCTAssertFalse(link.isCollection)
        XCTAssertEqual(link.url, SharedLink.color(name: "Sea Glass", hex: "#9AD1D4").url)
    }

    func testTruncatedMultiPaletteLinkIsRejected() {
        let fragment = SharedLink.palettes([seaGlass, seaGlass]).url.fragment()!
        for cut in [2, 6, 10] {
            let short = String(fragment.dropLast(cut))
            XCTAssertNil(SharedLink(url: URL(string: "https://palettes.halilbagosi.com/p/#\(short)")!), "cut \(cut)")
        }
    }

    func testMultiPaletteBytesOnAColorPathAreRejected() {
        let fragment = SharedLink.palettes([seaGlass, seaGlass]).url.fragment()!
        XCTAssertNil(SharedLink(url: URL(string: "https://palettes.halilbagosi.com/c/#\(fragment)")!))
    }

    func testTruncatedLinkIsRejected() {
        let fragment = kyoto.url.fragment()!
        for cut in [4, 8, 12, 20] {
            let short = String(fragment.dropLast(cut))
            XCTAssertNil(SharedLink(url: URL(string: "https://palettes.halilbagosi.com/p/#\(short)")!), "cut \(cut)")
        }
    }
}

private extension SharedLink {
    /// What reading `url` gives back: hexes as "#RRGGBB" uppercase.
    var normalizedForComparison: SharedLink {
        SharedLink(url: url)!
    }
}
