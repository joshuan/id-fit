# ID Fit

A local macOS app for turning a folder of document scans into a clean, ordered PDF.

You scanned your passport and ended up with 20 files — some A4, some re-scanned pieces at a different size, resolution or DPI, maybe a multi-page PDF the scanner produced instead of separate files. ID Fit opens that folder, lets you put the pages in order and crop them, and exports a uniform PDF you can print or email.

**Your source files are never modified unless you say so.** Everything you do lives in app state until you explicitly ask for it to be written out — with **Apply…**, or by answering **Apply** when you close a folder that still has edits pending.

## What it does

- **Opens a folder** of scans — JPEG, PNG, TIFF, HEIC and PDF. Each page of a PDF becomes a separate page you can reorder and crop on its own.
- **Reorders pages** by dragging: the card follows the cursor and the others slide aside to open a gap.
- **Auto-straightens only when asked.** Opening a folder does not run detection or propose new crops. Click **Auto-Straighten All**, **Auto-Straighten** in the page editor, or **Auto-Straighten Selected** in the grid to find each document and propose framing. Uses the Vision framework built into macOS, so nothing is sent anywhere and there is nothing to install. A sheet lying crooked comes back with the angle that puts it upright; one photographed at an angle is squared up by its four corners, which you can drag onto the real ones. Suggestions that would cover almost the whole scan are discarded rather than shaving a sliver off a page that needed no cropping.
- **Frames the whole page with ⌘A.** In the editor, ⌘A sets the crop to the entire scan — or, when the page has a format or is tilted, to the largest frame they allow. In the grid, ⌘A selects every page. Crop outlines are drawn white over a dark edge, so they stay visible on light and dark scans alike.
- **Duplicates pages with ⌘D** — the page being framed, or every page selected in the grid. Each copy lands right after its original; the editor moves on to the copy, and the grid selects the copies.
- **Levels a page by its text.** **Level by Text** (the button beside the tilt slider, or ⌘T) turns the page so its lines of writing run level — the deskew document scanners do, reading the lines rather than the paper edges, so it also works on a sheet whose edges are out of the scan. It reads the page's framing when there is one, and says so when it finds no text to go by.
- **Rejects framing with Esc.** In the editor, Esc clears the current page’s crop, perspective correction, tilt and rotation, and frees it of its format, so nothing frames it again until you ask. **All Pages** returns to the grid keeping your edits.
- **Combines up to four parts of one scan.** **Auto-Straighten** looks for separate document regions and selects a two-, three- or four-part composition when it finds them. In the editor, press **1–4** or use **Page → 1 Part / 2 Parts / 3 Parts / 4 Parts** (also in **More → Number of Parts**) to choose the mode yourself. Draw any missing regions and adjust their corners independently. Choose **Vertical** or **Horizontal** for the combined image. Press **C** or choose **Cycle Part Order** to move the first part to the end. Hold **C** and click parts to assign first, second, third and fourth place; the remaining numbers update automatically, keeping their relative order. Releasing C after clicking keeps that order. **Redraw Parts** clears the regions. The result has a white background, outer margins and a 2-pixel gap between parts. **Save JPG…** writes a separate image; **Apply…** in the top toolbar replaces the source file with the combined result.
- **Shows a live result preview** in the editor’s upper-right corner, including all parts rectified and combined. The grid and filmstrip show the same result. Hold **Space** to see it at full size in place of the page — the way to check a straightened photo for distortion; zoom works there too, and letting go returns to the framing.
- **Crops each page individually.** Drag a rectangle on a page and that page is framed; every page keeps whatever shape suits it. This is how a folder starts out.
- **Straightens a crooked scan by hand** with the tilt slider, for the ones the detector missed. Turning a page nobody has framed frames it as it goes: the crop is the largest upright rectangle the turn leaves inside the scan, so the page comes out square and whole with none of the empty corners a turn brings in. Back to zero and the frame lets go again; a crop you drew yourself is never replaced, only moved and shrunk as far as the turn demands.
- **Or crops pages to a format**, so they come out uniform even when the sources differ in size and DPI. Select the pages and pick a format from the toolbar's format menu — A4, A5, ID card, passport page, or a custom ratio; *Free* lets them go again. Only the selected pages change, so an A4 letter and a passport can share a folder. In the editor the menu acts on the page shown, or on the selection it is part of, and *Use This Shape as Page Format* turns one page's framing into the format. Each page is held to its shape, laid sideways where a scan calls for it, and a small badge on its thumbnail (A4, A5, Passport, ID, or the custom proportions) says which.
- **Makes up a trimmed scan with white paper.** A scan cut narrower (or shorter) than the sheet it was printed on can still come out as that format: *Fit Whole Scan with White Margins* in the editor's **More** menu frames the whole scan in the page's format and fills the rest with white. Hold ⌥ while dragging the frame to slide the white to one side, or while dragging a corner or edge to reach past the scan — the format is kept. The white is part of the page in the previews, both exports and when applied to the original (a PDF page with white margin is replaced by its pixels). Not on a turned page, whose turn keeps the frame on the scan.
- **Processes a selection.** Click a page in the grid to select it and double-click to open it for framing; ⌘-click individual pages or Shift-click a range. The keyboard works as in Finder: the first page is selected when a folder opens, the arrow keys move between pages, Shift-arrows extend the selection, and Space opens the page. ⌘A selects every page; ⌘L, ⌘R and ⌘T (level by text) act on every selected page. The editor shares the selection: Shift-← and Shift-→ (or Shift-click in the filmstrip) page through while selecting, a capsule over the page says how many are picked, and those shortcuts — with ⌘D, ⌘P and ⌘⌫ — act on all of them while framing stays with the page shown.
- **Zooms.** ⌘+ and ⌘− make the pages in the grid larger or smaller and zoom into the page being framed, ⌘0 goes back. In the editor the mouse wheel, a pinch or ⌘-scroll zooms around the pointer; a trackpad scrolls the zoomed page.
- **Says what a button does.** Every button explains itself on hover, with its shortcut in parentheses. **Auto-Straighten Selected** and **Apply Selected to Originals…** act on that selection independently. Unselected pages keep their pending edits and sources; a selected page sharing their scan receives a separate file when applied.
- **Rotates pages** in 90° steps — ⌘L and ⌘R turn the page you are framing, or every page you picked out in the grid.
- **Combines pages into one PDF on Apply.** Select pages and press ⌘P: they get a coloured *PDF n* badge, and ⌘P again takes them back out. On **Apply** they become one PDF — in document order, with their framing, turns and straightening baked in — named after the first page's file (`scan.png` → `scan.pdf`, or `scan-2.pdf` when that name is taken), and the PDF takes the place of the first of them in the document. The pages then leave their own files exactly as deleted pages do: scans to the Trash, PDF pages cut out of their PDF, duplicates only from the document. A combination is made only when all of its pages are being applied.
- **Deletes pages on Apply.** ⌘⌫ marks a page — or every selected one — for deletion; it stays in the grid faded with a trash badge, is left out of exports, and ⌘⌫ again takes the mark back. In the editor, marking moves on to the next page. Nothing leaves the folder until **Apply**: a duplicate only leaves the document and its scan stays for the other page, a page alone on its scan sends the scan to the Trash, and a page of a PDF is cut out of that PDF (the untouched PDF is kept in the backups; a PDF left with no pages goes to the Trash). The confirmation sheet lists exactly that before it happens.
- **Exports to PDF** — pages in your order, crops applied, at full resolution. PDF sources stay vector rather than being rasterized. Choose A4, US Letter, or a page that fits the content exactly. An export never replaces one of the scans it is made from, even when it is given the same name.
- **Remembers everything in a `.idfit` document inside the folder**, once you save one. Opening a folder leaves nothing in it; **Save** (⌘S) writes the document, named after the folder. From then on your edits go into it as you make them, and closing the folder or quitting with work that was never saved asks first. Closing a window — or quitting — with edits that are not in the files yet asks whether to apply them, with **Apply** as the default: the files are rewritten with backups kept, a checkmark confirms it, and the window closes. Double-click the document to reopen the folder here. No absolute paths, nothing stored elsewhere: sync the folder to another computer, open it there, and the order and crops are exactly as you left them.

Two explicit, separate actions can touch files:

- **Export cropped files to a folder** — writes each page as its own file, numbered in page order, into a folder you pick (never the one you are editing). If that folder already has files with the same names, it asks before replacing them.
- **Apply changes to original files** — rewrites the sources with their crops baked in. Confirmed by a dialog, and untouched copies are kept in `.id-fit-originals/` unless you opt out. Another scan saved later under a name that was used before gets a copy of its own there (`scan (2).png`), beside the first. Images are re-encoded in their original format; PDFs are cropped through their crop box, so they stay vector and lose no pages. When one scan holds two pages of the document — a cover that is both the front and the back — one file cannot hold both framings, so each of those pages is given a copy of its own beside it (`scan-2.png`), and the document follows them there. Composed pages replace their source in the same format and under the same filename, just like ordinary crops. For PDF sources, only the affected page is replaced by the combined image inside the existing PDF. Extra files are created only for duplicated pages sharing a source. Incomplete compositions are skipped until all regions are drawn.

## Opening a folder

Each folder gets a window of its own, and ⌘N opens another one. Starting the app opens nothing: it lands on the welcome screen, with the folders you worked on before listed there. Closing the last window leaves the app running, the way a Mac app should.

Besides **File → Open Folder…** and dropping a folder on the window:

- **From Finder** — right-click a folder and choose *Open With → ID Fit*, or *Services → Open Folder in ID Fit*.
- **From a terminal** — choose *ID Fit → Install Command Line Tool…* once, then `idfit ~/Scans` (or `idfit .`). The command works whether or not the app is already running, and points at the app by bundle identifier, so moving or updating the app does not break it.

## Preparing a folder with an AI agent

[`skill/`](skill/SKILL.md) is a skill for coding agents such as Claude Code. The agent looks through the scans, works out order, crops, rotation and the rest, checks the outcome in pictures of its own, and writes it into the folder's `.idfit` document. It does not touch the scans: you open the folder in ID Fit, go through what it proposes, and press **Apply…** yourself.

```sh
git clone https://github.com/joshuan/id-fit.git
ln -s "$PWD/id-fit/skill" ~/.claude/skills/id-fit
```

Link it rather than copying it: its tool is compiled from the app's sources beside it, which takes Xcode or its command line tools. The document format is described in [`skill/references/format.md`](skill/references/format.md).

## Requirements

macOS 15 or later.

## Installing

```sh
curl -fsSL https://raw.githubusercontent.com/joshuan/id-fit/main/install.sh | sh
```

This downloads the latest [release](https://github.com/joshuan/id-fit/releases), puts `IdFit.app` in `/Applications` and tells Finder about it, so *Open With* and the *Services* entry work right away. Pin a version with `IDFIT_VERSION=v1.2.3` in front of the command.

Once installed, ID Fit keeps itself up to date. It looks for a newer release by itself — quietly, at most once a day, and says nothing unless there is one. When there is, a notification offers **Install** or **Later**; ignoring it is a complete answer, and the next launch a day or more later brings it up again. **ID Fit → Check for Updates…** asks on the spot instead, and always answers.

Installing downloads the release, checks that it really is ID Fit at the version it claims and that its signature is intact, then replaces this copy and restarts it. Anything that does not add up stops the whole thing before a single file is touched, and the alert also offers the release page as a way round. Updating from inside the app has one quiet advantage over downloading it again in a browser: nothing is marked as a download, so macOS asks no questions.

You can also download `IdFit.zip` from the releases page and drag the app into `/Applications` yourself. One extra step comes with it: builds are signed ad-hoc rather than notarized by Apple, and macOS refuses to open an app it got from a browser under those terms. Open **System Settings → Privacy & Security**, find the message about ID Fit and press **Open Anyway** — once per version. The script above is not a workaround for a security check so much as a different delivery route: macOS only applies that check to files a browser marked as downloaded.

## Building

Xcode is required. The Xcode project itself is generated, so there is nothing to open before the first build.

```sh
make build     # generate the project and build Debug
make run       # build and launch
make check     # lint, unit tests and the agents' skill — what CI does
make format    # let swift-format tidy the sources
make package   # Release build, ad-hoc signed, into dist/
```

`make check` runs on every push and pull request, and has to pass before either.

## Releasing

Releases are made from GitHub, without touching a tag by hand:

1. Open **Releases → Draft a new release**.
2. Under **Choose a tag**, type the new version — `v1.2.3` — and pick *Create new tag on publish*.
3. Write down what changed and press **Publish release**.

Publishing starts the release workflow. It checks out that tag, runs the tests, builds and signs the app, attaches `IdFit.zip` to the release and appends install instructions to the notes you wrote. The whole thing takes a few minutes, during which the release is already visible but has nothing to download — so let it finish before pointing anyone at the page.

The tag is the only place a version number lives: `v1.2.3` ships as version 1.2.3, and nothing in the repository needs editing to bump it. The build number is the workflow run number.

Publishing is what releases, not tagging. A tag pushed on its own does nothing until a release is published from it, so a mistyped tag is harmless.

The same release can be published from the command line, which does everything the three steps above do — creates the tag, publishes the release, starts the workflow:

```sh
gh release create v1.2.3 --generate-notes
```

`--generate-notes` writes the notes — and the title — from the commits and pull requests since the previous release; replace it with `--notes "…"` to write your own, or drop both flags to be prompted for them. The new tag is created from the latest state of the default branch on GitHub, not from whatever is checked out locally; `--target <branch-or-sha>` points it somewhere else.

Re-running the workflow on an already published release is safe: the asset is replaced rather than duplicated, and notes that already carry install instructions are left alone.

The workflow signs with a Developer ID and notarizes when the repository has the secrets for it, and falls back to ad-hoc signing when it doesn't — see the comments in `.github/workflows/release.yml` for the secrets it looks for.
