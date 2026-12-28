<div align="center">

<img src="docs/hero.png" alt="Komori in the MacBook notch" width="720">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/brand/komori-mark-white.svg">
  <img src="docs/brand/komori-mark-black.svg" alt="Komori bat" width="120">
</picture>

# Komori

**A Dynamic Island for the MacBook notch.**
Music, a shelf for files, a timer, your calendar, AI limits, translation and widgets, tucked into the black strip at the top of your screen.

[Download](#install) · [Build from source](#build-from-source) · [Contributing](CONTRIBUTING.md)

<a href="https://buymeacoffee.com/anciesad"><img src="https://img.shields.io/badge/Buy%20me%20a%20coffee-support%20Komori-000000?style=flat&logo=buymeacoffee&logoColor=white" alt="Buy me a coffee"></a>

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
| **Call** | A camera check before you join a meeting. During a call the island shows the call app (Zoom, Telegram, FaceTime and others), and a click on it brings that app forward. ⌃⌥M mutes the microphone for every app, at any time, and the island says whether it's off or on. |
| **AI limits** | How much of your Claude Code, Codex and Antigravity CLI limits you have used, read only from files those apps already keep on your Mac. Only Claude Code has been tested so far, see [AI limits: what's tested](#ai-limits-whats-tested). |
| **Translate** | A quick translator and dictionary in the island. Select text in any app and press ⌃⌥T to translate it by the same language pair; Replace puts the translation in its place. |
| **Widgets** | Crypto and currency rates, weather and air quality, world clocks, sunrise and sunset, countdowns, Shortcuts and GitHub pull requests. No API keys required. |
| **Eyedropper** | Pick any colour on screen with a loupe. |
| **After copying** | Copy a colour, a price, a time with a time zone, a link, units, a sum, a date or text in another language, and the island shows what it becomes: `#FF6A00` → `255 106 0`, `$40` → the currency of your Mac's region, `15:00 PST` → your time, a link without `utm` tails (or as Markdown). Click the island or press ⌘C again to copy the result; rest the pointer on it to see every variant (RGB, HSL, OKLCH, SwiftUI; other currencies; your time and "Add to Calendar") and point at the one you need: a click or ⌘C copies it. Worked out on your Mac (currency rates come from the rates widget's source); nothing you copy is stored or logged, and passwords are ignored. Settings → After Copying. |
| **Your region's defaults** | Currency, units, 12- or 24-hour time, the interface language and the second translation language start from your Mac's region and languages. Change any of them in Settings. |
| **Full screen** | While a film, a video or any app is full screen, the island hides. Point at the notch to bring it back. On by default; Settings → General → Visibility. |
| **Lock screen** | Music and charging stay visible while the Mac is locked. On by default; turn it off in Settings → General → Visibility. |
| **Updates in the island** | No update windows: a new version comes as a card in the island when it's free (not during a call or full screen), once a session. Update does everything by itself, including the restart; Later hides it for a day. Komori checks at launch if the last check was over an hour ago, then every 4 hours. Settings → General → Updates. |
| **Settings** | Laid out like System Settings: a sidebar with General, Banners, Shelf, After Copying, Player, Timer, Calendar, Limits, Translate, Keys and Permissions, and a search field that finds any setting. |

English and Russian interface.

## Requirements

- A Mac with a notch (MacBook Air M2 or newer, MacBook Pro 14"/16" 2021 or newer). Other Macs work, but the island floats under the menu bar. See [Compatibility](#compatibility) for what has been tested.
- macOS 15 Sequoia or later. Some features, such as AI-generated screenshot names, need newer macOS versions and turn off silently when unavailable.

## Compatibility

Komori has been built and tested on one Mac so far:

- **MacBook Pro 16" (M2 Pro, 2023)**, macOS 27.2, default display scaling (1728 × 1117). The notch there is 185 × 32 pt, and the designs are drawn for that size.

Everything below is handled in code but nobody has checked it on real hardware yet. If you have one of these setups, please try it and report what you see in [Help test on other Macs](https://github.com/anciesad/komori/issues/1).

| Setup | What Komori does | Status |
|---|---|---|
| MacBook Pro 14" (2021 or newer) | Measures the notch at launch and sizes the island to it | Untested |
| MacBook Air 13" and 15" (M2 or newer) | Same: the island follows the measured notch | Untested |
| Other display scalings ("Larger Text", "More Space") | The notch changes size in points; Komori measures it again when the display changes | Untested |
| Macs without a notch (older MacBooks, iMac, Mac mini, Mac Studio) | Draws a 185 × 32 island under the menu bar, or hides it (Settings → General). Height is adjustable from 24 to 40 pt | Untested |
| External displays next to a notched MacBook | One island per display; volume and brightness show on the display under the pointer | Untested |
| Clamshell mode (lid closed, external display only) | Treated as a Mac without a notch | Untested |
| Menu bar set to auto-hide, full-screen apps | No special handling yet | Unknown |
| macOS 15 Sequoia and macOS 26 | Should build and run (the minimum is macOS 15); some features turn off on older systems | Untested |

To preview another notch size on your own Mac, set a fake one and relaunch Komori:

```bash
defaults write io.github.anciesad.komori debugNotch -string "220x38"
```

Remove it with `defaults delete io.github.anciesad.komori debugNotch`.

### AI limits: what's tested

Komori reads limits only from files the AI tools themselves keep on your Mac. It doesn't sign in anywhere and doesn't use anyone's tokens. Only Claude Code has been checked with a real account.

| Tool | Where Komori reads it | Status |
|---|---|---|
| Claude Code | The status line Claude Code passes to a small script in `~/.claude/settings.json` (Komori asks before adding it) | Tested |
| Claude Mac app | `plan-usage-history.json` the app keeps in `~/Library/Application Support/Claude`. Percentages only, no reset times | Untested |
| ChatGPT / Codex | `rate_limits` in Codex session logs (`~/.codex/sessions`). The Codex CLI, Codex in the ChatGPT Mac app and the IDE extension all write there. These are Codex limits; ordinary ChatGPT chats have no such file | Untested |
| Antigravity CLI (`agy`) | The official [status line](https://antigravity.google/docs/cli/statusline) agy passes to a small script in `~/.gemini/antigravity-cli/settings.json` (Komori asks before adding it). Gemini and Claude/GPT quotas are shown as one row, whichever has less left | Untested |
| Antigravity app and IDE | No file and no status line with limits. The only way in is the app's private local server or Google's servers with your sign-in, which Google doesn't allow for third-party apps | Not supported |
| Gemini CLI | Shows quota in `/stats`, but doesn't save it anywhere. The numbers are only on Google's servers, behind your sign-in token | Not supported |
| Cursor | Nothing about usage is kept on the Mac, and the Cursor CLI status line has no limits. The numbers are only on cursor.com, behind your sign-in | Not supported |

If you use one of these tools and the numbers look wrong or missing, please say so in an issue with Report a Bug.

## Install

**[Download Komori for macOS](https://github.com/anciesad/komori/releases/latest)** (Apple silicon, macOS 15 or later). Open the DMG and drag Komori to Applications. It's signed and notarized by Apple, and it updates itself from then on (Settings → General → Updates). A new version shows up as a card in the island with what's new (from 0.1.2 on): Update downloads, installs and restarts Komori by itself, Later hides it for a day, and a right-click skips that version. Turn off automatic checks in Settings → General.

All versions are on the [Releases](https://github.com/anciesad/komori/releases) page. You can also [build it from source](#build-from-source).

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

Everything runs on your Mac. Komori has no account, no analytics and no server of its own. Widgets fetch data directly from services (Coinbase, Binance, Frankfurter, Apple Maps, Open-Meteo, LRCLIB, GitHub).

## How it works

- **Window.** A borderless panel above the menu bar on every display and Space, including full-screen apps. Clicks pass through everywhere except the island itself.
- **Now Playing.** Since macOS 15.4, the private MediaRemote framework only answers Apple processes. Komori loads a tiny bridge (`MediaBridge/bridge.m`) into the system `/usr/bin/perl`, which is still allowed to ask. This is why Komori can't ship on the Mac App Store.
- **Live equalizer.** A Core Audio process tap with an FFT, running only while music plays.
- **Motion.** All animation timings and geometry live in `Komori/Resources/motion-tokens.json`.

More detail for contributors is in [CONTRIBUTING.md](CONTRIBUTING.md).

## Contributing

Bug reports, ideas and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first, and check open issues before starting something big.

## Credits

Full license texts for the bundled libraries and artwork are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), which also ships inside the app.

- Icons: [Solar Icon Set](https://www.figma.com/community/file/1166831539721848736) by 480 Design, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
- Lyrics: [LRCLIB](https://lrclib.net).
- Weather and air quality: [Open-Meteo](https://open-meteo.com). City search uses Apple Maps with Open-Meteo as a fallback.
- Exchange rates: [Frankfurter](https://frankfurter.dev). Crypto prices: Coinbase Exchange and Binance public market data.
- Updates: [Sparkle](https://sparkle-project.org). WebP and zstd: [libwebp](https://chromium.googlesource.com/webm/libwebp), [Zstandard](https://github.com/facebook/zstd).
- Flags: [circle-flags](https://github.com/HatScripts/circle-flags) (MIT). Coin and service logos: [Cryptocurrency Icons](https://github.com/spothq/cryptocurrency-icons) and [SVG Logos](https://github.com/gilbarbara/logos) (CC0).
- Device images (AirPods, MacBook): from [AppleDB's apple-device-images](https://github.com/littlebyteorg/apple-device-images) by littlebyteorg. The product images themselves are Apple's. If you are a rights holder and want them removed, please open an issue.

Product names, logos and brands shown in the app (Claude, ChatGPT, Cursor, Figma, AirPods, coin logos and others) belong to their owners and are used only to identify those services. Komori is not affiliated with or endorsed by any of them.

## Support

Komori is free and open source. If it makes your notch more useful, you can [buy me a coffee](https://buymeacoffee.com/anciesad). It's also in the app: **Support Komori…** in Settings → General.

## License

[GPL-3.0](LICENSE). You can use, study, change and share Komori. If you distribute a modified version, it must stay open source under the same license.

Komori is free, both the source code and the signed, notarized builds on the [Releases](https://github.com/anciesad/komori/releases) page. Contributions stay under GPL-3.0 and can never be made closed source, by anyone, including the maintainer.
