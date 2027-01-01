--[[
Retention: keeps the viewed-image cache from growing forever.

Full-size images run to megabytes each on a device that never cleans up
after us. Past the cap the files least recently viewed go first; viewing an
image touches its file, so modification time is the order.
--]]

local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local retention = {}

local function files_newest_first(dir)
    local files = {}
    for entry in lfs.dir(dir) do
        local path = dir .. "/" .. entry
        if lfs.attributes(path, "mode") == "file" then
            files[#files + 1] = {
                path = path,
                size = lfs.attributes(path, "size") or 0,
                mtime = lfs.attributes(path, "modification") or 0,
            }
        end
    end
    table.sort(files, function(a, b) return a.mtime > b.mtime end)
    return files
end

--- Delete the oldest files in dir until the rest fit in max_bytes. keep, a
--- path about to be used, always stays and counts first. Returns the
--- number deleted.
function retention.enforce(dir, max_bytes, keep)
    if lfs.attributes(dir, "mode") ~= "directory" then return 0 end

    local total = keep and lfs.attributes(keep, "size") or 0
    local deleted = 0
    for _, file in ipairs(files_newest_first(dir)) do
        if file.path ~= keep then
            total = total + file.size
            if total > max_bytes then
                if os.remove(file.path) then
                    deleted = deleted + 1
                else
                    logger.warn("saforums: retention could not remove", file.path)
                end
            end
        end
    end
    return deleted
end

return retention
