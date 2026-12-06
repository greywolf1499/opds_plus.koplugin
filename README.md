![OPDS Plus Banner](.github/assets/hero_banner.png)

<div align="center">

![GitHub release (latest by date)](https://img.shields.io/github/v/release/greywolf1499/opds_plus.koplugin?style=for-the-badge&color=orange)
![GitHub all releases](https://img.shields.io/github/downloads/greywolf1499/opds_plus.koplugin/total?style=for-the-badge&color=yellow)
![GitHub](https://img.shields.io/github/license/greywolf1499/opds_plus.koplugin?style=for-the-badge&color=blue)
![Platform](https://img.shields.io/badge/Platform-KOReader-success?style=for-the-badge&logo=koreader)

</div>

# OPDS Plus - Enhanced OPDS Browser for KOReader

**Version:** 1.7.0

**OPDS Plus** is a feature-rich enhancement of KOReader's built-in OPDS catalog browser, providing visual book cover displays, multiple viewing modes, and extensive customization options for browsing online book catalogs.

## ✨ Features

### 📚 Enhanced Catalog Browsing
- **OPDS 2.0 and OPDS 1 Catalogs**: Reads both the Atom (OPDS 1) and the JSON (OPDS 2.0) feeds, such as Komga's, with nothing to set. OPDS 2.0 groups of books open as shelves, with their book count
- **Visual Book Covers**: Browse catalogs with book cover images displayed alongside titles
- **Dual View Modes**: Switch between List View and Grid View layouts
- **Multiple Display Options**: Customize how books are presented
- **Book Info Dialog**: Open an at-a-glance details dialog with improved cover handling, showing the publisher, publication date and language when the catalog gives them
- **Downloaded Books Marked**: Books already on the device get a ✓ on their cover (or at the end of their row), and their details offer **Open** to read them straight away
- **Download Many Books at Once**: Download every book of a catalog page, or tick the ones you want, in the format you pick, skipping the books already on the device
- **Offline Copies**: Catalog pages you open are kept on the device, so they open at once next time, are checked with the server in the background, and can be browsed with Wi-Fi off or the server down
- **Pinned Feeds**: Pin a feed found inside a catalog, such as a shelf, a series or Komga's Keep Reading, to the top of the list of catalogs and open it with one tap, logged in as its catalog
- **Search All Catalogs**: Search every catalog at once from the list of catalogs, and see what each one found, with each catalog's own login
- **Series and Authors**: Every author of a book is listed. When the catalog provides it, the series and the book's number in it, such as ❖ Dune Chronicles #2, show in List View and in the Book Info Dialog (read from Calibre and Calibre-Web style descriptions, `dc:series` elements and Grimmory feeds)
- **Sync Gesture Actions**: Trigger sync-related actions directly from configured gestures
- **Keyboard and D-pad Navigation**: Browse catalogs on devices with hardware keys, without the touchscreen
- **Custom HTTP Headers**: Send extra headers to a catalog's server, for catalogs behind Cloudflare Access (Zero Trust) or a similar gateway
- **Cover Quality + Cache**: Improved cover rendering pipeline with disk-backed caching
- **Page-stream Resume and Sync**: Remember displayed pages locally; optionally synchronize supported Kavita and Komga streams with per-catalog consent and conflict choices. See the [streaming guide](docs/wiki/Kavita.md#two-way-streaming-progress)
- **Pages Loaded Ahead**: While you stream a comic page by page from Kavita or Komga, the next pages are fetched in the background, so the next page shows at once. Pages loaded ahead don't count as read
- **DiViNa Comics**: Comics in Komga's OPDS 2.0 catalog stream page by page too, read from their DiViNa manifest
- **Authentication Discovery**: Explain catalog login methods without automatically opening advertised login endpoints; OAuth login remains unsupported

### 🖼️ List View
- Book covers displayed alongside title and author information
- Adjustable cover sizes with presets (Compact, Regular, Large, Extra Large)
- Custom size option (5-25% of screen height)
- Clean, readable layout optimized for e-readers

### 📊 Grid View
- Display books in a grid layout for visual browsing
- Flexible column options (2-4 columns)
- Layout presets: Compact (4 cols), Balanced (3 cols), Spacious (2 cols)
- Customizable grid borders:
  - No Borders: Clean, borderless grid
  - Hash Grid: Shared borders in a # pattern
  - Individual Tiles: Each book has its own border
- Adjustable border thickness (1-5px) and color (Light Gray, Dark Gray, Black)

### 🎨 Customization Options
- **Font Selection**: Choose from KOReader's built-in fonts or your custom fonts
- **Independent Font Settings**: Separate customization for titles and details
  - Font family selection
  - Font size adjustment
  - Bold/regular weight toggle
  - Color options (Dark Gray, Black)
- **Same Font Mode**: Option to use matching fonts for consistent appearance
- **Persistent Settings**: All preferences are saved between sessions

### 📖 Default Catalogs Included
- Project Gutenberg
- Standard Ebooks
- ManyBooks
- Internet Archive
- textos.info (Spanish)
- Gallica (French)

## 📸 Screenshots

|                        **List View**                        |                        **Grid View**                        |
| :---------------------------------------------------------: | :---------------------------------------------------------: |
| ![List View with Covers](.github/screenshots/list_view.png) | ![Grid View with Covers](.github/screenshots/grid_view.png) |
|          *Classic list view with cover thumbnails*          |            *Immersive grid layout for browsing*             |

|                       **View Options**                        |                    **Customization**                    |
| :-----------------------------------------------------------: | :-----------------------------------------------------: |
| ![View Toggle Menu](.github/screenshots/view_toggle_menu.png) | ![Settings Menu](.github/screenshots/settings_menu.png) |
|             *Switch views instantly via the menu*             |            *Extensive customization options*            |

|                       **Book Details**                        |                      **Updates**                       |
| :-----------------------------------------------------------: | :----------------------------------------------------: |
|    ![Book Details](.github/screenshots/book_details.png)     | ![Update Available](.github/screenshots/update_available.png) |
|         *Author, series, language, formats and more*          |        *Formatted release notes*        |

|                     **OPDS 2.0 Shelves**                      |                   **Facets**                    |
| :-----------------------------------------------------------: | :---------------------------------------------: |
|  ![OPDS 2.0 Start Page](.github/screenshots/opds2_shelves.png)  | ![Facets](.github/screenshots/opds2_facets.png) |
|     *Groups and shelves from an OPDS 2.0 start page*      |       *Narrow a catalog with its facets*        |

|                       **Downloaded Books**                        |                         **Open a Downloaded Book**                         |
| :---------------------------------------------------------------: | :------------------------------------------------------------------------: |
| ![Downloaded Books Marked](.github/screenshots/downloaded_badge.png) | ![Open a Downloaded Book](.github/screenshots/downloaded_open.png) |
|              *A ✓ marks the books already on the device*              |                  *Open the copy on the device from its details*                  |

|                     **Download Many Books**                      |                       **Offline Copies**                        |
| :--------------------------------------------------------------: | :-------------------------------------------------------------: |
| ![Select Books to Download](.github/screenshots/batch_select.png) | ![Catalog Page Offline](.github/screenshots/offline_copy.png) |
|          *Tick books, then download them all at once*          |          *Browse pages you opened with Wi-Fi off*           |

|                      **Pinned Feeds**                       |                       **Search All Catalogs**                        |
| :---------------------------------------------------------: | :-----------------------------------------------------------------: |
| ![Pinned Feeds](.github/screenshots/pinned_feeds.png) | ![Search All Catalogs](.github/screenshots/federated_search.png) |
|       *Feeds pinned to the top of the list of catalogs*       |                *What each catalog found, in one list*                |

The screenshots come from a mock catalog of public-domain classics with generated covers
(`tools/e2e/catalog/screenshots.sh` regenerates them).

## 📥 Installation

### Method 1: Manual Installation (Recommended)

1. **Download the latest release**:
   - Go to the [Releases](https://github.com/greywolf1499/opds_plus.koplugin/releases) page
   - Download the `opds_plus.koplugin.zip` file from the latest release

2. **Extract to KOReader plugins directory**:

   The location depends on your device:

   - **Kindle/Kobo/PocketBook**: Extract to `koreader/plugins/` on the device's storage
   - **Android**: Extract to `koreader/plugins/` on the internal storage
   - **Linux**: Extract to `~/.config/koreader/plugins/`
   - **Windows**: Extract to `%APPDATA%/koreader/plugins/`
   - **macOS**: Extract to `~/Library/Application Support/koreader/plugins/`

  For complete platform-specific install/upgrade paths, see the KOReader wiki:
  [KOReader Installation/Upgrading](https://github.com/koreader/koreader/wiki#installationupgrading)

   The archive should extract to create an `opds_plus.koplugin` directory containing all plugin files.

3. **Restart KOReader**: Close and reopen KOReader to load the plugin

4. **Verify installation**:
   - Open KOReader's File Browser
   - Tap the menu icon (⋮ or ≡)
   - You should see "OPDS Plus Catalog" in the menu (KOReader may show it as "NEW: OPDS Plus Catalog" until you sort it into a menu)

### Method 2: Git Clone (For Developers)

```bash
# Navigate to KOReader plugins directory
cd ~/.config/koreader/plugins/  # Adjust path for your system

# Clone the repository
git clone https://github.com/greywolf1499/opds_plus.koplugin.git

# Restart KOReader
```

The [wiki](https://github.com/greywolf1499/opds_plus.koplugin/wiki) has step-by-step guides for installing,
updating, and setting up Calibre-Web, Kavita and Komga.

### Updating (New in 1.4.0)

From 1.4.0 on, OPDS Plus updates itself: open **OPDS Plus Catalog → Settings → Updates** and tap **Check for updates**. It shows what is new and installs it when you tap **Install**; restart KOReader when asked. **Roll back to previous version** puts the version before the update back. Versions before 1.4.0 can't update themselves, so install 1.4.0 by hand once, as above.

**Kindle, Kobo and other e-readers where KOReader runs from its own folder:** up to 1.6.0, **Check for updates**
fails there with "OPDS Plus can't tell where it is installed" ([#142](https://github.com/greywolf1499/opds_plus.koplugin/issues/142)).
Install 1.7.0 by hand once, as above; from then on, updates from within KOReader work.

From 1.6.0, release notes use headings, lists and emphasis, including on KOReader v2025.10.
Use page keys or touch scrolling for long notes. **Install**, **Skip this version** and **Later** work as before.
If formatting fails, choose **View as plain text** to read the original notes. Links and remote images in notes
are not opened or fetched.

Update checks run in the background. A manual check shows a cancellable status;
automatic checks yield to input without losing the key or gesture. Cancelled or watchdog-aborted checks do not
change **Last checked**, and can be retried on the next catalog open. Automatic checks never turn Wi-Fi on.
If background workers are unavailable, only a manual check offers an explicit, blocking foreground option.

A plugin folder that is a link, or has a `.git` folder in it (Method 2), is a development install: update it with `git pull` instead.

### Troubleshooting Installation
- Ensure the directory is named exactly `opds_plus.koplugin`
- Verify all `.lua` files are present in the plugin directory
- Check that you have write permissions to the plugins directory
- If the plugin doesn't appear, check KOReader's crash.log for errors

## 🚀 Usage

### Accessing OPDS Plus

1. Open KOReader's **File Browser**
2. Tap the **menu icon** (⋮ or ≡)
3. Select **OPDS Plus Catalog**

### Browsing Catalogs

#### First Time Setup
- The plugin comes with several default catalogs pre-configured
- Simply select a catalog to start browsing

#### Browsing Books
1. Select a catalog from the list
2. Navigate through categories and books
3. Tap a book to view details and download options
4. Downloaded books are saved to your configured download directory, and marked with ✓ in catalogs from then on

OPDS Plus omits a duplicate leading Calibre-style `SERIES:` line from descriptions when its
name and number match the book's series field. Other metadata and prose stay intact; descriptions already
saved with downloaded books are not rewritten.

#### Downloading many books at once (New in 1.7.0)
In a catalog page with books, the menu at the top left offers:
- **Download all books…**: every book of the page. In a catalog with more pages, only the books loaded so far
- **Select books…**: a box appears on each cover, and tapping or long-pressing a book ticks it instead of opening
  it. The title shows how many are selected. The menu then offers **Download selected**, **Select all**,
  **Select none** and **Exit selection** (Back ends the selection too). A long-press on a book starts selecting
  as well, with that book ticked

Before anything is fetched, OPDS Plus says how many books go to which folder. When the books come in more than
one format, pick one (a book without it gets its first format). Books already on the device are left out, unless
you tick **Include the books on the device**. Then:
- **Download** fetches the books one after the other. Tap the message to stop: a book stopped halfway leaves no
  partial file behind. The summary offers to add books that failed to **Downloads**
- **Add to Downloads** queues the books in the **Downloads** list instead, to fetch later

#### Keyboard and D-pad Navigation (New in 1.3.0)
On devices with hardware keys, you can browse without the touchscreen:
- **D-pad**: moves the focus from item to item (cell by cell in Grid View). An underline shows where it is
- **Enter** (the centre button of the D-pad): opens the focused item
- **Back**: goes up one catalog level, and closes the browser from the top level. In the book info dialog it closes the dialog
- **Home**: closes the browser

#### Catalog loading (New in 1.6.0)

Catalog requests, parsing and mapping run in a background process. While **Loading catalog...** is shown,
tap or press a key to cancel; the current listing, page and navigation history stay in place.
If background loading is unavailable, you can cancel or choose **Load** to try in the foreground.
That fallback pauses input until the request finishes. This is separate from **Parallel cover downloads**.

### Customizing Settings

Access settings from: **OPDS Plus Catalog → Settings**. They are grouped into **Catalogs**, **Appearance**,
**Covers** and **Downloads**, followed by **Updates**, **Developer** and **About**. Entries with a value show it
(for example **Cache size: 64 MB**), and the menu stays open while you change them, so you can adjust several
settings in a row.

#### Catalogs
- **Default catalog** (new in 1.3.0): Choose the catalog you use most and it opens as soon as you open **OPDS Plus Catalog → Browse catalogs** (or its gesture), so you don't have to tap it every time. Press Back to return to the list of catalogs and pick another one. Choose **None** to always start from the list.
- **Pinned feeds** (new in 1.7.0): the feeds pinned to the list of catalogs, each with the name of its catalog. Tap one to rename, move or unpin it. To pin a feed, long-press it inside a catalog, or open it and tap **Pin to catalog list** in the menu at the top left. A pin opens with the username, password and headers of its catalog, and is marked **catalog removed** once that catalog is deleted.
- **Search all catalogs** (new in 1.7.0): the catalogs that **Search all catalogs…** searches, each with a checkbox. All are included by default; untick one to leave it out.
- **Offline copies** (new in 1.7.0): catalog pages you open are kept on the device, in `<KOReader data dir>/cache/opds_plus/feeds`.
  - **Keep offline copies of catalog pages**: enabled by default. Turning it off removes the copies.
  - **Show saved pages first**: enabled by default. A page with a copy shows at once, and OPDS Plus asks the server in the background whether it changed (one request, which the server answers with "not modified" when it tags or dates its pages). A page that changed is redrawn once, in place, if you are still on its first page with nothing else open. Turned off, pages come from the server first and the copy only stands in when the server does not answer. Android always works that way.
  - **Size limit**: 10 MB by default (1–200 MB). The pages the server sent or confirmed longest ago are removed first.
  - **Clear offline copies**: removes them all and says how much space that freed.
  - With Wi-Fi off, a page with a copy opens without asking for Wi-Fi, and its title ends in **(Offline)**, as it does when the server does not answer. A page never opened still asks for Wi-Fi. Search results are never kept.
  - Copies are kept for catalogs without a username, password or custom headers. Each catalog's **Edit** dialog has **Keep offline copies** to choose for itself. Changing a catalog's address, login or headers, or deleting it, removes its copies.

#### Appearance
- **Display mode**: **List** (traditional list with covers on the left) or **Grid** (visual grid with larger covers).
- **List view → Cover size**: Choose from presets or set custom size
  - Compact (8%): More books per page
  - Regular (10%): Default balanced view
  - Large (15%): Easier to see cover details
  - Extra Large (20%): Maximum cover visibility
  - Custom: Fine-tune between 5-25%
- **Grid view → Layout**:
  - Compact: 4 columns, more books visible
  - Balanced: 3 columns, good middle ground (default)
  - Spacious: 2 columns, larger covers
  - Custom: Manual column selection (2-4)
- **Grid view → Borders**:
  - Style: None, Hash Grid, or Individual Tiles
  - Thickness: 1-5 pixels
  - Color: Light Gray, Dark Gray, or Black
- **Fonts & text**:
  - **Same font for titles and details**: match the font of the details (authors, series) to the title's
  - **Title font**, **Title size** (12-24pt) and **Bold titles**
  - **Details font** (when the fonts are separate), **Details size** (10-20pt), **Bold details** and **Details color** (Dark gray or Black)
- **Thumbnails on navigation entries**:
  - Enabled (default): entries that open a list of books instead of being a book, such as a series or an author, show their thumbnail when the server provides one.
  - Disabled: only books show covers.

#### Covers (new in 1.2.0)
- **Prefer large covers**:
  - Enabled: prioritizes higher-quality cover sources when available.
  - Disabled: prefers faster thumbnail sources.
- **Parallel cover downloads**:
  - Enabled (default): downloads several covers at once, in background processes, so pages of covers fill in faster and a slow server does not freeze the screen.
  - Disabled: downloads covers one at a time. Turn this off if covers stop loading or the device runs low on memory.
- **Prefetch neighboring covers** (new in 1.6.0, off by default):
  - While the current page is ready and input is idle, cache covers for one neighboring display page in the last navigation direction (initially forward).
  - Requires **Enable cover cache** and **Parallel cover downloads**. It downloads bytes only, without decoding images or repainting, and shares the two-worker limit with visible covers.
  - Changing pages, views or catalogs, opening book details, or closing the browser cancels obsolete warming. It does not fetch another catalog page just to find covers.
- **Cover cache**:
  - **Enable cover cache**: reuses previously downloaded covers (enabled by default); when disabled, covers are fetched from the server each time.
  - **Cache size** (MB) and **Cache TTL** (minutes)
  - **Clear cover cache**

OPDS Plus limits retained decoded covers to 8 MiB per browser, independently of the disk
cache size. Visible images and open dialogs keep their buffers even if they exceed that budget.
Evicted covers are decoded again from the disk cache, or fetched again if disk caching is disabled.
This is not a limit on KOReader's total RAM use.

#### Downloads
- **Mark downloaded books** (new in 1.7.0): enabled by default. A book that is on the device has a ✓ in the top right corner of its cover in List and Grid View, or at the end of its row in a catalog without covers, and its details start with **Open**, which closes the catalog and opens it. **Download** stays available and asks before replacing the file.
  - OPDS Plus remembers where it saved each book, from the book's details, the **Downloads** list or a sync, in `settings/opdsplus_library.lua` (at most 5000 books; download links are not written there). It also looks where a download would save the book now, so books downloaded before 1.7.0 are found too, unless the catalog uses server filenames.
  - A book deleted or moved on the device loses its mark the next time the catalog page is loaded. A book on a memory card that is not mounted is not forgotten.
  - Disabled: no marks; **Open** is still offered for a book that is on the device.
- **Save catalog metadata with downloads** (new in 1.3.0; series and language since 1.7.0):
  - Enabled (default): the description, the series and the book's number in it, and the language a catalog gives for a book are saved with the downloaded file, so they show in KOReader's **Book information** and its series and language views. Only what the book leaves blank is filled: a description, series or language the book already has is never replaced. When the book names the same series without a number, only the catalog's number is added. A book you have already edited in **Book information** is left alone.
  - The series number is saved only when it is a plain number, such as `3` or `2.5`, which is how KOReader keeps it.
  - KOReader marks a property saved this way with its pencil icon, like any customized property. To remove one from a book, long-press it in **Book information** and tap **Reset custom**.
  - Disabled: downloaded books are left as the server delivers them.
- **Download subfolders** (new in 1.7.0): saves each book in subfolders of the download folder, named after the book. Off by default (**Download subfolders: none**): books go to the download folder itself, as before.
  - Pick **Author**, **Author / Series**, **Catalog / Author** or **Catalog / Author / Series**, or **Custom…** to write a template such as `{Author}/[{Series}]`. The list shows where *Dune* by Frank Herbert would go; in the editor, **Names** lists what you can use and **Preview** shows where two example books would go.
  - Names: `{Catalog}`, `{Author}`, `{Series}`, `{SeriesIndex}`, `{Title}`, `{Language}`, `{Format}`. Separate folder levels with `/` (at most 6).
  - A part in `[ ]` is left out when the book has nothing for a name in it: `{Author}/[{Series}]` keeps a book in no series in its author's folder, and `[{SeriesIndex} - ]{Title}` drops the number and the dash together. A folder level that comes out empty is left out too.
  - Folder names are made safe for FAT and Windows: a `/` or `\` in a title can't add a folder level, and names are cut at 120 bytes.
  - A catalog can have its own subfolders: long-press it, tap **Edit**, then **Download subfolders**. **Same as all catalogs** goes back to the setting above. Sync uses the subfolders of the catalog it downloads from, inside the sync folder.
  - Folders are only made inside a download or sync folder that exists, so a memory card that is not mounted never gets a folder of the same name on the device. If one can't be made, the download stops with **Could not create folder**, rather than saving the book somewhere else.

#### Page streaming (new in 1.7.0)
- **Pages loaded ahead: 2** (default): while you stream a book page by page, the next pages are fetched in the background, one at a time, once a page is shown, so turning the page shows the next one at once. Choose **Off**, 1, 2 or 3 pages.
  - A page you turn to while it is still loading is waited for, not fetched twice. Jumping to another page, closing the book or suspending the device stops loading ahead.
  - Pages loaded ahead don't count as read: only the page shown moves your reading position, on the device and, with **Sync streaming progress**, on the server.
  - They are kept in memory only, at most 12 MB, the nearest pages ahead first; a page over 4 MB is not kept and is fetched when you turn to it.
- **Load pages ahead on other servers**: off by default. Pages are loaded ahead from Kavita, Komga and for DiViNa comics, whose servers don't mark a page as read when it is fetched. Other servers may do so, which would move your reading progress there past the page you are on; turn this on only if yours doesn't.

#### Updates (new in 1.4.0)
- **Check for updates**: asks GitHub for the latest release, and offers **Install**, **Skip this version** (the weekly check then stays quiet about it) or **Later**.
- **Automatic update check (weekly)**: enabled by default. When you open OPDS Plus and the last completed check is at least a week old, it checks for a new release if the device is already online and tells you once with a short notice. It never installs anything by itself.
- **Roll back to previous version**: available after an update. Puts the previous version back and keeps the newer one, so you can switch again.
- **Allow updating a development install**: for a plugin folder that is a link or a git checkout. A linked folder is moved aside as the backup; the folder it points to is not changed.
- **About OPDS Plus**, at the bottom of **Settings**, shows when the last check was made.
- What a check sends: an update check is a request to `api.github.com` for the latest release of this repository, with the plugin version in the `User-Agent`. GitHub sees your IP address, as with any request. Nothing else is sent, and OPDS Plus has no server of its own. See [SECURITY.md](SECURITY.md).

#### Developer
- **Debug mode**: more detailed OPDS Plus logging, for bug reports.

### Sync Actions & Settings (New in 1.2.0)

- **Direct Sync Actions**:
  - Sync all catalogs
  - Force sync all catalogs
  - Both only cover catalogs with **Sync catalog** ticked: long-press a catalog, tap **Edit** and tick it.
- **Gesture Integration**:
  - Actions are registered in KOReader's dispatcher as:
    - `OPDS Plus: Sync all catalogs`
    - `OPDS Plus: Force sync all catalogs`
  - These can be assigned in KOReader's gesture/action configuration.
- **Catalog Sync Controls**:
  - Per-catalog sync and force-sync via catalog long-press actions.
  - Sync folder selection: open the menu at the top left of the list of catalogs and tap **Set sync folder**. Sync needs a folder before it can start.
  - Maximum sync download count.
  - Filetype filtering for sync downloads.

### Book Info Dialog (New in 1.2.0)

- Tapping a book now opens a book info dialog before download.
- Dialog includes cover preview and at-a-glance metadata for faster decisions.
- Download actions are available directly from the dialog flow.

### Adding Your Own Catalogs

1. Open **OPDS Plus Catalog → Browse catalogs**
2. Tap the menu at the top left of the list of catalogs and select **Add catalog**
3. Enter:
   - Catalog name
   - OPDS feed URL
   - Username and password, if the server needs them
   - **Keep offline copies**, ticked for catalogs without a login (see [Offline copies](#catalogs))
4. The new catalog will appear in your catalog list. Long-press it to edit or delete it

Inside a catalog, the same menu's **Add catalog** saves the page you are on as a catalog of its own, and **Pin to catalog list** lists it above your catalogs instead, using the login of the catalog it belongs to (see [Pinned feeds](#catalogs)).

#### Search All Catalogs (New in 1.7.0)

The menu at the top left of the list of catalogs starts with **Search all catalogs…**. Enter the terms (an author, a title) and tap **Search**: OPDS Plus searches each catalog in turn, with that catalog's username, password and headers, and lists one entry per catalog with what it found.

- A number is the count of books found, **50+** when there are more. Catalogs that found books come first.
- **0**, **no search**, **sign-in failed** and **failed** say why a catalog has nothing to show; tap the entry for the details.
- Tap a catalog's entry for its results. They work like any page of that catalog: book details, downloads and further pages. Back returns to the list, and its menu searches again.
- A catalog's search is the one its start page offers (OpenSearch, or an OPDS 2.0 `{?query}` link), or its own address when that has `%s` in it. OPDS Plus remembers it for a week, so later searches go straight to it. Search terms and results are not saved.
- Tap the message on screen to stop searching. **Settings → Catalogs → Search all catalogs** chooses which catalogs take part.

#### Custom HTTP Headers (New in 1.3.0)

Some servers only answer requests that carry extra headers. A Calibre-Web, COPS or Kavita server behind Cloudflare Access (Zero Trust), for example, expects `CF-Access-Client-Id` and `CF-Access-Client-Secret`.

1. Add a catalog, or long-press an existing one and tap **Edit**
2. Tap **Headers**, in the row with **Cancel** and **Save**
3. Write one header per line as `Name: value`, then tap **OK** and **Save**

```
CF-Access-Client-Id: <your client id>
CF-Access-Client-Secret: <your client secret>
```

The button shows how many headers the catalog has, such as **Headers (2)**.

- The headers go with everything the plugin asks that server for: catalog pages, covers, downloads, sync and Kavita page streaming.
- Linked authentication-document discovery is deliberately anonymous: it sends neither catalog credentials nor custom headers.
- They are only sent to the catalog's own server, meaning the same scheme, host and port. `http` and `https`, or two different ports, count as different servers. A request that is redirected to another server is followed without them. Catalogs on the same server share their headers: the first catalog in the list that has headers decides what is sent to that server.
- Headers the plugin has to control itself, such as `Host`, `Content-Length`, `Connection` and `Accept-Encoding`, can't be set. A custom `Authorization` header replaces the catalog's username and password.
- Treat headers like a password. They are saved as plain text in `opdsplus.lua`, so anyone who can read that file can read them.

From 1.6.0, the catalog's username and password are scoped to its scheme, host and port,
including the **first** request to a linked feed, cover, download or stream. A foreign link does not
inherit the source login, and saving it as a subcatalog does not copy that login. Destination-specific
custom headers still apply. Older download-queue entries without a saved catalog origin withhold
Basic credentials and show a notice; remove and re-add any entries that need authentication.

Feed and cover caches are separated by authentication context. Changing a
login or custom headers can trigger fresh requests; old unscoped cover entries are no longer read.
Header changes can invalidate caches for other catalogs too, because redirected requests may use
those headers. Cache limits and cleanup remain unchanged, and credentials are not stored in cache names.

## 🔧 Technical Details

### Requirements
- KOReader v2025.10, minimum
- Network connectivity for browsing online catalogs

### File Structure
```
opds_plus.koplugin/
├── _meta.lua
├── main.lua
├── opds_plus_version.lua
├── config/
│   ├── settings.lua
│   └── settings_menu.lua
├── core/
│   ├── browser_context.lua
│   ├── catalog_manager.lua
│   ├── download_manager.lua
│   ├── feed_fetcher.lua
│   ├── navigation_handler.lua
│   ├── parser.lua
│   ├── pin_manager.lua
│   ├── state_manager.lua
│   ├── stream_progress.lua
│   ├── stream_sync.lua
│   ├── sync_manager.lua
│   ├── mappers/
│   │   ├── atom.lua
│   │   └── opds2.lua
│   └── parsers/
│       ├── atom.lua
│       └── opds2.lua
├── models/
│   └── constants.lua
├── services/
│   ├── authentication.lua
│   ├── background_task.lua
│   ├── catalog_loader.lua
│   ├── cover_cache.lua
│   ├── cover_loader.lua
│   ├── cover_memory.lua
│   ├── feed_cache.lua
│   ├── federated_search.lua
│   ├── http_client.lua
│   ├── image_loader.lua
│   ├── kavita.lua
│   ├── local_library_index.lua
│   ├── ota_updater.lua
│   ├── stream_loader.lua
│   ├── stream_prefetch.lua
│   ├── stream_provider.lua
│   └── tls_hostname.lua
├── ui/
│   ├── batch_download.lua
│   ├── browser.lua
│   ├── feed_copies.lua
│   ├── search_all.lua
│   ├── utils.lua
│   ├── dialogs/
│   │   ├── book_info_dialog.lua
│   │   ├── download_builder.lua
│   │   ├── folder_template_dialog.lua
│   │   ├── menu_builder.lua
│   │   ├── pin_dialog.lua
│   │   ├── release_notes.lua
│   │   ├── settings_dialogs.lua
│   │   └── update_dialog.lua
│   └── menus/
│       ├── cover_menu.lua
│       ├── grid_menu.lua
│       └── list_menu.lua
└── utils/
    ├── archive_paths.lua
    ├── auth_document.lua
    ├── button_dialog_builder.lua
    ├── catalog_utils.lua
    ├── debug.lua
    ├── divina.lua
    ├── download_router.lua
    ├── file_utils.lua
    ├── json_decode.lua
    ├── request_headers.lua
    ├── result.lua
    ├── semver.lua
    ├── uri_template.lua
    └── url_utils.lua
```

The release archive holds exactly these files, plus `README.md`, `CHANGELOG.md` and `LICENSE`. The repository also has `spec/` (automated tests), `scripts/` (test tooling and the release build), `tools/` (end-to-end checks in a real KOReader), `docs/wiki/` (the source of the [wiki](https://github.com/greywolf1499/opds_plus.koplugin/wiki)) and `.github/` (CI), which are not part of the archive.

### Settings Storage
Settings are stored in: `<KOReader data dir>/settings/opdsplus.lua`

This file contains:
- Catalog list, including each catalog's custom HTTP headers and the search address found for **Search all catalogs**
- Pinned feeds (their name, address and catalog, without credentials)
- Download history
- Display preferences
- Font settings
- Grid layout configuration
- Update settings: whether to check weekly, when the last check was, and a skipped version
- Local page-stream positions and synchronization baselines, without API tokens

Cached covers and offline copies of catalog pages (in its `feeds` folder) are stored in `<KOReader data dir>/cache/opds_plus/`. To remove them and the settings, use KOReader's plugin manager and choose **Disable plugin and delete settings** or **Delete plugin and settings**. Downloaded books are never deleted.

## 🤝 Contributing

Contributions are welcome! Here's how you can help:

1. **Report Bugs**: Open an issue describing the problem
2. **Suggest Features**: Share your ideas via GitHub issues
3. **Submit Pull Requests**:
   - Fork the repository
   - Create a feature branch
   - Make your changes
   - Submit a PR with a clear description

### Development Guidelines
- Follow KOReader's Lua coding conventions
- Test on multiple screen sizes if possible
- Ensure compatibility with existing OPDS catalogs
- Document new features in the README
- Run `luacheck .` and `scripts/test.sh` before opening a pull request. [CONTRIBUTING.md](CONTRIBUTING.md) explains the test setup and the rest of the workflow

## 🔒 Privacy

OPDS Plus collects no analytics and sends nothing to its author. It talks only to the catalogs you add and,
for the update check, to GitHub (which sees your IP address and the `OPDSPlus/<version>` user agent); the weekly
check can be turned off under **Settings → Updates**. Catalog passwords, Kavita API keys in catalog addresses,
and custom headers are saved as plain text in `opdsplus.lua`, and a password sent over an `http://` address
travels unencrypted. Offline copies of catalog pages keep pages and their addresses (with any key in them) as
plain text in `cache/opds_plus/feeds`. [SECURITY.md](SECURITY.md) has the details and explains how to report a vulnerability.

## 📝 Known Issues & Limitations

- Covers show only when the catalog provides image URLs; some feeds have none
- Large catalogs may take time to load initially, and Grid View performance varies with the device
- OPDS Plus recognizes authentication documents and explains available methods without
  sending credentials to advertised login endpoints. Existing Basic and custom-header access remains
  supported. OAuth login is not implemented; see [authentication discovery](docs/wiki/OPDS-2.0.md#authentication-discovery).
- Local/PSE resume and [opt-in Kavita/Komga page-stream synchronization](docs/wiki/Kavita.md#two-way-streaming-progress)
  are supported.
  Downloaded books are not synchronized, and the server APIs cannot guarantee atomic conflict detection.
- The `SERIES:` line that Calibre and Calibre-Web add to descriptions stays in the description, next to the
  Series row
- Update release notes are shown as plain Markdown text

## 🙏 Credits

- **Original OPDS Plugin**: KOReader development team
- **Enhancement Development**: greywolf1499
- Built upon the excellent [KOReader](https://github.com/koreader/koreader) e-reader software

## 📜 License

This plugin is released under the same license as KOReader: **GNU Affero General Public License v3.0 (AGPL-3.0)**

See the [LICENSE](LICENSE) file for details.

## 📞 Support

- **User Guide**: [OPDS Plus Wiki](https://github.com/greywolf1499/opds_plus.koplugin/wiki)
- **Issues & Bug Reports**: [GitHub Issues](https://github.com/greywolf1499/opds_plus.koplugin/issues)
- **KOReader Documentation**: [KOReader Wiki](https://github.com/koreader/koreader/wiki)
- **OPDS Specification**: [OPDS Spec](https://specs.opds.io/)

## 🔄 Version History

See [CHANGELOG.md](CHANGELOG.md) for detailed version history.

---

**Enjoy enhanced OPDS browsing with OPDS Plus! 📚✨**
