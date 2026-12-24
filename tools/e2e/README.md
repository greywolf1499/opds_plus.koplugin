# End-to-end kits

These scripts run the plugin inside a real KOReader, headless under `xvfb-run`, so they catch what the busted
specs cannot: KOReader's own widgets, its plugin loader, real downloads and restarts. CI does not run them;
run the ones that touch your change before opening a pull request.

All of them need `xvfb-run`, `python3` and KOReader in `KOREADER_DIR` (default `/usr/lib/koreader`). Each run
works in a fresh `mktemp` directory under `/tmp/opds_plus_test_*` (its own `KO_HOME`, `HOME` and `TMPDIR`),
checks that the directory is the one it made before removing it, and leaves the rest of the system alone.
The catalog driver also redirects `os.tmpname()` into its validated private temporary directory: native
Lua temporary names do not honor `TMPDIR`.

| Kit | Network | What it checks |
|-----|---------|----------------|
| `catalog/run.sh` | loopback only | Catalog browsing against a mock OPDS server: paging, covers, grid and list views, series, downloads, sync, custom headers, OPDS 2.0 (groups, shelves, facets, search) and more |
| `catalog/screenshots.sh` | loopback only | Regenerates the screenshots in `.github/screenshots/` that the wiki's Gallery page shows (the README shows two) |
| `ota/run.sh` | loopback only | The self-updater against a mock of GitHub's API: update, rollback, restart, bad digest, read-only and development installs; `--portable` lays KOReader out as on a Kindle or a Kobo |
| `ota/real_dryrun.sh` | GitHub | Before tagging: the updater fetches the latest real release, checks its digest and swaps it into a throwaway copy |
| `opds/live.sh` | the internet | Smoke run against real public catalogs, optionally the Komga demo and your own Calibre-Web-Automated |

## catalog

```bash
tools/e2e/catalog/run.sh                    # every scenario except the explicit ones (a few minutes)
tools/e2e/catalog/run.sh opds2,series       # only these
HARNESS_KEEP=1 tools/e2e/catalog/run.sh p50 # keep the work dir: ko.log, requests.jsonl, shots/
```

`run.sh` starts `mock_opds_server.py` on a free loopback port, seeds the plugin's settings with
`opdsplus_seed.lua` (two catalogs on that server, automatic update checks off), links the repository in as the
plugin and installs `driver.lua` as a KOReader user patch. The driver works through the scenarios and writes
`<scenario>.<check>=ok|FAIL` lines; the script prints them with a summary of the requests the server saw, and
exits 1 when a scenario fails or the run does not finish. The scenario list is at the end of `driver.lua`; the
server's routes are listed at the top of `mock_opds_server.py`.

The `parandroid` scenario checks both temporary-name exceptions and a missing
temporary path: covers must still load serially without starting a subprocess.

`customheaders` also checks initial cross-origin Basic credential withholding using the real HTTP
transport, same-origin Basic and custom-header precedence, and subcatalog credential-copy boundaries.
All credentials in this scenario are synthetic and requests stay on loopback.
It also verifies that removing authentication headers cannot reuse a protected cover's cached bytes,
including an older unscoped cache entry. The resulting refused image request is intentional.

### Cover scheduling regression

```bash
tools/e2e/catalog/run.sh inputfairness,covergate,parcovers,parandroid
tools/e2e/catalog/run.sh nontouch,covers,descsave
```

`inputfairness` queues high-level key events through KOReader's input loop while six grid covers load,
adds 80 ms to each real image decode, and verifies that every key moves focus. It requires at most one
decode/widget update before input is handled and p95 enqueue-to-handler delay below 350 ms.
The before/after measurements below use the same emulator workload, with `9bcdd21` as the baseline:

| Covers | Before p50 / p95 | After p50 / p95 | Maximum decodes/updates before input |
| --- | --- | --- | --- |
| Cached unique URLs | 115 / 180 ms | 85 / 87 ms | 2 → 1 |
| Cached duplicate URLs | 366 / 560 ms | 82 / 86 ms | 6 → 1 |
| Cold downloads | 209 / 274 ms | 83 / 84 ms | 2 → 1 |

These are six-key samples with an injected decode cost, **not physical Kindle/e-ink measurements**.
One slow decode still blocks until it returns, and disabling parallel downloads still makes HTTP
synchronous. The scheduler yields after repaint before doing the next expensive unit of work;
`nextTick` alone is not an input yield.

`covergate` also closes a dialog before its delayed cover arrives and verifies cancellation, no late
decode, no remaining child and no temporary-file leak. `parcovers` checks parallel limits, cancellation
and stale fallback; `parandroid` checks serial fallback. Deterministic scheduler/ownership regressions
are in `spec/unit/image_loader_spec.lua`, with fake subprocesses and guarded temporary files.

Some scenarios are explicit (only run when named): `shots`, `catalogprofile`, and `cwapaging` and `cwadownload`, which need a
Calibre-Web-Automated server (`HARNESS_CWA_URL`, `HARNESS_CWA_USER`, `HARNESS_CWA_PASS`, plus
`HARNESS_CWA_TOTAL` for `cwapaging`; see the comments above them in `driver.lua`).

### Decoded cover memory

```bash
tools/e2e/catalog/run.sh covermemory
```

At the harness's default 1264×1680 / 300 dpi, `covermemory` browses sixteen grid pages and measures each
retained source bitmap's actual `stride * h`, including padding and pixel format. Against the merged
`e287a7c` baseline:

| Page | Before, bytes | After, bytes |
| --- | --- | --- |
| 1 | 1,114,470 | 1,114,470 |
| 8 | 8,915,760 | 8,358,525 |
| 16 | 17,831,520 | 8,358,525 |

The decoded cache stays below its production 8 MiB (8,388,608 byte) budget. It may exceed the budget
only for buffers that still have users; the bound is the larger of the budget and pinned source bytes.
This measures retained decoded pixels, **not process RSS**. KOReader's additional visible-widget scaling
buffers are not part of this cache; they are explicitly freed on widget replacement and close.

The scenario also forces a 256 KiB budget while a dialog borrows an off-screen cover, checks disk-only
redecoding and list/grid reuse, verifies actual freeing of high-resolution and scaled bitmaps, and paints
a dialog after its underlying menu closes. Catalog replacement and the final close leave no owned buffers
or stale-entry registry. Fake-buffer eviction and pinning tests live in `spec/unit/cover_memory_spec.lua`.

### Neighboring-cover prefetch

```bash
tools/e2e/catalog/run.sh coverprefetch
```

`coverprefetch` verifies the default-off setting and its menu toggle, waits for visible work, and warms just
one neighboring display page. On the default six-cover grid, a duplicate URL and one fresh cached cover
leave four network requests. Warming causes no decode or menu repaint, and opening that page then uses only
the cache. Disabling disk caching or parallel downloads prevents speculative requests.

The scenario cancels active warming on reversal, layout/catalog change, dialog opening and close, checking
owned child reaping and temporary-file cleanup. Concurrent visible and speculative batches share at most
two workers. Injected temporary-name and subprocess failures produce two expected `OPDS+ ERROR` warnings:
neither may fall back to synchronous speculative HTTP. These warnings are not Lua crashes.

The mock server's sleeping handlers can outlive a cancelled client. Concurrency is therefore measured on
uncancelled batches after earlier server handlers finish, separately from client cleanup. Scheduling specs
in `spec/unit/cover_loader_spec.lua` cover idle gates, direction resets, modal rearming and avoiding repeated
warming after completion. These emulator checks do not certify physical e-reader timing.

### Catalog loading

```bash
tools/e2e/catalog/run.sh catalogloading,condget,opds2,prefetch,defaultcat,customheaders
tools/e2e/catalog/run.sh catalogprofile  # explicit synchronous stage profiling
```

`catalogloading` fetches all 5,000 Atom entries from a feed delayed by 1.2 seconds. A 25 ms UI pulse measures
the largest timer gap, with a 350 ms limit and no truncation allowed. The synchronous baseline at `c4fcb6f`
had a 1,840 ms gap; background-loading runs measured 77–90 ms, including an isolated cold start at 600×800.
This measures emulator timer responsiveness, **not physical key/e-ink latency or total loading time**.
One slow render or a user-selected foreground fallback can still block input.

The scenario sends a real Back key during loading on page 3, checks listing/focus/history preservation,
replaces a slow request, closes during a request, verifies eventual child reaping and temporary-file cleanup,
and exercises HTTP failure and an unavailable-worker prompt followed by foreground loading.
It captures `catalog_before_loading.png` and `catalog_loading.png`; use `HARNESS_SHOTS_OUT` with an existing
directory to keep them, or `HARNESS_KEEP=1` to keep the private run directory.
KOReader's Trapper collects cancelled workers after its cleanup grace period, not synchronously at dismissal.
`defaultcat` also verifies that a late Wi-Fi callback cannot reopen a closed browser. The ordinary navigation
driver waits for catalog completion, and cover-only worker counts exclude Trapper's piped catalog workers.

`catalogprofile` times HTTP, decoding, mapping and widget creation separately. Baseline stages in milliseconds:

| Sample | HTTP | Decode | Map | Widgets | Payload bytes |
| --- | --- | --- | --- | --- | --- |
| Atom, 5,000 entries | 1,213 | 346 | 279 | 7 | 2,527,202 |
| OPDS 2 CPU sample, 5,000 entries | 1,202 | 71 | 283 | 3 | 2,708,607 |

The JSON HTTP fixture contains **20 publications**, expanded to 5,000 only for CPU profiling; its HTTP
measurement is not a 5,000-publication download. Fetch/parse/map move to the worker, while returned cache
validators, remembered Accept refusals and errors are applied in the parent and widgets stay on the UI
thread. Focused state-transfer and cancellation specs cover those boundaries. The new Trapper/TrapWidget
methods and serialization interface were also checked against KOReader v2025.10's source; emulator runs use
the installed version, not a physical minimum-version device.

The kit refuses to start if automatic update checks are enabled. Its seed sets `ota_auto_check = false` at
the storage root, not in a nested `settings` table. Profiling caught the old seed allowing an unrelated
blocking updater connectivity probe during cold-start measurements; those mixed measurements are not used
for the catalog comparison. Update checks are now covered by the dedicated asynchronous-check assertions
in the OTA kit; the catalog seed remains off to keep that kit independent of GitHub.

### Series descriptions

```bash
tools/e2e/catalog/run.sh series,descsave
```

`series` checks the real book-details and download-information widgets: matching Calibre metadata appears
once, rating/tags and prose remain, separate series elements also deduplicate, and a metadata-only body uses
the no-description message. Later `SERIES:` mentions remain unchanged. `descsave` adds a matching metadata
prefix to a book with a valid EPUB download and checks the actual saved custom description has no duplicate,
while embedded descriptions and reader edits remain untouched. Unit cases also cover mismatched indices,
malformed markers, escaped names, break variants and preserving the raw content/summary source.

### Downloaded books

```bash
tools/e2e/catalog/run.sh badges,delsettings
```

`badges` downloads a real EPUB from a catalog without covers and checks the ✓ at the end of its row, the
ledger file, the **Open (EPUB)** button and that pressing it closes the browser and opens that file (the
reader itself is not started, so later scenarios keep the file manager). It then downloads a book from a
catalog with covers and checks the mark in List and Grid View, that **Mark downloaded books** removes and
restores it, that deleting the file outside the plugin removes it, and that **Resume (N)** is drawn for a
stream with a last-read page. `delsettings` also checks that **Delete plugin settings** removes the ledger and
its backup, that a save still pending afterwards does not write them back, and that it removes the offline
copies of catalog pages.

### Offline copies

```bash
tools/e2e/catalog/run.sh condget,offline
```

`condget` checks that a page is fetched with one request (no HEAD), that a page opened again shows its saved
copy at once while a background process gets "304 Not Modified", and that a changed page is fetched again.
`offline` opens a page online and checks that a copy was saved; the server then grows the feed by a book and
answers slowly, so the scenario can see the copy shown at once and then redrawn in place after one request.
With Wi-Fi simulated off, the copy opens without a Wi-Fi prompt or a request and the title ends in
**(Offline)** (`offline.png` with `HARNESS_SHOTS_OUT`), while a catalog never opened asks for Wi-Fi and opens
once connected. With **Show saved pages first** off and the server answering 503, the copy stands in; the
menu toggle that turns copies off removes them and keeps none afterwards. Both scenarios clear the copies and
the in-memory page cache first, since earlier scenarios may have left validators for the same address. The
mock server's `/__cond/reset`, `/bump`, `/grow`, `/down`, `/up` and `/slow` control `/opds/cond` and
`/opds/lmonly`; `/__cond` returns its request counts.

### Many books at once

```bash
HARNESS_KEEP=1 tools/e2e/catalog/run.sh batch
```

`batch` opens the series feed of the mock library in Grid View and checks that its menu offers **Download all
books…** and **Select books…**. Selecting puts an empty box on each book's cover and changes the title. A tap on
one book and a long-press on another tick their boxes (in List View too) instead of opening the book details.
**Download selected (2)…** shows the confirmation. **Download** then fetches the two real EPUBs in subprocesses
with Trapper's progress message, which ends the selection. The scenario checks the summary, that only those two
files were written and no `.part` file is left, and that both get the ✓ mark. **Download all books…** then leaves
the two out, and **Add to Downloads** queues the rest. Shots: `batch_select`, `batch_select_list` and
`batch_confirm`.

### Pinned feeds

```bash
tools/e2e/catalog/run.sh pins
```

`pins` adds a catalog on `localhost` (its own origin, unlike Mock Library on `127.0.0.1`) with a username,
a password and a custom header. Inside it, a long-press on **Echo request headers** and the page menu's
**Pin to catalog list** on **Series and authors** pin both feeds under their own names, without credentials of
their own. The list of catalogs then shows them between Downloads and the catalogs, with the catalog's name.
Tapping the echo pin shows that it was fetched with the catalog's `Authorization` and custom header, and Back
returns to the list of catalogs. A pin's long-press moves and renames it, and the scenario checks the order
saved in the settings and **Settings → Catalogs → Pinned feeds**. Deleting the catalog keeps both pins, marked
**Catalog removed**: a tap unpins one, the long-press **Unpin** the other. Shots: `pins_dialog`, `pins_root`,
`pins_actions` and `pins_removed`.

### Search all catalogs

```bash
tools/e2e/catalog/run.sh federated
```

`federated` replaces the catalogs with seven for the duration: one whose start page offers an OpenSearch
description (`/opds/searchable`), the OPDS 2 catalog, one whose address has `%s` in it, one without a search,
one that refuses access (403), one that fails (500), and one left out of Search all catalogs. **Search all
catalogs…** in the menu of the catalog list asks for the terms ("Searches 6 catalogs.") and lists one entry per
catalog with what it found: `Atom OSD 10`, `Address search 10`, `OPDS 2 0`, `no search`, `sign-in failed` and
`failed`, in that order. The search found on a start page is kept with its catalog (`search_template`, or
`false` for none). Tapping an entry opens the catalog's results with its address as the root, and Back comes to
the list, then to the catalogs. Entries with nothing to open say why. A second search reads no start page or
OpenSearch description again (counted in `GET /__cond`), and a catalog with more than 50 results is read again
in full when tapped (60 books). Shot: `federated_results`.

### Authentication discovery

```bash
EMULATE_READER_W=600 EMULATE_READER_H=800 tools/e2e/catalog/run.sh authentication,catalogloading,customheaders
```

`authentication` uses intercepted public-document fixtures and real subprocesses to verify the
scrollable 401 information viewer, Basic labels, unsupported OAuth explanations, explicit linked
discovery without hiding public entries, unchanged navigation and cancellation/child reaping.
The linked request must use the chain/hostname-verified TLS factory and omit credentials.
No login or token endpoint is contacted. The real TLS verification mechanism remains covered by
the existing TLS/OTA contracts; this fixture does not simulate a real remote certificate handshake.

### Streaming resume

```bash
EMULATE_READER_W=600 EMULATE_READER_H=800 tools/e2e/catalog/run.sh streamsync,streamloading,streamahead,streamresume,customheaders
```

`streamresume` uses actual KOReader image decoding, painting, book/download dialogs and settings storage
with locally intercepted fixture images. It checks feed identity, one-based PSE/local positions,
zero-based requests, no initial page-1 request, local rewinds, explicit feed resume, validated page
selection, persistence, and unchanged progress after HTTP/decode failures. `customheaders` verifies that
the recognized Kavita stream fetches only its resumed image through the read-only reader endpoint while
retaining scoped headers. These two fixture scenarios execute intercepted requests in-process so their
capture assertions remain visible to the driver; they still use actual KOReader widgets and codecs.
`streamresume` also parses a relative Kavita link through real luxl and verifies that its zero-based
feed cursor becomes the same one-based page in the Resume label, default action and explicit action.
No real account's progress is written.

`streamloading` uses real subprocesses and a loopback image delayed by 1.2 seconds. With the synchronous
implementation at `b900296`, the UI pulse stalled for **1,228 ms**. Worker runs measured **79-89 ms** for
initial loading, page turns and a separately delayed provider lookup, against the same **350 ms** limit.
This measures emulator timer responsiveness, not physical e-reader latency or faster server responses.
It checks key/pan cancellation, external loading-widget dismissal, suspend, watchdog timeout, replacement,
close, initial suspend and fork failure. Previous images/progress survive cancellation; stale results do
not replace the requested page. All child processes must be collected without temporary image files.
The background-worker checks also verify that a nonmodal progress job does not trap viewer input,
can run alongside a page turn, and can be cancelled without closing the reader.

`streamsync` exercises the default-off catalog checkbox and its confirmation, actual forked workers,
provider serialization, painted-page writes, conflict choices, failed-image adoption, API-unavailable
local reading, persisted pending state, reopening and nonmodal-write suspension/reaping. The transport
intercepts only a dedicated fixture namespace; its progress state is shared through a file in the
validated harness temporary directory. **All progress writes are fake**, never sent to real accounts.
It also captures `stream_sync_opt_in.png` and `stream_sync_conflict.png`.

`streamahead` checks **Pages loaded ahead** with real forked workers against the loopback server, which counts
every page request (`/__cond`). A Komga OPDS 1.2 stream shows its first page and then loads exactly the next two,
one at a time; turning to a page loaded ahead paints it without starting a worker or a request, and only the
painted page becomes the saved position. Jumping ahead loads from the new page only, skipping those between. A
page delayed by the server and turned to while still loading is adopted: it shows once, from one request. A
DiViNa book from the OPDS 2.0 feed fetches its manifest once, opens a viewer with the manifest's six images
(skipping its text entry, with relative and absolute page links) and loads ahead the same way. With **Off**, and
for another PSE server until **Load pages ahead on other servers** is on, only the page shown is requested.
Every worker must be reaped without temporary image files, and the settings are restored.

Provider specs verify Kavita's current and v0.8.8 cursor/parent-ID contracts and Komga's OPDS 1.2 image
route with page-based REST progress. They cover final-page completion, rewinds, preflight conflicts,
post-write confirmation, uncertain-write recovery, count/identity changes, malformed credentials and
nonredirecting source-scoped requests. Coordinator specs cover coalescing, older acknowledgements,
authentication-context changes and cancellation. These do not claim server-side compare-and-swap.

The ImageViewer initialization/painting hooks were checked against KOReader v2025.10 source; native runs
use the installed emulator. PSE conventions are from the
[v1.2 specification](https://github.com/anansi-project/opds-pse/blob/master/v1.2.md).
Kavita's image-read side effect and reader API were verified in
[OPDSController](https://github.com/Kareadita/Kavita/blob/a9cdf1cad9ae14f88a295c3a6fc7993f9823d59d/Kavita.Server/Controllers/OPDSController.cs#L679)
and [ReaderController](https://github.com/Kareadita/Kavita/blob/a9cdf1cad9ae14f88a295c3a6fc7993f9823d59d/Kavita.Server/Controllers/ReaderController.cs#L91),
and the read-only endpoint also exists in v0.8.8. In the inspected current source, `saveProgress=false`
does not reliably suppress the OPDS endpoint's write, so this is not used as an opt-out.
Kavita's feed cursor comes directly from `chapter.PagesRead` in
[OpdsService](https://github.com/Kareadita/Kavita/blob/a9cdf1cad9ae14f88a295c3a6fc7993f9823d59d/Kavita.Services/OpdsService.cs#L1277);
unlike standard PSE positions, it is zero-based until completion uses the page count.

### Importing the catalogs of KOReader's OPDS plugin

The `stockimport` scenario writes a `settings/opds.lua` into the throwaway `KO_HOME` (and removes it again): one
catalog OPDS Plus has under another name and one it does not, with a login. It checks that opening the catalog
offers the import once, that **Not now** is remembered, that the preview lists only the new catalog, that **Add**
copies its login and sync choice without duplicating the known one, that the result is saved, and that the file of
KOReader's plugin is left as it was.

### Translations

```bash
HARNESS_LANGUAGE=fr tools/e2e/catalog/run.sh translations
```

The explicit `translations` scenario starts KOReader in French (`HARNESS_LANGUAGE` is the name of a folder of
KOReader's `l10n`; `reader_seed.lua` writes it to the settings) after `run.sh` has compiled the catalogues with
`scripts/l10n.py compile`. It checks that the plugin list shows the translated description from `_meta.lua`, that
the menu, the cover size setting, a placeholder and a plural form are in French, and that KOReader's own texts are
untouched. It fails in any other language. The same scenario for another translation needs its expected texts in
`driver.lua`.

### Screenshots

The `nontouch` scenario checks unfocused grid rows against a repaint with the underline disabled.
It does not require author text to overflow into those rows: that depends on screen size and font metrics.
Both 600x800 and default-size runs check for actual erased pixels rather than treating a naturally blank
underline area as clipping.

```bash
.tools/venv/bin/pip install pillow   # once; .tools/venv comes from scripts/setup_test_env.sh
tools/e2e/catalog/screenshots.sh     # rewrites .github/screenshots/*.png
```

The pictures show a mock catalog of public-domain classics (`showcase.py`), served as OPDS 1 and as OPDS 2.0,
whose covers `make_covers.py` draws, so no real cover art or server ends up in the repository. They are shown on
the wiki's Gallery page (`docs/wiki/Gallery.md`), and the first two also in the README. The `shots`
scenario takes them on a 600×800 screen without the emulator's keyboard shortcuts, and `frame.py` puts them in
a 730×958 e-reader frame. Both showcase catalogs have a search (an OpenSearch template and an OPDS 2.0
`{?query}` link) for the **Search all catalogs** picture. The marked books are recorded in the library ledger
with stub files instead of being downloaded, and the offline picture fakes Wi-Fi off and reads the copies the
earlier pictures saved.

## ota

```bash
tools/e2e/ota/run.sh              # update, rollback and restart against the mock GitHub
tools/e2e/ota/run.sh --portable   # the same, with KOReader laid out as on a Kindle or a Kobo
OTA_E2E_KEEP=1 tools/e2e/ota/run.sh
tools/e2e/ota/real_dryrun.sh      # against the real latest release
```

The updater moves and deletes plugin directories, so these kits install the built release archive as a plain
copy; the repository is never linked into their `KO_HOME`.

`--portable` turns `KO_HOME` into a KOReader folder of its own (links to the files of `$KOREADER_DIR`, with a
real `plugins` folder holding the copy) and starts KOReader from it without `KO_HOME`, as e-readers do. Its
data dir is then `.` and the plugin gets the relative path `plugins/opds_plus.koplugin`; the driver checks both
before the usual phases. Before the fix for issue #142 the update phase stopped there with
`BAD_INSTALL_PATH`.

The mock run also exercises formatted release notes with the native Markdown viewer and the compatibility
path (native Markdown support disabled for the test). It extracts actual rendered text, checks the end of long
notes, sends page/D-pad/Back key events, and verifies all three update actions. Injected rendering failures
must offer the complete original text, not an empty viewer. The request log must contain no note-image or
link requests. `OTA_E2E_KEEP=1` keeps native, compatibility and plain-text screenshots in the printed work dir.
For the small-screen check:

```bash
EMULATE_READER_W=600 EMULATE_READER_H=800 EMULATE_READER_DPI=167 tools/e2e/ota/run.sh
```

The compatibility path is run on the installed emulator; its production APIs are also checked against
v2025.10 source. This does not claim a physical-device run or an entire v2025.10 binary/runtime test.

For update-check responsiveness, the kit injects a 400 ms connectivity probe and a 600 ms release request.
Both automatic and manual entry points must return within 350 ms, a 20 ms UI timer must keep ticking
without a gap above 350 ms, and recorded process IDs must place both operations in children. Small-screen
runs measured 56–79 ms maximum timer gaps. These are emulator results, not e-reader latency claims.
The kit also checks duplicate suppression, parent-side settings, key and pan replay on automatic cancellation,
offline no-wake behavior, cancellation by the plugin's suspend hook and collection of every owned worker.
It never sends a real device/host suspend event. A retained run includes `update_checking.png`.

## opds

```bash
tools/e2e/opds/live.sh
OPDS_LIVE_KOMGA=user:password tools/e2e/opds/live.sh
OPDS_LIVE_CWA_URL=http://localhost:8083/opds OPDS_LIVE_CWA=user:password tools/e2e/opds/live.sh
```

Opens each catalog, follows a few folders and runs a search, at most one request per second. Logins are only
read from the environment, and the run fails if one shows up in KOReader's log.
