# Export

## Three kinds, named for what they are for

File > Export (⌘E) opens a dialog (Thread DS page 240:2, "Export, proposed", 22 December 2026) with three rows and a checkbox:

- **Kind.** Share is H.264 in an MP4: small, plays anywhere, always SDR. Best is HEVC in an MP4: smaller for its quality, 10-bit Main10 when the sequence is HDR. Edit is ProRes 422 HQ in a MOV, for other editing apps, and keeps HDR. Codec names live in the tooltips, not the labels: Thread is meant to be simple.
- **Size.** Full (the sequence's own), 1080p or 720p. A size only makes the picture smaller, never bigger, and widths stay even.
- **Range.** Whole sequence, or Selected clips: from the start of the first selected clip to the end of the last, gaps included. The choice is there only while clips are selected (Figma draws it disabled; the app leaves it out).
- **Include sound**, a checkbox rather than a switch, as the DS's Form page asks for forms sent with a button.

A summary line under them says what will be made ("1920 × 1080 · 25 fps · SDR · MP4 · 00:00:15:00"). Kind, size and sound are remembered (`ExportKind`, `ExportSize`, `ExportSound` in the app's defaults). The save panel opens in Movies the first time, then where the last export went; the file always ends in its kind's extension.

## HDR

The sequence's own dynamic range decides. An HLG or PQ sequence exported as Best or Edit is drawn into a 10-bit buffer (`x420`) in the matching Rec. 2100 colour space, and both the buffers and the writer's colour properties carry BT.2020 primaries, the HLG or PQ transfer and the 2020 matrix, so the file's format description says HLG or PQ and players show it as HDR (the tests read the tag back). Share from an HDR sequence brings the picture down with Core Image's `CIToneMapHeadroom` rather than clipping it, and is tagged Rec. 709. SDR is 8-bit (`420v`) Rec. 709.

## How a movie is made

`ThreadExport.SequenceExporter.export` runs on a background thread and builds each frame itself, top track over lower ones, with Core Image: a still is read once, a clip through its own `AVAssetReader` reading forward, each picture fitted inside the frame. Picture and sound are fed to the writer in turn, each when the writer takes more, with the sound kept up to a second ahead of the picture: waiting on one while the writer waits for the other stalls the export (it did, at 40% of a 15 second sequence). Sound is the same `MixReader` the player uses (volume, mute, solo, Twine's limiter), as AAC at 256 kb/s in an MP4 or 24-bit PCM in a MOV.

Bitrates: H.264 at 0.15 bits a pixel a frame, HEVC at 0.12. ProRes sets its own.

## In the background

The export works from the project as it was when Export was pressed; later edits do not reach it. While it runs, Thread / Export status sits in the timeline's bar after the sequence's line: "Exporting 42%" with a thin track and a stop button. Then "Exported" with Show in Finder for 5 seconds, or "Export failed" in the danger colour, with the reason in its tooltip, until dismissed. Stopping deletes the part-written file. One export at a time: Export is greyed while one runs.

A file the stretch needs that cannot be found stops the export before the save panel, with the names in a dialog.

## Left for later

- A queue of exports, or exporting several sequences.
- Presets of one's own beyond the three kinds.
- Taking titles from Twine (they come later, through the Dynamic Link-style tie).
