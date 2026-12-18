import SwiftUI
import FoundationModels
import Foundation

@available(iOS 26.0, *)
struct GenerateView: View {
    @EnvironmentObject var appData: AppData
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The form keeps its settings between generations while this tab is
    /// shown, and starts fresh once the person moves to another tab.
    @Environment(\.selectedTab) private var selectedTab

    private enum Phase { case form, generating, result }
    @State private var phase: Phase = .form
    @Namespace private var orbNamespace

    // Form state
    @State private var paletteSize: Int? = nil  // nil = Auto
    @State private var colorsFadeLeading = false
    @State private var colorsFadeTrailing = true
    @State private var selectedColorIDs: Set<UUID> = []
    @State private var mode: GenerationMode = .auto
    @State private var vibeDescription = ""
    @FocusState private var vibeFocused: Bool
    /// The stage's size, for its orientation and the generating orb's size.
    /// Held while the vibe field is focused (see `stage`).
    @State private var stageSize: CGSize = .zero
    /// The latest measured size, applied to `stageSize` once the field
    /// lets go of focus.
    @State private var measuredStageSize: CGSize = .zero
    /// iPhone Duo half open (see `FoldCompat`): the orb takes the side before
    /// the crease and the controls the side after it.
    @State private var fold: Fold?

    // Generation state
    @State private var arrivedColors: [Color] = []
    /// How many colors this run makes, once known: the user's size, the
    /// refined palette's, or (Auto) the size the brief settles on. The swatch
    /// row shows no empty slots until then, so it never promises 6 and fills 4.
    @State private var plannedSize: Int?
    @State private var generationTask: Task<Void, Never>?
    /// The model's names, arriving after the result is shown on fallback
    /// names. Owned here so a new generation or leaving the result stops it.
    @State private var lateNamingTask: Task<Void, Never>?
    /// The palette as the result was first shown, so late names replace
    /// only what the user hasn't edited since.
    @State private var shownResult: PaletteViewModel?

    // Result state (editable draft). A single `PaletteColor` array is the
    // sole source of truth here — no parallel colors/hexCodes/colorNames
    // arrays to keep aligned by index, and roles ride along for free.
    @State private var resultName = ""
    @State private var resultPaletteColors: [PaletteColor] = []
    @State private var pendingRefinement = ""
    /// What the shown result was built from, so a described change edits it
    /// rather than starting over.
    @State private var resultRecipe: GenerationRecipe?
    /// Changes applied to the shown result, oldest first; they name it.
    @State private var appliedChanges: [String] = []
    @State private var showDuplicateAlert = false
    @State private var showNameDuplicateAlert = false
    @State private var duplicateOfName = ""
    /// Save and Regenerate: generate again once the save goes through,
    /// including after a duplicate alert's Save Anyway.
    @State private var regeneratesAfterSave = false

    private let sizeOptions = [2, 4, 6, 8, 10, 12]
    private let formOrbDiameter: CGFloat = 156

    /// The simulator can't run Apple Intelligence; show the form there so the
    /// flow stays developable. Devices still gate on real availability.
    private var isModelAvailable: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
        #endif
    }

    /// In landscape the bars run down one side; the generating orb and the
    /// result centre on the screen there, this far from both edges (enough
    /// to clear a side bar).
    private var screenMargin: CGFloat? {
        isPortrait ? nil : 88
    }

    /// The stage is taller than it is wide (or hasn't been measured yet).
    private var isPortrait: Bool {
        stageSize == .zero || stageSize.height > stageSize.width
    }

    /// A wide, short stage (an iPhone, or iPhone Duo's outer display, in
    /// landscape), where `splitForm` packs its controls tighter.
    private var isWideAndShort: Bool {
        !isPortrait && (verticalSizeClass == .compact || stageSize.height < 500)
    }

    /// iPad and iPhone Duo in portrait at full size: every color is shown in
    /// a grid that scrolls under the options (`gridForm`), instead of a strip.
    private var showsColorGrid: Bool {
        horizontalSizeClass == .regular && verticalSizeClass == .regular && isPortrait
    }

    private var selectedColors: [Color] {
        appData.colors.filter { selectedColorIDs.contains($0.id) }.map { $0.color }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isModelAvailable {
                    stage
                        .featureIntro(.generate)
                } else if case .unavailable(let reason) = SystemLanguageModel.default.availability {
                    unavailableView(for: reason)
                }
            }
            .background {
                // Only the result flows through its palette's colors; the form
                // and generating stages stay plain, with just the orb's glow.
                if phase == .result {
                    LiquidGradientView(
                        speed: 0.25,
                        intensity: 0.22,
                        colors: resultPaletteColors.map(\.color)
                    )
                    .blur(radius: 60)
                    .ignoresSafeArea()
                }
            }
            .navigationTitle(phase == .form ? "Generate" : "")
            // Folded, the orb needs the height a large title would take.
            .navigationBarTitleDisplayMode(fold == nil ? .automatic : .inline)
            // Kept in landscape: bringing the bar back for the result moved the
            // side insets a moment after the result appeared, so it jumped over.
            .toolbar {
                // The bar is hidden while generating in portrait, and the
                // result view has its own controls.
                if phase == .form {
                    ToolbarItem(placement: .topBarLeading) {
                        SettingsToolbarButton()
                    }
                }
            }
            .toolbar(phase == .generating && isPortrait ? .hidden : .automatic, for: .navigationBar)
            .toolbar(phase == .form ? .automatic : .hidden, for: .tabBar)
            .onAppear {
                consumePendingColor()
                #if DEBUG
                if let names = ScreenshotSeed.generateSelection {
                    selectedColorIDs = Set(appData.colors.filter { names.contains($0.name) }.map(\.id))
                }
                if ScreenshotSeed.whatsNewDemo == "regenerate", phase == .form {
                    // Generate, then Save and Regenerate 16 s after launch,
                    // once recording has started on the first result.
                    Task {
                        let start = ContinuousClock.now
                        try? await Task.sleep(for: .seconds(1))
                        startGeneration()
                        while phase != .result || ContinuousClock.now - start < .seconds(16) {
                            try? await Task.sleep(for: .milliseconds(200))
                        }
                        regeneratesAfterSave = true
                        saveResult()
                    }
                }
                #endif
            }
            .onChange(of: appData.pendingGenerateColorID) {
                consumePendingColor()
            }
            .onChange(of: selectedTab) { old, new in
                // Leaving the tab ends the session: the next visit starts
                // from a fresh form. A result or a run in progress is left
                // alone (the tab bar is hidden then; only a link gets here).
                if old == .generate, new != .generate, phase == .form {
                    resetForm()
                }
            }
        }
    }

    // MARK: - Stage (form / generating / result)

    private var stage: some View {
        stageContent
            // Measured without the keyboard: with it up, an iPhone's stage is
            // wider than tall, which read as landscape and swapped the form
            // for the split layout, rebuilding the vibe field and dropping its
            // focus (so the keyboard never stayed up). The size is also held
            // while the field is focused, so the layout can't swap under it
            // even where the keyboard still reaches the measurement.
            .background {
                Color.clear
                    .ignoresSafeArea(.keyboard)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                        measuredStageSize = size
                        if !vibeFocused { stageSize = size }
                    }
            }
            .onChange(of: vibeFocused) { _, focused in
                if !focused { stageSize = measuredStageSize }
            }
            .onFoldChange { newFold in
                withAnimation(.smooth(duration: 0.35)) { fold = newFold }
            }
            .alert("Palette Already Exists", isPresented: $showDuplicateAlert) {
                Button("Save Anyway") { performSave() }
                Button("Cancel", role: .cancel) { regeneratesAfterSave = false }
            } message: {
                Text("A palette with these colors already exists as \"\(duplicateOfName)\".")
            }
            .alert("Name Already Exists", isPresented: $showNameDuplicateAlert) {
                Button("Save Anyway") { performSave() }
                Button("Cancel", role: .cancel) { regeneratesAfterSave = false }
            } message: {
                Text("A palette named \"\(duplicateOfName)\" already exists.")
            }
    }

    private var stageContent: some View {
        ZStack {
            formContent
                .opacity(phase == .form ? 1 : 0)
                .allowsHitTesting(phase == .form)

            if phase == .result {
                GenerationResultView(
                    name: $resultName,
                    paletteColors: $resultPaletteColors,
                    onBack: {
                        cancelLateNaming()
                        resultRecipe = nil
                        appliedChanges = []
                        withAnimation(.smooth(duration: 0.5)) { phase = .form }
                    },
                    onRegenerate: {
                        pendingRefinement = ""
                        resultRecipe = nil
                        appliedChanges = []
                        startGeneration()
                    },
                    onDescribeChange: { change in
                        pendingRefinement = change
                        startGeneration()
                    },
                    onSave: {
                        regeneratesAfterSave = false
                        saveResult()
                    },
                    onSaveAndRegenerate: {
                        regeneratesAfterSave = true
                        saveResult()
                    },
                    screenMargin: screenMargin,
                    styleName: resultRecipe?.style?.displayName
                )
                .environmentObject(appData)
                .transition(.blurReplace)
            }

            // Generation gives the orb room to become the waiting moment.
            if phase == .generating {
                generatingOrb
            }
        }
    }

    /// The orb, then the same copy and filling swatch row as onboarding.
    /// Stacked and centred on the stage; side by side only when the stage is
    /// too short for the stack (iPhone in landscape, iPhone Duo's outer
    /// display). Folded, the orb takes the side before the crease and the
    /// copy the side after it.
    @ViewBuilder
    private var generatingOrb: some View {
        if let fold {
            FoldSplit(fold: fold) {
                generationOrb(diameter: foldedOrbDiameter(fold))
            } controls: {
                generationCopy
                    .frame(maxWidth: 360)
            }
        } else {
            let sideBySide = !isPortrait && stageSize.height < 520
            let layout = sideBySide
                ? AnyLayout(HStackLayout(spacing: 40))
                : AnyLayout(VStackLayout(spacing: 28))
            layout {
                generationOrb(diameter: generatingOrbDiameter(sideBySide: sideBySide))
                generationCopy
                    .frame(maxWidth: sideBySide ? 360 : nil)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            // In landscape the bars sit on one side; centre on the screen.
            .centeredOnScreen(margin: screenMargin)
        }
    }

    private func generationOrb(diameter: CGFloat) -> some View {
        GenerationOrbView(
            colors: arrivedColors,
            showsProgress: true
        )
        .matchedGeometryEffect(id: "orb", in: orbNamespace)
        .frame(width: diameter, height: diameter)
        // Above the text: stretched over it, the glass bends it.
        .zIndex(1)
    }

    private var generationCopy: some View {
        VStack(spacing: 20) {
            OnboardingStepText(title: "Mixing your palette", subtitle: generationStatusText)
            GenerationSwatchRow(colors: arrivedColors, expected: plannedSize ?? 0)
                .frame(maxWidth: 360, minHeight: 44)
                .animation(.smooth(duration: 0.3), value: plannedSize)
        }
        .padding(.horizontal, 24)
        .transition(.blurFade)
    }

    /// 300 pt where there's room, shrinking with the stage so the orb and its
    /// copy always fit together.
    private func generatingOrbDiameter(sideBySide: Bool) -> CGFloat {
        guard stageSize != .zero else { return 300 }
        let fit = sideBySide
            ? min(stageSize.height * 0.7, stageSize.width * 0.4)
            : min(stageSize.width * 0.7, stageSize.height * 0.45)
        return min(300, max(160, fit))
    }

    // MARK: - Form

    @ViewBuilder
    private var formContent: some View {
        if let split = formSplit {
            splitForm(split)
        } else if showsColorGrid {
            gridForm
        } else {
            stackedForm
        }
    }

    /// Where the form splits into orb and controls: iPhone Duo's fold while
    /// half open, or down the middle of any other landscape stage (an iPhone,
    /// iPhone Duo's displays, iPad), where the side-by-side layout reads
    /// better than one long column.
    private var formSplit: Fold? {
        if let fold { return fold }
        guard !isPortrait, stageSize != .zero else { return nil }
        return Fold(frame: CGRect(x: stageSize.width / 2, y: 0, width: 0, height: stageSize.height))
    }

    /// The orb, as large as its side allows, before the split (on the left in
    /// landscape, on top in portrait), and the size, mode, colors, vibe and
    /// Generate stacked after it. The colors are a grid that scrolls on its
    /// own, between the menus and the pinned vibe field. On a short stage
    /// (an iPhone in landscape) the orb drops its copy, the menus sit side by
    /// side and Generate joins the vibe field's row, leaving the grid room.
    private func splitForm(_ fold: Fold) -> some View {
        let compact = isWideAndShort && fold.isVertical
        return FoldSplit(fold: fold) {
            VStack(spacing: 16) {
                formOrb(diameter: foldedOrbDiameter(fold, showsCopy: !compact))
                    // Above the copy: stretched over it, the glass bends it.
                    .zIndex(1)
                if !compact {
                    Text(GenerateHeaderView.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(compact ? 8 : 16)
        } controls: {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: compact ? 12 : 20) {
                    generationOptions(axis: fold.isVertical && !compact ? .vertical : .horizontal)
                    scrollingColors(shortHeader: compact)
                }
                .padding(.horizontal)
                .padding(.top, 8)
                .frame(maxWidth: 640, maxHeight: .infinity, alignment: .top)
                .frame(maxWidth: .infinity)

                // In the stack, not an inset: the grid ends above the vibe field
                // (fading out) instead of scrolling behind it.
                if phase == .form {
                    pinnedControls(compact: compact)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: selectedColorIDs)
        .sensoryFeedback(.selection, trigger: paletteSize)
        .sensoryFeedback(.impact, trigger: phase == .generating)
    }

    /// iPad and iPhone Duo's inner display in portrait: the orb and menus
    /// stay put at the top, and only the color grid scrolls, between them
    /// and the pinned vibe field, as it does in landscape.
    private var gridForm: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 24) {
                GenerateHeaderView(
                    showsOrb: phase == .form,
                    orbDiameter: formOrbDiameter,
                    colors: selectedColors,
                    orbNamespace: orbNamespace
                )
                .zIndex(1)

                generationOptions(axis: .horizontal)
                scrollingColors(shortHeader: false)
            }
            .padding(.horizontal)
            .padding(.top, 8)
            .frame(maxWidth: 640, maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity)

            if phase == .form {
                pinnedControls(compact: false)
            }
        }
        .sensoryFeedback(.selection, trigger: selectedColorIDs)
        .sensoryFeedback(.selection, trigger: paletteSize)
        .sensoryFeedback(.impact, trigger: phase == .generating)
    }

    /// The colors header over a grid that fills the space left and scrolls
    /// on its own, its cut edges fading.
    @ViewBuilder
    private func scrollingColors(shortHeader: Bool) -> some View {
        if !appData.colors.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                colorsHeader(short: shortHeader)
                ScrollView {
                    colorGrid
                        .padding(.vertical, Self.scrollFade)
                }
                .scrollDismissesKeyboard(.interactively)
                .fadingEdges([.top, .bottom], length: Self.scrollFade)
            }
        } else {
            Spacer(minLength: 0)
        }
    }

    /// How far scrolling content fades in and out at a cut edge.
    private static var scrollFade: CGFloat { 18 }

    /// The orb's side of the fold, less room for the copy under it.
    private func foldedOrbDiameter(_ fold: Fold, showsCopy: Bool = true) -> CGFloat {
        let side = fold.span.lowerBound
        let fit = fold.isVertical
            ? min(side * 0.78, stageSize.height - (showsCopy ? 150 : 24))
            : min(side - 120, stageSize.width * 0.7)
        return min(460, max(showsCopy ? 120 : 80, fit))
    }

    /// The form's orb; it expands into the generation orb.
    private func formOrb(diameter: CGFloat) -> some View {
        ZStack {
            if phase == .form {
                GenerationOrbView(colors: selectedColors)
                    .matchedGeometryEffect(id: "orb", in: orbNamespace)
                    .frame(width: diameter, height: diameter)
            }
        }
        .frame(width: diameter, height: diameter)
    }

    /// The vibe field and Generate, pinned above the keyboard
    /// and home indicator, like the result view's describe-change field.
    /// `compact` puts Generate beside the field, for short stages.
    private func pinnedControls(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            if compact {
                HStack(spacing: 12) {
                    vibeField
                    if !vibeFocused && canGenerateFromSource {
                        compactGenerateButton
                            .transition(.pop)
                    }
                }
            } else {
                vibeField

                // While typing, the field's send arrow takes over — hide the bar.
                if !vibeFocused && canGenerateFromSource {
                    generateBar
                        .padding(.top, 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .padding(.horizontal)
        .padding(.bottom, compact ? 8 : 24)
        .animation(.spring(response: 0.3), value: vibeFocused)
    }

    /// The orb and the options in one scrolling column, the vibe field and
    /// Generate pinned under them.
    private var stackedForm: some View {
        ScrollViewReader { scrollProxy in
        VStack(spacing: 0) {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                GenerateHeaderView(
                    showsOrb: phase == .form,
                    orbDiameter: formOrbDiameter,
                    colors: selectedColors,
                    orbNamespace: orbNamespace
                )
                .zIndex(1)

                generationOptions(axis: .horizontal)
                colorsSection()

                Color.clear
                    .frame(height: 1)
                    .id("formBottom")
            }
            .padding(.horizontal)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
            .padding(.bottom, Self.scrollFade)
        }
        .scrollDismissesKeyboard(.interactively)
        // Ends above the vibe field and fades out into it, so nothing
        // scrolls behind the field.
        .fadingEdges(.bottom, length: Self.scrollFade)

        // Pinned above the keyboard and home indicator, like the result
        // view's describe-change field.
        if phase == .form {
            pinnedControls(compact: false)
        }
        }
        .sensoryFeedback(.selection, trigger: selectedColorIDs)
        .sensoryFeedback(.selection, trigger: paletteSize)
        .sensoryFeedback(.impact, trigger: phase == .generating)
        .onChange(of: vibeFocused) { _, focused in
            guard focused else { return }
            // Scroll fully down once the keyboard inset lands, so the color
            // strip isn't hidden behind the pinned field.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(80))
                withAnimation(.smooth(duration: 0.35)) {
                    scrollProxy.scrollTo("formBottom", anchor: .bottom)
                }
            }
        }
        }
    }

    // MARK: - Unavailable State

    private func unavailableView(for reason: SystemLanguageModel.Availability.UnavailableReason) -> some View {
        let message: String
        switch reason {
        case .deviceNotEligible:
            message = "This device doesn't support Apple Intelligence, so palettes can't be generated here."
        case .appleIntelligenceNotEnabled:
            message = "Turn on Apple Intelligence in Settings to generate palettes."
        case .modelNotReady:
            message = "The Apple Intelligence model is still getting ready. Try again in a moment."
        @unknown default:
            message = "Apple Intelligence is currently unavailable."
        }
        return ContentUnavailableView {
            Label("Apple Intelligence Unavailable", systemImage: "apple.intelligence")
        } description: {
            Text(message)
        }
    }

    // MARK: - Generation Options

    /// Keep the two generation controls together so they remain discoverable
    /// on both compact phones and wider iPad layouts. Menus avoid the
    /// six-segment squeeze that made the previous size control hard to use.
    /// Side by side normally; stacked above the colors on the controls side
    /// of a landscape split.
    private func generationOptions(axis: Axis) -> some View {
        let layout = axis == .horizontal
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(spacing: 10))
        return HStack(alignment: .top, spacing: 12) {
            layout {
                Menu {
                    Button {
                        paletteSize = nil
                    } label: {
                        if paletteSize == nil {
                            Label("Auto", systemImage: "checkmark")
                        } else {
                            Text("Auto")
                        }
                    }
                    ForEach(sizeOptions, id: \.self) { size in
                        Button {
                            paletteSize = size
                        } label: {
                            if size == paletteSize {
                                Label("\(size) colors", systemImage: "checkmark")
                            } else {
                                Text("\(size) colors")
                            }
                        }
                    }
                } label: {
                    generationOptionLabel(
                        title: "Size",
                        value: paletteSize.map { "\($0) colors" } ?? "Auto",
                        systemImage: "square.stack.3d.up"
                    )
                }
                .accessibilityLabel("Size")

                if canChooseMode {
                    Menu {
                        modeButton(.auto)
                        Section("Color Styles") {
                            ForEach(GenerationMode.colorStyles) { modeButton($0) }
                        }
                        Section("Interface") {
                            ForEach(GenerationMode.interfaceModes) { modeButton($0) }
                        }
                    } label: {
                        generationOptionLabel(
                            title: "Mode",
                            value: mode.displayName,
                            systemImage: "paintpalette"
                        )
                    }
                    .accessibilityLabel("Palette mode")
                    .transition(.scale(scale: 0.96, anchor: .leading).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.9), value: canChooseMode)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// One Mode menu entry, checked when it's the current mode.
    private func modeButton(_ option: GenerationMode) -> some View {
        Button {
            mode = option
        } label: {
            if option == mode {
                Label(option.displayName, systemImage: "checkmark")
            } else {
                Text(option.displayName)
            }
        }
    }

    private func generationOptionLabel(title: String, value: String, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tint)

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 5) {
                Text(value)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.78)

                Spacer(minLength: 2)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .liquidGlass(.interactive, in: .rect(cornerRadius: 14))
    }

    // MARK: - Colors

    /// The user's colors to start from, as a strip (compact portrait; larger
    /// stages use `scrollingColors`).
    @ViewBuilder
    private func colorsSection() -> some View {
        if !appData.colors.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                colorsHeader(short: false)

                colorStrip
            }
        }
    }

    private func colorsHeader(short: Bool) -> some View {
        HStack(spacing: 6) {
            Text(short ? "Your Colors" : "Start From Your Colors")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if !selectedColorIDs.isEmpty {
                Text("· \(selectedColorIDs.count) selected")
                    .font(.subheadline)
                    .foregroundStyle(.tint)
                    .lineLimit(1)

                Spacer(minLength: 8)

                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        selectedColorIDs.removeAll()
                    }
                } label: {
                    Text("Clear")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color(.systemBackground))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.tint, in: Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Spacer(minLength: 8)
            }
        }
    }

    private var colorGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 14)], spacing: 18) {
            ForEach(appData.colors) { colorItem in
                colorSwatch(colorItem, diameter: 64)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
    }

    private var colorStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(appData.colors) { colorItem in
                    colorSwatch(colorItem)
                }
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 2)
        }
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.x > 4
        } action: { _, scrolled in
            colorsFadeLeading = scrolled
        }
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.x < geo.contentSize.width - geo.containerSize.width - 4
        } action: { _, more in
            colorsFadeTrailing = more
        }
        // Soften the edges while there is off-screen content, so
        // swatches fade out instead of cutting off harshly.
        .mask {
            // Full-width mask with the fades cut out of it, so toggling a fade
            // only animates opacity and the eased ramp stays smooth.
            Rectangle()
                .overlay(alignment: .leading) {
                    Self.easedFade(leading: true)
                        .opacity(colorsFadeLeading ? 1 : 0)
                        .blendMode(.destinationOut)
                }
                .overlay(alignment: .trailing) {
                    Self.easedFade(leading: false)
                        .opacity(colorsFadeTrailing ? 1 : 0)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .animation(.easeInOut(duration: 0.35), value: colorsFadeLeading)
                .animation(.easeInOut(duration: 0.35), value: colorsFadeTrailing)
        }
    }

    /// An opaque-to-clear ramp with smootherstep easing, so the fade has no
    /// visible start or end line. Opaque at the outer edge.
    private static func easedFade(leading: Bool) -> some View {
        let stops: [Gradient.Stop] = (0...12).map { i in
            let x = Double(i) / 12
            let ease = x * x * x * (x * (x * 6 - 15) + 10)
            return .init(color: .black.opacity(1 - ease), location: x)
        }
        return LinearGradient(stops: stops,
                              startPoint: leading ? .leading : .trailing,
                              endPoint: leading ? .trailing : .leading)
            .frame(width: 56)
    }

    private func colorSwatch(_ colorItem: ColorViewModel, diameter: CGFloat = 54) -> some View {
        let isSelected = selectedColorIDs.contains(colorItem.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                if isSelected {
                    selectedColorIDs.remove(colorItem.id)
                } else {
                    selectedColorIDs.insert(colorItem.id)
                }
            }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    Circle()
                        .fill(colorItem.color)
                        .frame(width: diameter, height: diameter)
                        .swatchOutline(Circle())
                        .overlay {
                            if isSelected {
                                Circle()
                                    .strokeBorder(.tint, lineWidth: 3)
                                    .padding(-4)
                            }
                        }

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .offset(x: 3, y: 3)
                            .transition(.pop)
                    }
                }

                Text(colorItem.name)
                    .font(.caption2)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .frame(width: diameter + 8)
            }
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        .accessibilityLabel(Text(colorItem.name))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Vibe

    private var vibeField: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                // Driven by the clock, not a repeating animation: one started
                // in onAppear also animated the form's first layout, so the
                // glass behind the fields kept growing and shrinking forever.
                TimelineView(.animation) { timeline in
                    Image(systemName: "apple.intelligence")
                        .font(.title3)
                        .foregroundStyle(GeneratedGradient.style(phase: GeneratedGradient.phase(at: timeline.date)))
                }

                TextField("Warm autumn forest, neon arcade…", text: $vibeDescription)
                    .font(.body)
                    .focused($vibeFocused)
                    .submitLabel(.go)
                    .onSubmit { if hasInput { startGeneration() } }

                if vibeFocused {
                    Button(action: startGeneration) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.title2)
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(hasInput ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    }
                    .disabled(!hasInput)
                    .transition(.pop)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .liquidGlass(.interactive, in: .capsule)
            .contentShape(Capsule())
            .onTapGesture { vibeFocused = true }
        }
    }

    /// Picks up a color handed off from a color detail view's "Generate Palette" button.
    private func consumePendingColor() {
        guard let id = appData.pendingGenerateColorID else { return }
        appData.pendingGenerateColorID = nil
        guard appData.colors.contains(where: { $0.id == id }) else { return }
        withAnimation(.smooth(duration: 0.4)) {
            phase = .form
            selectedColorIDs.insert(id)
        }
    }

    private var hasInput: Bool {
        !selectedColorIDs.isEmpty
            || !vibeDescription.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// Modes shape every generation now, including one from a vibe alone.
    private var canChooseMode: Bool {
        canGenerateFromSource || !vibeDescription.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var canGenerateFromSource: Bool {
        !selectedColorIDs.isEmpty
    }

    private var generationStatusText: String {
        let vibe = vibeDescription.trimmingCharacters(in: .whitespaces)
        if !vibe.isEmpty { return "“\(vibe)”" }
        if !selectedColorIDs.isEmpty { return "Building around your colors." }
        return "Composing something new."
    }

    // MARK: - Generate Button

    private var generateBar: some View {
        GlassContainer(spacing: 16) {
            HStack(spacing: 16) {
                Button {
                    startGeneration()
                } label: {
                    Text("Generate Palette")
                        .font(.headline)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 6)
                }
                .glassButton(prominent: true)
                .keyboardShortcut(.return, modifiers: .command)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Generate as a single glass button, beside the vibe field on short stages.
    private var compactGenerateButton: some View {
        Button {
            startGeneration()
        } label: {
            Text("Generate")
                .font(.headline)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
        }
        .glassButton(prominent: true)
        .keyboardShortcut(.return, modifiers: .command)
        .fixedSize()
    }

    // MARK: - Generation

    private func startGeneration() {
        guard generationTask == nil else { return }
        cancelLateNaming()
        vibeFocused = false
        arrivedColors = selectedColors
        let refines = !pendingRefinement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        plannedSize = refines ? resultRecipe?.size : paletteSize
        withAnimation(.smooth(duration: 0.6)) { phase = .generating }

        generationTask = Task {
            defer { generationTask = nil }
            do {
                let palette = try await performGeneration(
                    onColors: { colors in arrivedColors = colors },
                    onLateNaming: applyLateNaming,
                    onLateNamingTask: { task in
                        // A run cancelled meanwhile must not leave its model call running.
                        if Task.isCancelled { task.cancel() } else { lateNamingTask = task }
                    }
                )
                resultName = palette.name
                resultPaletteColors = palette.paletteColors
                shownResult = palette
                // Let the last drop settle before revealing the result
                try? await Task.sleep(for: .milliseconds(900))
                withAnimation(.smooth(duration: 0.7)) { phase = .result }
            } catch is CancellationError {
                withAnimation(.smooth(duration: 0.5)) { phase = .form }
            } catch {
                ToastManager.shared.show(error.localizedDescription, icon: "exclamationmark.triangle.fill")
                withAnimation(.smooth(duration: 0.5)) { phase = .form }
            }
        }
    }

    /// The model's names, once they arrive: swapped in for whatever the user
    /// hasn't changed.
    private func applyLateNaming(_ late: PaletteViewModel) {
        guard let shown = shownResult else { return }
        let merged = GeneratedResultNaming.merge(
            name: resultName, colors: resultPaletteColors, shown: shown, late: late)
        withAnimation(.easeInOut(duration: 0.3)) {
            resultName = merged.name
            resultPaletteColors = merged.colors
        }
        shownResult = nil
        lateNamingTask = nil
    }

    private func cancelLateNaming() {
        lateNamingTask?.cancel()
        lateNamingTask = nil
        shownResult = nil
    }

    private func saveResult() {
        guard resultPaletteColors.count >= 2 else { return }
        if let existing = appData.existingPalette(matching: resultPaletteColors.map(\.hex)) {
            duplicateOfName = existing.name
            showDuplicateAlert = true
            return
        }
        let trimmed = resultName.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty, let existing = appData.existingPalette(named: trimmed) {
            duplicateOfName = existing.name
            showNameDuplicateAlert = true
            return
        }
        performSave()
    }

    private func performSave() {
        // The saved title must match the one on screen.
        cancelLateNaming()
        let trimmed = resultName.trimmingCharacters(in: .whitespaces)
        let vibe = vibeDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let palette = PaletteViewModel(
            name: trimmed.isEmpty ? "Generated Palette" : trimmed,
            paletteColors: resultPaletteColors,
            isGenerated: true,
            generationMode: savedModeName,
            generationVibe: vibe.isEmpty ? nil : vibe
        )
        appData.palettes.append(palette)

        // Add any newly generated colors to the Colors library.
        appData.addPaletteColorsToLibrary(resultPaletteColors, isGenerated: true, source: palette)

        ToastManager.shared.show("Palette saved", icon: "checkmark.circle.fill")
        // The form keeps its settings (colors, mode, size, vibe) for the
        // next generation; only the saved result's own history is cleared.
        // They reset when the person leaves the tab.
        clearResultHistory()
        if regeneratesAfterSave {
            regeneratesAfterSave = false
            startGeneration()
        } else {
            withAnimation(.smooth(duration: 0.5)) { phase = .form }
        }
    }

    /// Forgets what the shown result was built from and the changes made to
    /// it, so the next Generate starts a new palette from the form.
    private func clearResultHistory() {
        pendingRefinement = ""
        resultRecipe = nil
        appliedChanges = []
    }

    /// The mode the saved palette is credited to: an interface mode by its
    /// own name; otherwise the color style the result followed (Auto names
    /// the style it picked), as shown under the result's name.
    private var savedModeName: String {
        let chosen = canChooseMode ? mode : .auto
        switch chosen {
        case .uiLight, .uiDark: return chosen.displayName
        case .auto, .style: return resultRecipe?.style?.displayName ?? chosen.displayName
        }
    }

    /// Fresh form, once the person has left the tab. Result state is left
    /// alone; it's overwritten by the next generation anyway.
    private func resetForm() {
        paletteSize = nil
        selectedColorIDs = []
        mode = .auto
        vibeDescription = ""
        clearResultHistory()
        arrivedColors = []
    }

    private func performGeneration(
        onColors: @escaping @MainActor ([Color]) -> Void,
        onLateNaming: @escaping @MainActor (PaletteViewModel) -> Void,
        onLateNamingTask: @escaping @MainActor (Task<Void, Never>) -> Void
    ) async throws -> PaletteViewModel {
        let baseColors: [PaletteGenerator.BaseColor] = appData.colors
            .filter { selectedColorIDs.contains($0.id) }
            .map { PaletteGenerator.BaseColor(hex: $0.HEX, name: $0.name) }

        let change = pendingRefinement.trimmingCharacters(in: .whitespacesAndNewlines)
        // Used once: a later Generate from the form starts fresh.
        pendingRefinement = ""
        let refining = change.isEmpty ? nil : resultRecipe.map {
            PaletteGenerator.Refinement(recipe: $0, change: change)
        }
        let changes = refining == nil ? [] : appliedChanges + [change]
        // Names follow the vibe and every change made since.
        let combinedVibe = ([vibeDescription] + changes)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: ". ")

        return try await PaletteGenerator.generate(
            baseColors: baseColors,
            size: paletteSize,
            vibe: combinedVibe,
            scheme: canChooseMode ? mode.scheme : .auto,
            pinnedStyle: canChooseMode ? mode.pinnedStyle : nil,
            existingNames: appData.palettes.map { $0.name },
            refining: refining,
            // The title follows the vibe itself, not the changes made since.
            nameVibe: vibeDescription.trimmingCharacters(in: .whitespacesAndNewlines),
            onRecipe: { recipe in
                plannedSize = recipe.size
                resultRecipe = recipe
                appliedChanges = changes
            },
            onPartialColors: onColors,
            // The result shows once the colors land; names follow.
            onLateNaming: onLateNaming,
            onLateNamingTask: onLateNamingTask
        )
    }
}

/// Orb + description text at the top of the form.
@available(iOS 26.0, *)
private struct GenerateHeaderView: View {
    let showsOrb: Bool
    let orbDiameter: CGFloat
    let colors: [Color]
    let orbNamespace: Namespace.ID

    static let description = "Describe a vibe, or start from your colors — Apple Intelligence composes the palette."

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            // The orb is part of the scroll content, so it moves with the
            // view and is pushed up by the keyboard instead of overlaying.
            // Its matched counterpart expands into the generation orb.
            ZStack {
                if showsOrb {
                    GenerationOrbView(colors: colors)
                        .matchedGeometryEffect(id: "orb", in: orbNamespace)
                        .frame(width: orbDiameter, height: orbDiameter)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: orbDiameter)
            .padding(.top, 8)
            .zIndex(1)

            Text(Self.description)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }
}

#Preview {
    if #available(iOS 26.0, *) {
        GenerateView()
            .environmentObject(AppData())
            .environmentObject(SceneRouter())
    }
}
