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
- Never tested by itself: drags from and to particular apps (Photos, Mail, browsers), how the dragged picture looks.
- Open: after editing an opened item, its tile keeps showing the old text or picture (a picture until the app restarts).
- Next: what comes next, and the name.

## Decisions
- 2026-12-29: public repository of its own, with a fresh history; public repositories get free test Macs.
- 2026-12-29: tested in the cloud, so the owner doesn't have to and their Mac does as little as possible.
- 2026-12-29: opening opens the saved copy itself, so edits are kept. Dragging out always copies, so nothing leaves the library.
  Items dropped back onto the app's own window are ignored, or they would be saved twice.
