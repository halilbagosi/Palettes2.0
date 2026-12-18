import SwiftUI

/// Renders a palette, or a single color, as a shareable PNG image.
struct PaletteImageRenderer {

    @MainActor
    static func renderImage(for palette: PaletteViewModel, colors: [ColorViewModel], includeTags: Bool = true) -> UIImage? {
        let content = PaletteExportView(palette: palette, colorVMs: colors, includeTags: includeTags)
        let renderer = ImageRenderer(content: content.frame(width: 800))
        renderer.scale = 3.0
        return renderer.uiImage
    }

    /// The palette with its own color names (no library lookup).
    @MainActor
    static func renderImage(for palette: PaletteViewModel, includeTags: Bool = true) -> UIImage? {
        let colorVMs = palette.paletteColors.map {
            ColorViewModel(name: $0.name, color: $0.color, HEX: $0.hex, usedInPalette: true)
        }
        return renderImage(for: palette, colors: colorVMs, includeTags: includeTags)
    }

    /// The palette as PNG data, ready for a file or the photo library.
    @MainActor
    static func pngData(for palette: PaletteViewModel, includeTags: Bool = true) -> Data? {
        renderImage(for: palette, includeTags: includeTags)?.pngData()
    }

    @MainActor
    static func renderImage(for color: ColorViewModel) -> UIImage? {
        let renderer = ImageRenderer(content: ColorExportView(color: color).frame(width: 600))
        renderer.scale = 3.0
        return renderer.uiImage
    }

    /// Opens the share sheet with the color as a PNG (it offers Save Image),
    /// or shows a toast when rendering fails.
    @MainActor
    static func shareImage(for color: ColorViewModel) {
        if let image = renderImage(for: color) {
            ShareSheetPresenter.present(items: [image])
        } else {
            ToastManager.shared.show("Unable to create PNG", icon: "exclamationmark.triangle")
        }
    }
}

private struct PaletteExportView: View {
    let palette: PaletteViewModel
    let colorVMs: [ColorViewModel]
    var includeTags = true

    /// Each column's tag, by index; empty strings for untagged colors, and
    /// nil when no tag line is drawn at all.
    private var tags: [String]? {
        guard includeTags, palette.hasTags else { return nil }
        return palette.paletteColors.map { $0.role ?? "" }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(palette.colors.enumerated()), id: \.offset) { _, color in
                    Rectangle().fill(color)
                }
            }
            .frame(height: 300)

            HStack(spacing: 0) {
                ForEach(Array(colorVMs.enumerated()), id: \.offset) { index, colorVM in
                    VStack(spacing: 4) {
                        Text(colorVM.name)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Text(colorVM.HEX)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.secondary)
                        if let tags {
                            // A blank line keeps untagged columns level.
                            let tag = index < tags.count ? tags[index] : ""
                            Text(tag.isEmpty ? " " : tag)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    if !tag.isEmpty {
                                        Capsule().fill(Color.secondary.opacity(0.15))
                                    }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
            }
            .background(Color(.systemBackground))

            Text(palette.name)
                .font(.system(size: 18, weight: .bold))
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color(.systemBackground))
        }
    }
}

/// One color as a card: the swatch, then its name, HEX and RGB.
private struct ColorExportView: View {
    let color: ColorViewModel

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(color.color)
                .frame(height: 420)

            VStack(spacing: 6) {
                Text(color.name)
                    .font(.system(size: 22, weight: .bold))
                    .lineLimit(1)
                Text(color.HEX.uppercased())
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                Text(color.color.rgbString)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .background(Color(.systemBackground))
        }
    }
}
