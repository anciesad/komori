# Releasing Komori

Releases are built on the maintainer's Mac with `./release.sh`. It signs with a Developer ID, turns on the hardened runtime, makes a DMG, notarizes it with Apple and writes the Sparkle appcast. It publishes nothing.

## One-time setup

1. A **Developer ID Application** certificate in the login keychain (Xcode → Settings → Accounts → Manage Certificates).
2. A **notarytool profile** named `komori-notary`. Create an app-specific password at [account.apple.com](https://account.apple.com) (Sign-In and Security → App-Specific Passwords), then run:

   ```bash
   xcrun notarytool store-credentials komori-notary --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

   It asks for the app-specific password and keeps it in the keychain.
3. A **Sparkle signing key** named `komori`. Build once (`swift build`) so the Sparkle tools are downloaded, then run:

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys --account komori
   ```

   The private key stays in the keychain. Every future update must be signed with it, so back it up (`generate_keys --account komori -x komori-sparkle-key.txt`) somewhere safe, outside the repository. If it is lost, existing installs can't update any more.

The public key doesn't need to be committed: `release.sh` reads it from the keychain and writes it into the app's Info.plist. Builds made with `run.sh` have no key, so they never offer updates.

## Each release

1. Set the version in `Komori/Info.plist`: `CFBundleShortVersionString` (for example `0.2.0`) and increase `CFBundleVersion` by one. Sparkle compares `CFBundleVersion`.
2. Write `docs/release-notes/<version>.md` and add the version to `CHANGELOG.md`.
3. Run `./release.sh`. Notarization takes a few minutes.
4. Commit, tag `v<version>` and push the tag.
5. Create a GitHub release for the tag and attach both files from `build/release/`: `Komori-<version>.dmg` and `appcast.xml`. Paste the release notes.

Installed copies read `https://github.com/anciesad/komori/releases/latest/download/appcast.xml`, so the update appears as soon as the release is published. Don't mark a release as a pre-release unless you mean to hide it from updates: `latest` skips pre-releases.

`./release.sh --no-notarize` makes a signed DMG without notarization, for a local check.
