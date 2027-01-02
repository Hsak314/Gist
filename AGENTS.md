# Gist (shown name: Bin)

One window where everything worth keeping for later is dropped and saved.

**This repository is public.** Never commit saved items, keys, personal details or paths of someone's Mac.
Gist is an exception to the owner's other apps (2027-01-02): it's written, built and tested on the owner's Mac, by the AI itself. Only what isn't about macOS is tested on GitHub: the extension in Chromium, and real websites.

## Every change
1. Read `docs/OVERVIEW.md` (decisions, files). Do only what was asked; unclear or risky: ask first.
2. Add a check for a new feature to `Sources/SelfTest.swift`, so nobody has to test it by hand. It runs in the signed app on the owner's Mac (`tests/signed.sh`), in a library of its own.
   With `-Hand YES` it also moves the real pointer for some seconds: only while nobody uses the Mac. `tests/mouse.swift` and `tests/run.sh` take over a whole Mac, so only GitHub's, if someone starts the workflow Test.
   Changed how pages are read or saved: `tests/sites/`, on Linux, saves 100 very different real sites and compares the copies: words, pictures, fonts,
   height, looks, and what Reader keeps. GitHub runs it by itself (workflow Sites; its log names each page and why it needs a look). What
   you fix there also gets a small made-up page in `tests/page.mjs`.
3. Update **State** below, and **Decisions** for big ones. Commit code and notes together.
4. Build and sign it on the Mac, run the self-test there, look at its pictures. Then `bash send.sh` pushes the branch and `bash send.sh here` moves `main` to it. No pull request needed.
   If the extension or the pages' code changed, wait for the workflow Sites first.
5. Tell the owner what to try, what wasn't tested, and the line that puts the dev version on their Mac: in the private repository
   `apps`, `sync.sh dev "Gist"`.

Keep `func applicationDidFinishLaunching(` and its `{` on one line in `App.swift`: the dev build adds a menu item there.

## State
- 0.2. Works, tested in the cloud: saving every kind of drop, deleting, double-click to open,
  dragging one or several items into other apps, ⇧-click for a range, ⌘⌫ to delete. What hovers is shown first in the library; what is being saved shows its progress.
- **Posts** dragged from X or Reddit: whole, with photos, videos (Redgifs too), 20 replies or as many as asked for, in their own view. Confirmed on real
  pages by the owner. Only tested on made-up data: the post a Reddit post passes on; long X posts since their texts were corrected.
  The view is AppKit (2026-12-31): large photos and several of them scroll smoothly. With extension 2.7 a post from X also has the two looks below, and its
  numbers again, which X had renamed. Both were tried on four public posts on the real X, signed out (2026-12-31); signed in, never. Replies X hasn't loaded yet are missing in its own look. Posts saved before have neither: save them again.
- **Tiles** say by their shape what they are: a post is a speech bubble with its author, words, picture and likes; a page a browser's window, a comic a book, a YouTube page a screen; a link a capsule; a text a sheet with a folded corner, a document its first page
  with its kind; a photo has its own proportions, a video is film, a sound a record, a colour round; a folder is a folder that things look out of, what was added at once a pile. Hidden ones all have the same shape. `-Only tiles` draws them all into pictures (`tiles-*.png`).
- **Preview** (space, ⌘Y, or double-click on all but folders, pages, posts and links): the thing itself as macOS shows it, beside it notes that can be written there, where it's from and its screenshot.
  ←/→ go on, ⌘O opens it in its app, ⌘R or right-click shows it in Finder. What was added at once with the keys is one tile and is shown together, with one note for all, then one by one.
- **Folders**: in the sidebar (⌃⌘S), in each other as deep as the owner likes, by name. At the top is All: every item, whatever folder it's in, and the outermost folders as
  stacks. Drag an item onto another, ⇧⌘N, or the menu makes one; double-click opens it, esc leads out. Anything can be dropped on one, there and in the sidebar; the panel of the keys offers them too.
  **Hiding** (⌘L): of the picture only a soft mix of its colours is left, and all words look the same. Only for the eye: what is hidden can still be opened, dragged and found.
- **Any other page**, with the handle the extension puts on it: its words, pictures and videos without menus and adverts, opened in the
  app without the network. Comics: a chapter with all its pages, or miniatures, also on several pages, with the page behind each. Below a chapter or article come its comments (20, or as many as asked for) on Webtoon (the first 20 tried on the real site) and WordPress (never tried); on Webtoon answers to them don't. Over 10 MB it asks first; so
  do posts. The extension's half was tried on about 35 real sites (`node tests/page.mjs https://…` says what it takes from a page); real
  downloads, and miniatures of a real comic, never.
- **Two looks** for a page saved with extension 2.3 or later: Reader (Gist's) and Original (the site's own styles, fonts and pictures, no scripts), switched in
  its toolbar; the last choice stays. On 2026-12-31, of the 85 sites of `tests/sites` that let the server in, 73 were as they should be. The others:
  videos of another site show as a grey box, fonts that a script fetched are replaced, Stack Overflow kept sending the browser on. 15 sites turn servers away. Original takes at most 400 pictures, the largest first. Pages saved before have only Reader.
  In a comic's Original, a miniature opens the saved page (←/→ between them, esc or ⌘[ back); other links open in the browser.
  Reader is drawn with AppKit, no web view (Original uses one). Both looks pass on GitHub's Mac (macOS 27).
- **Dragging out of an open page or post**: a picture or video goes as its file, a copy. A post's or page's tile still gives its link only. Passes on GitHub's Mac; particular apps never tried.
- Known limits of pages: nothing behind a sign-in or a check for robots can be downloaded (the words still come along); a player that
  puts its video together itself is a link, and on YouTube the miniature with title, channel, description and comments (20, or as many as asked for); pictures a page hasn't loaded are counted and named.
- **Search** (⌘F): every word of titles, texts, PDFs, documents, posts, pages and names in folders; the words in pictures and what pictures show,
  as macOS names it (in English only). Best first. All words are read before any picture: a new build's first pictures
  take macOS about a minute, later ones well under a second. Not yet: by meaning, sound, videos. A text edited in another app is read again after the next save or start.
  Pictures can only be tested on a real Mac (`tests/signed.sh`): macOS reads none on GitHub's virtual ones.
- **Adding from any app**: both ⌘ and both ⌥ keys at once. A panel shows what would be added: what is selected (text, files, pictures), or else the
  open web page or document. ⏎ or the same keys add it, esc doesn't. Files are saved as links to the original, unless they are only there for a while.
  The panel shows all of a post, page or text, as wide as itself, while it is downloaded (a bar below it says how far); what isn't added is deleted. With extension 3.0 a field says how many replies or comments
  come along, up to 2,000, on X, Reddit, YouTube, Webtoon and WordPress: the page then loads more by itself, scrolling behind the panel, and is put back. Only tried on made-up pages of these five, never on the real ones. A drag still takes 20.
  The panel can be dragged by any empty part of it, and resized by its sides, bottom and lower corners (not below 440×200 for the thing; the size is remembered). It stays when something else is clicked, so files, pictures, texts and links
  can be fetched and dropped on it: they're added together with the thing, files as links to the original. A page or post can be saved as only its link.
  The panel takes a note, and keeps a screenshot of the app, of the full screen, or none; if nothing else can be added, the screenshot is the item. That needs Screen Recording, asked for only by its button; macOS asks again about monthly.
  A text remembers its document or web page (right-click). A web page comes whole with extension 2.6 (2.8 for its source), else only its link. An open email is only the email: in Gmail with extension 2.9 (made after how Gmail is known to mark it, never tried on the real one), in a mail app its words, with nothing selected. Needs Accessibility, which an administrator
  turns on (without it, the keys say so); works while the app is open. Tested on GitHub's Mac with TextEdit, Finder and Chromium; Helium 0.17 with hidden toolbars tells its address too. Never tested: other apps, other apps' full screens,
  downloading pictures selected in a real page, the keys on a real keyboard. Known limits: in a page's embedded frame, only the link.
  What 17 apps put on the clipboard was recorded on GitHub's Mac (2026-12-31); `kindChecks` in `SelfTest.swift` repeats it, about 60 kinds. When an app's copies come out wrong, record
  its types and add them there. Apple's limits: Contacts copies only a name (a drag gives the card), Photos its own version, perhaps smaller. Never tried: Notes with pictures,
  Mail, Reminders, Numbers, Pages, Keynote, and other makers' apps (WhatsApp, Telegram, Discord, Obsidian, Things).
- **Removing parts** (the eraser in a page's, post's or text's window): click what isn't needed, in either look; it turns to dust, the page closes up, and it's gone from the other look too.
  In a text: select, then ⌫. Of things added at once, the eraser or ⌫ deletes the selected ones (to the Trash). ⌘Z, or Restore All. Nothing of a page is deleted. Pages saved before extension 2.8 have no numbers that
  both looks share: there each look has its own. Search still finds what was taken out of a page, and its tile keeps its picture.
- **Library folder** (⌘,): can be moved, for example to iCloud Drive. Tested with ordinary folders; never with real iCloud.
- When X or Reddit change their pages, posts arrive as plain links and the handle says "Only the link"; then fix `extension/post.js`.
- Never tested by itself: drags from and to particular apps (Photos, Mail, browsers), how the dragged picture looks.
- Open: after editing an opened item, its tile keeps showing the old text or picture (a picture until the app restarts). Dragging a link
  or the handle in Helium becomes slow over other apps; cause unknown.
- Next, asked for by the owner: a look by the owner at Reader; finding anything by meaning, on this Mac only: words, pictures, sound, videos (begun: see Search). Then the name.

## Decisions
Older ones: `DECISIONS.md`.
- 2027-01-01 (the owner): the panel shows the real thing in full, not a tile, and everything in it shares the same two edges. The number of replies starts at 20 each time.
- 2027-01-02 (the owner): 0 replies or comments is a number too, in both looks. A reply on X is never older than the post, nor something that was on the screen before the post was opened (a profile stays there for a moment after its address is gone), and there are none if X counts none. Extension 3.1.
- 2027-01-02 (the owner): a post is set larger the shorter it is (20, 17; replies 14), with the symbols `heart`, `repeat`, `bubble.right`, `chart.bar.xaxis`, medium. Numbers and dates are English, as the rest of the app. An extension older than 3 can't load more replies: the panel says so.
- 2027-01-02 (the owner): every kind of tile has its own shape, so that it's recognised at a glance. Drawn in code, not with views: fast to scroll, and the same when dragged or blurred.
- 2027-01-02 (the owner): the panel stays until Add, Cancel or esc. The keys again add only if the panel has the keyboard; else they give it back.
- 2027-01-01: the panel asks the page for more through the clipboard (it pastes the number to the browser alone, and puts the clipboard back): no new permission, and nothing new listens.
  A page stops loading when the panel hasn't asked for 5 seconds.
- 2027-01-01: comments that are recognised are taken apart from the page, however many there are, so that the number always counts. Before, a page with more comments than words of its own had all of them.
- 2027-01-01 (the owner): everything that came along is kept, in `Raw/`, so that old items can be shown in new ways. What macOS only converted, or is there already, isn't.
  Of a page's source, scripts and what was typed or is secret are left out.
- 2027-01-01 (the owner): files stay linked; the alias finds them after they were moved. Screenshots not chosen are never written.
- 2027-01-01: things added at once are a folder inside, so older versions and other Macs can read them; double-clicking them shows them, and never leads to Finder (the owner).
- 2027-01-01 (the owner): parts that are taken out can always be put back, so a page is never changed, only what is shown of it.
- 2027-01-01 (the owner): as Safari does when it hides something distracting. Apple keeps that effect to itself, so `Dust.swift` draws one of its own; with Reduce Motion it only fades.
- 2026-12-31: what is in a folder is written in the folder's record only: one file changes, and nothing of the items themselves. Deleting one asks
  whether its items go too; without them, they're in the folder around it.
- 2027-01-01 (the owner): a sidebar with All and folders in folders. Should two Macs put two folders into each other, one of them is shown at the top; the files stay as they are.
- 2027-01-01 (the owner): the panel's glass materializes and dissolves (SwiftUI's `.glassEffectTransition(.materialize)`, which only works inside a `GlassEffectContainer`; without one it just fades). Keys typed while it dissolves go to the other app.
- 2026-12-31: hiding is a blur and no lock; the files stay ordinary files. A tile made of a small blurred picture, not a live filter: nothing can be read through it, and scrolling stays fast.
- 2026-12-31 (the owner): the view of a post is AppKit, not SwiftUI. Players are made only when scrolling rests: making one takes macOS long.
- 2026-12-31: X's own look of a post is only the post's column (or the post itself on a timeline), not X's menus.
- 2026-12-31: adding from any app copies as ⌘C does and puts the clipboard back: the one way that works in every app. The owner asked for these keys; an
  app can notice them without a permission, but read and copy only with Accessibility. If nothing is selected, the extension answers that copy with the page, so nothing new listens or talks to the browser.
- 2026-12-31 (the owner): what is already a file is linked, not copied, when added with the keys: a Finder alias in `Content/`, which finds it after it was renamed. Dropping a file on the window still copies it.
- 2026-12-31: a selection with pictures among its words becomes several items, the words and each picture: a text's tile and file can't show them. Pictures under 100 pixels in a web page are icons and are left out.
- 2026-12-31: contacts, events, mails and sounds win over the words beside them; a link that isn't of the web loses to words of several lines, which then keep it as where they're from (Calendar).
- 2026-12-30: search reads each item once, with macOS's own parts only, and keeps what it read in `Search/` on this Mac, not in the library's folder: it can
  always be made again, and a synced folder stays as the owner sees it.
- 2026-12-30: Reader follows Apple's design language (the owner): only macOS's own text styles, colours, spacing and controls. Whatever a site
  did, it becomes one of a few standard parts: title, two kinds of headings, text, small print, list, quote, code, table, box, person.
- 2026-12-31: a page is saved as a description of its parts, from which the app itself writes `Page.html`. So nothing of the site can run,
  every browser can show it, and its files stay ordinary files.
- 2026-12-31: its own look is a second file, `Original.html`, made like Chromium's own page saver does (`frame_serializer.cc`), but downloaded by
  the app, as a drag can't wait. What was in the page is kept as it was drawn; scripts are taken out, and its first lines forbid them and the network.
- 2026-12-31: what belongs to a page: what most of it consists of. Links stay links, except miniatures whose addresses count 1, 2, 3…
  or that lead straight to pictures: those are the thing itself. Chapters and other works count as things of their own.
- 2026-12-31: a page may name any address, so only public ones are asked, without cookies.
- 2026-12-31: the library is ordinary files in readable folders, written once per item, so it can sync through iCloud Drive without costing
  battery and be used without the app. Dev and root versions refuse each other's folder.
- 2026-12-31: macOS's own video player, which the owner wants, with two changes: it goes to the exact moment, because many videos have
  only one full picture and its scrubber snapped back to that; and no AirPlay, whose button first searches the network.
- 2026-12-31: what hovers is shown in the library itself, first, where it would land, not in the middle of the window.
