"""Tests for scripts/l10n.py: python3 -m unittest discover -s scripts"""

import gettext
import io
import shutil
import tempfile
import unittest
from pathlib import Path

import build_release
import l10n
from l10n import L10nError, parse_po

HEADER = (
    'msgid ""\n'
    'msgstr ""\n'
    '"Language: fr\\n"\n'
    '"Content-Type: text/plain; charset=UTF-8\\n"\n'
    '"Plural-Forms: nplurals=2; plural=(n > 1);\\n"\n'
)


def catalogue(body, header=HEADER):
    return parse_po(header + "\n" + body)


class QuoteTest(unittest.TestCase):
    def test_multiline_is_written_as_continuation_lines(self):
        self.assertEqual(l10n.quote("a\nb"), '""\n"a\\n"\n"b"')

    def test_reads_what_it_writes(self):
        for text in ["a\nb", "\nstarts", "ends\n", "a\n\nb", 'x "y"\nz', "tab\there", "back\\slash", "é — ü"]:
            entries = parse_po(f'msgid ""\nmsgstr ""\n\nmsgid {l10n.quote(text)}\nmsgstr {l10n.quote(text)}\n')
            self.assertEqual(entries[1].msgid, text)
            self.assertEqual(entries[1].msgstr, [text])

    def test_octal_and_hex_escapes(self):
        self.assertEqual(l10n.unquote('"\\101\\x42"'), "AB")

    def test_not_a_string(self):
        with self.assertRaises(L10nError):
            l10n.unquote("nope")


class ParseTest(unittest.TestCase):
    def test_reads_plural_context_flags_and_comments(self):
        entries = catalogue(
            "#. translators: a hint\n"
            "#: ui/a.lua ui/b.lua\n"
            "#, fuzzy\n"
            'msgctxt "menu"\n'
            'msgid "Open"\n'
            'msgstr "Ouvrir"\n'
            "\n"
            'msgid "%1 book"\n'
            'msgid_plural "%1 books"\n'
            'msgstr[0] "%1 livre"\n'
            'msgstr[1] "%1 livres"\n'
        )
        header, single, plural = entries
        self.assertTrue(header.is_header)
        self.assertEqual((single.msgctxt, single.msgid, single.msgstr), ("menu", "Open", ["Ouvrir"]))
        self.assertTrue(single.fuzzy)
        self.assertEqual(single.comments, ["translators: a hint"])
        self.assertEqual(single.references, ["ui/a.lua", "ui/b.lua"])
        self.assertEqual((plural.msgid_plural, plural.msgstr), ("%1 books", ["%1 livre", "%1 livres"]))

    def test_obsolete_entries_are_left_out(self):
        self.assertEqual(len(catalogue('#~ msgid "Gone"\n#~ msgstr "Parti"\n')), 1)

    def test_a_msgstr_without_its_msgid_is_an_error_not_a_lost_translation(self):
        with self.assertRaisesRegex(L10nError, r"koreader\.po:\d+: msgstr without a msgid"):
            parse_po(HEADER + '\n#: x.lua\nmsgstr "Orpheline"\n', "koreader.po")

    def test_two_msgstr_in_one_entry_is_an_error(self):
        with self.assertRaisesRegex(L10nError, "appears twice"):
            parse_po(HEADER + '\nmsgid "A"\nmsgstr "a"\nmsgstr "b"\n')


class TemplateTest(unittest.TestCase):
    def test_written_the_same_way_every_time_and_sorted(self):
        entries = [
            l10n.Entry("b", references=["z.lua", "a.lua"]),
            l10n.Entry("a", msgid_plural="as", msgstr=["", ""], comments=["translators: x"]),
        ]
        text = l10n.render_pot(sorted(entries, key=lambda entry: entry.key))
        self.assertEqual(text, l10n.render_pot(sorted(reversed(entries), key=lambda entry: entry.key)))
        self.assertLess(text.index('msgid "a"'), text.index('msgid "b"'))
        self.assertNotIn("POT-Creation-Date", text)

    def test_reading_the_template_gives_the_entries_back(self):
        entries = [l10n.Entry("Open", msgctxt="menu", references=["a.lua"]), l10n.Entry("x\ny")]
        parsed = parse_po(l10n.render_pot(entries))[1:]
        self.assertEqual([(entry.msgctxt, entry.msgid) for entry in parsed], [("menu", "Open"), (None, "x\ny")])


class CompileTest(unittest.TestCase):
    def translations(self, body):
        return gettext.GNUTranslations(io.BytesIO(l10n.compile_entries(catalogue(body))))

    def test_translates_what_python_reads_back(self):
        t = self.translations('msgid "Open"\nmsgstr "Ouvrir"\n')
        self.assertEqual(t.gettext("Open"), "Ouvrir")
        self.assertEqual(t.gettext("Close"), "Close")

    def test_plural_forms_follow_the_rule_of_the_header(self):
        t = self.translations(
            'msgid "%1 book"\nmsgid_plural "%1 books"\nmsgstr[0] "%1 livre"\nmsgstr[1] "%1 livres"\n'
        )
        self.assertEqual([t.ngettext("%1 book", "%1 books", n) for n in (0, 1, 2)], ["%1 livre", "%1 livre", "%1 livres"])

    def test_context(self):
        t = self.translations('msgctxt "menu"\nmsgid "Open"\nmsgstr "Ouvrir"\n')
        self.assertEqual(t.pgettext("menu", "Open"), "Ouvrir")
        self.assertEqual(t.gettext("Open"), "Open")

    def test_text_that_is_not_ascii(self):
        self.assertEqual(self.translations('msgid "Ok"\nmsgstr "Très bien — ça marche"\n').gettext("Ok"), "Très bien — ça marche")

    def test_fuzzy_and_untranslated_are_left_out(self):
        t = self.translations(
            '#, fuzzy\nmsgid "A"\nmsgstr "guess"\n\nmsgid "B"\nmsgstr ""\n\nmsgid "C"\nmsgid_plural "Cs"\n'
            'msgstr[0] "c"\nmsgstr[1] ""\n'
        )
        self.assertEqual([t.gettext(text) for text in ("A", "B", "C")], ["A", "B", "C"])

    def test_header_comes_with_the_catalogue(self):
        info = self.translations("")._info
        self.assertEqual(info["language"], "fr")
        self.assertIn("nplurals=2", info["plural-forms"])

    def test_a_catalogue_without_plural_forms_is_refused_because_koreader_fails_on_it(self):
        entries = parse_po('msgid ""\nmsgstr ""\n"Content-Type: text/plain; charset=UTF-8\\n"\n')
        with self.assertRaisesRegex(L10nError, "Plural-Forms"):
            l10n.compile_entries(entries)

    def test_a_catalogue_that_is_not_utf8_is_refused(self):
        header = HEADER.replace("UTF-8", "ISO-8859-1")
        with self.assertRaisesRegex(L10nError, "UTF-8"):
            l10n.compile_entries(parse_po(header))

    def test_matches_what_msgfmt_builds(self):
        msgfmt = shutil.which("msgfmt")
        if not msgfmt:
            self.skipTest("msgfmt is not installed")
        import subprocess

        with tempfile.TemporaryDirectory(prefix="opds_plus_test_") as tmp:
            po = Path(tmp, "x.po")
            po.write_text(
                HEADER + '\nmsgctxt "m"\nmsgid "Open"\nmsgstr "Ouvrir"\n\nmsgid "%1 b"\nmsgid_plural "%1 bs"\n'
                'msgstr[0] "%1 l"\nmsgstr[1] "%1 ls"\n',
                encoding="utf-8",
            )
            subprocess.run([msgfmt, "-o", str(Path(tmp, "x.mo")), str(po)], check=True)
            ours = gettext.GNUTranslations(io.BytesIO(l10n.compile_po(po)))._catalog
            with open(Path(tmp, "x.mo"), "rb") as handle:
                theirs = gettext.GNUTranslations(handle)._catalog
            self.assertEqual(ours, theirs)


class CheckTest(unittest.TestCase):
    def problems(self, body, header=HEADER, language="fr"):
        return l10n.check_catalogue(language, parse_po(header + "\n" + body))[0]

    def test_a_sound_catalogue_has_no_problems(self):
        self.assertEqual(
            self.problems(
                'msgid "Copy of %1"\nmsgstr "Copie de %1"\n\nmsgid "%1 b"\nmsgid_plural "%1 bs"\n'
                'msgstr[0] "Un livre"\nmsgstr[1] "%1 livres"\n'
            ),
            [],
        )

    def test_placeholders_must_match_the_source(self):
        self.assertTrue(any("%1" in p for p in self.problems('msgid "Copy of %1"\nmsgstr "Copie de"\n')))
        self.assertTrue(any("%2" in p for p in self.problems('msgid "Copy of %1"\nmsgstr "Copie de %2"\n')))

    def test_reordered_placeholders_are_fine(self):
        self.assertEqual(self.problems('msgid "%1 of %2"\nmsgstr "%2 sur %1"\n'), [])

    def test_the_names_of_a_folder_template_must_stay_as_they_are(self):
        source = "Try {Author}/[{Series}]"
        self.assertEqual(self.problems(f'msgid "{source}"\nmsgstr "Essayez {{Author}}/[{{Series}}]"\n'), [])
        self.assertTrue(self.problems(f'msgid "{source}"\nmsgstr "Essayez {{Auteur}}/[{{Série}}]"\n'))

    def test_a_plural_needs_every_form_the_header_names(self):
        self.assertTrue(
            self.problems('msgid "a"\nmsgid_plural "as"\nmsgstr[0] "x"\n'),
        )

    def test_line_breaks_at_the_edges_must_match_the_source(self):
        self.assertTrue(self.problems('msgid "Title\\n"\nmsgstr "Titre"\n'))

    def test_header_must_have_plural_forms_the_language_and_utf8(self):
        no_plural = 'msgid ""\nmsgstr ""\n"Language: fr\\n"\n"Content-Type: text/plain; charset=UTF-8\\n"\n'
        self.assertTrue(any("Plural-Forms" in p for p in self.problems("", no_plural)))
        self.assertTrue(any("Language" in p for p in self.problems("", HEADER, language="it")))
        self.assertTrue(any("UTF-8" in p for p in self.problems("", HEADER.replace("UTF-8", "ASCII"))))

    def test_a_string_twice_is_reported(self):
        self.assertTrue(any("twice" in p for p in self.problems('msgid "A"\nmsgstr "a"\n\nmsgid "A"\nmsgstr "b"\n')))

    def test_counts(self):
        counts = l10n.check_catalogue(
            "fr", parse_po(HEADER + '\nmsgid "A"\nmsgstr "a"\n\n#, fuzzy\nmsgid "B"\nmsgstr "b"\n\nmsgid "C"\nmsgstr ""\n')
        )[1]
        self.assertEqual(counts, {"total": 3, "translated": 1, "fuzzy": 1, "untranslated": 1})


class TreeTest(unittest.TestCase):
    """Tools that read the repository, pointed at a small tree of their own."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="opds_plus_test_")
        self.root = Path(self.tmp.name)
        self.saved = (l10n.ROOT, l10n.L10N, l10n.POT, build_release.SHIPPED)
        l10n.ROOT, l10n.L10N = self.root, self.root / "l10n"
        l10n.POT = l10n.L10N / "opds_plus.pot"
        build_release.SHIPPED = ("core",)

    def tearDown(self):
        l10n.ROOT, l10n.L10N, l10n.POT, build_release.SHIPPED = self.saved
        self.tmp.cleanup()

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def test_extracts_every_kind_of_call_and_long_strings(self):
        if not shutil.which("xgettext"):
            self.skipTest("xgettext is not installed")
        self.write(
            "core/a.lua",
            'local _ = require("gettext")\n'
            'local x = _("Plain")\n'
            'local y = N_("%1 book", "%1 books", 2)\n'
            'local z = C_("menu", "Open")\n'
            'local w = NC_("menu", "%1 door", "%1 doors", 2)\n'
            "-- translators: the hint\n"
            'local v = _("Hinted")\n'
            "local u = _([[A long\nstring]])\n"
            'local not_translated = print("Nope")\n',
        )
        entries = {entry.key: entry for entry in parse_po(l10n.extract())[1:]}
        self.assertEqual(
            sorted(entries),
            [("", "%1 book"), ("", "A long\nstring"), ("", "Hinted"), ("", "Plain"), ("menu", "%1 door"), ("menu", "Open")],
        )
        self.assertEqual(entries[("", "%1 book")].msgid_plural, "%1 books")
        self.assertEqual(entries[("menu", "%1 door")].msgid_plural, "%1 doors")
        self.assertEqual(entries[("", "Hinted")].comments, ["translators: the hint"])
        self.assertEqual(l10n.extract(), l10n.extract())

    def ship(self, body):
        self.write("l10n/opds_plus.pot", l10n.render_pot([]))
        self.write("l10n/fr/LC_MESSAGES/koreader.po", HEADER + "\n" + body)

    def test_the_release_holds_the_compiled_catalogue_of_each_language(self):
        self.ship('msgid "Open"\nmsgstr "Ouvrir"\n')
        compiled = l10n.compiled_catalogues()
        self.assertEqual(list(compiled), ["l10n/fr/LC_MESSAGES/koreader.mo"])
        self.assertEqual(gettext.GNUTranslations(io.BytesIO(compiled["l10n/fr/LC_MESSAGES/koreader.mo"])).gettext("Open"), "Ouvrir")

    def test_the_release_is_refused_a_catalogue_that_is_not_sound(self):
        self.ship('msgid "Copy of %1"\nmsgstr "Copie de"\n')
        with self.assertRaisesRegex(L10nError, "not fit to ship"):
            l10n.compiled_catalogues()

    def test_the_release_without_translations_is_still_a_release(self):
        self.write("l10n/opds_plus.pot", l10n.render_pot([]))
        self.assertEqual(l10n.compiled_catalogues(), {})


if __name__ == "__main__":
    unittest.main()
