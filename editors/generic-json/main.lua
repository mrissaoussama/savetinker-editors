local tree = require("jsontree.tree")

local MAX_SIZE = 4 * 1024 * 1024

-- One document per file, kept between rebuilds so the text is parsed once per change.
local docs = {}
local function doc(file)
    local name = file:name()
    docs[name] = docs[name] or tree.file(file)
    return docs[name]
end

local function jsonFiles(save)
    local found = {}
    for _, name in ipairs(save:files()) do
        local file = save:file(name)
        if file:size() > 0 and file:size() <= MAX_SIZE and doc(file):root() then found[#found + 1] = name end
    end
    return found
end

function detect(save)
    if #jsonFiles(save) == 0 then return false, "No file in this save is plain JSON text." end
    return true
end

function build(ui, save)
    for _, name in ipairs(jsonFiles(save)) do
        local file = save:file(name)
        ui:page({ title = name, key = name }, function(page)
            page:note("Keys and formatting stay as they are; only the values you change are rewritten.")
            doc(file):fill(page)
        end)
    end
end
