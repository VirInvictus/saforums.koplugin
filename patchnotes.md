# patchnotes

## v0.7.0 (2027-01-01): Show only one poster's posts

- Hold a post and choose "Show only posts by" its poster to read a thread
  without everyone else, which suits Let's Plays and long effortpost threads.
  Page turns and jumps keep the filter, and the title starts with the poster's
  name.
- Hold any post there and choose "Show all posts" to go back to the post you
  started from.
- Reading this way never marks anything read. "Mark read to here" is not
  offered while the filter is on, because the site numbers filtered posts
  separately and the mark would land in the wrong place.

## v0.6.1 (2027-01-01): Split the UI into focused modules

- Opening a page directly ("Open first page", a page turn, a jump) starts at
  the top of the page again. Since v0.5.6 it skipped to the first unread post,
  which is meant only for continuing a thread.
- Development: the 1,400-line UI file is now one small core plus a module each
  for the forum index, thread lists, reading and post cards. Row text,
  permalinks, settings access and the image cache moved into modules of their
  own with direct tests. Nothing else behaves differently.

## v0.6.0 (2027-01-01): One view per thread, a font size setting and less dead code

- Turning a page replaces the page you were on. Back returns to the thread
  list in one press however far you read, memory use stays flat, and avatar
  downloads for a page you left stop. If the next page fails to load, you
  stay where you were.
- New setting: Tools > SA Forums > Post font size, from 12 to 22. The default
  is the size it has always been.
- "Fetching..." messages appear while something loads and go away when it is
  done. They used to appear after the wait and then sit on top of the page.
- "Clear session" asks before logging you out.
- Images you have viewed are kept up to 64 MB; after that the ones you have
  not looked at for longest are deleted.
- Removed the unused EPUB and HTML renderers and the check for old EPUB files
  at every KOReader start. Thread files left by v0.1.0 in the plugin's data
  folder are yours to keep or delete.
- Docs: README, spec, roadmap and the parity plan match what ships.

## v0.5.7 (2027-01-01): Fix stale lists and thread-open crashes

- "Refresh forum list" shows the refreshed list. It used to fetch the new one
  and leave the old one on screen.
- Unread counts are fetched again after you continue a thread or mark it read
  to a post, instead of showing the old numbers for up to 15 minutes.
- Opening Bookmarks while logged out asks you to log in.
- Tapping the "Favorites:" heading no longer closes the forum list, and
  backing out of a favorite forum returns to it.
- A list that finishes updating in the background no longer covers the
  announcement you are reading.
- A post without a post number no longer crashes the thread. "Mark read to
  here" is only offered where it can work.

## v0.5.6 (2027-01-01): Show quotes, punctuation and images correctly

Reading fixes: what the poster wrote is what you see.

- Long quotes show their first three lines again. On a device they collapsed
  to an empty box above "+N lines".
- Bold text and your own name render bold inside quotes and spoilers instead
  of leaving stray symbols, and your name inside bold text no longer ends the
  bold early.
- Ampersands, quotation marks, apostrophes and angle brackets show as
  themselves. Posts used to display codes such as `&amp;` and `&quot;`.
  Curly quotes and accented letters in thread titles decode too.
- Continuing a thread opens at the first unread post. It used to open at the
  top of the page, and past page one it marked every post as unread.
- Text on long pages is no longer cut off at the right edge, and the page no
  longer scrolls sideways.
- Images with a query string, a site-relative address or an attachment
  address open when tapped. Viewed images are kept and open instantly the
  second time, and two images with similar long addresses no longer swap.
- A spoiler that contains underlined text or an image stays hidden to its
  end.
- A link only becomes a video placeholder when it points to YouTube, not when
  the address contains "youtu". Image links with a query string are
  recognized.
- Threads with a single vote show it, and the gap beside a quote's bar is
  back.

## v0.5.5 (2027-01-01): Keep session cookies and cached avatars safe

Hardening for the login session and the avatar cache, and a smaller
download. Nothing looks different on screen.

- Other sites can no longer touch your login. Opening an image from a
  third-party host could store that host's cookies in your Forums session,
  or log you out. Only the Forums' own hosts can set or clear cookies now.
- Your session cookies are only ever sent over https, and never to an
  address that merely looks like the Forums.
- When the Forums log you out, the plugin notices. The site marks a removed
  cookie with the word "deleted", which used to count as still logged in.
- A login or other form post is never replayed to a different site when the
  server redirects it.
- Avatars are written to disk in one step, so a crash or a full disk cannot
  leave a poster with a blank face forever. Blank files left by older
  versions are fetched again.
- Posters whose sidebar starts with a custom title image now get their real
  avatar.
- Background avatar downloads reject error pages, cut-off transfers and
  anything over 4 MB instead of saving them as a face.
- The release zip contains only the plugin. Earlier zips also installed the
  test suite, a second copy of the HTML parser and the development notes.
- Development: the tests now also run on LuaJIT, the runtime KOReader uses
  on a device.

## v0.5.4

One fix from the first v0.5.3 device pass.

- Tapping an attachment image no longer errors with "Network error:
  invalid host 'nil'". Attachment images carry a site-relative address
  (attachment.php?attachmentid=N); the viewer needs an absolute one, and
  the fix anchors relative sources to the site root when a post is
  parsed.

## v0.5.3

Avatars fetch in the background; nothing blocks the reader anymore.

- Avatar fetching is back ON by default, through non-blocking sockets
  resumed between screen updates instead of blocking connections on the
  reading path (the v0.5.1 freeze on e-ink devices). Fetches run two at a
  time with 15-second deadlines, stop the moment you close the thread,
  and swap in as one repaint that keeps your place; cached faces still
  appear instantly from the device before anything touches the network.
- Truncated or unterminated downloads now fail instead of caching, so a
  dropped connection cannot leave a poster with a permanently corrupt
  face.
- A background swap no longer repaints when you have already moved on to
  another page or a dialog.
- The plugin menu's "Fetch avatars over the network" toggle now turns
  background fetching OFF; leave it on unless you prefer cached faces
  only. The first fetch to each site may pause briefly while its name
  resolves.

## v0.5.2

One change over v0.5.1: the avatar pass can no longer freeze the reader.

- Avatar fetching is off by default. The v0.5.1 pass fetched every
  uncached poster's avatar through blocking connections on the UI thread,
  which on e-ink devices froze the reader for as long as the fetches took.
  The pass now reads the on-device cache only: faces you have already
  fetched still appear, immediately, and nothing touches the network on
  open. A "Fetch avatars over the network" toggle in the plugin menu
  restores fetching for anyone who wants it; background fetching is the
  planned end state.

## v0.5.1

Two device fixes over v0.5.0; no new surfaces.

- Opening a thread no longer needs a page-turn press to appear on Kindle.
  The thread view and the list menus now claim a full-screen refresh when
  they are shown: a plain show enqueues no refresh of its own, and the
  fetching toast's small box refresh was suppressing KOReader's
  full-screen fallback, leaving the painted page off the e-ink panel. The
  emulator redraws the whole framebuffer on every refresh, which is why
  kodev never showed it.
- The avatar pass is gentler: custom-title art and post icons no longer
  enter it (each was costing a blocking fetch per decorated poster, fetched
  as a 40px avatar), the yield between fetches widens from 0.05s to 0.25s,
  and avatar fetches carry their own 5s block / 15s total timeouts so a
  dead image cannot stall the reader.

## v0.5.0

Wave B of the parity program: the lists and the bookmark shelf catch up to
the posts view.

- Thread lists read like the reference client: page counts, replies,
  ratings, "Killed by" last poster on threads you have read, "Posted by"
  on ones you have not, sticky and closed markers, and the bookmark star
  as a letter tag ([O] orange, [R] red, [Y] yellow, [C] cyan, [G] green,
  [P] purple).
- Hold any thread row for the full menu: open first or last page, continue
  at the first unread post, copy the link or title, mark read (never-opened
  threads only) or mark unread, set the star color, and add or remove the
  bookmark.
- Tapping a thread you have seen continues at the first unread post; a
  never-opened thread opens on page 1 without touching your read state.
  Backing out returns to the list exactly where you left it.
- The bookmark shelf gains a persisted filter: all, unread, read, or a
  single star color.
- Per-forum tag filters: pick a tag once and the forum remembers it.
- Site announcements appear on forum lists; tapping one fetches the body
  (read-only) and renders it in the same post view. What you have read is
  tracked on the device, by title.
- The forums index gains a favorites section (pin any forum, reorder by
  hold menu) and collapsible forum groups.
- Jump to page on lists; pagination hides the older-page link when a page
  comes back under 40 rows.
- Polite list caching: forum lists 15 minutes, bookmarks 10, the forums
  index 6 hours; a fresh list opens instantly with no request at all, a
  stale one renders immediately and refreshes in the background, and an
  explicit refresh always bypasses the cache.
- Back-stack fix: screens now stack, so closing a thread reveals its list
  rather than quitting the plugin; a background list refresh never swaps a
  list out from under an open thread.

## v0.4.0

Wave A of the parity program: the posts view reads like the reference
client, in grayscale.

- Design tokens retuned to the reference's posts-view palette: near-white
  page, white cards, hairline #ddd rules, 30%-black meta ink, and a seen
  tint flattened from the reference's blue to its luminance.
- Quotes longer than three lines collapse to three plus a "+N lines"
  control; tapping expands, tapping "less" collapses again.
- Spoilers render as inverted white-on-black cards, masked until tapped;
  a tap toggles every spoiler in that post.
- Hold a post for its action menu: copy the permalink (the reference
  client's format), copy the post's text or its BBcode (fetched from the
  site's own quote form), or mark read to here (the setseen POST, with the
  card list re-tinting in place).
- Author badges parsed from the post's class list: [admin], [mod], [PT],
  and [OP]; registration dates hidden in the forums whose tweaks hide them
  there (FYAD 26, 154, 196, BYOB 268).
- Your own username renders bold in post bodies, and quote headers citing
  you carry a "(you)" tag.
- Image blocks carry their URL: tap to fetch and view full-screen; a dead
  fetch answers "[dead image: name]".
- Tweet, bluesky, video, and linked-image bare links render as labeled
  placeholders; smilies collapse to their typed codes.
- The page selector's label is now the jump control: tap it, type a page.
- End-of-thread marker polished: centered, spaced, and still exactly one
  frog.
- Hardening: post HTML is sanitized before block parsing (raw HTML meant
  paragraph breaks vanished, images disappeared, spoilers stayed
  unmasked); card text widgets carry the card's background (TextBoxWidget
  fills its own buffer white by default, which ate the spoiler black and
  the seen tint); and the session cookie header is scoped to the site's
  own hosts so image fetches never carry credentials to third-party CDNs.

## v0.3.0

The working lurker client: threads open, scroll, and render with avatars.
This is the first release where the full loop works on both the Kindle and
the desktop emulator.

- Native widget renderer: posts compose from KOReader's own widgets
  (TextBoxWidget, ImageWidget, FrameContainer) - no HTML engine, no
  generated files, nothing in the reader history.
- Scrolling works: ScrollableContainer with proper show_parent, page keys
  and touch gestures. (This entry first claimed saved scroll positions; they
  are not saved across pages or restarts.)
- Avatars fetch once per poster, cache on device, and appear beside author
  names after first paint.
- Bookmark shelf with unread counts; tapping a bookmarked thread continues
  at the first unseen post (goto=newpost).
- Forum browsing with thread lists showing unread counts, sticky and
  closed markers.
- Windows-1252 codec, JSON side-channel parser, and cookie jar for the
  site session; multipart POST with cookie persistence for login.
- Thread-book shelf self-cleans by LRU cap (default 100).
- Marketplace-ready: releases ship a zip asset; _meta.lua carries the
  plain-string name and version the on-device plugin stores regex out.

## v0.2.0

The lurker client works end to end, on a Kindle Oasis and in the KOReader
emulator.

- Login with persisted session cookies, forum index, thread lists with
  unread counts, and bookmark shelf; tapping a bookmarked thread opens it
  at the first unseen post (the goto=newpost continue action); holding one
  marks it unread.
- Threads render as bordered post cards in a full-screen native view:
  avatars, custom titles, post numbers, blockquotes with ruled headers,
  spoilers marked, and the 3em end-of-thread frog. Seen posts are tinted;
  new posts stay white.
- The site's read state is respected: every implicit fetch carries
  noseen=1, and only the explicit continue action ever marks anything
  read.
- Page navigation in the view (newer/older with a page indicator) and a
  native page selector bar. Scroll positions are not persisted across
  page changes yet (known limitation, recorded in the spec).
- Login from the device, or import a session's cookies from a desktop
  browser when a Cloudflare challenge blocks the login path.
- The renderer is native widget composition (postblocks + threadview):
  no HTML engine, no generated files, nothing in the reader history.
- Thread-book shelf self-cleans by LRU cap (default 100).
- Marketplace-ready: releases ship a zip asset; _meta.lua carries the
  plain-string name and version the on-device plugin stores regex out.

## v0.1.0

Initial skeleton: spec (the scraping contract and semantics), four-phase roadmap, plugin
stub that loads in KOReader and registers a menu entry. No site functionality yet.
