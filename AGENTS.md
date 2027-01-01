# AGENTS.md: saforums.koplugin

Guidance for coding agents working in this repo. Overrides the global `~/.zcode/AGENTS.md`
where the two conflict; otherwise the global file applies.

## What this is

A KOReader plugin (Lua) that reads the Something Awful Forums on e-ink devices.
Repo root is the plugin root: `main.lua` and `_meta.lua` install as
`koreader/plugins/saforums.koplugin/`.

- `spec.md` is the contract: endpoint table, HTML structure, Rendering,
  Voice. Parser changes without a matching spec and fixture update are wrong.
- `PARITY.md` is the 1:1 Awful.app parity program (Brandon's directive). Wave A
  reading parity, Wave B lists/bookmarks, Wave C composition (gate open),
  Wave D gated surfaces. This supersedes the old deferred list.
- `roadmap.md` is the execution ledger: every open item carries its own
  brief (goal, mined facts with citations into the Awful.app clone, files
  to touch, tests, done-when). Start there for any Wave C/D or loose-end
  item; re-verify cited line numbers only if the clone moved.

## Current state (updated 2027-01-01)

Waves A and B of `PARITY.md` have shipped and passed Brandon's Kindle review
at v0.5.3. An issue sweep cleared most of the tracker in v0.5.5 to v0.7.0
(`patchnotes.md` is the record of each); #24 and #26 are parked, open. Next:
the public e-reader-thread post, then Wave C (composition, draft-file workflow
first) and Wave D (gated surfaces).

Interaction plumbing worth knowing: the ScrollableContainer ignores hold
events (they belong to the post menu); ThreadView handles Hold itself by
hit-testing card rects recorded at build time, and taps reach TapArea
widgets (a local InputContainer subclass) inside the scrolled content
because tap is the one gesture the scroll container does not claim.

## Hard-won lessons (each cost a debugging round; do not re-learn)

1. **Plugin main.lua must return a WidgetContainer:extend class.** PluginLoader
   does `pcall(plugin.new, plugin, attr)`; a plain table fails with
   "attempt to call a nil value" and the plugin silently vanishes from the menu.
   Dispatcher actions go in `onDispatcherRegisterActions()`, menu registration
   in `init()` via `self.ui.menu:registerToMainMenu(self)`.

2. **ScrollableContainer requires `show_parent = self`.** Without it,
   `_scrollBy` calls `UIManager:setDirty(nil, ...)` which flags NO widget for
   repaint. The internal offset advances, repaints are enqueued, but
   `paintTo` never runs: the screen shows the same frame forever. Also set
   `self.cropping_widget = scrollable` on the outer widget so UIManager
   confines inner subwidget self-repaints to the scroll area.

3. **Never use `_` as a loop variable in gettext-scoped files** (the
   list is in source_hygiene_spec). gettext's function is named `_`; the loop index shadows
   it; the next `_("literal")` inside the loop calls a number. Source-hygiene
   spec enforces this. Pure layers (no gettext) keep the idiom.

4. **GET requests must NOT carry a body source.** `ltn12.source.string(nil)`
   fails silently inside LuaSocket's protected wrapper → nil return → no
   error, no scroll, no crash. Only set request.source when a body exists.

5. **KOReader's Archiver `Writer:close()` returns nothing.** Check `.err`
   after close, not the return value. (Found while writing EPUBs, a renderer
   removed in v0.6.0.)

6. **DataStorage:getDataDir() returns relative `"."` on the Kindle.** Use
   `getFullDataDir()` for absolute paths.

7. **ScrollableContainer's dimen must have x/y for gesture hit-testing.**
   `ges.pos:intersectWith(self.dimen)` fails against an unpositioned Geom,
   so pans and swipes are silently rejected. Set x=0, y=titlebar height.

8. **mupdf's HTML engine ignores CSS floats entirely** and wraps inline-block
   elements. If you need side-by-side layout in rendered HTML, use a table
   (mupdf renders tables solidly).

9. **The gettext `_` shadow trap** (see item 3) applies to every new file with
   gettext in scope. The source-hygiene spec fails until the file is on its
   list.

10. **The uimanager stub race between spec files.** busted loads spec files
    alphabetically; the first `package.preload` registration wins. All spec
    files that stub ui/uimanager must have the same shape (show, close,
    nextTick, setDirty, scheduleIn). Unified in spec/stubs.lua, which is
    also the recording stub (its `calls` list backs the refresh-claim
    tests); ui_smoke_spec no longer preloads its own.

11. **A plain UIManager:show() enqueues no screen refresh.** E-ink panels
    only redraw regions that get an explicit refresh. In the open-thread
    cycle the only queued refresh was the fetching toast's small box
    (InfoMessage:onShow), which also suppresses UIManager's full-screen
    fallback, so the painted thread stayed invisible on the Kindle until
    the next input. kodev never shows this (SDL presents the whole
    framebuffer per refresh), and the avatar pass's setDirty "full" was
    accidentally healing the emulator seconds later. Any full-screen show
    must claim its refresh: UIManager:show(widget, "ui") or an onShow
    setDirty. EMULATE_READER_FLASH cannot reproduce this (it emulates the
    blink, not region gating); the working probe pattern wraps
    Screen.refresh* before requiring ui/uimanager and runs the cycle with
    the emulator's luajit against the real UIManager.

12. **Never do blocking socket I/O on the UI thread.** KOReader is one
    Lua state: a blocking TLS fetch freezes every input for its duration,
    and DNS (glibc getaddrinfo) is not bounded by any LuaSocket timeout.
    This froze the Oasis twice before v0.5.2 (lesson lived in
    saforums/avatars.lua's history). Upstream ships a non-blocking
    fetcher (frontend/httpasync.lua) but only AFTER the v2026.03 floor, so
    the plugin vendors the primitives in saforums/asyncimage.lua
    (attribution in its header) with a tick-driven scheduler between
    UIManager:scheduleIn slices. The one accepted residual blocking call
    is DNS, once per host per process - the page fetch has always had the
    same exposure. Any new network feature must go through the async
    fetcher or justify itself.

13. **TextBoxWidget's `charlist` is not a table on a device.** With XText on,
    the default, it is the XText userdata and indexing it yields nil. Read
    text with `tbox._xtext:getText(from, to)`. A test double must be shaped
    the same way, or it hides the bug (blank collapsed quotes until v0.5.6).

14. **Bold markers need PTF_HEADER.** TextBoxWidget reads `BOLD_START` and
    `BOLD_END` only in text that opens with the header, prints them as junk
    glyphs otherwise, and keeps a flag rather than a depth, so runs must not
    nest. It also fills its own buffer with `bgcolor`, white by default: pass
    the card's background or it paints over it.

15. **KOReader paints between event-loop turns.** `runWhenOnline` calls back
    at once when already online, so a toast shown before a blocking fetch is
    not on screen until the fetch is over. `SaforumsUI:fetch` forces the
    repaint; use it when a request needs a toast.

16. **A ScrollableContainer's bar takes three bar widths of its content.**
    Content as wide as the container loses its right edge and turns on
    horizontal scrolling. Subtract `getScrollbarWidth()` when laying out.

17. **`#pti<N>` counts posts on the page; `data-idx` counts the thread.**
    Comparing them works on page 1 and breaks everywhere else. With `userid=`
    in the URL `data-idx` counts that poster's posts only, so never send it to
    `setseen`.

18. **The release zip is `git archive`.** Anything a reader's device does not
    need takes an `export-ignore` line in `.gitattributes`.

## Hard rules specific to this repo

- **No real SA content in the repo.** Test fixtures are hand-authored HTML
  with fictional text preserving the site's element structure only. Never
  commit scraped pages, posts, usernames, or avatars. The repo is public.
- **Contract, not code, from Awful.app.** The reference clone at
  `~/.gitrepos/Awful.app` is read-only and unlicensed. Take facts (endpoints,
  parameter names, cookie names, HTML structure); copy no code.
- **KOReader-bundled runtime libraries only.** `htmlparser`, the socket stack,
  `util`, `gettext`, `logger`, standard widgets. No luarocks deps at runtime.
  busted is a dev-only exception.
- **Cookies are credentials.** Never in logs, fixtures, commits, or docs.
- **`noseen=1` on every implicit fetch.** Only the explicit continue action
  (goto=newpost without noseen) may touch server-side read state.
- **Never use `_` as a loop variable in gettext-scoped files.** See above.

## Language and API notes

- Lua 5.1 compatible (KOReader runs LuaJIT on device); tests run under
  system Lua 5.4. Stay in the 5.1 subset.
- **Never use `_` as a loop variable in gettext-scoped files**. See
  hard-won lesson 3.
- Target API floor: KOReader v2026.03 (Brandon's Kindle Oasis 3). Verify
  APIs exist in the dev checkout at `~/.local/share/koreader-dev/frontend/`
  before using them.
- Match KOReader plugin idiom: `gettext` wrappers on user-facing strings,
  `logger` for diagnostics.

## Build, test, run

- No build step. Keep every file loadable by LuaJIT; tests run under Lua 5.4.
- Tests: `busted spec/unit` from the repo root, under both Lua 5.4 and LuaJIT
  (CI runs the two as a matrix; LuaJIT is the device runtime). Busted's rocks
  are per Lua version, so a distro upgrade that moves the system Lua breaks a
  local install: put one in a throwaway tree with
  `luarocks --lua-version 5.1 --tree <dir> install busted` and run it with
  `luajit`. Fixtures under `spec/fixtures/` (synthetic only); stubs in
  `spec/stubs.lua`; the pinned htmlparser is under `spec/vendor/htmlparser/`.
- `ui_smoke_spec` snapshots the shared stub tables around every test, so a test
  may override `show`, `close` or a widget's `new` without restoring it.
- **Emulator iteration (primary dev loop, and per Brandon's directive the
  only test surface):**
  ```
  cd ~/.local/share/koreader-dev && ./kodev run
  ```
  The plugin is symlinked at `plugins/saforums.koplugin` → the real repo.
  Edits are live; just restart kodev. The emulator has network, so login
  and thread fetching work. First build took ~15 min; subsequent builds
  are cached. The dev checkout is 2.6 GB at `~/.local/share/koreader-dev`
  (separate from the read-only reference clone at `~/.gitrepos/koreader`).
  All iteration and verification happens here; device (Kindle) passes are
  Brandon's own, on his initiative, once he is happy with the emulator
  state. Do not rsync to /mnt/Kindle or plan device passes into the work.
- Deploy for a Kindle device pass: rsync to
  `/mnt/Kindle/koreader/plugins/saforums.koplugin/` (vfat over sshfs, with
  the excludes from the command in .gitignore comments), restart KOReader,
  read `koreader/crash.log` first. The mount only exists while KOReader is
  running.
- CI: GitHub Actions runs busted on every push to main and builds the zip
  release on every `v*` tag (see `.github/workflows/ci.yml`). The zip is
  `git archive`, so a new development-only file needs an `export-ignore` line
  in `.gitattributes`; `.github/scripts/check-archive.sh` fails CI otherwise.

## Architecture

- `main.lua`: plugin entry (WidgetContainer:extend class; registration in
  init, menu and settings in addToMainMenu, sorting_hint "tools", position via
  `inject_saforums_into_tools_menu`)
- `saforums/ui.lua`: `SaforumsUI`, the object behind the menu (settings and
  session state, login, toasts, errors, menus); mixes in the flow modules
- `saforums/forums_ui.lua`: forum index, favorites
- `saforums/lists_ui.lua`: thread lists, bookmarks, filters, row actions
- `saforums/thread_ui.lua`: opening threads and announcements, the avatar
  pass, post actions, image viewing
- `saforums/threadview.lua`: the native full-screen post view (layout, paging
  bar, scrolling, hold and tap handling)
- `saforums/postcard.lua`: one post as a card (header, quotes, spoilers,
  images), the colors, the tap region

A flow module returns a table of methods, called on the `SaforumsUI` instance;
two modules defining the same name fail at load. Put text formatting and
parsing in the modules below, where tests need no widget stubs.

- `saforums/store.lua`: the settings file and the data directory
- `saforums/format.lua`: thread rows, bookmark filters, permalinks, post text

Site and parsing (pure, no widgets):

- `saforums/config.lua`: site constants, limits, version
- `saforums/session.lua`: HTTP session (login, redirects, cookies,
  Cloudflare detection, injectable transport)
- `saforums/cookiejar.lua`: comma-safe Set-Cookie jar
- `saforums/cp1252.lua`: Windows-1252 codec
- `saforums/json.lua`: JSON decoder (pure Lua 5.1)
- `saforums/indexparser.lua`: index.php?json=1 parser
- `saforums/threadlistparser.lua`: forumdisplay/bookmarkthreads parser
- `saforums/postspageparser.lua`: showthread parser (posts, sidebar,
  pagination)
- `saforums/htmltext.lua`: entity decode, trim, class and tag-matching helpers
- `saforums/posthtml.lua`: post body sanitizer (spoilers, images, embeds and
  smilies to marked spans)
- `saforums/postblocks.lua`: sanitized HTML to layout blocks (para, quote,
  spoiler, image, embed) with PTF bold markers

Caches:

- `saforums/listcache.lua`: thread lists and the index, with freshness times
- `saforums/diskcache.lua`: atomic writes and the non-empty check behind the
  binary caches
- `saforums/avatars.lua`: avatar cache (one fetch per poster, raw bytes)
- `saforums/asyncimage.lua`: non-blocking background fetcher for avatars
- `saforums/imagecache.lua`: viewed images, one file per URL
- `saforums/retention.lua`: size cap on the viewed-image cache, least recently
  viewed out first

## Version

`VERSION` is the single source. `_meta.lua` version and
`saforums/config.lua` version must match (test-pinned in meta_spec and
cookiejar_spec). Release tags `vX.Y.Z` trigger CI to build and attach the
zip. The App Store plugin manager regex-extracts `_meta.lua` version for
update detection.

## Release flow

Commit and push verified work (the standing push grant in the global
file; force-pushes still need approval), wait for CI to go green, then
tag: annotated `vX.Y.Z` at the release commit, message = the
`patchnotes.md` entry verbatim (`--cleanup=verbatim`; the full tag
procedure lives in `~/.zcode/AGENTS.md`). Entries are headed
`## vX.Y.Z (YYYY-MM-DD): Title`; `.github/scripts/release-notes.sh vX.Y.Z`
prints one. The tag triggers the zip build, which titles the Release with that
heading and uses the entry as its notes; verify the zip asset landed. Version carriers: `VERSION`,
`_meta.lua`, and `saforums/config.lua`, test-pinned per above.

## References

- `PARITY.md`: the 1:1 Awful.app program (Wave A-D)
- `spec.md`: the full contract (semantics, endpoints, HTML, rendering, voice)
- `~/.gitrepos/Awful.app`: read-only reference clone (scraping facts,
  design tokens, voice register; unlicensed upstream: facts only)
- `~/.gitrepos/koreader`: read-only reference clone (API truth)
- `.repos/`: community plugin shelf (read-only, git-ignored)
