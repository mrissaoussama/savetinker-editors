require("formats.editor").define{
    id = "protobuf",
    codec = require("formats.protobuf"),
    missing = "No file in this save parses as a protobuf message.",
    note = "No schema: fields are listed by number. 32-bit fields that look like floats are shown as floats; "
        .. "the integer value is in the help line.",
}
