const std = @import("std");
const Io = std.Io;
const zlib = std.compress.zlib;
const File = @import("files.zig");
const whitelist_signatures = @import("whitelist.zig").whitelist_signatures;
const FullnameExtractor = @import("fullname_extractor.zig");
const ArgumentParser = @import("arguments.zig").ArgumentParser;

const ESM_FILE_NAME = "Fallout4.esm";

// const print_only_signature = false;
const print_only_signature = true;

// const inspect_compressed = true;
const inspect_compressed = false;


const ItemStructi = struct{
    name: []const u8,
    edid: []const u8,
};

// Record Header (24 bytes)
const RecordHeader = extern struct {
    signature: [4]u8,
    data_size: u32,
    flags: u32,
    form_id: u32,
    vc_info: u32,
    record_version: u16,
    unknown: u16,
};

//Subregister header (6 bytes)
const SubRecordHeader = extern struct {
    signature: [4]u8,
    size: u16,
};

const Item = struct {
    signature: []const u8,
    form_id:   []const u8,
    full_name: []const u8,
    editor_id: []const u8,
};


pub fn main(init: std.process.Init) !void {
    const arena: std.mem.Allocator = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);

    const aparser = try ArgumentParser.init(args, arena);
    // defer parser.deinit();

    var stdout_buffer: [1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const stdout_writer = &stdout_file_writer.interface;

    const lang = aparser.get("lang") orelse "en";
    const game_dir = aparser.get("dir") orelse {
        try stdout_writer.print("You must provide the path of the game installation dir\n", .{}); 
        // Print usage:
        try stdout_writer.print("Usage: {s} --lang <value> --dir <value>\n", .{args[0]});
        try stdout_writer.flush();
        return;
    };
    const ESM_FILEPATH = try std.fmt.allocPrint(arena, "{s}/{s}", .{game_dir, ESM_FILE_NAME});

    // lang must be two chars ISO 639-1 like 'en', 'es', and so on...
    if (lang.len != 2){
        try stdout_writer.print("'--lang <value>' must be ISO 639-1 compliant.\n", .{}); 
        try stdout_writer.flush();
        return;
    }

    // Extract fullnames
    const names: std.AutoHashMap(u32, []const u8) =
        FullnameExtractor.extractNames(arena, io, stdout_writer, lang[0..2], game_dir) catch |err| {
        // switch (err) {
            // error.FileNotFound => {
            try stdout_writer.print("'{s}': {s}\n", .{game_dir, @errorName(err)});
            try stdout_file_writer.flush(); 
        //     },
        //     else => {},
        // }
        return;
    };

    
    // Just an utility for getting a *Io.Reader
    const file_reader = File.openForReading(arena, io, ESM_FILEPATH) catch |err| {
        try stdout_writer.print("Error opening '{s}': {s}\n", .{ESM_FILEPATH, @errorName(err)});
        try stdout_file_writer.flush(); 
        return;
    };

    var reader = file_reader.getReader();
    defer file_reader.deinit(io);

    var items_list: std.ArrayList(Item) = .empty;

    //{
    //    "signature": {
    //       form_id: <-- 000XXXXX
    //       {
    //          "full_name": "value",
    //          "editor_id": "value",
    //        },
    //     ...  

    // OR
    
    //[
    //   {
    //       "signature": "value",
    //       "form_id": "value",
    //       "full_name": "value",
    //       "editor_id": "value",
    //   },   
    //     ...  

    // So the map will be:
    // ?? ??

    var i: usize = 0;
    while (true) : (i += 1)  {

        // Take the first 24 bytes to populate our struct
        const header: RecordHeader =
            @bitCast((reader.takeArray(@sizeOf(RecordHeader)) catch |err| {
                if (err == error.EndOfStream) break;
                return err;
            }).*);

        if (std.mem.eql(u8, &header.signature, "GRUP")) {
            // GRUP doesn't have payload, so just skippit as is.
            continue;

        } else if (!isWantedItem(header.signature)) {
            // We need WEAP, ARMO, etc...
            try reader.discardAll(header.data_size);
            continue;
        }

        if(print_only_signature){
            // std.debug.print("{s}\n", .{header.signature});
        }

        const payload = try arena.alloc(u8, header.data_size);
        try reader.readSliceAll(payload); 

        var final_data: []const u8 = undefined;

        const is_compressed = (header.flags & 0x00040000) != 0;

        if (is_compressed) {
            if (! inspect_compressed) {
                // No need for discardAll.
                continue;
            }
            final_data = try decompress(arena, payload); 
        } else {
            final_data = payload;
        }

        try parseSubRecords(arena, final_data, header, names, stdout_writer, &items_list);
    }

    // var created_file = try Io.Dir.createFileAbsolute(io, OUTPU_JSON_PATH , .{});
    var created_file = try Io.Dir.cwd().createFile(io, "items.json", .{});
    defer created_file.close(io);
    const wbuffer = try arena.alloc(u8, 4096);
    var writer = created_file.writer(io, wbuffer);
    try std.json.Stringify.value(items_list.items, .{.whitespace = .indent_2}, &writer.interface);
    // Don't forget to flush!!
    try writer.flush();

    if (!print_only_signature) {
        for (items_list.items) |item| {
            try stdout_writer.print("{s} {s} {s} {s}\n",
                .{item.signature, item.editor_id, item.form_id, item.full_name});
        }
    }

    try stdout_writer.flush();
}


fn isWantedItem(sig: [4]u8) bool {
    for (whitelist_signatures) |wanted_sig| {
        if (std.mem.eql(u8, &sig, &wanted_sig)) return true;
    }
    return false;
}


fn parseSubRecords(
    allocator: std.mem.Allocator,
    data: []const u8, 
    header: RecordHeader,
    names: std.AutoHashMap(u32, []const u8), 
    stdout_writer: anytype,
    items_list: *std.ArrayList(Item),
) !void {

    var pos: usize = 0;

    var found_real_name: ?[]const u8 = null;
    var found_edid: ?[]const u8 = null;
    var found_string_id: ?u32 = null; 

    while (pos < data.len) {
        const remaining = data.len - pos;
        if (remaining < @sizeOf(SubRecordHeader)) break;

        const sub_header: SubRecordHeader = @bitCast(data[pos..][0..@sizeOf(SubRecordHeader)].*);
        pos += @sizeOf(SubRecordHeader);

        const payload_size = @min(@as(usize, sub_header.size), data.len - pos);
        const payload = data[pos .. pos + payload_size];
        pos += payload_size;

        if (std.mem.eql(u8, &sub_header.signature, "FULL") and payload_size == 4) {
            const string_id = std.mem.readInt(u32, payload[0..4], .little);
            found_string_id = string_id;
            
            if (names.get(string_id)) |real_name| {
                found_real_name = real_name; 
            }
        } else if (std.mem.eql(u8, &sub_header.signature, "EDID")) {
            const raw_edid = payload;
            const clean_edid = if (raw_edid.len > 0 and raw_edid[raw_edid.len - 1] == 0)
                raw_edid[0 .. raw_edid.len - 1]
            else
                raw_edid;
                
            found_edid = try allocator.dupe(u8, clean_edid);
        }
    }

    if (isWantedItem(header.signature)) {

        if (found_real_name != null) {
            // counts.matched_names += 1;
        }

        const final_name = found_real_name orelse "NO_NAME";
        const final_edid = found_edid orelse "NO_EDID";

        if (!print_only_signature) {
            try stdout_writer.print("[{s}] FORM_ID: {X:0>8} | EDITOR_ID: {s} | DISPLAY_NAME: {s}\n", .{ 
                header.signature, 
                header.form_id,
                // s_id,
                final_edid,
                final_name
            });
        }

        const final_form_id = try std.fmt.allocPrint(allocator, "{X:0>8}", .{header.form_id});
        try items_list.append(allocator, .{
            .signature = try allocator.dupe(u8, &header.signature),
            .form_id = try allocator.dupe(u8, final_form_id),
            .full_name = final_name,
            .editor_id = final_edid,
        });
    }
}

fn decompress(
    allocator: std.mem.Allocator,
    payload: []const u8,
) ![]const u8 {

    const uncompressed_size = std.mem.readInt(u32, payload[0..4], .little);
    const compressed_content = payload[4..];
    const decomp_buffer = try allocator.alloc(u8, uncompressed_size);
    const flate_buffer = try allocator.alloc(u8, std.compress.flate.max_window_len);

    var source: std.Io.Reader = .fixed(compressed_content);

    var decompressor = std.compress.flate.Decompress.init(
        &source,
        .zlib,       // <-- Container: zlib = deflate + header 78 9C + Adler-32
        flate_buffer,
    );

    try decompressor.reader.readSliceAll(decomp_buffer);

    return decomp_buffer;
}
