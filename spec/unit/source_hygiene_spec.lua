-- Source hygiene for the device-facing files.
--
-- gettext's function is named `_`, so in any file where it is in scope a
-- `for _, x in ipairs(...)` loop shadows it with the loop index, and the
-- first `_("literal")` inside that loop body crashes with "attempt to call
-- local '_' (a number value)". That exact crash took down the thread list
-- on the first live pass (sticky threads hit the marker line). This spec
-- keeps the whole class out of the codebase: in gettext-scoped files,
-- loop placeholders must be named.

local GETTEXT_SCOPED_FILES = {
    "main.lua",
    "saforums/format.lua",
    "saforums/forums_ui.lua",
    "saforums/lists_ui.lua",
    "saforums/postcard.lua",
    "saforums/thread_ui.lua",
    "saforums/threadview.lua",
    "saforums/ui.lua",
}

--- The names a `for` clause on this line binds, or nil.
local function loop_names(line)
    return line:match("%f[%w_]for%s+([%w_%s,]-)%s+in%f[%W]")
        or line:match("%f[%w_]for%s+([%w_]+)%s*=")
end

local function shadows_gettext(line)
    for name in (loop_names(line) or ""):gmatch("[%w_]+") do
        if name == "_" then return true end
    end
    return false
end

local function read_file(path)
    local handle = io.open(path, "r")
    assert.is_truthy(handle, "could not read " .. path)
    local source = handle:read("*a")
    handle:close()
    return source
end

local function plugin_files()
    local lfs = require("lfs")
    local files = { "main.lua", "_meta.lua" }
    for entry in lfs.dir("saforums") do
        if entry:match("%.lua$") then files[#files + 1] = "saforums/" .. entry end
    end
    return files
end

describe("source hygiene", function()
    for _, file in ipairs(GETTEXT_SCOPED_FILES) do
        it(file .. " never shadows gettext's _ with a loop variable", function()
            local offenders = {}
            local line_no = 0
            for line in (read_file(file) .. "\n"):gmatch("([^\n]*)\n") do
                line_no = line_no + 1
                if shadows_gettext(line) then
                    offenders[#offenders + 1] = line_no .. ": " .. line
                end
            end
            assert.equals(0, #offenders,
                "underscore loop placeholders found (they shadow gettext):\n"
                .. table.concat(offenders, "\n"))
        end)
    end

    it("catches _ in any position of a for clause", function()
        for _, line in ipairs({
            "for _, x in ipairs(t) do", "for k, _ in pairs(t) do", "for a, _, c in f() do",
            "for _ = 1, 5 do", "if x then for k,_ in pairs(t) do",
        }) do
            assert.is_true(shadows_gettext(line), line)
        end
        for _, line in ipairs({
            "for _idx, x in ipairs(t) do", "for key_, _v in pairs(t) do", "for i = 1, _n do",
            "local _ = require('gettext')",
        }) do
            assert.is_false(shadows_gettext(line), line)
        end
    end)

    it("lists every file that puts gettext in scope", function()
        local listed = {}
        for _, file in ipairs(GETTEXT_SCOPED_FILES) do listed[file] = true end
        for _, file in ipairs(plugin_files()) do
            if file ~= "_meta.lua" and read_file(file):find('local _ = require("gettext")', 1, true) then
                assert.is_true(listed[file], file .. " is missing from GETTEXT_SCOPED_FILES")
            end
        end
    end)

    -- Every file, called or not: on the LuaJIT leg this is what rejects
    -- 5.3+ syntax before a Kindle does.
    it("every plugin file compiles on this interpreter", function()
        for _, file in ipairs(plugin_files()) do
            local chunk, err = loadfile(file)
            assert.is_truthy(chunk, err)
        end
    end)
end)
