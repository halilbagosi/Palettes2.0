//
//  WhatsNewTests.swift
//  PalettesTests
//

import SwiftUI
import XCTest
@testable import Palettes

@MainActor
final class WhatsNewTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "WhatsNewTests"

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testShowsOnceAfterAnUpdate() {
        defaults.set(true, forKey: OnboardingKeys.didComplete)
        XCTAssertTrue(WhatsNew.shouldPresentAtLaunch(defaults))
        WhatsNew.markSeen(defaults)
        XCTAssertFalse(WhatsNew.shouldPresentAtLaunch(defaults))
    }

    func testNeverShowsBeforeOnboardingIsDone() {
        XCTAssertFalse(WhatsNew.shouldPresentAtLaunch(defaults))
    }

    func testFinishingOnboardingCoversTheRelease() {
        // Onboarding marks the release seen; the next launch shows nothing.
        WhatsNew.markSeen(defaults)
        defaults.set(true, forKey: OnboardingKeys.didComplete)
        XCTAssertFalse(WhatsNew.shouldPresentAtLaunch(defaults))
    }

    func testANewerReleaseSeenCountsAsSeen() {
        XCTAssertFalse(WhatsNew.isUnseen(seenRelease: "1.10", release: "1.4"))
        XCTAssertTrue(WhatsNew.isUnseen(seenRelease: "1.3", release: "1.4"))
        XCTAssertTrue(WhatsNew.isUnseen(seenRelease: nil, release: "1.4"))
        // A downgrade never rewinds what was seen.
        defaults.set("2.0", forKey: WhatsNew.seenReleaseKey)
        WhatsNew.markSeen(defaults, release: "1.4")
        XCTAssertEqual(defaults.string(forKey: WhatsNew.seenReleaseKey), "2.0")
    }

    /// A tester who closed an earlier build's card for this release sees
    /// the pages a later build added; once seen, not again.
    func testPagesAddedInALaterBuildShowAgain() {
        XCTAssertTrue(WhatsNew.edition.hasPrefix(WhatsNew.release))
        XCTAssertTrue(WhatsNew.isUnseen(seenRelease: WhatsNew.release))
        XCTAssertFalse(WhatsNew.isUnseen(seenRelease: WhatsNew.edition))
        XCTAssertFalse(WhatsNew.isUnseen(seenRelease: "1.4", release: WhatsNew.edition))
    }

    func testGenerationPagesOnlyWhereGenerateExists() {
        let without = WhatsNew.pages(includesGeneration: false)
        XCTAssertFalse(without.contains { $0.needsGeneration })
        XCTAssertEqual(WhatsNew.pages(includesGeneration: true).count, WhatsNewPage.all.count)
        XCTAssertEqual(Set(WhatsNewPage.all.map(\.id)).count, WhatsNewPage.all.count)
    }

    /// Every recording page ships a recording for every device frame of
    /// this idiom, in both schemes, so no device is left with a blank
    /// screen. The other idiom's are marked for it alone and aren't here;
    /// run the suite on an iPhone and an iPad to cover both.
    func testEveryRecordingIsBundledForEveryDeviceAndScheme() throws {
        let devices = WhatsNewDevice.allCases.filter { $0.idiom == UIDevice.current.userInterfaceIdiom }
        XCTAssertFalse(devices.isEmpty)
        for page in WhatsNewPage.all {
            guard let media = page.media else { continue }
            for device in devices {
                for scheme in [ColorScheme.light, .dark] {
                    let name = media.clipName(for: scheme, on: device)
                    let url = try XCTUnwrap(media.clipURL(for: scheme, on: device), "\(name) is missing")
                    let size = try XCTUnwrap(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                    XCTAssertEqual(size, NSDataAsset(name: name)?.data.count, "\(name) was written short")
                }
            }
        }
    }

    func testEveryDeviceHasItsFrame() {
        for device in WhatsNewDevice.allCases where device.idiom == UIDevice.current.userInterfaceIdiom {
            XCTAssertNotNil(UIImage(named: device.frame.imageName), "\(device.rawValue) has no frame")
        }
    }

    /// The frame's screen is the device's own screen, which the recordings
    /// are made at, so a recording fills it exactly.
    func testEachFramesScreenMatchesItsRecordingsShape() {
        let native: [WhatsNewDevice: CGSize] = [
            .iPhone: CGSize(width: 1206, height: 2622),
            .iPadLandscape: CGSize(width: 2420, height: 1668),
            .iPadPortrait: CGSize(width: 1668, height: 2420),
            .duoInnerLandscape: CGSize(width: 2853, height: 2007),
            .duoInnerPortrait: CGSize(width: 2007, height: 2853),
            .duoOuter: CGSize(width: 1398, height: 2034),
        ]
        for device in WhatsNewDevice.allCases {
            let screen = device.frame.screen
            XCTAssertEqual(screen.size, native[device], device.rawValue)
            XCTAssertTrue(CGRect(origin: .zero, size: device.frame.size).contains(screen), device.rawValue)
        }
    }

    func testTheDeviceFollowsIdiomAndScreen() {
        XCTAssertEqual(WhatsNewDevice.current(idiom: .phone, screen: CGSize(width: 402, height: 874)), .iPhone)
        XCTAssertEqual(WhatsNewDevice.current(idiom: .phone, screen: CGSize(width: 874, height: 402)), .iPhone)
        XCTAssertEqual(WhatsNewDevice.current(idiom: .phone, screen: .zero), .iPhone)
        XCTAssertEqual(WhatsNewDevice.current(idiom: .pad, screen: CGSize(width: 1210, height: 834)), .iPadLandscape)
        XCTAssertEqual(WhatsNewDevice.current(idiom: .pad, screen: CGSize(width: 834, height: 1210)), .iPadPortrait)
        XCTAssertEqual(WhatsNewDevice.current(idiom: .phone, screen: CGSize(width: 669, height: 951)), .duoInnerPortrait)
        XCTAssertEqual(WhatsNewDevice.current(idiom: .phone, screen: CGSize(width: 951, height: 669)), .duoInnerLandscape)
        XCTAssertEqual(WhatsNewDevice.current(idiom: .phone, screen: CGSize(width: 466, height: 678)), .duoOuter)
    }
}
