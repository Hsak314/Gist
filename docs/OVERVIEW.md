# Bin (working name; "Gist" on disk)

## 1. What it is
One "bin" on the Mac where everything worth saving for later gets deposited.
"Bin" is a placeholder; the shown name (`CFBundleDisplayName`) can change at any time.

## 2. Settled (2026-12-26)
- **Very basics first.** Get the smallest version right, then build on top of it. No feature starts before the one under it works
  in the installed app.
- **Native look.** Standard Mac window and controls.
- **Start from Capd's code** where it helps ([jamiedavenport/capd](https://github.com/jamiedavenport/capd), MIT: keep its copyright notice).
  Engine and capture code only, not its interface.
- One module, one program, Swift 5 mode, no packages, no resource files, no app extensions, no entitlements.
  So: no share menu, no Apple Events, and outside libraries only as source.

## 3. Current state: version 0.2 (2026-12-26)
One window, "Items": drop anything on it, it is saved and shown as a tile, newest first. ⌫ or right-click › Delete moves
items to the Trash. Double-click opens an item; dragging a tile copies it into another app. ⌘F finds. Both ⌘ and both ⌥ keys add what is in front in any app. Not yet: previewing or pasting.
Contains no Capd code so far. Also has the Calls panel (§4). Open: what comes next, and the name.

| File (`Sources/`) | Responsibility |
|---|---|
| `Item.swift` | The saved record (`file`, `link`, `text`, `color`) and `Dropped`, a thing read from a drag. |
| `DropReader.swift` | Pasteboard → things to save. Order: real file, promised file, link, colour, text, image, then every raw type as is. |
| `ItemWriter.swift` | Saved item → pasteboard, for dragging out. |
| `Post.swift` | A post from X or Reddit, and reading it from a browser's drag. |
| `PostSaver.swift` | Puts a post and its files together. |
| `Page.swift` | A web page, reading it from a browser's drag, and writing it as `Page.html`. |
| `PageSaver.swift` | Puts a page and its files together; finds the picture behind a comic's miniature. |
| `Original.swift` | The page in its own look: puts its parts, styles, fonts, pictures and icons together as `Original.html`. |
| `PageBlocks.swift` | A page as a list of paragraphs, tables, pictures…, for Reader. |
| `PageView.swift` | Reader: draws those with macOS's own parts and text styles. |
| `FileDrag.swift` | Dragging one picture or video out of an open page or post. |
| `PageWindow.swift` | Shows a saved page. |
| `Downloads.swift` | Downloads files, for posts and pages; asks Redgifs for theirs. |
| `Allowance.swift` | Counts what a save downloads and asks above 10 MB. |
| `PostWindow.swift` | The special view of a saved post. |
| `Library.swift` | Saving, deleting, moving, failures, noticing changes from outside. |
| `LibraryFolder.swift` | The folder's format, reading it, choosing and copying it. |
| `Capture.swift` | Adding from any app: the keys, copying what is selected, the web page or document in front. |
| `CaptureOverlay.swift` | The panel that shows it and asks. |
| `Search.swift` | Reads what is in each item, in the background, and finds it. |
| `LibraryPanel.swift` | Library Folder…: where it is, moving it. |
| `Stream.swift` | Joins a video that a site offers only as a stream. |
| `Arrival.swift` | What hovers or is being saved, for its tile. |
| `ItemsWindow.swift` | Window, grid, opening, drop target and outline, empty state, error sheets. |
| `ItemTile.swift` | The tile: Quick Look preview, icon, text, link or colour, with name and kind. |
| `App.swift` | Launch, menus; quitting waits for copies in progress. |
| `Calls/` | The Calls panel (§4). |
| `SelfTest.swift` | `Gist --selftest <new folder>`: checks through the real drop path plus PNGs of the window, in a throwaway library. |

**Storage:** one folder per item, `<date> <title> <start of its id>/` = `item.json` + `Content/` with ordinary files. In
`~/Library/Application Support/local.gist.mac/Items/` until the owner chooses another folder (Library Folder…, ⌘,), such as iCloud Drive.
Built in the local `Staging/` and moved in one step, so an item is either whole or absent, and a synced folder changes once per item.
Never edit an item in place bit by bit: put changes together and write once. Changes from outside (Finder, another Mac) come through
FSEvents. Files that are only in iCloud aren't downloaded for the overview. Files dropped on the window are copies (APFS clones); originals are never moved. With `linked` in `item.json`, the file in
`Content/` is a Finder alias and the thing itself stays where it was.
Aliases and symbolic links save the real thing.

**Search:** `Search/<id>.json` beside `Staging/`, always on this Mac: the words of an item and what its first pictures show. Read again when the item's main
file changed or `Search.version` went up; can be deleted at any time.

**Posts:** a `link` whose `item.json` also says `post`, with `post.json` and the media in `Content/`. An older version shows it as a link.
**Pages:** a `link` whose `item.json` also says `page`, with `page.json`, `Page.html`, `Page.txt` and folders with the files in `Content/`.
The browser extension is in `extension/`: `post.js` for X and Reddit, `page.js` for everything else, `ask.js` answers the keys in both. In Helium, Extensions › Developer mode › Load unpacked. After an update, press its reload arrow there.

**Only testable by hand:** AppKit delivers promised files (Photos, Mail, images from a browser) only during a real drag.
`tests/sites/` compiles the app's own page code on Linux (`linux/` stands in for AppKit and the downloads) and saves real sites with it: `build.sh`, `run.mjs`, `sites.txt`.
`tests/mouse.swift` double-clicks and drags out of the real app, on GitHub's Mac only. The picture that follows the pointer is only visible by eye.

## 4. Calls panel (2026-12-26)
**Confirmed working on 2026-12-26.** Stops macOS turning other sound down during calls. 
Adapted from CallGuard 3.3.1 (MIT, `docs/licenses/`). Opened from the headphones button or Window › Calls (⌘1).
Both switches start off, are remembered, and work only while Bin is open.
- **Full volume:** macOS lowers other sound on the output the call app uses. During a call the Mac's speakers, muted, become the
  system output; Bin captures everything before it is lowered and plays it on the earbuds. Needs earbuds that are a separate device
  from their microphone (Bluetooth, plug-in); not the Mac's speakers.
- **Mac's microphone:** keeps the system input off Bluetooth earbuds, so they stay out of 16 kHz headset sound.
- **Permission:** System Audio Recording only. Unlike microphone and camera, `tccd` requires no signing entitlement for it, so no admin step.
- **Listens before taking over** (our change): without permission macOS delivers silence, and taking over would silence the Mac.
- **Left out:** mic lock (another app does it), music effects, sleep timer, volume boost, status file, login item.
- A call = an app recording and playing at once.

| File (`Sources/Calls/`) | Responsibility |
|---|---|
| `CallAudio.swift` | Decides: is there a call, listen or take over, when to step aside. |
| `TapEngine.swift` | Captures and plays: process taps, private output, `Mixer`. |
| `Outputs.swift` | `DecoyOutput` (muted speakers, volume keys, crash recovery) and `MacMicrophone`. |
| `CallsPanel.swift` | The panel. |
| `CoreAudio.swift` | Core Audio helpers. |
