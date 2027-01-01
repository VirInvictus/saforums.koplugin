--[[
Disk primitives for the plugin's binary caches (avatars, viewed images).

Cached files live forever, so a half-written one is a permanent defect: every
write lands in a sibling .tmp first and is renamed into place, and an empty
file never counts as cached.
--]]

local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local diskcache = {}

--- Create one directory level on demand; nil when it cannot exist.
function diskcache.ensure_dir(dir)
    if not lfs.attributes(dir, "mode") and not lfs.mkdir(dir) then
        logger.warn("saforums: cache dir unusable:", dir)
        return nil
    end
    return dir
end

--- True when the path holds a usable (non-empty) cached file.
function diskcache.has(path)
    return (lfs.attributes(path, "size") or 0) > 0
end

--- Write bytes to path atomically. True on success; on any failure the
--- path is untouched and no .tmp is left behind.
function diskcache.write(path, bytes)
    local tmp = path .. ".tmp"
    local file, err = io.open(tmp, "wb")
    if not file then
        logger.warn("saforums: cannot write cache file:", err)
        return false
    end
    local written = file:write(bytes)
    -- close() flushes, so a full disk can surface only here.
    local closed = file:close()
    local renamed
    if written and closed then
        renamed, err = os.rename(tmp, path)
    end
    if not renamed then
        logger.warn("saforums: cache write failed:", path, err)
        os.remove(tmp)
        return false
    end
    return true
end

return diskcache
