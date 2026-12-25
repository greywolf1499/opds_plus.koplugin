# Views and Features

Open OPDS Plus from the File Browser's top menu (the ⋮ or ≡ icon): **OPDS Plus Catalog → Browse catalogs**.
Settings are under **OPDS Plus Catalog → Settings** and are kept between sessions; the [Settings](Settings) page
describes every one of them, and the [Gallery](Gallery) shows the screens.

## List View and Grid View

| List View | Grid View |
| :---: | :---: |
| ![List View](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/list_view.png) | ![Grid View](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/grid_view.png) |

- **List View** shows each book's cover next to its title, authors and series. **Cover size** (under
  **Appearance → List view**) has presets from Compact (8% of the screen height) to Extra Large (20%), or a custom
  size from 5% to 25%.
- **Grid View** shows covers in 2 to 4 columns. Under **Appearance → Grid view**, **Layout** has Compact
  (4 columns), Balanced (3) and Spacious (2); **Borders** sets no borders, a hash grid or individual tiles, with
  their thickness (1 to 5 pixels) and colour (light gray, dark gray or black).
- Switch between them with the menu at the top left of a catalog page (**Switch to Grid View** / **Switch to List
  View**), or set the default under **Settings → Appearance → Display mode**.

![The menu of a catalog page](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/view_toggle_menu.png)

## Fonts and text

**Appearance → Fonts & text** sets the font (any of KOReader's built-in fonts or your own), size and weight of titles
and of the details under them, separately or with one font for both, and the colour of the details.

## Book details and downloads

![Book details](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/book_details.png)

Tapping a book opens its details before anything is downloaded: cover, authors, series and number, publisher,
publication date, language, description and the formats you can download, when the catalog provides them. From
there you can download a format, choose the folder, change the file name, or view the cover.

Every author of a book is listed. When the catalog provides it, the series and the book's number in it, such as
❖ Dune Chronicles #2, show in List View and in the book details. OPDS Plus reads them from Calibre and Calibre-Web
style descriptions, `dc:series` elements and Grimmory feeds.

OPDS Plus removes a leading Calibre-style `SERIES:` metadata line from the description only when
its name and number match the series field. Rating/tags and the story text remain; a series mentioned in
prose, later in the description, or with different metadata is kept. The same text is used in download
information and when saving a new description. Existing downloaded-book descriptions are not rewritten.

- **Downloads → Save catalog metadata with downloads** (on by default) saves the catalog's description, series (with
  the book's number in it) and language with the file, so they show in KOReader's **Book information**. Only what the
  book leaves blank is filled, and a book you edited is left alone. A series number is saved only when it is a plain
  number such as `3` or `2.5`. To remove a saved property, long-press it in **Book information** and tap **Reset
  custom**.
- **Use server filenames** (in a catalog's **Edit** dialog) keeps the server's file name instead of
  "Author - Title".

### Books on the device

A book that is on the device has a ✓ in the top right corner of its cover in List and Grid View, or at the end of
its row in a catalog without covers. Its details start with **Open**, which closes the catalog and opens the book.
**Download** is still there and asks before replacing the file.

| A ✓ on the books on the device | **Open** in their details |
| :---: | :---: |
| ![Downloaded books marked](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/downloaded_badge.png) | ![Open a downloaded book](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/downloaded_open.png) |

- OPDS Plus remembers where it saved each book, whether from its details, the **Downloads** list or a sync. A book
  is recognized by its server and id, or by its download link, so it is marked in search results and other
  feeds too.
- It also looks where a download would save the book now (download folder, sync folder and download subfolders),
  so books downloaded before 1.7.0 are found as well. With **Use server filenames** only remembered books are found,
  as the name comes from the server.
- A deleted or moved book loses its mark when the catalog page is loaded again. A book on a memory card that is not
  mounted is kept.
- **Downloads → Mark downloaded books** (on by default) turns the marks off. **Open** is still offered.

### Many books at once

In a catalog page with books, the menu at the top left offers **Download all books…** and **Select books…**.

- **Download all books…** takes every book of the page. In a catalog with more pages, only the books loaded so
  far are included, and the confirmation says so.
- **Select books…** puts a box on each cover (and ☐ at the end of each row without covers). Tapping or
  long-pressing a book ticks it instead of opening it, and the title counts the books selected. The menu then
  offers **Download selected**, **Select all**, **Select none** and **Exit selection**. Back, or opening another
  catalog, ends the selection. A long-press on a book starts selecting too, with that book ticked.

![Two books selected](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/batch_select.png)

Before anything is fetched, OPDS Plus says how many books go to which folder:

- When the books come in more than one format, a button per format shows how many books have it. A book without
  the format picked gets its first one.
- Books already on the device are left out. **Include the books on the device** downloads them again, replacing
  the files.
- A book with no format KOReader can open is left out, and counted.

**Download** fetches the books one after the other, with their metadata and subfolders, like a single download.
Tap the message to stop: the book being fetched is written to a partial file first, so stopping halfway leaves
nothing behind. The summary counts the books downloaded and those that could not be, which it offers to add to
**Downloads**. **Add to Downloads** queues the books instead, each for its own catalog and folder, so you can fetch
them later from the **Downloads** list.

### Download subfolders

**Downloads → Download subfolders** saves each book in subfolders of the download folder, named after the
book. It is off by default: books go to the download folder itself. Pick a ready-made layout (**Author**,
**Author / Series**, **Catalog / Author**, **Catalog / Author / Series**) or **Custom…** to write a template.
The list shows where *Dune* by Frank Herbert would go with the layout in use.

In the custom editor, **Names** lists what a template can use and **Preview** shows where a book in a series and
one in none would go:

| Name | Is |
| --- | --- |
| `{Catalog}` | the catalog's name |
| `{Author}`, `{Title}` | the book's author and title |
| `{Series}`, `{SeriesIndex}` | its series and its number in it (`3`, `2.5`) |
| `{Language}` | its language, as the catalog gives it (`en`) |
| `{Format}` | the file type downloaded (`EPUB`, `PDF`) |

- Separate folder levels with `/`, at most 6. A level that comes out empty is left out.
- A part in `[ ]` is left out when the book has nothing for a name in it: `{Author}/[{Series}]` keeps a book in
  no series in its author's folder; `{Author}/[{SeriesIndex} - ]{Title}` drops the number and its dash together.
- Folder names are made safe for FAT and Windows, so a `/` in a title can't add a level, and are cut at 120
  bytes.
- A catalog can have its own subfolders: long-press it, tap **Edit**, then **Download subfolders**. **Same as all
  catalogs** goes back to the setting. Sync uses the catalog's subfolders inside the sync folder.
- Folders are only made inside a download or sync folder that exists, so an unmounted memory card never gets a
  folder of the same name on the device.
- A book in the **Downloads** list, or found by a sync and not downloaded yet, still goes to the folder it was
  queued for after you change the download or sync folder.

## Covers

Under **Covers**:

- **Prefer large covers**: use higher-quality covers when the catalog has them, instead of faster thumbnails.
- **Parallel cover downloads** (on by default): download several covers at once in the background. Turn it off if
  covers stop loading or the device runs low on memory.
- **Prefetch neighboring covers** (off by default): once the visible covers are ready and
  input is idle, cache covers for one neighboring display page, following the last navigation direction
  (initially forward). Requires caching and parallel downloads. It shares the two-worker limit, does not decode
  or paint speculative covers, and never fetches a catalog page just to discover more cover links.
- **Cover cache**: **Enable cover cache** keeps downloaded covers on the device; **Cache size** and **Cache TTL**
  set how much is kept and for how long, and **Clear cover cache** empties it.

**Appearance → Thumbnails on navigation entries** (on by default) shows thumbnails for entries such as a series or
an author, when the server provides them.

Warming stops when the page, view or catalog changes, a dialog covers the browser, or the browser closes.
Disabling prefetch, caching or parallel downloads also cancels it. Devices that cannot start background
processes skip warming instead of fetching synchronously.

OPDS Plus retains up to 8 MiB of decoded covers per browser, separate from the disk cache.
Images still used on screen or by a dialog are never evicted, so they can exceed that budget.
Older, unused covers are decoded again from disk when needed (or downloaded if disk caching is off).
Replacing the listing or closing its browser releases unused images. This does not cap KOReader's total RAM.

## Catalogs

Six public catalogs come with OPDS Plus: Project Gutenberg, Standard Ebooks, ManyBooks, Internet Archive,
textos.info (Spanish) and Gallica (French). Select one to start browsing.

- Long-press a catalog to edit, delete or sync it.
- **Settings → Catalogs → Default catalog** opens your favourite catalog straight away when you browse
  catalogs. Press Back for the list.
- **Search** and **facets** (filters such as genre, with their counts) are in the menu at the top left when the
  catalog offers them. To search every catalog at once, see [Search all catalogs](#search-all-catalogs).

![Facets of a catalog](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/opds2_facets.png)

### Adding your own catalogs

1. Open **OPDS Plus Catalog → Browse catalogs**.
2. Tap the menu at the top left of the list of catalogs and select **Add catalog**.
3. Enter:
   - the catalog name
   - the OPDS feed URL
   - a username and password, if the server needs them
   - **Keep offline copies**, ticked for catalogs without a login (see [Browsing offline](#browsing-offline))
4. The new catalog appears in the list. Long-press it to edit, delete or sync it.

The server guides list the address to use: [Calibre-Web](Calibre-Web), [Kavita](Kavita), [Komga](Komga) and
[OPDS 2.0](OPDS-2.0) catalogs. A server behind Cloudflare Access or a similar gateway needs
[custom HTTP headers](#custom-http-headers) as well.

Inside a catalog, the same menu's **Add catalog** saves the page you are on as a catalog of its own, and **Pin to
catalog list** lists it above your catalogs instead, using the login of the catalog it belongs to (see
[Pinned feeds](#pinned-feeds)).

### Importing the catalogs of KOReader's OPDS plugin

If you already use KOReader's own OPDS catalog plugin, OPDS Plus can copy its catalogs, so you do not type them
again.

- The first time you browse catalogs after KOReader's plugin has catalogs OPDS Plus does not have, a question
  offers to review them. **Not now** is final; the import stays in the menu.
- Any time: tap the menu at the top left of the list of catalogs and select **Import from KOReader's OPDS…**. The
  entry is there only when KOReader's OPDS plugin has saved catalogs on this device.
- The preview lists what is new. **Add** appends those catalogs, with their username, password, original names
  option and sync tick, and leaves everything else as it is. A catalog counts as the same when its address and
  username are the same; the six catalogs both plugins start with are not offered again once you removed them.
- **Replace the list…** makes the list the one of KOReader's plugin, after a confirmation: catalogs that are in
  both keep their settings (headers, download folders and the like), the others are removed with their saved pages.

Nothing is changed in KOReader's OPDS plugin, and the passwords are copied on this device only.

### Catalog loading

Catalog requests, parsing and mapping run in the background. Tap or press a key while
**Loading catalog...** is shown to cancel without replacing the current listing or changing its page or
history. A new navigation request or closing the browser also cancels old work, including a request still
waiting for Wi-Fi. Catalog pages are fetched sequentially as needed; results are not truncated.

If a background process cannot start, the plugin asks before trying in the foreground. **Load** pauses input
until that request finishes; **Cancel** leaves the current page alone. This is independent of the cover
download setting (**Parallel cover downloads**). It does not speed up the server itself, and final widget
construction still uses the UI thread.

### Pinned feeds

Pin the feeds you open most, such as a shelf, a series, a Calibre-Web Magic Shelf or Komga's **Keep Reading**,
to reach them in one tap:

- long-press the feed inside its catalog, check the name and tap **Pin**; or open it and tap
  **Pin to catalog list** in the menu at the top left.
- Pins are listed at the top of the list of catalogs, under **Downloads**, each with a pin icon and the name of
  its catalog. Tapping one opens the feed as a page of that catalog: Back walks up to the list of catalogs.
- A pin keeps no password of its own. It opens with the username, password and custom headers of its
  catalog, sent only to that catalog's server, so changing them in the catalog's **Edit** dialog changes them
  for its pins too. Renaming the catalog or changing its address keeps its pins.
- Long-press a pin to **Rename**, **Unpin**, **Move up** or **Move down**. **Settings → Catalogs → Pinned
  feeds** lists them all and offers the same.
- Deleting a catalog leaves its pins marked **Catalog removed**; tapping one offers to unpin it.
- Search results can't be pinned, as the search would be repeated with the same words each time.
- An OPDS 2.0 shelf (a group of books in a Komga or other OPDS 2.0 feed) is pinned by its place in the feed.
  If the server later lists its shelves in another order, the pin may open a different shelf.

![Two pinned feeds above the catalogs](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/pinned_feeds.png)

### Search all catalogs

**Search all catalogs…** is the first entry of the menu at the top left of the list of catalogs. Enter what you
are looking for, such as an author or a title, and tap **Search**. OPDS Plus searches the catalogs one after the
other, each with its own username, password and custom headers, and then lists one entry per catalog:

| Shown | Meaning |
| --- | --- |
| a number | the books found. **50+**: more than 50, or more pages; tapping it reads the catalog's search again in full |
| **0** | the catalog found nothing |
| **no search** | the catalog offers no search |
| **sign-in failed** | the server refused the catalog's login |
| **failed** | the server did not answer, or sent something OPDS Plus can't read |

![What each catalog found](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/federated_search.png)

Catalogs that found books come first, in the order of the list of catalogs. Tap one for its results: they work like
any page of that catalog, with book details, downloads and more pages. Back returns to the list, Back again to
the catalogs, and the menu at the top left of the list searches again with other words. Tap an entry without
results to see why. Tap the message on screen to stop searching; nothing is shown then.

- A catalog's search is the one its start page offers (an OpenSearch description, or an OPDS 2.0 link with
  `{?query}`). OPDS Plus remembers it with the catalog for a week, or until it fails, so later searches don't read
  the start page first. A catalog whose address has `%s` in it is searched at that address.
- **Settings → Catalogs → Search all catalogs** lists the catalogs with a checkbox each: untick one to leave it
  out. All are searched by default.
- Search terms and results are kept in memory only, never saved or kept as offline copies.

### Browsing offline

Catalog pages you open are kept on the device (**Settings → Catalogs → Offline copies**, on by default), so:

- a page you opened before shows at once. OPDS Plus then asks the server in the background whether it changed,
  in one request the server can answer with "not modified", and redraws the page once if it did, while you are
  still on its first page with nothing else open;
- with Wi-Fi off, a page with a copy opens without asking for Wi-Fi, and its title ends in **(Offline)**.
  A page never opened still asks for Wi-Fi;
- when the server does not answer, the copy stands in, also marked **(Offline)**.

![A catalog page browsed with Wi-Fi off](https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main/.github/screenshots/offline_copy.png)

Turn off **Show saved pages first** to have pages come from the server first; the copy then only stands in
when the server does not answer. Android always works that way, as it has no background process to check
pages. **Size limit** (10 MB by default) bounds the copies; the pages the server sent or confirmed longest
ago go first. **Clear offline copies** removes them, and turning **Keep offline copies of catalog pages** off
removes them too.

Copies are kept for catalogs without a username, password or custom headers. Tick or untick **Keep offline
copies** in a catalog's **Edit** dialog to choose for that catalog. Search results and pages larger than
2 MB are never kept, and changing a catalog's address, login or headers, or deleting it, removes its copies.

## Custom HTTP headers

Some servers only answer requests that carry extra headers. A Calibre-Web, COPS or Kavita server behind Cloudflare
Access (Zero Trust), for example, expects `CF-Access-Client-Id` and `CF-Access-Client-Secret`.

1. Add a catalog, or long-press an existing one and tap **Edit**.
2. Tap **Headers**, in the row with **Cancel** and **Save**.
3. Write one header per line as `Name: value`, then tap **OK** and **Save**.

```
CF-Access-Client-Id: <your client id>
CF-Access-Client-Secret: <your client secret>
```

The button shows how many headers the catalog has, such as **Headers (2)**.

- The headers go with everything the plugin asks that server for: catalog pages, covers, downloads, sync and
  Kavita page streaming.
- They are only sent to the catalog's own server, meaning the same scheme, host and port: `http` and `https`, or
  two different ports, count as different servers. A request that is redirected to another server is followed
  without them. Catalogs on the same server share their headers: the first catalog in the list that has headers
  decides what is sent to that server.
- `Host`, `Content-Length`, `Connection` and `Accept-Encoding` can't be set, because the plugin has to control them
  itself. A custom `Authorization` header replaces the catalog's username and password.
- Treat headers like a password. They are saved as plain text in `opdsplus.lua`, so anyone who can read that file
  can read them.
- Linked [authentication-document discovery](OPDS-2.0#authentication-discovery) is deliberately anonymous: it sends
  neither catalog credentials nor custom headers.

### Logins and caches

From 1.6.0, the catalog's username and password are scoped to its scheme, host and port, including the **first**
request to a linked feed, cover, download or stream. A foreign link does not inherit the source login, and saving
it as a subcatalog does not copy that login. Destination-specific custom headers still apply. Older download-queue
entries without a saved catalog origin withhold Basic credentials and show a notice; remove and re-add any entries
that need authentication.

Feed and cover caches are separated by authentication context. Changing a login or custom headers can trigger fresh
requests; old unscoped cover entries are no longer read. Header changes can invalidate caches for other catalogs
too, because redirected requests may use those headers. Cache limits and cleanup remain unchanged, and credentials
are not stored in cache names.

## Sync

Sync downloads new books from the catalogs that have **Sync catalog** ticked in their **Edit** dialog (long-press a
catalog, tap **Edit**).

1. In the menu at the top left of the list of catalogs, tap **Set sync folder** (sync needs one before it can
   start), and optionally **Set max number of files to sync** and **Set file types to sync**.
2. Tap **Sync all catalogs**. It stops at the last book synced before; **Force sync all catalogs** goes through
   the whole catalog again. Both only cover catalogs with **Sync catalog** ticked. A single catalog can be synced
   or force-synced from its long-press menu.

Both actions are also in KOReader's gesture manager (and its action configuration), registered as **OPDS Plus: Sync
all catalogs** and **OPDS Plus: Force sync all catalogs**.

This is separate from the default-off **Sync streaming progress** setting, which synchronizes page positions
for supported Kavita/Komga streams. See the [streaming guide](Kavita#two-way-streaming-progress) for consent,
conflicts and limitations. Downloaded-book reading positions are not synchronized.

### Catalogs that link to other feeds

A catalog whose own page lists no books, only links to other feeds, such as a combined feed or a start page with
categories, is synced through those feeds:

- Sync reads each feed the page links to, to its last page, then the next one, in the order they are listed. It
  goes down to 3 links below the catalog's page and opens at most 40 feed pages per catalog, the catalog's page
  included, never the same page twice. A catalog with more than that is not synced to the end: sync stops at the
  same place every time.
- A feed that can't be loaded shows the usual error message, and sync goes on with the next one.
- There is no "stops at the last book synced before" here, since the books come from several feeds. Books already
  on the device are left out instead: the ones marked as downloaded in the catalog, and any file where sync would
  save the book. Books still waiting to be downloaded from an earlier sync are not queued again. A book you delete
  or move comes back with the next sync while a feed still lists it.
- **Set max number of files to sync** counts the new books of all the catalog's feeds together, in the order sync
  finds them. **Force sync** queues books that are on the device again, also up to that number.
- Every sync reads all those feed pages again, one request each, even when nothing changed.
- Project Gutenberg's pages about one book are not opened this way, nor a listing of them. A Gutenberg listing as
  the catalog's own page syncs as before.
- To sync only what the catalog's own page lists, untick **Sync linked feeds** in its **Edit** dialog.

A catalog that lists books on its own page syncs as before, whatever **Sync linked feeds** says.

## Page streaming

Kavita and Komga can send comics page by page instead of as a file (see [Kavita](Kavita#page-streaming)). From
1.7.0, **Settings → Page streaming** has:

- **Pages loaded ahead** (2 by default; **Off**, 1, 2 or 3): once a page is shown, the next ones are fetched in the
  background, so turning the page shows the next one at once. They don't count as read: only the page shown
  moves your reading position. They are kept in memory only, at most 12 MB.
- **Load pages ahead on other servers** (off by default): pages are loaded ahead from Kavita, Komga and for DiViNa
  comics, whose servers don't mark a page as read when it is fetched. Turn this on only if your other server
  doesn't either. See [Pages loaded ahead](Kavita#pages-loaded-ahead).

## Keyboard and D-pad

On devices with hardware keys, you can browse without the touchscreen:

- **D-pad**: moves the focus from item to item (cell by cell in Grid View). An underline shows where it is.
- **Enter** (the centre button of the D-pad): opens the focused item.
- **Back**: goes up one catalog level, and closes the browser from the top level. In the book details it closes the
  dialog.
- **Home**: closes the browser.

## Where things are kept

- Settings: `<KOReader folder>/settings/opdsplus.lua`. It holds:
  - the catalog list, including each catalog's passwords, custom HTTP headers and the search address found for
    **Search all catalogs**;
  - pinned feeds (their name, address and catalog, without credentials);
  - download history;
  - display preferences, font settings and the grid layout;
  - update settings: whether to check weekly, when the last check was, and a skipped version;
  - local page-stream positions and synchronization baselines, without API tokens.
- Where downloaded books were saved (at most 5000, without their download links): `<KOReader folder>/settings/opdsplus_library.lua`.
- Cached covers: `<KOReader folder>/cache/opds_plus/`.
- Offline copies of catalog pages: `<KOReader folder>/cache/opds_plus/feeds/`, one file per page, written as the
  server sent it.

KOReader's plugin manager can remove all of them (**Disable plugin and delete settings** or **Delete plugin and
settings**). Downloaded books are never deleted.
