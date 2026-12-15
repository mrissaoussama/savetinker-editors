-- Easy Save 3 (Unity): JSON text, optionally gzipped and AES encrypted with a password.
local es3 = require("st.es3")
local tree = require("jsontree.tree")

local MAX_SIZE = 8 * 1024 * 1024
local DEFAULT_PASSWORD = "password"

-- Decoded text per file, reused until the file's revision or the password changes.
local cache = {}

local function open(file, password)
    local key, revision = file:name(), file:revision()
    local hit = cache[key]
    if hit and hit.revision == revision and hit.password == password then return hit.info, hit.reason end
    local info, reason = es3.open(file:content(), password)
    if info and not tree.scan.parse(info.text) then info, reason = nil, "not an Easy Save 3 file" end
    cache[key] = { revision = revision, password = password, info = info, reason = reason }
    return info, reason
end

local function candidates(save)
    local found = {}
    for _, name in ipairs(save:files()) do
        local file = save:file(name)
        if file:size() > 0 and file:size() <= MAX_SIZE then
            local raw = file:content()
            -- Plain JSON belongs to the JSON editor unless the name says Easy Save.
            local named = name:lower():match("%.es3$") ~= nil
            if named or (es3.encrypted(raw) and open(file, DEFAULT_PASSWORD)) or (raw:sub(1, 2) == "\31\139" and open(file, nil)) then
                found[#found + 1] = name
            end
        end
    end
    return found
end

function detect(save)
    if #candidates(save) == 0 then return false, "No Easy Save 3 file (.es3) in this save." end
    return true
end

-- One document per file, for the last password only: each typed password would otherwise add one.
local docs = {}
local function document(file, password)
    local key = file:name()
    local hit = docs[key]
    if hit and hit.password == password then return hit.doc end
    local doc = tree.document({
        text = function()
            local info = open(file, password)
            return info and info.text or ""
        end,
        replace = function(start, stop, piece)
            local info = assert(open(file, password))
            local text = info.text:sub(1, start - 1) .. piece .. info.text:sub(stop + 1)
            file:setContent(es3.encode(text, info.encrypted and password or nil, { gzip = info.gzip }))
        end,
    })
    docs[key] = { password = password, doc = doc }
    return doc
end

function build(ui, save)
    for _, name in ipairs(candidates(save)) do
        local file = save:file(name)
        local password = ui:state("password:" .. name, DEFAULT_PASSWORD)
        ui:page({ title = name, key = name }, function(page)
            local encrypted = es3.encrypted(file:content())
            if encrypted then
                page:text{ label = "Password", key = "password", bind = password, max_length = 128,
                           help = "Each game sets its own Easy Save password; \"password\" is the default." }
            end
            local info, reason = open(file, password:get())
            if not info then
                page:warning(reason == "wrong password" and "This file is encrypted with another password. Enter the game's password above."
                             or ("Cannot read this file: " .. tostring(reason)))
                return
            end
            page:note((info.encrypted and "Encrypted" or "Not encrypted") .. ", " .. (info.gzip and "compressed" or "not compressed")
                      .. ". Changes are written back the same way.")
            document(file, password:get()):fill(page)
        end)
    end
end
