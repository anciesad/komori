# Changelog

All notable changes to Komori. Versions follow [Semantic Versioning](https://semver.org); the release notes shown in the app's update card live in `docs/release-notes/`.

## [0.1.5] - 2026-12-28

- Komori reopens Settings on the same page when macOS restarts it after a permission request. Closing the window yourself cancels restoration.
- Permission checks run independently, so a slow response from one app no longer blocks updates for other permissions. You can open System Settings while waiting for automation access.

## [0.1.4] - 2026-12-28

- Control playback in supported browsers including Safari and Chrome, and switch between YouTube and Twitch tabs without installing extensions.
- Open CPU, memory or network usage to see the busiest apps and their processes, including separate download and upload speeds.
- Widgets show placeholders while waiting for data. Weather search shows city names without country labels.
- Swapping languages in the translator keeps both languages distinct.

- The island hides again while a video or an app is full screen. On macOS 27 it could stay visible.
- The call view leaves when the call ends. It could stay in the island with a microphone on both sides, and a click on the right one muted the microphone.
- Apps that only listen to the Mac's sound, such as an equalizer or a screen recorder, no longer look like a call.
- About three times less CPU while something plays and the island is closed: a long title kept scrolling out of sight, and the equalizer laid out the whole island on every frame.
- Komori no longer leaves a background `log` process behind when it's killed or crashes, and stops the ones earlier versions left.
- Hints after copying: `1,240 miles`, `20%`, `2.5`, `1/2`, `1920x1080`, phone numbers and dates such as `31.02` are read correctly or left alone.
- ⌃⌥M outside a call shows “Microphone off” or “Microphone on” in the island. It used to mute the microphone for every app without a sign. The switch is Settings → Banners → Microphone.
- The microphone shows as muted only if the device really is muted. Microphones without a mute switch get their level back even if Komori was restarted in between.
- A sleep timer that runs out while the Mac is already asleep no longer sends it back to sleep when the lid opens.
- Changing the output device keeps the live equalizer going. Changes to the Dock or a colour profile no longer close an open island, and a new display doesn't interrupt the first launch, a call or an update.
- Shelf: a file you removed can be added again by hand, screenshots are recognized in every system language, the list survives a crash while saving.
- Translator: Return right after typing copies the new translation, not the previous one.
- Limits: connecting a status line twice keeps your previous one, a settings file that can't be read is never overwritten, a linked `settings.json` stays a link. A line you changed yourself stays after disconnecting.
- Calendar: events with no length at midnight and several repeats of one event on a day show correctly; the calendar list in Settings appears as soon as access is given.
- Lyrics: a lost connection isn't remembered as “no lyrics”.
- Widgets: a two-digit year in a countdown, sunrise and sunset with yesterday's data, the home city after an offline launch, undo when the player strip is already full.
- Brightness and volume keys go to macOS when Komori can't change the display or the output.
- Updates: the result of Check Now and of Retry is always shown, and a failed update no longer says “Updated” after a restart.
- “Reduce motion” in System Settings applies at once. The eyedropper removes its screenshot from the disk. The log file no longer grows without limit.

## [0.1.3] - 2026-12-23

- Translating a selection (⌃⌥T) uses the same language pair as the Translate tab: with Russian → English, Russian text goes into English and English text into Russian. It used to keep a separate language and could pick one macOS can't translate.
- Fixed a crash on Macs set to English: copying text or using the translator quit Komori.
- The translator recognizes other languages again: French, German, Spanish and others were taken for English, Chinese for Japanese.
- The first translation language is one macOS can translate. On a Mac in Armenian or Kazakh it's the next of the Mac's languages, or English.
- Replace works in browsers and Electron apps (Slack, Discord, Claude and others), where it used to do nothing. If the app can't take the text, the translation stays on the clipboard.
- After Replace or Copy in the translator, the keyboard goes straight back to your app.

## [0.1.2] - 2026-12-23

- Updates arrive in the island: a card with what's new, Later and Update. Update downloads, installs and restarts Komori by itself; no separate update window. A running timer finishes first. Later, or leaving the card alone, hides it for a day.
- Komori checks for updates at launch (if the last check was over an hour ago) and every 4 hours, on by default. Settings → General has Check Now, the result and the switch for automatic checks.

## [0.1.1] - 2026-12-21

- The island hides while an app is full screen (a film, a video). Point at the notch to bring it back. Settings → General → Visibility.
- Hints after copying: copy a colour, a price, a time with a time zone, a link, units, a sum, a date or foreign text, and the island shows the result in place of “Copied”. Click it or press ⌘C again to copy the result, or rest the pointer on it to pick another variant (colour formats, other currencies, “Add to Calendar” for a time). New Settings section, After Copying; it replaces the shelf's “Copying and eyedropper” option.
- The “Copied” confirmation is a green filled check everywhere; Settings sidebar icons sit at the System Settings size.
- Defaults follow the Mac's region: the main currency for hints, 12- or 24-hour time everywhere (calendar, timer, world clocks, limits), the interface language on a new install, the second language for translation, and the crypto widget's currency.

## [0.1.0] - 2026-12-21

First public release.

- Player, shelf, HUD, timer and calendar, call check, AI limits, translator, widgets and eyedropper.
- AI limits for Claude Code, Codex (CLI, ChatGPT Mac app, IDE extension) and Antigravity CLI, read only from files those tools keep on the Mac.
- The island follows the real size of the notch, and shows on the lock screen.
- Settings laid out like System Settings, with a sidebar and search.
- A click on the island during a call brings the call app forward.
- English and Russian interface.
- Permissions are asked in place, when a feature needs them.
- In-app updates through Sparkle.
- Support Komori… in Settings, and a Buy Me a Coffee link on GitHub.
- Report a Bug and Copy Diagnostics in the menu and in Settings. Nothing is sent anywhere by itself.
- Signed with a Developer ID and notarized by Apple.
