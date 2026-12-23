# Twine projects as clips

Asked for by the user on 23 December 2026, after Adobe's Dynamic Link: Thread and Twine working on one video without exporting between them. The user's name for the link is **Stitch**, or stitching (23 December 2026); the command was first called Add Graphics in Twine. In what the app says, use Stitch.

## What is built, and what comes next

1. **A Twine project as a clip** (23 December 2026): imported, trimmed, played, frozen, sped up and exported, see-through where Twine is.
2. **Stitch in Twine**, Open in Twine and changes showing as they are saved (23 December 2026, put on `main` the same day). See the next two parts.
3. Not built: sound, and pre-drawn copies for heavy projects.

## Stitch in Twine

In the Clip menu, on a clip's right-click menu and in the search card, for one selected video or picture clip. It makes a Twine project of the sequence's size and rate and the clip's length, transparent, puts it as a clip on the first track above with room (`EditSequence.graphicsTrack`), one undo step, and opens it in Twine. The clip itself is not touched. AI apps have it as the `stitch` tool, which leaves Twine closed (`ai-apps.md`). `EditorModel.stitch`, `GraphicsProject.make`, `TwineGraphics.write`.

- **The footage is in the project as a guide**: at the back, locked, seen on Twine's canvas and never in Thread (Twine's `docs/decisions/look.md`, Guides). It sits as the clip does: place, size, turn, mirroring, crop (a clipping frame round it) and opacity.
- **The file goes into the Twine project**, as all of a Twine project's files do: on the same disk that takes no time and no space.
- Twine plays footage forwards at its own speed, so a clip that is slowed, sped up, reversed or frozen, or a picture too large for Twine, is first written as it plays (HEVC); 40 seconds of 1080p60 took 11 seconds, with "Stitching" showing.
- **The project is saved in the Thread project's media folder**, under Twine, as "Name Graphics", so it moves with the project.
- **Turning the guide off in Twine** makes the footage part of the graphics, to animate or restyle. The clip below is then hidden wherever the graphics lie over it, its sound stays, and that stretch of it is dimmed in the timeline. Nothing is stored for this: the footage has the same id in both projects, so `TwineProject.footage` says what a project shows and `hiddenUnderGraphics` where that lies over a clip of it. Deleting, trimming or moving the graphics brings the clip back by itself.
- The graphics clip is not linked to the clip: linked clips are deleted together.
- Undo takes the clip off the timeline and leaves the file, as with any import. Undo in Thread never undoes Twine.
- An older Twine refuses a project with a guide (its format 16). Twine is opened by its bundle id, the one running first.

## Changes as they are saved

Twine saves about a second after a change. `FolderWatcher` (the Mac's own file events) hears of it within a fifth of a second; `refreshMissing` reads the projects saved since off the main thread and only then swaps them in, so the old picture shows until the new one can, and a project caught in the middle of a save is left until the next event. Coming back to Thread looks too. A project made longer in Twine lets its clips be trimmed out further (`ProjectStore.refreshMedia`, no undo step).

**Never draw a Twine project on the threads tasks share.** Opening a video inside one waits for one of those threads; a filmstrip's worth of pictures filled them all and waited for good, with every thumbnail left empty. Thumbnails have a queue of their own (`MediaPreviews.Painters`), as the viewer's frames do.

## How it draws

- **Twine's own engine runs inside Thread**, from `Vendor/Twine/Packages/MotionEngine`, so a clip looks as it does in Twine and Twine need not be open or installed. MotionKit itself cannot be a dependency: its `Theme` target has the name of Thread's. MotionEngine is a package whose sources are links to MotionKit's.
- A project saved by a newer Twine than the engine knows is refused ("newer"): take the newer Twine into the submodule.
- **Size**: drawn at the pixels the clip covers, so a 1080p project is sharp in 4K, up to 4,096 on the long side, and 2,560 in the viewer. The viewer rounds up in steps of 320, so dragging a clip's scale does not draw everything again at every point.
- **Colours**: Thread mixes light, Twine mixes sRGB values, and half-clear black over white is 188 one way and 128 the other. A Twine clip is laid over what is below in sRGB values (`Compositor.lay(_:over:asTwine:)`), through curves that carry HDR below it unchanged.
- Twine draws in 8-bit sRGB, so nothing in a Twine clip is brighter than SDR white, HDR footage inside it included.
- Footage Thread put into a project is shown by its file's colour tags in both apps (`followsTags` in Twine). A video imported in Twine is shown there by its stored values, and so in Thread too.
- Past the project's end the last frame holds, as with footage. A clip's length in Thread does not follow a change of length in Twine.

## Files

- One imported is always linked, never copied into the project, whatever the setting: a copy would not be the one edited in Twine. Known by its path (a Twine project has no id), and followed when moved by its bookmark, as other files are.
- A Thread project with a Twine clip is written as format 2 (3 with comments in it too); without one it stays format 1, which earlier copies of Thread open.
- A Twine project does not set a new sequence's size and rate; footage does.

## The viewer's frames (`TwineFrames`)

- One queue a project. While playing, a third of a second is drawn ahead, and clips the playhead is heading into are opened up to two seconds before, since opening takes 90 to 180 ms and a frame 2 to 9.
- A frame that is late shows the nearest one up to a quarter second behind it. A new size shows the old until it is drawn.
- **Never draw or count a frame twice.** One asked for again while it was being drawn was drawn twice and its bytes counted twice; after some seconds the memory looked full and every frame was let go as it came, so the picture stood still (`playingLongNeverFillsTheCount`).

Checked 23 December 2026 in a test copy with copies of real projects: 60 pictures a second through 18 seconds of 1080p60 video with two Twine clips over it, no frame late.

## The icon

The media library's list, search and the like show the easing curve for a Twine project, until Thread DS has one for it.
