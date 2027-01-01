--[[
SaforumsUI, the object behind the plugin's menu: settings and session state,
login and cookie import, and the pieces every flow shares (toasts, errors,
menus). The flows themselves are mixed in from forums_ui, lists_ui and
thread_ui.

Read-state discipline lives in the URLs those modules build: every implicit
thread fetch carries noseen=1, and only an explicit choice by the reader
changes what the site has marked read (spec: Semantics > Read state).
--]]

local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local Menu = require("ui/widget/menu")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local _ = require("gettext")

local config = require("saforums.config")
local listcache = require("saforums.listcache")
local session_mod = require("saforums.session")
local store = require("saforums.store")

local ui = {}

local SaforumsUI = {}
SaforumsUI.__index = SaforumsUI

for _idx, module in ipairs({ "forums_ui", "lists_ui", "thread_ui" }) do
    for name, method in pairs(require("saforums." .. module)) do
        assert(not SaforumsUI[name], "two flows define " .. name)
        SaforumsUI[name] = method
    end
end

function ui.new()
    local self = setmetatable({}, SaforumsUI)
    self.settings = store.open_settings()
    self.session = session_mod.new()
    self.session:load(self.settings:readSetting("saforums"))
    -- List caches and per-surface state (spec: Politeness; settings-backed
    -- so stale-while-revalidate survives restarts).
    self.cache = listcache.new(self.settings:readSetting("saforums_list_cache"))
    self.forums_state = self.settings:readSetting("saforums_forums_state") or { favorites = {}, collapsed = {} }
    self.bookmark_filter = self.settings:readSetting("saforums_bookmark_filter") or "all"
    self.tag_filters = self.settings:readSetting("saforums_tag_filters") or {}
    self.read_announcements = self.settings:readSetting("saforums_read_announcements") or {}
    return self
end

function SaforumsUI:save_list_state()
    self.settings:saveSetting("saforums_list_cache", self.cache.entries)
    self.settings:saveSetting("saforums_forums_state", self.forums_state)
    self.settings:saveSetting("saforums_bookmark_filter", self.bookmark_filter)
    self.settings:saveSetting("saforums_tag_filters", self.tag_filters)
    self.settings:saveSetting("saforums_read_announcements", self.read_announcements)
    self.settings:flush()
end

function SaforumsUI:save_session()
    self.settings:saveSetting("saforums", self.session:to_table())
    self.settings:flush()
end

function SaforumsUI:message(text, timeout)
    local toast = InfoMessage:new{ text = text, timeout = timeout or 2 }
    UIManager:show(toast)
    return toast
end

--- Run request online, under a toast that comes down the moment it returns,
--- then hand its results to on_done. The request blocks, and KOReader only
--- paints between event-loop turns: without the forced repaint the toast
--- would first appear when the wait is already over.
function SaforumsUI:fetch(text, request, on_done)
    self:when_online(function()
        local toast = InfoMessage:new{ text = text }
        UIManager:show(toast)
        UIManager:forceRePaint()
        local first, second = request()
        UIManager:close(toast)
        on_done(first, second)
    end)
end

--- Map a session result to a human message; true when it was an error.
function SaforumsUI:show_result_error(result)
    if not result or result.kind == "ok" then return false end
    local text
    if result.kind == "cloudflare" then
        text = _("SA is showing a Cloudflare challenge, which this device cannot solve. "
            .. "Open the forums in a normal browser once to clear it, or import your "
            .. "session cookies from the SA Forums menu.")
    elseif result.kind == "logged_out" then
        text = _("Your session expired on the server. Log in again from the SA Forums menu.")
    elseif result.kind == "not_json" then
        text = _("The site answered with an HTML page instead of JSON. The login likely failed.")
    elseif result.kind == "transport_error" then
        text = _("Network error: ") .. tostring(result.error or "unknown")
    else
        text = _("The site returned HTTP ") .. tostring(result.code or "?")
    end
    UIManager:show(InfoMessage:new{ text = text, timeout = 6 })
    return true
end

function SaforumsUI:when_online(action)
    NetworkMgr:runWhenOnline(action)
end

function SaforumsUI:ensure_session(then_run)
    if self.session:has_session() then
        then_run()
        return
    end
    self:prompt_login(then_run)
end

function SaforumsUI:prompt_login(then_run)
    local dialog
    dialog = InputDialog:new{
        title = _("Log in to the SA Forums"),
        input = self.settings:readSetting("saforums_username"),
        input_hint = _("username"),
        text = _("Your cookies are stored on this device only."),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Next: password"),
                    is_enter = true,
                    callback = function()
                        local username = dialog:getInputText()
                        if username == "" then return end
                        UIManager:close(dialog)
                        self:prompt_password(username, then_run)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function SaforumsUI:prompt_password(username, then_run)
    local dialog
    dialog = InputDialog:new{
        title = _("Password for ") .. username,
        input_type = "password",
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Log in"),
                    is_enter = true,
                    callback = function()
                        local password = dialog:getInputText()
                        if password == "" then return end
                        UIManager:close(dialog)
                        self:fetch(_("Logging in…"), function()
                            return self.session:login(username, password)
                        end, function(document, result)
                            if document then
                                self.settings:saveSetting("saforums_username", username)
                                self:save_session()
                                self:message(_("Logged in as ") .. tostring(document.user and document.user.username or username))
                                if then_run then then_run() end
                            else
                                if result and result.kind == "not_json" then
                                    self:message(_("Login failed: wrong username or password."), 5)
                                else
                                    self:show_result_error(result)
                                end
                            end
                        end)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function SaforumsUI:import_cookies()
    self:import_cookie(config.session_user_cookie, function()
        self:import_cookie(config.session_password_cookie, function()
            self:save_session()
            self:message(_("Cookies imported. Session restored."), 3)
        end)
    end)
end

function SaforumsUI:import_cookie(name, then_run)
    local dialog
    dialog = InputDialog:new{
        title = _("Paste cookie: ") .. name,
        text = _("From a logged-in desktop browser session (devtools: Application > Cookies)."),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Save"),
                    is_enter = true,
                    callback = function()
                        local value = dialog:getInputText()
                        if value == "" then return end
                        UIManager:close(dialog)
                        self.session.jar:load({ [name] = { value = value, path = "/" } })
                        then_run()
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

function SaforumsUI:clear_session()
    UIManager:show(ConfirmBox:new{
        text = _("Clear your saved SA Forums session? You will have to log in or import cookies again."),
        ok_text = _("Clear"),
        ok_callback = function()
            self.session.jar:clear_session()
            self:save_session()
            self:message(_("Session cleared."), 2)
        end,
    })
end

--- The logged-in user's name, when the plugin performed the login (cookie
--- imports skip it; mentions simply go unmarked then).
function SaforumsUI:username()
    return self.settings:readSetting("saforums_username")
end

function SaforumsUI:copy_text(text, toast_text)
    local input = Device.input
    if input and input.setClipboardText then
        input.setClipboardText(text)
        self:message(toast_text, 2)
    else
        self:message(_("This device has no clipboard."), 3)
    end
end

function SaforumsUI:show_menu(title, items, on_select, on_hold)
    local menu = Menu:new{
        title = title,
        item_table = items,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        title_bar_fm_style = true,
        onMenuSelect = function(menu_self, item)
            -- Items that open a screen on top of this one (threads,
            -- announcements, forums) keep the menu stacked beneath them, so
            -- closing that screen reveals the list exactly where it was.
            if not item.keep_menu then
                UIManager:close(menu_self)
            end
            if not item.no_action and on_select then
                on_select(item)
            end
        end,
        onMenuHold = function(menu_self, item)
            if on_hold then
                local hold_menu = on_hold(item)
                if hold_menu then
                    UIManager:show(hold_menu)
                end
            end
        end,
    }
    self._last_menu = menu
    -- "ui" claims a full-screen refresh, so the list lands on e-ink even
    -- when a fetch toast shares the cycle (same reason as
    -- ThreadView:onShow).
    UIManager:show(menu, "ui")
    return menu
end

ui.SaforumsUI = SaforumsUI

return ui
