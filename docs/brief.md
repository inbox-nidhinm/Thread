# Thread brief

Thread is a native macOS video editor, started on 22 December 2026 from what Twine already does well. The audit that started it (what to keep from Twine, what to adapt, what to add) is the artifact "Twine video fork audit": https://claude.ai/artifact/QbHRXj5yjaxnr5LRcZ7Pza

## Decisions so far (22 December 2026)

- **What it cuts**: video footage first. Screen recordings and other kinds of video come a distant second.
- **Timeline**: free tracks, as in Premiere and Resolve: a clip sits anywhere on any track. A magnetic mode (Final Cut style, clips joined and gaps closed for you) may come later as a switch.
- **Internal only**, like Twine. Never on the App Store, so private Apple APIs and launching ffmpeg are fine.
- **HDR in the first release**: HLG and PQ footage shown, edited and exported as HDR, alongside SDR.
- **Titles come later**, through a link to Twine like Adobe's Dynamic Link: a Twine project placed in a Thread sequence as a graphics clip, which updates when the Twine project changes.
- **Name**: Thread. Bundle id `com.nidhin.thread` (test copy `com.nidhin.thread.selftest`). Projects end in `.thread` (type `com.nidhin.thread.project`).
- **Media stays where it is, or is copied in** (the user's choice): by default a project points to each video, sound and picture where it already sits in the Finder. A project setting, Copy media into the project folder, copies every file into the folder the project is saved in, sorted into a folder for each kind (Video, Audio, Images).

## Platform

Same as Twine: macOS 26, Apple Silicon, Swift 6 with complete concurrency checking, AppKit lifecycle with `NSDocument`, SwiftUI for panels and views, AppKit views where SwiftUI is not precise or fast enough (the viewer and the timeline).

## Working style

As with Twine: milestone by milestone, a gate after each where the user tries it. Every milestone ends with `./make-app.sh` with no warnings, `./test.sh` passing, a commit, and a push to the private GitHub repo `inbox-nidhinm/Thread`.
