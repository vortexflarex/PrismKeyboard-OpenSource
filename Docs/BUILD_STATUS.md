# Build status

Date: November 23, 2026 (America/Chicago).

## Completed in this workspace

- Wrote the iOS companion app and custom keyboard extension.
- Created the Xcode project, shared scheme, entitlements and Info.plist files.
- Added a manual Mac build workflow and an unsigned IPA packaging script.
- Compiled the platform-independent Swift code with Swift 6.0.3 on Linux.
- Ran 22 XCTest tests for defaults, word boundaries, capitalization, contractions, edit distance, protected slang, correction modes, learned predictions, disabled learning, clipboard limits, backup round trips, malformed backups, size limits, safe file names, GIPHY favorite IDs and geometric swipe decoding. All 22 passed.
- Parsed all iOS Swift source files with the Swift compiler's syntax parser. Syntax parsing does not resolve iOS frameworks or type-check SwiftUI/UIKit code.
- Checked source/resource inclusion, property lists, the shared scheme, target embedding and build-script structure.

## Not completed here

- Xcode build, iOS framework type checking or simulator execution.
- A compiled or signed IPA.
- Physical iPhone installation or keyboard performance testing.
- Verification of KravaSign's App Groups provisioning for these specific app identifiers.
- Live GIF/sticker API tests; an API key is still needed.
- Microphone permission, on-device recognition and image-paste checks on iPhone.

The Mac workflow should be run next. If it fails, use its Xcode error output to fix the project before attempting installation. The source ZIP is not suitable for importing into an IPA signer.
