require("formats.editor").define{
    id = "msgpack",
    codec = require("formats.msgpack"),
    missing = "No file in this save is MessagePack data.",
    note = "Extension values (such as LZ4 blocks) are read-only.",
}
