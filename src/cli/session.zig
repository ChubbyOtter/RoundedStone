const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;
const global = @import("../global.zig");
const Action = @import("ghostty.zig").Action;

const log = std.log.scoped(.session);

pub const Options = struct {};

const usage =
    \\Usage: ghostty +session <command> [--id=<session-id>] [--json]
    \\
    \\Commands:
    \\  whoami            Show the session (split) this command runs in.
    \\  list              List every session in every window.
    \\  set-tag <text>    Set the session's tag text ("" clears it).
    \\  set-color <color> Set the session's tag color ("default" clears it).
    \\  clear             Clear the session's tag text and tag color.
    \\
    \\Colors: red, orange, yellow, green, mint, teal, cyan, blue, indigo,
    \\purple, pink, or a hex color like #FF8800.
    \\
;

/// RoundedStone (macOS only). Inspect and tag the current terminal session
/// (split). Meant to be called by agents running inside a split.
///
/// Every split gets a unique session ID when it is created, exported to its
/// processes as the `ROUNDEDSTONE_SESSION_ID` environment variable. This ID is
/// the same as the AppleScript `terminal` id. The full path of this CLI is
/// exported as `ROUNDEDSTONE_CLI`, since `ghostty` may not be on `PATH`:
///
///     "$ROUNDEDSTONE_CLI" +session whoami
///
/// Commands:
///
///   * `whoami`: Show the session ID, window, tab, and split position of the
///     session this command runs in. This is the default command.
///
///   * `list`: List every session in every window.
///
///   * `set-tag <text>`: Set the tag text shown in the session's tile label
///     in place of the title. An empty string clears it. The text can't start
///     with `+`, and can't be `--version` (both are taken by Ghostty's own
///     argument handling).
///
///   * `set-color <color>`: Set the color of the session's tile label dot.
///     One of `red`, `orange`, `yellow`, `green`, `mint`, `teal`, `cyan`,
///     `blue`, `indigo`, `purple`, `pink`, or a hex color like `#FF8800`.
///     `default` clears it.
///
///   * `clear`: Clear the session's tag text and tag color.
///
/// Flags:
///
///   * `--id=<session-id>`: Act on this session instead of the one from
///     `ROUNDEDSTONE_SESSION_ID`.
///
///   * `--json`: Print `whoami` and `list` output as JSON.
///
///   * `--`: Treat every following argument as positional, e.g.
///     `set-tag -- --weird-text`.
///
/// This talks to the running app through its AppleScript interface, so it
/// requires `macos-applescript = true` (the default). Session IDs are local
/// to the machine, so this doesn't work over SSH.
pub fn run(alloc: Allocator) !u8 {
    var arena: std.heap.ArenaAllocator = .init(alloc);
    defer arena.deinit();
    const a = arena.allocator();

    // Streaming (not positional) writers: stdout and stderr are often the
    // same redirected file (`> out 2>&1`), and positional writes would
    // overwrite each other at offset 0.
    var stdout_buffer: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writerStreaming(global.io(), &stdout_buffer);
    const stdout = &stdout_writer.interface;
    var stderr_buffer: [1024]u8 = undefined;
    var stderr_writer = std.Io.File.stderr().writerStreaming(global.io(), &stderr_buffer);
    const stderr = &stderr_writer.interface;
    defer stdout.flush() catch {};
    defer stderr.flush() catch {};

    if (comptime !builtin.target.os.tag.isDarwin()) {
        try stderr.writeAll("+session is only supported by the RoundedStone macOS app.\n");
        return 1;
    }

    // Collect our arguments: everything after argv0 except the `+session`
    // action itself.
    var positional: std.ArrayList([]const u8) = .empty;
    var id_flag: ?[]const u8 = null;
    var json = false;
    {
        var iter = try std.process.Args.Iterator.initAllocator(global.args(), a);
        defer iter.deinit();
        _ = iter.next(); // argv0
        var action_seen = false;
        var flags_done = false;
        while (iter.next()) |arg| {
            if (!action_seen and std.mem.eql(u8, arg, "+session")) {
                action_seen = true;
                continue;
            }
            if (flags_done) {
                try positional.append(a, try a.dupe(u8, arg));
            } else if (std.mem.eql(u8, arg, "--")) {
                flags_done = true;
            } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
                return Action.help_error;
            } else if (std.mem.eql(u8, arg, "--json")) {
                json = true;
            } else if (std.mem.startsWith(u8, arg, "--id=")) {
                id_flag = try a.dupe(u8, arg["--id=".len..]);
            } else {
                try positional.append(a, try a.dupe(u8, arg));
            }
        }
    }

    const command: Command = if (positional.items.len == 0)
        .whoami
    else
        std.meta.stringToEnum(Command, positional.items[0]) orelse {
            try stderr.print("unknown command: {s}\n\n{s}", .{ positional.items[0], usage });
            return 1;
        };
    const rest = if (positional.items.len > 0) positional.items[1..] else positional.items;

    var env = try global.environMap();
    defer env.deinit();

    const bundle_id = env.get("ROUNDEDSTONE_BUNDLE_ID") orelse "com.roundedstone.terminal";
    if (!validBundleID(bundle_id)) {
        try stderr.print("invalid ROUNDEDSTONE_BUNDLE_ID: {s}\n", .{bundle_id});
        return 1;
    }

    const session_id: ?[]const u8 = id_flag orelse env.get("ROUNDEDSTONE_SESSION_ID");
    if (command != .list and session_id == null) {
        try stderr.writeAll(
            "no session: ROUNDEDSTONE_SESSION_ID is not set (not running inside a " ++
                "RoundedStone split?). Pass --id=<session-id> to pick one.\n",
        );
        return 1;
    }

    switch (command) {
        .whoami, .list => {
            const out = runScript(a, list_script, bundle_id, &.{}, stderr) catch return 1;
            const sessions = try parseSessions(a, out);

            if (command == .list) {
                if (json) {
                    try stdout.print("{f}\n", .{std.json.fmt(sessions, .{ .whitespace = .indent_2 })});
                } else {
                    for (sessions) |s| try printSession(stdout, s, session_id);
                }
                return 0;
            }

            for (sessions) |s| {
                if (!std.ascii.eqlIgnoreCase(s.id, session_id.?)) continue;
                if (json) {
                    try stdout.print("{f}\n", .{std.json.fmt(s, .{ .whitespace = .indent_2 })});
                } else {
                    try printSession(stdout, s, null);
                }
                return 0;
            }

            try stderr.print("no session with id {s}\n", .{session_id.?});
            return 1;
        },

        .@"set-tag" => {
            if (rest.len != 1) {
                try stderr.print("set-tag takes exactly one argument (quote multi-word text)\n\n{s}", .{usage});
                return 1;
            }
            _ = runScript(a, set_tag_script, bundle_id, &.{ session_id.?, rest[0] }, stderr) catch return 1;
            return 0;
        },

        .@"set-color" => {
            if (rest.len != 1) {
                try stderr.print("set-color takes exactly one argument\n\n{s}", .{usage});
                return 1;
            }
            _ = runScript(a, set_color_script, bundle_id, &.{ session_id.?, rest[0] }, stderr) catch return 1;
            return 0;
        },

        .clear => {
            _ = runScript(a, clear_script, bundle_id, &.{session_id.?}, stderr) catch return 1;
            return 0;
        },
    }
}

const Command = enum { whoami, list, @"set-tag", @"set-color", clear };

/// One split, as reported by the app. Field names are the JSON keys.
const Session = struct {
    id: []const u8,
    window: u32,
    window_id: []const u8,
    window_title: []const u8,
    tab: u32,
    tab_selected: bool,
    split: u32,
    split_focused: bool,
    title: []const u8,
    tag_text: []const u8,
    tag_color: []const u8,
    working_directory: []const u8,
};

const field_sep = 0x1F; // ASCII unit separator
const record_sep = 0x1E; // ASCII record separator

// The AppleScript sources below have `@BUNDLE_ID@` replaced with the target
// app's bundle ID so its terminology (`tag text`, etc.) resolves at compile
// time. All user-supplied values are passed as run handler arguments, never
// spliced into the source.

/// Emits one record per split: fields in `Session` order, separated by
/// `field_sep`, records terminated by `record_sep`. Windows are front to
/// back, so `window` 1 is the frontmost window.
const list_script =
    \\on run argv
    \\  set us to character id 31
    \\  set rs to character id 30
    \\  set out to ""
    \\  tell application id "@BUNDLE_ID@"
    \\    set wi to 0
    \\    repeat with w in windows
    \\      set wi to wi + 1
    \\      set ti to 0
    \\      repeat with t in tabs of w
    \\        set ti to ti + 1
    \\        set fid to ""
    \\        try
    \\          set fid to id of focused terminal of t
    \\        end try
    \\        set si to 0
    \\        repeat with s in terminals of t
    \\          set si to si + 1
    \\          set sid to id of s
    \\          set out to out & sid & us & wi & us & (id of w) & us & (name of w) & us & ti & us & (selected of t) & us & si & us & (sid is fid) & us & (name of s) & us & (tag text of s) & us & (tag color of s) & us & (working directory of s) & rs
    \\        end repeat
    \\      end repeat
    \\    end repeat
    \\  end tell
    \\  return out
    \\end run
;

const set_tag_script =
    \\on run argv
    \\  tell application id "@BUNDLE_ID@"
    \\    set tag text of terminal id (item 1 of argv) to (item 2 of argv)
    \\  end tell
    \\  return ""
    \\end run
;

const set_color_script =
    \\on run argv
    \\  tell application id "@BUNDLE_ID@"
    \\    set tag color of terminal id (item 1 of argv) to (item 2 of argv)
    \\  end tell
    \\  return ""
    \\end run
;

const clear_script =
    \\on run argv
    \\  tell application id "@BUNDLE_ID@"
    \\    set s to terminal id (item 1 of argv)
    \\    set tag text of s to ""
    \\    set tag color of s to ""
    \\  end tell
    \\  return ""
    \\end run
;

/// Bundle IDs are spliced into AppleScript source, so only allow the
/// characters a bundle ID can contain.
fn validBundleID(id: []const u8) bool {
    if (id.len == 0) return false;
    for (id) |c| switch (c) {
        'a'...'z', 'A'...'Z', '0'...'9', '.', '-' => {},
        else => return false,
    };
    return true;
}

/// Runs an AppleScript via osascript and returns its stdout. On failure,
/// prints osascript's error to `stderr` and returns an error.
fn runScript(
    alloc: Allocator,
    comptime template: []const u8,
    bundle_id: []const u8,
    script_args: []const []const u8,
    stderr: *std.Io.Writer,
) ![]const u8 {
    const source = try std.mem.replaceOwned(u8, alloc, template, "@BUNDLE_ID@", bundle_id);

    var argv: std.ArrayList([]const u8) = .empty;
    try argv.appendSlice(alloc, &.{ "/usr/bin/osascript", "-e", source, "--" });
    try argv.appendSlice(alloc, script_args);

    const result = std.process.run(alloc, global.io(), .{ .argv = argv.items }) catch |err| {
        try stderr.print("failed to run osascript: {}\n", .{err});
        return error.ScriptFailed;
    };

    const ok = switch (result.term) {
        .exited => |code| code == 0,
        else => false,
    };
    if (!ok) {
        try stderr.print("{s}", .{friendlyError(result.stderr)});
        if (result.stderr.len == 0 or result.stderr[result.stderr.len - 1] != '\n')
            try stderr.writeAll("\n");
        return error.ScriptFailed;
    }

    return result.stdout;
}

/// osascript errors look like `0:123: execution error: <message> (-1728)`.
/// Strip the prefix, and replace the generic "can't get terminal id" error
/// with something clearer.
fn friendlyError(raw: []const u8) []const u8 {
    if (std.mem.indexOf(u8, raw, "(-1728)") != null) return "no session with that id\n";
    if (std.mem.indexOf(u8, raw, "(-600)") != null) return "RoundedStone is not running\n";
    var msg = raw;
    const marker = "execution error: ";
    if (std.mem.indexOf(u8, msg, marker)) |i| msg = msg[i + marker.len ..];
    // Errors raised by the app read "<App> got an error: <message>".
    const app_marker = " got an error: ";
    if (std.mem.indexOf(u8, msg, app_marker)) |i| msg = msg[i + app_marker.len ..];
    return msg;
}

fn parseSessions(alloc: Allocator, out: []const u8) ![]Session {
    var list: std.ArrayList(Session) = .empty;
    var records = std.mem.splitScalar(u8, out, record_sep);
    while (records.next()) |raw| {
        const record = std.mem.trim(u8, raw, " \r\n");
        if (record.len == 0) continue;

        var fields: [12][]const u8 = undefined;
        var it = std.mem.splitScalar(u8, record, field_sep);
        var n: usize = 0;
        while (it.next()) |f| : (n += 1) {
            if (n >= fields.len) break;
            fields[n] = f;
        }
        if (n != fields.len) {
            log.warn("unexpected session record with {} fields", .{n});
            continue;
        }

        try list.append(alloc, .{
            .id = fields[0],
            .window = std.fmt.parseInt(u32, fields[1], 10) catch 0,
            .window_id = fields[2],
            .window_title = fields[3],
            .tab = std.fmt.parseInt(u32, fields[4], 10) catch 0,
            .tab_selected = std.mem.eql(u8, fields[5], "true"),
            .split = std.fmt.parseInt(u32, fields[6], 10) catch 0,
            .split_focused = std.mem.eql(u8, fields[7], "true"),
            .title = fields[8],
            .tag_text = fields[9],
            .tag_color = fields[10],
            .working_directory = fields[11],
        });
    }
    return list.items;
}

fn printSession(w: *std.Io.Writer, s: Session, current: ?[]const u8) !void {
    const marker = if (current) |c|
        (if (std.ascii.eqlIgnoreCase(s.id, c)) "* " else "  ")
    else
        "";
    try w.print("{s}{s}  window {d} tab {d} split {d}{s}\n", .{
        marker,
        s.id,
        s.window,
        s.tab,
        s.split,
        if (s.split_focused and s.tab_selected) " (focused)" else "",
    });
    const indent = if (current != null) "    " else "  ";
    try w.print("{s}title: {s}\n", .{ indent, s.title });
    try w.print("{s}tag:   {s}\n", .{ indent, if (s.tag_text.len > 0) s.tag_text else "(none)" });
    try w.print("{s}color: {s}\n", .{ indent, if (s.tag_color.len > 0) s.tag_color else "(default)" });
    try w.print("{s}cwd:   {s}\n", .{ indent, s.working_directory });
}

test "parseSessions" {
    const testing = std.testing;
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const out = "A\x1f1\x1fW1\x1fwin\x1f2\x1ftrue\x1f3\x1ffalse\x1fzsh\x1fbuild\x1fred\x1f/tmp\x1e" ++
        "B\x1f1\x1fW1\x1fwin\x1f2\x1ftrue\x1f4\x1ftrue\x1fvim\x1f\x1f\x1f/\x1e\n";
    const sessions = try parseSessions(arena.allocator(), out);
    try testing.expectEqual(@as(usize, 2), sessions.len);
    try testing.expectEqualStrings("A", sessions[0].id);
    try testing.expectEqual(@as(u32, 2), sessions[0].tab);
    try testing.expectEqual(@as(u32, 3), sessions[0].split);
    try testing.expect(!sessions[0].split_focused);
    try testing.expectEqualStrings("build", sessions[0].tag_text);
    try testing.expectEqualStrings("red", sessions[0].tag_color);
    try testing.expect(sessions[1].split_focused);
    try testing.expectEqualStrings("", sessions[1].tag_text);
    try testing.expectEqualStrings("/", sessions[1].working_directory);
}

test "validBundleID" {
    const testing = std.testing;
    try testing.expect(validBundleID("com.roundedstone.terminal.debug"));
    try testing.expect(!validBundleID(""));
    try testing.expect(!validBundleID("com.x\" to do shell script \"rm"));
}

test "friendlyError" {
    const testing = std.testing;
    try testing.expectEqualStrings(
        "no session with that id\n",
        friendlyError("0:93: execution error: Can’t get terminal id \"X\". (-1728)\n"),
    );
    try testing.expectEqualStrings(
        "Invalid tag color. (-1700)\n",
        friendlyError("0:93: execution error: Invalid tag color. (-1700)\n"),
    );
    try testing.expectEqualStrings(
        "Invalid tag color. (-1700)\n",
        friendlyError("0:93: execution error: RoundedStone got an error: Invalid tag color. (-1700)\n"),
    );
}
