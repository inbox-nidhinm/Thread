import Foundation

/// The tools' names, descriptions and arguments, as an AI app lists them.
/// Every word here is read by the AI in each session that uses Thread, so
/// they are kept few.
public enum AgentCatalog {
    public static let instructions = """
    Thread is a Mac video editor. A project has media (files) and one sequence of clips on tracks: V1 is the lowest video \
    track, V2 over it; A1, A2 are audio. A video's picture and sound are two linked clips that move, trim and go together. \
    Times are seconds (or timecode 00:00:12:05) and land on whole frames. Ids are short; read them from get_project.

    Start with get_project. render_frame shows the sequence at given times, or a file with media_id: look before cutting \
    footage, and check your work after. Prefer one call with many items to many calls: each edit call is one undo step for \
    the person (Command-Z), who may be working in the same project. Edit calls give back the clips they changed; clips \
    after an insert, ripple or range removal move too. Tools act on the project showing; with several open, pass project \
    (its name). Change only what was asked.

    Comments are notes people leave on a frame of the sequence, or over a stretch of it (time to end), often what to change there. To act on them: get_project \
    lists them, and render_frame with comments shows where each points and any line drawn with it. They and markers stay at \
    their times when clips move, so work from the last to the first. Resolve each one done with set_comments; leave open, \
    and tell the person about, any that is unclear or not done.
    """

    public static let tools: [AgentTool] = [
        read("get_status", "The open projects, which one shows, the playhead, the selection, and any import or export under way or just ended.", [:]),
        read("list_projects", "Every project on Thread's home screen, last edited first.", ["search": string("Part of the name")]),
        edit("open_project", "Opens a project in a tab and shows it.", ["name": string("Its name, or a path to a .thread file")], ["name"]),
        edit("new_project", "Makes a project and opens it. The first video added sets the sequence's size and frame rate.", ["name": string()], ["name"]),
        read("get_project", """
            The project: sequence, media, tracks (top first) with their clips, markers, comments (newest first). A clip has start and end on the timeline, \
            and in, where it starts in its file. Settings a clip leaves at their usual value are left out. A comment's \
            x and y are where it points, in pixels from the middle as a clip's are, and drawn is the box round its line. Narrow a \
            long project with from, to and tracks.
            """, ["from": seconds, "to": seconds, "tracks": list(string(), "Such as [\"V1\"]"), "media": boolean("false leaves the media list out"), "project": project]),
        read("render_frame", """
            A picture of the sequence at each time (the playhead if none), or of a file at times in it. Several times make one \
            contact sheet, in order, left to right then down: a cheap way to look through footage.
            """, ["times": list(number(), "Seconds, up to 25"), "media_id": string("A file, in place of the sequence"),
                  "comments": boolean("Draws the open comments of each frame on it: a pin, and its line if it has one"),
                  "size": number("Longer side in pixels, of the whole sheet: 1024 usual, at most 2048"), "project": project]),
        edit("import_media", "Brings files or folders into the media list. A long import goes on after the reply; get_status says when it is done.",
             ["paths": list(string(), "Full paths"), "project": project], ["paths"]),
        edit("add_clips", """
            Puts media on the timeline, in order. mode: append (at the end; the usual), overwrite (replaces what is there), insert \
            (pushes everything later). at is needed for overwrite and insert, on the first clip at least: those after it follow on.
            """,
             ["clips": list(object(["media_id": string(), "at": seconds, "in": number("Start in the file"), "out": number("End in the file"),
                                    "duration": number("For a picture, 5 if left out"), "track": string("V1 usual"), "audio_track": string("A1 usual"),
                                    "only": choice(["video", "audio"])], ["media_id"])),
              "mode": choice(["append", "overwrite", "insert"]), "project": project], ["clips"]),
        edit("update_clips", """
            Changes clips. start and track move a clip. trim_start and trim_end cut that many seconds off an end (negative \
            lengthens); ripple moves what follows to fit; alone leaves the linked clip (a J or L cut). slip shifts which footage \
            shows. speed keeps the footage and changes the length, moving what follows. x and y are pixels from the middle, scale 1 \
            fits the frame, crops are shares from 0 to 1.
            """,
             ["clips": list(object(["id": string(), "start": seconds, "track": string(), "trim_start": number(), "trim_end": number(),
                                    "ripple": boolean(), "alone": boolean(), "slip": number(), "speed": number("0.01 to 10"),
                                    "fit_duration": number("Seconds to last, by changing speed"), "reversed": boolean(),
                                    "volume": number("0 to 2, 1 usual"), "x": number(), "y": number(), "scale": number(), "rotation": number(),
                                    "opacity": number(), "flip_h": boolean(), "flip_v": boolean(), "crop_left": number(), "crop_top": number(),
                                    "crop_right": number(), "crop_bottom": number()], ["id"])),
              "project": project], ["clips"]),
        edit("split", "Cuts clips in two at each time: those given, or every clip there.",
             ["times": list(number()), "clip_ids": ids, "project": project], ["times"]),
        edit("remove_ranges", "Cuts stretches of the timeline out of every unlocked track and closes them up: the quickest way to take out pauses and mistakes. All times are as the timeline is now, before any is cut.",
             ["ranges": list(object(["from": number(), "to": number()], ["from", "to"])), "project": project], ["ranges"]),
        edit("delete", "Deletes clips (with those linked), markers, comments, transitions or media. close_gaps moves what follows a deleted clip earlier.",
             ["clip_ids": ids, "close_gaps": boolean(), "marker_ids": ids, "comment_ids": ids, "transition_ids": ids, "media_ids": ids,
              "with_clips": boolean("Media in use go, and their clips too"), "project": project]),
        edit("arrange", "duplicate clips right after themselves; link clips, or detach a picture from its sound; freeze holds the frame at time in one clip for 2 seconds, inserted; close_gap closes the empty time at time on track.",
             ["do": choice(["duplicate", "link", "detach", "freeze", "close_gap"]), "clip_ids": ids, "time": seconds, "track": string(), "project": project], ["do"]),
        edit("stitch", """
            Stitch in Twine: for titles and motion graphics over a video or picture clip. Makes a see-through Twine project of the \
            clip's size and length, its footage in it as a guide, and puts it on the track above. Design it with Twine's own tools, \
            opening the path given back: saved changes show in Thread by themselves. The guide is never seen in Thread; turned \
            off in Twine, the footage becomes part of the graphics and hides the clip below.
            """, ["clip_id": string(), "project": project], ["clip_id"]),
        edit("set_transitions", "Puts transitions at clips' edges, replacing any there. At a cut it is centred on it.",
             ["transitions": list(object(["clip_id": string("A video clip"), "edge": choice(["start", "end"]),
                                          "kind": choice(["crossDissolve", "dipToColour", "wipe"]), "duration": number("1 usual"),
                                          "colour": string("For dipToColour, #RRGGBB"), "direction": choice(["left", "right", "up", "down"])],
                                         ["clip_id", "edge"])), "project": project], ["transitions"]),
        edit("set_markers", "Adds markers (without id) or changes them (with id).",
             ["markers": list(object(["id": string(), "time": seconds, "name": string()])), "project": project], ["markers"]),
        edit("set_comments", "Leaves comments on the picture (without id) or changes them (with id): their words, or resolved. time is the playhead and x, y the middle if left out; end makes a new one cover a stretch.",
             ["comments": list(object(["id": string(), "text": string(), "resolved": boolean(), "time": seconds, "end": seconds, "x": number(), "y": number()])),
              "project": project], ["comments"]),
        edit("set_tracks", "Changes tracks' switches. A track past the last is added.",
             ["tracks": list(object(["track": string("Such as A1"), "muted": boolean(), "solo": boolean(), "hidden": boolean(), "locked": boolean()], ["track"])),
              "project": project], ["tracks"]),
        edit("set_sequence", "Changes the sequence's settings.",
             ["width": number(), "height": number(), "fps": number("23.976, 24, 25, 29.97, 30, 50, 59.94 or 60"), "dynamic_range": choice(["sdr", "hlg", "pq"]),
              "soft_fade": number("Seconds each sound clip fades in and out over"), "project": project]),
        edit("set_view", "Moves the playhead, selects clips or plays, to show the person something. Shows the project's tab.",
             ["time": seconds, "select": ids, "play": boolean(), "project": project]),
        edit("undo", "Undoes the last steps, the person's or yours, as Command-Z does.", ["steps": number("1 usual"), "redo": boolean(), "project": project]),
        edit("export", "Writes the sequence to a movie. A long export goes on after the reply; get_status says how far it is.",
             ["path": string("A file or a folder; Thread's usual export folder if left out"), "format": choice(["h264", "hevc", "proRes"]),
              "size": choice(["full", "hd1080", "hd720"]), "from": seconds, "to": seconds, "sound": boolean(), "project": project]),
    ]

    // MARK: Schemas

    private typealias Members = KeyValuePairs<String, JSONValue>

    private static func read(_ name: String, _ description: String, _ members: Members, _ needed: [String] = []) -> AgentTool {
        AgentTool(name: name, description: description, inputSchema: object(members, needed), onlyReads: true)
    }

    private static func edit(_ name: String, _ description: String, _ members: Members, _ needed: [String] = []) -> AgentTool {
        AgentTool(name: name, description: description, inputSchema: object(members, needed), onlyReads: false)
    }

    private static func object(_ members: Members, _ needed: [String] = []) -> JSONValue {
        var schema: [JSONValue.Member] = [.init("type", "object"), .init("properties", .object(members.map { .init($0.key, $0.value) }))]
        if !needed.isEmpty { schema.append(.init("required", .array(needed.map(JSONValue.string)))) }
        return .object(schema)
    }

    private static func type(_ type: String, _ description: String?) -> JSONValue {
        .object([.init("type", .string(type))] + (description.map { [.init("description", .string($0))] } ?? []))
    }

    private static func string(_ description: String? = nil) -> JSONValue { type("string", description) }
    private static func number(_ description: String? = nil) -> JSONValue { type("number", description) }
    private static func boolean(_ description: String? = nil) -> JSONValue { type("boolean", description) }
    private static var seconds: JSONValue { ["type": ["number", "string"]] }
    private static var ids: JSONValue { list(string()) }
    private static var project: JSONValue { string() }
    private static func choice(_ values: [String]) -> JSONValue { ["enum": .array(values.map(JSONValue.string))] }
    private static func list(_ items: JSONValue, _ description: String? = nil) -> JSONValue {
        .object([.init("type", "array"), .init("items", items)] + (description.map { [.init("description", .string($0))] } ?? []))
    }
}
