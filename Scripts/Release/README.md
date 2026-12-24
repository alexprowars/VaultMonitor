# Packaging VaultMonitor

Run these commands from the repository root on an Apple silicon Mac with Xcode 26 or later, Go 1.26 or later and Python 3.11 or later. The first build resolves the packages pinned in [Package.resolved](../../VaultMonitor.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved) and [go.mod](../../Agent/go.mod). If Xcode asks about `SwiftTermBuildInfoPlugin`, review and enable the plugin in Xcode before continuing.

| Command | Result |
| --- | --- |
| `make test` | Runs macOS tests in the background, skipping checks that need visible windows or menus |
| `make test-ui` | Runs the full macOS suite, including tests that open windows and may take focus |
| `make app` | Builds the local app in `.build/Xcode/Build/Products/Release/` without Sparkle |
| `make dmg` | Builds the app with Sparkle, verifies the mounted image and writes the DMG and its SHA-256 file to `dist/` |
| `make release` | Builds the image, signs and verifies the update, then stages all three files in `dist/releases/v<version>/` |

These commands keep all files local. [tools.sh](tools.sh) checks the Sparkle archive and Python wheels against pinned hashes and keeps the packaging tools in `.build/distribution/`.

The DMG contains an ad hoc signed app with Hardened Runtime and no Apple notarization. Only this build uses the [library validation exception](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.cs.disable-library-validation) so the app can load the bundled Sparkle framework without a Developer ID team. The packaging scripts check the framework and app signatures before distribution.

## Signing updates

[Sparkle](https://sparkle-project.org/documentation/publishing/) signs the disk image and the XML feed separately from macOS code signing. [Updates.plist](Updates.plist) contains the public key and feed URL. The matching private key is in the maintainer’s macOS Keychain under the account `com.vaultmonitor.mac`. Keep a secure backup outside the repository. Never put the key in source files, command arguments or build logs.

Reuse the same identity for subsequent releases. For a new fork, change the bundle identifier, the matching account in [config.sh](config.sh), the GitHub feed URL and the repository check in the workflow. Run `bash Scripts/Release/tools.sh`, use `.build/distribution/Sparkle/bin/generate_keys --account <new-bundle-id>` with your own identifier, and put the new **public** key in `SUPublicEDKey` before building. Existing installations trust the key embedded in their original app.

## Publishing a stable release

1. Increase `MARKETING_VERSION` and the integer `CURRENT_PROJECT_VERSION` for the app and widget in both configurations of the [Xcode project](../../VaultMonitor.xcodeproj/project.pbxproj). Sparkle compares the integer build number.
2. Run `make test-ui` and `make release` from the revision you intend to tag. The scripts verify the architecture, minimum macOS version, resources and signatures. They also check the feed against the bundle identifier, build, download URL and exact DMG size.
3. In `dist/releases/v<version>/`, run `shasum -a 256 -c VaultMonitor-*.dmg.sha256`. Copy the app out of the image, eject it and test first launch. For subsequent versions, also test an upgrade from the previous release.
4. Push the commit and its matching tag, for example `v0.7.0`. Open [GitHub Releases](https://github.com/alexprowars/VaultMonitor/releases), select that tag, and attach the three files from the same version directory. For version 0.7.0 these are `VaultMonitor-0.7.0-arm64.dmg`, `VaultMonitor-0.7.0-arm64.dmg.sha256` and `appcast.xml`. Keep the filenames and signed bytes unchanged.
5. Review the notes and attachments, then publish as the latest stable release. Verify that the [latest feed](https://github.com/alexprowars/VaultMonitor/releases/latest/download/appcast.xml) and its download match the staged files. Check **VaultMonitor → Check for Updates…** from the installed app.

## GitHub Actions

The [VaultMonitor DMG workflow](../../.github/workflows/release.yml) runs tests and packages a disk image on manual dispatch and on version tags. A tag must match the Xcode version. A manual run only produces the `VaultMonitor-arm64` artifact.

By default the key stays on the Mac. To sign a CI build locally, check out the matching tag, copy the artifact’s DMG and checksum to `dist/`, then run `bash Scripts/Release/tools.sh` and `bash Scripts/Release/appcast.sh` with Xcode selected. This signs the exact image from CI without rebuilding it. Use the resulting version directory for publication.

For tags in the upstream repository, an optional Actions secret named `SPARKLE_PRIVATE_KEY` enables signing and creation of a **draft** release. Only the signing step receives the secret. Review workflow changes and protect release tags before enabling this option. Publication remains a separate step.
