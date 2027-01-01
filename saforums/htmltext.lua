--[[
Text helpers over parsed HTML nodes.

The html parser returns raw substrings: entities undecoded, whitespace from
the source formatting intact. Every text field the parsers surface (titles,
names, dates, counts) goes through text() so the rest of the plugin works
with clean UTF-8. Post bodies stay raw on purpose; posthtml owns them.
--]]

local cp1252 = require("saforums.cp1252")

local htmltext = {}

--- Named entities the site's pages use, by codepoint: punctuation and the
--- Windows-1252 letters, not the whole HTML5 table. The five XML ones are
--- syntax rather than text, so posthtml treats them separately.
htmltext.entity_codepoints = {
    nbsp = 0xA0, hellip = 0x2026, mdash = 0x2014, ndash = 0x2013,
    ldquo = 0x201C, rdquo = 0x201D, lsquo = 0x2018, rsquo = 0x2019,
    sbquo = 0x201A, bdquo = 0x201E, laquo = 0xAB, raquo = 0xBB,
    bull = 0x2022, middot = 0xB7, dagger = 0x2020, copy = 0xA9,
    reg = 0xAE, trade = 0x2122, deg = 0xB0, sect = 0xA7, para = 0xB6,
    euro = 0x20AC, pound = 0xA3, yen = 0xA5, cent = 0xA2,
    iexcl = 0xA1, iquest = 0xBF, times = 0xD7, divide = 0xF7, plusmn = 0xB1,
    agrave = 0xE0, aacute = 0xE1, acirc = 0xE2, atilde = 0xE3, auml = 0xE4,
    aring = 0xE5, aelig = 0xE6, ccedil = 0xE7, egrave = 0xE8, eacute = 0xE9,
    ecirc = 0xEA, euml = 0xEB, igrave = 0xEC, iacute = 0xED, icirc = 0xEE,
    iuml = 0xEF, ntilde = 0xF1, ograve = 0xF2, oacute = 0xF3, ocirc = 0xF4,
    otilde = 0xF5, ouml = 0xF6, oslash = 0xF8, ugrave = 0xF9, uacute = 0xFA,
    ucirc = 0xFB, uuml = 0xFC, yacute = 0xFD, yuml = 0xFF, szlig = 0xDF,
    Agrave = 0xC0, Aacute = 0xC1, Acirc = 0xC2, Atilde = 0xC3, Auml = 0xC4,
    Aring = 0xC5, AElig = 0xC6, Ccedil = 0xC7, Egrave = 0xC8, Eacute = 0xC9,
    Ecirc = 0xCA, Euml = 0xCB, Iacute = 0xCD, Ntilde = 0xD1, Oacute = 0xD3,
    Ocirc = 0xD4, Ouml = 0xD6, Oslash = 0xD8, Uacute = 0xDA, Uuml = 0xDC,
}

local named = { amp = "&", lt = "<", gt = ">", quot = '"', apos = "'" }
for name, codepoint in pairs(htmltext.entity_codepoints) do
    named[name] = cp1252.utf8_encode(codepoint)
end
named.nbsp = " " -- a plain space, so trim and whitespace collapsing see it

function htmltext.decode_entities(s)
    s = s:gsub("&#(%d+);", function(body)
        local codepoint = tonumber(body, 10)
        if codepoint and codepoint > 0 and codepoint <= 0x10FFFF then
            return cp1252.utf8_encode(codepoint)
        end
        return "&#" .. body .. ";"
    end)
    s = s:gsub("&#x(%x+);", function(body)
        local codepoint = tonumber(body, 16)
        if codepoint and codepoint > 0 and codepoint <= 0x10FFFF then
            return cp1252.utf8_encode(codepoint)
        end
        return "&#x" .. body .. ";"
    end)
    s = s:gsub("&(%a+);", function(body)
        return named[body] or ("&" .. body .. ";")
    end)
    return s
end

function htmltext.trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

--- Start of the next <tag ...> at or after position, and the end of its
--- open form (nil when the page stops mid-tag). "<blockquote" must not
--- match a longer tag name.
function htmltext.find_open(html, position, tag)
    local at, name_end = html:find("<" .. tag .. "%f[^%w]", position)
    if not at then return nil end
    return at, html:find(">", name_end, true)
end

--- The </tag> that closes an element whose content starts at from_pos,
--- counting same-name elements nested inside it; nil when it never closes.
function htmltext.find_close(html, from_pos, tag)
    local close_tag = "</" .. tag .. ">"
    local depth = 1
    local position = from_pos
    while true do
        local close_start, close_end = html:find(close_tag, position, true)
        if not close_start then return nil end
        local open_start = htmltext.find_open(html, position, tag)
        if open_start and open_start < close_start then
            depth = depth + 1
            position = open_start + 1
        else
            depth = depth - 1
            if depth == 0 then return close_start, close_end end
            position = close_end + 1
        end
    end
end

--- Decoded, trimmed text of a parsed node; nil-safe for optional nodes.
function htmltext.text(node)
    if not node then return nil end
    return htmltext.trim(htmltext.decode_entities(node:textonly()))
end

--- Raw (entities intact) inner content of a parsed node.
function htmltext.content(node)
    if not node then return nil end
    return node:getcontent()
end

--- True when the node's class list contains the class.
function htmltext.has_class(node, class)
    if not node then return false end
    for _, c in ipairs(node.classes or {}) do
        if c == class then return true end
    end
    return false
end

--- Class matching a pattern (e.g. "^bm(%d)$" for bookmark star colors).
function htmltext.class_match(node, pattern)
    if not node then return nil end
    for _, c in ipairs(node.classes or {}) do
        local captured = c:match(pattern)
        if captured then return captured end
    end
    return nil
end

--- Pull a query parameter out of an href/URL string. Attribute values arrive
--- entity-encoded ("&amp;" between params), so decode before matching.
function htmltext.query_param(url, name)
    if not url then return nil end
    url = htmltext.decode_entities(url)
    return url:match("[?&]" .. name .. "=([^&]*)")
end

--- A query parameter that must be a site id: digits or nothing. Ids end up
--- in cache file names and request URLs, so junk stops here.
function htmltext.id_param(url, name)
    local value = htmltext.query_param(url, name)
    return value and value:match("^%d+$") or nil
end

return htmltext
