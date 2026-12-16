import SwiftUI

/// "New Palette" sheet: the shared `PaletteEditor` on an empty draft (or one
/// seeded with `preselectedColor` or `preselectedColors`). Create checks for an existing palette with
/// the same colors or name before saving.
struct NewPaletteView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var appData: AppData

    var preselectedColor: ColorViewModel? = nil
    /// Colors picked in the Colors tab's select mode, in the order picked.
    var preselectedColors: [ColorViewModel] = []

    @State private var pending: (draft: PaletteDraft, name: String, photo: UIImage?)?
    @State private var showDuplicateAlert = false
    @State private var showNameDuplicateAlert = false
    @State private var duplicateOfName = ""

    private var seed: PaletteDraft {
        let picked = preselectedColor.map { [$0] } ?? preselectedColors
        return PaletteDraft(colors: picked.prefix(PaletteDraft.maximumColors).map {
            PaletteColor(color: $0.color, hex: $0.HEX, name: $0.name)
        })
    }

    var body: some View {
        PaletteEditor(mode: .create, draft: seed, onConfirm: create)
            .alert("Palette Already Exists", isPresented: $showDuplicateAlert) {
                Button("Save Anyway") { performCreate() }
                Button("Cancel", role: .cancel) { pending = nil }
            } message: {
                Text("A palette with these colors already exists as \"\(duplicateOfName)\".")
            }
            .alert("Name Already Exists", isPresented: $showNameDuplicateAlert) {
                Button("Save Anyway") { performCreate() }
                Button("Cancel", role: .cancel) { pending = nil }
            } message: {
                Text("A palette named \"\(duplicateOfName)\" already exists.")
            }
    }

    private func create(_ draft: PaletteDraft, name: String, photo: UIImage?) {
        guard draft.canSave else { return }
        pending = (draft, name, photo)

        if let existing = appData.existingPalette(matching: draft.colors.map(\.hex)) {
            duplicateOfName = existing.name
            showDuplicateAlert = true
            return
        }
        if let existing = appData.existingPalette(named: name) {
            duplicateOfName = existing.name
            showNameDuplicateAlert = true
            return
        }
        performCreate()
    }

    private func performCreate() {
        guard let (draft, name, photo) = pending else { return }
        let colors = draft.finalizedColors()
        let palette = PaletteViewModel(name: name, paletteColors: colors)
        withAnimation {
            appData.palettes.append(palette)
            appData.addPaletteColorsToLibrary(colors, isGenerated: false)
        }
        // Kept with the palette, so editing it can pick from the photo again.
        if let photo { appData.setSourceImage(photo, forPalette: palette.id) }
        dismiss()
    }
}

// MARK: - Preview

#Preview {
    NewPaletteView()
        .environmentObject(AppData(inMemory: true))
}
