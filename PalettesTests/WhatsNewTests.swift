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

    func testGenerationPagesOnlyWhereGenerateExists() {
        let without = WhatsNew.pages(includesGeneration: false)
        XCTAssertFalse(without.contains { $0.needsGeneration })
        XCTAssertEqual(WhatsNew.pages(includesGeneration: true).count, WhatsNewPage.all.count)
        XCTAssertEqual(Set(WhatsNewPage.all.map(\.id)).count, WhatsNewPage.all.count)
    }

    /// Every recording page ships its first frame, so a missing or slow clip
    /// never leaves the phone blank.
    func testEveryRecordingIsBundledInBothSchemes() {
        for page in WhatsNewPage.all {
            guard let media = page.media else { continue }
            XCTAssertNotNil(media.clipURL(for: .light), "\(media.name) has no light recording")
            XCTAssertNotNil(media.clipURL(for: .dark), "\(media.name) has no dark recording")
        }
    }

    func testEveryRecordingHasAStill() {
        for page in WhatsNewPage.all {
            guard let media = page.media else { continue }
            XCTAssertNotNil(UIImage(named: media.name), "\(media.name) has no still")
        }
    }
}
