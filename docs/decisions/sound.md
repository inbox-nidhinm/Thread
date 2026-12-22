# Sound

Milestone 6, 22 December 2026.

## Shared with Twine

The user chose to share Twine's sound code rather than copy it. What is shared is Twine's limiter, `PeakLimiter`, moved in Twine into a package of its own, `Packages/MotionSound` (Foundation only; Twine v0.4.23, where MotionExport re-exports it). Thread takes Twine in as a submodule, `Vendor/Twine`, pinned to a commit, and depends only on that package. Depending on all of MotionKit is not possible: its `Theme` module has the same name as Thread's, which Swift Package Manager refuses. Twine's own mix (`AudioComposition`, `LimitedMix`) is not used: it mixes through AVFoundation's audio mix, which has no pan.

## The mix

`MixReader` (ThreadPlayback) makes the sequence's sound from a moment on, in pieces of about 40 ms: each heard clip's file is opened only when the mix reaches it, read as 48 kHz stereo floats, multiplied by its volume and pan, and summed; the sum goes through the limiter, so overlaps never clip. A reading starts with a 4 ms fade in, so a jump into a sound does not click.

- **Volume** is each clip's, in decibels, 0 as the file has it, up to +12, down to -60, which is silent and reads minus infinity. A picture with linked sound sets its sound clip's volume. Splitting a clip keeps its volume and pan.
- **Pan** is a balance from L100 to R100: a stereo file keeps both sides and the far one fades; a mono file is heard on both sides at centre.
- **Mute and solo** are the tracks': a muted track is left out, and while any track is soloed only soloed tracks are heard.
- Old files read volume and pan as 0, and a clip writes them only when changed.

## Playing

`SoundPlayer` hands the pieces to an `AVSampleBufferAudioRenderer` on its own queue and starts its synchronizer at the playhead 80 ms ahead; the viewer's picture follows the synchronizer's time while the sound plays (it waits for the sound to start, and runs on its own time past the sound's end). Sound is heard only at normal speed forwards. A change to the sequence while playing restarts the sound from where it is, with the change heard.

**Scrubbing.** When the playhead moves without playing (a drag on the ruler, a step, a click), an 80 ms snippet from there plays, faded at both ends, as Final Cut Pro's audio skimming does. Playback > Scrub Sound, or Shift-S on the timeline, turns it off; the setting is the app's, not the project's.

## The meter

A stereo peak meter at the right of the timeline, beside the tracks (Thread DS page 232:2, proposed, not yet approved): -60 to 0 dB, calm to -12, warm to -3, hot above, falling 24 dB a second, a peak held 1.5 s, and a clip light over each bar that lights when the sum went over the ceiling before the limiter held it and stays until the meter is clicked (one click clears both). It shows what is heard, after the limiter. It updates only while playing or still falling, so a scrub's snippet does not move it.

## Not done

- No sound at other speeds or backwards (J and L past 1x are silent).
- Volume does not change over time (no keyframes or fades on clips yet), and tracks have no volume or pan of their own.
- A drag on a Volume or Pan field was exercised through the editor (one undo step for the whole drag), not with the mouse.
