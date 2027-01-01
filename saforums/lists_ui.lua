--[[
Thread lists and the bookmark shelf: fetching, caching, filters, paging, and
what tapping or holding a row does. Methods of SaforumsUI (saforums/ui.lua).
--]]

local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local config = require("saforums.config")
local format = require("saforums.format")
local threadlistparser = require("saforums.threadlistparser")

local ListsUI = {}

--- Buttons as ButtonDialog rows of per_row each.
local function button_rows(buttons, per_row)
    local rows = {}
    for index, button in ipairs(buttons) do
        local row = math.floor((index - 1) / per_row) + 1
        rows[row] = rows[row] or {}
        table.insert(rows[row], button)
    end
    return rows
end

function ListsUI:show_thread_list(forum_id, page_number, title, opts)
    opts = opts or {}
    local url = config.base_url .. "/forumdisplay.php?forumid=" .. forum_id
        .. "&perpage=" .. config.perpage .. "&pagenumber=" .. page_number
    if self.tag_filters[tostring(forum_id)] then
        url = url .. "&posticon=" .. self.tag_filters[tostring(forum_id)]
    end
    self:render_thread_list(url, page_number, title, "forum", forum_id, opts)
end

--- The bookmark shelf: same rows as a forum list, but tapping a thread is
--- the explicit continue-reading action (spec: Read state), and holding
--- one offers the lurker-management actions.
function ListsUI:show_bookmarks(page_number, opts)
    opts = opts or {}
    local url = config.base_url .. "/bookmarkthreads.php?action=view"
        .. "&perpage=" .. config.perpage .. "&pagenumber=" .. page_number
    self:ensure_session(function()
        self:render_thread_list(url, page_number, _("Bookmarks"), "bookmarks", nil, opts)
    end)
end

function ListsUI:list_cache_key(source, forum_id, page_number)
    if source == "bookmarks" then
        return "bookmarks:" .. page_number
    end
    local tag = self.tag_filters[tostring(forum_id)]
    return "forumlist:" .. forum_id .. ":" .. page_number .. (tag and (":" .. tag) or "")
end

--- Stale-while-revalidate list flow (spec: Politeness): a fresh cache
--- renders with no request at all; a stale cache renders immediately and
--- the refetch swaps the list in place; no cache fetches as today.
function ListsUI:render_thread_list(list_url, page_number, title, source, forum_id, opts)
    opts = opts or {}
    local key = self:list_cache_key(source, forum_id, page_number)
    local ttl = source == "bookmarks" and config.cache_ttl_bookmarks or config.cache_ttl_forum_list
    local cached = self.cache:get(key)
    local fresh = cached ~= nil and self.cache:fresh(key, ttl)

    if cached then
        self:render_list_page(cached, page_number, title, source, forum_id, list_url)
    end
    if fresh and not opts.force then
        return
    end

    local token = {}
    self._list_token = token
    self:fetch(_("Fetching threads…"), function()
        return self.session:get(list_url)
    end, function(result)
        if self:show_result_error(result) then return end
        local parsed = threadlistparser.parse(result.body or "")
        self.cache:put(key, parsed)
        self:save_list_state()
        if not cached then
            self:render_list_page(parsed, page_number, title, source, forum_id, list_url)
        elseif self._list_token == token then
            pcall(function() UIManager:close(self._last_menu) end)
            self:render_list_page(parsed, page_number, title, source, forum_id, list_url)
        else
            self:message(_("List updated."), 1)
        end
    end)
end

--- Drop every cached thread list; the forum index stays.
function ListsUI:forget_list_cache()
    local doomed = {}
    for key in pairs(self.cache.entries) do
        if key:find("^forumlist:") or key:find("^bookmarks:") then
            doomed[#doomed + 1] = key
        end
    end
    for _idx, key in ipairs(doomed) do
        self.cache:forget(key)
    end
end

--- Read state, a bookmark or a star changed on the server: drop the cached
--- lists that still show the old one.
function ListsUI:lists_changed()
    self:forget_list_cache()
    self:save_list_state()
end

function ListsUI:render_list_page(parsed, page_number, title, source, forum_id, list_url)
    local items = {}
    items[#items + 1] = { text = _("Refresh list"), refresh = true }

    if source == "bookmarks" then
        items[#items + 1] = {
            text = _("Filter: ") .. format.bookmark_filter_label(self.bookmark_filter),
            bookmark_filter = true,
        }
    elseif parsed.thread_tags and #parsed.thread_tags > 0 then
        local active = self.tag_filters[tostring(forum_id)]
        local label = _("all tags")
        if active then
            for _idx, tag in ipairs(parsed.thread_tags) do
                if tag.id == active then label = tag.name end
            end
        end
        items[#items + 1] = { text = _("Tag filter: ") .. label, tag_filter = true }
    end

    for _idx, announcement in ipairs(parsed.announcements or {}) do
        local seen = self.read_announcements[announcement.title or ""] and true or false
        items[#items + 1] = {
            text = _("[ann] ") .. (announcement.title or "?") .. (seen and "" or _(" (new)")),
            announcement = announcement,
            keep_menu = true,
        }
    end

    if page_number > 1 then
        items[#items + 1] = { text = _("… newer page"), goto_page = page_number - 1 }
    end

    local threads = source == "bookmarks"
        and format.filter_bookmarks(parsed.threads, self.bookmark_filter) or parsed.threads
    for _idx, thread in ipairs(threads) do
        items[#items + 1] = format.thread_list_item(thread)
    end

    local total = parsed.pagination and parsed.pagination.total_pages
    if total and total > 1 then
        items[#items + 1] = { text = _("Jump to page…"), jump = true }
    end
    local show_older
    if total then
        show_older = page_number < total
    else
        show_older = #parsed.threads >= config.perpage
    end
    if show_older then
        items[#items + 1] = { text = _("… older page"), goto_page = page_number + 1 }
    end

    local list_title = title .. "  (" .. page_number .. "/" .. (total or "?") .. ")"
    local menu = self:show_menu(list_title, items, function(item)
        self:list_item_tapped(item, parsed, page_number, title, source, forum_id, list_url)
    end, function(item)
        if item.thread then
            return self:thread_hold_menu(item.thread, source)
        end
    end)
    self._list_menu = menu
end

function ListsUI:list_item_tapped(item, parsed, page_number, title, source, forum_id, list_url)
    if item.refresh then
        self:render_thread_list(list_url, page_number, title, source, forum_id, { force = true })
    elseif item.bookmark_filter then
        self:show_bookmark_filter_menu(parsed, page_number, title, source, forum_id, list_url)
    elseif item.tag_filter then
        self:show_tag_filter_menu(parsed, page_number, title, forum_id)
    elseif item.announcement then
        self:open_announcement(forum_id, item.announcement)
    elseif item.goto_page then
        if source == "bookmarks" then
            self:show_bookmarks(item.goto_page)
        else
            self:show_thread_list(forum_id, item.goto_page, title)
        end
    elseif item.jump then
        self:show_list_jump_dialog(parsed, page_number, title, source, forum_id)
    elseif item.thread then
        if source == "bookmarks" or item.thread.unread_count then
            -- the tap is the explicit continue-reading action
            self:open_thread(item.thread, { mode = "continue" })
        else
            self:open_thread(item.thread, { page = 1, mode = "browse" })
        end
    end
end

function ListsUI:show_bookmark_filter_menu(parsed, page_number, title, source, forum_id, list_url)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local flat = {}
    local function add(key, label)
        flat[#flat + 1] = { text = label, callback = function()
            UIManager:close(dialog)
            self.bookmark_filter = key
            self:save_list_state()
            pcall(function() UIManager:close(self._last_menu) end)
            self:render_list_page(parsed, page_number, title, source, forum_id, list_url)
        end }
    end
    add("all", _("All"))
    add("unread", _("Unread"))
    add("read", _("Read"))
    for star = 0, 5 do
        add("star" .. star, config.star_letters[star])
    end
    dialog = ButtonDialog:new{ buttons = button_rows(flat, 3) }
    UIManager:show(dialog)
end

function ListsUI:show_tag_filter_menu(parsed, page_number, title, forum_id)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local key = tostring(forum_id)
    local flat = {}
    local function add(tag_id, label)
        flat[#flat + 1] = { text = label, callback = function()
            UIManager:close(dialog)
            self.tag_filters[key] = tag_id or nil
            self:lists_changed()
            pcall(function() UIManager:close(self._last_menu) end)
            self:show_thread_list(forum_id, 1, title)
        end }
    end
    add(nil, _("All tags"))
    for _idx, tag in ipairs(parsed.thread_tags or {}) do
        add(tag.id, tag.name or tag.id)
    end
    dialog = ButtonDialog:new{ buttons = button_rows(flat, 3) }
    UIManager:show(dialog)
end

function ListsUI:show_list_jump_dialog(parsed, page_number, title, source, forum_id)
    local total = parsed.pagination and parsed.pagination.total_pages or 1
    local dialog
    dialog = InputDialog:new{
        title = _("Jump to page"),
        input_type = "number",
        input = tostring(page_number),
        buttons = { {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(dialog)
                end,
            },
            {
                text = _("Jump"),
                is_enter = true,
                callback = function()
                    local target = tonumber(dialog:getInputText())
                    UIManager:close(dialog)
                    if target and target >= 1 and target <= total and target ~= page_number then
                        if source == "bookmarks" then
                            self:show_bookmarks(target)
                        else
                            self:show_thread_list(forum_id, target, title)
                        end
                    end
                end,
            },
        } },
    }
    UIManager:show(dialog)
end

--- Hold actions on a thread row, in the reference client's order (minus
--- author profiles, which land with Wave D). Conditions follow thread
--- state: mark-read only for never-opened threads, mark-unread only for
--- seen ones, bookmark removal when the bookmark is known.
function ListsUI:thread_hold_menu(thread, source)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    local function add(text, callback)
        buttons[#buttons + 1] = { text = text, callback = function()
            UIManager:close(dialog)
            callback()
        end }
    end

    add(_("Open first page"), function()
        self:open_thread(thread, { page = 1, mode = "browse" })
    end)
    if thread.unread_count then
        add(_("Open at first unread"), function()
            self:open_thread(thread, { mode = "continue" })
        end)
    end
    local pages = thread.replies and (math.floor(thread.replies / config.perpage) + 1) or 1
    if pages > 1 then
        add(string.format(_("Open last page (%d)"), pages), function()
            self:open_thread(thread, { page = pages, mode = "browse" })
        end)
    end
    if thread.id then
        add(_("Copy link"), function()
            self:copy_text(config.base_url .. "/showthread.php?threadid=" .. thread.id
                .. "&perpage=" .. config.perpage .. "&noseen=1", _("Link copied."))
        end)
    end
    if thread.title then
        add(_("Copy title"), function()
            self:copy_text(thread.title, _("Title copied."))
        end)
    end
    if thread.unread_count == nil and not thread.is_read then
        add(_("Mark read"), function()
            self:mark_thread_read(thread)
        end)
    else
        add(_("Mark unread"), function()
            self:mark_thread_unread(thread)
        end)
    end
    add(_("Set star…"), function()
        self:show_star_menu(thread)
    end)
    if source == "bookmarks" or thread.star then
        add(_("Remove bookmark"), function()
            self:set_bookmark(thread, false)
        end)
    else
        add(_("Add bookmark"), function()
            self:set_bookmark(thread, true)
        end)
    end

    dialog = ButtonDialog:new{ buttons = button_rows(buttons, 2) }
    UIManager:show(dialog)
end

function ListsUI:mark_thread_read(thread)
    self:when_online(function()
        local result = self.session:get(config.base_url .. "/showthread.php?threadid=" .. thread.id
            .. "&perpage=" .. config.perpage .. "&goto=lastpost")
        if result.kind == "ok" then
            self:lists_changed()
            self:message(_("Thread marked read."), 2)
        else
            self:show_result_error(result)
        end
    end)
end

function ListsUI:mark_thread_unread(thread)
    self:when_online(function()
        local result = self.session:request("POST", config.base_url .. "/showthread.php",
            { threadid = thread.id, action = "resetseen", json = "1" })
        if result.kind == "ok" then
            self:lists_changed()
            self:message(_("Thread marked unread."), 2)
        else
            self:show_result_error(result)
        end
    end)
end

function ListsUI:set_bookmark(thread, adding)
    self:when_online(function()
        local result = self.session:request("POST", config.base_url .. "/bookmarkthreads.php",
            { json = "1", action = adding and "add" or "remove", threadid = thread.id })
        if result.kind == "ok" then
            self:lists_changed()
            self:message(adding and _("Bookmarked.") or _("Bookmark removed."), 2)
        else
            self:show_result_error(result)
        end
    end)
end

function ListsUI:show_star_menu(thread)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local flat = {}
    local function add(category, label)
        flat[#flat + 1] = { text = label, callback = function()
            UIManager:close(dialog)
            self:set_star(thread, category)
        end }
    end
    add(-1, _("None"))
    for star = 0, 5 do
        add(star, config.star_letters[star])
    end
    dialog = ButtonDialog:new{ buttons = button_rows(flat, 4) }
    UIManager:show(dialog)
end

--- Setting a star is the reference client's bookmark-color write: the same
--- action=add POST carries category_id (-1 clears the star).
function ListsUI:set_star(thread, category)
    self:when_online(function()
        local result = self.session:request("POST", config.base_url .. "/bookmarkthreads.php",
            { json = "1", action = "add", threadid = thread.id, category_id = tostring(category) })
        if result.kind == "ok" then
            self:lists_changed()
            self:message(_("Star set."), 2)
        else
            self:show_result_error(result)
        end
    end)
end

return ListsUI
