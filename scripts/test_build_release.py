"""Tests for scripts/build_release.py: python3 -m unittest discover -s scripts"""

import os
import tempfile
import unittest
import zipfile
from pathlib import Path

import build_release
from build_release import BuildError, check_tag, release_notes

CHANGELOG = """# Changelog

## [Unreleased]

## [1.5.0] - 2026-11-10

Intro line.

### Added
- **Thing**: it works.

## [1.4.0] - 2026-11-09

### Fixed
- Old fix.

## [1.0.0] - 2025-01-01

### Added
- First release.

[1.5.0]: https://example.org/releases/tag/v1.5.0
[1.0.0]: https://example.org/releases/tag/v1.0.0
"""


class ReleaseNotesTest(unittest.TestCase):
    def test_takes_the_entry_without_heading_or_next_entry(self):
        self.assertEqual(release_notes(CHANGELOG, "1.5.0"), "Intro line.\n\n### Added\n- **Thing**: it works.\n")

    def test_last_entry_drops_the_link_definitions(self):
        self.assertEqual(release_notes(CHANGELOG, "1.0.0"), "### Added\n- First release.\n")

    def test_version_is_matched_exactly(self):
        with self.assertRaisesRegex(BuildError, "no entry for 1.5"):
            release_notes(CHANGELOG, "1.5")

    def test_missing_entry_fails(self):
        with self.assertRaisesRegex(BuildError, "no entry for 9.9.9"):
            release_notes(CHANGELOG, "9.9.9")

    def test_empty_entry_fails(self):
        with self.assertRaisesRegex(BuildError, "entry for 2.0.0 is empty"):
            release_notes("## [2.0.0] - 2026-12-01\n\n## [1.0.0]\n- x\n", "2.0.0")


class CheckTagTest(unittest.TestCase):
    def test_newest_entry_must_be_the_version(self):
        check_tag("v1.5.0", "1.5.0", CHANGELOG)
        with self.assertRaisesRegex(BuildError, "newest CHANGELOG.md entry is 1.5.0, expected 1.6.0"):
            check_tag("v1.6.0", "1.6.0", CHANGELOG)

    def test_tag_must_match_version(self):
        with self.assertRaisesRegex(BuildError, "does not match VERSION"):
            check_tag("v1.4.0", "1.5.0", CHANGELOG)


class ArchiveTest(unittest.TestCase):
    """What goes into the zip besides the files git tracks: the compiled translations."""

    MO = "l10n/fr/LC_MESSAGES/koreader.mo"

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="opds_plus_test_")
        self.root = Path(self.tmp.name)
        self.saved = build_release.ROOT
        build_release.ROOT = self.root
        for name in build_release.REQUIRED:
            (self.root / name).write_text("return {}\n", encoding="utf-8")
        self.files = sorted(build_release.REQUIRED)
        self.archive = self.root / "plugin.zip"
        os.environ["SOURCE_DATE_EPOCH"] = "1700000000"

    def tearDown(self):
        build_release.ROOT = self.saved
        os.environ.pop("SOURCE_DATE_EPOCH", None)
        self.tmp.cleanup()

    def test_holds_the_compiled_catalogue_with_the_folders_to_it(self):
        build_release.write_archive(self.archive, self.files, {self.MO: b"mo bytes"})
        build_release.verify_archive(self.archive, self.files, {self.MO: b"mo bytes"})
        with zipfile.ZipFile(self.archive) as archive:
            names = archive.namelist()
            self.assertEqual(archive.read("opds_plus.koplugin/" + self.MO), b"mo bytes")
        self.assertIn("opds_plus.koplugin/l10n/fr/LC_MESSAGES/", names)

    def test_holds_no_source_catalogue_or_template(self):
        (self.root / "l10n").mkdir()
        (self.root / "l10n/opds_plus.pot").write_text("", encoding="utf-8")
        build_release.write_archive(self.archive, self.files, {self.MO: b"x"})
        with zipfile.ZipFile(self.archive) as archive:
            self.assertEqual([name for name in archive.namelist() if name.endswith((".po", ".pot"))], [])

    def test_is_the_same_bytes_every_time(self):
        build_release.write_archive(self.archive, self.files, {self.MO: b"mo"})
        first = self.archive.read_bytes()
        build_release.write_archive(self.archive, self.files, {self.MO: b"mo"})
        self.assertEqual(first, self.archive.read_bytes())

    def test_verification_notices_a_catalogue_that_is_not_the_one_compiled(self):
        build_release.write_archive(self.archive, self.files, {self.MO: b"one"})
        with self.assertRaisesRegex(BuildError, "differs from what was compiled"):
            build_release.verify_archive(self.archive, self.files, {self.MO: b"two"})

    def test_verification_notices_a_catalogue_that_is_missing(self):
        build_release.write_archive(self.archive, self.files)
        with self.assertRaisesRegex(BuildError, "exactly the allow-listed files"):
            build_release.verify_archive(self.archive, self.files, {self.MO: b"x"})


if __name__ == "__main__":
    unittest.main()
