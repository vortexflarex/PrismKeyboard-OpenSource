# Prism 1.0.3

The app and keyboard are separate processes. When the installed signature does not provide matching App Groups access, their local storage cannot automatically sync. This update supplies keyboard-local settings for immediate theme/color changes and direct user-initiated API-key paste. The app can explicitly copy a setup bundle for paste into the keyboard. The API key is not included in data backups. Keyboard data can be copied on explicit request and pasted into the app backup importer, with confirmation before replacement.

The extra keyboard microphone and undo toolbar controls are removed. Backspace immediately after an automatic correction restores the original spelling. GIFs/stickers use a compact picker, search, two recent columns on the left, and two trending/result columns on the right, with independent vertical scrolling. Search/Favorites strip and the redundant prediction-row title are removed. Recent items store provider IDs, not GIF bytes or URLs. Live results still require a valid GIPHY API key and Full Access.

Mixed-capital abbreviations such as STDs are protected. Known lowercase abbreviations receive properly cased suggestions. Explicit suggestion selections retain preferred spelling, and the pressed suggestion stays tied to its touch-down value. Capitalization after a suggestion or boundary uses the known inserted text instead of a potentially stale proxy read.

Theme tiles in the app apply immediately. Custom colors also select the Custom theme. Enablement instructions live in app Settings, leaving the Keyboard page for typing. Messages explain separate storage and the available transfer steps.

Validation: core tests cover abbreviation/case preservation, post-insertion capitalization, old-data decoding, setup transfer, and GIF response fixtures. Simulator tests build with PRISM_TEST_LOCAL_STORAGE to reproduce an installation without shared storage, then verify typing, clipboard, local theme/key persistence, media layout, abbreviation selection, and dismissal. Production builds do not enable that test condition. A valid personal GIPHY key and a physical installation are still required for final live-network and device checks.
