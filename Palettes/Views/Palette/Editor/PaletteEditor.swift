//
//  PaletteEditor.swift
//  Palettes
//
//  The one palette editor, for New Palette and Edit Palette. It works on a
//  `PaletteDraft`: nothing reaches AppData until the confirm button; the
//  wrapper that presents the editor decides what that does.
//
//  Stacked (a tall container): the palette strip (a preview), its name, the
//  row of color tiles (tap to edit, "−" to remove, hold to reorder), the
//  source switch (Pick · Scan · Library · Harmony) and the add panel, in one
//  vertical scroll view; the panel takes the room left over, never less than
//  it needs.
//  Split (landscape, regular-width, or too short to stack): the strip and
//  caption on one side, the switch and add panel on the other, each side
//  scrolling by itself. With an active fold the sides sit either side of the
//  crease, so controls never land on it.
//

import SwiftUI

enum PaletteEditorRoute: Hashable {
    case edit(UUID)
    case tag(UUID)
}

/// The editor's copy and the sums its layout is made from, kept apart from
/// the view so they can be tested.
enum PaletteEditorCopy {
    /// Shown when an add would take the palette past `PaletteDraft.maximumColors`.
    static let fullMessage = "Palettes hold up to \(PaletteDraft.maximumColors) colors"

    static func caption(colorCount: Int) -> String {
        switch colorCount {
        case 1: "1 color \u{00B7} add one more to create"
        case PaletteDraft.maximumColors...: "\(colorCount) colors \u{00B7} full"
        default: "\(colorCount) colors"
        }
    }

    /// Split layout: New Palette keeps the name (and the color row under it)
    /// under the strip; Edit Palette puts them on the controls side, so the
    /// strip alone fills the left half (like Edit Color's swatch).
    static func nameBelongsToVisualColumn(isCreating: Bool) -> Bool { isCreating }

    /// Vertical padding around the stacked content (8 above, 20 below).
    static let stackedPadding: CGFloat = 28

    /// What the stacked layout's non-scrolling top block needs: the strip, the
    /// name field (with the color row, when there are colors), the source
    /// switch, the gaps and the padding. The add panel
    /// is left out on purpose: stacked scrolls, so the panel's floor never
    /// forces split. Callers pass `@ScaledMetric` heights.
    static func minStackedHeight(strip: CGFloat, name: CGFloat, picker: CGFloat, spacing: CGFloat) -> CGFloat {
        strip + name + picker + spacing * 2 + stackedPadding
    }
}

struct PaletteEditor: View {
    enum Mode: Equatable {
        case create
        case edit(paletteID: UUID)
    }

    let mode: Mode
    /// Called with the draft, the name to save it under (the typed name,
    /// else the suggestion) and a photo chosen in Scan to save with it (nil
    /// when there is none, or it is the palette's saved one). The presenter
    /// validates, saves and dismisses.
    var onConfirm: (PaletteDraft, _ resolvedName: String, _ photo: UIImage?) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var appData: AppData

    @State private var draft: PaletteDraft
    /// What the editor opened with, to tell whether anything changed.
    @State private var original: PaletteDraft
    @State private var selection: UUID?
    @State private var path: [PaletteEditorRoute] = []
    /// Used when the name is left blank; recomputed as the colors change.
    @State private var suggestedName = ""
    @State private var showDiscardConfirmation = false
    /// Colors that just filled an empty palette, each with its place in the
    /// entrance stagger (see FirstFillStagger). Emptied once it has played.
    @State private var entrance: [UUID: Int] = [:]
    @FocusState private var nameFocused: Bool
    /// A text field in the add panel (Pick's name, Library's search) has focus;
    /// the scroll views then bring the panel into view above the keyboard.
    @State private var panelFieldFocused = false

    // Content-based sizes (scaled with Dynamic Type) the stacked/split
    // decision and the panel's floor are made from.
    /// The strip with its caption.
    @ScaledMetric(relativeTo: .body) private var stripBlockHeight: CGFloat = 100
    @ScaledMetric(relativeTo: .body) private var nameHeight: CGFloat = 44
    /// The name field's text size, scaled so the field and `nameHeight` agree.
    @ScaledMetric(relativeTo: .body) private var nameFontSize: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var pickerHeight: CGFloat = 32
    /// What the add panel needs to stay usable (Library's search, a few cards
    /// and the Add button).
    @ScaledMetric(relativeTo: .body) private var panelMinHeight: CGFloat = 260
    @AppStorage("paletteAddSource") private var sourceRaw = PaletteAddSource.pick.rawValue
    /// True once, when Scan Palette opened this sheet (see QuickActions.swift).
    @Environment(\.consumeScanRequest) private var consumeScanRequest
    /// Set when the Scan source should open the camera by itself.
    @State private var scanOnAppear = false
    /// Scan's photo, its colors' spots and a load in flight. Here rather
    /// than in the add panel, so a saved photo can be reopened and a new one
    /// saved. A reference type in @State: the editor doesn't redraw on every
    /// change to it.
    @State private var scan = PaletteScanSession()
    /// The source this editing session shows instead of the remembered one
    /// (Scan, for a palette made from a photo), until the user picks another.
    @State private var sourceOverride: PaletteAddSource?

    private static let blockSpacing: CGFloat = 12
    private static let panelID = "addPanel"

    init(mode: Mode, draft: PaletteDraft, onConfirm: @escaping (PaletteDraft, String, UIImage?) -> Void) {
        self.mode = mode
        self.onConfirm = onConfirm
        _draft = State(initialValue: draft)
        _original = State(initialValue: draft)
    }

    private var isCreating: Bool { mode == .create }
    private var hasChanges: Bool { draft != original }

    private var minStackedHeight: CGFloat {
        PaletteEditorCopy.minStackedHeight(
            strip: stripBlockHeight,
            name: nameHeight + (draft.colors.isEmpty ? 0 : PaletteColorRow.height + Self.blockSpacing),
            picker: pickerHeight,
            spacing: Self.blockSpacing
        )
    }

    private var source: Binding<PaletteAddSource> {
        Binding(
            get: { sourceOverride ?? PaletteAddSource(rawValue: sourceRaw) ?? .pick },
            set: {
                sourceOverride = nil
                sourceRaw = $0.rawValue
            }
        )
    }

    /// Library keeps its Add button at the bottom of the sheet: the column
    /// holding the panel stays the sheet's height and the grid scrolls inside
    /// it, instead of the whole column scrolling the button away.
    private var panelFitsViewport: Bool { source.wrappedValue == .library }

    private var nameHint: String {
        suggestedName.isEmpty ? "Names the palette" : "Leave blank to use \(suggestedName)"
    }

    /// Rows and bands moving to make or close room. Reduce Motion: no layout
    /// movement at all (nil); the first-fill entrance fades by itself.
    private var appendAnimation: Animation? {
        reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)
    }

    var body: some View {
        NavigationStack(path: $path) {
            SheetLayoutReader(minStackedHeight: minStackedHeight) { layout, fold in
                // A fold always wins: a crease across stacked content would
                // leave it scrolling over the crease.
                if let fold {
                    FoldSplit(fold: fold) {
                        visualColumn
                    } controls: {
                        controlsColumn
                    }
                } else {
                    switch layout {
                    case .stacked:
                        FillingScroll(revealID: Self.panelID, revealWhen: panelFieldFocused, fitsViewport: panelFitsViewport) {
                            VStack(spacing: Self.blockSpacing) {
                                stripBlock(fillsHeight: false)
                                nameAndColors
                                sourcePicker
                                addPanel
                            }
                            .padding(.horizontal)
                            .padding(.top, 8)
                            .padding(.bottom, 20)
                        }
                    case .split:
                        HStack(spacing: 0) {
                            visualColumn.frame(maxWidth: .infinity)
                            controlsColumn.frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(isCreating ? "New Palette" : "Edit Palette")
            .navigationBarTitleDisplayMode(.inline)
            .solidSheetBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SheetCancelButton { cancel() }
                        .confirmationDialog(
                            isCreating ? "Discard this palette?" : "Discard changes?",
                            isPresented: $showDiscardConfirmation,
                            titleVisibility: .visible
                        ) {
                            Button(isCreating ? "Discard Palette" : "Discard Changes", role: .destructive) {
                                ToastManager.shared.dismissUndo()
                                dismiss()
                            }
                            Button("Keep Editing", role: .cancel) {}
                        }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(kind: isCreating ? .create : .save) { confirm() }
                        .disabled(!draft.canSave)
                }
            }
            .navigationDestination(for: PaletteEditorRoute.self) { route in
                destination(for: route)
            }
        }
        // Sheets cover the app-root toast overlay, so host one here too.
        .toastOverlay()
        // A swipe down mustn't silently throw away changes; Cancel asks first.
        .interactiveDismissDisabled(hasChanges)
        .onAppear {
            updateSuggestedName()
            if isCreating, consumeScanRequest() {
                sourceRaw = PaletteAddSource.scan.rawValue
                scanOnAppear = true
            }
            openSavedPhoto()
            #if DEBUG
            // -scanDemoPhoto <file>: New Palette starts on Scan with that
            // photo loaded, for recording What's New without the photo picker.
            if isCreating, let path = UserDefaults.standard.string(forKey: "scanDemoPhoto"),
               let photo = UIImage(contentsOfFile: path) {
                sourceOverride = .scan
                scan.load(photo: photo)
            }
            #endif
        }
        // A pending Undo mustn't outlive the draft it would act on.
        .onDisappear { ToastManager.shared.dismissUndo() }
        .onChange(of: draft.colors.map(\.hex)) { _, _ in
            updateSuggestedName()
        }
    }

    // MARK: - Columns

    /// Split's first side: the strip (as tall as the side allows) with its
    /// caption, and the name and color row when creating. Scrolls when a short container can't fit them.
    private var visualColumn: some View {
        FillingScroll {
            VStack(spacing: Self.blockSpacing) {
                stripBlock(fillsHeight: true)
                if PaletteEditorCopy.nameBelongsToVisualColumn(isCreating: isCreating) { nameAndColors }
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }

    /// Split's second side: the name and color row (when editing), the source switch and the
    /// add panel.
    private var controlsColumn: some View {
        FillingScroll(revealID: Self.panelID, revealWhen: panelFieldFocused, fitsViewport: panelFitsViewport) {
            VStack(spacing: Self.blockSpacing) {
                if !PaletteEditorCopy.nameBelongsToVisualColumn(isCreating: isCreating) { nameAndColors }
                sourcePicker
                addPanel
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .padding(.bottom, 20)
        }
    }

    private var sourcePicker: some View {
        Picker("Add colors from", selection: source) {
            ForEach(PaletteAddSource.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .sensoryFeedback(.selection, trigger: sourceRaw)
    }

    /// Takes the room the scroll view has left, but never less than it needs
    /// (so a short container scrolls instead of squeezing the Library's cards).
    private var addPanel: some View {
        PaletteAddPanel(
            draft: draft,
            scan: scan,
            selection: $selection,
            source: source.wrappedValue,
            fieldFocused: $panelFieldFocused,
            onAdd: { add($0) },
            onScan: addScanned,
            onPicked: applyPicked,
            onRemovePhoto: removePhoto,
            onRemoveHarmony: removeHarmony,
            startScan: $scanOnAppear
        )
        .frame(maxHeight: .infinity)
        .frame(minHeight: panelMinHeight)
        .id(Self.panelID)
    }

    private var nameField: some View {
        TextField("", text: $draft.name)
            .font(.system(size: nameFontSize, weight: .medium))
            .legiblePlaceholder(suggestedName.isEmpty ? "Palette Name" : suggestedName, isEmpty: draft.name.isEmpty)
            .submitLabel(.done)
            .autocorrectionDisabled()
            .focused($nameFocused)
            .onSubmit { nameFocused = false }
            .padding(.horizontal)
            .padding(.vertical, 10)
            .liquidGlass(.regular, in: .rect(cornerRadius: 16))
            .accessibilityLabel("Palette name")
            .accessibilityHint(nameHint)
    }

    /// The name with the palette's color tiles under it.
    private var nameAndColors: some View {
        VStack(spacing: Self.blockSpacing) {
            nameField
            if !draft.colors.isEmpty {
                PaletteColorRow(
                    draft: $draft,
                    selection: $selection,
                    entrance: entrance,
                    onEdit: { path.append(.edit($0)) },
                    onTag: { path.append(.tag($0)) },
                    onRemove: { index, color in showUndo(for: color, at: index) }
                )
                .transition(.opacity)
            }
        }
    }

    // MARK: - Strip

    /// The palette as it will look, with its caption.
    /// `fillsHeight`: take whatever height the column has (split), else the
    /// strip's own.
    private func stripBlock(fillsHeight: Bool) -> some View {
        VStack(spacing: 6) {
            if draft.colors.isEmpty {
                emptyPreview(fillsHeight: fillsHeight)
            } else {
                PaletteStripPreview(colors: draft.colors, entrance: entrance, fillsHeight: fillsHeight)
                // On a first fill the bands fade in themselves; the strip's own
                // fade would multiply with band 0's.
                .transition(entrance.isEmpty ? .opacity : .identity)
            }

            // The caption is always laid out, so the first color doesn't move
            // the list.
            captionText
            .font(.footnote)
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var captionText: some View {
        Text(PaletteEditorCopy.caption(colorCount: draft.colors.count))
            .opacity(draft.colors.isEmpty ? 0 : 1)
            .accessibilityHidden(draft.colors.isEmpty)
    }

    private func emptyPreview(fillsHeight: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "swatchpalette")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("Add at least 2 colors to build your palette")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: PaletteStripPreview.height, maxHeight: fillsHeight ? .infinity : PaletteStripPreview.height)
        .liquidGlass(.regular, in: .rect(cornerRadius: 16))
        // Vanish instantly when the first color arrives, so a fading glass
        // rim doesn't read as a stray hairline over the strip.
        .transition(.asymmetric(insertion: .opacity, removal: .identity))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Empty palette. Add at least 2 colors to build your palette.")
    }

    // MARK: - Pages

    @ViewBuilder
    private func destination(for route: PaletteEditorRoute) -> some View {
        switch route {
        case .edit(let id):
            EditColorPage(draft: $draft, id: id) { path.append(.tag(id)) }
        case .tag(let id):
            RoleList(
                current: draft.colors.first(where: { $0.id == id })?.role,
                onSelect: { role in
                    draft.setRole(role, for: id)
                    if !path.isEmpty { path.removeLast() }
                },
                onTagRenamed: { old, new in
                    // The tag is renamed app-wide, saved palettes included;
                    // the draft (and what it's compared with) follows.
                    draft.renameRole(old, to: new)
                    original.renameRole(old, to: new)
                },
                onTagDeleted: { name in
                    draft.clearRole(name)
                    original.clearRole(name)
                }
            )
            .navigationTitle("Tag")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: - Draft

    /// Colors from the add panel are appended (duplicates by hex skipped). An
    /// empty palette takes them as they are, which is the same thing. A new
    /// Scan photo's colors take the place of the previous photo's (`replacing`).
    @discardableResult
    private func add(_ colors: [PaletteColor], replacing ids: Set<UUID> = []) -> [UUID] {
        let kept = draft.colors.count(where: { !ids.contains($0.id) })
        let keptHexes = Set(draft.colors.filter { !ids.contains($0.id) }.map { $0.hex.uppercased() })
        let novel = Set(colors.map { $0.hex.uppercased() }).subtracting(keptHexes).count
        var result = (index: 0, added: 0)
        var staggered: [UUID: Int] = [:]
        var inserted: [UUID] = []
        if let selection, ids.contains(selection) { self.selection = nil }
        withAnimation(appendAnimation) {
            result = draft.replace(ids, with: colors)
            inserted = draft.colors[result.index ..< result.index + result.added].map(\.id)
            // Set in the same update that inserts the views, so they start hidden.
            staggered = FirstFillStagger.plan(existingCount: kept, added: inserted)
            // Only a real plan replaces the current one, so a quick second
            // add doesn't cut a running entrance short.
            if !staggered.isEmpty { entrance = staggered }
        }
        if result.added < novel {
            ToastManager.shared.show(PaletteEditorCopy.fullMessage, icon: "info.circle")
        } else if result.added == 0 {
            ToastManager.shared.show("Already in this palette", icon: "info.circle")
        }
        if !staggered.isEmpty { clearEntrance(staggered) }
        return inserted
    }

    /// A Scan photo's colors. When they take the place of another photo's
    /// (Change Photo), one Undo brings back the old photo and its colors,
    /// where they were.
    private func addScanned(_ colors: [PaletteColor], replacing ids: Set<UUID>) {
        let taken = draft.colors.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (index: $0.offset, color: $0.element) }
        let inserted = add(colors, replacing: ids)
        guard !taken.isEmpty else { return }
        ToastManager.shared.show(taken.count == 1 ? "Photo changed, 1 color replaced" : "Photo changed, \(taken.count) colors replaced",
                                 icon: "photo") {
            withAnimation(appendAnimation) {
                for id in inserted { draft.remove(id: id) }
                for entry in taken.sorted(by: { $0.index < $1.index }) { _ = draft.reinsert(entry.color, at: entry.index) }
            }
            if let selection, inserted.contains(selection) { self.selection = nil }
            scan.revertPhotoChange()
        }
    }

    /// Scan's Remove: the photo's colors come out too; Undo puts both back.
    private func removePhoto(_ removed: PaletteScanSession.Removed, undo: @escaping () -> Void) {
        removeColors(removed.colorIDs, message: "Photo removed", icon: "trash.fill", onUndo: undo)
    }

    /// Takes the colors out in one animation and offers one Undo that puts
    /// them all back where they were.
    private func removeColors(_ ids: Set<UUID>, message: String, icon: String = "trash.fill", onUndo: (() -> Void)? = nil) {
        let taken = draft.colors.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (index: $0.offset, color: $0.element) }
        withAnimation(appendAnimation) {
            for entry in taken { draft.remove(id: entry.color.id) }
        }
        if let selection, ids.contains(selection) { self.selection = nil }
        guard !taken.isEmpty || onUndo != nil else { return }
        ToastManager.shared.show(message, icon: icon) {
            withAnimation(appendAnimation) {
                // Ascending index order, so each lands where it was.
                for entry in taken.sorted(by: { $0.index < $1.index }) { _ = draft.reinsert(entry.color, at: entry.index) }
            }
            onUndo?()
        }
    }

    /// Editing a palette made from a photo: the photo comes back in Scan,
    /// which the editor opens on, with every color pickable on it again.
    private func openSavedPhoto() {
        guard case .edit(let id) = mode, scan.image == nil,
              let photo = appData.sourceImage(forPalette: id) else { return }
        scan.openSaved(image: photo, colors: draft.colors)
        sourceOverride = .scan
    }

    /// What Scan's picker changed: removed colors come out (with Undo),
    /// moved ones take their new values and new ones are appended.
    private func applyPicked(_ result: PalettePhotoPickResult) {
        applyMoved(result.changed)
        if !result.added.isEmpty {
            scan.adopt(Dictionary(result.added.compactMap { color in
                result.points[color.id].map { (color.id, $0) }
            }) { first, _ in first })
            add(result.added)
        }
        // Last, so its Undo isn't replaced by a notice about the others.
        if !result.removed.isEmpty {
            removeColors(result.removed, message: result.removed.count == 1 ? "Color removed" : "Colors removed")
        }
    }

    /// Colors moved in Scan's picker take their new values, unless that would
    /// give the palette the same hex twice; those keep what they had.
    private func applyMoved(_ picked: [PaletteColor]) {
        guard !picked.isEmpty else { return }
        var finalHex = Dictionary(uniqueKeysWithValues: draft.colors.map { ($0.id, $0.hex.uppercased()) })
        for color in picked where finalHex[color.id] != nil { finalHex[color.id] = color.hex.uppercased() }
        var skipped = 0
        withAnimation(appendAnimation) {
            for color in picked where finalHex[color.id] != nil {
                let taken = finalHex.contains { $0.key != color.id && $0.value == color.hex.uppercased() }
                if taken {
                    skipped += 1
                } else {
                    draft.update(id: color.id, color: color.color, hex: color.hex, name: color.name)
                }
            }
        }
        if skipped > 0 {
            ToastManager.shared.show("Already in this palette", icon: "info.circle")
        }
    }

    /// Drops the entrance plan once it has played, so a row that scrolls into
    /// view later doesn't animate in again.
    private func clearEntrance(_ plan: [UUID: Int]) {
        let wait = FirstFillStagger.totalDuration(count: plan.count)
        Task {
            try? await Task.sleep(for: .seconds(wait + 0.1))
            for id in plan.keys { entrance[id] = nil }
        }
    }

    /// Remove the draft colors with the harmony's hexes (PaletteDraft keeps
    /// each hex once), as one removal with one Undo.
    private func removeHarmony(_ hexes: [String]) {
        let keys = Set(hexes.map { $0.uppercased() })
        let ids = Set(draft.colors.filter { keys.contains($0.hex.uppercased()) }.map(\.id))
        guard !ids.isEmpty else { return }
        removeColors(ids, message: ids.count == 1 ? "Color removed" : "Harmony removed")
    }

    /// Remove → Undo puts the color back where it was, role included.
    private func showUndo(for color: PaletteColor, at index: Int) {
        ToastManager.shared.show("Color removed", icon: "trash.fill") {
            // Something added since may have taken the hex or the role; the
            // draft sorts both out.
            withAnimation(appendAnimation) { _ = draft.reinsert(color, at: index) }
        }
    }

    private func updateSuggestedName() {
        let hexes = draft.colors.map(\.hex)
        guard hexes.count >= 2 else {
            suggestedName = ""
            return
        }
        var editingID: UUID?
        if case .edit(let id) = mode { editingID = id }
        suggestedName = PaletteNamer.descriptiveName(
            forHexes: hexes,
            existingNames: appData.palettes.filter { $0.id != editingID }.map(\.name)
        )
    }

    // MARK: - Actions

    private func cancel() {
        if hasChanges {
            showDiscardConfirmation = true
        } else {
            ToastManager.shared.dismissUndo()
            dismiss()
        }
    }

    private func confirm() {
        guard draft.canSave else { return }
        ToastManager.shared.dismissUndo()
        onConfirm(draft, draft.resolvedName(suggestion: suggestedName), scan.photoToSave(keeping: draft.colors))
    }
}

// MARK: - Edit Color page

/// Edit Color for one band, pushed inside the editor. The composer works on
/// its own copy; each change goes into the draft unless it would give the
/// palette the same hex twice, which shows the usual inline notice instead.
private struct EditColorPage: View {
    @Binding var draft: PaletteDraft
    let id: UUID
    let onTag: () -> Void

    @State private var color: Color
    @State private var name: String

    init(draft: Binding<PaletteDraft>, id: UUID, onTag: @escaping () -> Void) {
        _draft = draft
        self.id = id
        self.onTag = onTag
        let entry = draft.wrappedValue.colors.first { $0.id == id }
        _color = State(initialValue: entry?.color ?? .gray)
        _name = State(initialValue: entry?.name ?? "")
        originalHex = entry?.hex ?? ""
    }

    /// The color's hex when the editor opened, for the naming policy.
    private let originalHex: String

    private var hex: String { ColorComposer.hexKey(color) }

    private var isDuplicate: Bool {
        draft.colors.contains { $0.id != id && $0.hex.caseInsensitiveCompare(hex) == .orderedSame }
    }

    var body: some View {
        ColorComposer(
            color: $color,
            name: $name,
            tinted: true,
            naming: .followsIfAuto(originalHex: originalHex),
            extraTakenNames: Set(draft.colors.filter { $0.id != id }.map(\.name)),
            notice: isDuplicate ? "Already in this palette" : nil,
            tag: (role: draft.colors.first(where: { $0.id == id })?.role, onTap: onTag)
        )
        .navigationTitle("Edit Color")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: color) { _, _ in apply() }
        .onChange(of: name) { _, _ in apply() }
    }

    private func apply() {
        guard let entry = draft.colors.first(where: { $0.id == id }) else { return }
        if isDuplicate {
            draft.update(id: id, color: entry.color, hex: entry.hex, name: name)
        } else {
            draft.update(id: id, color: color, hex: hex, name: name)
        }
    }
}

#Preview {
    PaletteEditor(mode: .create, draft: PaletteDraft(), onConfirm: { _, _, _ in })
        .environmentObject(AppData(inMemory: true))
}

/// A vertical scroll view whose content is at least as tall as the view, so
/// flexible children (the add panel, a tall strip) fill the room there is and
/// the rest scrolls. Bounces only when the content overflows.
/// (The panel's own list scrolls inside this on the same axis; at the panel's
/// floor height the two don't fight in practice, and the inner one wins touches
/// that start on it.)
private struct FillingScroll<Content: View>: View {
    /// When `revealWhen` turns true, scrolls the child with `.id(revealID)` to
    /// the top so a focused field in it clears the keyboard.
    var revealID: String?
    var revealWhen = false
    /// The content is exactly as tall as the view (it doesn't scroll), so a
    /// child with its own scroll view keeps whatever sits below it in view.
    var fitsViewport = false
    @ViewBuilder var content: Content

    @State private var viewport: CGFloat = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                content
                    .frame(minHeight: viewport, maxHeight: fitsViewport ? viewport : nil)
            }
            .onChange(of: revealWhen) { _, now in
                guard now, let revealID else { return }
                // The keyboard is still arriving; scroll once it has room.
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    withAnimation { proxy.scrollTo(revealID, anchor: .top) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
    }
}
