# Speed and transitions

Milestone 8, 22 December 2026. The model is in `ThreadModel` (`ClipFootage.swift`, `Speed.swift`, `Transitions.swift`), the picture in `ThreadPlayback/Compositor.swift`, shared by the viewer and every export, and the sound in `MixReader` and `SoundSources`.

## Speed

- A clip's `speed` is a factor of how it was shot: 1 as shot, 0.5 half speed, 2 double. The inspector and the menus show it as a percentage, from 1% to 1,000% (`EditSequence.speeds`).
- Changing it keeps the footage the clip shows and changes its length, kept to whole frames. **What follows on the track moves with it** (the user's choice, 22 December 2026, as Final Cut does): a slower clip pushes later clips back, a faster one pulls them in. Linked clips change together, and clips on other tracks that are linked to moved clips move too; a clip that is not moved holds the place of the others on its track.
- Every edit that touches a clip's footage goes through `ClipFootage` (`trimStart`, `trimEnd`, `slip`, `cut`, `headRoom`, `tailRoom`, `sourceTime`), never `sourceStart` sums of its own, so trims, splits, slips and slides all work at any speed and either way round. A slip or a trim tag is in the sequence's time; the footage moves `speed` times as far.
- **Speed and Duration set each other** (the user, 23 December 2026, in place of the menu of common speeds, which is still in Clip > Speed): a length typed in Duration becomes the speed that fits the footage shown into it (`EditSequence.setDuration`), linked sound included, and a speed changes the length. Duration is a greyed placeholder, the clip's own length, until a length is typed there; then it reads as any set field. The typed length is kept on the clip (`Clip.typedDuration`, saved), and counts only while it is still the clip's length: changing the speed, trimming or cutting greys it again. A length needing a speed outside 1% to 1,000% is not taken.
- **Sound at another speed keeps its pitch** (the user's choice): the reader stretches the footage in an `AVMutableComposition` (`scaleTimeRange`) and reads it with the spectral pitch algorithm.

## Reverse

- `isReversed` plays the same footage from its end. Trimming the start of a reversed clip moves the end of its footage, and the other way round. Splitting one gives two reversed clips that play on as one.
- Reversed pictures are read backwards half a second at a time (`ClipFrames` in the exporter; the viewer's frame cache reads around the playhead either way). Reversed sound is read whole into memory and turned round, which is fine for the clip lengths reversing is used on.

## Freeze frames

- A freeze frame is a clip with `speed` 0: it shows the frame at its `sourceStart` for as long as it lasts. Option-F inserts one 2 seconds long at the playhead on the picture clip there (a selected one first), pushing the rest of the track later (the user's choice), and selects it. It has no sound. Speed and Reverse leave it alone.

## Transitions

- Three kinds: Cross Dissolve, Dip to Colour (a colour, black to start) and Wipe (left, right, up or down). One second long to start. Command-T adds a cross dissolve at both ends of each selected picture clip, or with nothing selected at the cut nearest the playhead.
- A transition belongs to a clip edge: `transitionIn` at its start, `transitionOut` at its end. One added at an end that touches the next clip goes onto that clip's start, so a cut has only one.
- **Where it sits** (`Track.placedTransitions`): at a cut, centred on it, each half no longer than the clip it lies over; at a lone edge (nothing touching), inside its clip, fading from or to what is below. Clips never move for a transition.
- **A transition keeps its length** (the user's choice): past the end of the outgoing clip's footage, or before the start of the incoming one's, the last or first frame holds.
- A dip at a lone edge goes the whole way to or from its colour; a dissolve or wipe there goes to what is below (black on the bottom track).
- **Sound follows the picture**: a sound clip linked to a picture clip with a transition at the same edge fades too. At a cut it crossfades with equal-power curves, reaching into the file's spare sound past the cut where there is some; at a lone edge it fades from or to silence. Reversed sound stays inside its own footage.
- **Sound at another speed** (23 December 2026) is stretched by Apple's time-stretch unit (`Stretch`, in `ThreadPlayback`), handed footage as it asks for it, not by `AVAssetReader`: on a busy Mac the reader's own stretch now and then began up to 0.18 s late, a different amount each time, with nothing in its times to say so. The unit gives the same samples on every reading. Three things keep it in time: its delay (`latency`) is dropped; it is only given speeds in steps of 1/512, as it rounds to them silently and drifts at any other (0.3 s in five minutes at 80%), so a speed between two is made of both, a step at a time; and it is given a tenth of a second of the footage either side, so a slowed clip cut in two has no dip at the cut. Slower than 1/32 takes two units, one after the other. `StretchTests` holds all of this, one test at a time: AVFoundation stands still when about ten readings wait at once.

## How it looks and is used

From the Weave DS page "Transitions and speed" (245:2), approved by the user on 22 December 2026.

- **On the timeline** a transition is a dark bar (`fillTransition`) with a cross, as tall as the clips: both diagonals at a cut, one on a fade, which is drawn as long as it plays. Under the pointer it shows its name and pale purple handles on the ends that drag; selected, a purple line inside. It sits over the clips' edges, so a click there selects it and its ends change its length (at a cut, both ways at once), with the pale purple tag showing how much. The Trim tool still trims the edges under it. Delete removes it.
- **The Transitions section** (the user, 25 December 2026) is in the library, under Media: a tile for each kind (`TransitionLibrary`), dragged onto a picture clip. It goes to the clip's nearer end, or the cut there (`EditSequence.droppedTransition`), and is drawn on the timeline and in the viewer before it is let go. Where that end has a transition already, the drop changes its kind and keeps the rest, as the inspector's Kind does. Dropped, it is selected. Sound clips, locked tracks and empty timeline take none. Weave DS has no tile for a transition, so the tiles are the media tile with a plain drawing; **the user is redrawing how a transition appears in Figma**, to replace the bar and perhaps these.
- **Clip marks**, at a clip's top right and always shown: its speed when not 100%, a reverse mark, a freeze mark (stand-in icons from Hugeicons, `Icons/STAND-INS.md`). They keep clear of a transition over the clip's end, and are left out on a clip too short for them.
- **The inspector**: a Speed section under Sound for clips of video or sound (Speed as a percentage, Duration under it, and Reverse, which reads Off when only some are reversed and turns them all on); a freeze frame shows only Freeze Frame and its Duration, typed as timecode, which moves the clips after it. A selected transition shows only its section: Kind, Duration (timecode), and Colour for a dip (Twine's colour picker, brought over) or Direction for a wipe (the way it travels).
- **Menus**: Clip > Add Transition (Command-T), Speed (Slow 25%, Slow 50%, Normal, Fast 200%, Fast 400%, Reverse Clip), Freeze Frame (Option-F).
- Typed timecode (`Timecode.time`) takes `00:00:01:12`, `1:12` or bare digits filled in pairs from the right (`112`, `200`), as editors do.
- **Times without empty hours** (the user, 23 December 2026: a whole timecode is hard for lay people to click on and type). While the timeline is under an hour, the project's times read minutes, seconds and frames (`01:32:12`) everywhere: `EditorModel.timecode` writes them all and `showsHours` decides; a file's length leaves hours off by its own length. The last pair is still frames, not hundredths of a second.
- **The Duration field** always holds its value, greyed when it only follows from the speed, so nothing has to be typed again. A click selects the part it lands on (`Timecode.part(of:at:)`, through `ClickToType.part`), and typing replaces only that part. Clicking in and out changes nothing.
