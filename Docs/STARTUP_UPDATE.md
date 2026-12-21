# Startup update 1.0.1 (pending Mac build and runtime tests)

Reported behavior: the keyboard briefly appears and iOS immediately falls back to the system keyboard. No crash report from the physical device has been provided, so the cause is not confirmed.

Prepared changes:

- Draw the keyboard before reading shared saved data; read the snapshot on a background queue.
- Avoid building the complete keyboard twice during initial presentation.
- Create the spelling checker only when typing needs it.
- Request supplemental vocabulary after typing begins, cap retained entries, and perform all subsequent UI updates on the main queue.
- Use a lightweight glass-style gradient rather than allocating a blur view at startup.
- Prevent reentrant suggestion updates and reject oversized spelling requests.
- Read complete, atomically written saved-data snapshots without waiting on the coordination service during keyboard startup. Keep coordinated writes and existing backups.
- Handle an unavailable documents-directory result without indexing an empty array.
- Prevent negative key frames while the system is sizing the keyboard.
- Let UIKit evaluate non-swipe gestures normally, including spacebar cursor movement and letter holds.
- Add a simulator UI test that enables Prism through Settings, selects it, and types a word. Collect simulator keyboard logs and crash reports when available.

Local project, property-list and syntax checks do not confirm the crash is fixed. The update still needs the Mac build, the simulator test and a physical-device check with the user's signing setup.
