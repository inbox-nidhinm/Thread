# Export

## Twine's export window

Export at the inspector's head, or File > Export (⌘E), brings up Twine's export panel over the project (the user, 22 December 2026: "use twine's export window", in place of a small dialog drawn for Thread DS on page 240:2, which is no longer used). The tabs stay above it. Down the left, under the project's name:

- **Export format**: the size (the sequence's own, or brought down to 1920 × 1080 or 1280 × 720, never up; only sizes smaller than the sequence are offered), then the format beside the frame rate. Formats are H.264 (MP4, always SDR: an HDR sequence is brought down to SDR), HEVC (MP4, keeps HDR) and ProRes 422 HQ (MOV, keeps HDR); the tooltip says which. The frame rate is the sequence's own and is shown greyed: Thread does not export at another rate yet.
- **Range**: Whole sequence, or Part of the sequence with From and To in seconds, snapped to frames. While clips are selected the menu also offers Selected clips, which sets From and To to the first selected clip's start and the last one's end.
- **Audio**, a switch, shown when any clip makes a sound.
- **Export** at the foot, Cancel while exporting, Export again after, with Show (file) in Finder under it.

On the right, a preview of what will be written: the sequence at the playhead, with a play button (Space), a bar through the range to drag along, and the time. It plays the editor's own playhead, so the sound plays with it, and it stops at the range's end; a second viewer draws it and leaves the clock to the main viewer (`ViewerNSView(drivesClock: false)`). Exporting slides the preview up and out and Twine's rolling counter up from below.

Format, size and sound are remembered (`ExportKind`, `ExportSize`, `ExportSound`); the range belongs to the project and is not saved. Nothing behind the panel takes keys while it is up; the cross or Escape puts it away and gives the keyboard back. An export still running carries on, shown by Twine's small card over the top of the viewer (progress and a stop button, then the file with Show in Finder for six seconds). One export at a time. A file the stretch needs that cannot be found stops it before the save panel, with the names; a failure says why in a dialog.

## HDR

The sequence's own dynamic range decides. An HLG or PQ sequence exported as HEVC or ProRes is drawn into a 10-bit buffer (`x420`) in the matching Rec. 2100 colour space, and both the buffers and the writer's colour properties carry BT.2020 primaries, the HLG or PQ transfer and the 2020 matrix, so the file's format description says HLG or PQ and players show it as HDR (the tests read the tag back). H.264 from an HDR sequence brings the picture down with Core Image's `CIToneMapHeadroom` rather than clipping it, and is tagged Rec. 709. SDR is 8-bit (`420v`) Rec. 709.

## How a movie is made

`ThreadExport.SequenceExporter.export` runs on a background thread from a copy of the sequence taken when Export is pressed, so later edits do not reach it. It builds each frame itself, top track over lower ones, with Core Image: a still is read once, a clip through its own `AVAssetReader` reading forward, each picture fitted inside the frame. Picture and sound are fed to the writer in turn, each when the writer takes more, with the sound kept up to a second ahead of the picture: waiting on one while the writer waits for the other stalls the export (it did, at 40% of a 15 second sequence). Sound is the same `MixReader` the player uses (volume, mute, solo, Twine's limiter), as AAC at 256 kb/s in an MP4 or 24-bit PCM in a MOV. Stopping deletes the part-written file.

**Memory is given back every frame** (22 December 2026). The loop runs each frame inside an `autoreleasepool`, and a clip's reader is let go after the first frame that does not show it (it used to be kept 30 seconds past its clip). Without the pool every decoded picture stayed until the export ended: 28 MB for each 4K frame, some 17 GB for a 17 second sequence, and the Mac stalled making room, which showed as reads of a few megabytes taking seconds. In the app a 17.6 second 1080p sequence of twelve clips from three 4K ProRes files went from 37 seconds to 4.4, every frame the same to the pixel. Any new loop over decoded frames needs the same, unless it awaits as it goes.

To time an export, a second of the sequence at a time: `THREAD_BENCH_PROJECT=folder swift test -c release --package-path Packages/ThreadKit --filter ExportBenchmark`, with a project that keeps its own copies of its media. Run it several times in a row, as the stalls only came once memory ran out, and watch `vm_stat 1`: the pictures are charged to Apple's decoder, so Thread's own memory looks small however many are held.

Bitrates: H.264 at 0.15 bits a pixel a frame, HEVC at 0.12. ProRes sets its own.

## Left for later

- Exporting at another frame rate, or a size typed as a percentage, as Twine's panel offers.
- A folder to export straight into, as Twine's Settings has.

## Brightness

SDR exports were lighter than their footage until 23 December 2026, by up to 16 of 255 in the darks: pictures were written on Core Graphics' own Rec. 709 curve and read back, by Thread and QuickTime alike, on the one the file's tags ask for. They are now written on the tags' curve, so a clip exported untouched keeps its values exactly (`anExportKeepsItsFootagesBrightness`).
