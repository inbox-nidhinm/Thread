# Twine projects as clips

Asked for by the user on 23 December 2026, after Adobe's Dynamic Link: Thread and Twine working on one video without exporting between them.

## What is built, and what comes next

1. **A Twine project as a clip** (23 December 2026, branch `twine-link`): imported, trimmed, played, frozen, sped up and exported, see-through where Twine is.
2. **Add Graphics in Twine** (agreed, not built): on a clip in Thread, it makes a Twine project of the clip's size, rate and length with a transparent background and the footage in it as a guide, seen on Twine's canvas and never in Thread. The graphics come back as a clip on the track above, at the same spot; the original clip is kept. With it, Open in Twine and changes showing as they are saved. **Show the user how the guide setting looks in Twine before building it.**
3. Sound, and pre-drawn copies for heavy projects.

## How it draws

- **Twine's own engine runs inside Thread**, from `Vendor/Twine/Packages/MotionEngine`, so a clip looks as it does in Twine and Twine need not be open or installed. MotionKit itself cannot be a dependency: its `Theme` target has the name of Thread's. MotionEngine is a package whose sources are links to MotionKit's.
- A project saved by a newer Twine than the engine knows is refused ("newer"): take the newer Twine into the submodule.
- **Size**: drawn at the pixels the clip covers, so a 1080p project is sharp in 4K, up to 4,096 on the long side, and 2,560 in the viewer. The viewer rounds up in steps of 320, so dragging a clip's scale does not draw everything again at every point.
- **Colours**: Thread mixes light, Twine mixes sRGB values, and half-clear black over white is 188 one way and 128 the other. A Twine clip is laid over what is below in sRGB values (`Compositor.lay(_:over:asTwine:)`), through curves that carry HDR below it unchanged.
- Twine draws in 8-bit sRGB, so nothing in a Twine clip is brighter than SDR white, HDR footage inside it included.
- Past the project's end the last frame holds, as with footage. A clip's length in Thread does not follow a change of length in Twine.

## Files

- Always linked, never copied into the project, whatever the setting: a copy would not be the one edited in Twine. Known by its path (a Twine project has no id), and followed when moved by its bookmark, as other files are.
- A Thread project with a Twine clip is written as format 2; without one it stays format 1, which earlier copies of Thread open.
- A Twine project does not set a new sequence's size and rate; footage does.

## The viewer's frames (`TwineFrames`)

- One queue a project. While playing, a third of a second is drawn ahead, and clips the playhead is heading into are opened up to two seconds before, since opening takes 90 to 180 ms and a frame 2 to 9.
- A frame that is late shows the nearest one up to a quarter second behind it. A new size shows the old until it is drawn.
- **Never draw or count a frame twice.** One asked for again while it was being drawn was drawn twice and its bytes counted twice; after some seconds the memory looked full and every frame was let go as it came, so the picture stood still (`playingLongNeverFillsTheCount`).
- Coming back to Thread, each project's document date is looked at, and one saved again is read again (`EditorModel.twinesSeen`), in the viewer, the filmstrips and the media library.

Checked 23 December 2026 in a test copy with copies of real projects: 60 pictures a second through 18 seconds of 1080p60 video with two Twine clips over it, no frame late.

## The icon

The media library's list, search and the like show the easing curve for a Twine project, until Thread DS has one for it.
