# Older decisions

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
