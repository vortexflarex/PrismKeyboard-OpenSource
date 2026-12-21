# Prism Keyboard

An English iPhone keyboard and companion settings app focused on customization, offline suggestions, emoji, clipboard clips and optional online GIF search.

**Version 1.0.10.** This is a proposed public release snapshot of the private project's December 5, 2026 build. The matching private GitHub workflow completed successfully. The flattened release layout has not yet been built.

**This download contains source code, not an installable IPA.** The core Swift tests passed in Linux. The iOS app still needs an Xcode build, signing and testing on a physical iPhone. No App Store submission is involved.

## Included

- English QWERTY keyboard, number row on by default, symbols and accented letters.
- Suggestions, offline word learning and next-word counts, supplemented by Apple's public spelling checker.
- Separate prediction and autocorrect controls; Off, Gentle and Standard correction modes.
- Protected slang and nicknames, hidden suggestions, learned-word management, and undo for the latest automatic correction.
- Capitalization, double-space period, repeat-delete, and dragging the spacebar to move the cursor.
- Six themes managed only in the app: Soft Dark, Minimal Light, Minimal Dark, Midnight, Purple and Custom.
- Theme previews, custom colors, keyboard height, key sounds and optional feedback.
- Searchable emoji with categories, recent emoji and skin-tone choices on supported hand emoji.
- GIPHY GIF and sticker search, trending results, favorites and personal imported stickers.
- Saved clipboard clips, pinning and manual capture of copied text.
- Export/import for Prism's own saved data, with portable JSON backups in Files.
- Speech recognition in the companion app, with an on-device-only option.
- Experimental swipe typing using a small geometric decoder and bundled vocabulary. It is off by default.

## What still needs verification

1. A successful Xcode build of both targets. This workspace had no Xcode or iOS SDK.
2. Signing with a profile supporting the embedded keyboard **and App Groups**.
3. Real-device keyboard behavior, layout, dictation, image paste, memory usage and recovery after extension restarts.
4. Live GIPHY requests after an API key is supplied. No key is bundled and the live API has not been tested here.

This is a custom initial implementation. Its prediction and swipe engines do not have SwiftKey's trained models or accuracy. It cannot read SwiftKey's private learned model. Backup/import supports Prism's format, not SwiftKey exports.

## Build without owning a Mac

The included GitHub Actions workflow uses a Mac build runner:

1. Use a repository you own for the build.
2. Upload the contents of this `PrismKeyboard` folder at the repository root, including `.github/workflows/build.yml`.
3. Open the repository's **Actions** tab and choose **Build Prism IPA**.
4. Click **Run workflow**. It runs the core tests, builds the app and embedded keyboard, and packages an unsigned IPA.
5. After a successful run, download **Prism-unsigned-IPA-1.0.10** from the run's artifacts and extract `Prism-unsigned.ipa`.
6. Sign the IPA and its embedded keyboard using a signing setup that supports their shared App Group. Then install on your registered iPhone.

The private repository workflow completed successfully for the original source archive; this reorganized snapshot has not been built. GitHub runner availability and any account limits belong to your GitHub account. A first Mac build may expose iOS-specific compile issues that the Linux checks cannot detect.

## Build on a Mac

Requirements: Xcode 26.2 for the device build and Xcode 16.4 for the simulator workflow, iOS 16 or later, Python 3 and a signing setup with App Groups support.

Open `PrismKeyboard.xcodeproj` and select the **Prism** scheme. For direct installation, choose your Apple development team for **both** targets. Set a unique `PRISM_BUNDLE_ID` under the project's build settings if necessary. `PRISM_APP_GROUP` defaults to `group.$(PRISM_BUNDLE_ID)`; register and provision that App Group for both targets.

For an unsigned device IPA:

```bash
bash Scripts/build-ipa.sh
```

The script produces `build/Prism-unsigned.ipa` **only after compiling a real arm64 iOS app**. It does not rename a source ZIP into an IPA. It checks that the keyboard extension is embedded and that the shared-container identifiers match.

For simulator testing, choose an iPhone simulator in Xcode and run the Prism scheme, then enable Prism under the simulator's Keyboard settings. Dictation and certain permissions require a real device.

## Important for KravaSigner or another installer

A keyboard is more demanding to sign than a simple standalone app:

- Keep `Prism.app/PlugIns/PrismKeyboard.appex`; sign the extension as well as the containing app.
- Both provisioning profiles must authorize the same `com.apple.security.application-groups` entitlement.
- The entitled group must match `PrismAppGroup` in both installed Info.plist files.
- If the signer rewrites identifiers, it must keep the app, extension, group identifiers and profiles consistent.
- A generic signing certificate does not by itself prove App Groups are supported. Confirm that capability with the signing provider.

Without shared storage, the app displays a setup message and the keyboard cannot receive app-managed themes, backups or saved items. The source includes this check rather than silently claiming persistence is working.

## Enable the keyboard

After installation: **Settings → General → Keyboard → Keyboards → Add New Keyboard → Prism**. Select Prism and enable **Allow Full Access** for shared saved data, clipboard actions and online GIF search. Hold the globe key while typing and select Prism.

Basic typing works without network access. Password fields, some phone fields and apps that reject third-party keyboards use Apple's keyboard; Prism cannot prevent this.

## GIPHY

Create your own API key at [GIPHY Developers](https://developers.giphy.com/dashboard/) and enter it under **Prism → Settings → GIFs & stickers**. No service account or secret key has been created on your behalf.

Search runs directly from the device, requires Full Access and is subject to GIPHY's limits. Static thumbnails keep extension memory use down; tap a result to copy the full GIF/sticker and paste it into an app that accepts images. Long-press a result to favorite it. GIPHY favorites store IDs only, and are resolved from GIPHY when opened; provider media files and URLs are not stored in backups. Creator/source attribution is displayed when returned by the provider. Personal imported images use a separate tab.

This does not provide TikTok's private sticker collection, Tenor live search, or universal native sticker sending. Some receiving apps accept a pasted GIF as an attachment; others may not accept it.

## Voice

iOS does not give third-party keyboard extensions direct microphone access. Use the system microphone below the keyboard if iOS offers it, or **Prism → Voice** to record, review and copy a transcript. Open your conversation again and paste it.

On-device-only recognition is selected by default. If that is unavailable, you can explicitly choose Apple's online recognition. Recording stops on leaving the screen or backgrounding the app; audio is not written to files or backups. The microphone button in the keyboard explains this flow; it does not use a private app-launch workaround.

## Backups and saved clips

Use **Prism → Saved → Export backup to Files**. Choose a location outside Prism's own documents folder, such as another Files folder or your iCloud Drive, so deleting Prism does not delete the backup. Import that JSON file after reinstalling. Import validates before replacing current saved data and asks you to confirm replacement.

Backups include settings, learned/protected/hidden words, next-word counts, saved clips, recent emoji, GIPHY favorite IDs and personal sticker files. They exclude the API key and voice audio. Backups are readable JSON, so choose a private location. There is no automatic cloud backup configured.

Clipboard clips are saved manually; iOS does not let this app capture a continuous clipboard history while it is not running. Clips do not expire. The limits are 500 clips, 20 KB per clip and 2 MB total. Personal sticker limits are 100 files, 5 MB each and 30 MB total.

## Validation

Run the platform-independent tests:

```bash
swift test
```

Run the project structure checks:

```bash
python3 Scripts/validate-project.py
```

See [Docs/BUILD_STATUS.md](Docs/BUILD_STATUS.md) for exactly what was checked and [Docs/DEVICE_TESTS.md](Docs/DEVICE_TESTS.md) for the remaining device checks.

## Project layout

| Folder | Purpose |
| --- | --- |
| `App` | Setup, themes, settings, clipboard, sticker import, backups and voice |
| `Keyboard` | Native keyboard extension, panels, touch handling and text insertion |
| `Shared` | Models, predictions, themes, emoji, shared storage and GIPHY requests |
| `Tests` | Swift tests for typing logic and backup validation |
| `Configuration` | Info.plist files, entitlements and privacy manifest |
| `Scripts` | Project creation, build, packaging and structural validation |

No external runtime packages are required. System frameworks used include UIKit, SwiftUI, Foundation, Speech, AVFoundation, AudioToolbox, ImageIO and UniformTypeIdentifiers.

## Update 1.0.4

- Long-press a saved clipboard entry and choose Delete clip. Clear all clips uses a confirmation.
- Themes and custom colors live only in the containing app. The old glass preset retains its stored identifier for backup compatibility and now uses solid Soft Dark colors.
- Key press surfaces and previews use opaque dark feedback with white letters.
- GIFs and stickers show one recent column and three trending columns. Search hides recents and uses the full width.
- Build with Xcode 26.2 for the native Liquid Glass tab bar on supported iOS versions.
- Shared storage refreshes automatically while the app/keyboard is visible. Matching registered App Group entitlements and keyboard Full Access remain required. An unsigned IPA cannot grant these permissions; the installer must provide valid provisioning for both targets. No clipboard setup transfer or cloud sync is used.
- Existing keyboard-local data remains in place if a signer prevents shared storage access.

The release IPA is compiled with Xcode 26.2. Functional UI automation uses Xcode 16.4 and the iOS 18.5 simulator, because the unsigned iOS 26 simulator did not grant keyboard Full Access in this CI setup. Native Liquid Glass appearance and installed signing permissions require device verification.

## Update 1.0.5

Saved → Clipboard History opens a dedicated searchable history. Long-press or swipe to delete one clip, use Select to delete multiple clips, or Delete All to clear history after confirmation. A cancelled bulk deletion preserves all clips.

Settings → Check app and keyboard sharing inspects the installed app and extension group configuration and XML signing entitlements locally. It reports unknown/unreadable signatures without claiming permission is missing and does not validate provisioning or upload data. The empty history screen now explains when the app cannot access keyboard-local clips. These UI changes do not grant App Groups or copy data across isolated sandboxes.

## License

Original Prism source and documentation are offered under the MIT license. See [LICENSE](LICENSE). Third-party materials and service terms are separate; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
