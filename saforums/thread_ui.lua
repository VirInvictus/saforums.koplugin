--[[
Reading: opening threads and announcements, the avatar pass, what holding a
post offers, and viewing images. Methods of SaforumsUI (saforums/ui.lua).
--]]

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local _ = require("gettext")

local avatars = require("saforums.avatars")
local config = require("saforums.config")
local diskcache = require("saforums.diskcache")
local format = require("saforums.format")
local htmltext = require("saforums.htmltext")
local imagecache = require("saforums.imagecache")
local postspageparser = require("saforums.postspageparser")
local store = require("saforums.store")

local ThreadUI = {}

--- Announcements: the body comes from announcement.php (read-only), parsed
--- from its td.postbody cells, cached per forum, and read state is local,
--- tracked by title (spec: Read state).
function ThreadUI:open_announcement(forum_id, announcement)
    self._list_token = nil -- as in open_thread: no swap beneath the reader
    local key = "announcements:" .. tostring(forum_id)
    if self.cache:fresh(key, config.cache_ttl_announcements) then
        self:show_announcement(forum_id, announcement, self.cache:get(key))
        return
    end
    self:fetch(_("Fetching announcement…"), function()
        return self.session:get(config.base_url .. "/announcement.php?forumid=" .. forum_id)
    end, function(result)
        if self:show_result_error(result) then return end
        local body_html = postspageparser.parse_announcement(result.body or "")
        if not body_html then
            self:message(_("The announcement body did not parse."), 3)
            return
        end
        self.cache:put(key, body_html)
        self:show_announcement(forum_id, announcement, body_html)
    end)
end

function ThreadUI:show_announcement(forum_id, announcement, body_html)
    self.read_announcements[announcement.title or ""] = true
    self:save_list_state()
    local ThreadView = require("saforums.threadview")
    UIManager:show(ThreadView:new{
        title = announcement.title or _("Announcement"),
        posts = { {
            index = 1,
            author_name = announcement.author_name,
            author_is_op = true,
            date_raw = announcement.last_post_date,
            body_html = body_html,
            seen = true,
        } },
        avatars = {},
        forum_id = forum_id,
        username = self:username(),
        font_size = store.font_size(self.settings),
        page = 1,
        total_pages = 1,
        on_close = function() end,
    })
end

--- Open one page of a thread. opts: page, mode ("browse", or "continue" at
--- the first unread post), and replaces, the view a page turn came from: it
--- is closed once the new page is ready, so a failed turn leaves it alone.
--- filter shows one poster's posts only: { user_id, name, page, index }, the
--- last two being where in the whole thread to return to. jump_index opens a
--- page at that post.
function ThreadUI:open_thread(thread, opts)
    opts = opts or {}
    -- A thread on top invalidates any pending stale-while-revalidate swap:
    -- the list beneath the thread must not be swapped out mid-read.
    self._list_token = nil
    local page = opts.page or 1
    local filter = opts.filter
    local mode = not filter and opts.mode or "browse"
    local url = config.base_url .. "/showthread.php?threadid=" .. thread.id
        .. "&perpage=" .. config.perpage
    if mode == "continue" then
        url = url .. "&goto=newpost"
    else
        url = url .. "&pagenumber=" .. page .. "&noseen=1"
    end
    if filter then
        url = url .. "&userid=" .. filter.user_id
    end
    self:fetch(_("Fetching thread…"), function()
        return self.session:get(url)
    end, function(result)
        if self:show_result_error(result) then return end
        if mode == "continue" then
            self:lists_changed() -- the fetch itself marked the page read
        end
        local parsed = postspageparser.parse(result.body or "")
        if #parsed.posts == 0 then
            self:message(_("No posts found on that page."), 3)
            return
        end

        -- Continuing lands on a post; any other open starts at the top. The
        -- redirect's #pti<N> wins, else the first post the page still
        -- reports unseen. N counts rows on this page, while post.index
        -- counts through the whole thread.
        local landing
        if mode == "continue" then
            landing = result.jump_index and math.min(result.jump_index, #parsed.posts)
        end
        if mode == "continue" and not landing then
            for position, post in ipairs(parsed.posts) do
                if not post.seen then
                    landing = position
                    break
                end
            end
        end
        local landing_post = parsed.posts[landing]
        local jump_index = landing_post and landing_post.index or opts.jump_index

        local thread_id = parsed.thread_id or thread.id
        local pagination = parsed.pagination or {}
        local this_page = pagination.current_page or page
        local total_pages = pagination.total_pages or page

        -- Continue-mode: seen tint approximates the pre-view state (the
        -- fetch itself marks the page read server-side).
        if landing then
            for position, post in ipairs(parsed.posts) do
                post.seen = position < landing
            end
        end

        logger.info(string.format("saforums: rendering page %s/%s with %d posts",
            tostring(this_page), tostring(total_pages), #parsed.posts))

        local title = parsed.title or thread.title
        if filter then
            -- Name first: the title bar cuts long titles off at the end.
            title = filter.name .. _(" only: ") .. (title or "")
        end

        local view
        local function turn_to(target)
            self:open_thread(thread,
                { page = target, mode = "browse", filter = filter, replaces = view })
        end

        local ThreadView = require("saforums.threadview")
        view = ThreadView:new{
            title = title,
            thread = thread,
            filter = filter,
            posts = parsed.posts,
            avatars = {},
            thread_id = thread_id,
            forum_id = parsed.forum_id,
            username = self:username(),
            font_size = store.font_size(self.settings),
            page = this_page,
            total_pages = total_pages,
            jump_index = jump_index,
            on_close = function() end,
            on_page_action = function(action, target)
                if action == "jump" then
                    turn_to(target)
                    return
                end
                local delta = action == "nextpage" and 1 or -1
                local next_target = this_page + delta
                if next_target >= 1 and next_target <= total_pages then
                    turn_to(next_target)
                end
            end,
            on_post_hold = function(post)
                self:show_post_menu(view, post)
            end,
            on_image_tap = function(src, label)
                self:open_image(src, label)
            end,
        }
        if opts.replaces then
            opts.replaces:discard()
        end
        UIManager:show(view)

        -- Avatars are a second pass AFTER first paint: one tick reads the
        -- whole on-device cache (cached faces land immediately). The cache
        -- misses then fetch in the background: non-blocking sockets
        -- resumed between event-loop ticks (saforums/asyncimage.lua),
        -- with the results swapped in as one scroll-preserving repaint.
        -- Nothing on this path blocks the UI thread (the v0.5.1 freeze
        -- was blocking TLS per avatar); the menu toggle turns the network
        -- half off. Closing the view stops the fetcher.
        local fetch_avatars = self.settings:readSetting("saforums_fetch_avatars") ~= false
        local pending = {}
        local src_by_uid = {}
        local seen_poster = {}
        for _idx, post in ipairs(parsed.posts) do
            local uid = post.author_id
            if uid and post.avatar_src and not seen_poster[uid]
                and avatars.is_avatar_candidate(post.avatar_src) then
                seen_poster[uid] = true
                pending[#pending + 1] = { uid = uid, src = post.avatar_src }
                src_by_uid[uid] = post.avatar_src
            end
        end
        if #pending > 0 then
            local avatar_cache_dir = store.ensure_dir("avatars")
            local faces = {}
            UIManager:nextTick(function()
                if view.discarded then return end
                local misses = {}
                for _idx, item in ipairs(pending) do
                    local cached = avatars.ensure(avatar_cache_dir, self.session,
                        item.uid, item.src, { fetch = false })
                    if cached then
                        faces[item.uid] = cached
                    else
                        misses[#misses + 1] = item
                    end
                end
                if next(faces) then
                    view:set_avatars(faces)
                end
                if fetch_avatars and #misses > 0 then
                    local asyncimage = require("saforums.asyncimage")
                    asyncimage.new():start{
                        tasks = misses,
                        is_cancelled = function() return view.discarded end,
                        on_complete = function(results)
                            if view.discarded then return end
                            for uid, body in pairs(results) do
                                local path = avatars.store(avatar_cache_dir,
                                    uid, src_by_uid[uid], body)
                                if path then
                                    faces[uid] = path
                                end
                            end
                            -- Swap faces only into the view the reader is
                            -- actually looking at: a full-screen repaint
                            -- plus flash under a dialog would be worse
                            -- than a face arriving on the next open.
                            -- The bytes are already cached either way.
                            local stack = UIManager._window_stack
                            if next(faces) and stack and stack[#stack]
                                and stack[#stack].widget == view then
                                view:set_avatars(faces)
                            end
                        end,
                    }
                end
            end)
        end
    end)
end

--- Hold on a post: the lurker's per-post actions (spec: Read state makes
--- the setseen write an explicit user action only).
function ThreadUI:show_post_menu(view, post)
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local buttons = {}

    if post.id and view.thread_id then
        buttons[#buttons + 1] = {
            text = _("Copy post URL"),
            callback = function()
                UIManager:close(dialog)
                self:copy_text(
                    view.filter and format.post_link(post.id)
                        or format.post_permalink(view.thread_id, view.page, post.id),
                    _("Link copied."))
            end,
        }
        buttons[#buttons + 1] = {
            text = _("Copy post BBcode"),
            callback = function()
                UIManager:close(dialog)
                self:copy_post_bbcode(view, post)
            end,
        }
    end
    buttons[#buttons + 1] = {
        text = _("Copy post text"),
        callback = function()
            UIManager:close(dialog)
            self:copy_text(format.post_plain_text(post), _("Post text copied."))
        end,
    }
    -- A filtered page numbers its posts on its own, so its numbers would mark
    -- the wrong place in the thread.
    if view.thread_id and post.index and not view.filter then
        buttons[#buttons + 1] = {
            text = _("Mark read to here"),
            callback = function()
                UIManager:close(dialog)
                self:mark_read_to_here(view, post)
            end,
        }
    end
    buttons[#buttons + 1] = {
        text = _("Close"),
        callback = function()
            UIManager:close(dialog)
        end,
    }

    local rows = { buttons }
    local filter_button = self:poster_filter_button(view, post, function()
        UIManager:close(dialog)
    end)
    if filter_button then
        rows[2] = { filter_button }
    end
    dialog = ButtonDialog:new{
        buttons = rows,
    }
    UIManager:show(dialog)
end

--- The post menu's way into the one-poster view, or back out of it to the
--- post it was entered from. nil when the page does not say who posted.
function ThreadUI:poster_filter_button(view, post, close_menu)
    if not view.thread then return nil end
    local filter = view.filter
    if filter then
        return {
            text = _("Show all posts"),
            callback = function()
                close_menu()
                self:when_online(function()
                    self:open_thread(view.thread,
                        { page = filter.page, jump_index = filter.index, replaces = view })
                end)
            end,
        }
    end
    if not post.author_id then return nil end
    local name = post.author_name or "?"
    return {
        text = _("Show only posts by ") .. name,
        callback = function()
            close_menu()
            self:when_online(function()
                self:open_thread(view.thread, {
                    filter = {
                        user_id = post.author_id, name = name,
                        page = view.page, index = post.index,
                    },
                    replaces = view,
                })
            end)
        end,
    }
end

--- The post's BBcode from the site's own quote form (the reference
--- client's copy path): a read-only GET of newreply.php with the post id,
--- whose vbform carries the quoted text in its message textarea.
function ThreadUI:copy_post_bbcode(view, post)
    self:fetch(_("Fetching BBcode…"), function()
        return self.session:get(config.base_url .. "/newreply.php?action=newreply&postid=" .. post.id)
    end, function(result)
        if self:show_result_error(result) then return end
        local quoted = (result.body or ""):match('<textarea[^>]*name="message"[^>]*>(.-)</textarea>')
        if not quoted then
            self:message(_("The quote form did not answer; nothing copied."), 4)
            return
        end
        self:copy_text(htmltext.decode_entities(quoted), _("BBcode copied."))
    end)
end

function ThreadUI:mark_read_to_here(view, post)
    if not view.thread_id or not post.index then return end
    self:when_online(function()
        local result = self.session:request("POST", config.base_url .. "/showthread.php",
            { action = "setseen", threadid = view.thread_id, index = post.index })
        if result.kind == "ok" then
            self:lists_changed()
            view:set_seen_up_to(post.index)
            self:message(_("Marked read to post #") .. post.index .. ".", 2)
        else
            self:show_result_error(result)
        end
    end)
end

--- Tap on an image block: show it full-screen, from the cache when it was
--- viewed before. A dead fetch says so in the image's own words.
function ThreadUI:open_image(src, label)
    local function show(path)
        local ImageViewer = require("ui/widget/imageviewer")
        UIManager:show(ImageViewer:new{
            file = path,
            fullscreen = true,
            with_title_bar = true,
            title_text = label or _("image"),
        })
    end

    local cached = imagecache.path(store.data_dir() .. "/images", src)
    if diskcache.has(cached) then
        lfs.touch(cached) -- recently viewed, so retention keeps it
        show(cached)
        return
    end

    self:fetch(_("Fetching image…"), function()
        return self.session:get(src, {
            raw = true,
            block_timeout = config.image_block_timeout,
            total_timeout = config.image_total_timeout,
        })
    end, function(result)
        if result.kind == "cloudflare" then
            self:show_result_error(result)
            return
        end
        if result.kind ~= "ok" or not result.body or #result.body == 0
            or imagecache.is_web_page(result.body) then
            local name = label and (label:match("^%[[%a ]*image: (.*)%]$") or label)
            UIManager:show(InfoMessage:new{
                text = _("[dead image: ") .. (name or _("image")) .. "]",
                timeout = 4,
            })
            return
        end
        local path = self:cache_image(src, result.body)
        if not path then
            self:message(_("Could not store the image."), 3)
            return
        end
        show(path)
    end)
end

--- Cache a fetched image under its URL. Returns the path, or nil when the
--- disk refuses.
function ThreadUI:cache_image(src, bytes)
    local dir = store.ensure_dir("images")
    return dir and imagecache.store(dir, src, bytes)
end

--- Per-thread, per-page scroll positions for the in-app view.
function ThreadUI:get_position(thread_id, page)
    local positions = self.settings:readSetting("saforums_positions") or {}
    return positions[thread_id .. ":" .. page]
end

function ThreadUI:save_position(thread_id, page, ratio)
    local positions = self.settings:readSetting("saforums_positions") or {}
    positions[thread_id .. ":" .. page] = ratio
    self.settings:saveSetting("saforums_positions", positions)
    self.settings:flush()
end

return ThreadUI
