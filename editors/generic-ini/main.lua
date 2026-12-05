local ini = require("formats.ini")

local TEXT_EXTENSIONS = { ini = true, cfg = true, sav = true, txt = true, dat = true, save = true, conf = true }

require("formats.editor").define{
    id = "ini",
    codec = ini,
    max_size = 4 * 1024 * 1024,
    -- Files named like text config, or with no extension; the content check decides.
    accept = function(name)
        local extension = name:match("%.([^./]+)$")
        return not extension or TEXT_EXTENSIONS[extension:lower()]
    end,
    missing = "No file in this save is INI text (key = value).",
    note = "Comments, order and spacing stay as they are; only the values you change are rewritten.",
}
