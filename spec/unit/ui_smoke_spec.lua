require("spec.stubs")

-- The device-facing modules pull in half of KOReader. These stubs exist so
-- they at least LOAD here: every typo, missing require, or top-level crash
-- gets caught by busted instead of only on the device.
local function preload(name, module)
    if not package.loaded[name] and not package.preload[name] then
        package.preload[name] = function()
            return module
        end
    end
end

local widget = setmetatable({ new = function(self, options) return options end }, {})
preload("ui/widget/infomessage", widget)
preload("ui/widget/inputdialog", widget)
preload("ui/widget/confirmbox", widget)
preload("ui/widget/menu", widget)
-- ui/uimanager comes from spec.stubs (the recording stub); it loads first
-- via require("spec.stubs") above, so a local preload here would be dead
-- and drift out of sync with it.
preload("datastorage", {
    getSettingsDir = function() return "/tmp/saforums-test" end,
    getDataDir = function() return "/tmp/saforums-test" end,
    getFullDataDir = function() return "/tmp/saforums-test" end,
})
preload("luasettings", (function()
    -- Reads fall through to a shared seed map, and only the avatar toggle
    -- key persists its writes: cross-test state stays as isolated as the
    -- old void stub (a list cache one test saves must not leak into the
    -- next test's ui.new()), while the toggle round-trip stays observable.
    local store = {}
    local persistent_keys = { saforums_fetch_avatars = true, saforums_font_size = true }
    return {
        __store = store,
        open = function()
            return {
                readSetting = function(_, name) return store[name] end,
                saveSetting = function(_, name, value)
                    if persistent_keys[name] then store[name] = value end
                end,
                flush = function() end,
            }
        end,
    }
end)())
preload("ui/network/manager", {
    runWhenOnline = function(_, callback) callback() end,
})
local lfs_stub = {
    attributes = function() return nil end,
    mkdir = function() end,
    touch = function() return true end,
}
-- Forced: avatars_spec registers the real lfs first, and preloads outlive
-- the file that made them.
package.loaded["libs/libkoreader-lfs"] = nil
package.preload["libs/libkoreader-lfs"] = function() return lfs_stub end
local dispatcher_stub = { registerAction = function() end }
preload("dispatcher", dispatcher_stub)
-- The thread view widget chain (device-only modules).
preload("ffi/blitbuffer", { COLOR_WHITE = {}, gray = function(_, level) return { level = level } end })
preload("ui/geometry", { new = function(_, t) return t end })
preload("ui/widget/verticalgroup", { new = function(_, items) return items end })
preload("ui/widget/container/framecontainer", { new = function(_, options) return options end })
preload("device", {
    hasKeys = function() return false end,
    isTouchDevice = function() return true end,
    screen = { getWidth = function() return 1264 end, getHeight = function() return 1680 end, scaleBySize = function(_, n) return n end },
    input = {
        group = { Back = "Back" },
        setClipboardText = function(text) end,
        hasClipboardText = function() return true end,
    },
})
preload("ui/font", { getFace = function(_, face, size) return { name = face, size = size } end })
preload("ui/widget/textwidget", { new = function(_, o) return o end })
preload("ui/widget/textboxwidget", { new = function(_, o) return o end })
preload("ui/widget/imagewidget", { new = function(_, o) return o end })
preload("ui/widget/linewidget", { new = function(_, o) return o end })
preload("ui/widget/horizontalgroup", { new = function(_, items) items.getSize = function() return { h = 30 } end; return items end })
preload("ui/widget/horizontalspan", { new = function(_, o) return o end })
preload("ui/widget/verticalspan", { new = function(_, o) return o end })
preload("ui/widget/iconbutton", { new = function(_, o) return o end })
preload("ui/widget/container/scrollablecontainer", {
    new = function(_, o) return o end,
    getScrollbarWidth = function() return 18 end,
})
preload("ui/gesturerange", { new = function(_, o) return o end })
preload("ui/widget/buttondialog", widget)
preload("ui/widget/imageviewer", widget)
preload("ui/widget/container/inputcontainer", {
    extend = function(_, members)
        local cls = {}
        for key, value in pairs(members) do cls[key] = value end
        cls.__index = cls
        function cls.new(_, attr)
            local instance = setmetatable({}, cls)
            for key, value in pairs(attr or {}) do
                instance[key] = value
            end
            if instance.init then
                instance:init()
            end
            return instance
        end
        return cls
    end,
})
preload("ui/widget/titlebar", {
    new = function(_, options)
        options.getHeight = function() return 40 end
        return options
    end,
})
preload("ui/widget/container/centercontainer", {
    new = function(_, options) return options end,
})
-- Mirrors the real WidgetContainer class system closely enough to catch the
-- failure class that cost us a device round-trip: PluginLoader does
-- pcall(plugin.new, plugin, attr), so a plugin module without .new dies
-- there, not at require time.
preload("ui/widget/container/widgetcontainer", {
    extend = function(_, members)
        local cls = {}
        for key, value in pairs(members) do
            cls[key] = value
        end
        cls.__index = cls
        function cls.new(_, attr)
            local instance = setmetatable({}, cls)
            for key, value in pairs(attr or {}) do
                instance[key] = value
            end
            if instance.init then
                instance:init()
            end
            return instance
        end
        return cls
    end,
})

local ui = require("saforums.ui")

-- Tests override functions on these shared stub tables freely; every
-- override is undone after the test, so none can silence another test's
-- assertions (the recording uimanager above all).
local shared_stubs = {
    require("ui/uimanager"), require("device").input, widget, dispatcher_stub,
    require("ui/widget/container/scrollablecontainer"), require("ui/widget/textboxwidget"),
    require("datastorage"), lfs_stub, -- last: a trailing require() would add its second result
}
local originals = {}

before_each(function()
    for i, stub in ipairs(shared_stubs) do
        originals[i] = {}
        for key, value in pairs(stub) do originals[i][key] = value end
    end
end)

after_each(function()
    for i, stub in ipairs(shared_stubs) do
        for key in pairs(stub) do stub[key] = nil end
        for key, value in pairs(originals[i]) do stub[key] = value end
    end
end)

-- Wave A interaction helpers: the widget stubs hand back the options
-- tables they were built with, so the view tree is walkable and the tap
-- callbacks are invocable directly.
local function collect_texts(node, out)
    out = out or {}
    if type(node) == "table" then
        if type(node.text) == "string" then
            out[#out + 1] = node.text
        end
        for _i, child in ipairs(node) do
            collect_texts(child, out)
        end
        if node.content then
            collect_texts(node.content, out)
        end
    end
    return out
end

local function has_text(texts, needle)
    for _i, text in ipairs(texts) do
        if text:find(needle, 1, true) then return true end
    end
    return false
end

local function find_taparea(node, needle)
    if type(node) ~= "table" then return nil end
    if node.content and node.callback and type(node.content) == "table"
        and type(node.content.text) == "string"
        and node.content.text:find(needle, 1, true) then
        return node
    end
    for _i, child in ipairs(node) do
        local found = find_taparea(child, needle)
        if found then return found end
    end
    if node.content then
        return find_taparea(node.content, needle)
    end
    return nil
end

local function simple_view(posts, extra)
    local threadview = require("saforums.threadview")
    local options = {
        title = "t",
        posts = posts,
        avatars = {},
        page = 1,
        total_pages = 2,
    }
    for key, value in pairs(extra or {}) do
        options[key] = value
    end
    return threadview:new(options)
end

describe("device UI (smoke)", function()
    it("modules load and the UI object constructs", function()
        local instance = ui.new()
        assert.is_not_nil(instance.session)
        assert.is_function(instance.show_forum_index)
    end)

    it("menu plumbing hands the selected item to the flow", function()
        local captured
        widget.new = function(_, options)
            captured = options
            return options
        end
        local chosen
        ui.SaforumsUI:show_menu(nil, { { text = "pick me", marker = 42 } }, function(item)
            chosen = item
        end)
        -- The widget stub never fires callbacks on its own: select like the
        -- real menu would.
        captured.onMenuSelect(captured, captured.item_table[1])
        assert.equals(42, chosen.marker)
    end)

    it("showing a menu claims a full-screen ui refresh", function()
        -- e-ink only redraws explicitly refreshed regions: when a fetch
        -- toast shares the cycle with a list swap, only the toast's box
        -- would be queued and the new list would stay off the panel.
        local uimanager = package.loaded["ui/uimanager"]
        local first = #uimanager.calls + 1
        ui.SaforumsUI:show_menu(nil, { { text = "row" } }, function() end)
        local claimed = false
        for idx = first, #uimanager.calls do
            local call = uimanager.calls[idx]
            if call[1] == "show" and call[3] == "ui" then
                claimed = true
            end
        end
        assert.is_true(claimed, "show_menu must pass ui to UIManager:show")
    end)

    it("the thread view claims a full-screen ui refresh when shown", function()
        -- e-ink regression (Kindle): show() alone enqueues no refresh, and
        -- the fetching toast's small box refresh suppressed UIManager's
        -- full-screen fallback, leaving the painted thread invisible until
        -- the next input event.
        local uimanager = package.loaded["ui/uimanager"]
        local view = simple_view({ { author_name = "a", body_html = "x", index = 1 } })
        local first = #uimanager.calls + 1
        view:onShow()
        local call = uimanager.calls[first]
        assert.is_not_nil(call, "onShow did not touch UIManager")
        assert.equals("setDirty", call[1])
        assert.equals(view, call[2])
        assert.equals("ui", call[3])
    end)

    it("error mapping treats ok as not-an-error and surfaces the rest", function()
        local instance = ui.new()
        assert.is_false(instance:show_result_error(nil))
        assert.is_false(instance:show_result_error({ kind = "ok" }))
        assert.is_true(instance:show_result_error({ kind = "cloudflare" }))
        assert.is_true(instance:show_result_error({ kind = "http_error", code = 500 }))
    end)

    it("main.lua loads with the dispatcher stubbed", function()
        local plugin = require("main")
        assert.equals("saforums", plugin.name)
        assert.is_function(plugin.addToMainMenu)
    end)

    it("thread view constructs natively against the widget stubs", function()
        local threadview = require("saforums.threadview")
        local closed = false
        local paged
        local view = threadview:new{
            title = "t",
            posts = { { author_name = "a", body_html = "<b>x</b>", index = 1 } },
            avatars = {},
            page = 2,
            total_pages = 3,
            on_close = function() closed = true end,
            on_page_action = function(action) paged = action end,
        }
        assert.is_not_nil(view[1]) -- the frame was built
        view:onPageAction("nextpage")
        assert.equals("nextpage", paged)
        view:handleBack()
        assert.is_true(closed)
    end)

    it("open_thread drives parsed posts all the way into the view", function()
        -- regression: the native pivot's ui rewiring silently no-op'd, so
        -- ThreadView received the old html_body interface and rendered an
        -- empty frog page. This drives the real open_thread with a canned
        -- session response and asserts posts arrive. Avatars stay off:
        -- the background fetcher is not this test's subject, and its
        -- default environment needs the real socket library (present on
        -- device and here, absent on the CI runner).
        local luasettings = package.loaded["luasettings"]
        luasettings.__store["saforums_fetch_avatars"] = false
        local uimanager = package.loaded["ui/uimanager"]
        local first = #uimanager.calls + 1
        local fixture
        do
            local handle = io.open("spec/fixtures/postspage.html", "r")
            fixture = handle:read("*a")
            handle:close()
        end
        local instance = ui.new()
        instance.session.get = function(_, url, opts)
            assert.is_nil(opts) -- browse fetches are text; raw is for binaries
            return { kind = "ok", code = 200, body = fixture }
        end
        instance:open_thread({ id = "4231003", title = "t" }, { page = 1, mode = "browse" })
        local shown
        for idx = first, #uimanager.calls do
            local call = uimanager.calls[idx]
            if call[1] == "show" and call[2] and call[2].posts then
                shown = call[2]
            end
        end
        assert.is_not_nil(shown, "no view was shown")
        assert.equals(3, #shown.posts)
        assert.equals(1, shown.page)
        assert.equals(7, shown.total_pages)
        luasettings.__store["saforums_fetch_avatars"] = nil
    end)

    it("main.lua instantiates the way PluginLoader does", function()
        local plugin = require("main")
        local registered
        -- registerAction is a method: (self, name, action-table).
        dispatcher_stub.registerAction = function(_, name, action)
            registered = action
        end
        local menus = {}
        local instance = plugin.new(plugin, {
            ui = { menu = { registerToMainMenu = function(_, entry) menus[#menus + 1] = entry end } },
        })
        assert.equals("saforums", instance.name)
        assert.is_truthy(registered)
        assert.equals("OpenSaforums", registered.event)
        assert.equals(1, #menus)
        assert.is_function(menus[1].addToMainMenu)
        local menu_items = {}
        menus[1]:addToMainMenu(menu_items)
        assert.equals("tools", menu_items.saforums.sorting_hint)
    end)

    it("the avatar network toggle defaults on and persists a flip", function()
        -- v0.5.3: background fetching is non-blocking, so the network
        -- half is on by default; the toggle turns it off.
        local luasettings = package.loaded["luasettings"]
        luasettings.__store["saforums_fetch_avatars"] = nil
        local plugin = require("main")
        local menus = {}
        local instance = plugin.new(plugin, {
            ui = { menu = { registerToMainMenu = function(_, entry) menus[#menus + 1] = entry end } },
        })
        local menu_items = {}
        instance:addToMainMenu(menu_items)
        local toggle
        for _, item in ipairs(menu_items.saforums.sub_item_table) do
            if item.text == "Fetch avatars over the network" then
                toggle = item
            end
        end
        assert.is_not_nil(toggle, "menu carries the avatar toggle")
        assert.is_true(toggle.checked_func())
        toggle.callback()
        assert.is_false(toggle.checked_func())
        toggle.callback()
        assert.is_true(toggle.checked_func())
        luasettings.__store["saforums_fetch_avatars"] = nil
    end)

    it("the font size menu entry shows, changes and persists the size", function()
        local store = package.loaded["luasettings"].__store
        local plugin = require("main")
        local instance = plugin:new{ ui = { menu = { registerToMainMenu = function() end } } }
        local menu = {}
        instance:addToMainMenu(menu)
        local entry
        for _i, item in ipairs(menu.saforums.sub_item_table) do
            if item.text_func then entry = item end
        end
        assert.equals("Post font size: 14", entry.text_func())

        local spin, updated
        package.preload["ui/widget/spinwidget"] = function()
            return { new = function(_, options) spin = options return options end }
        end
        entry.callback({ updateItems = function() updated = true end })
        package.preload["ui/widget/spinwidget"] = nil
        package.loaded["ui/widget/spinwidget"] = nil
        assert.same({ 14, 12, 22 }, { spin.value, spin.value_min, spin.value_max })
        spin.callback({ value = 18 })
        assert.is_true(updated)
        assert.equals(18, store["saforums_font_size"])
        assert.equals("Post font size: 18", entry.text_func())
        store["saforums_font_size"] = nil
    end)

    it("default on: misses go to the background fetcher, never the session", function()
        -- v0.5.3: the network half defaults ON through the async
        -- fetcher; the session itself must never fetch an avatar (that
        -- was the v0.5.1 freeze path), and the disk pass runs first.
        local luasettings = package.loaded["luasettings"]
        luasettings.__store["saforums_fetch_avatars"] = nil
        local started
        package.loaded["saforums.asyncimage"] = {
            new = function()
                return {
                    start = function(_, opts)
                        started = opts
                        opts.on_complete({})
                    end,
                }
            end,
        }
        local instance = ui.new()
        local avatar_urls = 0
        instance.session.get = function(_, url)
            if url:find("avatar", 1, true) or url:find("customtitles", 1, true) then
                avatar_urls = avatar_urls + 1
            end
            local handle = io.open("spec/fixtures/postspage.html", "r")
            local fixture = handle:read("*a")
            handle:close()
            return { kind = "ok", code = 200, body = fixture }
        end
        instance:open_thread({ id = "4231003", title = "t" }, { page = 1, mode = "browse" })
        package.loaded["saforums.asyncimage"] = nil
        luasettings.__store["saforums_fetch_avatars"] = nil
        assert.is_not_nil(started, "the background fetcher must start on the default settings")
        assert.is_function(started.on_complete)
        assert.is_not_nil(started.tasks)
        assert.equals(0, avatar_urls, "avatars must never ride the blocking session")
        -- The cancel wiring must consult the view's actual lifetime: live
        -- while open, cancelled once the reader backs out of the thread.
        assert.is_false(started.is_cancelled())
        local uimanager = package.loaded["ui/uimanager"]
        local view = uimanager.calls[#uimanager.calls][2]
        view:handleBack()
        assert.is_true(started.is_cancelled())
    end)

    it("opting out keeps the pass disk-only and never starts the fetcher", function()
        local luasettings = package.loaded["luasettings"]
        luasettings.__store["saforums_fetch_avatars"] = false
        package.loaded["saforums.asyncimage"] = {
            new = function() error("the fetcher must not start while fetching is off") end,
        }
        local instance = ui.new()
        local avatar_urls = 0
        instance.session.get = function(_, url)
            if url:find("avatar", 1, true) or url:find("customtitles", 1, true) then
                avatar_urls = avatar_urls + 1
            end
            local handle = io.open("spec/fixtures/postspage.html", "r")
            local fixture = handle:read("*a")
            handle:close()
            return { kind = "ok", code = 200, body = fixture }
        end
        instance:open_thread({ id = "4231003", title = "t" }, { page = 1, mode = "browse" })
        package.loaded["saforums.asyncimage"] = nil
        luasettings.__store["saforums_fetch_avatars"] = nil
        assert.equals(0, avatar_urls)
    end)
end)

describe("landing and layout", function()
    -- Give the layout stubs real heights and a scroll offset: every text
    -- box is 100 tall, and groups add up their children.
    local function measured()
        package.loaded["ui/widget/textboxwidget"].new = function(_, options)
            options.getSize = function() return { h = 100 } end
            return options
        end
        package.loaded["ui/widget/container/scrollablecontainer"].new = function(_, options)
            local offset = { x = 0, y = 0 }
            options.getScrolledOffset = function() return { x = offset.x, y = offset.y } end
            options.setScrolledOffset = function(_, to) offset = to end
            return options
        end
    end

    local function posts(first, count)
        local list = {}
        for i = 1, count do
            list[i] = { author_name = "p" .. i, index = first + i - 1, body_html = "x" }
        end
        return list
    end

    -- The stub groups are plain item lists, so their height is set here.
    local function with_card_heights(run)
        local group = package.loaded["ui/widget/verticalgroup"]
        local original = group.new
        group.new = function(_, items)
            items.getSize = function() return { h = 1000 } end
            return items
        end
        local ok, err = pcall(run)
        group.new = original
        if not ok then error(err, 0) end
    end

    it("opens at the post asked for, and later rebuilds keep the reader's place", function()
        measured()
        with_card_heights(function()
            local view = simple_view(posts(41, 10), { jump_index = 44 })
            assert.equals(view._post_rects[4].top, view._scrollable:getScrolledOffset().y)
            assert.is_true(view._post_rects[4].top > 0)

            view:scroll_to(view._post_rects[2].top + 7)
            view:set_avatars({})
            assert.equals(view._post_rects[2].top + 7, view._scrollable:getScrolledOffset().y)
            view:toggle_spoilers(1)
            assert.equals(view._post_rects[2].top + 7, view._scrollable:getScrolledOffset().y)
        end)
    end)

    it("clamps a jump near the end to the last screenful", function()
        measured()
        with_card_heights(function()
            local view = simple_view(posts(1, 5), { jump_index = 5, page = 2, total_pages = 2 })
            -- the end marker counts as content
            local marker = 24 + 100 + 100
            assert.equals(5 * 1004 + marker, view._content_height)
            assert.equals(view._content_height - view._scroll_h, view._scrollable:getScrolledOffset().y)
        end)
    end)

    it("continuing a thread lands on the row the redirect names", function()
        -- #pti<N> counts rows on the page; data-idx counts the whole thread.
        local file = io.open("spec/fixtures/postspage.html", "r")
        local html = file:read("*a"):gsub('data%-idx="(%d)"', 'data-idx="64%1"')
        file:close()
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = false
        local instance = ui.new()
        local shown
        package.loaded["ui/uimanager"].show = function(_, w) if w.posts then shown = w end end
        instance.session.get = function()
            return { kind = "ok", code = 200, body = html, jump_index = 2 }
        end
        instance:open_thread({ id = "4231003" }, { mode = "continue" })
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = nil
        assert.equals(642, shown.jump_index)
        assert.is_true(shown.posts[1].seen)
        assert.is_false(shown.posts[2].seen)
        assert.is_false(shown.posts[3].seen)
    end)

    it("opening a page directly starts at its top, unread posts or not", function()
        local file = io.open("spec/fixtures/postspage.html", "r")
        local html = file:read("*a")
        file:close()
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = false
        local instance = ui.new()
        local shown
        package.loaded["ui/uimanager"].show = function(_, w) if w.posts then shown = w end end
        instance.session.get = function() return { kind = "ok", code = 200, body = html } end
        instance:open_thread({ id = "4231003" }, { page = 1, mode = "browse" })
        assert.is_nil(shown.jump_index)
        -- the page's own seen markers stand
        assert.is_true(shown.posts[2].seen)
        assert.is_false(shown.posts[3].seen)
        -- while continuing without a redirect target finds the first unread
        instance:open_thread({ id = "4231003" }, { mode = "continue" })
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = nil
        assert.equals(3, shown.jump_index)
    end)

    it("spaces the quote bar with a horizontal span", function()
        local spans = {}
        local hspan = package.loaded["ui/widget/horizontalspan"]
        local original = hspan.new
        hspan.new = function(_, options) spans[options] = true return options end
        local view = simple_view({ { author_name = "a", index = 1, body_html = "<blockquote>q</blockquote>" } })
        hspan.new = original
        local found
        local function walk(node)
            if type(node) ~= "table" then return end
            if node[1] and node[1].dimen and node[1].dimen.w == 2 then found = node end
            for _i, child in ipairs(node) do walk(child) end
        end
        walk(view[1])
        assert.is_truthy(found, "no quote bar in the view")
        assert.is_true(spans[found[2]])
    end)

    it("bounds image and embed labels and gives them the card's background", function()
        local post = { author_name = "a", index = 1, seen = true, body_html =
            '<span class="imgref" src="https://img.fixture.invalid/x.png">[image: x.png]</span>'
            .. '<span class="embedref">[tweet: @someone]</span>' }
        local view = simple_view({ post })
        local checked = 0
        local function walk(node)
            if type(node) ~= "table" then return end
            if node.text == "[image: x.png]" or node.text == "[tweet: @someone]" then
                checked = checked + 1
                assert.equals(1264 - 16 - 18, node.width) -- card padding, scroll bar
                assert.is_not_nil(node.bgcolor)
                assert.are_not.equal(package.loaded["ffi/blitbuffer"].COLOR_WHITE, node.bgcolor)
            end
            for _i, child in ipairs(node) do walk(child) end
            walk(node.content)
        end
        walk(view[1])
        assert.equals(2, checked)
    end)
end)

describe("wave A: reading parity interactions", function()
    it("quote collapse shows the toggle and flips per quote", function()
        local postblocks = require("saforums.postblocks")
        local real_collapsed = postblocks.collapsed_text
        postblocks.collapsed_text = function() return "first three lines", 4 end
        local view = simple_view({
            { author_name = "a", index = 1, body_html = "<blockquote>long quote</blockquote>" },
        })

        assert.is_truthy(has_text(collect_texts(view), "+4 lines"))
        view:toggle_quote(1, 1)
        assert.is_truthy(view:quote_is_expanded(1, 1))
        assert.is_truthy(has_text(collect_texts(view), "less"))
        assert.is_falsy(has_text(collect_texts(view), "+4 lines"))
        view:toggle_quote(1, 1)
        assert.is_false(view:quote_is_expanded(1, 1))
        assert.is_truthy(has_text(collect_texts(view), "+4 lines"))
        postblocks.collapsed_text = real_collapsed
    end)

    it("spoilers render masked and toggle per post", function()
        local view = simple_view({
            { author_name = "a", index = 1,
                body_html = 'before<span class="spoiler">[spoiler] shh [/spoiler]</span>' },
        })
        assert.is_false(view:spoilers_revealed(1))
        assert.is_truthy(has_text(collect_texts(view), "spoiler (tap to view)"))
        view:toggle_spoilers(1)
        assert.is_truthy(view:spoilers_revealed(1))
        local texts = collect_texts(view)
        assert.is_truthy(has_text(texts, "shh"))
        assert.is_falsy(has_text(texts, "tap to view"))
        view:toggle_spoilers(1)
        assert.is_false(view:spoilers_revealed(1))
    end)

    it("holding a card hands that post to the action menu", function()
        local held
        local view = simple_view({
            { author_name = "a", index = 1, body_html = "x" },
        }, { on_post_hold = function(post) held = post end })
        local top = view._scrollable.dimen.y
        assert.is_truthy(view:onHold(nil, { pos = { x = 100, y = top } }))
        assert.equals("a", held.author_name)
        held = nil
        assert.is_falsy(view:onHold(nil, { pos = { x = 100, y = top + 5000 } }))
        assert.is_nil(held)
    end)

    it("mark-read-to-here retints locally up to the index", function()
        local view = simple_view({
            { author_name = "a", index = 1, body_html = "x", seen = true },
            { author_name = "b", index = 2, body_html = "y" },
            { author_name = "c", index = 3, body_html = "z" },
        })
        view:set_seen_up_to(2)
        assert.is_true(view.posts[1].seen)
        assert.is_true(view.posts[2].seen)
        assert.is_falsy(view.posts[3].seen)
    end)

    it("the page label opens the jump dialog and passes a valid target", function()
        local shown_dialog
        package.loaded["ui/uimanager"].show = function(_, w) shown_dialog = w end
        local jumped
        local view = simple_view({
            { author_name = "a", index = 1, body_html = "x" },
        }, { page = 2, total_pages = 5, on_page_action = function(action, target) jumped = { action, target } end })

        view:show_jump_dialog()
        assert.is_not_nil(shown_dialog)
        shown_dialog.getInputText = function() return "4" end
        shown_dialog.buttons[1][2].callback()
        assert.equals("jump", jumped[1])
        assert.equals(4, jumped[2])

        jumped = nil
        view:show_jump_dialog()
        shown_dialog.getInputText = function() return "9" end
        shown_dialog.buttons[1][2].callback()
        assert.is_nil(jumped)
    end)

    it("role badges render after the name and forums can hide the regdate", function()
        local base = {
            author_name = "Mod Person", index = 1, body_html = "x",
            author_is_mod = true, author_is_platinum = true,
            regdate = "Jan 1, 2010",
        }
        local shown_view = simple_view({ base }, { forum_id = "46" })
        local texts = collect_texts(shown_view)
        assert.is_truthy(has_text(texts, "[mod] [PT]"))
        assert.is_truthy(has_text(texts, "joined Jan 1, 2010"))

        local hidden_view = simple_view({ base }, { forum_id = "26" })
        assert.is_falsy(has_text(collect_texts(hidden_view), "joined Jan 1, 2010"))
    end)

    it("the last page carries the end marker, earlier pages do not", function()
        local last = simple_view({
            { author_name = "a", index = 1, body_html = "x" },
        }, { page = 2, total_pages = 2 })
        assert.is_truthy(has_text(collect_texts(last), "End of the thread"))

        local early = simple_view({
            { author_name = "a", index = 1, body_html = "x" },
        }, { page = 1, total_pages = 2 })
        assert.is_falsy(has_text(collect_texts(early), "End of the thread"))
    end)

    it("tapping an image block hands its URL to the viewer flow", function()
        local tapped
        local view = simple_view({
            { author_name = "a", index = 1,
                body_html = '<span class="imgref" src="https://img.fixture.invalid/x.png">[image: x.png]</span>' },
        }, { on_image_tap = function(src, label) tapped = { src, label } end })
        local area = find_taparea(view[1], "x.png")
        assert.is_not_nil(area)
        area.callback()
        assert.equals("https://img.fixture.invalid/x.png", tapped[1])
        assert.equals("[image: x.png]", tapped[2])
    end)

    it("embed placeholders render as plain meta labels", function()
        local view = simple_view({
            { author_name = "a", index = 1,
                body_html = '<span class="embedref">[tweet: @someone]</span>' },
        })
        assert.is_truthy(has_text(collect_texts(view), "[tweet: @someone]"))
    end)
    it("copy post BBcode fetches the quote form and decodes entities", function()
        local instance = ui.new()
        local clipboard
        package.loaded["device"].input.setClipboardText = function(text) clipboard = text end
        instance.session.get = function(_, url)
            assert.matches("newreply%.php%?action=newreply&postid=77", url)
            return { kind = "ok", code = 200,
                body = '<form><textarea name="message" rows="10">[quote=dude]hi &amp; bye[/quote]</textarea></form>' }
        end

        instance:copy_post_bbcode({ thread_id = "42" }, { id = "77" })
        assert.equals("[quote=dude]hi & bye[/quote]", clipboard)
    end)

    it("copy post BBcode reports a missing quote form instead of pasting junk", function()
        local instance = ui.new()
        local clipboard
        package.loaded["device"].input.setClipboardText = function(text) clipboard = text end
        local told
        instance.message = function(_, text, _timeout) told = text end
        instance.session.get = function()
            return { kind = "ok", code = 200, body = "<html>no form here</html>" }
        end

        instance:copy_post_bbcode({ thread_id = "42" }, { id = "77" })
        assert.is_nil(clipboard)
        assert.is_truthy(told)
    end)
end)

describe("wave A: post actions", function()
    it("the post menu wires copy and mark-read actions", function()
        local buttondialog = require("ui/widget/buttondialog")
        local dialog_options
        buttondialog.new = function(_, options)
            dialog_options = options
            return options
        end
        local clipboard
        package.loaded["device"].input.setClipboardText = function(text) clipboard = text end

        local instance = ui.new()
        local seen_to
        local fake_view = {
            thread_id = "42",
            page = 1,
            set_seen_up_to = function(_, index) seen_to = index end,
        }
        local posted
        instance.session.request = function(_, method, url, fields)
            posted = { method = method, url = url, fields = fields }
            return { kind = "ok" }
        end

        instance:show_post_menu(fake_view, { id = "77", index = 5, body_html = "words" })
        -- hold the dialog's own table: later widget.new calls (toasts) must
        -- not re-point us at them
        local dlg = dialog_options
        assert.equals(5, #dlg.buttons[1])

        dlg.buttons[1][1].callback() -- copy URL
        assert.equals("https://forums.somethingawful.com/showthread.php?threadid=42&perpage=40&noseen=1#post77",
            clipboard)

        dlg.buttons[1][4].callback() -- mark read to here
        assert.equals("POST", posted.method)
        assert.equals("setseen", posted.fields.action)
        assert.equals("42", posted.fields.threadid)
        assert.equals(5, posted.fields.index)
        assert.equals(5, seen_to)

    end)
    it("images open in the viewer from the cache; dead ones say so", function()
        local instance = ui.new()
        local shown_widget
        package.loaded["ui/uimanager"].show = function(_, w) shown_widget = w end
        instance.cache_image = function(_, src, bytes)
            return "/tmp/saforums-test-cache/" .. (#bytes) .. ".png"
        end
        instance.session.get = function(_, url, opts)
            assert.is_true(opts ~= nil and opts.raw == true)
            if url:find("dead", 1, true) then
                return { kind = "http_error", code = 404 }
            end
            return { kind = "ok", code = 200, body = "PNGDATA" }
        end

        instance:open_image("https://img.fixture.invalid/live.png", "[image: live.png]")
        assert.is_truthy(shown_widget and shown_widget.file
            and shown_widget.file:find("cache", 1, true))

        shown_widget = nil
        instance:open_image("https://img.fixture.invalid/dead.png", "[image: dead.png]")
        assert.is_truthy(shown_widget and shown_widget.text
            and shown_widget.text:find("[dead image: dead.png]", 1, true))
    end)

    it("image caching degrades gracefully when the disk refuses", function()
        local instance = ui.new()
        assert.is_nil(instance:cache_image("https://x.fixture.invalid/a.png", "bytes"))
    end)

    -- A disk of two levels: what mkdir made, and what io.open wrote.
    local function with_disk(run)
        local root = os.tmpname()
        os.remove(root)
        os.execute("mkdir '" .. root .. "'")
        package.loaded["datastorage"].getFullDataDir = function() return root end
        lfs_stub.mkdir = function(dir) return os.execute("mkdir '" .. dir .. "' 2>/dev/null") and true end
        lfs_stub.attributes = function(path, what)
            local file = io.open(path, "rb")
            if not file then return nil end
            local size = file:seek("end")
            file:close()
            if what == "size" then return size end
            return "present"
        end
        run()
        os.execute("rm -rf '" .. root .. "'")
    end

    it("caches the first image ever", function()
        with_disk(function()
            assert.is_string(ui.new():cache_image("https://img.fixture.invalid/a.png", "ALPHA"))
        end)
    end)

    it("downloads an image once, on the image time budget", function()
        with_disk(function()
            local config = require("saforums.config")
            local instance = ui.new()
            local fetches, shown = {}, nil
            package.loaded["ui/uimanager"].show = function(_, w) shown = w end
            instance.session.get = function(_, url, opts)
                fetches[#fetches + 1] = opts
                return { kind = "ok", code = 200, body = "PNGDATA" }
            end
            instance:open_image("https://img.fixture.invalid/once.png", "[image: once.png]")
            local path = shown.file
            shown = nil
            local touched
            lfs_stub.touch = function(file) touched = file end
            instance:open_image("https://img.fixture.invalid/once.png", "[image: once.png]")
            assert.equals(path, shown.file)
            assert.equals(path, touched) -- retention goes by last view
            assert.equals(1, #fetches)
            assert.equals(config.image_block_timeout, fetches[1].block_timeout)
            assert.equals(config.image_total_timeout, fetches[1].total_timeout)
        end)
    end)

    it("treats a web page in place of an image as dead and never caches it", function()
        with_disk(function()
            local instance = ui.new()
            local shown
            package.loaded["ui/uimanager"].show = function(_, w) shown = w end
            local fetches = 0
            instance.session.get = function()
                fetches = fetches + 1
                return { kind = "ok", code = 200, body = "\n<!DOCTYPE html><html>removed</html>" }
            end
            for _i = 1, 2 do
                instance:open_image("https://img.fixture.invalid/gone.png", "[linked image: gone.png]")
                assert.equals("[dead image: gone.png]", shown.text)
            end
            assert.equals(2, fetches)
        end)
    end)
end)

describe("wave B: lists and bookmarks", function()
    local function capture_button_labels(captured)
        local labels = {}
        for _row, buttons in ipairs(captured.buttons) do
            for _i, button in ipairs(buttons) do
                labels[#labels + 1] = button.text
            end
        end
        return labels
    end

    it("the hold menu matches thread state conditions", function()
        local buttondialog = require("ui/widget/buttondialog")
        local captured
        buttondialog.new = function(_, options)
            captured = options
            return options
        end

        local instance_never = ui.new()
        instance_never:thread_hold_menu({ id = "1", title = "T" }, "forum")
        local labels = capture_button_labels(captured)
        assert.truthy(has_text(labels, "Mark read"))
        assert.falsy(has_text(labels, "Mark unread"))
        assert.falsy(has_text(labels, "Open at first unread"))
        assert.truthy(has_text(labels, "Add bookmark"))
        assert.falsy(has_text(labels, "Remove bookmark"))

        local instance_seen = ui.new()
        instance_seen:thread_hold_menu({ id = "2", title = "T", unread_count = 3, replies = 50 }, "forum")
        labels = capture_button_labels(captured)
        assert.truthy(has_text(labels, "Mark unread"))
        assert.falsy(has_text(labels, "Mark read"))
        assert.truthy(has_text(labels, "Open at first unread"))
        assert.truthy(has_text(labels, "Open last page (2)"))
    end)

    it("tap branches: continue for unread threads, browse otherwise", function()
        local instance = ui.new()
        local opened
        instance.open_thread = function(self, _thread, opts) opened = opts end
        local parsed = { threads = {}, announcements = {} }

        instance:list_item_tapped({ thread = { id = "9", unread_count = 2 } },
            parsed, 1, "t", "forum", "46", "url")
        assert.equals("continue", opened.mode)
        instance:list_item_tapped({ thread = { id = "9", is_read = true } },
            parsed, 1, "t", "forum", "46", "url")
        assert.equals("browse", opened.mode)
        instance:list_item_tapped({ thread = { id = "9" } },
            parsed, 1, "t", "forum", "46", "url")
        assert.equals("browse", opened.mode)
        instance:list_item_tapped({ thread = { id = "9", is_read = true } },
            parsed, 1, "t", "bookmarks", nil, "url")
        assert.equals("continue", opened.mode)
    end)

    it("a fresh cache renders with no fetch; force bypasses; stale renders and refetches", function()
        local instance = ui.new()
        local parsed = { threads = {}, announcements = {}, pagination = { total_pages = 2 } }
        instance.cache:put("forumlist:46:1", parsed)
        local fetched = 0
        instance.session.get = function()
            fetched = fetched + 1
            return { kind = "ok", code = 200, body = "" }
        end
        local shown
        package.loaded["ui/uimanager"].show = function(_, w) shown = w end

        instance:show_thread_list("46", 1, "T")
        assert.equals(0, fetched)
        assert.is_not_nil(shown)

        instance.cache.entries["forumlist:46:1"].stored_at = os.time() - 1000
        instance:show_thread_list("46", 1, "T")
        assert.equals(1, fetched)

    end)
end)

describe("wave B: forums index", function()
    it("tapping a plain forum row opens that forum's list", function()
        local instance = ui.new()
        local menu_options
        package.loaded["ui/widget/menu"].new = function(_, options)
            menu_options = options
            return options
        end
        local opened
        instance.show_thread_list = function(self, forum_id, _page, title)
            opened = { forum_id = forum_id, title = title }
        end
        local flat = {
            { id = "1", title = "General", depth = 0, has_threads = true },
            { id = "26", title = "Sub Forum", depth = 1 },
            { id = "46", title = "Fixtures", depth = 0, has_threads = true },
        }
        instance:render_forum_index(flat)

        -- the plain row (last item) must carry the forum id the tap reads
        local plain = menu_options.item_table[#menu_options.item_table]
        assert.equals("46", plain.forum_id)
        menu_options.onMenuSelect(menu_options, plain)
        assert.equals("46", opened.forum_id)
        assert.equals("Fixtures", opened.title)

        -- a group header tap toggles collapse instead of opening
        local group = menu_options.item_table[2]
        assert.is_truthy(group.group)
        menu_options.onMenuSelect(menu_options, group)
        assert.is_truthy(instance.forums_state.collapsed["1"])
    end)
end)

describe("browsing state", function()
    -- A UI whose menus and fetches are recorded, and that answers every
    -- fetch with body.
    local function recorded(body, result_extra)
        local instance = ui.new()
        local log = { menus = {}, closed = {}, urls = {} }
        instance.session.has_session = function() return true end
        instance.session.get = function(_, url)
            log.urls[#log.urls + 1] = url
            local result = { kind = "ok", code = 200, body = body }
            for key, value in pairs(result_extra or {}) do result[key] = value end
            return result
        end
        package.loaded["ui/widget/menu"].new = function(_, options)
            if options.item_table then log.menus[#log.menus + 1] = options end
            return options
        end
        package.loaded["ui/uimanager"].close = function(_, w)
            if w then log.closed[w] = true end
        end
        return instance, log
    end

    local function titles(menu)
        local out = {}
        for _i, item in ipairs(menu.item_table) do out[#out + 1] = item.text end
        return table.concat(out, "|")
    end

    local function seed_lists(instance)
        instance.cache:put("bookmarks:1", { threads = {} })
        instance.cache:put("forumlist:46:1", { threads = {} })
        instance.cache:put("index", {})
    end

    local function assert_lists_forgotten(instance)
        assert.is_nil(instance.cache:get("bookmarks:1"))
        assert.is_nil(instance.cache:get("forumlist:46:1"))
        assert.is_not_nil(instance.cache:get("index"))
    end

    local function page(name)
        local file = io.open("spec/fixtures/" .. name, "r")
        local html = file:read("*a")
        file:close()
        return html
    end

    local OLD_INDEX = { { id = "9", title = "Old Forum", depth = 0, has_threads = true } }

    it("bookmarks ask for a login before any fetch", function()
        local instance, log = recorded("")
        instance.session.has_session = function() return false end
        local resume
        instance.prompt_login = function(_, then_run) resume = then_run end
        instance:show_bookmarks(1)
        assert.equals(0, #log.urls)
        resume()
        assert.equals(1, #log.urls)
        assert.matches("bookmarkthreads%.php", log.urls[1])
    end)

    it("refreshing the forum list shows the refreshed list", function()
        local instance, log = recorded(page("index.json"))
        instance.cache:put("index", OLD_INDEX)
        instance:show_forum_index({ force = true })
        assert.equals(2, #log.menus)
        assert.matches("Old Forum", titles(log.menus[1]))
        assert.is_true(log.closed[log.menus[1]])
        assert.matches("General Discussion", titles(log.menus[2]))
        assert.falsy(titles(log.menus[2]):find("Old Forum"))
    end)

    it("a late forum index never replaces what the reader opened meanwhile", function()
        local instance, log = recorded(page("index.json"))
        instance.cache:put("index", OLD_INDEX)
        local pending
        instance.when_online = function(_, action) pending = action end
        instance:show_forum_index({ force = true })
        instance._list_token = nil -- what opening a thread does
        pending()
        assert.equals(1, #log.menus)
        assert.is_nil(log.closed[log.menus[1]])
        assert.matches("General Discussion", instance.cache:get("index")[1].title)
    end)

    it("the favorites header and rows keep the forum list open", function()
        local instance, log = recorded("")
        instance.forums_state.favorites = { "9" }
        instance:render_forum_index(OLD_INDEX)
        local menu = log.menus[1]
        assert.equals("Favorites:", menu.item_table[2].text)
        menu.onMenuSelect(menu, menu.item_table[2])
        assert.is_nil(log.closed[menu])
        local opened
        instance.show_thread_list = function(_, id) opened = id end
        menu.onMenuSelect(menu, menu.item_table[3])
        assert.equals("9", opened)
        assert.is_nil(log.closed[menu])
    end)

    -- Each flow, and what it has to fetch.
    local fetching_flows = {
        ["Fetching threads…"] = function(instance) instance:show_bookmarks(1) end,
        ["Fetching announcement…"] = function(instance) instance:open_announcement("46", { title = "a" }) end,
        ["Fetching thread…"] = function(instance) instance:open_thread({ id = "1" }, {}) end,
        ["Fetching BBcode…"] = function(instance) instance:copy_post_bbcode({}, { id = "1" }) end,
        ["Fetching image…"] = function(instance) instance:open_image("https://img.fixture.invalid/a.png") end,
    }

    it("loading toasts are painted before the fetch and gone right after it", function()
        for text, run in pairs(fetching_flows) do
            for _i, kind in ipairs({ "ok", "http_error" }) do
                local instance = recorded("")
                local events = {}
                local uimanager = package.loaded["ui/uimanager"]
                uimanager.show = function(_, w)
                    if w.text == text then
                        assert.is_nil(w.timeout)
                        events[#events + 1] = "show"
                    else
                        events[#events + 1] = "result"
                    end
                end
                uimanager.forceRePaint = function() events[#events + 1] = "paint" end
                uimanager.close = function(_, w)
                    if w and w.text == text then events[#events + 1] = "close" end
                end
                instance.session.get = function()
                    events[#events + 1] = "fetch"
                    return { kind = kind, code = 500, body = "" }
                end
                run(instance)
                assert.same({ "show", "paint", "fetch", "close", "result" }, events, text .. " " .. kind)
            end
        end
    end)

    it("clears the session only once confirmed", function()
        local instance = recorded("")
        local cleared, confirm = false, nil
        instance.session.jar.clear_session = function() cleared = true end
        package.loaded["ui/uimanager"].show = function(_, w) if w.ok_callback then confirm = w end end
        instance:clear_session()
        assert.is_false(cleared)
        confirm.ok_callback()
        assert.is_true(cleared)
    end)

    it("one poster's posts: filtered page turns, a safe menu, and the way back", function()
        local file = io.open("spec/fixtures/postspage.html", "r")
        local html = file:read("*a")
        file:close()
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = false
        local buttondialog = require("ui/widget/buttondialog")
        local rows
        buttondialog.new = function(_, options)
            rows = options.buttons or rows -- toasts share the stub
            return options
        end
        local clipboard
        package.loaded["device"].input.setClipboardText = function(text) clipboard = text end
        local function labels()
            local out = {}
            for _, row in ipairs(rows) do
                for _, button in ipairs(row) do out[#out + 1] = button.text end
            end
            return table.concat(out, "|")
        end

        local instance = ui.new()
        local view
        package.loaded["ui/uimanager"].show = function(_, w) if w.posts then view = w end end
        local urls = {}
        instance.session.get = function(_, url)
            urls[#urls + 1] = url
            return { kind = "ok", code = 200, body = html }
        end
        instance:open_thread({ id = "4231003", title = "T" }, { page = 2 })
        assert.is_nil(urls[1]:find("userid", 1, true))
        local whole, held = view, view.posts[2]
        local page = whole.page

        whole.on_post_hold(held)
        assert.equals("Show only posts by " .. held.author_name, rows[2][1].text)
        assert.matches("Mark read to here", labels())
        rows[2][1].callback()
        assert.is_true(whole.discarded)
        assert.matches("pagenumber=1&noseen=1&userid=" .. held.author_id .. "$", urls[2])
        assert.equals(1, view.title:find(held.author_name .. " only: ", 1, true))

        -- every kind of page change keeps the filter and leaves read state be
        view.on_page_action("jump", 3)
        view.total_pages = 9
        view.on_page_action("nextpage")
        for i = 2, #urls do
            assert.matches("&perpage=40&", urls[i])
            assert.matches("&noseen=1&userid=" .. held.author_id .. "$", urls[i])
            assert.is_nil(urls[i]:find("goto=", 1, true))
        end
        assert.is_true(#urls >= 3)

        -- filtered numbers are not the thread's: no marking, no page links
        view.on_post_hold(view.posts[1])
        assert.is_nil(labels():find("Mark read to here", 1, true))
        rows[1][1].callback()
        assert.matches("goto=post&postid=" .. view.posts[1].id, clipboard)

        assert.equals("Show all posts", rows[2][1].text)
        rows[2][1].callback()
        assert.matches("pagenumber=" .. page .. "&noseen=1$", urls[#urls])
        assert.equals(held.index, view.jump_index)
        assert.is_nil(view.filter)
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = nil
    end)

    it("a filter never continues a thread, which would mark it read", function()
        local instance = ui.new()
        local asked
        instance.session.get = function(_, url)
            asked = url
            return { kind = "error", message = "stop here" }
        end
        instance:open_thread({ id = "42" }, { mode = "continue", filter = { user_id = "7", name = "x" } })
        assert.matches("&noseen=1&userid=7$", asked)
        assert.is_nil(asked:find("goto=", 1, true))
    end)

    it("a post without a known poster offers no filter", function()
        local buttondialog = require("ui/widget/buttondialog")
        local rows
        buttondialog.new = function(_, options) rows = options.buttons return options end
        ui.new():show_post_menu({ thread = { id = "42" }, thread_id = "42", page = 1 },
            { id = "77", index = 5, body_html = "words" })
        assert.equals(1, #rows)
    end)

    it("a page turn replaces the view; a failed one leaves it alone", function()
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = false
        local instance, log = recorded(page("postspage.html"))
        local views = {}
        package.loaded["ui/uimanager"].show = function(_, w) if w.posts then views[#views + 1] = w end end
        instance:open_thread({ id = "1" }, { page = 1 })
        views[1].on_page_action("nextpage")
        assert.equals(2, #views)
        assert.is_true(views[1].discarded) -- this is what stops its avatar fetches
        assert.is_true(log.closed[views[1]])
        assert.is_false(views[2].discarded)

        instance.session.get = function() return { kind = "transport_error", error = "offline" } end
        views[2].on_page_action("jump", 5)
        assert.equals(2, #views)
        assert.is_false(views[2].discarded)
        assert.is_nil(log.closed[views[2]])

        instance.session.get = function() return { kind = "ok", body = "<p>no posts</p>" } end
        views[2].on_page_action("jump", 5)
        assert.is_false(views[2].discarded)
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = nil
    end)

    it("post text follows the font size setting", function()
        local store = package.loaded["luasettings"].__store
        store["saforums_fetch_avatars"] = false
        local function sizes_at(setting)
            store["saforums_font_size"] = setting
            local instance = recorded(page("postspage.html"))
            local view
            package.loaded["ui/uimanager"].show = function(_, w) if w.posts then view = w end end
            instance:open_thread({ id = "1" }, {})
            local found = {}
            local function walk(node)
                if type(node) ~= "table" then return end
                if node.text and node.face then found[node.text] = node.face.size end
                for _i, child in ipairs(node) do walk(child) end
                walk(node.content)
            end
            walk(view[1])
            local body
            for text, size in pairs(found) do
                if text:find("The newest reply", 1, true) then body = size end
            end
            return { body, found["joined Jan 9, 2020"], found["Poster Five  [OP]"] }
        end
        assert.same({ 14, 11, 16 }, sizes_at(nil))
        assert.same({ 20, 17, 22 }, sizes_at(20))
        assert.same({ 22, 19, 24 }, sizes_at(99)) -- a hand-edited file stays usable
        store["saforums_font_size"] = nil
        store["saforums_fetch_avatars"] = nil
    end)

    it("opening an announcement cancels a pending list swap", function()
        local instance = recorded('<table><tr><td class="postbody">words</td></tr></table>')
        instance._list_token = {}
        instance:open_announcement("46", { title = "a" })
        assert.is_nil(instance._list_token)
    end)

    it("continuing a thread drops the cached lists; browsing keeps them", function()
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = false
        local instance = recorded(page("postspage.html"))
        seed_lists(instance)
        instance:open_thread({ id = "1" }, { page = 1, mode = "browse" })
        assert.is_not_nil(instance.cache:get("bookmarks:1"))
        instance:open_thread({ id = "1" }, { mode = "continue" })
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = nil
        assert_lists_forgotten(instance)
    end)

    it("marking read to a post drops the cached lists", function()
        local instance = recorded("")
        instance.session.request = function() return { kind = "ok" } end
        seed_lists(instance)
        instance:mark_read_to_here({ thread_id = "1", set_seen_up_to = function() end }, { index = 3 })
        assert_lists_forgotten(instance)
    end)

    it("posts without a number open fine and offer no mark-read", function()
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = false
        local html = page("postspage.html"):gsub(' data%-idx="%d"', "")
        local instance = recorded(html, { jump_index = 3 })
        local shown
        package.loaded["ui/uimanager"].show = function(_, w) if w.posts then shown = w end end
        instance:open_thread({ id = "1" }, { mode = "continue" })
        package.loaded["luasettings"].__store["saforums_fetch_avatars"] = nil
        assert.is_true(shown.posts[2].seen)
        assert.is_false(shown.posts[3].seen)

        local posted = false
        instance.session.request = function() posted = true return { kind = "ok" } end
        instance:mark_read_to_here(shown, shown.posts[1])
        assert.is_false(posted)

        local dialog
        package.loaded["ui/widget/buttondialog"].new = function(_, options) dialog = options return options end
        instance:show_post_menu(shown, shown.posts[1])
        for _i, button in ipairs(dialog.buttons[1]) do
            assert.are_not.equal("Mark read to here", button.text)
        end
    end)
end)

describe("wave B: back-stack", function()
    it("thread taps keep the list stacked beneath; other taps still close it", function()
        local instance = ui.new()
        local menu_options
        package.loaded["ui/widget/menu"].new = function(_, options)
            menu_options = options
            return options
        end
        local closed_count, list_menu = 0, nil
        package.loaded["ui/uimanager"].close = function(_, w)
            if w == list_menu then closed_count = closed_count + 1 end -- not the toast
        end
        local opened
        instance.open_thread = function(self, _thread, opts) opened = opts end
        local parsed = {
            threads = { { title = "T", unread_count = 1 } },
            announcements = {},
            pagination = { total_pages = 1 },
        }

        instance:render_list_page(parsed, 1, "T", "forum", "46", "url")
        list_menu = menu_options
        local thread_item = menu_options.item_table[2]
        assert.is_truthy(thread_item.keep_menu)
        list_menu.onMenuSelect(list_menu, thread_item)
        assert.equals("continue", opened.mode)
        assert.equals(0, closed_count) -- the list stays beneath the thread

        list_menu.onMenuSelect(list_menu, list_menu.item_table[1]) -- Refresh
        assert.equals(1, closed_count)
    end)
end)

describe("stub hygiene", function()
    it("the recording uimanager survives every override above", function()
        local uimanager = package.loaded["ui/uimanager"]
        for _, name in ipairs({ "show", "close" }) do
            local before = #uimanager.calls
            uimanager[name](uimanager, {})
            assert.equals(name, (uimanager.calls[before + 1] or {})[1])
        end
    end)

    it("no spec leaks its locals into the global table", function()
        assert.is_nil(rawget(_G, "instance_never"))
        assert.is_nil(rawget(_G, "instance_seen"))
    end)
end)
