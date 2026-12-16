//
//  ZoomedPhotoChrome.swift
//  Palettes
//
//  A zoomed photo reaches the top of the screen, under the navigation bar,
//  where a dark title on a light screen gets lost in it. While zoomed, the
//  photo pickers fade in a soft dark band behind the bar and draw the title
//  in white; at rest they look as before.
//

import SwiftUI

/// The dark band behind the bar, shown while the photo is zoomed.
struct ZoomedPhotoScrim: View {
    let isVisible: Bool
    /// How far down it reaches: the bar and a little more.
    let height: CGFloat

    var body: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.5), location: 0),
                .init(color: .black.opacity(0.25), location: 0.6),
                .init(color: .black.opacity(0), location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: height)
        .frame(maxHeight: .infinity, alignment: .top)
        .opacity(isVisible ? 1 : 0)
        .animation(.easeInOut(duration: 0.2), value: isVisible)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A picker's title, white while it sits over a zoomed photo.
struct PhotoPickerTitle: View {
    let title: String
    let overPhoto: Bool

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(overPhoto ? Color.white : Color.primary)
            .shadow(color: .black.opacity(overPhoto ? 0.35 : 0), radius: 3, y: 1)
            .animation(.easeInOut(duration: 0.2), value: overPhoto)
            .accessibilityAddTraits(.isHeader)
    }
}

extension PhotoZoom {
    /// Zoomed far enough that the photo is under the navigation bar.
    var coversBar: Bool { scale > 1.01 }
}
