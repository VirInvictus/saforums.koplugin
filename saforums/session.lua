--[[
The forums session: login, requests, redirects, cookies, and the failure
modes the site actually produces (Cloudflare challenges, server-side logout).

Behavioral contract: spec.md, Semantics > Session and the endpoints table.
Every request goes out with the honest UA and the session cookies; every
response feeds the jar; a bbuserid flip between requests means the site
logged us out. POSTs are multipart/form-data in Windows-1252, because that
is the dialect the site's forms speak.

The transport is injectable: on device it is ssl.https via socketutil; tests
pass a recording fake. Nothing else in this module touches I/O.
--]]

local ltn12 = require("ltn12")
local logger = require("logger")

local config = require("saforums.config")
local cookiejar = require("saforums.cookiejar")
local cp1252 = require("saforums.cp1252")
local indexparser = require("saforums.indexparser")
local json = require("saforums.json")

local session = {}

local Session = {}
Session.__index = Session

local BOUNDARY = "saforums-form-boundary-7f3a9c"

--- Fill in the pieces ssl.https needs. The body source exists only for
--- requests that have a body: giving a GET an empty-string source made
--- LuaSocket's protected wrapper fail the request silently (nil, err),
--- which is the bug the first device pass caught.
local function build_https_request(request, sink)
    request.sink = ltn12.sink.table(sink)
    request.redirect = false
    if request.body and #request.body > 0 then
        request.source = ltn12.source.string(request.body)
        request.headers = request.headers or {}
        request.headers["content-length"] = tostring(#request.body)
    end
    return request
end

local function default_transport(request)
    local socketutil = require("socketutil")
    local https = require("ssl.https")
    local sink = {}
    build_https_request(request, sink)
    -- Per-request ceilings when the caller provides them (image fetches run
    -- tighter than page fetches); config's defaults otherwise.
    socketutil:set_timeout(
        request.block_timeout or config.request_block_timeout,
        request.total_timeout or config.request_total_timeout)
    local ok, code_or_err, headers = https.request(request)
    socketutil:reset_timeout()
    if not ok then
        return nil, tostring(code_or_err)
    end
    return code_or_err, headers, table.concat(sink)
end

--- Lowercased scheme and host of a URL, nil when it has none. Only a plain
--- host[:port] authority counts: userinfo ("host:x@elsewhere") and stray
--- delimiters are refused rather than parsed, because this answer decides
--- where credentials go and URL parsers disagree about those forms.
local function origin_of(url)
    local scheme, authority = url:match("^(%a+)://([^/]*)")
    if not scheme then return nil end
    scheme = scheme:lower()
    if scheme ~= "http" and scheme ~= "https" then return nil end
    local host = authority:match("^([%w%.%-]+)$") or authority:match("^([%w%.%-]+):%d+$")
    if not host then return nil end
    return scheme, host:lower()
end

local function host_of(url)
    local _, host = origin_of(url)
    return host
end

--- The session's trust boundary: the site's own hosts (config's suffix)
--- over https. Cookies go out to, and are accepted from, nowhere else. The
--- view fetches images from third-party CDNs, and those requests must
--- neither carry credentials nor touch the jar.
local function carries_cookies(url)
    local scheme, host = origin_of(url)
    if scheme ~= "https" then return false end
    local suffix = config.cookie_host_suffix:gsub("%.", "%%.")
    return host == config.cookie_host_suffix or host:match("%." .. suffix .. "$") ~= nil
end

--- Build a multipart/form-data body with 1252-encoded field values.
local function multipart_body(fields)
    local parts = {}
    for key, value in pairs(fields) do
        parts[#parts + 1] = table.concat({
            "--" .. BOUNDARY,
            'Content-Disposition: form-data; name="' .. key .. '"',
            "",
            cp1252.encode(tostring(value)),
        }, "\r\n")
    end
    parts[#parts + 1] = "--" .. BOUNDARY .. "--\r\n"
    return table.concat(parts, "\r\n")
end

--- Join a Location header onto the URL that produced it.
local function resolve_url(base, location)
    if not location or location == "" then return base end
    if location:lower():find("^https?://") then return location end
    if location:sub(1, 2) == "//" then
        return base:match("^(%a+:)") .. location
    end
    -- The query can hold slashes of its own (next=/index.php), so it has to
    -- go before the last slash can mean "directory".
    local path = base:gsub("[?#].*$", "")
    local origin = path:match("^(%a+://[^/]+)")
    local first = location:sub(1, 1)
    if first == "/" then
        return origin .. location
    elseif first == "?" or first == "#" then
        return path .. location
    end
    local dir = path:match("^(%a+://[^/]+/.*/)[^/]*$") or (origin .. "/")
    return dir .. location
end

local function html_query(url, name)
    return url:match("[?&]" .. name .. "=([^&]*)")
end

--- After a goto=newpost redirect the site drops the perpage parameter
--- (spec: HTML structure contract); put it back.
local function restore_perpage(url)
    if not url:find("showthread%.php") then return url end
    if html_query(url, "perpage") then return url end
    return url .. (url:find("%?") and "&" or "?") .. "perpage=" .. config.perpage
end

--- Cloudflare fronted the request with a challenge we cannot solve here.
local function looks_like_challenge(code, headers, body)
    local mitigated = headers and headers["cf-mitigated"]
    if mitigated and tostring(mitigated):find("challenge", 1, true) then
        return true
    end
    if code == 403 or code == 503 then
        if body:find("challenges%.cloudflare%.com") or body:find("Just a moment")
            or body:find("Attention Required") then
            return true
        end
    end
    return false
end

function session.new(transport)
    local self = setmetatable({
        jar = cookiejar.new(),
        transport = transport or default_transport,
    }, Session)
    return self
end

--- Single request with cookie/UA headers, manual redirects, jar updates,
--- and session-loss detection. opts.raw keeps the body undecoded bytes
--- (binary fetches like avatars); the default decodes site text as
--- Windows-1252. Returns a result table:
---   { kind = "ok"|"cloudflare"|"logged_out"|"http_error"|"transport_error",
---     code, url (final), body }
function Session:request(method, url, fields, opts)
    opts = opts or {}
    local body = fields and multipart_body(fields) or nil
    local was_logged_in = self.jar:has_session()
    -- The goto=newpost redirect carries its jump target as a #pti<index>
    -- fragment; keep it apart from the fetch URL (fragments never go to the
    -- wire) and report it with the final response.
    local jump_index = nil

    for _ = 1, 5 do
        local headers_map = {
            ["user-agent"] = config.user_agent(),
        }
        if carries_cookies(url) then
            headers_map["cookie"] = self.jar:header()
        end
        if body then
            headers_map["content-type"] = "multipart/form-data; boundary=" .. BOUNDARY
        end

        -- Log the wire conversation, never the headers: URLs and outcomes
        -- only, because cookies are credentials (spec: Session).
        logger.info("saforums:", method, url)

        local code, headers, response = self.transport({
            method = method,
            url = url,
            headers = headers_map,
            body = body,
            block_timeout = opts.block_timeout,
            total_timeout = opts.total_timeout,
        })

        if code == nil then
            logger.warn("saforums: transport error on", url, ":", tostring(headers))
            return { kind = "transport_error", error = tostring(headers) }
        end

        -- Only the site itself may write the jar: an image host's
        -- Set-Cookie must not plant a cookie or log the reader out.
        if carries_cookies(url) then
            self.jar:store(headers)
        end

        if code == 301 or code == 302 or code == 303 or code == 307 or code == 308 then
            local location = headers and (headers["location"] or (type(headers.location) == "table" and headers.location[1]))
            logger.info("saforums: HTTP", code, "redirect to", location)
            url = resolve_url(url, location)
            jump_index = tonumber(url:match("#pti(%d+)$")) or jump_index
            url = restore_perpage((url:gsub("#.*$", "")))
            if code ~= 307 and code ~= 308 then
                method = "GET"
                body = nil
            elseif body and not carries_cookies(url) then
                -- 307/308 replay the body, and ours can hold a password.
                logger.warn("saforums: refused to replay a POST to", url)
                return { kind = "http_error", code = code, url = url, error = "cross-host redirect" }
            end
        else
            local result = {
                code = code,
                url = url,
                jump_index = jump_index,
                body = opts.raw and response or cp1252.decode(response),
            }
            if looks_like_challenge(code, headers, response) then
                result.kind = "cloudflare"
            elseif code ~= 200 then
                result.kind = "http_error"
            elseif was_logged_in and not self.jar:has_session() then
                result.kind = "logged_out"
                self.jar:clear_session()
            else
                result.kind = "ok"
            end
            logger.info("saforums: HTTP", code, "->", result.kind)
            return result
        end
    end

    return { kind = "http_error", code = nil, url = url, error = "too many redirects" }
end

function Session:get(url, opts)
    return self:request("GET", url, nil, opts)
end

--- POST form fields and parse a JSON reply. Returns the parsed document or
--- an error table. A non-JSON body on login means the credentials failed:
--- the site answers bad logins with its HTML error page (spec: Session).
function Session:post_json(url, fields)
    local result = self:request("POST", url, fields)
    if result.kind ~= "ok" then
        return nil, result
    end
    local ok, document = pcall(json.decode, result.body or "")
    if not ok then
        return nil, { kind = "not_json", code = result.code, url = result.url }
    end
    return document, result
end

--- Login per spec: POST account.php?json=1. Returns parsed index document
--- on success; nil, result on failure.
function Session:login(username, password)
    return self:post_json(config.base_url .. "/account.php?json=1", {
        action = "login",
        username = username,
        password = password,
        next = "/index.php?json=1",
    })
end

function Session:has_session()
    return self.jar:has_session()
end

--- Persistence delegates to the jar's plain tables; the UI layer decides
--- where they live on a given device.
function Session:to_table()
    return { cookies = self.jar:to_table() }
end

function Session:load(t)
    if t and t.cookies then
        self.jar:load(t.cookies)
    end
end

session.multipart_body = multipart_body
session.resolve_url = resolve_url
session.restore_perpage = restore_perpage
session.build_https_request = build_https_request
session.default_transport = default_transport
session.host_of = host_of
session.carries_cookies = carries_cookies

return session
