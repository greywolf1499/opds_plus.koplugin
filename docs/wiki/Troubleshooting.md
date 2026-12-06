# Troubleshooting

## Messages when opening a catalog

| Message | What it means and what to do |
| --- | --- |
| Authentication required for catalog. Please add a username and password. | The server wants a login. Long-press the catalog, tap **Edit** and fill in the username and password. |
| Failed to authenticate. Please check your username and password. | The server refused the login. Check both in the catalog's **Edit** dialog. |
| Catalog not found. | The server has nothing at that address. Check the URL against the server guides: [Calibre-Web](Calibre-Web), [Kavita](Kavita), [Komga](Komga). |
| This address is a web page, not an OPDS catalog | The address leads to a login page or the server's web reader. Use the server's OPDS address. |
| Cannot get catalog. Server response status: … | The server answered with an error. Try again later, or check the server's log. |
| Cannot get catalog. Server refuses to serve uncompressed content. | The server, or a proxy in front of it, only sends compressed pages. Change its configuration to allow uncompressed replies. |
| Insecure HTTPS → HTTP downgrade attempted by redirect | An `https` address was redirected to `http`. OPDS Plus refuses this; tell the server's administrator, or use the address it redirects to if you trust the network. |
| Background catalog loading is unavailable. Load in the foreground instead? | A background worker could not start. Cancel to keep browsing, or choose **Load** knowing input will pause until the request finishes. Changing the cover-download setting does not affect this. |
| Catalog loading failed. Please try again. | The background worker failed or returned no usable result. Retry, and include the corresponding log lines if it recurs. |

## A server behind Cloudflare Access or another gateway

If the catalog opens in a browser that is logged in to the gateway but not in OPDS Plus, the gateway needs its
own headers. Add them in the catalog's **Edit** dialog under **Headers**: see
[Views and Features](Views-and-Features#custom-http-headers).

## Offline copies

- **A page shows old books**: it is the saved copy, shown while the server is asked in the background. It is
  redrawn when the server says it changed, unless you moved to another page or opened a dialog first: open it
  again. To always see the server's page first, turn off **Settings → Catalogs → Offline copies → Show saved
  pages first**.
- **The title ends in (Offline)**: Wi-Fi is off or the server did not answer, so the saved copy is shown.
  Downloads and covers that were not cached still need the network.
- **A catalog with a login is not available offline**: copies are only kept for catalogs without a login or
  custom headers unless you tick **Keep offline copies** in the catalog's **Edit** dialog.
- **One page is never available offline**: pages larger than 2 MB are not kept, and neither are pages a
  catalog redirects to another server that has custom headers of its own.
- **Free the space**: **Settings → Catalogs → Offline copies → Clear offline copies**, or lower **Size limit**.

## Search all catalogs

- **A catalog shows no search**: its start page offers no OpenSearch description or OPDS 2.0 search link. If you
  know its search address, add it as a catalog of its own with `%s` where the words go, such as
  `https://example.com/opds/search?q=%s`. A catalog that gets a search later is found within a week; changing its
  address or login looks again at once.
- **sign-in failed**: the server refused the catalog's login. Check it in the catalog's **Edit** dialog.
- **failed**: tap the entry for the server's message, or open the catalog itself to see what goes wrong.
- **50+**: the list keeps the first 50 books of each catalog. Tap the entry to read that catalog's search in full.
- **A catalog is missing from the list**: it is unticked in **Settings → Catalogs → Search all catalogs**.

## Covers

- **No covers at all**: some catalogs don't provide cover images. If a catalog that has covers shows none, turn
  off **Settings → Covers → Parallel cover downloads** and open the page again.
- **Old covers**: **Settings → Covers → Cover cache → Clear cover cache**.
- **Covers reload after changing a login or headers**: caches are separated by
  authentication context. Old unscoped cover entries are ignored; normal cache limits still apply.
  Header changes can also invalidate other catalogs' entries because redirects may use those headers.
- **Slow keys while covers arrive**: keep **Parallel cover downloads** enabled if your device supports it.
  OPDS Plus yields between cover updates and pauses new decoding briefly during key/touch activity;
  downloads already in progress continue. A single slow decode or screen refresh still takes time.
  With parallel downloads disabled, a network request can still block input.
- **Neighboring covers are not prefetched**: this is off by default. Enable **Prefetch
  neighboring covers**, **Enable cover cache** and **Parallel cover downloads** (all under **Settings → Covers**).
  Warming only runs while the cover view is foreground, its visible covers are ready, and input is idle. It is
  skipped when background processes are unavailable; normal visible-cover loading still has its serial fallback.

## Downloads

- **Some queued downloads have no saved catalog origin**: these entries predate
  credential-origin tracking. Their saved username and password are withheld rather than sent to an
  unverified destination. Public downloads and destination-specific custom headers still work. Remove
  and re-add entries from their catalog if they need Basic authentication.
- **Could not save file to: …**: the download folder can't be written to. Choose another folder in the download
  dialog.
- **Could not create folder: …**: a subfolder from **Download subfolders** can't be made, for example because a
  file has its name or the card is full or read-only. The book is not saved anywhere else; free some space, or
  pick other subfolders in **Settings → Downloads → Download subfolders** or the catalog's **Edit** dialog.
- **A book has no download button**: the catalog lists it without a file KOReader can open, such as an audiobook
  or a book that can only be read in a browser.
- **Downloads have odd file names**: untick **Use server filenames** in the catalog's **Edit** dialog to name
  them "Author - Title".

## Sync

- **Sync does nothing**: sync needs a folder (**Set sync folder** in the menu at the top left of the list of
  catalogs) and only covers catalogs with **Sync catalog** ticked in their **Edit** dialog.

## Updates

See [Updating](Updating#when-an-update-fails) for the update messages. If OPDS Plus disappeared after an update
was interrupted, rename `opds_plus.koplugin.bak` back to `opds_plus.koplugin` in KOReader's `plugins` folder.

- **"OPDS Plus can't tell where it is installed"** on a Kindle, a Kobo or another e-reader where KOReader runs
  from its own folder: versions up to 1.6.0 can't update themselves there
  ([#142](https://github.com/greywolf1499/opds_plus.koplugin/issues/142)). Install 1.7.0 or later by hand once,
  as described in [Installation](Installation); updates from within KOReader work from then on.

## Reporting a problem

1. Turn on **Settings → Developer → Debug mode** for more detailed logging.
2. Repeat what went wrong.
3. Open an [issue](https://github.com/greywolf1499/opds_plus.koplugin/issues) with your KOReader and OPDS Plus
   versions (**Settings → About OPDS Plus**), the server you use, and the lines of KOReader's `crash.log` from
   that moment. Remove passwords, API keys and private addresses from the log first.

Security problems go through private reporting, as described in the
[security policy](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/SECURITY.md).
