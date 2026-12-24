![OPDS Plus Banner](.github/assets/hero_banner.png)

<div align="center">

![GitHub release (latest by date)](https://img.shields.io/github/v/release/greywolf1499/opds_plus.koplugin?style=for-the-badge&color=orange)
![GitHub all releases](https://img.shields.io/github/downloads/greywolf1499/opds_plus.koplugin/total?style=for-the-badge&color=yellow)
![GitHub](https://img.shields.io/github/license/greywolf1499/opds_plus.koplugin?style=for-the-badge&color=blue)
![Platform](https://img.shields.io/badge/Platform-KOReader-success?style=for-the-badge&logo=koreader)

</div>

# OPDS Plus - Enhanced OPDS Browser for KOReader

**Version:** 1.7.1

**OPDS Plus** is a feature-rich enhancement of KOReader's built-in OPDS catalog browser. It shows book covers in a list or a grid, reads OPDS 1 and OPDS 2.0 catalogs, downloads books straight to your e-reader and updates itself. Six public catalogs are ready to browse: Project Gutenberg, Standard Ebooks, ManyBooks, Internet Archive, textos.info (Spanish) and Gallica (French).

|                        **List View**                        |                        **Grid View**                        |
| :---------------------------------------------------------: | :---------------------------------------------------------: |
| ![List View with Covers](.github/screenshots/list_view.png) | ![Grid View with Covers](.github/screenshots/grid_view.png) |
|          *Classic list view with cover thumbnails*          |            *Immersive grid layout for browsing*             |

More screenshots are in the [Gallery](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Gallery).

## ✨ Highlights

- **OPDS 1 and OPDS 2.0**: reads Atom and JSON catalogs, such as Komga's, with nothing to set
- **Covers in List and Grid View**: adjustable cover sizes, grid layouts, borders and fonts
- **Book details**: authors, series and number, publisher, date, language and every format on offer
- **Downloads**: books already on the device are marked with a ✓; download a whole page or the books you tick, into subfolders such as `Author/Series/`
- **Offline copies**: catalog pages you open are kept, so they open at once and can be browsed with Wi-Fi off
- **Pinned feeds and Search All Catalogs**: one tap to a shelf or series, and one search across every catalog
- **Page streaming**: read Kavita and Komga comics page by page, with the next pages loaded ahead and optional two-way progress sync
- **Sync, gestures and keys**: sync actions for KOReader's gestures, and D-pad navigation on devices with hardware keys
- **Custom HTTP headers**: for catalogs behind Cloudflare Access (Zero Trust) or a similar gateway
- **Self-updating**: update from within KOReader and roll back if needed
- **Translated**: follows KOReader's language, now in French, with [more welcome](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Translating)

## 📥 Quick install

1. Download `opds_plus.koplugin.zip` from the [latest release](https://github.com/greywolf1499/opds_plus.koplugin/releases/latest).
2. Extract it into KOReader's `plugins` folder, so that `plugins/opds_plus.koplugin/` exists:

   | Device | `plugins` folder |
   | --- | --- |
   | Kindle, Kobo, PocketBook and similar | `koreader/plugins/` on the device's storage |
   | Android | `koreader/plugins/` on the internal storage |
   | Linux | `~/.config/koreader/plugins/` |
   | Windows | `%APPDATA%/koreader/plugins/` |
   | macOS | `~/Library/Application Support/koreader/plugins/` |

3. Restart KOReader, then open the File Browser's menu and choose **OPDS Plus Catalog**.

The [installation guide](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Installation) also covers installing from git and what to do if the plugin does not show up. From 1.4.0 on, OPDS Plus [updates itself](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Updating): **OPDS Plus Catalog → Settings → Updates → Check for updates**.

## 📋 Requirements

- KOReader v2025.10, minimum
- Network connectivity for browsing online catalogs

## 📖 Documentation

The [wiki](https://github.com/greywolf1499/opds_plus.koplugin/wiki) is the user guide:

- [Home](https://github.com/greywolf1499/opds_plus.koplugin/wiki): what is new, and where to start
- [Installation](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Installation): put the plugin on your device and find it in KOReader
- [Updating](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Updating): update from within KOReader, roll back, and what an update check sends
- [Views and Features](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Views-and-Features): views, book details, downloads, catalogs, search, offline copies, sync, streaming and custom headers
- [Settings](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Settings): every setting, with its default
- [Gallery](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Gallery): screenshots
- Servers: [Calibre-Web](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Calibre-Web), [Kavita](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Kavita), [Komga](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Komga) and [OPDS 2.0 catalogs](https://github.com/greywolf1499/opds_plus.koplugin/wiki/OPDS-2.0)
- [Troubleshooting](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Troubleshooting): what the messages mean and what to do
- [Known Limitations](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Known-Limitations)
- [Translating](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Translating): add a language or improve one

## 🤝 Contributing

Contributions are welcome:

- **Report bugs** or **suggest features** by opening an [issue](https://github.com/greywolf1499/opds_plus.koplugin/issues)
- **Translate**: fix a word or add a language, with no code: [Translating](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Translating)
- **Submit a pull request**: fork the repository, branch from `main`, make your change and describe it clearly
- **Improve the docs**: the wiki is generated from `docs/wiki/` in the repository, so documentation changes go there

Run `luacheck .` and `scripts/test.sh` before opening a pull request; both must pass. [CONTRIBUTING.md](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/CONTRIBUTING.md) explains the test setup and the rest of the workflow.

## 🔒 Privacy

OPDS Plus collects no analytics and sends nothing to its author. It talks only to the catalogs you add and, for the optional weekly update check, to GitHub. Catalog passwords, API keys and custom headers are saved as plain text on the device; [SECURITY.md](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/SECURITY.md) has the details and explains how to report a vulnerability.

## 🙏 Credits

- **Original OPDS Plugin**: KOReader development team
- **Enhancement Development**: greywolf1499
- **Translations**: French by [@xma](https://github.com/xma)
- Built upon the excellent [KOReader](https://github.com/koreader/koreader) e-reader software

## 📜 License

This plugin is released under the same license as KOReader: **GNU Affero General Public License v3.0 (AGPL-3.0)**

See the [LICENSE](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/LICENSE) file for details.

## 📞 Support

- **User Guide**: [OPDS Plus Wiki](https://github.com/greywolf1499/opds_plus.koplugin/wiki)
- **Issues & Bug Reports**: [GitHub Issues](https://github.com/greywolf1499/opds_plus.koplugin/issues)
- **KOReader Documentation**: [KOReader Wiki](https://github.com/koreader/koreader/wiki)
- **OPDS Specification**: [OPDS Spec](https://specs.opds.io/)

See [CHANGELOG.md](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/CHANGELOG.md) for the version history.

---

**Enjoy enhanced OPDS browsing with OPDS Plus! 📚✨**
