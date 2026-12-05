require("formats.editor").define{
    id = "protobuf",
    codec = require("formats.protobuf"),
    missing = "No file in this save parses as a protobuf message.",
    note = "Without the game's schema, fields are shown by number. A fixed 32-bit field that reads as a normal "
        .. "number is shown as a float; its integer reading is in the help line.",
}
