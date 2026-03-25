const std = @import("std");

/// A generic CLI argument parser.
///
/// Parses command-line arguments identified by `-` or `--` flags.
/// Flags can optionally receive a value (the next non-flag argument).
/// Flags without a value are stored with "true".
///
/// Usage:
/// ```zig
/// const parser = try ArgumentParser.init(args, allocator);
/// defer parser.deinit();
///
/// if (parser.has("verbose")) { ... }
/// if (parser.get("file")) |path| { ... }
/// ```
pub const ArgumentParser = struct {
    map: std.StringHashMap([]const u8),

    /// `args` should be the full argv slice (args[0] is the executable name and is skipped).
    pub fn init(args: []const [:0]const u8, allocator: std.mem.Allocator) !ArgumentParser {
        var map = std.StringHashMap([]const u8).init(allocator);

        var i: usize = 1;
        while (i < args.len) {
            const arg: []const u8 = args[i];

            if (parseFlagName(arg)) |flag_name| {
                // Check if next arg exists and is NOT a flag (i.e. it's a value)
                if (i + 1 < args.len) {
                    const next: []const u8 = args[i + 1];
                    if (!isFlag(next)) {
                        try map.put(flag_name, next);
                        i += 2;
                        continue;
                    }
                }
                // Flag without value
                try map.put(flag_name, "true");
                i += 1;
            } else {
                // Positional argument (not a flag) — skip
                i += 1;
            }
        }

        return .{ .map = map };
    }

    /// Check if a flag was provided.
    pub fn has(self: ArgumentParser, key: []const u8) bool {
        return self.map.contains(key);
    }

    /// Get the value of a flag, or null if the flag was not provided.
    pub fn get(self: ArgumentParser, key: []const u8) ?[]const u8 {
        return self.map.get(key);
    }

    /// Returns the number of parsed flags.
    pub fn count(self: ArgumentParser) u32 {
        return self.map.count();
    }

    /// Iterate over all parsed flag entries.
    pub fn iterator(self: *const ArgumentParser) std.StringHashMap([]const u8).Iterator {
        return self.map.iterator();
    }

    pub fn deinit(self: *ArgumentParser) void {
        self.map.deinit();
    }

    // — Internal helpers —

    /// Extract the flag name from an argument, stripping `-` or `--` prefix.
    /// Returns null if the argument is not a flag.
    fn parseFlagName(arg: []const u8) ?[]const u8 {
        if (arg.len >= 2 and arg[0] == '-' and arg[1] == '-') {
            return if (arg.len > 2) arg[2..] else null;
        }
        if (arg.len >= 2 and arg[0] == '-' and arg[1] != '-') {
            return arg[1..];
        }
        return null;
    }

    /// Returns true if an argument looks like a flag (starts with `-`).
    fn isFlag(arg: []const u8) bool {
        return arg.len >= 1 and arg[0] == '-';
    }
};

