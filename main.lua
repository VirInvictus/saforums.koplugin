--[[
SA Forums for KOReader: read forums.somethingawful.com on an e-reader.

This file is the plugin's entry in the Tools menu and its settings; every
flow behind the menu lives in saforums/ui.lua.

Plugin shape note: KOReader's PluginLoader instantiates plugins as
WidgetContainer classes (pcall(plugin.new, ...)), so this file must return
a class made with WidgetContainer:extend, with registration work inside
init(); a plain table fails to load with a nil-call error.
--]]

local DataStorage = require("datastorage")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local config = require("saforums.config")
local ui = require("saforums.ui")

-- The plugin's settings file (the same store saforums/ui.lua reads).
local function saforums_settings()
    return LuaSettings:open(
        ("%s/%s"):format(DataStorage:getSettingsDir(), "saforums_settings.lua"))
end

-- Top-of-Tools placement, Storefront's mechanism: KOReader orders menu
-- entries through these order tables, and entries missing from them land
-- wherever default sorting leaves them (second page, in practice on the
-- Oasis). Inserting our id near the front of order.tools pins us at the
-- top of the Tools section in both the file manager and the reader.
local function is_item_in_order(tbl, target_id)
    if type(tbl) ~= "table" then return false end
    for _pos, val in ipairs(tbl) do
        if val == target_id then
            return true
        elseif type(val) == "table" then
            if is_item_in_order(val, target_id) then
                return true
            end
        end
    end
    return false
end

local function inject_saforums_into_tools_menu()
    local menu_orders = {
        "ui/elements/reader_menu_order",
        "ui/elements/filemanager_menu_order",
    }
    for _idx, order_path in ipairs(menu_orders) do
        local ok, order = pcall(require, order_path)
        if ok and type(order) == "table" and type(order.tools) == "table" then
            if not is_item_in_order(order, "saforums") then
                table.insert(order.tools, 2, "saforums")
            end
        end
    end
end

local Saforums = WidgetContainer:extend{
    name = "saforums",
    is_doc_only = false,
    fullname = _("SA Forums"),
    description = _([[Read the Something Awful Forums on your e-reader. Lurker-first: login, forum index, thread lists with unread counts, read-only threads.]]),
}

function Saforums:onDispatcherRegisterActions()
    Dispatcher:registerAction("saforums_open", {
        category = "none",
        event = "OpenSaforums",
        title = _("Open SA Forums"),
        general = true,
    })
end

function Saforums:init()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)
end

function Saforums:onOpenSaforums()
    ui.new():show_forum_index()
end

function Saforums:onOpenBookmarks()
    ui.new():show_bookmarks(1)
end

function Saforums:onLogin()
    ui.new():ensure_session(function()
        UIManager:show(InfoMessage:new{
            text = _("Already logged in. Use Clear session to log out."),
            timeout = 3,
        })
    end)
end

function Saforums:onImportCookies()
    ui.new():import_cookies()
end

function Saforums:onClearSession()
    ui.new():clear_session()
end

function Saforums:onSetFontSize(touchmenu_instance)
    local SpinWidget = require("ui/widget/spinwidget")
    local settings = saforums_settings()
    UIManager:show(SpinWidget:new{
        title_text = _("Post font size"),
        info_text = _("Names and dates scale with it. Applies to the next page you open."),
        value = ui.font_size(settings),
        value_min = config.font_size_min,
        value_max = config.font_size_max,
        default_value = config.font_size_default,
        callback = function(spin)
            settings:saveSetting("saforums_font_size", spin.value)
            settings:flush()
            if touchmenu_instance then
                touchmenu_instance:updateItems()
            end
        end,
    })
end

function Saforums:addToMainMenu(menu_items)
    inject_saforums_into_tools_menu()
    menu_items.saforums = {
        text = _("SA Forums"),
        -- "tools" is the section App Store and Storefront live in; the
        -- injection above pins the position within it.
        sorting_hint = "tools",
        sub_item_table = {
            {
                text = _("Browse forums"),
                callback = function() self:onOpenSaforums() end,
            },
            {
                text = _("Bookmarks"),
                callback = function() self:onOpenBookmarks() end,
            },
            {
                text = _("Log in…"),
                callback = function() self:onLogin() end,
            },
            {
                text = _("Import session cookies…"),
                callback = function() self:onImportCookies() end,
            },
            {
                text = _("Clear session"),
                callback = function() self:onClearSession() end,
            },
            {
                text_func = function()
                    return _("Post font size: ") .. ui.font_size(saforums_settings())
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    self:onSetFontSize(touchmenu_instance)
                end,
            },
            {
                text = _("Fetch avatars over the network"),
                sub_text = _("Runs in the background between screen updates; the first fetch per site may pause briefly"),
                -- The fetches run off the reading path through
                -- non-blocking sockets (saforums/asyncimage.lua), so this
                -- defaults ON; the toggle turns the network half off for
                -- anyone who prefers cached faces only.
                checked_func = function()
                    local settings = saforums_settings()
                    return settings:readSetting("saforums_fetch_avatars") ~= false
                end,
                callback = function()
                    local settings = saforums_settings()
                    local enabled = settings:readSetting("saforums_fetch_avatars") ~= false
                    settings:saveSetting("saforums_fetch_avatars", not enabled)
                    settings:flush()
                end,
            },
        },
    }
end

return Saforums
