# Gist (shown name: Bin)

One window where everything worth keeping for later is dropped and saved.

**This repository is public.** Never commit saved items, keys, personal details or paths of someone's Mac.
Code is written and tested in the cloud, here. The owner's Mac only does the final build and signing, with settings kept elsewhere.

## Every change
1. Read `docs/OVERVIEW.md` (decisions, files). Do only what was asked; unclear or risky: ask first.
2. Add a check for a new feature to `tests/mouse.swift` (the real app, with a simulated mouse) or `Sources/SelfTest.swift`, so
   nobody has to test it by hand.
3. Update **State** below, and **Decisions** for big ones. Commit code and notes together.
4. `bash send.sh` pushes the branch. GitHub's Mac compiles it, runs `tests/run.sh` and, if all passes, moves `main` to it.
   No pull request needed. `bash send.sh wait` says how it went. It failed: fix, commit, send again.
   No Mac free there and the owner wants it now: `bash send.sh here` on their Mac compiles it, runs nothing, and moves `main`.
5. Tell the owner what to try, what wasn't tested, and the line that puts the dev version on their Mac: in the private repository
   `apps`, `sync.sh dev "Gist"`.

Keep `func applicationDidFinishLaunching(` and its `{` on one line in `App.swift`: the dev build adds a menu item there.

## State
- 0.2. Works, tested in the cloud: saving every kind of drop, deleting, double-click to open (a color opens the Colors panel),
  dragging one or several items into other apps.
- A post dragged from X or Reddit in the browser is saved whole, with its photos and videos (Redgifs too) and up to 20 replies,
  and opens in its own view, where names, dates, subreddits, quoted posts and links open the site. `extension/` puts the post into the
  drag. Everything else stays a plain link. Confirmed on real pages: X's text, numbers, replies and
  videos (its new site offers only a stream; `Stream.swift` joins the pieces); a Redgifs video.
- Only tested on made-up data: the post a Reddit post passes on; long X posts, which had got the thread's next post and a hidden link.
- What hovers over the window is shown before it's dropped, and what is being saved has its tile at once, a post with its progress
  (`Arrival.swift`). A file that another app promises shows only its kind's icon while it hovers.
- The real pages need someone who is signed in. When a site changes them, posts arrive as plain links again, and the handle says "Only
  the link"; then fix `extension/post.js`.
- The library can be moved, for example to iCloud Drive (Library Folder…, ⌘,). Tested with ordinary folders; never with real iCloud.
- Never tested by itself: drags from and to particular apps (Photos, Mail, browsers), how the dragged picture looks.
- Open: after editing an opened item, its tile keeps showing the old text or picture (a picture until the app restarts).
- Next, asked for on 2026-12-30: save any website (handle on every page, opens offline in the app, a question above 10 MB); comics: all
  pages of a chapter, or the miniatures with the full page behind each; then the name.

## Decisions
Older ones: `DECISIONS.md`.
- 2026-12-31: the library is ordinary files in readable folders, written once per item, so it can sync through iCloud Drive without costing
  battery and be used without the app. Dev and root versions refuse each other's folder.
- 2026-12-31: macOS's own video player, which the owner wants, with two changes: it goes to the exact moment, because many videos have
  only one full picture and its scrubber snapped back to that; and no AirPlay, whose button first searches the network.
- 2026-12-31: what hovers is shown in the library itself, first, where it would land, not in the middle of the window.
- 2026-12-30: a stream is joined without re-encoding, from its best version, and only from the server its index is on.
- 2026-12-30: a download is tried three times (Redgifs each time with a new pass, then its smaller file), a post says why something is
  missing, and Try Again fetches only that. A real Redgifs video had failed once on a Mac for a reason nobody could see.
- 2026-12-30: scrolling over a video scrolls the post. macOS's player keeps it for itself otherwise, and the replies couldn't be reached.
