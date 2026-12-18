//
//  SharedCollectionSheet.swift
//  Palettes
//
//  What opening a link with several palettes or several colors shows (see
//  SharedLink): every item, and Add All or Discard. Items the library
//  already has are marked and skipped when adding.
//

import SwiftUI

struct SharedCollectionSheet: View {
    let link: SharedLink
    /// Called after the sheet added the items, with the library to show.
    let onOpen: (SharedLinkSheet.Destination) -> Void

    @EnvironmentObject private var appData: AppData
    @Environment(\.dismiss) private var dismiss

    private var isPalettes: Bool { link.kind == .palette }

    private var itemCount: Int {
        isPalettes ? link.allPalettes.count : link.swatches.count
    }

    private func isInLibrary(_ entry: SharedLink.Entry) -> Bool {
        appData.existingPalette(matching: entry.swatches.map(\.hex)) != nil
    }

    private func isInLibrary(_ swatch: SharedLink.Swatch) -> Bool {
        appData.existingColor(hex: swatch.hex) != nil
    }

    private var newCount: Int {
        isPalettes
            ? link.allPalettes.filter { !isInLibrary($0) }.count
            : uniqueNewColors.count
    }

    /// The link's colors that aren't in the library, a repeated hex once.
    private var uniqueNewColors: [SharedLink.Swatch] {
        var seen = Set<String>()
        return link.swatches.filter { swatch in
            !isInLibrary(swatch) && seen.insert(swatch.hex.lowercased()).inserted
        }
    }

    private var noun: String {
        switch (isPalettes, itemCount == 1) {
        case (true, true): "palette"
        case (true, false): "palettes"
        case (false, true): "color"
        case (false, false): "colors"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    summary
                    if isPalettes {
                        paletteList
                    } else {
                        colorList
                    }
                }
                .padding(.horizontal)
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .bottomActionBar { actionBar }
            .navigationTitle(isPalettes ? "Shared Palettes" : "Shared Colors")
            .navigationBarTitleDisplayMode(.inline)
            .softScrollEdge()
        }
    }

    // MARK: - Pieces

    private var summary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(itemCount) \(noun)")
                .font(.title2.weight(.bold))
            if newCount < itemCount {
                Label(newCount == 0
                      ? "All of these are already in your library."
                      : "\(itemCount - newCount) already in your library; \(newCount) will be added.",
                      systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var paletteList: some View {
        VStack(spacing: 12) {
            ForEach(Array(link.allPalettes.enumerated()), id: \.offset) { _, entry in
                VStack(alignment: .leading, spacing: 8) {
                    PaletteStrip(colors: entry.swatches.map { Color(hex: $0.hex) ?? .gray },
                                 height: 56, cornerRadius: 14)
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.name)
                            .font(.headline)
                            .lineLimit(1)
                        if isInLibrary(entry) {
                            inLibraryBadge
                        }
                        Spacer()
                        Text("\(entry.swatches.count) \(entry.swatches.count == 1 ? "color" : "colors")")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var colorList: some View {
        VStack(spacing: 0) {
            ForEach(Array(link.swatches.enumerated()), id: \.offset) { index, swatch in
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color(hex: swatch.hex) ?? .gray)
                        .frame(width: 28, height: 28)
                        .overlay(Circle().stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    Text(swatch.name)
                        .lineLimit(1)
                    if isInLibrary(swatch) {
                        inLibraryBadge
                    }
                    Spacer(minLength: 8)
                    Text(swatch.hex)
                        .font(.system(.footnote, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                if index < link.swatches.count - 1 {
                    Divider().padding(.leading, 54)
                }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var inLibraryBadge: some View {
        Text("In Library")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Label("Discard", systemImage: "xmark")
                    .frame(maxWidth: .infinity)
            }
            .glassButton()

            Button {
                let destination = addAll()
                dismiss()
                onOpen(destination)
            } label: {
                Label(newCount == 0 ? "Open" : (newCount == itemCount ? "Add All" : "Add \(newCount)"),
                      systemImage: newCount == 0 ? "arrow.up.forward.app" : "square.and.arrow.down")
                    .fontWeight(.semibold)
                    .frame(maxWidth: .infinity)
            }
            .glassButton(prominent: true)
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // MARK: - Save

    private func addAll() -> SharedLinkSheet.Destination {
        if isPalettes {
            let added = link.allPalettes.filter { !isInLibrary($0) }.map { entry in
                PaletteViewModel(name: entry.name, paletteColors: entry.swatches.map { swatch in
                    PaletteColor(color: Color(hex: swatch.hex) ?? .gray, hex: swatch.hex, name: swatch.name, role: swatch.role)
                })
            }
            guard !added.isEmpty else { return .palettes }
            withAnimation {
                appData.palettes.append(contentsOf: added)
                for palette in added {
                    appData.addPaletteColorsToLibrary(palette.paletteColors, isGenerated: false)
                }
            }
            ToastManager.shared.show(added.count == 1 ? "Palette saved" : "\(added.count) palettes saved", icon: "checkmark")
            return .palettes
        } else {
            let toAdd = uniqueNewColors
            guard !toAdd.isEmpty else { return .colors }
            withAnimation {
                for swatch in toAdd {
                    // Named one at a time, so two incoming colors can't share a name.
                    appData.colors.append(ColorViewModel(
                        name: appData.uniqueColorName(preferred: swatch.name, forHex: swatch.hex),
                        color: Color(hex: swatch.hex) ?? .gray,
                        HEX: swatch.hex,
                        usedInPalette: false
                    ))
                }
            }
            ToastManager.shared.show(toAdd.count == 1 ? "Color saved" : "\(toAdd.count) colors saved", icon: "checkmark")
            return .colors
        }
    }
}

#Preview {
    SharedCollectionSheet(
        link: .palettes([
            .init(name: "Kyoto Dusk", swatches: [
                .init(hex: "#F2A65A", name: "Lantern Glow", role: "Accent"),
                .init(hex: "#C8553D", name: "Temple Red", role: "Primary"),
            ]),
            .init(name: "Sea Glass", swatches: [
                .init(hex: "#9AD1D4", name: "Sea Glass", role: nil),
                .init(hex: "#007EA7", name: "Harbor", role: nil),
            ]),
        ]),
        onOpen: { _ in }
    )
    .environmentObject(AppData(inMemory: true))
}
