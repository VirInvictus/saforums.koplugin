--[[
One post of the thread view as a card: the avatar and name block, then the
body's quotes, spoilers, images and paragraphs. Also the colors and the tap
region the rest of the view shares.
--]]

local Blitbuffer = require("ffi/blitbuffer") -- module lives at the install root on this generation
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LineWidget = require("ui/widget/linewidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local _ = require("gettext")

local config = require("saforums.config")
local postblocks = require("saforums.postblocks")
local posthtml = require("saforums.posthtml")

local Screen = Device.screen

local postcard = {}

-- Design tokens: the grayscale translation of Awful's posts-view theme
-- (page #f4f3f3, rules #ddd, meta ink 30% black, seen tint #e6eff8
-- flattened to its luminance, quote bar #999, quote headers #555).
local BG_PAGE = Blitbuffer.gray(0.045)
local TINT_SEEN = Blitbuffer.gray(0.07)
local INK_META = Blitbuffer.gray(0.3)
local RULE = Blitbuffer.gray(0.13)
local RULE_QUOTE = Blitbuffer.gray(0.4)
local INK_QUOTE_HEADER = Blitbuffer.gray(0.667)

local AVATAR_SIZE = Screen:scaleBySize(40)
local QUOTE_COLLAPSED_LINES = postblocks.QUOTE_COLLAPSED_LINES

postcard.BG_PAGE = BG_PAGE
postcard.INK_META = INK_META

-- A tappable region around any widget: taps are the one gesture the
-- ScrollableContainer does not claim, so these fire from inside the
-- scrolled content.
local TapArea = InputContainer:extend{
    content = nil,
    callback = nil,
}

function TapArea:init()
    self.ges_events = {
        TapSelectArea = {
            GestureRange:new{
                ges = "tap",
                range = function() return self.dimen end,
            },
        },
    }
    self[1] = self.content
end

function TapArea:onTapSelectArea()
    if self.callback then
        self.callback()
    end
    return true
end

postcard.TapArea = TapArea

local function meta_label(view, text)
    return TextWidget:new{
        text = text,
        face = view:small_face(),
        fgcolor = INK_META,
    }
end

--- Placeholder line for an image or embed. Width-bounded like the header
--- lines in post_card, because labels carry filenames and alt text of any
--- length.
local function block_label(view, text, width, bg)
    return TextBoxWidget:new{
        text = text,
        face = view:small_face(),
        fgcolor = INK_META,
        bgcolor = bg,
        width = width,
        alignment = "center",
    }
end

function postcard.widget_height(widget, fallback)
    local ok, size = pcall(function() return widget:getSize() end)
    if ok and size and size.h then
        return size.h
    end
    return fallback
end

local function quote_block_widget(view, post_idx, block_idx, block, width, bg)
    local parts = {}
    if block.header then
        local header_text = block.header
        if block.mentions_you then
            header_text = header_text .. " " .. _("(you)")
        end
        parts[#parts + 1] = TextBoxWidget:new{
            text = header_text,
            face = view:small_face(),
            bold = block.mentions_you or nil,
            fgcolor = INK_QUOTE_HEADER,
            bgcolor = bg,
            width = width,
        }
    end

    -- Lay the quote out once: the full widget is the expanded rendering,
    -- and its line list tells us whether it needs collapsing at all.
    local full = TextBoxWidget:new{
        text = block.text,
        face = view:body_face(),
        bgcolor = bg,
        width = width,
    }
    local collapsed, remaining = postblocks.collapsed_text(full, QUOTE_COLLAPSED_LINES)
    local expanded = view:quote_is_expanded(post_idx, block_idx)
    if collapsed and not expanded then
        parts[#parts + 1] = TextBoxWidget:new{
            text = collapsed,
            face = view:body_face(),
            bgcolor = bg,
            width = width,
        }
        parts[#parts + 1] = TapArea:new{
            content = meta_label(view, string.format(_("+%d lines"), remaining)),
            callback = function() view:toggle_quote(post_idx, block_idx) end,
        }
    else
        parts[#parts + 1] = full
        if collapsed then
            parts[#parts + 1] = TapArea:new{
                content = meta_label(view, _("less")),
                callback = function() view:toggle_quote(post_idx, block_idx) end,
            }
        end
    end

    local group = VerticalGroup:new(parts)
    return HorizontalGroup:new{
        LineWidget:new{
            dimen = Geom:new{ w = Screen:scaleBySize(2), h = postcard.widget_height(group, Screen:scaleBySize(30)) },
            background = RULE_QUOTE,
        },
        HorizontalSpan:new{ width = Screen:scaleBySize(8) },
        group,
    }
end

local function spoiler_block_widget(view, post_idx, block, width)
    local revealed = view:spoilers_revealed(post_idx)
    local padding = Screen:scaleBySize(6)
    local card = FrameContainer:new{
        background = Blitbuffer.COLOR_BLACK,
        bordersize = 0,
        margin = 0,
        padding = padding,
        -- TextBoxWidget fills its own buffer with bgcolor, so the card's
        -- black must be carried here too, not just the frame's background.
        TextBoxWidget:new{
            text = revealed and block.text or _("spoiler (tap to view)"),
            face = view:body_face(),
            fgcolor = revealed and Blitbuffer.COLOR_WHITE or Blitbuffer.gray(0.6),
            bgcolor = Blitbuffer.COLOR_BLACK,
            width = width - 2 * padding,
        },
    }
    return TapArea:new{
        content = card,
        callback = function() view:toggle_spoilers(post_idx) end,
    }
end

local function badges_for(post)
    local badges = {}
    if post.author_is_admin then badges[#badges + 1] = "[admin]" end
    if post.author_is_mod then badges[#badges + 1] = "[mod]" end
    if post.author_is_platinum then badges[#badges + 1] = "[PT]" end
    if post.author_is_op then badges[#badges + 1] = "[OP]" end
    if #badges == 0 then return "" end
    return "  " .. table.concat(badges, " ")
end

--- One post as a card widget. view is the ThreadView it belongs to, which
--- holds the toggles, the faces and the callbacks.
function postcard.build(view, post_idx, post, inner_width, is_first)
    local card = {}

    if not is_first then
        card[#card + 1] = LineWidget:new{
            dimen = Geom:new{ w = inner_width, h = Screen:scaleBySize(1) },
            background = RULE,
        }
    end

    local background = post.seen and TINT_SEEN or Blitbuffer.COLOR_WHITE
    local content = {}

    local header = {}
    -- Every header line is a width-bounded TextBoxWidget: a free-width
    -- TextWidget with a long custom title overflows the screen and throws
    -- the ScrollableContainer into horizontal mode (the glitch). Each also
    -- carries the card background: TextBoxWidget fills its own buffer with
    -- its bgcolor default (white), which would otherwise paint over the
    -- seen tint.
    local name_width = inner_width - (post.avatar_file and (AVATAR_SIZE + Screen:scaleBySize(8)) or 0)
    if post.avatar_file then
        header[#header + 1] = ImageWidget:new{
            file = post.avatar_file,
            width = AVATAR_SIZE,
            height = AVATAR_SIZE,
        }
        header[#header + 1] = HorizontalSpan:new{ width = Screen:scaleBySize(8) }
    end
    local name_block = {}
    name_block[#name_block + 1] = TextBoxWidget:new{
        text = (post.author_name or "?") .. badges_for(post),
        face = view:name_face(),
        bold = true,
        bgcolor = background,
        width = name_width,
    }
    if post.custom_title and post.custom_title ~= "" then
        name_block[#name_block + 1] = TextBoxWidget:new{
            text = post.custom_title,
            face = view:small_face(),
            fgcolor = INK_META,
            bgcolor = background,
            width = name_width,
        }
    end
    if post.date_raw and post.date_raw ~= "" then
        name_block[#name_block + 1] = TextBoxWidget:new{
            text = post.date_raw .. (post.index and ("  - post #" .. post.index) or ""),
            face = view:small_face(),
            fgcolor = INK_META,
            bgcolor = background,
            width = name_width,
        }
    end
    -- Some forums hide the regdate in their tweaks (config's list, from the
    -- reference client's ForumTweaks).
    if post.regdate and post.regdate ~= ""
        and not (view.forum_id and config.hide_regdate_forums[view.forum_id]) then
        name_block[#name_block + 1] = TextBoxWidget:new{
            text = "joined " .. post.regdate,
            face = view:small_face(),
            fgcolor = INK_META,
            bgcolor = background,
            width = name_width,
        }
    end
    header[#header + 1] = VerticalGroup:new(name_block)
    content[#content + 1] = HorizontalGroup:new(header)
    content[#content + 1] = VerticalSpan:new{ width = Screen:scaleBySize(6) }

    for block_idx, block in ipairs(postblocks.parse(
            posthtml.sanitize_body(post.body_html), { username = view.username })) do
        if block.type == "quote" then
            content[#content + 1] = quote_block_widget(
                view, post_idx, block_idx, block, inner_width - Screen:scaleBySize(18), background)
        elseif block.type == "spoiler" then
            content[#content + 1] = spoiler_block_widget(view, post_idx, block, inner_width)
        elseif block.type == "image" then
            local label = block_label(view, block.label, inner_width, background)
            if block.src and view.on_image_tap then
                content[#content + 1] = TapArea:new{
                    content = label,
                    callback = function() view.on_image_tap(block.src, block.label) end,
                }
            else
                content[#content + 1] = label
            end
        elseif block.type == "embed" then
            content[#content + 1] = block_label(view, block.label, inner_width, background)
        else
            content[#content + 1] = TextBoxWidget:new{
                text = block.text,
                face = view:body_face(),
                bgcolor = background,
                width = inner_width,
            }
        end
        content[#content + 1] = VerticalSpan:new{ width = Screen:scaleBySize(6) }
    end

    card[#card + 1] = FrameContainer:new{
        background = background,
        bordersize = 0,
        margin = 0,
        padding = Screen:scaleBySize(8),
        VerticalGroup:new(content),
    }
    return VerticalGroup:new(card)
end

return postcard
