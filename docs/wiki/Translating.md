# Translating OPDS Plus

OPDS Plus follows the language KOReader is set to (**Settings → Language**). When it has a translation for that
language it speaks it; when it has not, it shows English. You do not need to be a programmer to add one: a
translation is a text file, and fixing a word takes a few clicks on GitHub.

## Languages

| Language | Code | Translated by |
| --- | --- | --- |
| French | `fr` | [@xma](https://github.com/xma) |

The code is the name of the language's folder in [KOReader's `l10n` folder](https://github.com/koreader/koreader/tree/master/l10n),
such as `de`, `it_IT`, `pt_BR` or `zh_CN`. Every language KOReader has is welcome. If a language has regional
variants, a translation for the base language (`pt`) is used for the variants (`pt_BR`, `pt_PT`) that have none of
their own.

[The translation progress](https://github.com/greywolf1499/opds_plus.koplugin/actions/workflows/ci.yml) of each
language is on the summary of the latest run of the **Translations** job.

## Fix or improve a translation

1. Open the language's file on GitHub, such as
   [`l10n/fr/LC_MESSAGES/koreader.po`](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/l10n/fr/LC_MESSAGES/koreader.po).
2. Click the pencil to edit it (GitHub makes your own copy of the project) and change the text after the `msgstr`
   of the line you want to improve.
3. Describe what you changed and propose it as a pull request.

A wrong or awkward translation can also be reported as an
[issue](https://github.com/greywolf1499/opds_plus.koplugin/issues/new?template=translation.md).

## Add a language

You need a text editor, or a translation editor such as [Poedit](https://poedit.net/) or
[Lokalize](https://apps.kde.org/lokalize/), and [Python 3](https://www.python.org/) and
[GNU gettext](https://www.gnu.org/software/gettext/) to check and try your work.

1. [Fork](https://github.com/greywolf1499/opds_plus.koplugin/fork) the project and clone your fork.
2. Start the language, with the code KOReader uses for it:

   ```sh
   python3 scripts/l10n.py new de
   ```

   This creates `l10n/de/LC_MESSAGES/koreader.po` from the template `l10n/opds_plus.pot`. Check its header: it
   needs a `Plural-Forms` line for your language (the
   [GNU gettext manual](https://www.gnu.org/software/gettext/manual/html_node/Plural-forms.html) lists them), and
   your name in `Last-Translator`.
3. Translate it: fill in each `msgstr` (see below for what to keep as it is).
4. Check it:

   ```sh
   python3 scripts/l10n.py check
   ```

   It reports a missing `Plural-Forms` line, a wrong header, a placeholder that is missing or changed, and a
   line break that is not where it is in the English text.
5. Try it in KOReader. `python3 scripts/l10n.py compile` builds `l10n/de/LC_MESSAGES/koreader.mo` (git does not
   track it). Copy the `l10n` folder of your clone into the plugin's folder on the device, set KOReader to your
   language and restart it.
6. Open a pull request titled `feat(l10n): add the German translation`. A partial translation is welcome: texts
   that are not translated yet are shown in English.

## What to keep as it is

- **`%1`, `%2`**: where OPDS Plus puts a number, a name or a file. Keep them all, and move them where your
  language needs them (`%2 sur %1` is fine).
- **`{Author}`, `{Series}`, `[ ]`**: the names and brackets of the
  [download subfolder templates](Views-and-Features#download-subfolders). They are the same in every language.
- **Line breaks** (`\n`) at the start and the end of a text, and between paragraphs.
- **Names**: OPDS Plus, OPDS, KOReader, Calibre-Web, Kavita, Komga, Kobo, KEPUB, EPUB.

A text with two forms, such as `1 book` and `%1 books`, has one `msgstr[n]` for each form your language has
(`nplurals` in the header). Some languages need more than two.

Lines that start with `#. translators:` are notes from the developers about where a text is shown.

## Making a good translation

- **Use KOReader's words.** Look at how KOReader is translated into your language for words such as *settings*,
  *download* or *cancel*, so that the two feel like one program.
- **Keep it short.** An e-reader screen is small, and a button has room for a few words.
- **Be consistent.** Use one word for one thing throughout: *catalog*, *feed*, *stream*, *sync*.
- **Translate meaning.** A word-for-word translation of English is often not what a person would write.

## When the plugin changes

New and changed texts reach the translations before a release: the template is brought up to date, and each
language is merged with it:

```sh
python3 scripts/l10n.py extract
python3 scripts/l10n.py update
```

A text that changed a little is marked `#, fuzzy` with a guess at its translation. Check it, correct it, and
delete the `#, fuzzy` line. A fuzzy text is not used until then, and is shown in English.

`python3 scripts/l10n.py stats` shows how much of each language is translated.

## How it works

The plugin ships `l10n/<code>/LC_MESSAGES/koreader.mo` files, which the release build compiles from the `.po`
files (they are not kept in git). When it starts, it reads the file for the language KOReader is in, on top of
KOReader's own translations. Developers: see
[CONTRIBUTING.md](https://github.com/greywolf1499/opds_plus.koplugin/blob/main/CONTRIBUTING.md#translations) for how
to write texts that can be translated.

Translators are credited in the changelog of the release that has their language, and in the header of the file.
