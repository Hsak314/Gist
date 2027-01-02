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
One window, with the folders in a sidebar: drop anything on it, it is saved and shown as a tile, newest first. ⌫ or right-click › Delete moves
items to the Trash. Space or double-click shows an item with its notes (folders, pages, posts and links open); dragging a tile copies it into another app, or puts it in a folder. ⌘L hides. ⌘F finds. Both ⌘ and both ⌥ keys add what is in front in any app. Not yet: pasting.
Contains no Capd code so far. Also has the Calls panel (§4). Open: what comes next, and the name.

| File (`Sources/`) | Responsibility |
|---|---|
| `Item.swift` | The saved record (`file`, `link`, `text`, `color`, `folder`) and `Dropped`, a thing read from a drag. |
| `DropReader.swift` | Pasteboard → things to save. Order: real file, promised file, link, colour, text, image, then every raw type as is. |
| `ItemWriter.swift` | Saved item → pasteboard, for dragging out. |
| `Post.swift` | A post from X or Reddit, and reading it from a browser's drag. |
| `PostSaver.swift` | Puts a post and its files together. |
| `Page.swift` | A web page, reading it from a browser's drag, and writing it as `Page.html`. |
| `PageSaver.swift` | Puts a page and its files together; finds the picture behind a comic's miniature. |
| `Original.swift` | The page in its own look: puts its parts, styles, fonts, pictures and icons together as `Original.html`. |
| `PageBlocks.swift` | A page as a list of paragraphs, tables, pictures…, for Reader. |
| `Parts.swift` | What Reader and the view of a post are drawn with (AppKit): text, pictures, videos, in a column that scrolls. Opens pictures off the main thread and makes players only when it rests. |
| `PageView.swift` | Reader: puts a page together from them. Also only a comic's pages, opened from a miniature in its site's own look. |
| `OriginalLook.swift` | Shows a page or post in its site's own look, and the switch for it. |
| `Cut.swift` | Taking parts out of pages and posts: what they're called, choosing them with the pointer, closing the gap, and both looks without them. |
| `Dust.swift` | The part that is taken out turns to dust (Metal, compiled when first used). |
| `FileDrag.swift` | Dragging one picture or video out of an open page or post. |
| `PageWindow.swift` | Shows a saved page. |
| `Downloads.swift` | Downloads files, for posts and pages; asks Redgifs for theirs. |
| `Allowance.swift` | Counts what a save downloads and asks above 10 MB. |
| `PostWindow.swift` | The window of a saved post; macOS's video player, made exact. |
| `PostView.swift` | A post in Gist's own look, put together from `Parts.swift`. |
| `Library.swift` | Saving, deleting, moving, folders, hiding, failures, noticing changes from outside. |
| `LibraryFolder.swift` | The folder's format, reading it, choosing and copying it. |
| `Capture.swift` | Adding from any app: the keys, copying what is selected, the web page or document in front. |
| `CaptureOverlay.swift` | The panel that shows it and asks: note, screenshot, how many replies, folder. |
| `Attachments.swift` | What is dropped on the panel, and its row there. |
| `Draft.swift` | A post or page the panel shows: downloaded before it's added, moved into the library or deleted. |
| `Screens.swift` | Pictures of the app in front and of the whole screen. |
| `Preview.swift` | The preview: one item, or what was added at once, and going through them. |
| `PreviewSide.swift` | Beside it: notes, where it's from, its screenshot. |
| `Search.swift` | Reads what is in each item, in the background, and finds it. |
| `LibraryPanel.swift` | Library Folder…: where it is, moving it. |
| `Stream.swift` | Joins a video that a site offers only as a stream. |
| `Arrival.swift` | What hovers or is being saved, for its tile. |
| `ItemsWindow.swift` | Window, grid, opening, folders, drop target and outline, empty state, error sheets. |
| `Sidebar.swift` | All and the folders in folders: going there, dropping on them, naming, their menu. |
| `ItemTile.swift` | The tile: reads what an item looks like, with name and kind; the blur of a hidden one. |
| `TileArt.swift` | How each kind is drawn, each in a shape of its own: bubble, browser window, book, film, record, sheet, capsule, folder. |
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

**Folders:** an item of the kind `folder` without files; its `entries` are the ids of what is in it, other folders too. The entries themselves don't know it. An id that isn't there (yet) is left alone.
`hidden` in `item.json`: blurred. An older version leaves folders (or those in folders) out and shows everything else beside each other, unblurred.

**Added at once:** a `folder` that also says `together`: one tile in All, no folder in the sidebar, deleted with what is in it.
**What is kept besides:** in `item.json` `note` and `from` (app, window, address); `Screenshot.heic`; `Raw/` with every type the other app put on the clipboard, a page's source
(`Page source.txt`, without scripts) and a post's data as the site sent it (`Post data.json`, `Post source.txt`). Nothing reads `Raw/` yet: it's for what may be made of it. Since extension 2.8 every part
of a page has the same number in both looks: `k` in `page.json`, `data-gist` in `Original.html`.

**Parts taken out:** `cut` in `item.json`, one list of names per step (`Cut.swift` says which). `page.json`, `post.json` and `Original.html` stay whole; the looks leave these parts out.
A text is changed itself, so that other apps get it as it is now; how it was is in `Whole/` beside `Content/` until it's restored, and `cut` only says so. An older version shows everything.

**Search:** `Search/<id>.json` beside `Staging/`, always on this Mac: the words of an item and what its first pictures show. Read again when the item's main
file changed or `Search.version` went up; can be deleted at any time.

**Posts:** a `link` whose `item.json` also says `post`, with `post.json` and the media in `Content/`; from X also `Original.html`. An older version shows it as a link.
**Pages:** a `link` whose `item.json` also says `page`, with `page.json`, `Page.html`, `Page.txt` and folders with the files in `Content/`.
The browser extension is in `extension/`: `post.js` for X and Reddit, `page.js` for everything else, `look.js` describes how either looks for `Original.html`, `ask.js` answers the keys in both, and has more replies loaded when the panel asks. In Helium, Extensions › Developer mode › Load unpacked. After an update, press its reload arrow there.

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
