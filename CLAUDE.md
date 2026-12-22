# Thread: notes for working on it

Thread is a native macOS video editor, started on 22 December 2026 from Twine (`Documents/Claude Code/Twine`, repo `inbox-nidhinm/Twine`). `docs/brief.md` has what it is and the user's decisions, `docs/plan.md` the milestones. This file is the map and the rules. The GitHub repo is `inbox-nidhinm/Thread` (private).

## Rules

These are Twine's, carried over.

- **No em dashes anywhere**: UI strings, comments, docs, commit messages.
- No third-party dependencies without asking.
- Every milestone ends with: `./make-app.sh` with no warnings, `./test.sh` passing, a commit, and a push to `inbox-nidhinm/Thread`. Milestones have a gate after each, where the user tries the app.
- The user is a designer, not an engineer. Explain in plain terms.
- No help text in the UI. States are shown, not explained. Put explanations in `.help()` tooltips.
- Views never write literals: every colour, size, radius and type style comes from `Theme` (`Packages/ThreadKit/Sources/Theme`). Thread's own sizes are in `ThreadSizes.swift`; the rest is a copy of Twine's Theme (see `docs/decisions/app.md`).
- **Never drive the copy of the app the user is using.** For scripted tests, copy `build/Thread.app` into the scratchpad, set its bundle id to `com.nidhin.thread.selftest`, re-sign it (`codesign -f -s - --options runtime`), register it (`lsregister -f`) and open it with `open -g -n` on a throwaway project. A temporary hook in the app (environment variables, driving `ProjectModel`) is fine for the run; remove it before committing.
- Twine's notes on testing hold here too: accessibility presses skip hit testing, posted events do not reliably reach SwiftUI gestures, and events sent straight to a window never close the undo group.

## Layers of the code

| Where | What | May import |
|---|---|---|
| `Packages/ThreadKit/Sources/ThreadModel` | The project: plain `Codable`, `Sendable` values. `Rational` (exact times), `FrameRate`, `Timecode`, `MediaAsset` and where it is kept, `EditSequence`, `Track`, `Clip`, the file format | Foundation |
| `Packages/ThreadKit/Sources/ThreadMedia` | `MediaProbe` (what a file is), `Fingerprint`, `MediaPlacement` (linking, copying into `Media/<Kind>`, finding a file again), `MediaImporter` | Foundation, AVFoundation, ImageIO, CryptoKit, UniformTypeIdentifiers, ThreadModel |
| `Packages/ThreadKit/Sources/ThreadEditing` | `EditorCommand` (every allowed change) and `ProjectStore` (applies them, snapshot undo) | Foundation, Observation, ThreadModel |
| `Packages/ThreadKit/Sources/Theme` | Tokens, type, icons, from Twine | SwiftUI, AppKit |
| `Thread/` | The app: AppKit lifecycle, `NSDocument`, SwiftUI views | everything |

## Decisions

One file a topic in `docs/decisions/`. Read the file before working in its area, and write decisions into it.

| File | What is in it |
|---|---|
| `docs/decisions/media.md` | Where files live (linked or copied into `Media/Video`, `Audio`, `Images`), names, the same file twice, what is read on import |
| `docs/decisions/app.md` | New projects saved at once, the package, saving, undo steps, the document class name, the welcome window, the design system for now |

Times are exact fractions everywhere (`Rational`, as `CMTime` does), never seconds in a `Double`: 23.976 is 24000/1001, and a frame's place must never drift.
