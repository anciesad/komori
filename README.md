<div align="center">

<!-- Hero visual goes here: <img src="docs/hero.png" alt="Komori in the MacBook notch" width="720"> -->

# Komori

**A Dynamic Island for the MacBook notch.**
Music, a shelf for files, a timer, your calendar, AI limits, translation and widgets, tucked into the black strip at the top of your screen.

[Build from source](#build-from-source) · [Contributing](CONTRIBUTING.md)

</div>

---

*Komori (蝙蝠) is Japanese for "bat". Like a bat, it hangs from the top edge and only opens up when you need it.*

## Features

| | |
|---|---|
| **Player** | What's playing in any app, with artwork, a live equalizer that follows the actual audio, synced lyrics, and output device switching. |
| **Shelf** | Drop files on the notch, or let Komori catch copied images, colours and text, fresh screenshots and Figma exports. On-device text recognition, QR codes, background removal, quick convert and AirDrop. |
| **HUD** | Volume and brightness, charging and AirPods battery, without the system overlays. |
| **Timer & calendar** | Focus and sleep timers, today's events and reminders, and a nudge before the next meeting. |
| **Call** | A camera check before you join a meeting. |
| **AI limits** | How much of your Claude, Codex and other AI tool limits you have used, read only from files those apps already keep on your Mac. |
| **Translate** | A quick translator and dictionary in the island. |
| **Widgets** | Crypto and currency rates, weather and air quality, world clocks, sunrise and sunset, countdowns, Shortcuts and GitHub pull requests. No API keys required. |
| **Eyedropper** | Pick any colour on screen with a loupe. |

English and Russian interface.

## Requirements

- A Mac with a notch (MacBook Air M2 or newer, MacBook Pro 14"/16" 2021 or newer). Other Macs work, but the island floats under the menu bar.
- macOS 15 Sequoia or later. Some features, such as AI-generated screenshot names, need newer macOS versions and turn off silently when unavailable.

## Install

Ready-made builds are coming to [Releases](https://github.com/anciesad/komori/releases). Until then, [build it from source](#build-from-source): it takes a couple of minutes.

## Build from source

You need Xcode 16 or later (Swift 6 toolchain). Homebrew is optional.

```bash
git clone https://github.com/anciesad/komori.git
cd komori
./run.sh          # builds build/Komori.app and launches it
```

Or open `Package.swift` in Xcode, pick the **Komori** scheme and press ⌘R.

`run.sh` signs the app with your first "Apple Development" certificate if you have one, so macOS remembers the permissions you grant between builds. Without one it falls back to ad-hoc signing, and macOS may ask for access again after each rebuild.

## Permissions

Komori asks only for what a feature needs, when you first use it:

| Permission | Used for |
|---|---|
| Audio capture | Moving the equalizer in time with the music. Nothing is recorded. |
| Calendars, Reminders | Showing today's events and ticking off reminders. |
| Camera | The pre-call camera preview. Nothing is recorded. |
| Bluetooth | Connecting AirPods from the island. |
| Desktop, Downloads | Catching new screenshots and Figma exports for the shelf. |
| Screen recording | The eyedropper loupe. |

Everything runs on your Mac. Komori has no account, no analytics and no server of its own. Widgets fetch public data straight from open APIs (Coinbase, Binance, Frankfurter, Open-Meteo, LRCLIB, GitHub).

## How it works

- **Window.** A borderless panel above the menu bar on every display and Space, including full-screen apps. Clicks pass through everywhere except the island itself.
- **Now Playing.** Since macOS 15.4, the private MediaRemote framework only answers Apple processes. Komori loads a tiny bridge (`MediaBridge/bridge.m`) into the system `/usr/bin/perl`, which is still allowed to ask. This is why Komori can't ship on the Mac App Store.
- **Live equalizer.** A Core Audio process tap with an FFT, running only while music plays.
- **Motion.** All animation timings and geometry live in `Komori/Resources/motion-tokens.json`.

More detail for contributors is in [CONTRIBUTING.md](CONTRIBUTING.md).

## Contributing

Bug reports, ideas and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first, and check open issues before starting something big.

## Credits

- Icons: [Solar Icon Set](https://www.figma.com/community/file/1166831539721848736) by 480 Design, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Lyrics: [LRCLIB](https://lrclib.net).
- Weather and air quality: [Open-Meteo](https://open-meteo.com).
- Exchange rates: [Frankfurter](https://frankfurter.dev).
- Device images (AirPods, MacBook): from [AppleDB's apple-device-images](https://github.com/littlebyteorg/apple-device-images) by littlebyteorg. The product images themselves are Apple's. If you are a rights holder and want them removed, please open an issue.

Product names, logos and brands shown in the app (Claude, ChatGPT, Cursor, Figma, AirPods, coin logos and others) belong to their owners and are used only to identify those services. Komori is not affiliated with or endorsed by any of them.

## License

[GPL-3.0](LICENSE). You can use, study, change and share Komori. If you distribute a modified version, it must stay open source under the same license.

The source code is and will stay free. In the future, ready-made builds (notarized, with automatic updates) may also be offered for a fee, built from this same open code. Contributions stay under GPL-3.0 and can never be made closed source, by anyone, including the maintainer.
