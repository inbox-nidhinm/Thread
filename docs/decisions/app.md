# The app

- **New projects are saved at once** (22 December 2026). File > New Project writes `~/Documents/Thread Projects/Untitled N/Untitled N.thread` straight away, with no save dialog, so a project always has a folder for copied media and is never unsaved (`DocumentController.makeProject`). Each project gets a folder of its own because copied media sit beside the `.thread` file.
- **A `.thread` file is a package**: a folder the Finder shows as one file, holding `project.json`. The media are never inside it; they are linked or sit in `Media/` beside it. `project.json` is written on one line, with sorted keys, times as exact fractions (`"1001/24"`), and a format version; a file from a newer Thread is refused with a message saying so.
- **Saving** is automatic, a moment after each change (`autosavesInPlace`), on the main thread, since the file is small. Twine's background saving can come across when projects grow large.
- **One undo step per change.** `ProjectStore.perform` records a whole project snapshot as one step. A change made outside a click or key press (an import finishing in the background) gets a group of its own, closed at once: macOS otherwise keeps its group open until the next event ends, and the import would be undone together with whatever the person did next.
- **The document class is named for Objective-C** (`@objc(ProjectDocument)`), as `Info.plist` names it. Without it macOS says Thread "cannot open files in the Thread Project format".
- **The welcome window** shows when no project is open: New Project, Open, and recent projects.
- **The design system** for now is a copy of Twine's `Theme` (re-DS colours, SF Pro). Whether Thread takes the Thread DS file's look instead is the user's call at the milestone 1 gate.
