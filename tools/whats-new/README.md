# What's New clips

The What's New card shows each feature as a screen recording inside a frame of
the device it's running on: iPhone, iPad (portrait or landscape) and iPhone Duo
(inner display, portrait or landscape, or the outer display). Every feature
needs a recording for each of those six frames, in light and dark: 12 per
feature.

The recordings live in the asset catalog as data sets
(`Palettes/Utilities/Assets.xcassets/WhatsNew/<name>.dataset`), each marked for
the iPhone or iPad idiom, so App Store thinning downloads a device only its
own. `WhatsNewClips` writes the one being shown to Caches for AVFoundation.

## For a new release

1. **Pages.** Change `WhatsNewPage.all` and `WhatsNew.release` in
   `Palettes/Views/Onboarding/WhatsNew.swift`. A page's `WhatsNewMedia(name:)`
   names its clips: `<name>-<device>-<light|dark>`.
2. **Record.** Record each feature on each device in each scheme, with
   `xcrun simctl io <device> recordVideo --codec=h264 <file>.mov`. Use an
   iPhone, an iPad, and an iPhone Duo (open: display 3, both orientations;
   closed: display 1, via `--display=`); stop it with Ctrl-C (SIGINT) so the
   file is finalized. Keep the screen still between steps:
   the encoder squeezes out idle stretches. Put the `.mov` files in one folder.
3. **Manifest.** Copy the last release's `<version>.tsv` and list one row per
   clip: its name, the recording, and any trims (`START=` / `ENDCUT=` seconds
   off the ends, `CUT="a,b;c,d"` stretches to drop, in seconds of the
   retimed clip, `HOLD="t,s;…"`, earliest first, to freeze the frame at t for s seconds,
   say to leave time to read a menu; also in seconds of the retimed clip,
   after any CUT).
4. **Encode.** Run:

   ```bash
   tools/whats-new/clips.sh tools/whats-new/<version>.tsv <recordings-folder> --prune
   ```

   It encodes every clip into its data set, removes last release's (`--prune`),
   scores each clip against its master at the size it's drawn, fails if one
   falls below the quality floor, and prints the download size per device.
   Pass a name fragment to redo a few clips: `... <folder> Modes-ipad`.
5. **Check.** `WhatsNewTests` checks every page has all its clips (run it on
   an iPhone and an iPad simulator: each holds only its own idiom's). Look at
   the card on each device, light and dark.

## Sizes

Each clip is encoded at the size the card draws its device's screen, measured
on the largest device of its kind. If the card's layout changes, re-measure
(screenshot the card, measure the screen inside the frame in device pixels)
and update `WIDTH` in `clips.sh`.
