# Translations

One folder per language, named as KOReader names it (`fr`, `it_IT`, `pt_BR`):

```
l10n/opds_plus.pot                   the template: every text of the plugin (written by scripts/l10n.py extract)
l10n/<code>/LC_MESSAGES/koreader.po  the translation to that language
```

The `.mo` files KOReader reads are built from the `.po` files by the release build and are not kept in git.

- To translate, fix or add a language: the [Translating](https://github.com/greywolf1499/opds_plus.koplugin/wiki/Translating) guide.
- To write texts that can be translated, and the `scripts/l10n.py` commands: [CONTRIBUTING.md](../CONTRIBUTING.md#translations).

Do not edit `opds_plus.pot` by hand.
