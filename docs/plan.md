# Milestones

The order puts the hardest unknowns first: reading video quickly in both directions, and HDR, since every later tool sits on them. Each milestone ends with a working app and a gate.

1. **Foundation** (22 December 2026). The app, the `.thread` project file with a format version, the media list, importing video, sound and pictures, either left where they are or copied into the project folder by kind, reading each file's facts (length, size, frame rate, sound, SDR or HDR), undo for every change.
2. **The editor, the timeline and Home** (22 December 2026, moved up by the user). One window with Home and project tabs as in Twine; the media library, the viewer, the inspector and the tool bar; sequences with linked picture and sound, overwrite, moving, trimming, the blade, Detach Audio, snapping; playback through AVFoundation, HDR included. See `docs/decisions/timeline.md`.
3. **The viewer, HDR from the start** (22 December 2026). A Metal viewer that shows HDR as HDR on the Mac's screen (extended range) and SDR as SDR. Video decoded into a cache of frames, so scrubbing backwards is as smooth as forwards. J, K and L to shuttle. The source viewer was set aside by the user (`docs/decisions/viewer.md`).
4. **More of the timeline** (22 December 2026). Insert and overwrite at the playhead (W, D) and by Command-drag, ripple delete, close gap, pictures on the timeline as stills. The Thread DS clip, track header and media tile came with milestone 2. See `docs/decisions/timeline.md`.
5. **Trims** (22 December 2026, taken before 4 by the user). Ripple, roll, slip and slide with a Trim tool; J and L cuts; markers. See `docs/decisions/timeline.md`.
6. **Playing the edit, and sound** (22 December 2026). Twine's limiter shared as its own package (`MotionSound`, Twine v0.4.23) and taken in as a pinned submodule; Thread's own mixer on it with each clip's volume as a percentage, track mute and solo, and sound while scrubbing (Shift-S turns it off). No decibels, pan or meter: Thread is meant to be simple (the user, 22 December 2026). The inspector's Volume row is on Thread DS page 232:2, approved by the user on 22 December 2026. See `docs/decisions/sound.md`.
   - **Later (the user, 22 December 2026):** raise and lower a clip's volume right on the timeline, without keyframe-like logic. Not yet designed.
7. **Export.** H.264, HEVC and ProRes in SDR; HEVC 10-bit and ProRes with HLG or PQ for HDR, tagged so players show it as HDR; presets; a range; in the background with cancel.
8. **Transitions and speed.** Cross dissolve, dip to colour, wipes; constant speed, reverse, freeze frame.
9. **Living with real projects.** Proxies made in the background, missing files and relinking, version history.

After the first release, roughly in this order: colour and LUTs with scopes, captions and editing by transcript, titles through the link to Twine, voice clean-up, reframing to 9:16, several sequences and nested sequences, AI tools over MCP, a magnetic timeline switch.
