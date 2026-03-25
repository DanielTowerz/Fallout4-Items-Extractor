const std = @import("std");
const Io = std.Io;


const FULLNAMES_LANG_PLACEHOLDER =  "strings\\fallout4_<lang>.strings";
const BA2_FILE_NAME = "Fallout4 - Interface.ba2";

// Strct must be exactly 36 bytes.
comptime {
    std.debug.assert(@sizeOf(BA2FileEntry) == 36);
}

comptime {
    std.debug.assert(@sizeOf(StringsHeader) == 8);
    std.debug.assert(@sizeOf(StringEntry) == 8);
}

pub const StringsHeader = extern struct {
    num_strings: u32,
    data_size: u32,
};

pub const StringEntry = extern struct {
    id: u32,
    offset: u32,
};

// Header of the BA2 file (24 bytes)
pub const BA2Header = extern struct {
    signature: [4]u8,        // "BTDX" Always
    version: u32,            
    format: [4]u8,           // "GNRL" (General), "DX10" (Textures), "GNMF"
    num_files: u32,          
    name_table_offset: u64,  // Offset absoluto from file's beggining
};

// Entry of General format (GNRL) file (36 bytes por archivo)
pub const BA2FileEntry = extern struct {
    name_hash: u32,          // Hash of file name (like "fallout4_es.strings")
    ext: [4]u8,              // Extension
    dir_hash: u32,           // Directory Hash ("strings")
    flags: u32,              // Compresion/Sate flag
    // u64 to conform 4 bytes align.
    // 36 % 4 == 0, so Zig avoids padding.
    offset: u64 align(4),
    packed_size: u32,        // Compresed size (0 if it is not compressed)
    unpacked_size: u32,
    align_bytes: u32,        // Alignment (normally is 0xBAADF00D like ms bad food)
};


pub fn extractNames(
    arena: std.mem.Allocator,
    io: Io,
    stdout_writer: *Io.Writer,
    lang: *const [2] u8,
    game_dir: []const u8,
) !std.AutoHashMap(u32, []const u8){

    var replacement_output: [27]u8 = undefined;
    _ = std.mem.replace(u8, FULLNAMES_LANG_PLACEHOLDER, "<lang>", lang, &replacement_output);
    const FULLNAMES_LANG = replacement_output[0..];

    const BA2_PATH = try std.fmt.allocPrint(arena, "{s}/{s}", .{game_dir, BA2_FILE_NAME});

    // Open and read file
    var file = try Io.Dir.cwd().openFile(io, BA2_PATH, .{ .mode = .read_only });
    defer file.close(io);
    const stat = try file.stat(io);
    const file_size = stat.size;
    
    const buffer = try arena.alloc(u8, file_size);
    var file_reader = file.reader(io, buffer);
    var reader = &file_reader.interface;


    // The id-name map
    var string_map = std.AutoHashMap(u32, []const u8).init(arena);


    //1. Header
    const header: BA2Header = @bitCast((reader.takeArray(@sizeOf(BA2Header)) catch |err| {
        // 24 bytes or it is corrupt
        try stdout_writer.print("Error reading the heading; corrupto file?: {}\n", .{err});
        try stdout_writer.flush();
        return err; 
    }).*);

    
    //2. Validation
    if (!std.mem.eql(u8, &header.signature, "BTDX") or 
        !std.mem.eql(u8, &header.format, "GNRL")) 
    {
        try stdout_writer.print("Error: This is not a general BA2 valid file.\n", .{});
        try stdout_writer.flush();
        return error.InvalidFormat;
    }

    // 3. We have readed 24bit already, so the entries table beggins here ta offset 24
    const entries = try arena.alloc(BA2FileEntry, header.num_files);
    var e: u32 = 0;

    while (e < header.num_files) : (e += 1) {
        entries[e] = @bitCast((try reader.takeArray(@sizeOf(BA2FileEntry))).*);        

        // Here we will be eventually compared the hashes (entry.dir_hash and Entry.name_hash)
        // to find "strings\fallout4_es.strings" without having to read strings.
        // It will be alot faster, I guess...

        // if (entry.packed_size > 0) {
            // Future logic for compressed payload (zlib)
        // }
    }


    //4. calculate current position and jump to the names table.
    const current_pos = @sizeOf(BA2Header) + (@sizeOf(BA2FileEntry) * header.num_files);
    
    if (header.name_table_offset > current_pos) {
        const bytes_to_skip = header.name_table_offset - current_pos;

        // Use the same method to advance stream
        try reader.discardAll(bytes_to_skip); 
    }


    // 5. Walk the table
    var n: u32 = 0;

    
    // Satatic buffer to avoid alloc in the loop 
    var path_buffer: [512]u8 = undefined; 

    while (n < header.num_files) : (n += 1) {

        // Bethesda keeps the string lengh in a u16 just before text
        const name_len:u16 = @bitCast((try reader.takeArray(@sizeOf(u16))).*);
        
        // Bethesda path names are "normaly" about 256 chars
        if (name_len > path_buffer.len) return error.PathTooLong;

        const name_slice = path_buffer[0..name_len];
        try reader.readSliceAll(name_slice);

        if (std.ascii.eqlIgnoreCase(name_slice, FULLNAMES_LANG)) {

            var entry: BA2FileEntry = entries[n];

            // Direct call to directa a libc / kernel, FIXME: Well this is pretty incompatible
            const size_to_read = if (entry.packed_size > 0) entry.packed_size else entry.unpacked_size;
            const string_data = try arena.alloc(u8, size_to_read);

            const bytes_read = std.c.pread(
                file.handle, 
                string_data.ptr, 
                string_data.len, 
                @intCast(entry.offset) // u64 to signature off_t (i64)
            );

            if (bytes_read < 0) {
                std.debug.print("OS reading error: {}\n", .{bytes_read});
                return error.OsReadFailed;
            }

            // Header: first 8 bytes
            const strings_header: StringsHeader = @bitCast(string_data[0..8].*);

            // Calculate memory borders
            const directory_start = @sizeOf(StringsHeader); // byte 8
            const directory_end = directory_start + (strings_header.num_strings * @sizeOf(StringEntry));

            // Direct mapping from a dir (iint) to a typed slice
            // @align ensures that the 8bytes offset is safe (for alignment)
            const entries_ptr: [*]align(1) const StringEntry = @ptrCast(string_data[directory_start..directory_end].ptr);
            const entries_slice = entries_ptr[0..strings_header.num_strings];

            //Isolate a HUGE block of pure text
            const text_block = string_data[directory_end..];

            // const extracted_text = std.mem.sliceTo(text_block[ultimate_target_entry.offset..], 0);

            // Reserve all the necessary capacity in a single system call.
            // This prevents blocking and re-hashing during the loop (at least I guess so :D).
            try string_map.ensureTotalCapacity(strings_header.num_strings);

            //  Populate dict
            for (entries_slice) |the_entry| {
                // Pure Zig magic, sliceTo advances from the offset until it finds the null byte (0).
                const text_slice = std.mem.sliceTo(text_block[the_entry.offset..], 0);
        
                // use the 'AssumeCapacity' variant because we already guarantee the space.
                // This to bypass internal size security checks.
                string_map.putAssumeCapacity(the_entry.id, text_slice);
            }

            return string_map;
        }
    }

    // Don'forget to Flush
    try stdout_writer.print("File not found in this container.\n", .{});
    try stdout_writer.flush();
    return error.not_found;
}
