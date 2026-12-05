require("formats.editor").define{
    id = "pickle",
    codec = require("formats.pickle"),
    -- Binary pickles start with the PROTO opcode and end with STOP.
    accept = function(_, file)
        return file:size() >= 3 and file:u8(0) == 0x80 and file:u8(file:size() - 1) == 0x2E
    end,
    missing = "No file in this save is a Python pickle.",
    note = "Read without running code. Objects are listed by class name.",
}
