require("formats.editor").define{
    id = "nrbf",
    codec = require("formats.nrbf"),
    missing = "No file in this save was written by .NET BinaryFormatter.",
    note = "Objects are shown by class name. Numbers and text are rewritten in place.",
}
