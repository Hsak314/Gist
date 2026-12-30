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
5. Tell the owner what to try, what wasn't tested, and the line that puts the dev version on their Mac: in the private repository
   `apps`, `sync.sh dev "Gist"`.

Keep `func applicationDidFinishLaunching(` and its `{` on one line in `App.swift`: the dev build adds a menu item there.

## State
- 0.2. Works, tested in the cloud: saving every kind of drop, deleting, double-click to open (a color opens the Colors panel),
  dragging one or several items into other apps.
- New: a post dragged from X or Reddit in the browser is saved whole, with its photos and videos (Redgifs too) and up to 20 replies,
  and opens in its own view. `extension/` puts the post into the drag. Everything else stays a plain link.
- 2026-12-30: the first real X post arrived as a plain link: the extension couldn't read X's data. It now reads the visible page as well
  (`extension/post.js`, "X changes its data"). Not confirmed on a real page yet. A handle that says "Only the link" found neither.
- The extension is tested on made-up pages only: the real ones need someone who is signed in. When a site changes its pages, posts
  arrive as plain links again; then fix `extension/post.js`.
- Never tested by itself: drags from and to particular apps (Photos, Mail, browsers), how the dragged picture looks.
- Open: after editing an opened item, its tile keeps showing the old text or picture (a picture until the app restarts).
- Next: what comes next, and the name.

## Decisions
- 2026-12-30: a download is tried three times (Redgifs each time with a new pass, then its smaller file), a post says why something is
  missing, and Try Again fetches only that. A real Redgifs video had failed once on a Mac for a reason nobody could see.
- 2026-12-30: scrolling over a video scrolls the post. macOS's player keeps it for itself otherwise, and the replies couldn't be reached.
- 2026-12-29: a tile takes the first press while another app is in front, as in Finder. Before, that press only brought the app
  forward, and the drag was lost.
- 2026-12-29: posts come from the browser, through the extension, because X and Reddit answer nobody who isn't signed in (tried: 403).
  The app never signs in and never loads their pages; it only downloads the media files. Any page can fake such a drag, so
  `Post.swift` accepts only files from the sites' own servers.
- 2026-12-29: only posts get a special view. Other sites are plain links until one is asked for.
- 2026-12-29: public repository of its own, with a fresh history; public repositories get free test Macs.
- 2026-12-29: tested in the cloud, so the owner doesn't have to and their Mac does as little as possible.
- 2026-12-29: opening opens the saved copy itself, so edits are kept. Dragging out always copies, so nothing leaves the library.
  Items dropped back onto the app's own window are ignored, or they would be saved twice.
