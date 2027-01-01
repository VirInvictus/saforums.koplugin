require("spec.stubs")

-- The module wants KOReader's lfs; delegate the stub to the system one.
package.preload["libs/libkoreader-lfs"] = function()
    return require("lfs")
end

local lfs = require("lfs") -- system lfs is fine in tests; plugin uses libkoreader-lfs on device
local avatars = require("saforums.avatars")

local function fake_session()
    local s = { fetches = {} }
    function s:get(url, opts)
        s.fetches[#s.fetches + 1] = { url = url, opts = opts }
        if url:find("broken") then
            return { kind = "http_error", code = 404 }
        end
        return { kind = "ok", body = "\137PNG\r\n\x1a\n-fake-bytes" }
    end
    return s
end

describe("avatars", function()
    local dir

    before_each(function()
        dir = os.tmpname()
        os.remove(dir)
        lfs.mkdir(dir)
    end)

    after_each(function()
        os.remove(dir .. "/103.gif")
        os.remove(dir)
    end)

    it("maps source extensions to mime types", function()
        assert.equals("image/gif", avatars.mime_for("https://fi.invalid/a/103.gif"))
        assert.equals("image/jpeg", avatars.mime_for("https://fi.invalid/a/x.JPG?query=1"))
        assert.equals("image/png", avatars.mime_for("https://fi.invalid/a/mystery"))
    end)

    it("fetches on miss, stores raw bytes keyed by user id", function()
        local session = fake_session()
        local path = avatars.ensure(dir, session, "103", "https://fi.fixture.invalid/avatars/103.gif")
        assert.equals(dir .. "/103.gif", path)
        local handle = io.open(path, "rb")
        local bytes = handle:read("*a")
        handle:close()
        assert.equals("\137PNG\r\n\x1a\n-fake-bytes", bytes)
        assert.is_true(session.fetches[1].opts.raw)
    end)

    it("serves repeat posters from cache without fetching", function()
        local session = fake_session()
        local first = avatars.ensure(dir, session, "103", "https://fi.fixture.invalid/avatars/103.gif")
        local second = avatars.ensure(dir, session, "103", "https://fi.fixture.invalid/avatars/103.gif")
        assert.equals(first, second)
        assert.equals(1, #session.fetches)
    end)

    it("returns nil on fetch failure without writing a cache entry", function()
        local session = fake_session()
        local path = avatars.ensure(dir, session, "9", "https://fi.fixture.invalid/broken/9.gif")
        assert.is_nil(path)
        assert.is_nil(lfs.attributes(dir .. "/9.gif", "mode"))
    end)

    it("returns nil politely when there is nothing to fetch", function()
        local session = fake_session()
        assert.is_nil(avatars.ensure(dir, session, nil, "https://fi.fixture.invalid/x.gif"))
        assert.is_nil(avatars.ensure(dir, session, "103", nil))
        assert.equals(0, #session.fetches)
    end)
end)

describe("avatars disk-only mode (v0.5.2 default)", function()
    local dir

    before_each(function()
        dir = os.tmpname()
        os.remove(dir)
        lfs.mkdir(dir)
    end)

    after_each(function()
        os.remove(dir .. "/103.gif")
        lfs.rmdir(dir)
    end)

    -- The pass froze e-ink devices while each fetch blocked the UI
    -- thread; disk-only mode must provably never touch the network.
    local function refusing_session()
        return {
            get = function()
                error("the network must not be touched in disk-only mode")
            end,
        }
    end

    it("serves a cached avatar without the network", function()
        local handle = io.open(dir .. "/103.gif", "w")
        handle:write("cached-bytes")
        handle:close()
        local path = avatars.ensure(dir, refusing_session(), "103",
            "https://fi.fixture.invalid/avatars/103.gif", { fetch = false })
        assert.equals(dir .. "/103.gif", path)
    end)

    it("returns nil on a cache miss without the network", function()
        assert.is_nil(avatars.ensure(dir, refusing_session(), "103",
            "https://fi.fixture.invalid/avatars/103.gif", { fetch = false }))
        assert.is_nil(lfs.attributes(dir .. "/103.gif", "mode"))
    end)
end)

describe("avatars fetch-budget filter", function()
    it("keeps real avatars, drops custom-title art and post icons", function()
        assert.is_truthy(avatars.is_avatar_candidate("https://fi.somethingawful.com/avatars/103.gif"))
        assert.is_truthy(avatars.is_avatar_candidate("https://i.somethingawful.com/images/u/x.png"))
        assert.is_false(avatars.is_avatar_candidate("https://fi.somethingawful.com/customtitles/title-x.gif"))
        assert.is_false(avatars.is_avatar_candidate("https://fi.somethingawful.com/posticons/7.gif"))
        assert.is_false(avatars.is_avatar_candidate(nil))
    end)
end)

describe("avatar cache safety", function()
    local root, dir
    local src = "https://fi.fixture.invalid/avatars/103.gif"

    before_each(function()
        root = os.tmpname()
        os.remove(root)
        lfs.mkdir(root)
        dir = root .. "/avatars"
    end)

    after_each(function()
        for _, base in ipairs({ dir, root }) do
            if lfs.attributes(base, "mode") then
                for entry in lfs.dir(base) do
                    if entry ~= "." and entry ~= ".." then os.remove(base .. "/" .. entry) end
                end
                lfs.rmdir(base)
            end
        end
    end)

    local function read(path)
        local handle = assert(io.open(path, "rb"))
        local bytes = handle:read("*a")
        handle:close()
        return bytes
    end

    it("store writes the bytes, creating the directory, and leaves no temp file", function()
        assert.equals(dir .. "/103.gif", avatars.store(dir, "103", src, "GIFDATA"))
        assert.equals("GIFDATA", read(dir .. "/103.gif"))
        assert.is_nil(lfs.attributes(dir .. "/103.gif.tmp", "mode"))
        assert.equals(dir .. "/103.gif", avatars.store(dir, 103, src, "NEWER"))
        assert.equals("NEWER", read(dir .. "/103.gif"))
    end)

    it("store refuses missing arguments and empty bodies", function()
        assert.is_nil(avatars.store(nil, "103", src, "x"))
        assert.is_nil(avatars.store(dir, nil, src, "x"))
        assert.is_nil(avatars.store(dir, "103", nil, "x"))
        assert.is_nil(avatars.store(dir, "103", src, nil))
        assert.is_nil(avatars.store(dir, "103", src, ""))
        assert.is_nil(lfs.attributes(dir, "mode"))
    end)

    it("ids that are not numbers never reach the disk or the network", function()
        for _, id in ipairs({ "../escaped", "1/2", "", "12x", "../../3" }) do
            local session = fake_session()
            assert.is_nil(avatars.store(dir, id, src, "x"), id)
            assert.is_nil(avatars.ensure(dir, session, id, src), id)
            assert.equals(0, #session.fetches)
        end
        assert.is_nil(lfs.attributes(root .. "/escaped.gif", "mode"))
        assert.is_nil(lfs.attributes(dir, "mode"))
    end)

    it("an empty cached file is a miss, and the refetch replaces it", function()
        lfs.mkdir(dir)
        assert(io.open(dir .. "/103.gif", "w")):close()
        assert.is_nil(avatars.ensure(dir, fake_session(), "103", src, { fetch = false }))
        local session = fake_session()
        assert.equals(dir .. "/103.gif", avatars.ensure(dir, session, "103", src))
        assert.equals(1, #session.fetches)
        assert.is_true(#read(dir .. "/103.gif") > 0)
    end)

    it("a failed rename keeps the old face and cleans up", function()
        avatars.store(dir, "103", src, "OLD")
        local real_rename = os.rename
        os.rename = function() return nil, "no space" end
        local result = avatars.store(dir, "103", src, "NEW")
        os.rename = real_rename
        assert.is_nil(result)
        assert.equals("OLD", read(dir .. "/103.gif"))
        assert.is_nil(lfs.attributes(dir .. "/103.gif.tmp", "mode"))
    end)
end)
