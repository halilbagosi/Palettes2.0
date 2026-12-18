//
//  WhatsNew.swift
//  Palettes
//
//  The What's New card: which release it describes, whether it has been seen,
//  and its pages. It is for people updating: on a fresh install onboarding
//  already shows the app as it is now, so finishing onboarding marks the
//  current release seen and What's New never follows it. Settings ▸ Help ▸
//  What's New shows it again at any time.
//

import Foundation
import SwiftUI
import UIKit

enum WhatsNew {
    static let seenReleaseKey = "whatsNewSeenRelease"

    /// The release the pages describe, as the card's title names it. Bump
    /// it together with the pages, and everyone who has seen an older card
    /// sees the new one once.
    static let release = "1.3.2"

    /// What a seen card is recorded as: the release, plus the build that
    /// last added pages to it, so a TestFlight tester who closed an earlier
    /// build's card sees it once more. Reset to `release` for a new release.
    static let edition = "1.3.2.7"

    /// True until this release's card has been seen. A newer release seen
    /// (after a downgrade) counts as seen: its pages covered this one.
    static func isUnseen(seenRelease: String?, release: String = edition) -> Bool {
        guard let seenRelease, !seenRelease.isEmpty else { return true }
        return seenRelease.compare(release, options: .numeric) == .orderedAscending
    }

    /// At launch: only for someone who finished onboarding on an earlier
    /// launch. Anyone else is about to go through onboarding instead.
    static func shouldPresentAtLaunch(hasCompletedOnboarding: Bool, seenRelease: String?,
                                      release: String = edition) -> Bool {
        hasCompletedOnboarding && isUnseen(seenRelease: seenRelease, release: release)
    }

    static func shouldPresentAtLaunch(_ defaults: UserDefaults = .standard) -> Bool {
        shouldPresentAtLaunch(
            hasCompletedOnboarding: defaults.bool(forKey: OnboardingKeys.didComplete),
            seenRelease: defaults.string(forKey: seenReleaseKey)
        )
    }

    /// Records this release as seen: the card was closed, or onboarding
    /// already showed everything in it.
    static func markSeen(_ defaults: UserDefaults = .standard, release: String = edition) {
        guard isUnseen(seenRelease: defaults.string(forKey: seenReleaseKey), release: release) else { return }
        defaults.set(release, forKey: seenReleaseKey)
    }

    /// The pages for this device: the generation pages only where the
    /// Generate tab exists.
    static func pages(includesGeneration: Bool) -> [WhatsNewPage] {
        WhatsNewPage.all.filter { includesGeneration || !$0.needsGeneration }
    }
}

/// A screen recording of the app shown on a What's New page.
struct WhatsNewMedia: Equatable {
    /// An asset-catalog data set `<name>-<device>-<light|dark>`, one per
    /// device frame (see `WhatsNewDevice`), recorded at 60 fps. Its first
    /// frame stands in before it plays; with Reduce Motion its last frame,
    /// the result, does.
    let name: String
    /// How far the shot is magnified inside the device, about `focus`.
    var zoom: CGFloat = 1
    var focus: UnitPoint = .center

    func clipName(for colorScheme: ColorScheme, on device: WhatsNewDevice) -> String {
        "\(name)-\(device.rawValue)-\(colorScheme == .dark ? "dark" : "light")"
    }

    func clipURL(for colorScheme: ColorScheme, on device: WhatsNewDevice) -> URL? {
        WhatsNewClips.url(named: clipName(for: colorScheme, on: device))
    }
}

/// The recordings live in the asset catalog, each data set marked for the
/// iPhone (iPhone and Duo frames) or the iPad, so App Store thinning sends a
/// device only its own. AVFoundation plays files, so a recording is written
/// to Caches the first time it is asked for in a launch.
enum WhatsNewClips {
    private static var written: [String: URL] = [:]
    private static var clearedThisLaunch = false

    static var directory: URL {
        URL.cachesDirectory.appending(path: "WhatsNew", directoryHint: .isDirectory)
    }

    static func url(named name: String) -> URL? {
        if let url = written[name] { return url }
        guard let asset = NSDataAsset(name: name) else { return nil }
        let files = FileManager.default
        // Written fresh each launch, so an update's re-recorded clip never
        // plays an older copy, and clips a release dropped don't linger.
        if !clearedThisLaunch {
            clearedThisLaunch = true
            try? files.removeItem(at: directory)
        }
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appending(path: "\(name).mp4")
            try asset.data.write(to: url, options: .atomic)
            written[name] = url
            return url
        } catch {
            return nil
        }
    }
}

/// One line of the last page's list.
struct WhatsNewNote: Identifiable, Equatable {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var id: String { title }
}

struct WhatsNewPage: Identifiable, Equatable {
    enum Content: Equatable {
        case media(WhatsNewMedia)
        case notes([WhatsNewNote])
    }

    let id: String
    let title: String
    let subtitle: String
    let content: Content
    /// About the Generate tab, which only Apple Intelligence devices have.
    var needsGeneration = false

    var media: WhatsNewMedia? {
        if case .media(let media) = content { return media }
        return nil
    }

    static let all: [WhatsNewPage] = [pickMore, zoom, keepPhoto, engine, modes, exporting, generateFlow, more]

    static let pickMore = WhatsNewPage(
        id: "pick-more",
        title: "Pick as Many Colors as You Like",
        subtitle: "Tap + in the photo picker to add another color, up to 20 per palette. Touch and hold one to remove it.",
        content: .media(WhatsNewMedia(name: "WhatsNewPickMore"))
    )

    static let zoom = WhatsNewPage(
        id: "zoom",
        title: "Zoom In on Your Photo",
        subtitle: "Pinch the photo to zoom in and pick the exact spot you want, just like in onboarding.",
        content: .media(WhatsNewMedia(name: "WhatsNewZoom"))
    )

    static let keepPhoto = WhatsNewPage(
        id: "keep-photo",
        title: "Your Photo Stays With the Palette",
        subtitle: "Palettes made from a photo keep it. Edit one and tap Pick to choose colors from the original again.",
        content: .media(WhatsNewMedia(name: "WhatsNewKeepPhoto"))
    )

    static let engine = WhatsNewPage(
        id: "engine",
        title: "A Rebuilt Generation Engine",
        subtitle: "Generated palettes follow a balanced 60-30-10 structure, with cleaner colors and names that match them.",
        content: .media(WhatsNewMedia(name: "WhatsNewEngine")),
        needsGeneration: true
    )

    static let modes = WhatsNewPage(
        id: "modes",
        title: "New Generation Modes",
        subtitle: "Pick a style in Generate's Mode menu, like Pastel, Earthy, Jewel Tones, Midnight or Neon, or let Auto choose the best fit.",
        content: .media(WhatsNewMedia(name: "WhatsNewModes")),
        needsGeneration: true
    )

    static let exporting = WhatsNewPage(
        id: "exporting",
        title: "Export and Share in Bulk",
        subtitle: "Select several palettes or colors and share them together.",
        content: .notes([
            WhatsNewNote(symbol: "square.and.arrow.up.on.square", tint: .blue, title: "Export Many at Once",
                         detail: "Select palettes, then Share ▸ Export…"),
            WhatsNewNote(symbol: "link", tint: .green, title: "One Link for Everything",
                         detail: "Send many palettes or colors at once."),
            WhatsNewNote(symbol: "photo.on.rectangle", tint: .orange, title: "Save to Photos",
                         detail: "Palette images go straight to Photos."),
            WhatsNewNote(symbol: "tag", tint: .pink, title: "Include Tags",
                         detail: "Choose whether exports show tags."),
            WhatsNewNote(symbol: "clock.arrow.circlepath", tint: .purple, title: "Your Last Format",
                         detail: "Export opens on the one you used last."),
        ])
    )

    static let generateFlow = WhatsNewPage(
        id: "generate-flow",
        title: "Generate Again, Faster",
        subtitle: "Keep exploring without starting over.",
        content: .notes([
            WhatsNewNote(symbol: "checkmark.arrow.trianglehead.clockwise", tint: .green, title: "Save and Regenerate",
                         detail: "Keep this palette and mix another."),
            WhatsNewNote(symbol: "slider.horizontal.3", tint: .blue, title: "Your Settings Stay",
                         detail: "Colors, mode and vibe stay until you leave."),
        ]),
        needsGeneration: true
    )

    static let more = WhatsNewPage(
        id: "more",
        title: "And More",
        subtitle: "Small touches across the app.",
        content: .notes([
            WhatsNewNote(symbol: "dock.rectangle", tint: .blue, title: "Tab Bar Labels",
                         detail: "Show icons alone in Settings ▸ Customize."),
            WhatsNewNote(symbol: "star.fill", tint: .yellow, title: "Favorites at a Glance",
                         detail: "Every library card has a favorite star."),
            WhatsNewNote(symbol: "link", tint: .green, title: "Shorter Share Links",
                         detail: "Shared palettes and colors make links under half as long."),
            WhatsNewNote(symbol: "sparkles", tint: .purple, title: "How It Was Made",
                         detail: "Generated palettes and colors show the vibe or mode behind them."),
        ])
    )
}
