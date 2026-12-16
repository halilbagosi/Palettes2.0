//
//  PalettePhotoPicker.swift
//  Palettes
//
//  Scan's full-screen picker: the photo on onboarding's plain stage, with the
//  palette colors that came from it (not those added another way) as a
//  numbered strip under it. One color is selected at a time (the first to
//  begin with); the glass loupe sits where that color was picked, and
//  touching the photo moves it there. Two fingers pinch to zoom and pan the
//  photo, as in onboarding's picker. Tapping another band moves the loupe to
//  that color; + adds a new color (as many as the palette has room for) and
//  a band's menu removes one. There is nothing to confirm per color: ✓ keeps
//  every change, ✕ drops them. Presented full screen, never in a scroll
//  view, so the drag is reliable. The photo rests between the bar and the
//  strip; zoomed, it spreads to the screen's edges, under both.
//

import SwiftUI

/// What the picker hands back on ✓.
struct PalettePhotoPickResult {
    /// Colors already in the palette that were moved, with their new values.
    var changed: [PaletteColor] = []
    /// New colors, in strip order.
    var added: [PaletteColor] = []
    /// Palette colors taken out in the picker.
    var removed: Set<UUID> = []
    /// Where every color left in the strip sits on the photo.
    var points: [UUID: CGPoint] = [:]
}

/// The picker's work in progress: its colors, which is selected and the
/// zoom. Held by whoever presents the picker, so it survives the picker
/// being rebuilt (a full-screen cover rebuilds its content when the
/// presenting view redraws on an appearance change).
@Observable
final class PalettePhotoPickerState {
    /// Not main-actor isolated: the synthesized isolated deinit crashes on
    /// iOS 17/18 (see CLAUDE.md).
    nonisolated deinit {}

    struct Entry: Identifiable {
        var color: PaletteColor
        var point: CGPoint
        var moved = false
        /// Added here; not in the palette yet.
        var isNew = false
        var id: UUID { color.id }
    }

    var entries: [Entry]
    var removed: Set<UUID> = []
    var selected = 0
    var zoom = PhotoZoom()

    init(colors: [PaletteColor], points: [UUID: CGPoint]) {
        entries = colors.map {
            Entry(color: $0, point: points[$0.id] ?? CGPoint(x: 0.5, y: 0.5))
        }
    }
}

struct PalettePhotoPicker: View {
    let image: UIImage
    let sampler: ImageColorExtractor.PixelSampler?
    /// How many colors the strip may hold: the palette's room, less the
    /// colors it has from elsewhere.
    let capacity: Int
    var onDone: (PalettePhotoPickResult) -> Void

    private typealias Entry = PalettePhotoPickerState.Entry

    /// The selected entry before the touch in progress, put back if that
    /// touch turns out to be the first finger of a pinch.
    private struct BeforeTouch {
        let index: Int
        let entry: Entry
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Colors, selection and zoom live here, not in view state (see the type).
    @State private var state: PalettePhotoPickerState
    private var entries: [Entry] {
        get { state.entries }
        nonmutating set { state.entries = newValue }
    }
    private var removed: Set<UUID> {
        get { state.removed }
        nonmutating set { state.removed = newValue }
    }
    private var selected: Int {
        get { state.selected }
        nonmutating set { state.selected = newValue }
    }
    private var zoom: PhotoZoom {
        get { state.zoom }
        nonmutating set { state.zoom = newValue }
    }
    /// The band the strip is scrolled to.
    @State private var scrolledBand: UUID?
    @State private var dragVelocity: CGSize = .zero
    @State private var beforeTouch: BeforeTouch?
    @State private var isTouching = false
    /// The photo's resting rect and the screen area clear of the bar and the
    /// strip, for + to place a new color in view.
    @State private var stage: (base: CGRect, clear: CGRect) = (.zero, .zero)
    /// The strip panel's height, which the photo rests above. Starts at its
    /// usual height so the first layout doesn't jump.
    @State private var panelHeight: CGFloat = 122
    /// The screen's safe area, read beside the full-screen stage (inside it
    /// the insets read as zero).
    @State private var safeInsets = EdgeInsets()

    /// Bands shown side by side before the strip scrolls.
    private static let visibleBands = 6
    /// How much of the next band peeks in once the strip scrolls, so it's
    /// clear there are more.
    private static let peek: CGFloat = 0.5
    /// More bands sit past the strip's trailing edge (faded toward +).
    @State private var stripHasMore = false

    init(
        image: UIImage,
        sampler: ImageColorExtractor.PixelSampler?,
        state: PalettePhotoPickerState,
        capacity: Int = PaletteDraft.maximumColors,
        onDone: @escaping (PalettePhotoPickResult) -> Void
    ) {
        self.image = image
        self.sampler = sampler
        self.capacity = capacity
        self.onDone = onDone
        _state = State(initialValue: state)
    }

    init(
        image: UIImage,
        sampler: ImageColorExtractor.PixelSampler?,
        colors: [PaletteColor],
        points: [UUID: CGPoint],
        capacity: Int = PaletteDraft.maximumColors,
        onDone: @escaping (PalettePhotoPickResult) -> Void
    ) {
        self.init(image: image, sampler: sampler,
                  state: PalettePhotoPickerState(colors: colors, points: points),
                  capacity: capacity, onDone: onDone)
    }

    private var current: Entry? {
        entries.indices.contains(selected) ? entries[selected] : nil
    }

    private var canAdd: Bool { entries.count < capacity }

    /// The selected color's hex is another color's too; ✓ keeps that one as it was.
    private var isDuplicate: Bool {
        guard let current else { return false }
        return entries.indices.contains {
            $0 != selected && entries[$0].color.hex.caseInsensitiveCompare(current.color.hex) == .orderedSame
        }
    }

    var body: some View {
        NavigationStack {
            // Full screen, so a zoomed photo reaches the edges; the safe area
            // is still read to rest the photo between the bar and the strip.
            ZStack {
                Color.clear
                    .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { safeInsets = $0 }
                GeometryReader { geo in
                    let insets = safeInsets
                    let window = CGRect(origin: .zero, size: geo.size)
                    let bottom = insets.bottom + 24 + panelHeight + 12
                    let clear = CGRect(
                        x: insets.leading, y: insets.top,
                        width: max(0, geo.size.width - insets.leading - insets.trailing),
                        height: max(0, geo.size.height - insets.top - bottom)
                    )

                    ZStack(alignment: .bottom) {
                        photoStage(clear: clear, window: window)

                        ZoomedPhotoScrim(isVisible: zoom.coversBar, height: insets.top + 72)

                        stripPanel
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { panelHeight = $0 }
                            .padding(.leading, insets.leading + 16)
                            .padding(.trailing, insets.trailing + 16)
                            .padding(.bottom, insets.bottom + 24)
                    }
                }
                .ignoresSafeArea()
            }
            .background((colorScheme == .light ? Color.white : Color.black).ignoresSafeArea())
            .navigationTitle("Pick Colors")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    PhotoPickerTitle(title: "Pick Colors", overPhoto: zoom.coversBar)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Label("Cancel", systemImage: "xmark").foregroundStyle(Color.primary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    SheetConfirmButton(kind: .save) { done() }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
    }

    // MARK: - Photo

    /// The photo rests aspect-fit in `clear`; zoomed, it may cover `window`,
    /// the whole screen.
    private func photoStage(clear: CGRect, window: CGRect) -> some View {
        let base = PhotoLoupeGeometry.imageRect(imageSize: image.size, in: clear.size)
            .offsetBy(dx: clear.minX, dy: clear.minY)
        let rect = zoom.rect(for: base)

        return ZStack {
            Image(uiImage: image)
                .resizable()
                .frame(width: base.width, height: base.height)
                .scaleEffect(zoom.scale)
                .position(x: base.midX, y: base.midY)
                .offset(zoom.offset)
                .frame(width: window.width, height: window.height)
                .accessibilityLabel("Photo")
                .accessibilityHint("Swipe up or down to move the selected color's marker right or left. Pinch to zoom.")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: nudge(by: 1)
                    case .decrement: nudge(by: -1)
                    @unknown default: break
                    }
                }
                .accessibilityZoomAction { action in
                    let center = CGPoint(x: clear.midX, y: clear.midY)
                    zoom.pinch(by: action.direction == .zoomIn ? 2 : 0.5, from: center, to: center,
                               base: base, window: window)
                }

            PhotoTouchLayer(
                onSample: { location, velocity in
                    guard entries.indices.contains(selected) else { return }
                    if !isTouching {
                        isTouching = true
                        beforeTouch = BeforeTouch(index: selected, entry: entries[selected])
                    }
                    dragVelocity = velocity
                    sample(at: location, in: rect, visible: window)
                },
                onSampleEnded: {
                    isTouching = false
                    dragVelocity = .zero
                    nameCurrent()
                },
                onPinchBegan: { wasTap in
                    // The first finger of a pinch isn't a pick: put the color back.
                    if wasTap, let before = beforeTouch, entries.indices.contains(before.index),
                       entries[before.index].id == before.entry.id {
                        entries[before.index] = before.entry
                    }
                    isTouching = false
                    dragVelocity = .zero
                },
                onPinch: { factor, previous, now in
                    zoom.pinch(by: factor, from: previous, to: now, base: base, window: window)
                }
            )
            .accessibilityHidden(true)

            // The marker rides the photo, so it stays on its spot while zooming.
            if let current {
                let position = PhotoPinGeometry.position(of: current.point, in: rect)
                if window.insetBy(dx: -1, dy: -1).contains(position) {
                    PhotoSampleMarker(color: current.color.color, dragVelocity: dragVelocity)
                        .position(position)
                }
            }
        }
        .frame(width: window.width, height: window.height)
        .onAppear { stage = (base, clear) }
        .onChange(of: base) { _, newBase in stage = (newBase, clear) }
        // A new screen size (rotation, a resized window) starts unzoomed; a
        // rebuilt picker's first layout from zero is not a new size.
        .onChange(of: window.size) { old, new in
            if old != .zero, new != .zero { zoom = PhotoZoom() }
        }
    }

    // MARK: - Strip

    private var stripPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            HStack(spacing: 10) {
                strip
                addButton
            }
            .frame(height: 56)
        }
        .padding(16)
        // Glass behind the strip, not around it: content inside glass gets a
        // vibrancy treatment that would wash out the badges' grey and blue.
        .background {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.clear)
                .liquidGlass(.regular, in: .rect(cornerRadius: 24))
        }
    }

    @ViewBuilder
    private var header: some View {
        if let current {
            HStack(spacing: 8) {
                Text(current.color.name.isEmpty ? "Untitled" : current.color.name)
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 8)
                // The hex and the notice share one slot, so neither moves the strip.
                ZStack(alignment: .trailing) {
                    Text(current.color.hex.uppercased())
                        .font(.system(.subheadline, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .opacity(isDuplicate ? 0 : 1)
                    Label("Already in this palette", systemImage: "info.circle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .opacity(isDuplicate ? 1 : 0)
                }
                .lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("Tap + to pick a color from the photo")
                .font(.headline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// Up to `visibleBands` share the width. More scroll sideways, with part
    /// of the next band showing and a fade toward +, keeping the selected
    /// band in view.
    private var strip: some View {
        let scrolls = entries.count > Self.visibleBands
        let perScreen = scrolls ? CGFloat(Self.visibleBands) + Self.peek : CGFloat(max(entries.count, 1))
        return ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, _ in
                    band(index)
                        .containerRelativeFrame(.horizontal) { length, _ in length / perScreen }
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $scrolledBand, anchor: .center)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .modifier(TrailingOverflow(hasMore: $stripHasMore))
        .mask {
            // The fade is cut out of a full mask, so showing it only animates opacity.
            Rectangle()
                .overlay(alignment: .trailing) {
                    Self.trailingFade
                        .opacity(scrolls && stripHasMore ? 1 : 0)
                        .blendMode(.destinationOut)
                }
                .compositingGroup()
                .animation(.easeInOut(duration: 0.25), value: scrolls && stripHasMore)
        }
        .background {
            if entries.isEmpty {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        // A rebuilt picker (see PalettePhotoPickerState) opens on the selected band.
        .onAppear {
            if entries.indices.contains(selected), selected > 0 { scrolledBand = entries[selected].id }
        }
        .onChange(of: selected) { _, index in
            guard entries.indices.contains(index) else { return }
            let id = entries[index].id
            // Once a new band has been laid out; before, the strip can't find it.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)) {
                    scrolledBand = id
                }
            }
        }
    }

    /// Clear at the outer edge, eased so it has no visible start line, and
    /// never fully erasing: the band peeking in stays a faint hint.
    private static var trailingFade: some View {
        let stops: [Gradient.Stop] = (0...12).map { i in
            let x = Double(i) / 12
            let ease = x * x * x * (x * (x * 6 - 15) + 10)
            return .init(color: .black.opacity(0.8 * (1 - ease)), location: x)
        }
        return LinearGradient(stops: stops, startPoint: .trailing, endPoint: .leading)
            .frame(width: 40)
            .allowsHitTesting(false)
    }

    private var addButton: some View {
        Button(action: addColor) {
            Image(systemName: "plus")
                .font(.title3.weight(.semibold))
                .frame(width: 44, height: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(canAdd ? Color.primary : Color.secondary)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.clear)
                .liquidGlass(.interactive, in: .rect(cornerRadius: 14))
        }
        .disabled(!canAdd)
        .sensoryFeedback(.increase, trigger: entries.count) { old, new in new > old }
        .accessibilityLabel("Add Color")
        .accessibilityHint(canAdd ? "Adds a color from the middle of the photo" : PaletteEditorCopy.fullMessage)
    }

    private func band(_ index: Int) -> some View {
        let entry = entries[index]
        let isSelected = index == selected
        return Button { select(index) } label: {
            Rectangle()
                .fill(entry.color.color)
                .overlay(alignment: .bottom) {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 20, minHeight: 20)
                        .background(Circle().fill(isSelected ? Color.blue : Color.gray))
                        .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
                        .padding(.bottom, 6)
                        .animation(.easeOut(duration: 0.2), value: isSelected)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { remove(at: index) } label: {
                Label("Remove Color", systemImage: "trash")
            }
        }
        .accessibilityLabel("Color \(index + 1), \(entry.color.name)")
        .accessibilityValue(entry.color.hex)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: "Remove Color") { remove(at: index) }
    }

    // MARK: - Picking

    /// Selects a color; the loupe glides to where it was picked.
    private func select(_ index: Int) {
        guard index != selected else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.15)) {
            selected = index
        }
    }

    /// Moves the selected color's loupe to `location` (clamped to the part of
    /// the photo on screen) and takes the color under it, 1:1 with no animation.
    private func sample(at location: CGPoint, in rect: CGRect, visible: CGRect) {
        guard entries.indices.contains(selected) else { return }
        let shown = rect.intersection(visible)
        guard !shown.isNull else { return }
        let clamped = CGPoint(
            x: min(max(location.x, shown.minX), shown.maxX),
            y: min(max(location.y, shown.minY), shown.maxY)
        )
        place(PhotoLoupeGeometry.normalizedPoint(in: rect, at: clamped))
    }

    private func place(_ point: CGPoint) {
        let rgb = sampler?.color(at: point, radius: 2)
            ?? ImageColorExtractor.sampleColor(from: image, at: point, radius: 2)
        entries[selected].point = point
        entries[selected].color.hex = ColorAdjustment.hexString(r: rgb.r, g: rgb.g, b: rgb.b)
        entries[selected].color.color = ColorAdjustment.color(r: rgb.r, g: rgb.g, b: rgb.b)
        entries[selected].moved = true
    }

    /// Names follow the color once the finger lifts, not on every drag frame.
    private func nameCurrent() {
        guard entries.indices.contains(selected), entries[selected].moved else { return }
        entries[selected].color.name = ColorNamer.name(forHex: entries[selected].color.hex)
    }

    private func nudge(by direction: Int) {
        guard let current else { return }
        place(PhotoPinGeometry.nudged(current.point, by: direction))
        nameCurrent()
        UIAccessibility.post(notification: .announcement, argument: entries[selected].color.name)
    }

    /// A new color from the part of the photo on screen: the spot least like
    /// the colors already in the strip, so each + brings something new.
    /// Selected, so the next touch moves it.
    private func addColor() {
        guard canAdd else { return }
        let rect = zoom.rect(for: stage.base)
        let shown = rect.intersection(stage.clear)
        let visible = shown.isNull || shown.isEmpty ? rect : shown
        let from = PhotoLoupeGeometry.normalizedPoint(in: rect, at: CGPoint(x: visible.minX, y: visible.minY))
        let to = PhotoLoupeGeometry.normalizedPoint(in: rect, at: CGPoint(x: visible.maxX, y: visible.maxY))
        let region = CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y)
        let point = Self.freshestPoint(in: region, avoiding: entries.map(\.color.hex)) { point in
            sampler?.color(at: point, radius: 2)
                ?? ImageColorExtractor.sampleColor(from: image, at: point, radius: 2)
        }
        let rgb = sampler?.color(at: point, radius: 2)
            ?? ImageColorExtractor.sampleColor(from: image, at: point, radius: 2)
        let hex = ColorAdjustment.hexString(r: rgb.r, g: rgb.g, b: rgb.b)
        let color = PaletteColor(
            color: ColorAdjustment.color(r: rgb.r, g: rgb.g, b: rgb.b),
            hex: hex,
            name: ColorNamer.name(forHex: hex)
        )
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.15)) {
            entries.append(Entry(color: color, point: point, isNew: true))
            selected = entries.count - 1
        }
        UIAccessibility.post(notification: .announcement, argument: "Added \(color.name)")
    }

    /// The point of `region` (normalized photo coordinates) whose color is
    /// furthest from all of `hexes`, on a coarse grid; its center when there
    /// is nothing to avoid.
    static func freshestPoint(
        in region: CGRect,
        avoiding hexes: [String],
        steps: Int = 10,
        color: (CGPoint) -> (r: Double, g: Double, b: Double)
    ) -> CGPoint {
        let center = CGPoint(x: region.midX, y: region.midY)
        let avoid = hexes.compactMap { Color(hex: $0)?.rgbComponents }
        guard !avoid.isEmpty, steps > 0 else { return center }
        var best = (point: center, distance: -1.0)
        for yi in 0..<steps {
            for xi in 0..<steps {
                let point = CGPoint(
                    x: region.minX + region.width * (Double(xi) + 0.5) / Double(steps),
                    y: region.minY + region.height * (Double(yi) + 0.5) / Double(steps)
                )
                let c = color(point)
                let nearest = avoid.map { a in
                    let dr = a.r - c.r, dg = a.g - c.g, db = a.b - c.b
                    return dr * dr + dg * dg + db * db
                }.min() ?? 0
                if nearest > best.distance { best = (point, nearest) }
            }
        }
        return best.point
    }

    private func remove(at index: Int) {
        guard entries.indices.contains(index) else { return }
        withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0)) {
            let entry = entries.remove(at: index)
            if !entry.isNew { removed.insert(entry.id) }
            if selected >= index { selected = max(0, selected - 1) }
        }
    }

    private func done() {
        onDone(PalettePhotoPickResult(
            changed: entries.filter { $0.moved && !$0.isNew }.map(\.color),
            added: entries.filter(\.isNew).map(\.color),
            removed: removed,
            points: Dictionary(entries.map { ($0.id, $0.point) }) { first, _ in first }
        ))
        dismiss()
    }
}

#Preview {
    let image = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 500)).image { ctx in
        let colors: [UIColor] = [.systemRed, .systemGreen, .systemBlue, .systemOrange, .systemPurple]
        for (i, c) in colors.enumerated() {
            c.setFill()
            ctx.fill(CGRect(x: 0, y: CGFloat(i) * 100, width: 400, height: 100))
        }
    }
    let colors = ["#FF3B30", "#34C759", "#007AFF"].map {
        PaletteColor(color: Color(hex: $0) ?? .gray, hex: $0, name: ColorNamer.name(forHex: $0))
    }
    return PalettePhotoPicker(
        image: image,
        sampler: ImageColorExtractor.PixelSampler(image: image),
        colors: colors,
        points: [:],
        onDone: { _ in }
    )
}

/// Whether a horizontal scroll view has content past its trailing edge.
/// Before iOS 18 there's no scroll geometry to read: any overflow counts.
private struct TrailingOverflow: ViewModifier {
    @Binding var hasMore: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentOffset.x < geo.contentSize.width - geo.containerSize.width - 2
            } action: { _, more in
                hasMore = more
            }
        } else {
            content.onAppear { hasMore = true }
        }
    }
}
