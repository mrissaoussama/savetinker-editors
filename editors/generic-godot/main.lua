require("formats.editor").define{
    id = "godot",
    codec = require("formats.godot"),
    missing = "No file in this save holds Godot store_var data.",
    note = function(root) return (root.version or "Godot") .. " binary data. Values are rewritten in place." end,
}
