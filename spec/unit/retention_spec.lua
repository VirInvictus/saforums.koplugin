require("spec.stubs")

-- Real files: retention is all about what is left on disk.
package.preload["libs/libkoreader-lfs"] = function()
    return require("lfs")
end

local lfs = require("lfs")
local retention = require("saforums.retention")

describe("retention", function()
    local dir

    -- Five 100-byte files, 1 the oldest, and a directory to leave alone.
    before_each(function()
        dir = os.tmpname()
        os.remove(dir)
        lfs.mkdir(dir)
        lfs.mkdir(dir .. "/sub")
        for i = 1, 5 do
            local path = dir .. "/" .. i .. ".png"
            local handle = io.open(path, "wb")
            handle:write(("x"):rep(100))
            handle:close()
            lfs.touch(path, 1700000000 + i * 60)
        end
    end)

    after_each(function()
        lfs.rmdir(dir .. "/sub")
        for i = 1, 5 do os.remove(dir .. "/" .. i .. ".png") end
        lfs.rmdir(dir)
    end)

    local function left()
        local out = {}
        for i = 1, 5 do
            if lfs.attributes(dir .. "/" .. i .. ".png", "mode") then out[#out + 1] = i end
        end
        return out
    end

    it("deletes the oldest files until the rest fit", function()
        assert.equals(2, retention.enforce(dir, 350))
        assert.same({ 3, 4, 5 }, left())
        assert.equals("directory", lfs.attributes(dir .. "/sub", "mode"))
    end)

    it("does nothing within the cap", function()
        assert.equals(0, retention.enforce(dir, 500))
        assert.same({ 1, 2, 3, 4, 5 }, left())
    end)

    it("counts a viewed file as recent", function()
        lfs.touch(dir .. "/1.png")
        retention.enforce(dir, 250)
        assert.same({ 1, 5 }, left())
    end)

    it("never deletes the file about to be shown", function()
        assert.equals(4, retention.enforce(dir, 50, dir .. "/2.png"))
        assert.same({ 2 }, left())
    end)

    it("survives a missing directory", function()
        assert.equals(0, retention.enforce(dir .. "/nowhere", 10))
    end)
end)
