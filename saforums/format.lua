--[[
What the lists and menus say: thread rows, bookmark filters, permalinks and
post text. Needs no widgets, so it tests without a device.
--]]

local _ = require("gettext")

local config = require("saforums.config")
local postblocks = require("saforums.postblocks")
local posthtml = require("saforums.posthtml")

local format = {}

--- Permalink to one post (the reference client's format: noseen always,
--- page only past the first, the post addressed by fragment).
function format.post_permalink(thread_id, page, post_id)
    local url = config.base_url .. "/showthread.php?threadid=" .. thread_id
        .. "&perpage=" .. config.perpage .. "&noseen=1"
    if page and page > 1 then
        url = url .. "&pagenumber=" .. page
    end
    return url .. "#post" .. post_id
end

--- A link that finds the post's page itself, for when the page number on
--- screen is not the thread's (one poster's posts).
function format.post_link(post_id)
    return config.base_url .. "/showthread.php?goto=post&postid=" .. post_id .. "&noseen=1"
end

--- The post's body as plain text, one block per line: paragraphs and
--- spoilers as their text, quotes led by their header, images and embeds
--- by their placeholder label. PTF/bold markers are presentation, not
--- content, and come off.
function format.post_plain_text(post)
    local lines = {}
    local sanitized = posthtml.sanitize_body(post.body_html)
    for _idx, block in ipairs(postblocks.parse(sanitized)) do
        local text = block.text or block.label or ""
        text = text:gsub(postblocks.PTF_HEADER, "")
        text = text:gsub(postblocks.BOLD_START, ""):gsub(postblocks.BOLD_END, "")
        if block.type == "quote" and block.header then
            lines[#lines + 1] = block.header
        end
        if text ~= "" then
            lines[#lines + 1] = text
        end
    end
    return table.concat(lines, "\n")
end

function format.bookmark_filter_label(key)
    if key == "unread" then return _("unread") end
    if key == "read" then return _("read") end
    local star = key:match("^star(%d)$")
    if star then return config.star_letters[tonumber(star)] or key end
    return _("all")
end

--- Bookmarks-only client-side filter (persisted): all, unread, read, or a
--- single star color.
function format.filter_bookmarks(threads, filter)
    if filter == "all" then return threads end
    local star = filter:match("^star(%d)$")
    local out = {}
    for _idx, thread in ipairs(threads) do
        if filter == "unread" and thread.unread_count then
            out[#out + 1] = thread
        elseif filter == "read" and thread.is_read then
            out[#out + 1] = thread
        elseif star and thread.star == tonumber(star) then
            out[#out + 1] = thread
        end
    end
    return out
end

--- One row: title line (with sticky/closed markers and the star letter)
--- over a secondary line (pages, replies, rating, killed-by/posted-by).
function format.thread_list_item(thread)
    local title = thread.title or "?"
    if thread.sticky then title = _("[sticky] ") .. title end
    local star_letter = thread.star and config.star_letters[thread.star] or nil
    if star_letter then title = title .. " " .. star_letter end
    if thread.closed then title = title .. _(" (closed)") end

    local parts = {}
    local pages = thread.replies and (math.floor(thread.replies / config.perpage) + 1) or nil
    if pages and pages > 1 then
        parts[#parts + 1] = string.format(_("%d pages"), pages)
    end
    if thread.replies then
        parts[#parts + 1] = string.format(_("%d replies"), thread.replies)
    end
    if thread.rating_average then
        parts[#parts + 1] = string.format(_("%.1f (%d votes)"),
            thread.rating_average, thread.rating_votes or 0)
    end
    if thread.is_read or thread.unread_count then
        if thread.last_post_author then
            parts[#parts + 1] = _("Killed by ") .. thread.last_post_author
        end
    elseif thread.author_name then
        parts[#parts + 1] = _("Posted by ") .. thread.author_name
    end
    local secondary = #parts > 0 and table.concat(parts, " · ") or nil

    return {
        text = secondary and (title .. "\n" .. secondary) or title,
        mandatory = thread.unread_count and tostring(thread.unread_count) or (thread.is_read and "✓" or nil),
        bold = thread.unread_count ~= nil or nil,
        thread = thread,
        keep_menu = true,
    }
end

return format
