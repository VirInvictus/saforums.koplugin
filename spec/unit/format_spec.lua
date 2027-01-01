require("spec.stubs")

-- No widget stubs: this module is what the lists and menus say, not how they
-- are drawn.
local format = require("saforums.format")

describe("format", function()
    it("permalinks follow the reference format", function()
        assert.equals(
            "https://forums.somethingawful.com/showthread.php?threadid=42&perpage=40&noseen=1#post77",
            format.post_permalink("42", 1, "77"))
        assert.equals(
            "https://forums.somethingawful.com/showthread.php?threadid=42&perpage=40&noseen=1&pagenumber=3#post77",
            format.post_permalink("42", 3, "77"))
    end)

    it("post links find their own page and mark nothing read", function()
        assert.equals(
            "https://forums.somethingawful.com/showthread.php?goto=post&postid=77&noseen=1",
            format.post_link("77"))
    end)

    it("copy post text strips the presentation markers", function()
        local text = format.post_plain_text({
            body_html = "<blockquote><h4>x posted:</h4>quoted <b>words</b></blockquote>tail",
        })
        assert.equals("x posted:\nquoted words\ntail", text)
    end)

    it("rich rows carry the secondary line, star letter, and unread badge", function()
        local item = format.thread_list_item({
            title = "A Thread", replies = 83, unread_count = 12,
            star = 1, last_post_author = "Killer",
        })
        assert.matches("^A Thread %[R%]", item.text)
        assert.matches("3 pages", item.text)
        assert.matches("83 replies", item.text)
        assert.matches("Killed by Killer", item.text)
        assert.equals("12", item.mandatory)
        assert.is_truthy(item.bold)
    end)

    it("read threads show killed-by, never-opened show posted-by", function()
        local read_item = format.thread_list_item(
            { title = "R", is_read = true, last_post_author = "Killer" })
        assert.matches("Killed by Killer", read_item.text)
        local new_item = format.thread_list_item(
            { title = "N", author_name = "Starter" })
        assert.matches("Posted by Starter", new_item.text)
    end)

    it("ratings render in the secondary line", function()
        local item = format.thread_list_item(
            { title = "T", rating_average = 4.0, rating_votes = 3 })
        assert.matches("4%.0 %(3 votes%)", item.text)
    end)

    it("the bookmark filter narrows rows client-side", function()
        local threads = {
            { title = "u", unread_count = 3 },
            { title = "r", is_read = true },
            { title = "s", star = 2 },
        }
        assert.equals(1, #format.filter_bookmarks(threads, "unread"))
        assert.equals(1, #format.filter_bookmarks(threads, "read"))
        assert.equals(1, #format.filter_bookmarks(threads, "star2"))
        assert.equals(3, #format.filter_bookmarks(threads, "all"))
    end)

    it("names every bookmark filter", function()
        assert.equals("all", format.bookmark_filter_label("all"))
        assert.equals("unread", format.bookmark_filter_label("unread"))
        assert.equals("read", format.bookmark_filter_label("read"))
        assert.equals("[R]", format.bookmark_filter_label("star1"))
    end)
end)
