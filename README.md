# Epub-Reader


A native EPUB reader for iPhone, iPad, and Apple silicon Macs, rebuilt from the ground up in Swift/UIKit. It parses EPUB 2 and EPUB 3 packages — reflowable **and** fixed-layout — and renders them in a `WKWebView` with two-page spreads, in-book search, highlighting, bookmarks, a table of contents, resume-where-you-left-off, and rich theming. A built-in catalog lets you download free books from Project Gutenberg and Open Library.

## Screenshots

<table>
  <tr>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.54.18.png" alt="Paginated reading view" /><br/>
      <sub><b>Reading view</b><br/>Paginated, page-numbered text</sub>
    </td>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.54.22.png" alt="Glass command panel" /><br/>
      <sub><b>Command panel</b><br/>Quick actions & progress</sub>
    </td>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.54.27.png" alt="Table of contents" /><br/>
      <sub><b>Table of contents</b><br/>Chapters with page numbers</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.54.44.png" alt="Highlighted text" /><br/>
      <sub><b>Highlighting</b><br/>Color highlights in the text</sub>
    </td>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.54.41.png" alt="Highlights list" /><br/>
      <sub><b>Highlights list</b><br/>Every highlight in the book</sub>
    </td>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.55.12.png" alt="Bookmarks list" /><br/>
      <sub><b>Bookmarks</b><br/>Saved pages per book</sub>
    </td>
  </tr>
  <tr>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.54.49.png" alt="Themes and settings" /><br/>
      <sub><b>Themes &amp; settings</b><br/>Built-in themes & font size</sub>
    </td>
    <td align="center" width="33%">
      <img src="testReader/Screenshots/Simulator%20Screenshot%20-%20iPhone%2017%20-%202026-08-04%20at%2022.54.58.png" alt="Customize theme" /><br/>
      <sub><b>Customize theme</b><br/>Fonts, spacing & margins</sub>
    </td>
    <td align="center" width="33%"></td>
  </tr>
</table>

## Features

### Library
- Browse a list of available books with cover art, titles, and authors.
- Automatic discovery of EPUB files bundled in the app and dropped into the app's Documents directory (searched recursively).
- Books downloaded from Discover appear here too; swipe to delete them.
- Tap any book to start reading.

### Discover (online catalog)
- Browse and search free books from **Project Gutenberg** and **Open Library**, and download them straight into the library.
- Downloads clean up after themselves: books you haven't opened for 14 days are removed, and the total is capped at about 300 MB, dropping the least recently used first.
- Your reading position, highlights, and bookmarks are kept when a download is removed, so downloading the book again picks up where you left off.

### Reading experience
- EPUB 2 and EPUB 3 parsing of spine, metadata, cover image, and navigation (EPUB 3 nav document, EPUB 2 NCX, with landmarks/`<guide>` fallback).
- Paginated rendering using CSS multi-column layout in `WKWebView` — no continuous scrolling.
- **Two-page spreads** on iPad in landscape and in wide Mac windows, with a page curl that turns around the center spine on iPad.
- **Author columns** — books whose CSS asks for multiple columns get a two-column page when the screen is wide enough, with the last page of each chapter balanced. Turn it off with "Use Book's Columns" in Customize Theme.
- **Right-to-left books** turn pages in the correct direction, and **vertical writing** (縦書き) is supported.
- Turn pages by tapping the page edges or swiping; move between chapters seamlessly.
- **Resume reading** — each book reopens exactly where you left off.
- Books load off the main thread behind a loading indicator, so opening never blocks the UI.
- Global page numbering ("current of total") and reading-progress percentage.
- Non-linear content (`linear="no"`, e.g. endnotes) is kept reachable via links but skipped in the page sequence and counts.
- Tapping an external link opens it in the system browser instead of hijacking the reading view.
- Immersive mode: tap the center to hide/show the reading chrome.
- Floating menu button and a glass command panel for quick actions.
- Share the current book.
- Orientation lock toggle to pin the current orientation (iPhone and iPad).

### Fixed-layout books (comics, picture books, manga)
- Automatic detection of pre-paginated (`rendition:layout`) content.
- Each page is scaled to fit the screen and centered/letterboxed — no cropping.
- **Two-page spreads** in landscape (single page in portrait), honoring the book's `rendition:spread` and per-page `page-spread-left/right/center` so covers stand alone and facing pages line up.
- Rotate freely — pairing rebuilds itself for the new orientation.

### Page transitions
Choose how pages animate:
- Slide
- Page curl (left-to-right books)
- Scroll

On a Mac, pages always use Slide.

### Table of contents
- Chapter list with per-chapter page numbers, book cover, and overall progress.
- Book details in the header — author, publisher, language, publication year, and description (each shown only when the EPUB provides it).
- Tap a chapter to jump straight to it.

### Search
- Search the full text of the open book, with a snippet, chapter, and page number for each result.
- Tap a result to jump to the matching page, with the match highlighted.

### Highlights
- Select text and highlight it in your choice of color (yellow, green, pink, blue, orange).
- Highlights are anchored to a stable character offset, so they survive re-pagination when you change font size, margins, or rotate the device.
- Highlights persist per book across app launches.
- A dedicated Highlights list shows every highlight in the book with its text and page number.
- Tap a highlight to navigate to the exact page where it appears (computed from the rendered layout, not a stale snapshot).
- Swipe to delete a highlight.

### Bookmarks
- One-tap bookmark for the current page; the floating menu icon animates to reflect the bookmarked state.
- Bookmarks are anchored to a stable character offset, so tapping one returns to the exact page even after you change font size, margins, or rotate — not just an approximate spot.
- Bookmarks are shown alongside highlights via a segmented control in the same list screen.
- Tap a bookmark to jump back to it; swipe to delete.
- Bookmarks persist per book.

### Themes & typography
- Six built-in themes — Original, Quiet, Paper, Bold, Calm, and Focus — each with tailored light and dark renditions.
- Appearance modes: Light, Dark, and Match Device.
- Increase or decrease font size on the fly.
- Screen brightness slider (iPhone and iPad).
- **Customize Theme** screen with a live, sticky preview:
  - Font family (Charter, Georgia, Times New Roman, Palatino, Helvetica, System)
  - Bold text
  - Line spacing
  - Character spacing
  - Word spacing
  - Margins
  - Justified text
  - Use Book's Columns
  - Reset to defaults
- All theme and typography choices are remembered between sessions.

### Under the hood
- Per-book state (reading position, highlights, bookmarks) is keyed to the book's `dc:identifier`, so it survives renaming the file — and existing filename-keyed data is migrated forward automatically.
- Package files (`container.xml`, OPF, NCX) are parsed in strict XML mode, so self-closing manifest/spine entries from tools like Calibre, Sigil, and InDesign don't get silently mis-nested.
- Imports are size- and entry-count-limited before extraction (zip-bomb protection), and extracted files are cleaned up when the reader closes.
- The reading `WKWebView` recovers automatically if its content process is terminated under memory pressure.

## Running on a Mac
The iPad app runs as is on Apple silicon Macs; there is no separate Mac Catalyst target. In Xcode, choose **My Mac (Designed for iPad)** as the run destination. Widen the window to get two pages side by side.

## Adding your own books
Drop an EPUB file into the app's resources (or the on-device Documents directory) and it will be discovered, parsed, and listed in the library.

A good sample to test with:
`http://code.google.com/p/epub-revision/downloads/detail?name=9780316000000_MobyDick_r2.epub`

More about EPUB 3 features: http://idpf.org/epub/30

## Requirements
- Swift 5, UIKit (programmatic Auto Layout)
- Xcode with a recent iOS SDK
- iOS / iPadOS 16.6 or later, or a Mac with Apple silicon
- [SwiftSoup](https://github.com/scinfu/SwiftSoup) and [ZipArchive](https://github.com/ZipArchive/ZipArchive), fetched by Swift Package Manager

## Contributing
If you add enhancements to the existing code, please contribute those changes back here as well.

<!-- GitAds-Verify: LABL53P49GMGFW7QHJNUDWB2DK3EW7KZ -->

## GitAds Sponsored
[![Sponsored by GitAds](https://gitads.dev/v1/ad-serve?source=zerocoder1/epub-reader@github)](https://gitads.dev/v1/ad-track?source=zerocoder1/epub-reader@github)

