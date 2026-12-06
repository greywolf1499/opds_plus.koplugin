# Komga

Komga serves both an OPDS 1 and an OPDS 2.0 catalog. OPDS Plus reads either; the OPDS 2.0 one has shelves,
facets and richer book details.

## Add the catalog

| Field | OPDS 2.0 (recommended) | OPDS 1 |
| --- | --- | --- |
| Catalog URL | `https://<server>/opds/v2/catalog` | `https://<server>/opds/v1.2/catalog` |
| Username and password | your Komga login | your Komga login |

## What you get with OPDS 2.0

- Komga's start page sections, such as "Keep reading" and "On deck", open as folders. Sections without a link
  of their own open as shelves with their book count.
- Search is in the menu at the top left. Komga sends search results in groups; OPDS Plus lists them straight
  away.
- Books show their series, number, authors, publisher, publication date and language when Komga gives them.

See [OPDS 2.0](OPDS-2.0) for everything that works with OPDS 2.0 catalogs.

## Streaming comics from the OPDS 2.0 catalog

From 1.7.0, a comic in Komga's OPDS 2.0 catalog can be streamed page by page, as in its OPDS 1.2 catalog: its
details show **Stream (N pages)**. Komga links each comic's DiViNa manifest (`application/divina+json`); OPDS
Plus fetches it first (**Loading page list...**), with your Komga login sent only to Komga's server, and then
shows the images of its reading order one at a time. Pages are [loaded ahead](Kavita#pages-loaded-ahead) and
the position is saved on the device as for other streams; with
[Sync streaming progress](Kavita#two-way-streaming-progress), it is synchronized with Komga too.

A book whose manifest can't be loaded shows **Could not load this book's page list.** and opens nothing. A page in
a format KOReader can't show, such as AVIF or JPEG XL, is fetched as the JPEG Komga converts it to.

Komga also gives PDF books, and EPUB books made of page images, a DiViNa manifest, so they can be streamed the
same way; their position is kept on the device only, even with **Sync streaming progress**. Other EPUB books have
a different manifest (`application/webpub+json`) and are downloaded, not streamed.

## Notes

If Komga's OPDS 1 feed offers a book as a page stream, the stream buttons described on the [Kavita](Kavita)
page show for it too.

From 1.6.0, standard PSE `lastRead` and local saved positions are used for the default stream
action. Local rewinds, validated page selection and persistence are described in the
[streaming guide](Kavita#resume). There is also
[opt-in two-way progress](Kavita#two-way-streaming-progress) for Komga's OPDS 1.2 page streams and, from
1.7.0, its OPDS 2.0 DiViNa comics. Downloaded books are not synchronized.
Sending the final page marks the book complete; rewinding can mark it in progress again.
