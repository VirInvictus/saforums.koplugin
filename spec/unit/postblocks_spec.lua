require("spec.stubs")

local postblocks = require("saforums.postblocks")

-- every text block opens with TextBoxWidget's PTF header marker
local function text_of(block)
    return block.text:sub(#postblocks.PTF_HEADER + 1)
end

describe("postblocks", function()
    it("splits br-separated lines into paragraph blocks with bold markers", function()
        local blocks = postblocks.parse("plain line<br/><b>bold line</b><br/>tail")
        assert.equals(3, #blocks)
        assert.equals("para", blocks[1].type)
        assert.equals("plain line", text_of(blocks[1]))
        assert.equals(
            postblocks.BOLD_START .. "bold line" .. postblocks.BOLD_END,
            text_of(blocks[2]))
        assert.equals("tail", text_of(blocks[3]))
        -- every block opens with the PTF header TextBoxWidget expects
        for _, block in ipairs(blocks) do
            assert.matches("^" .. postblocks.PTF_HEADER, block.text)
        end
    end)

    it("decodes entities and collapses source whitespace", function()
        local blocks = postblocks.parse("caf&amp;eacute   with\n\n    gaps   and&nbsp;nbsp")
        assert.equals(1, #blocks)
        assert.equals("caf&eacute with gaps and nbsp", text_of(blocks[1]))
    end)

    it("extracts quotes with their headers, nesting flattens", function()
        local html = "<blockquote><h4>kirbysuperstar posted:</h4>" ..
            "outer words<blockquote><h4>inner posted:</h4>inner words</blockquote></blockquote>"
        local blocks = postblocks.parse(html)
        assert.equals("quote", blocks[1].type)
        assert.equals("kirbysuperstar posted:", blocks[1].header)
        -- the nested quote's markers flatten into the outer text
        assert.matches("inner posted:", blocks[1].text)
        assert.matches("inner words", blocks[1].text)
    end)

    it("keeps bold inside quotes", function()
        local html = "<blockquote><h4>x posted:</h4>see <b>this</b> now</blockquote>"
        local blocks = postblocks.parse(html)
        assert.matches(postblocks.BOLD_START .. "this" .. postblocks.BOLD_END, blocks[1].text)
    end)

    it("turns image placeholders into image blocks, carrying the source URL", function()
        local blocks = postblocks.parse(
            'hello<span class="imgref" src="https://img.fixture.invalid/pic.png">[image: pic.png]</span>bye')
        assert.equals(3, #blocks)
        assert.equals("image", blocks[2].type)
        assert.equals("[image: pic.png]", blocks[2].label)
        assert.equals("https://img.fixture.invalid/pic.png", blocks[2].src)
    end)

    it("anchors site-relative attachment srcs to the base URL", function()
        -- Device finding 2026-10-24: attachment images carry a relative
        -- src (attachment.php?attachmentid=N); the viewer fetches absolute
        -- URLs, so an unresolved relative meant "invalid host 'nil'".
        local blocks = postblocks.parse(
            'x<span class="imgref" src="attachment.php?attachmentid=960256">[image: cat.jpg]</span>')
        assert.equals("https://forums.somethingawful.com/attachment.php?attachmentid=960256",
            blocks[2].src)
    end)

    it("resolves image sources the way a browser would", function()
        local function src_of(src)
            return postblocks.parse(
                '<span class="imgref" src="' .. src .. '">[image: x]</span>')[1].src
        end
        assert.equals("https://cdn.fixture.invalid/i?a=1&b=2", src_of("https://cdn.fixture.invalid/i?a=1&amp;b=2"))
        assert.equals("https://cdn.fixture.invalid/x.png", src_of("//cdn.fixture.invalid/x.png"))
        assert.equals("https://forums.somethingawful.com/attachment.php?attachmentid=42&stc=1",
            src_of("/attachment.php?attachmentid=42&amp;stc=1"))
        assert.is_nil(src_of(""))
        assert.is_nil(src_of("data:image/png;base64,AAAA"))
    end)

    it("turns embed placeholders into embed blocks", function()
        local blocks = postblocks.parse(
            'word<span class="embedref">[tweet: @someone]</span>')
        assert.equals(2, #blocks)
        assert.equals("embed", blocks[2].type)
        assert.equals("[tweet: @someone]", blocks[2].label)
    end)

    it("returns no blocks for an empty body", function()
        assert.equals(0, #postblocks.parse(""))
        assert.equals(0, #postblocks.parse(nil))
    end)

    it("extracts spoiler spans into spoiler blocks without the markers", function()
        local blocks = postblocks.parse('before<span class="spoiler">[spoiler] shh [/spoiler]</span>after')
        assert.equals(3, #blocks)
        assert.equals("spoiler", blocks[2].type)
        assert.equals("shh", text_of(blocks[2]))
        assert.equals("before", text_of(blocks[1]))
        assert.equals("after", text_of(blocks[3]))
    end)

    it("keeps spoiler text without markers when the wrappers are missing", function()
        local blocks = postblocks.parse('<span class="spoiler">barely marked</span>')
        assert.equals(1, #blocks)
        assert.equals("spoiler", blocks[1].type)
        assert.equals("barely marked", text_of(blocks[1]))
    end)
end)

describe("postblocks mentions", function()
    it("bold-marks bare occurrences of the username", function()
        local blocks = postblocks.parse("hey Brandon look at this", { username = "Brandon" })
        assert.equals(1, #blocks)
        assert.equals("hey " .. postblocks.BOLD_START .. "Brandon" .. postblocks.BOLD_END
            .. " look at this", text_of(blocks[1]))
    end)

    it("matches case-insensitively but not inside words", function()
        local blocks = postblocks.parse("Brandonaise, then BRANDON appears", { username = "Brandon" })
        assert.equals(1, #blocks)
        assert.equals("Brandonaise, then "
            .. postblocks.BOLD_START .. "BRANDON" .. postblocks.BOLD_END .. " appears",
            text_of(blocks[1]))
    end)

    it("marks punctuation-adjacent mentions", function()
        local blocks = postblocks.parse("(Brandon), said so", { username = "Brandon" })
        assert.equals(1, #blocks)
        assert.matches(postblocks.BOLD_START .. "Brandon" .. postblocks.BOLD_END, text_of(blocks[1]))
    end)

    it("marks mentions inside quotes too", function()
        local blocks = postblocks.parse("<blockquote>ping Brandon now</blockquote>", { username = "Brandon" })
        assert.matches(postblocks.BOLD_START .. "Brandon" .. postblocks.BOLD_END, blocks[1].text)
    end)

    it("flags quote headers that cite the user", function()
        local you = postblocks.parse("<blockquote><h4>Brandon posted:</h4>words</blockquote>",
            { username = "Brandon" })
        assert.is_truthy(you[1].mentions_you)
        local other = postblocks.parse("<blockquote><h4>Someone posted:</h4>words</blockquote>",
            { username = "Brandon" })
        assert.is_falsy(other[1].mentions_you)
    end)
end)

describe("postblocks bold runs", function()
    local START, END = postblocks.BOLD_START, postblocks.BOLD_END

    it("opens quotes and spoilers with the header their markers need", function()
        for _, html in ipairs({
            "<blockquote>see <b>this</b></blockquote>",
            "<blockquote>see <b>this</b>",
            '<span class="spoiler">[spoiler] see <b>this</b> [/spoiler]</span>',
            '<span class="spoiler">[spoiler] see <b>this</b> [/spoiler]',
        }) do
            local block = postblocks.parse(html)[1]
            assert.equals(postblocks.PTF_HEADER .. "see " .. START .. "this" .. END, block.text, html)
        end
    end)

    it("keeps a mention inside a bold run from ending it", function()
        local blocks = postblocks.parse("<b>hello Brandon world</b>", { username = "Brandon" })
        assert.equals(START .. "hello Brandon world" .. END, text_of(blocks[1]))
    end)

    it("flattens nested bold tags", function()
        assert.equals(START .. "a b c" .. END,
            text_of(postblocks.parse("<b>a <strong>b</strong> c</b>")[1]))
        assert.equals(START .. "a b" .. END .. " c " .. START .. "d" .. END,
            text_of(postblocks.parse("<b>a <b>b</b></b> c <b>d</b>")[1]))
    end)
end)

describe("postblocks collapsed_text", function()
    -- A minimal stand-in for a TextBoxWidget laid out without XText:
    -- charlist plus the wrapped-line list the real widget builds.
    local function fake_tbox(text, line_ends)
        local chars = {}
        for i = 1, #text do
            chars[i] = text:sub(i, i)
        end
        local lines = {}
        local start = 1
        for _, end_offset in ipairs(line_ends) do
            lines[#lines + 1] = { offset = start, end_offset = end_offset }
            start = end_offset + 1
        end
        return { charlist = chars, vertical_string_list = lines }
    end

    it("returns nil when the quote fits within the line budget", function()
        assert.is_nil(postblocks.collapsed_text(fake_tbox("ab\ncd", { 3, 6 }), 3))
        assert.is_nil(postblocks.collapsed_text({ vertical_string_list = {} }, 3))
        assert.is_nil(postblocks.collapsed_text(nil, 3))
    end)

    it("cuts at the last line boundary inside the budget and reports the remainder", function()
        local text = "aaa bbb ccc ddd"
        local prefix, remaining = postblocks.collapsed_text(
            fake_tbox(text, { 3, 7, 11, 15 }), 3)
        assert.equals("aaa bbb ccc", prefix)
        assert.equals(1, remaining)
    end)

    -- The default on a device: charlist is the XText userdata, which has no
    -- numeric indices, and the markers have moved into a per-character mask.
    local function xtext_tbox(text, line_ends, bold_from, bold_to)
        local tbox = fake_tbox(text, line_ends)
        tbox._xtext = { getText = function(_, from, to) return text:sub(from, to) end }
        tbox.charlist = tbox._xtext
        if bold_from then
            tbox._ptf_char_is_bold = {}
            for i = bold_from, bold_to do tbox._ptf_char_is_bold[i] = true end
        end
        return tbox
    end

    it("reads the prefix out of an XText layout", function()
        local prefix, remaining = postblocks.collapsed_text(
            xtext_tbox("aaa bbb ccc ddd", { 3, 7, 11, 15 }), 3)
        assert.equals("aaa bbb ccc", prefix)
        assert.equals(1, remaining)
    end)

    it("rebuilds bold runs from the mask, balanced where the cut lands", function()
        local START, END = postblocks.BOLD_START, postblocks.BOLD_END
        -- bold covers "bbb ccc", and the cut lands inside it
        assert.equals(postblocks.PTF_HEADER .. "aaa " .. START .. "bbb" .. END,
            (postblocks.collapsed_text(xtext_tbox("aaa bbb ccc", { 3, 7, 11 }, 5, 11), 2)))
        -- and the same text through the plain charlist
        local plain = fake_tbox("aaa bbb ccc", { 3, 7, 11 })
        plain._ptf_char_is_bold = { [1] = true, [2] = true, [3] = true }
        assert.equals(postblocks.PTF_HEADER .. START .. "aaa" .. END .. " bbb",
            (postblocks.collapsed_text(plain, 2)))
    end)
end)

describe("postblocks hostile input", function()
    it("degrades an unclosed blockquote to a quote block instead of truncating", function()
        local blocks = postblocks.parse("<blockquote><h4>x posted:</h4>never closed and more words")
        assert.equals(1, #blocks)
        assert.equals("quote", blocks[1].type)
        assert.matches("never closed and more words", blocks[1].text)
    end)

    it("keeps rendering after an unmatched blockquote mid-body", function()
        local blocks = postblocks.parse("before<blockquote>unclosed<blockquote>nested tail")
        assert.is_true(#blocks >= 1)
        local last = blocks[#blocks]
        assert.matches("nested tail", last.text)
    end)

    it("falls back to plain text when a body yields no blocks", function()
        local blocks = postblocks.parse("<div><span></span></div>")
        assert.equals(0, #blocks) -- all-empty content stays empty

        local nonempty = postblocks.parse("<div>words survive</div>")
        assert.equals(1, #nonempty)
        assert.matches("words survive", nonempty[1].text)
    end)

    it("parses classed blockquotes", function()
        local blocks = postblocks.parse('<blockquote class="bbc-block"><h4>x posted:</h4>words</blockquote>')
        assert.equals("quote", blocks[1].type)
        assert.equals("x posted:", blocks[1].header)
        assert.matches("words", blocks[1].text)
    end)
end)

-- The native view sanitizes before parsing (raw site HTML enters the
-- pipeline); this pins the whole raw-to-blocks path.
describe("postblocks on raw site HTML", function()
    it("produces the full block set when the view sanitizes first", function()
        local posthtml = require("saforums.posthtml")
        local raw = 'text<br><span class="bbc-spoiler">shh</span><br>'
            .. '<img src="https://i.fixture.invalid/p.png" alt="pic">'
            .. '<blockquote class="bbc-block"><h4>x posted:</h4>quoted</blockquote>'
        local blocks = postblocks.parse(posthtml.sanitize_body(raw))
        local kinds = {}
        for _i, block in ipairs(blocks) do
            kinds[#kinds + 1] = block.type
        end
        assert.same({ "para", "spoiler", "image", "quote" }, kinds)
    end)

    local function parse_raw(raw)
        return postblocks.parse(require("saforums.posthtml").sanitize_body(raw))
    end

    it("shows punctuation as the poster typed it", function()
        assert.equals([[rock & roll "hi" <x> don't & café]],
            text_of(parse_raw("rock &amp; roll &quot;hi&quot; &lt;x&gt; don&apos;t & caf&eacute;")[1]))
        -- a poster writing about entities means the literal text
        assert.equals("type &lt; for <", text_of(parse_raw("type &amp;lt; for &lt;")[1]))
    end)

    it("carries query strings through to the image source", function()
        assert.equals("https://cdn.fixture.invalid/i?a=1&b=2",
            parse_raw('<img src="https://cdn.fixture.invalid/i?a=1&amp;b=2" alt="pic">')[1].src)
    end)

    it("keeps everything inside a spoiler that holds its own spans", function()
        local blocks = parse_raw('<span class="bbc-spoiler">first <span class="bbc-u">underline</span>'
            .. ' still hidden</span> after')
        assert.equals(2, #blocks)
        assert.equals("spoiler", blocks[1].type)
        assert.equals("first underline still hidden", text_of(blocks[1]))
        assert.equals("after", text_of(blocks[2]))
    end)

    it("hides the rest of the post behind a spoiler that never closes", function()
        local blocks = parse_raw('open <span class="bbc-spoiler">the <span class="bbc-u">butler</span> did it')
        assert.equals(2, #blocks)
        assert.equals("spoiler", blocks[2].type)
        assert.equals("the butler did it", text_of(blocks[2]))
    end)
end)
