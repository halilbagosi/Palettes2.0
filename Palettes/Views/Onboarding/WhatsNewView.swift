//
//  WhatsNewView.swift
//  Palettes
//
//  The What's New card, in the style of onboarding: a device playing a screen
//  recording of each new feature (the device it's running on, in its frame), page dots whose current capsule fills as
//  the page plays, the page's title and text, and Continue. Pages turn by
//  themselves once their recording has played (or after a few seconds for a
//  still), and by swiping or tapping a dot. VoiceOver and Reduce Motion show
//  stills and wait for Continue.
//

import AVFoundation
import SwiftUI

struct WhatsNewView: View {
    let pages: [WhatsNewPage]
    var onFinish: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.scenePhase) private var scenePhase

    @State private var index = 0
    /// The current page's time: when it started and how long it lasts. Nil
    /// until a recording's first frame is up, or on a page that waits.
    @State private var clock: PageClock?
    /// Direction of the last page turn, for the slide.
    @State private var forward = true
    /// The size of the screen the card is on, which picks the device shown.
    @State private var screenSize: CGSize = .zero
    /// The card's safe-area insets on its sides.
    @State private var sideInsets = EdgeInsets()

    /// How long a still stays up.
    static let stillDuration: TimeInterval = 5
    /// A recording that hasn't started by then is treated as a still.
    static let clipStartTimeout: TimeInterval = 2

    struct PageClock: Equatable {
        let pageID: String
        let start: Date
        let duration: TimeInterval

        func fraction(at date: Date) -> Double {
            guard duration > 0 else { return 1 }
            return min(1, max(0, date.timeIntervalSince(start) / duration))
        }
    }

    init(pages: [WhatsNewPage] = WhatsNew.pages(includesGeneration: AppleIntelligence.isDeviceSupported),
         onFinish: @escaping () -> Void) {
        self.pages = pages
        self.onFinish = onFinish
    }

    private var page: WhatsNewPage { pages[min(index, pages.count - 1)] }
    private var isLast: Bool { index >= pages.count - 1 }
    /// The clock, if it is this page's. Right after a turn it still holds
    /// the last page's, spent, until `startClock` replaces it: run with
    /// that, the new page would turn at once and skip a page.
    private var pageClock: PageClock? { clock?.pageID == page.id ? clock : nil }
    private var autoplays: Bool { !voiceOverEnabled && !reduceMotion && scenePhase == .active }
    private var playsClips: Bool { !reduceMotion }
    private var device: WhatsNewDevice {
        .current(idiom: UIDevice.current.userInterfaceIdiom, screen: screenSize)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            Group {
                stage
                    .frame(maxHeight: .infinity)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                    .gesture(swipe)

                copy
            }
            .padding(balancingInsets)
        }
        .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { sideInsets = $0 }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .background(ScreenSizeReader { screenSize = $0 })
        .task(id: ClockKey(pageID: page.id, clock: pageClock, autoplays: autoplays)) { await runClock() }
        .onChange(of: index, initial: true) { _, _ in startClock() }
        // Another device's recording starts over, and so does the page's time.
        .onChange(of: device) { _, _ in startClock() }
    }

    /// Matches the deeper side inset on the other side, so the column sits
    /// in the middle of the card. The iPhone Duo's outer display keeps its
    /// status along one side, which would otherwise push it off center.
    private var balancingInsets: EdgeInsets {
        let difference = sideInsets.trailing - sideInsets.leading
        return EdgeInsets(top: 0, leading: max(0, difference), bottom: 0, trailing: max(0, -difference))
    }

    // MARK: - Top bar

    private var topBar: some View {
        ZStack {
            Text("What's New in Palettes \(WhatsNew.release)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
                .padding(balancingInsets)

            HStack {
                Button {
                    if index == 0 { onFinish() } else { go(to: index - 1) }
                } label: {
                    Image(systemName: index == 0 ? "xmark" : "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 30, height: 30)
                        .contentTransition(.symbolEffect(.replace))
                }
                .glassButton()
                .buttonBorderShape(.circle)
                .accessibilityLabel(index == 0 ? "Close" : "Back")

                Spacer()
            }
        }
        .padding(.horizontal)
        .padding(.top, 16)
    }

    // MARK: - Stage

    private var stage: some View {
        ZStack {
            switch page.content {
            case .media(let media):
                WhatsNewDeviceView(media: media, device: device, playsClip: playsClips, isPlaying: autoplays) { duration in
                    clipStarted(pageID: page.id, duration: duration)
                }
            case .notes(let notes):
                WhatsNewNotes(notes: notes)
            }
        }
        .id(page.id)
        .transition(pageTransition)
        .padding(.horizontal, 24)
    }

    private var pageTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .offset(x: forward ? 60 : -60).combined(with: .opacity).combined(with: .scale(scale: 0.96)),
            removal: .offset(x: forward ? -60 : 60).combined(with: .opacity).combined(with: .scale(scale: 0.96))
        )
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let dx = value.translation.width
                guard abs(dx) > abs(value.translation.height), abs(dx) > 50 else { return }
                if dx < 0, !isLast { go(to: index + 1) }
                if dx > 0, index > 0 { go(to: index - 1) }
            }
    }

    // MARK: - Copy

    private var copy: some View {
        VStack(spacing: 14) {
            WhatsNewPageDots(count: pages.count, current: index, clock: autoplays ? pageClock : nil, select: go(to:))

            VStack(spacing: 8) {
                Text(page.title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(page.subtitle)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .id(page.id)
            .transition(reduceMotion ? .opacity : AnyTransition(.blurReplace))
            // Lines stay a readable length on a wide sheet.
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 110, alignment: .top)
            .padding(.horizontal, 28)
            .accessibilityElement(children: .combine)

            Button(action: advance) {
                Text(isLast ? "Done" : "Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .contentTransition(.opacity)
            }
            .glassButton(prominent: true)
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .frame(maxWidth: 440)
            .padding(.horizontal, 32)
        }
        .padding(.bottom, 20)
    }

    // MARK: - Paging

    private var pageTurn: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.5, bounce: 0.12)
    }

    private func advance() {
        guard !isLast else { return onFinish() }
        go(to: index + 1)
    }

    private func go(to target: Int) {
        guard pages.indices.contains(target), target != index else { return }
        forward = target > index
        withAnimation(pageTurn) { index = target }
    }

    // MARK: - Autoplay

    private var pageWaitsForRecording: Bool {
        playsClips && page.media?.clipURL(for: colorScheme, on: device) != nil
    }

    private func startClock() {
        // A page of notes is read at the reader's pace: it waits for
        // Continue rather than turning on its own.
        guard page.media != nil else { clock = nil; return }
        clock = pageWaitsForRecording ? nil : PageClock(pageID: page.id, start: .now, duration: Self.stillDuration)
    }

    private func clipStarted(pageID: String, duration: TimeInterval) {
        guard pageID == page.id, pageClock == nil else { return }
        clock = PageClock(pageID: pageID, start: .now, duration: duration > 0.5 ? duration : Self.stillDuration)
    }

    private struct ClockKey: Equatable {
        let pageID: String
        let clock: PageClock?
        let autoplays: Bool
    }

    /// Sleeps out the page's time and turns it. A recording that never starts
    /// falls back to a still's time. Nothing turns while autoplay is off.
    private func runClock() async {
        guard autoplays else { return }
        let pageID = page.id
        guard let clock = pageClock else {
            guard pageWaitsForRecording else { return }
            try? await Task.sleep(for: .seconds(Self.clipStartTimeout))
            guard !Task.isCancelled, page.id == pageID, pageClock == nil else { return }
            self.clock = PageClock(pageID: pageID, start: .now, duration: Self.stillDuration)
            return
        }
        let remaining = clock.duration - Date.now.timeIntervalSince(clock.start)
        if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
        guard !Task.isCancelled, page.id == pageID, !isLast else { return }
        go(to: index + 1)
    }
}

// MARK: - Device

/// The device in its frame, its screen showing a recording of the app (or a
/// frame of it), magnified about a focus point when the page asks.
private struct WhatsNewDeviceView: View {
    let media: WhatsNewMedia
    let device: WhatsNewDevice
    let playsClip: Bool
    let isPlaying: Bool
    var onClipStart: (TimeInterval) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let frame = device.frame
            let scale = frame.scale(toFit: geo.size)
            let radii = frame.radii.scaled(by: scale)

            ZStack(alignment: .topLeading) {
                screen
                    .scaleEffect(media.zoom, anchor: media.focus)
                    .frame(width: frame.screen.width * scale, height: frame.screen.height * scale)
                    .clipShape(UnevenRoundedRectangle(cornerRadii: radii, style: .continuous))
                    // Black under the screen's corners, in case the
                    // artwork's bezel curves a little wider than the clip.
                    .background(
                        UnevenRoundedRectangle(cornerRadii: radii.scaled(by: 0.6), style: .continuous)
                            .fill(Color.black)
                    )
                    .offset(x: frame.screen.minX * scale, y: frame.screen.minY * scale)

                Image(frame.imageName)
                    .resizable()
                    .frame(width: frame.size.width * scale, height: frame.size.height * scale)
            }
            .frame(width: frame.size.width * scale, height: frame.size.height * scale, alignment: .topLeading)
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.18), radius: 24, y: 12)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var screen: some View {
        if let url = media.clipURL(for: colorScheme, on: device) {
            ZStack {
                ClipStill(url: url, atEnd: !playsClip)
                if playsClip {
                    LoopingClip(url: url, isPlaying: isPlaying, onStart: onClipStart)
                }
            }
            // Another scheme or device is a different recording.
            .id(url)
        } else {
            Color.black
        }
    }
}

/// One frame of a recording, read from the file: the first, which the
/// recording takes over from as it starts, or the last, its result.
private struct ClipStill: View {
    let url: URL
    let atEnd: Bool

    @State private var image: CGImage?

    var body: some View {
        ZStack {
            Color.black
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
            }
        }
        .task(id: StillKey(url: url, atEnd: atEnd)) {
            image = await Self.frame(of: url, atEnd: atEnd)
        }
    }

    private struct StillKey: Equatable {
        let url: URL
        let atEnd: Bool
    }

    nonisolated private static func frame(of url: URL, atEnd: Bool) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        var time = CMTime.zero
        if atEnd, let duration = try? await asset.load(.duration) {
            time = CMTimeSubtract(duration, CMTime(value: 1, timescale: 30))
            generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
            generator.requestedTimeToleranceAfter = .zero
        }
        return try? await generator.image(at: time).image
    }
}

// MARK: - Notes

/// A page of short notes, for changes without a recording.
private struct WhatsNewNotes: View {
    let notes: [WhatsNewNote]

    var body: some View {
        // Where the card can't show every note (a short iPad sheet, a phone
        // on its side), the notes scroll inside it rather than pushing the
        // top bar and Continue off the card.
        ViewThatFits(in: .vertical) {
            list
            ScrollView { list }
                .scrollBounceBehavior(.basedOnSize)
                .softScrollEdge()
                // Clip the scrolling notes, not the glass, whose edge a clip
                // would slice.
                .clipShape(.rect(cornerRadius: 28, style: .continuous))
        }
        .frame(maxWidth: 420)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.clear)
                .liquidGlass(.regular, in: .rect(cornerRadius: 28))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(notes) { note in
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: note.symbol)
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(note.tint)
                        .frame(width: 40)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(note.title)
                            .font(.headline)
                        Text(note.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(24)
    }
}

// MARK: - Page dots

/// The current page stretches into a capsule; the rest stay dots. Each dot
/// jumps to its page. While a page turns by itself, its capsule fills as
/// the page's time runs.
private struct WhatsNewPageDots: View {
    let count: Int
    let current: Int
    let clock: WhatsNewView.PageClock?
    let select: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                let isCurrent = index == current
                Button { select(index) } label: {
                    Capsule()
                        .fill(isCurrent && clock == nil ? Color.primary : Color.primary.opacity(0.25))
                        .overlay(alignment: .leading) {
                            if isCurrent, let clock { ProgressFill(clock: clock) }
                        }
                        .frame(width: isCurrent ? 22 : 7, height: 7)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.2), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(current + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(current + 1)
            case .decrement: select(current - 1)
            @unknown default: break
            }
        }
    }

    /// One linear animation from where the page's time stands to its end,
    /// rather than a timeline redrawing the fill: it runs at the display's
    /// full rate (120 Hz with ProMotion) and costs no body updates.
    private struct ProgressFill: View {
        let clock: WhatsNewView.PageClock

        @State private var fraction: Double = 0

        var body: some View {
            Rectangle()
                .fill(Color.primary)
                .scaleEffect(x: fraction, y: 1, anchor: .leading)
                .clipShape(Capsule())
                .onAppear(perform: run)
                .onChange(of: clock) { _, _ in run() }
        }

        private func run() {
            let now = Date.now
            var jump = Transaction(animation: nil)
            jump.disablesAnimations = true
            withTransaction(jump) { fraction = clock.fraction(at: now) }
            let remaining = clock.duration - now.timeIntervalSince(clock.start)
            guard remaining > 0 else { return }
            withAnimation(.linear(duration: remaining)) { fraction = 1 }
        }
    }
}

#Preview {
    WhatsNewView(pages: WhatsNewPage.all) {}
}
