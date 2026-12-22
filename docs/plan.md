# Milestones

The order puts the hardest unknowns first: reading video quickly in both directions, and HDR, since every later tool sits on them. Each milestone ends with a working app and a gate.

1. **Foundation** (22 December 2026). The app, the `.thread` project file with a format version, the media list, importing video, sound and pictures, either left where they are or copied into the project folder by kind, reading each file's facts (length, size, frame rate, sound, SDR or HDR), undo for every change.
2. **The viewer, HDR from the start.** A Metal viewer that shows HDR as HDR on the Mac's screen (extended range) and SDR as SDR. Video read with VideoToolbox into a cache of decoded frames, so scrubbing backwards is as smooth as forwards. A source viewer with in and out marks, J, K and L to shuttle.
3. **Sequences and tracks.** Sequence settings (size, frame rate, SDR, HLG or PQ). The timeline: video and audio tracks, clips anywhere, sound and picture linked, append, insert and overwrite, dragging with snapping, blade, ripple delete, lift, zoom from frames to an hour.
4. **Trims.** Ripple, roll, slip and slide; J and L cuts; markers.
5. **Playing the edit, and sound.** The program viewer drawing the sequence. Sound from Twine's mixer and limiter (MotionKit made a shared package at this point, which touches Twine: ask first), sound while scrubbing, gain, pan, meters, track mute and solo.
6. **Export.** H.264, HEVC and ProRes in SDR; HEVC 10-bit and ProRes with HLG or PQ for HDR, tagged so players show it as HDR; presets; a range; in the background with cancel.
7. **Transitions and speed.** Cross dissolve, dip to colour, wipes; constant speed, reverse, freeze frame.
8. **Living with real projects.** Proxies made in the background, missing files and relinking, a Home screen with recent projects, version history.

After the first release, roughly in this order: colour and LUTs with scopes, captions and editing by transcript, titles through the link to Twine, voice clean-up, reframing to 9:16, several sequences and nested sequences, AI tools over MCP, a magnetic timeline switch.
