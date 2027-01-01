--[[
The forum index: sections, favorites and the hold menu on a forum. Methods of
SaforumsUI (saforums/ui.lua).
--]]

local UIManager = require("ui/uimanager")
local _ = require("gettext")

local config = require("saforums.config")
local indexparser = require("saforums.indexparser")
local json = require("saforums.json")

local ForumsUI = {}

function ForumsUI:show_forum_index(opts)
    opts = opts or {}
    self._list_token = nil -- a list refetch must not swap this menu out
    local cached = self.cache:get("index")
    local fresh = cached ~= nil and self.cache:fresh("index", config.cache_ttl_index)
    if cached then
        self:render_forum_index(cached)
    end
    if fresh and not opts.force then
        return
    end
    self:ensure_session(function()
        local token = {}
        self._list_token = token
        self:when_online(function()
            local result = self.session:get(config.base_url .. "/index.php?json=1")
            if self:show_result_error(result) then return end
            local ok, document = pcall(json.decode, result.body or "")
            if not ok then
                self:message(_("The site answered with something that is not a forum index."), 4)
                return
            end
            local parsed = indexparser.parse(document)
            self.cache:put("index", parsed.flat)
            self:save_list_state()
            if not cached then
                self:render_forum_index(parsed.flat)
                return
            end
            if self._list_token == token then
                pcall(function() UIManager:close(self._last_menu) end)
                self:render_forum_index(parsed.flat)
            end
            self:message(_("Forum list refreshed."), 1)
        end)
    end)
end

function ForumsUI:forum_has_children(flat, forum)
    local index
    for position, candidate in ipairs(flat) do
        if candidate == forum then index = position break end
    end
    local next_entry = flat[index + 1]
    return next_entry ~= nil and next_entry.depth > 0
end

--- True when the entry sits under a depth-0 forum that is collapsed away.
function ForumsUI:forum_is_hidden(flat, forum)
    local hidden = false
    for _position, candidate in ipairs(flat) do
        if candidate == forum then
            return hidden
        end
        if candidate.depth == 0 and self:forum_has_children(flat, candidate) then
            hidden = self.forums_state.collapsed[candidate.id] or false
        end
    end
    return hidden
end

function ForumsUI:render_forum_index(flat)
    local items = {}
    items[#items + 1] = { text = _("Refresh forum list"), refresh_index = true }

    local by_id = {}
    for _idx, forum in ipairs(flat) do by_id[forum.id] = forum end
    if #self.forums_state.favorites > 0 then
        items[#items + 1] = { text = _("Favorites:"), no_action = true, keep_menu = true }
        for _idx, id in ipairs(self.forums_state.favorites) do
            local forum = by_id[id]
            if forum then
                items[#items + 1] = {
                    text = forum.title,
                    forum_id = forum.id,
                    forum_title = forum.title,
                    keep_menu = true,
                }
            end
        end
    end

    for _idx, forum in ipairs(flat) do
        local grouped = forum.depth == 0 and self:forum_has_children(flat, forum)
        if grouped then
            local collapsed = self.forums_state.collapsed[forum.id] and true or false
            items[#items + 1] = {
                text = (collapsed and "+ " or "- ") .. forum.title,
                forum = forum,
                forum_id = forum.id,
                forum_title = forum.title,
                group = true,
            }
        elseif not self:forum_is_hidden(flat, forum) then
            items[#items + 1] = {
                text = string.rep("    ", forum.depth) .. forum.title,
                forum = forum,
                forum_id = forum.id,
                forum_title = forum.title,
                keep_menu = true,
            }
        end
    end

    self:show_menu(_("Forums"), items, function(item)
        if item.refresh_index then
            self:show_forum_index({ force = true })
        elseif item.group then
            -- a group header tap toggles its section
            local id = item.forum.id
            self.forums_state.collapsed[id] = not self.forums_state.collapsed[id] or nil
            self:save_list_state()
            self:render_forum_index(flat)
        elseif item.forum_id then
            -- a previous forum's list must not stay stacked beneath the new one
            pcall(function() UIManager:close(self._list_menu) end)
            self:show_thread_list(item.forum_id, 1, item.forum_title)
        end
    end, function(item)
        if item.forum or item.forum_id then
            return self:forum_hold_menu(flat, item)
        end
    end)
end

function ForumsUI:forum_hold_menu(flat, item)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}
    local function add(text, callback)
        buttons[#buttons + 1] = { text = text, callback = function()
            UIManager:close(dialog)
            pcall(function() UIManager:close(self._last_menu) end)
            callback()
        end }
    end

    local forum_id = item.forum_id or (item.forum and item.forum.id)
    local forum_title = item.forum_title
    local is_favorite = false
    for _idx, id in ipairs(self.forums_state.favorites) do
        if id == forum_id then is_favorite = true break end
    end

    add(_("Open forum"), function()
        self:show_thread_list(forum_id, 1, forum_title)
    end)
    add(is_favorite and _("Unpin from favorites") or _("Pin to favorites"), function()
        if is_favorite then
            local kept = {}
            for _idx, id in ipairs(self.forums_state.favorites) do
                if id ~= forum_id then kept[#kept + 1] = id end
            end
            self.forums_state.favorites = kept
        else
            self.forums_state.favorites[#self.forums_state.favorites + 1] = forum_id
        end
        self:save_list_state()
        self:render_forum_index(flat)
    end)
    if is_favorite then
        add(_("Move up in favorites"), function()
            self:move_favorite(forum_id, -1)
            self:render_forum_index(flat)
        end)
        add(_("Move down in favorites"), function()
            self:move_favorite(forum_id, 1)
            self:render_forum_index(flat)
        end)
    end
    if item.group or (item.forum and item.forum.depth == 0) then
        local collapsed = self.forums_state.collapsed[forum_id] and true or false
        add(collapsed and _("Expand section") or _("Collapse section"), function()
            self.forums_state.collapsed[forum_id] = not collapsed or nil
            self:save_list_state()
            self:render_forum_index(flat)
        end)
    end

    dialog = ButtonDialog:new{ buttons = { buttons } }
    UIManager:show(dialog)
end

function ForumsUI:move_favorite(forum_id, delta)
    local favorites = self.forums_state.favorites
    local position
    for idx, id in ipairs(favorites) do
        if id == forum_id then position = idx break end
    end
    if not position then return end
    local target = position + delta
    if target < 1 or target > #favorites then return end
    favorites[position], favorites[target] = favorites[target], favorites[position]
    self:save_list_state()
end

return ForumsUI
