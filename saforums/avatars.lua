--[[
Avatar cache.

One fetch per poster, ever: avatars land in <data dir>/saforums/avatars/
keyed by user id, are reused across every thread, and never expire (the
site's avatars are effectively permanent; a stale avatar is a cosmetic
wrong, a re-fetch storm is a politeness wrong). Bytes are stored raw:
this is the one part of the plugin that must not touch the Windows-1252
text decoder.

A failed or missing avatar is cosmetic: the post renders without one.
--]]

local logger = require("logger")

local config = require("saforums.config")
local diskcache = require("saforums.diskcache")
local posthtml = require("saforums.posthtml")

local avatars = {}

local MIME_BY_EXT = {
    gif = "image/gif",
    png = "image/png",
    jpg = "image/jpeg",
    jpeg = "image/jpeg",
    webp = "image/webp",
}

function avatars.mime_for(src)
    local path = src:match("^([^?#]*)")
    local ext = path:match("%.(%w+)$") or "png"
    ext = ext:lower()
    return MIME_BY_EXT[ext] or "image/png", ext
end

avatars.is_avatar_candidate = posthtml.is_avatar_candidate

--- Cache path for a poster, nil unless the id is a real one: it names a
--- file, so anything but digits ("../x") must never reach the disk.
local function path_for(cache_dir, userid, src)
    local id = userid and tostring(userid):match("^%d+$")
    if not id or not src then return nil end
    local _, ext = avatars.mime_for(src)
    return cache_dir .. "/" .. id .. "." .. ext
end

--- Returns the local cache path for a user id, fetching and storing on a
--- cache miss. nil when there is nothing usable (no source, fetch failed).
--- opts.fetch == false: disk-only, never touch the network. That is the
--- v0.5.2 default: each fetch is a blocking TLS connection on the UI
--- thread, which froze e-ink devices for as long as the pass took.
function avatars.ensure(cache_dir, session, userid, src, opts)
    local cached_path = cache_dir and path_for(cache_dir, userid, src)
    if not cached_path then return nil end
    if diskcache.has(cached_path) then
        return cached_path
    end
    if opts and opts.fetch == false then
        return nil
    end

    local result = session:get(src, {
        raw = true,
        block_timeout = config.image_block_timeout,
        total_timeout = config.image_total_timeout,
    })
    if result.kind ~= "ok" or not result.body or #result.body == 0 then
        logger.warn("saforums: avatar fetch failed for user", userid, "from", src,
            "->", result.kind)
        return nil
    end

    return avatars.store(cache_dir, userid, src, result.body)
end

--- Write already-fetched bytes under the user id (the background fetcher's
--- store-through); returns the cache path or nil. Never touches a session.
function avatars.store(cache_dir, userid, src, body)
    local cached_path = cache_dir and path_for(cache_dir, userid, src)
    if not cached_path or not body or #body == 0 then return nil end
    if not diskcache.ensure_dir(cache_dir) then return nil end
    return diskcache.write(cached_path, body) and cached_path or nil
end

return avatars
