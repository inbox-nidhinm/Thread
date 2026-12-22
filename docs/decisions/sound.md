# Sound

Milestone 6, 22 December 2026.

## Shared with Twine

The user chose to share Twine's sound code rather than copy it. What is shared is Twine's limiter, `PeakLimiter`, moved in Twine into a package of its own, `Packages/MotionSound` (Foundation only; Twine v0.4.23, where MotionExport re-exports it). Thread takes Twine in as a submodule, `Vendor/Twine`, pinned to a commit, and depends only on that package. Depending on all of MotionKit is not possible: its `Theme` module has the same name as Thread's, which Swift Package Manager refuses. Twine's own mix (`AudioComposition`, `LimitedMix`) is not used: it mixes through AVFoundation's audio mix, which has no pan.

## Kept simple

Thread is meant to be simple to use (the user, 22 December 2026, on seeing the first version): no decibels, no pan and no audio meter. Volume is a percentage. A first version with a dB field, a Pan field and a stereo meter was built and taken out the same day.

The inspector's Sound section, one Volume row, is on Thread DS page 232:2, approved by the user on 22 December 2026. Open questions noted there: whether the section shows when clips with and without sound are selected together (it shows now, for the ones with sound), and whether the line between the Clip and Sound sections stays.

## The mix

`MixReader` (ThreadPlayback) makes the sequence's sound from a moment on, in pieces of about 40 ms: each heard clip's file is opened only when the mix reaches it, read as 48 kHz stereo floats, multiplied by its volume, and summed; the sum goes through the limiter, so overlaps never clip. A reading starts with a 4 ms fade in, so a jump into a sound does not click.

- **Volume** is each clip's, as a percentage: 100% as the file has it, 0% silent, up to 200%. It is stored as a factor (`Clip.volume`, written as `level` only when not 1). A picture with linked sound sets its sound clip's volume; a drag on the field is one undo step. Splitting a clip keeps its volume.
- **Soft fade** (Project Settings > Sound, 22 December 2026; off to start): every sound clip rises from silence and falls to it over 5 to 500 ms, at most half the clip, so cuts do not click; in playback and exports alike (`soundSources`). Not where a transition already fades, and not at a split whose sound simply runs on, which would dip.
- **Mute and solo** are the tracks': a muted track is left out, and while any track is soloed only soloed tracks are heard.

## Playing

`SoundPlayer` hands the pieces to an `AVSampleBufferAudioRenderer` on its own queue and starts its synchronizer at the playhead 80 ms ahead; the viewer's picture follows the synchronizer's time while the sound plays (it waits for the sound to start, and runs on its own time past the sound's end). Sound is heard only at normal speed forwards. A change to the sequence while playing restarts the sound from where it is, with the change heard.

**Scrubbing.** When the playhead moves without playing (a drag on the ruler, a step, a click), an 80 ms snippet from there plays, faded at both ends, as Final Cut Pro's audio skimming does. `ScrubSound` (ThreadPlayback) reads and plays them on a queue of its own, one after another, each from wherever the playhead has got to, so moving never waits and a fast scrub skips what lies between. They go through an `AVAudioEngine` that keeps running until 2 seconds after the last. They used to go through the player's synchronizer, whose rate was set on the main thread for every move: the system stops and restarts its sound queue for that, and waits, which froze the app for up to 0.36 seconds at a time (22 December 2026). Never set the synchronizer's rate from something that repeats. Playback > Scrub Sound, or Shift-S on the timeline, turns it off; the setting is the app's, not the project's.

## Later

- Raising and lowering a clip's volume right on the timeline, without keyframe-like logic (the user, 22 December 2026). Not yet designed.
- No sound at other speeds or backwards (J and L past 1x are silent).
- A drag on the Volume field was exercised through the editor, not with the mouse.
