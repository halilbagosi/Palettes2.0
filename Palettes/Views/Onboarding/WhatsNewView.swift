//
//  WhatsNewView.swift
//  Palettes
//
//  The What's New card, in the style of onboarding: a phone playing a screen
//  recording of each new feature, page dots whose current capsule fills as
//  the page plays, the page's title and text, and Continue. Pages turn by
//  themselves once their recording has played (or after a few seconds for a
//  still), and by swiping or tapping a dot. VoiceOver and Reduce Motion show
//  stills and wait for Continue.
//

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
    private var autoplays: Bool { !voiceOverEnabled && !reduceMotion && scenePhase == .active }
    private var playsClips: Bool { !reduceMotion }

    var body: some View {
        VStack(spacing: 0) {
            topBar

            stage
                .frame(maxHeight: .infinity)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
                .gesture(swipe)

            copy
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .task(id: ClockKey(pageID: page.id, clock: clock, autoplays: autoplays)) { await runClock() }
        .onChange(of: index, initial: true) { _, _ in startClock() }
    }

    // MARK: - Top bar

    private var topBar: some View {
        ZStack {
            Text("What's New in Palettes \(WhatsNew.release)")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)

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
                WhatsNewPhone(media: media, playsClip: playsClips, isPlaying: autoplays) { duration in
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
            WhatsNewPageDots(count: pages.count, current: index, clock: autoplays ? clock : nil, select: go(to:))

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
        playsClips && page.media?.clipURL(for: colorScheme) != nil
    }

    private func startClock() {
        clock = pageWaitsForRecording ? nil : PageClock(pageID: page.id, start: .now, duration: Self.stillDuration)
    }

    private func clipStarted(pageID: String, duration: TimeInterval) {
        guard pageID == page.id, clock == nil else { return }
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
        guard let clock else {
            guard pageWaitsForRecording else { return }
            try? await Task.sleep(for: .seconds(Self.clipStartTimeout))
            guard !Task.isCancelled, page.id == pageID, self.clock == nil else { return }
            self.clock = PageClock(pageID: pageID, start: .now, duration: Self.stillDuration)
            return
        }
        let remaining = clock.duration - Date.now.timeIntervalSince(clock.start)
        if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
        guard !Task.isCancelled, page.id == pageID, !isLast else { return }
        go(to: index + 1)
    }
}

// MARK: - Phone

/// A phone showing a recording of the app (or its still), magnified about a
/// focus point when the page asks.
private struct WhatsNewPhone: View {
    let media: WhatsNewMedia
    let playsClip: Bool
    let isPlaying: Bool
    var onClipStart: (TimeInterval) -> Void

    @Environment(\.colorScheme) private var colorScheme

    /// iPhone 18 Pro's screen, which the recordings are made on.
    private static let aspect: CGFloat = 1206.0 / 2622.0

    var body: some View {
        GeometryReader { geo in
            let height = min(geo.size.height, geo.size.width / Self.aspect)
            let width = height * Self.aspect
            let bezel = max(5, width * 0.025)
            let corner = width * 0.15

            ZStack {
                screen
                    .scaleEffect(media.zoom, anchor: media.focus)
                    .frame(width: width - bezel * 2, height: height - bezel * 2)
                    .clipShape(RoundedRectangle(cornerRadius: corner - bezel, style: .continuous))
            }
            .frame(width: width, height: height)
            .background(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color.black)
            )
            .overlay(
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.18), lineWidth: 1)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.18), radius: 24, y: 12)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var screen: some View {
        ZStack {
            still
            if playsClip, let url = media.clipURL(for: colorScheme) {
                LoopingClip(url: url, isPlaying: isPlaying, onStart: onClipStart)
                    // A new scheme is a different recording.
                    .id(url)
            }
        }
    }

    @ViewBuilder
    private var still: some View {
        if UIImage(named: media.name) != nil {
            Image(media.name)
                .resizable()
        } else {
            Color(.secondarySystemBackground)
        }
    }
}

// MARK: - Notes

/// The last page: a short list of smaller changes.
private struct WhatsNewNotes: View {
    let notes: [WhatsNewNote]

    var body: some View {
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
        .frame(maxWidth: 420)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.clear)
                .liquidGlass(.regular, in: .rect(cornerRadius: 28))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private struct ProgressFill: View {
        let clock: WhatsNewView.PageClock

        var body: some View {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                GeometryReader { proxy in
                    Rectangle()
                        .fill(Color.primary)
                        .frame(width: proxy.size.width * clock.fraction(at: context.date))
                }
            }
            .clipShape(Capsule())
        }
    }
}

#Preview {
    WhatsNewView(pages: WhatsNewPage.all) {}
}
