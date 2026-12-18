//
//  BatchExportSheet.swift
//  Palettes
//
//  Export for several palettes at once (Palettes select mode ▸ Share ▸
//  Export…): the same format chips and Include Tags switch as the single
//  palette sheet, with one file per palette. HEX List and Coolors links
//  come out as one text, a block or line per palette.
//

import SwiftUI
import UIKit

struct BatchExportSheet: View {
    let palettes: [PaletteViewModel]

    /// Shared with the single-palette sheet, so either opens on the last
    /// format and tag choice made in the other.
    @AppStorage(ExportPreferences.formatKey) private var selectedFormat: PaletteExportFormat = .css
    @AppStorage(ExportPreferences.includeTagsKey) private var includeTags = true
    @State private var copyCount = 0
    @State private var showsCopied = false
    @Environment(\.dismiss) private var dismiss

    /// HEX List and Coolors links read best as one text; everything else
    /// is a file per palette.
    private var isText: Bool {
        selectedFormat == .plainHex || selectedFormat == .coolorsURL
    }

    private var showsTagToggle: Bool {
        selectedFormat.carriesTags && palettes.contains(where: \.hasTags)
    }

    private var fileNames: [String] {
        let ext = selectedFormat.fileExtension
        var used: [String: Int] = [:]
        return palettes.map { palette in
            let base = ExportFiles.slug(palette.name)
            let count = (used[base.lowercased()] ?? 0) + 1
            used[base.lowercased()] = count
            return "\(count == 1 ? base : "\(base)-\(count)").\(ext)"
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                        .padding(.horizontal)
                    formatPicker
                    if showsTagToggle {
                        tagToggle
                            .padding(.horizontal)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    fileList
                        .padding(.horizontal)
                }
                .padding(.top, 4)
                .padding(.bottom, 16)
            }
            .bottomActionBar { actionBar }
            .navigationTitle("Export \(palettes.count) Palettes")
            .navigationBarTitleDisplayMode(.inline)
            .softScrollEdge()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { dismiss() }
                }
            }
            .animation(.snappy(duration: 0.25), value: showsTagToggle)
            .sensoryFeedback(.success, trigger: copyCount)
            .onChange(of: selectedFormat) { showsCopied = false }
            .onChange(of: includeTags) { showsCopied = false }
            #if DEBUG
            .task {
                // `-whatsNewDemo export`: tags off, then on again.
                guard ScreenshotSeed.whatsNewDemo == "export" else { return }
                for value in [false, true] {
                    try? await Task.sleep(for: .seconds(1.4))
                    withAnimation { includeTags = value }
                }
            }
            #endif
        }
    }

    // MARK: - Header

    private var header: some View {
        // Each selected palette as a thin band, stacked like a deck.
        VStack(spacing: 4) {
            ForEach(palettes.prefix(5)) { palette in
                PaletteStrip(colors: palette.colors, height: 14, cornerRadius: 5)
            }
            if palettes.count > 5 {
                Text("and \(palettes.count - 5) more")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(palettes.count) palettes")
    }

    // MARK: - Formats

    private var formatPicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    ForEach(ExportFormatGroup.allCases) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .textCase(.uppercase)
                            HStack(spacing: 8) {
                                ForEach(group.formats) { format in
                                    FormatChip(format: format, isSelected: format == selectedFormat) {
                                        withAnimation(.snappy(duration: 0.25)) { selectedFormat = format }
                                    }
                                    .id(format)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
            .onChange(of: selectedFormat) { _, format in
                withAnimation(.snappy) { proxy.scrollTo(format, anchor: .center) }
            }
            .onAppear { proxy.scrollTo(selectedFormat, anchor: .center) }
        }
    }

    // MARK: - Tags

    private var tagToggle: some View {
        Toggle(isOn: $includeTags) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include Tags")
                        .font(.subheadline.weight(.semibold))
                    Text(selectedFormat.tagSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "tag")
                    .foregroundStyle(.tint)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Files

    /// What comes out: a row per file, or for text formats a row per palette.
    private var fileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: selectedFormat.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isText ? "One text, \(palettes.count) palettes" : "\(palettes.count) \(selectedFormat.fileExtension.uppercased()) files")
                        .font(.subheadline.weight(.semibold))
                    Text(selectedFormat.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(14)

            Divider()

            ForEach(Array(zip(palettes, fileNames).enumerated()), id: \.offset) { index, pair in
                HStack(spacing: 12) {
                    PaletteStrip(colors: pair.0.colors, height: 26, cornerRadius: 7)
                        .frame(width: 52)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(isText ? pair.0.name : pair.1)
                            .font(isText ? .subheadline : .system(.subheadline, design: .monospaced))
                            .lineLimit(1)
                        if includeTags, selectedFormat.carriesTags, pair.0.hasTags {
                            Text(tagList(pair.0))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                if index < palettes.count - 1 {
                    Divider().padding(.leading, 78)
                }
            }
        }
        .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        .animation(.snappy(duration: 0.25), value: selectedFormat)
    }

    private func tagList(_ palette: PaletteViewModel) -> String {
        var seen = Set<String>()
        return palette.paletteColors.compactMap(\.role)
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
            .joined(separator: " · ")
    }

    // MARK: - Actions

    private var actionBar: some View {
        HStack(spacing: 12) {
            if isText {
                Button {
                    UIPasteboard.general.string = combinedText
                    copyCount += 1
                    showsCopied = true
                    let count = copyCount
                    Task {
                        try? await Task.sleep(for: .seconds(1.6))
                        if copyCount == count { showsCopied = false }
                    }
                } label: {
                    Label(showsCopied ? "Copied" : "Copy All",
                          systemImage: showsCopied ? "checkmark" : "doc.on.doc")
                        .fontWeight(.semibold)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
                Button {
                    ShareSheetPresenter.present(items: [combinedText])
                } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .glassButton()
            } else {
                if selectedFormat == .png {
                    Button {
                        PhotoLibrarySaver.saveWithToast(
                            pngs: BatchPNGExport.pngs(for: palettes, includeTags: includeTags).map(\.data))
                    } label: {
                        Label("Save to Photos", systemImage: "square.and.arrow.down")
                            .fontWeight(.semibold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                    }
                    .glassButton()
                }
                Button {
                    shareFiles()
                } label: {
                    Label(selectedFormat == .png ? "Share Images" : "Share Files", systemImage: "square.and.arrow.up")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                }
                .glassButton(prominent: true)
            }
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    /// HEX List: a block per palette, its name then one hex per line.
    /// Coolors: a line per palette, its name then its link.
    private var combinedText: String {
        switch selectedFormat {
        case .coolorsURL:
            palettes.map { "\($0.name): \(PaletteExporter.export($0, as: .coolorsURL))" }
                .joined(separator: "\n")
        default:
            palettes.map { "\($0.name)\n" + PaletteExporter.export($0, as: .plainHex) }
                .joined(separator: "\n\n")
        }
    }

    private func shareFiles() {
        let files: [(data: Data, baseName: String)]
        switch selectedFormat {
        case .png:
            files = BatchPNGExport.pngs(for: palettes, includeTags: includeTags)
        default:
            files = palettes.map { palette in
                (data: Self.fileData(palette, format: selectedFormat, includeTags: includeTags),
                 baseName: ExportFiles.slug(palette.name))
            }
        }
        guard !files.isEmpty, let batch = try? ExportFiles.writeBatch(files, ext: selectedFormat.fileExtension) else {
            ToastManager.shared.show("Unable to create files", icon: "exclamationmark.triangle")
            return
        }
        ShareSheetPresenter.present(items: batch.files, cleanup: batch.folder)
    }

    static func fileData(_ palette: PaletteViewModel, format: PaletteExportFormat, includeTags: Bool) -> Data {
        switch format {
        case .ase: PaletteExporter.aseData(palette)
        case .pdf: PaletteExporter.pdfData(palette, includeTags: includeTags)
        default: Data(PaletteExporter.export(palette, as: format, includeTags: includeTags).utf8)
        }
    }
}

#Preview {
    BatchExportSheet(palettes: [
        PaletteViewModel(name: "Neon Nights", colors: [.purple, .pink, .orange],
                         hexCodes: ["#800080", "#FFC0CB", "#FFA500"],
                         colorNames: ["Purple", "Pink", "Orange"], colorRoles: ["Primary", "", "Accent"]),
        PaletteViewModel(name: "Sea Glass", colors: [.teal, .blue],
                         hexCodes: ["#9AD1D4", "#007EA7"], colorNames: ["Foam", "Harbor"]),
    ])
}
