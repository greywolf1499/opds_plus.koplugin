# Known Limitations

- **Covers** show only when the catalog provides image URLs; some feeds have none.
- **Large catalogs** may take time to load initially, and Grid View performance varies with the device.
- **Authentication**: OPDS Plus recognizes authentication documents and explains the available methods without
  sending credentials to advertised login endpoints. Existing Basic and custom-header access remains supported.
  OAuth login is not implemented; see [authentication discovery](OPDS-2.0#authentication-discovery).
- **Page streaming**: local/PSE resume and
  [opt-in Kavita/Komga page-stream synchronization](Kavita#two-way-streaming-progress) are supported. Downloaded
  books are not synchronized, and the server APIs cannot guarantee atomic conflict detection.
- **`SERIES:` lines**: the `SERIES:` line that Calibre and Calibre-Web add to descriptions is left out only when its
  name and number match the book's series field; otherwise it stays in the description, next to the Series row.
  See [Book details and downloads](Views-and-Features#book-details-and-downloads).
- **Release notes** of an update are formatted from 1.6.0 on. If formatting fails they are shown as plain Markdown
  text; see [Formatted release notes](Updating#formatted-release-notes).

For what to do when something goes wrong, see [Troubleshooting](Troubleshooting). To report a problem or ask for a
feature, open an [issue](https://github.com/greywolf1499/opds_plus.koplugin/issues).
