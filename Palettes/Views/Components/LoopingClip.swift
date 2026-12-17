//
//  LoopingClip.swift
//  Palettes
//
//  Plays a bundled screen recording on a loop, muted, drawn as SwiftUI
//  images rather than through an AVPlayerLayer, so the What's New card can
//  clip, scale and blur-replace it like any other view (a hosted player
//  layer sits outside those transitions and flashes as they run).
//

import AVFoundation
import SwiftUI
import VideoToolbox

struct LoopingClip: View {
    let url: URL
    var isPlaying = true
    /// Called once, when the first frame is up, with the recording's length.
    var onStart: (TimeInterval) -> Void = { _ in }

    /// Made on appear: a default value would build (and drop) a player each
    /// time the parent redraws.
    @State private var player: LoopingClipPlayer?

    var body: some View {
        // Every display refresh (120 Hz with ProMotion), so each of the
        // recording's 60 frames a second is shown on time.
        TimelineView(.animation(minimumInterval: nil, paused: !isPlaying)) { context in
            if let frame = player?.frame(at: context.date) {
                Image(decorative: frame, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .onAppear {
            let player = player ?? LoopingClipPlayer()
            self.player = player
            player.onFirstFrame = onStart
            player.play(url)
            player.setPlaying(isPlaying)
        }
        .onChange(of: isPlaying) { _, playing in player?.setPlaying(playing) }
        .onDisappear { player?.stop() }
    }
}

/// An `AVPlayer` looping one item, read back a frame at a time.
@MainActor
final class LoopingClipPlayer {
    /// Not main-actor isolated: the synthesized isolated deinit crashes on
    /// iOS 17/18 (see CLAUDE.md).
    nonisolated deinit {}

    private let player = AVPlayer()
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ])
    private var loopObserver: NSObjectProtocol?
    /// The last frame decoded, held while the player has nothing newer.
    private var current: CGImage?
    /// Told once, when the first frame decodes, how long the recording is.
    var onFirstFrame: ((TimeInterval) -> Void)?

    func play(_ url: URL) {
        guard player.currentItem == nil else { return }
        let item = AVPlayerItem(url: url)
        item.add(output)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.actionAtItemEnd = .none
        // Never interrupt the user's own audio.
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        player.replaceCurrentItem(with: item)
        loopObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
        }
        player.play()
    }

    func setPlaying(_ playing: Bool) {
        guard player.currentItem != nil else { return }
        if playing { player.play() } else { player.pause() }
    }

    func stop() {
        onFirstFrame = nil
        player.pause()
        if let loopObserver { NotificationCenter.default.removeObserver(loopObserver) }
        loopObserver = nil
        player.currentItem?.remove(output)
        player.replaceCurrentItem(with: nil)
        current = nil
    }

    func frame(at date: Date) -> CGImage? {
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time),
              let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
        else { return current }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image)
        if let image {
            if current == nil, let onFirstFrame, let item = player.currentItem {
                self.onFirstFrame = nil
                let total = item.duration.seconds
                // Reported after the frame is drawn, not during it.
                Task { @MainActor in onFirstFrame(total.isFinite ? total : 0) }
            }
            current = image
        }
        return current
    }
}
