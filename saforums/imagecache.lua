--[[
The viewed-image cache: one file per image URL, in a directory the caller
names, capped by size.
--]]

local avatars = require("saforums.avatars")
local config = require("saforums.config")
local diskcache = require("saforums.diskcache")
local retention = require("saforums.retention")

local imagecache = {}

-- Two independent polynomial hashes, so together they tell any two real URLs
-- apart. The moduli keep every product inside a double's exact range, which
-- is what lets this stay plain Lua 5.1.
local function url_hash(url)
    local a, b = 0, 0
    for i = 1, #url do
        local byte = url:byte(i)
        a = (a * 257 + byte) % 17592186044399
        b = (b * 263 + byte) % 8796093022151
    end
    return string.format("%.0f-%.0f", a, b)
end

-- KOReader picks the viewer by extension (its contents decide the decoder),
-- and refuses ones it does not know, like an attachment.php's.
local VIEWER_EXTENSIONS = { gif = true, jpg = true, jpeg = true, png = true, svg = true, webp = true }

--- Where an image URL's file lives, present or not.
function imagecache.path(dir, src)
    local _, ext = avatars.mime_for(src)
    return dir .. "/" .. url_hash(src) .. "." .. (VIEWER_EXTENSIONS[ext] and ext or "png")
end

--- Store fetched bytes and make room for them. Returns the path, or nil when
--- the disk refuses.
function imagecache.store(dir, src, bytes)
    local path = imagecache.path(dir, src)
    if not diskcache.write(path, bytes) then return nil end
    retention.enforce(dir, config.image_cache_max_bytes, path)
    return path
end

--- A host that answers an image URL with a web page has no image for us; kept
--- out of the cache, or the page would stand in for the image forever.
function imagecache.is_web_page(bytes)
    local head = bytes:sub(1, 256):lower()
    return head:match("^%s*<!doctype html") ~= nil or head:match("^%s*<html") ~= nil
end

return imagecache
