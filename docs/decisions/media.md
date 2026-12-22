# Media

- **Where files live** (22 December 2026, the user's choice). A project points to each file where it already sits, by its path and a bookmark (macOS's own way of finding a file again after it has been moved or renamed on the same disk). The project setting Copy media into the project folder (`ProjectSettings.mediaFiles`, `.leaveInPlace` by default, `.copyIntoProject`) copies each file into the folder the `.thread` file is saved in, sorted by kind: `Media/Video`, `Media/Audio`, `Media/Images` (the `Media` folder kept as a level of its own, the user's choice at the milestone 2 gate, 22 December 2026). A copied file is stored by its path relative to that folder, so the folder can be moved or renamed as a whole. Turning the setting on copies every file already in the project; new imports are copied as they come in. Turning it off leaves the copies where they are and links new imports. On the same disk, macOS makes a copy instantly and without using more space (APFS clones), until one of the two is changed.
- **Names in the media folders**: a file keeps its own name. When a different file of the same name is already there, the copy is named as the Finder would (`Beach 2.mov`).
- **The same file twice** is recognised by its fingerprint (its size and a SHA-256 of its first and last megabyte, quick even for very large files), and importing it again does nothing.
- **What is read on import** (`MediaProbe`): kind, length as an exact fraction, picture size, frame rate as an exact fraction (24000/1001, never 23.976), codec, sound channels and rate, and colour: primaries, transfer and matrix as the file is tagged, with the bit depth. A transfer of HLG or PQ makes the file HDR.
- **Not yet**: removing copied files no clip uses any more. In milestone 9.

## Missing files

Built 22 December 2026 on the branch `proxies`, part of milestone 9.

- **Noticing**: files are looked for when a project opens, when its files change (undo included) and whenever Thread comes to the front, so an unplugged disk, or one plugged back in, is seen. A file moved or renamed on the same disk is still found by its bookmark and never counts as missing.
- **Locate…** is in a missing file's right-click menu and its inspector (in place of Show in Finder), and at the media library's foot beside how many are missing. It takes the file itself or a folder to look in, and is one undo step.
- **Files are matched by fingerprint, never by name** (`MediaFinder`): a renamed file is found, and another file of the same name is not taken for it. A folder is searched with every folder inside it, for all the missing files at once. Choosing one file also finds the others that moved with it: beside it, and in the same places around it.
- **A different file** can stand in for a missing one, after a question that also says when it is shorter than its clips use (its last frame then holds). It must be the same kind; it brings its own facts and name, and the clips stay as they are.
- A project that copies media copies the found files in, as an import does.
- **The viewer** draws the same moment again after an edit, or a file lost or found, at the playhead; before, it drew again only when the playhead moved or the view was laid out.

## Proxies

Built 22 December 2026 on the branch `proxies`, the first part of milestone 9.

- **What one is** (`Proxy`, `ProxyJob` in `ThreadMedia`): a copy of a video in ProRes 422 Proxy, at most 1,280 pixels on its long side, 10 bits, with the original's frame times, turn and colour tags, HDR included, and no sound. Every video gets one but ProRes already that small.
- **Only the viewer reads them** (`EditorModel.viewerURL(of:)`), the export panel's preview included. Exports, sound and the timeline's pictures read the originals through `url(of:)`. While a proxy is not made yet, the viewer reads the original. A missing original still shows as missing, even when its proxy exists.
- **One switch for the whole app**, off to start: Project Settings > Viewer (Originals or Proxies) and Playback > Use Proxies. Turning it on makes them for every open project; off stops the making and keeps those made.
- **Making them** (`ProxyLibrary`): one at a time in the background, waiting while a project plays. The media library's foot says which is being made, and a file's inspector whether its proxy is ready. A half-made one is never used: it is written under another name and moved into place.
- **Where they are**: `~/Library/Caches/com.nidhin.thread/Proxies`, named by the original's fingerprint, so one serves every project and survives the file moving. They can always be deleted; Thread makes them again when it next opens. Nothing deletes old ones yet, apart from macOS when the disk is full.
- **Measured** on the user's project (three 4K ProRes files, 2.9 GB, 37 seconds), M4: made in 4.4 seconds, 72 MB in all. A second of footage reads in 50 to 57 ms (185 to 237 from the originals) and takes 62 to 79 MB of memory (139 to 178). In a 2 second sweep over the whole timeline the longest wait for a picture was 117 ms (1.6 to 2.1 seconds). Average colour differed by at most about 0.1 of 255 at five moments.
