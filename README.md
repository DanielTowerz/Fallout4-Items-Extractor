# Fallout 4 Items Extractor

Fallout 4 Items Extractor is a command-line tool written in Zig designed to parse and extract data from Fallout 4 game files. The purpose of this tool is to read the master files (Fallout4.esm) and the interface archive (Fallout4 - Interface.ba2) to retrieve information about various in-game items and their localized display names.
This tool retrieves about 7k diverse items.
## Features

This tool parses the main master file to identify specific item records such as weapons, armor, ammunition, and other designated types defined in an internal whitelist. It reads compressed and uncompressed records, extracting the form identifier, editor identifier, and signature of each recognized item.

To provide human-readable names, the tool accesses the main interface archive of the game. It extracts the localized string dictionaries buried inside the general archive format, mapping string identifiers to their actual localized text based on the specified language.

Finally, the tool outputs the aggregated data in two ways. It prints the extracted items directly to the standard output and generates a structured JSON file named items.json in the current working directory, presenting the signature, form identifier, full name, and editor identifier for each item.
e.g:
```json
[
  {
    "signature": "ARMO",
    "form_id": "00249854",
    "full_name": "X-01 Torso",
    "editor_id": "Armor_Power_X01_Torso_Danse"
  },
  ...
```

## Requirements

You need the Zig compiler to build this project from source. This project was written using a recent version of Zig, specifically version 0.16 or newer. You also need a valid Fallout 4 installation containing the main master file and the interface archive.

## Building the Project

You can compile the project using the standard Zig build system. Open a terminal in the project directory and run the typical build command. 

```bash
zig build
```

This command will create the executable inside the zig-out directory. If you want to optimize the executable for a release environment, you can append the release optimization flag to the build command.

```bash
zig build -Doptimize=ReleaseFast
```

## Usage

The executable requires a few command-line arguments to function correctly. You must specify the language code and the game installation directory. The language code must comply with the two-character ISO 639-1 standard, such as en or es. This code is used to locate the correct localized strings file inside the game's interface archive.

You can run the application directly through the Zig build system using the run step and passing the required arguments.

```bash
zig build run -- --lang en --dir "/path/to/Fallout 4/Data"
```

Alternatively, if you have already compiled the project, you can invoke the executable directly from the output directory.

```bash
./zig-out/bin/Fallout4ItemsExtractor --lang en --dir "/path/to/Fallout 4/Data"
```

If the arguments are valid and the files are gracefully located, the program will process the data, print the results to the terminal, and save the resulting JSON file in the same directory where the command was executed.

## Architecture and Source Code

The project is divided into several modules located in the source directory. The main application logic resides in the main module, which orchestrates the file reading, record parsing, and data serialization. The fullname extractor module handles the parsing of the Bethesda Archive 2 format, seeking the correct localized strings file and extracting the text identifiers.

The arguments module provides a custom command-line interface parser to handle flags and their values. The files module contains input and output utilities to safely open, read, and write files using the Zig standard library. Lastly, the whitelist module defines which specific record signatures the tool should extract from the main master file.

## License

This project is licensed under the MIT License. See the LICENSE file for more details.
