# Contributing to Komori

Thanks for wanting to help. Komori is a small project with a strong opinion about how things look and move, so a little context up front saves everyone time.

## Before you start

- **Bugs:** choose **Report a Bug…** in Komori's menu bar menu (or Settings → General). It opens the bug template on GitHub with the version, macOS, Mac model, notch and permissions filled in. **Copy Diagnostics** next to it puts the recent log on the clipboard, with quoted text, paths, links and e-mail addresses removed, for you to read and paste. For anything visual, add a screenshot or a short screen recording.
- **Small fixes** (typos, crashes, obvious bugs): just open a pull request.
- **New features or visual changes:** open an issue or a discussion first and describe the idea. Komori deliberately keeps the island calm, and not every good feature fits in it. Agreeing on the shape first means your work doesn't get turned down at the end.

## Setting up

Requirements: macOS 15 or later, Xcode 16 or later. Homebrew is optional.

```bash
git clone https://github.com/anciesad/komori.git
cd komori
./run.sh            # release build into build/Komori.app, then launch
./run.sh debug      # debug build
```

Xcode works too: open `Package.swift`, pick the **Komori** scheme, press ⌘R.

The repository ships prebuilt `libKomoriWebP.dylib` and `libKomoriZstd.dylib` in `Komori/Resources`. If Homebrew's `libwebp` and `zstd` are installed, `run.sh` rebuilds them from `WebPBridge/` and `ZstdBridge/`. The MediaRemote bridge is always rebuilt from `MediaBridge/bridge.m`.

### Debugging without the mouse

Komori listens for debug commands, so you can drive the island from the terminal:

```bash
swiftc scripts/komorictl.swift -o build/komorictl
build/komorictl expand | collapse | peek | toggle
build/komorictl page1 … page9
build/komorictl volume | brightness | charging | airpods
build/komorictl "w demo 1"     # widgets demo set (overwrites your widget layout, back it up first)
```

The log lives at `~/Library/Application Support/Komori/log.txt`.

While iterating, macOS may ask for folder access on every rebuild. To silence it:

```bash
defaults write io.github.anciesad.komori noFolderWatch -bool YES   # turn back on with: defaults delete io.github.anciesad.komori noFolderWatch
```

## Project layout

```
Komori/
  Sources/        all Swift code, one file per feature (Shelf, Widgets, Timer, …)
    Design/       design system: DS tokens, motion tokens, island shape, icons, tooltip
  Resources/      icons, images, motion-tokens.json, prebuilt dylibs
  Info.plist
MediaBridge/      Now Playing bridge loaded into /usr/bin/perl
WebPBridge/       WebP encoder for shelf quick actions
ZstdBridge/       zstd for reading Figma clipboard data
scripts/          debug command sender, bundle.sh (used by run.sh and release.sh)
release.sh        signed, notarized release build (see docs/RELEASING.md)
docs/             DESIGN.md (design system), RELEASING.md, release notes, brand assets
THIRD_PARTY_NOTICES.md  licenses of bundled code and artwork
run.sh            build, bundle, sign, launch
```

Good places to start reading: `IslandController.swift` (the window), `IslandModel.swift` (state and transitions), `IslandRoot.swift` (tabs), `Design/` (the design system).

## Code guidelines

- **Swift and SwiftUI**, no third-party packages besides [Sparkle](https://sparkle-project.org) for updates. If you think another dependency is worth it, ask in an issue first.
- **Never block the main thread.** File access, screen capture and permission checks run in the background. Several macOS 15+ capture and privacy APIs hang when called on the main thread from an app like this.
- **Strings:** every visible string goes through `L(…)` in `Strings.swift` and needs both an English and a Russian version.
- **Colours, fonts, spacing, radii and motion** come from the design system in `Komori/Sources/Design` (`DS` and `T`). Don't hard-code them in views. If a token is missing, add it there and to [docs/DESIGN.md](docs/DESIGN.md).
- **Privacy:** no analytics, no tracking, no new network calls without a clear reason in the PR. Data that leaves the Mac must be public data from a public API, with no keys and no user identifiers.

## Design guidelines

Komori has a specific look, written down in **[docs/DESIGN.md](docs/DESIGN.md)**: colours, type, radii, icons, motion, interaction and the patterns for tiles, banners, compact and empty states. The values are in code, in `Komori/Sources/Design`. Pull requests that change the UI are reviewed against it. The short version:

- The island is pure black, with no gradients and no glow. Accent colours have meanings.
- Nothing is drawn in the camera area of the notch.
- Corners are superellipses, and nested corners are concentric.
- Icons come from the Solar set: Linear when inactive, Bold when active.
- Motion eases out with no overshoot or bounce, except short press feedback. Numbers roll (`.contentTransition(.numericText())`).
- The pointer stays an arrow. Reuse the existing hover, press and tooltip patterns instead of inventing new ones.

For any visual change, attach a before/after screenshot or a short recording to the pull request.

## Pull requests

1. Fork the repo and create a branch from `main`.
2. Keep each pull request focused on one change.
3. Make sure `./run.sh` builds without new warnings and the app launches.
4. Fill in the pull request template, including how you tested it.

By submitting a pull request, you agree that your contribution is licensed under the project's [GPL-3.0 license](LICENSE).

## Code of conduct

Everyone taking part in this project is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
