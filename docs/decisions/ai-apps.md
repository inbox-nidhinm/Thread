# AI apps, through MCP

Built 23 December 2026 on the branch `mcp`, at the user's request: light, fast, holding no connection once the agent is done, and with Twine's avatar while one works.

## Connecting

Settings > AI apps > Claude Code > Copy Command, then run it once in a terminal. It is `claude mcp add --scope user thread -- '<Thread's program>' --mcp`, naming the copy of Thread it was copied from. Any other app that speaks MCP over standard input and output can start the same program with `--mcp`. "Let AI apps use Thread" (on from the start) turns it all off: the socket closes and nothing gets in.

## How it holds together

- **The bridge** is Thread's own program started with `--mcp` (`AgentCommand`, checked first in `ThreadMain.main`, before anything of AppKit). A separate small helper was measured and saved about half a megabyte and 6 ms, not worth a second program. It answers the handshake, the tool list and `get_status` while Thread is closed by itself. Any other tool opens Thread, behind what the person is doing.
- **One connection per call.** Each call opens the private socket (`~/Library/Application Support/<bundle id>/agent.sock`, the person's own user only), is answered, and is closed. Between calls Thread holds nothing. Twine keeps one open for the whole session. The bridge process itself lives as long as the AI app keeps it, as MCP asks (one that left would take its tools with it), and only waits.
- **No long calls.** An import or export that takes over about 25 seconds carries on in Thread after the reply, and `get_status` says how it is going.
- **Calls are few and replies small**: tools take many items at once, ids are eight characters, usual values are left out, an outline shows at most 400 clips (narrow it with times and tracks), and several frames come as one JPEG sheet.
- `Packages/ThreadKit/Sources/ThreadAgent` has the tools, the protocol, the socket and the bridge, and knows the app only through `AgentHost` and `AgentEditor`. `Thread/Agent` is the app's side.

## Working beside the person

- Every edit call is worked out on a copy and applied as one undo step (`ProjectStore.perform`), so a call that fails halfway changes nothing.
- A call waits up to three seconds for the person's drag to end, then says to try again. While an earlier version is being looked at, nothing can change.
- Exports never replace a file: a taken name gets a number.
- `undo` posts an empty event after it, as an undo outside a click or key is otherwise not saved until the next one.

## Comments

The user, 23 December 2026: AI apps should read the comments and act on them.

- `get_project` lists them, newest first, resolved ones marked. A comment's place is given in pixels from the middle, the measure a clip's `x` and `y` use, so "logo here" can be done with the numbers as they are; a drawn line comes as the box round it (`drawn`).
- `render_frame` with `comments` draws each frame's open comments on it: "remove this" with a circle round something means nothing without seeing the circle. It is only ever in the picture the AI gets, off unless asked for, and never on a file looked at by `media_id`.
- `set_comments` leaves comments and changes their words or whether they are resolved, many in a call; `delete` takes `comment_ids`. A new one lands on the playhead's frame and the picture's middle unless told otherwise. A line cannot be drawn through it. `end` makes a new one cover a stretch from `time`, and `get_project` gives it back; a part asked for with `from` and `to` includes those that reach into it.
- The instructions tell the AI to work from the last comment to the first (comments stay at their times when clips move, so an earlier cut would leave the later ones pointing at other footage), to resolve each one it has done, and to leave open and mention any that is unclear.
- An AI's change to a comment whose card is open reaches the card, unless the person has begun changing its words, which are kept.

## Stitch

The user, 23 December 2026: AI apps should be able to use Stitch.

- `stitch` takes one clip and does what Stitch in Twine does, through the same code (`EditorModel.stitch(_:done:)`), as one undo step. It gives back the new clip and the Twine project's path.
- It never opens Twine or changes the selection, as the menu command does: the AI opens the path with Twine's own tools (`open_project` there), so nothing comes to the front unasked.
- A locked track does not stop it, as the clip itself is not touched. A sound, a Twine clip or a missing file is refused.
- Writing a slowed or reversed clip for Twine can take longer than a call waits; it then goes on by itself, as an import does.

## The avatar

`AgentMark`, Twine's: Claude's animated logo on a round highlight beside the project's name, on the project being worked on. It shows from a call until 30 seconds after the last (`AgentPresenceRest`), and goes at once when the AI app leaves, as the bridge says goodbye. An AI app that is killed cannot say it, so there the 30 seconds run out. Switching AI apps off clears it.

## Measured (23 December 2026)

A call there and back 0.3 ms at the middle, about 1 ms at most, with Thread behind other windows; an outline of a 5,000-clip project 7.5 ms; the first call with Thread closed 0.3 seconds. The tool list was 10.6 KB, and is 11.5 with comments. With the avatar showing, no processor time to speak of.

## Open

- The avatar is always Claude's, the only AI app in use, as in Twine.
- With two copies of Thread open (two builds), the first one opened answers. The other takes over when it next comes to the front after the first quits.
