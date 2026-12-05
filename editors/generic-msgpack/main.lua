require("formats.editor").define{
    id = "msgpack",
    codec = require("formats.msgpack"),
    missing = "No file in this save is MessagePack data.",
    note = "Values are rewritten in place. Extension values (such as LZ4 blocks) are shown but not edited.",
}
