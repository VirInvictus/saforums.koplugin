--[[
Where the plugin keeps things: its settings file and its data directory.
--]]

local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

local config = require("saforums.config")
local diskcache = require("saforums.diskcache")

local store = {}

function store.open_settings()
    return LuaSettings:open(
        ("%s/%s"):format(DataStorage:getSettingsDir(), "saforums_settings.lua"))
end

--- The plugin's directory under the device data dir (avatars, viewed
--- images). Not created yet; see ensure_dir.
function store.data_dir()
    return (DataStorage:getFullDataDir() or DataStorage:getDataDir()) .. "/saforums"
end

--- A directory inside the data dir, created on demand; nil when the disk
--- refuses.
function store.ensure_dir(name)
    local root = diskcache.ensure_dir(store.data_dir())
    return root and diskcache.ensure_dir(root .. "/" .. name)
end

--- The reader's post font size, within what the view can lay out.
function store.font_size(settings)
    local size = tonumber(settings:readSetting("saforums_font_size")) or config.font_size_default
    return math.max(config.font_size_min, math.min(config.font_size_max, size))
end

return store
