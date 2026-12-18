//
//  WhatsNewDevice.swift
//  Palettes
//
//  Which device the What's New recordings show, and the device frame each is
//  drawn in: an iPhone on iPhone, an iPad in the iPad's orientation, and on
//  iPhone Duo the display the app is on: the inner one, open, as it's turned,
//  or the outer one, closed. Each has its own recordings, made on that device
//  and screen.
//

import SwiftUI
import UIKit

enum WhatsNewDevice: String, CaseIterable {
    case iPhone = "iphone"
    case iPadLandscape = "ipad-landscape"
    case iPadPortrait = "ipad-portrait"
    case duoInnerLandscape = "duo-inner-landscape"
    case duoInnerPortrait = "duo-inner-portrait"
    case duoOuter = "duo-outer"

    /// Picks by idiom and the size of the screen the app is on, in points,
    /// as the interface is turned. iPhone Duo's displays are both far less
    /// tall for their width than an iPhone's; the inner one is the larger,
    /// and follows its turning like an iPad. The outer one, like an iPhone,
    /// always shows upright.
    static func current(idiom: UIUserInterfaceIdiom, screen: CGSize) -> WhatsNewDevice {
        if idiom == .pad { return screen.width > screen.height ? .iPadLandscape : .iPadPortrait }
        let long = max(screen.width, screen.height)
        let short = min(screen.width, screen.height)
        guard long > 0, short / long > 0.6 else { return .iPhone }
        guard long > 800 else { return .duoOuter }
        return screen.width > screen.height ? .duoInnerLandscape : .duoInnerPortrait
    }

    /// The devices this one becomes when it's turned or folded.
    var neighbors: [WhatsNewDevice] {
        switch self {
        case .iPhone: []
        case .iPadLandscape: [.iPadPortrait]
        case .iPadPortrait: [.iPadLandscape]
        case .duoInnerLandscape: [.duoInnerPortrait, .duoOuter]
        case .duoInnerPortrait: [.duoInnerLandscape, .duoOuter]
        case .duoOuter: [.duoInnerPortrait, .duoInnerLandscape]
        }
    }

    /// The idiom whose asset-catalog variants hold this device's frame and
    /// recordings; thinning leaves the other idiom's out of the download.
    var idiom: UIUserInterfaceIdiom {
        switch self {
        case .iPadLandscape, .iPadPortrait: .pad
        case .iPhone, .duoInnerLandscape, .duoInnerPortrait, .duoOuter: .phone
        }
    }

    var frame: DeviceFrame {
        switch self {
        case .iPhone:
            DeviceFrame(imageName: "WhatsNewFrameIPhone",
                        size: CGSize(width: 1350, height: 2760),
                        screen: CGRect(x: 72, y: 69, width: 1206, height: 2622),
                        radii: .init(uniform: 188))
        case .iPadLandscape:
            DeviceFrame(imageName: "WhatsNewFrameIPadLandscape",
                        size: CGSize(width: 2640, height: 1880),
                        screen: CGRect(x: 110, y: 106, width: 2420, height: 1668),
                        radii: .init(uniform: 56))
        case .iPadPortrait:
            DeviceFrame(imageName: "WhatsNewFrameIPadPortrait",
                        size: CGSize(width: 1880, height: 2640),
                        screen: CGRect(x: 106, y: 110, width: 1668, height: 2420),
                        radii: .init(uniform: 56))
        case .duoInnerLandscape:
            DeviceFrame(imageName: "WhatsNewFrameDuoInnerLandscape",
                        size: CGSize(width: 3093, height: 2247),
                        screen: CGRect(x: 120, y: 120, width: 2853, height: 2007),
                        radii: .init(uniform: 160))
        case .duoInnerPortrait:
            DeviceFrame(imageName: "WhatsNewFrameDuoInnerPortrait",
                        size: CGSize(width: 2247, height: 3093),
                        screen: CGRect(x: 120, y: 120, width: 2007, height: 2853),
                        radii: .init(uniform: 160))
        case .duoOuter:
            // Square at the hinge, round on the free edge.
            DeviceFrame(imageName: "WhatsNewFrameDuoOuter",
                        size: CGSize(width: 1574, height: 2194),
                        screen: CGRect(x: 88, y: 80, width: 1398, height: 2034),
                        radii: .init(topLeading: 20, bottomLeading: 20, bottomTrailing: 172, topTrailing: 172))
        }
    }
}

/// A device frame image and where its screen sits in it, in the source
/// artwork's pixels (the catalog's copies are scaled; only ratios are used).
struct DeviceFrame: Equatable {
    let imageName: String
    let size: CGSize
    let screen: CGRect
    let radii: RectangleCornerRadii

    /// The factor that fits the artwork inside `bounds`.
    func scale(toFit bounds: CGSize) -> CGFloat {
        min(bounds.width / size.width, bounds.height / size.height)
    }
}

extension RectangleCornerRadii {
    init(uniform radius: CGFloat) {
        self.init(topLeading: radius, bottomLeading: radius, bottomTrailing: radius, topTrailing: radius)
    }

    func scaled(by factor: CGFloat) -> RectangleCornerRadii {
        RectangleCornerRadii(topLeading: topLeading * factor, bottomLeading: bottomLeading * factor,
                             bottomTrailing: bottomTrailing * factor, topTrailing: topTrailing * factor)
    }
}

/// Reports the size, in points as currently turned, of the screen showing
/// this view: when it reaches a window, and again as it lays out (the iPad
/// turning, or iPhone Duo moving the app to its other display).
struct ScreenSizeReader: UIViewRepresentable {
    var onChange: (CGSize) -> Void

    func makeUIView(context: Context) -> ReaderView {
        let view = ReaderView()
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.onChange = onChange
    }

    final class ReaderView: UIView {
        nonisolated deinit {}

        var onChange: ((CGSize) -> Void)?
        private var reported: CGSize?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        private func report() {
            guard let size = window?.windowScene?.screen.bounds.size, size != reported else { return }
            reported = size
            // Outside SwiftUI's update pass.
            DispatchQueue.main.async { [weak self] in self?.onChange?(size) }
        }
    }
}
