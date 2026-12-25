# Settings

Open **OPDS Plus Catalog → Settings**. The entries are grouped into [Catalogs](#catalogs),
[Appearance](#appearance), [Covers](#covers), [Downloads](#downloads) and [Page streaming](#page-streaming),
followed by [Updates](#updates), [Developer](#developer) and [About](#about). An entry with a value shows it (for
example **Cache size: 64 MB**), and the menu stays open while you change it, so you can adjust several settings in
a row. Settings are kept between sessions; [Where things are kept](Views-and-Features#where-things-are-kept) lists
the files.

A few settings are chosen per catalog instead, in the catalog's **Edit** dialog (long-press the catalog): **Keep
offline copies**, **Download subfolders**, **Sync catalog**, **Sync linked feeds**, **Use server filenames**,
**Sync streaming progress** and **Headers**. **Sync linked feeds** is ticked by default: sync goes through the
feeds a catalog links to when its own page lists no books (see
[Catalogs that link to other feeds](Views-and-Features#catalogs-that-link-to-other-feeds)).

## Catalogs

- **Default catalog** (new in 1.3.0): choose the catalog you use most and it opens as soon as you open **OPDS Plus
  Catalog → Browse catalogs** (or its gesture), so you don't have to tap it every time. Press Back to return to the
  list of catalogs and pick another one. Choose **None** to always start from the list.
- **Pinned feeds** (new in 1.7.0): the feeds pinned to the list of catalogs, each with the name of its catalog. Tap
  one to rename, move or unpin it. To pin a feed, long-press it inside a catalog, or open it and tap **Pin to
  catalog list** in the menu at the top left. A pin opens with the username, password and headers of its catalog,
  and is marked **catalog removed** once that catalog is deleted. See
  [Pinned feeds](Views-and-Features#pinned-feeds).
- **Search all catalogs** (new in 1.7.0): the catalogs that **Search all catalogs…** searches, each with a
  checkbox. All are included by default; untick one to leave it out. See
  [Search all catalogs](Views-and-Features#search-all-catalogs).
- **Offline copies** (new in 1.7.0): catalog pages you open are kept on the device, in
  `<KOReader data dir>/cache/opds_plus/feeds`. See [Browsing offline](Views-and-Features#browsing-offline).
  - **Keep offline copies of catalog pages**: enabled by default. Turning it off removes the copies.
  - **Show saved pages first**: enabled by default. A page with a copy shows at once, and OPDS Plus asks the server
    in the background whether it changed (one request, which the server answers with "not modified" when it tags
    or dates its pages). A page that changed is redrawn once, in place, if you are still on its first page with
    nothing else open. Turned off, pages come from the server first and the copy only stands in when the server
    does not answer. Android always works that way.
  - **Size limit**: 10 MB by default (1–200 MB). The pages the server sent or confirmed longest ago are removed
    first.
  - **Clear offline copies**: removes them all and says how much space that freed.
  - With Wi-Fi off, a page with a copy opens without asking for Wi-Fi, and its title ends in **(Offline)**, as it
    does when the server does not answer. A page never opened still asks for Wi-Fi. Search results are never kept.
  - Copies are kept for catalogs without a username, password or custom headers. Each catalog's **Edit** dialog has
    **Keep offline copies** to choose for itself. Changing a catalog's address, login or headers, or deleting it,
    removes its copies.

## Appearance

- **Display mode**: **List** (traditional list with covers on the left) or **Grid** (visual grid with larger
  covers).
- **List view → Cover size**: choose a preset or set a custom size.
  - Compact (8%): more books per page
  - Regular (10%): the default, balanced view
  - Large (15%): easier to see cover details
  - Extra Large (20%): maximum cover visibility
  - Custom: fine-tune between 5% and 25% of the screen height
- **Grid view → Layout**:
  - Compact: 4 columns, more books visible
  - Balanced: 3 columns, a good middle ground (default)
  - Spacious: 2 columns, larger covers
  - Custom: choose the number of columns, 2 to 4
- **Grid view → Borders**:
  - Style: **None** (a clean, borderless grid), **Hash Grid** (shared borders in a # pattern) or **Individual
    Tiles** (each book has its own border)
  - Thickness: 1 to 5 pixels
  - Color: Light Gray, Dark Gray or Black
- **Fonts & text**: any of KOReader's built-in fonts or your own fonts.
  - **Same font for titles and details**: match the font of the details (authors, series) to the title's
  - **Title font**, **Title size** (12–24 pt) and **Bold titles**
  - **Details font** (when the fonts are separate), **Details size** (10–20 pt), **Bold details** and **Details
    color** (Dark gray or Black)
- **Thumbnails on navigation entries**:
  - Enabled (default): entries that open a list of books instead of being a book, such as a series or an author,
    show their thumbnail when the server provides one.
  - Disabled: only books show covers.

## Covers

New in 1.2.0.

- **Prefer large covers**:
  - Enabled: prioritizes higher-quality cover sources when available.
  - Disabled: prefers faster thumbnail sources.
- **Parallel cover downloads**:
  - Enabled (default): downloads several covers at once, in background processes, so pages of covers fill in
    faster and a slow server does not freeze the screen.
  - Disabled: downloads covers one at a time. Turn this off if covers stop loading or the device runs low on
    memory.
- **Prefetch neighboring covers** (new in 1.6.0, off by default):
  - While the current page is ready and input is idle, caches covers for one neighboring display page in the last
    navigation direction (initially forward).
  - Requires **Enable cover cache** and **Parallel cover downloads**. It downloads bytes only, without decoding
    images or repainting, and shares the two-worker limit with visible covers.
  - Changing pages, views or catalogs, opening book details, or closing the browser cancels obsolete warming. It
    does not fetch another catalog page just to find covers.
- **Cover cache**:
  - **Enable cover cache**: reuses previously downloaded covers (enabled by default); when disabled, covers are
    fetched from the server each time.
  - **Cache size** (MB) and **Cache TTL** (minutes)
  - **Clear cover cache**

OPDS Plus limits retained decoded covers to 8 MiB per browser, independently of the disk cache size. Visible images
and open dialogs keep their buffers even if they exceed that budget. Evicted covers are decoded again from the disk
cache, or fetched again if disk caching is disabled. This is not a limit on KOReader's total RAM use.

## Downloads

- **Mark downloaded books** (new in 1.7.0): enabled by default. A book that is on the device has a ✓ in the top
  right corner of its cover in List and Grid View, or at the end of its row in a catalog without covers, and its
  details start with **Open**, which closes the catalog and opens it. **Download** stays available and asks before
  replacing the file.
  - OPDS Plus remembers where it saved each book, from the book's details, the **Downloads** list or a sync, in
    `settings/opdsplus_library.lua` (at most 5000 books; download links are not written there). It also looks where
    a download would save the book now, so books downloaded before 1.7.0 are found too, unless the catalog uses
    server filenames.
  - A book deleted or moved on the device loses its mark the next time the catalog page is loaded. A book on a
    memory card that is not mounted is not forgotten.
  - Disabled: no marks; **Open** is still offered for a book that is on the device.
- **Save catalog metadata with downloads** (new in 1.3.0; series and language since 1.7.0):
  - Enabled (default): the description, the series and the book's number in it, and the language a catalog gives for
    a book are saved with the downloaded file, so they show in KOReader's **Book information** and its series and
    language views. Only what the book leaves blank is filled: a description, series or language the book already
    has is never replaced. When the book names the same series without a number, only the catalog's number is
    added. A book you have already edited in **Book information** is left alone.
  - The series number is saved only when it is a plain number, such as `3` or `2.5`, which is how KOReader keeps
    it.
  - KOReader marks a property saved this way with its pencil icon, like any customized property. To remove one from
    a book, long-press it in **Book information** and tap **Reset custom**.
  - Disabled: downloaded books are left as the server delivers them.
- **Download subfolders** (new in 1.7.0): saves each book in subfolders of the download folder, named after the
  book. Off by default (**Download subfolders: none**): books go to the download folder itself, as before. See
  [Download subfolders](Views-and-Features#download-subfolders).
  - Pick **Author**, **Author / Series**, **Catalog / Author** or **Catalog / Author / Series**, or **Custom…** to
    write a template such as `{Author}/[{Series}]`. The list shows where *Dune* by Frank Herbert would go; in the
    editor, **Names** lists what you can use and **Preview** shows where two example books would go.
  - Names: `{Catalog}`, `{Author}`, `{Series}`, `{SeriesIndex}`, `{Title}`, `{Language}`, `{Format}`. Separate
    folder levels with `/` (at most 6).
  - A part in `[ ]` is left out when the book has nothing for a name in it: `{Author}/[{Series}]` keeps a book in
    no series in its author's folder, and `[{SeriesIndex} - ]{Title}` drops the number and the dash together. A
    folder level that comes out empty is left out too.
  - Folder names are made safe for FAT and Windows: a `/` or `\` in a title can't add a folder level, and names are
    cut at 120 bytes.
  - A catalog can have its own subfolders: long-press it, tap **Edit**, then **Download subfolders**. **Same as all
    catalogs** goes back to the setting above. Sync uses the subfolders of the catalog it downloads from, inside
    the sync folder.
  - Folders are only made inside a download or sync folder that exists, so a memory card that is not mounted never
    gets a folder of the same name on the device. If one can't be made, the download stops with **Could not create
    folder**, rather than saving the book somewhere else.

## Page streaming

New in 1.7.0. See [Pages loaded ahead](Kavita#pages-loaded-ahead).

- **Pages loaded ahead: 2** (default): while you stream a book page by page, the next pages are fetched in the
  background, one at a time, once a page is shown, so turning the page shows the next one at once. Choose **Off**,
  1, 2 or 3 pages.
  - A page you turn to while it is still loading is waited for, not fetched twice. Jumping to another page, closing
    the book or suspending the device stops loading ahead.
  - Pages loaded ahead don't count as read: only the page shown moves your reading position, on the device and,
    with **Sync streaming progress**, on the server.
  - They are kept in memory only, at most 12 MB, the nearest pages ahead first; a page over 4 MB is not kept and is
    fetched when you turn to it.
- **Load pages ahead on other servers**: off by default. Pages are loaded ahead from Kavita, Komga and for DiViNa
  comics, whose servers don't mark a page as read when it is fetched. Other servers may do so, which would move
  your reading progress there past the page you are on; turn this on only if yours doesn't.

## Updates

New in 1.4.0. See [Updating](Updating) for the whole procedure.

- **Check for updates**: asks GitHub for the latest release, and offers **Install**, **Skip this version** (the
  weekly check then stays quiet about it) or **Later**.
- **Automatic update check (weekly)**: enabled by default. When you open OPDS Plus and the last completed check is
  at least a week old, it checks for a new release if the device is already online and tells you once with a short
  notice. It never installs anything by itself.
- **Roll back to previous version**: available after an update. Puts the previous version back and keeps the newer
  one, so you can switch again.
- **Allow updating a development install**: for a plugin folder that is a link or a git checkout. A linked folder
  is moved aside as the backup; the folder it points to is not changed.
- What a check sends: an update check is a request to `api.github.com` for the latest release of this repository,
  with the plugin version in the `User-Agent`. GitHub sees your IP address, as with any request. Nothing else is
  sent, and OPDS Plus has no server of its own. See
  [What a check sends](Updating#what-a-check-sends) and the
  [security policy](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/SECURITY.md).

## Developer

- **Debug mode**: more detailed OPDS Plus logging, for bug reports. See
  [Troubleshooting](Troubleshooting#reporting-a-problem).

## About

**About OPDS Plus**, at the bottom of **Settings**, shows the installed version and when the last update check was
made.
