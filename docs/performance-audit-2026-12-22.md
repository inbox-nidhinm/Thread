# Performance and memory, 22 December 2026

Measured on the branch `performance` (c436dcd) before any fix, in a separate release copy of the app, on the user's Mac (M4, 24 GB, a 60 Hz screen). The projects were made for it: ProRes 4K at 30, H.264 4K at 60 (a key frame every 4 seconds), H.264 with HEVC HLG over it, photos, and a 1080p talk cut into 200, 1,200 and 6,000 clips. Proxies were off. "Held" is how long the main thread was busy in one go, when the app answers nothing.

## Fixed since

The same steps on the same Mac, the same day:

- **1, scrubbing.** The same 4 second drag over 4K 60 took 4.4 seconds (8.3 before), the longest hold 53 ms (356), 4 holds over 33 ms (68); a second run had none, 17 ms at most. The few left come with Scrub Sound off too, so they are not the sound's.
- **2, memory.** Apple's decoder went from 2,754 MB to 14 MB half a minute after going Home and after closing the project, and from 1,805 to 7 MB a minute after another app came in front. Coming back, playing at once showed 57 of 60 pictures a second in 4K 60, and all 30 in ProRes.
- **3, jumps.** Old and new builds run one after the other, average time to the picture: 4K 60 H.264 340 ms (556 before; 224 against 429 in a second pair), 4K ProRes 41 (142), two stacked 4K videos 381 (742). The worst in 4K 60 was 651 (806). Scrubbing and playing are as they were. What is left is the decoder: the test footage has a key frame only every 4 seconds, and up to 240 frames must be decoded to show one. Footage with closer key frames, or a proxy, has less to do.
- **5, long timelines.** With everything in view, playing shows all 30 of 30 pictures a second with 1,200 clips (16 before) and with 6,000 (7.7 before), and the timeline is not drawn again as the playhead moves. When it must be drawn it takes 3 to 6 ms with 1,200 clips (17 to 30) and 9 with 6,000 (62 to 74). A 1 second drag through 6,000 clips takes 1.1 seconds (4.6), and one of 2 seconds through 1,200 takes 2.2 (6.2). The pictures are the same to the pixel. It drew twice because SwiftUI laid the view out for every playhead move, at the size it had.
- **6, saves.** Written in the background from a copy of the project. The longest wait in a save is 8 to 10 ms with 1,200 clips (23 to 41 before, measured the same day) and 7 to 8 with 6,000 (55 to 96). Checked with 6,000 clips, reading the file back each time: edits at 5 to 120 ms into a save, quitting and closing the window straight after an edit and in the middle of a save, closing and opening again at once, duplicating, renaming, Save Version, and a folder that cannot be written.
- **7, cuts and undo.** The usual hold after a cut or an undo is about 18 ms with 1,200 clips (38 before) and 28 with 6,000 (70), old and new run twice each in turn. The first cut after opening held 34 to 41 ms with 6,000 (185). With every one of the 6,000 selected: selecting 81 ms (111), a cut 69 (219), its undo 38 (194). The cause was the sound player asking the disk for a file once a clip after every edit. What is left is mostly drawing the timeline. The Mac runs its processor slower when there is less to do, so the new figures are if anything high. Filmstrip pictures kept until the project closes are still open.
- **7, photos** (23 December 2026). A slideshow of 24 megapixel photos with dissolves plays every one of its 30 pictures a second the first time through (26.2 before, with 24 different photos), nothing held over 9 ms. Memory after playing 40 seconds of it was 598 to 677 MB in different runs (1,114 before, growing with each photo), and 83 MB after a minute with another app in front. The first scrub across it, 50 seconds in 3, showed the right photo at once for 143 of 180 moves (52 before). A photo that cannot be read cost 115% of a processor for as long as it was on screen, and now nothing.

Seen on the way, in the old build and the new: playing backwards from a spot just jumped to, in 4K 60 H.264, starts with pictures missing, and right after opening a project shows none for the first 2 seconds.

## What to fix, worst first

As first measured.

1. **Scrubbing with sound freezes the app.** Dragging over 95 seconds of 4K in 4 seconds: 68 holds over 33 ms, the longest 356 ms, and the drag took twice as long as it should. With Scrub Sound off the longest was 11 ms. `SoundPlayer.scrubbed` sets the synchronizer's rate on the main thread for every move, and the system stops and restarts its sound queue each time, waiting for it.
2. **2 GB of frames are never given back.** `FrameCache` fills to its budget (2,048 MB here) and keeps it on Home and after every project is closed (1,916 MB). The memory is charged to Apple's decoder process, not to Thread, so Activity Monitor shows Thread at 50 to 340 MB.
3. **A jump to a new place is slow to show.** 0.42 and 0.65 seconds on average in two runs of 4K H.264, 1.0 at worst, and in a fast scrub about half the moves had their picture at once. A whole second is read before any of it shows: 300 to 630 ms for 4K 60 H.264, 155 to 195 for 4K ProRes, 135 for 4K HEVC, 39 for 1080p.
4. **Two 4K videos stacked drop frames.** 25.5 of 30 pictures a second from the start, 28.8 further in. Likely in part the order of reading: `readAhead` asks for 1 second ahead, then 2, and the newest ask is read first. Not yet tried.
5. **A long sequence shown whole makes playback stutter.** 1,200 clips in view: 23.6 of 30 pictures a second, the main thread never free. The timeline draws everything again for each frame, twice (why twice is not found yet): 16 ms a draw, 71 with 6,000 clips. Two causes seen in the profile: `EditorModel.placement` asks the disk about the project's folder for every clip, and `placedTransitions` is worked out for the whole track for every clip.
6. **Every save holds the app 57 to 88 ms**, a second after an edit, even in a project of 13 clips; 135 with 6,000.
7. **Smaller.** Photos with dissolves play at 28.9 of 30, as each photo is read only when first shown. A cut or an undo holds the app about 35 ms with 1,200 clips, 175 with 6,000. Filmstrip pictures are kept until the project closes (87 MB for 84 of them and what came with them).

## What is fine

- One 4K 60 H.264 or 4K ProRes video plays every frame, nothing held over 13 ms.
- Doing nothing costs 0.1 to 0.2% of a processor.
- Zoomed in, the timeline draws in 2 to 5 ms, with 6,000 clips too.
- Exports: 10 seconds of 4K 60 in 10.1, of 4K ProRes in 5.9, of two stacked 4K in 5.6, 30 seconds of 1080p in 4.3; memory peaks at 321 to 619 MB for the app.

## Take with care

- Double speed on 4K 60 went from 27 to 60 pictures a second between runs; the slowest was just after the Mac had been busy with something else.
- Not measured: proxies on, HDR on an HDR screen, hours of use, real mouse drags, ripple trims (the test's trims changed nothing), and the user's own footage.
