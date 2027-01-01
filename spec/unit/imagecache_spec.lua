require("spec.stubs")

package.preload["libs/libkoreader-lfs"] = function()
    return require("lfs")
end

local lfs = require("lfs")
local config = require("saforums.config")
local imagecache = require("saforums.imagecache")

describe("imagecache", function()
    local dir

    before_each(function()
        dir = os.tmpname()
        os.remove(dir)
        lfs.mkdir(dir)
    end)

    after_each(function()
        for name in lfs.dir(dir) do os.remove(dir .. "/" .. name) end
        lfs.rmdir(dir)
    end)

    it("keeps look-alike URLs apart", function()
        local base = "https://cdn.fixture.invalid/" .. ("x"):rep(100)
        local one = imagecache.store(dir, base .. "/alpha.png", "ALPHA")
        local two = imagecache.store(dir, base .. "/bravo.png", "BRAVO")
        assert.are_not.equal(one, two)
        assert.equals(two, imagecache.path(dir, base .. "/bravo.png"))
        local file = io.open(two, "rb")
        assert.equals("BRAVO", file:read("*a"))
        file:close()
    end)

    it("names files so the viewer accepts them", function()
        assert.matches("%.png$", imagecache.path(dir,
            "https://forums.somethingawful.com/attachment.php?attachmentid=1"))
        assert.matches("%.gif$", imagecache.path(dir, "https://img.fixture.invalid/a.GIF?x=1"))
    end)

    it("makes room for a new image and never evicts it", function()
        local cap = config.image_cache_max_bytes
        config.image_cache_max_bytes = 10
        local old = imagecache.store(dir, "https://img.fixture.invalid/old.png", ("x"):rep(8))
        local new = imagecache.store(dir, "https://img.fixture.invalid/new.png", ("x"):rep(50))
        config.image_cache_max_bytes = cap
        assert.is_nil(lfs.attributes(old, "mode"))
        assert.equals(50, lfs.attributes(new, "size"))
    end)

    it("reports a disk that refuses", function()
        assert.is_nil(imagecache.store(dir .. "/nowhere", "https://img.fixture.invalid/a.png", "x"))
    end)

    it("tells a web page from an image", function()
        assert.is_true(imagecache.is_web_page("\n<!DOCTYPE html><html>"))
        assert.is_true(imagecache.is_web_page("<html><body>"))
        assert.is_false(imagecache.is_web_page("\137PNG\r\n"))
        assert.is_false(imagecache.is_web_page("<svg xmlns=''/>"))
    end)
end)
