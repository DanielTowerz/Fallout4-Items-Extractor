const std = @import("std");
const Io = std.Io;

pub const OwnedReader = struct {
    file: Io.File,
    buffer: []u8,
    allocator: std.mem.Allocator,
    
    concrete_reader: Io.File.Reader, 

    pub fn deinit(self: *OwnedReader, io: Io) void {
        const allocator = self.allocator;
        self.file.close(io);
        allocator.free(self.buffer);
        allocator.destroy(self);
    }

    pub fn getReader(self: *OwnedReader) *Io.Reader {
        return &self.concrete_reader.interface;
    }
};

pub fn openForReading(allocator: std.mem.Allocator, io: Io, path: []const u8) !*OwnedReader {
    var file = try Io.Dir.cwd().openFile(io, path, .{ .mode = .read_only });
    errdefer file.close(io);

    const stat = try file.stat(io);
    const buffer = try allocator.alloc(u8, stat.size);
    errdefer allocator.free(buffer);

    const self = try allocator.create(OwnedReader);
    errdefer allocator.destroy(self);

    self.* = .{
        .file = file,
        .buffer = buffer,
        .allocator = allocator,
        .concrete_reader = file.reader(io, buffer),
    };

    return self;
}

/// Read a file into a regular buffer.
pub fn getBuffer(allocator: std.mem.Allocator, path: []const u8, io: Io,) ![]u8 {
    var file = try Io.Dir.cwd().openFile(io, path, .{ .mode = .read_only });
    defer file.close(io);

    const stat = try file.stat(io);
    const file_size = stat.size;
    const buffer = try allocator.alloc(u8, file_size);
    const bytes_read = try file.readPositionalAll(io, buffer, 0);

    if (bytes_read != file_size) {
        return error.UnexpectedEndOfFile;
    }

    return buffer;
}

/// Read a file into a sentinel-terminated ([:0]const u8) buffer.
pub fn getBufferWithSentinel(allocator: std.mem.Allocator, path: []const u8, io: Io,) ![]u8 {
    var file = try Io.Dir.cwd().openFile(io, path, .{ .mode = .read_only });
    defer file.close(io);

    const stat = try file.stat(io);
    const file_size = stat.size;
    const buffer = try allocator.allocSentinel(u8, file_size, 0);
    const bytes_read = try file.readPositionalAll(io, buffer[0..file_size], 0);

    if (bytes_read != file_size) {
        return error.UnexpectedEndOfFile;
    }

    return buffer;
}

pub fn writeLine(
    io: Io,
    absolute_path: []const u8,
    line: []const u8,
) !void {
    var file = try Io.Dir.createFileAbsolute(io, absolute_path, .{});
    defer file.close(io);

    try file.writeStreamingAll(io, line);
    try file.writeStreamingAll(io, "\n");
    std.debug.print("{s}\n", .{line});
}

pub fn appendLine(
    _: std.mem.Allocator,
    io: Io,
    absolute_path: []const u8,
    line: []const u8,
) !void {
    var file = try Io.Dir.openFileAbsolute(io, absolute_path, .{ .mode = .write_only });
    defer file.close(io);

    const stat = try file.stat(io);
    const end_offset = stat.size;

    try file.writePositionalAll(io, line, end_offset);
    try file.writePositionalAll(io, "\n", end_offset + line.len);
    std.debug.print("{s}\n", .{line});
}
