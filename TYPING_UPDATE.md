# Prism 1.0.2

Full-cell key targets with inset visual gaps; equal alphabet key pitch; larger letter rows; press previews; small swipe movements retain the starting key. A close arrow dismisses the keyboard. GIFs and stickers share one toolbar item with internal type tabs. Emoji uses a smile icon; the duplicate switch key beside space is removed. Hold Letters to switch keyboards.

Spelling suggestions run on a background queue after a short debounce. Correction evaluates all close candidates with an offline fallback instead of dropping them when the first system guess is distant. Unknown misspellings are no longer automatically learned on space.

Clipboard uses the system Paste button and checks save success. With Full Access, a signer without shared storage can keep clips locally in the keyboard; sync with the app still requires shared storage. Opening the panel does not read the clipboard.

Checks: expanded simulator test covers near-edge taps across letters and numbers, media type tabs, clipboard save/insert with a fixed fixture, and dismissal. Core tests cover candidate ordering and offline correction. Validation results are reported from the build run.
