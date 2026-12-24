# Thread: notes for working on it

Thread is a native macOS video editor, started on 22 December 2026 from Twine (`Documents/Claude Code/Twine`, repo `inbox-nidhinm/Twine`). `docs/brief.md` has what it is and the user's decisions, `docs/plan.md` the milestones. This file is the map and the rules. The GitHub repo is `inbox-nidhinm/Thread` (private).

## Rules

These are Twine's, carried over.

- **No em dashes anywhere**: UI strings, comments, docs, commit messages.
- No third-party dependencies without asking.
- Every milestone ends with: `./make-app.sh` with no warnings, `./test.sh` passing, a commit, and a push to `inbox-nidhinm/Thread`. Milestones have a gate after each, where the user tries the app.
- **Builds are releases, not changes**, as in Twine: write each change as a line in the top build of `Thread/VersionHistory.swift`, in the list that fits (`features`, `fixes`, `misc`); **never start a new build, which raises the build number, unless the user explicitly asks for one** (the user, 22 December 2026: nine had been made without asking, and were folded into Build 1). A milestone, a merge or a new day is not a reason. Raise `VersionHistory.pushes` by one in every commit you push: it is the repo's commit count with that commit in it.
- The user is a designer, not an engineer. Explain in plain terms.
- No help text in the UI. States are shown, not explained. A tooltip says only what the control is, in one or two words, with its shortcut after it where it has one, and never explains; a control with its name beside it takes none. Tooltips are Thread's own, `.tip("Rename")` (`Components/Tips.swift`, Twine's; `docs/decisions/app.md`): never `.help()`, which shows the Mac's.
- Views never write literals: every colour, size, radius and type style comes from `Theme` (`Packages/ThreadKit/Sources/Theme`). Thread's own sizes are in `ThreadSizes.swift`; the rest is a copy of Twine's Theme (see `docs/decisions/app.md`).
- **Use Weave DS** (the Figma file "Weave DS - WIP", `yxLuTrGTRc9qemFLeZ7brL`; the user's rule, 22 December 2026). It was called Thread DS until 24 December 2026, so the Figma file's own title may still say that. If a part is missing from it, ask before building one: propose it in that file first. Icons are the exception: fill gaps from Hugeicons' free set and list each in `Icons/STAND-INS.md` to be replaced. Regenerate icons with `python3 Tools/svg_to_swift.py --icons Icons --out Packages/ThreadKit/Sources/Theme/Icons.swift`.
- Thread and Twine look much the same, except Thread has no Design and Animate switch and its timeline is its own (the user, 22 December 2026).
- **Never drive the copy of the app the user is using.** For scripted tests, copy `build/Thread.app` into the scratchpad, set its bundle id to `com.nidhin.thread.selftest`, re-sign it (`codesign -f -s - --options runtime`), register it (`lsregister -f`) and open it with `open -g -n` on a throwaway project. A temporary hook in the app (`Thread/App/TestHook.swift`, started from `AppDelegate` when `THREAD_TEST_OUT` is set, driving `EditorModel` and posting real mouse events to the timeline) is fine for the run; remove it before committing. `THREAD_PROJECTS` points the test copy's Home at a throwaway folder. A window capture made in the app (`cacheDisplay`) leaves the viewer black, since video is drawn by its own layer, and draws a stray upright line at each end of every pill that the screen never shows; `screencapture -x -o -l<window number>` shows it.
- Twine's notes on testing hold here too: accessibility presses skip hit testing, posted events do not reliably reach SwiftUI gestures, and events sent straight to a window never close the undo group.

## Layers of the code

| Where | What | May import |
|---|---|---|
| `Packages/ThreadKit/Sources/ThreadModel` | The project: plain `Codable`, `Sendable` values. `Rational` (exact times), `FrameRate`, `Timecode`, `MediaAsset` and where it is kept, `EditSequence`, `Track`, `Clip`, the file format, `ProjectVersion` (earlier versions), and `SequenceEditing` (the timeline's rules: overwrite, linked moves, trims, the blade, detach), with `Duplicating` for copies, `Comment`, and `ClipText` (a text clip's words and type) | Foundation |
| `Packages/ThreadKit/Sources/ThreadTwine` | Twine projects as clips: `TwineProject` (reading one), `TwinePainter` (its picture at a moment and size), `TwineFrames` (the viewer's, drawn ahead and kept), `TwineGraphics` (the project Stitch in Twine makes), `TextPainter` and `TextTyping` (Thread's own text, drawn and typed with Twine's engine). Twine's engine is imported here with `internal import`, and nowhere else. | Foundation, CoreVideo, ThreadModel, Twine's MotionEngine |
| `Packages/ThreadKit/Sources/ThreadMedia` | `MediaProbe` (what a file is), `Fingerprint`, `MediaPlacement` (linking, copying into `Media/<Kind>`, finding a file again), `MediaImporter`, `MediaFinder` (missing files found by fingerprint), `Proxy` and `ProxyJob` (small copies for the viewer), `ProjectMove` (a project's folder to another disk) | Foundation, AVFoundation, ImageIO, CryptoKit, UniformTypeIdentifiers, ThreadModel |
| `Packages/ThreadKit/Sources/ThreadEditing` | `EditorCommand` (every allowed change), `SequenceChange` and `Placement` (a library file into clips), `ProjectStore` (applies them, snapshot undo) | Foundation, Observation, ThreadModel |
| `Packages/ThreadKit/Sources/ThreadPlayback` | `ScrubSound`: the snippets heard while scrubbing. `FrameCache`: decoded frames a second at a time, in the background, kept within a memory budget, for the viewer. `Compositor`: the tracks and transitions into one picture, for the viewer and export alike. `MixReader`: the sequence's sound a piece at a time, each clip at its volume and speed (pitch kept), reversed and faded as asked, through Twine's limiter | Foundation, AVFoundation, CoreImage, CoreVideo, MotionSound |
| `Packages/ThreadKit/Sources/ThreadExport` | `ExportSettings` (H.264, HEVC or ProRes, sizes, range, sound) and `SequenceExporter` (a sequence into a movie: frames drawn with Core Image, HDR tagged, sound from `MixReader`, stoppable through `ExportJob`) | Foundation, AVFoundation, CoreImage, CoreVideo, Synchronization, ThreadModel, ThreadPlayback |
| `Packages/ThreadKit/Sources/ThreadAgent` | The AI tools (`ThreadAgent`, listed in `AgentCatalog`), MCP's messages (`MCPServer`), the socket (`AgentListener`) and the bridge an AI app starts (`AgentBridge`); the app is known only through `AgentHost` and `AgentEditor` | Foundation, CoreGraphics, ImageIO, Synchronization, UniformTypeIdentifiers, ThreadModel, ThreadEditing, ThreadExport |
| `Vendor/Twine` | Twine itself, a git submodule pinned to a commit (22 December 2026, the user's choice to share Twine's sound code). Its `Packages/MotionSound` (`PeakLimiter`) and `Packages/MotionEngine` (Twine's model, evaluation, editing and rendering, without its `Theme`, whose name is Thread's too) are used. To take a newer Twine: `cd Vendor/Twine && git fetch && git checkout <commit>`, then commit the new pin. Never edit Twine here: change it in its own repo and move the pin. `make-app.sh` fetches it when missing | |
| `Packages/ThreadKit/Sources/Theme` | Tokens, type, icons, from Twine; Thread's own sizes and the stand-ins in `ThreadSizes.swift` | SwiftUI, AppKit |
| `Thread/` | The app: AppKit lifecycle, `NSDocument`, SwiftUI views. `App/` the one window, tabs and menus; `Home/` the home screen and Settings; `Editor/` `EditorModel` (every edit goes through it to the store), the media library and the editor's layout; `Timeline/` the AppKit timeline; `Agent/` the app's side of AI apps; `Viewer/` the Metal viewer (`ViewerNSView`), the comments over it, the sound player and the tool bar; `Inspector/` | everything |

## Decisions

One file a topic in `docs/decisions/`. Read the file before working in its area, and write decisions into it.

| File | What is in it |
|---|---|
| `docs/decisions/media.md` | Where files live (linked or copied into `Media/Video`, `Audio`, `Images`), names, the same file twice, what is read on import, missing files and Locate, proxies |
| `docs/decisions/app.md` | One window with tabs and Home, the projects folder, new projects saved at once, the package, saving, undo steps, the document class name, the design system and its stand-ins, version history |
| `docs/decisions/viewer.md` | The viewer: frames kept in memory, drawing with Metal, HDR, the clock, J K L, the source viewer left out |
| `docs/decisions/sound.md` | The mixer, volume as a percentage, mute and solo, scrubbing sound, no decibels, pan or meter |
| `docs/decisions/export.md` | Twine's export panel and card, the formats, sizes, the range, HDR tags and tone mapping, how frames and sound are fed |
| `docs/decisions/speed-and-transitions.md` | Speed as a factor with the ripple after it, reverse, freeze frames, the three transitions and where they sit, what is shown past the footage, sound under a transition |
| `docs/decisions/comments.md` | Comments: pins and drawn lines on the viewer, the card, the list, the ruler's dots, what differs from Twine's |
| `docs/decisions/ai-apps.md` | AI apps through MCP: connecting, one connection a call, the avatar, working beside the person |
| `docs/decisions/text.md` | Text clips: the Text tool (X), typing on the picture, one undo step, the Text section with the colour in it, how a text is drawn, file format 4 |
| `docs/decisions/timeline.md` | Tracks, linked picture and sound, overwrite, moving, trimming, the blade, snapping, the drawing, playback |
| `docs/decisions/twine.md` | Stitching (the user's name for the link with Twine), Twine projects as clips: the engine inside Thread, the size drawn, colours over footage, the viewer's frames, Stitch in Twine, the footage as a guide, changes as they are saved |

Times are exact fractions everywhere (`Rational`, as `CMTime` does), never seconds in a `Double`: 23.976 is 24000/1001, and a frame's place must never drift.
