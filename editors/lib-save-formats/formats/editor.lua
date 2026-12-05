-- Builds detect() and build() for an editor that shows every file a codec can read as a tree.
--
--   require("formats.editor").define{
--       codec = require("formats.msgpack"),
--       accept = function(name, file) return true end,   -- optional filter, before decoding
--       max_size = 8 * 1024 * 1024,                       -- larger files are skipped
--       missing = "No MessagePack file in this save.",
--       note = "text shown above each file",             -- optional
--       pages = function(page, model, root, name) end,    -- optional: extra rows above the tree
--   }
local treeview = require("formats.treeview")

local editor = {}

function editor.define(spec)
    local maxSize = spec.max_size or 8 * 1024 * 1024

    local function files(save)
        local found = {}
        for _, name in ipairs(save:files()) do
            local file = save:file(name)
            local size = file:size()
            if size > 0 and size <= maxSize and (not spec.accept or spec.accept(name, file)) then
                local model = treeview.model(file, spec.codec, spec.id)
                if model.root() then found[#found + 1] = { name = name, model = model } end
            end
        end
        return found
    end

    function detect(save)
        if #files(save) == 0 then return false, spec.missing end
        return true
    end

    function build(ui, save)
        for _, entry in ipairs(files(save)) do
            ui:page({ title = entry.name, key = entry.name }, function(page)
                local root, reason = entry.model.root()
                if not root then
                    page:warning(reason or "cannot read this file")
                    return
                end
                if spec.note then page:note(type(spec.note) == "function" and spec.note(root) or spec.note) end
                if spec.pages then spec.pages(page, entry.model, root, entry.name) end
                treeview.fill(page, entry.model, spec.path and spec.path(root) or {})
            end)
        end
    end

    return files
end

return editor
