# Text

Asked for by the user on 23 December 2026: a basic text tool, with Twine's typography in the inspector. **Left out, by the user**: the Auto or Fixed text box and the type settings button. **The colour is in the Text section** with the font, not in a Fill section of its own (also the user's).

## What a text is

- A clip on a picture track with `Clip.text` (`ClipText`: words, font, weight, size, alignment, colour with its opacity) and no media. It moves, trims, cuts, copies, fades and takes the Transform section as any clip does. It has no end to its footage, so it trims either way as far as wanted, and no speed, reverse or crop.
- Its size is in the sequence's pixels and nothing is fitted to the frame. A new one is a fifteenth of the frame's shorter side (72 at 1080p) and five seconds long, as a picture is.
- The box is as large as its words. `ClipTransform.holding` moves the clip as the box grows, so the top and the side it is aligned to stay where they are.
- A project with a text in it is **file format 4**, which an older Thread refuses. A project without one is still saved as it was.
- When the first video sets the sequence's format, texts already there are scaled with it (`refitTexts`), and a text alone does not count as footage (`awaitsFootage`).

## The tool

- **T**, as in Twine (the user, 24 December 2026; it was X, and Trim has X now). A click on the picture starts a text there, at the playhead, on the first track above everything showing then, never lower than V2 (`textTrack`). The tool goes back to Select.
- Double-click a text, on the picture or in the timeline, or press Return with it selected, to type into it. Escape or a click away ends it. A click selects a text on the picture and a drag moves it.
- **Typing is one undo step**, from the first letter to the end, and a new text is one step with its words and any type set before the first letter (`ProjectStore.performLive(_:named:)`, `endOpenLive`). While typing, Command-Z goes back through the typing. A new text with nothing typed leaves no step; an old one emptied is deleted.
- `TextNSView` lies over the picture under the comments, which let through every press that is not theirs. It takes the keys itself (`NSTextInputClient`), so accents, dictation and emoji work.

## Drawing

Twine's engine draws the words and does the typing's geometry, behind `TextPainter` and `TextTyping` in `ThreadTwine`. A text is drawn at the size it is shown at, so it is sharp at any scale, in the viewer, stills and exports alike. A font this Mac does not have draws in the system font, and its name is struck through in the inspector.

## The inspector

The Text section, after Transform (the user, 24 December 2026): font, weight and size, alignment, colour and its opacity. Several texts that differ read Mixed. The font list, the alignment tray and the order are Twine's.

## Not built

Letter spacing, line height, outline and shadow, and AI apps making or changing a text (they see its words in `get_project`).
