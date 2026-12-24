"""Tests for scripts/check_docs.py: python3 -m unittest discover -s scripts"""

import unittest

from check_docs import anchors, check_document, extract_links, slugify


class FakeRepo:
    """A checkout made of the given {path: text} files."""

    def __init__(self, files):
        self.files = files

    def exists(self, path):
        return path in self.files or any(name.startswith(path.rstrip("/") + "/") for name in self.files)

    def read(self, path):
        return self.files[path]


WIKI = "https://github.com/greywolf1499/opds_plus.koplugin/wiki"
REPO = FakeRepo(
    {
        "README.md": "# OPDS Plus\n",
        "CONTRIBUTING.md": "# Contributing\n\n## Wiki\n",
        "LICENSE": "text",
        ".github/screenshots/list_view.png": "",
        "docs/wiki/Home.md": "# Home\n",
        "docs/wiki/Updating.md": "# Updating\n\n## Roll back\n\n## Roll back\n\n### What a check sends\n",
        "docs/wiki/Views-and-Features.md": "# Views\n\n## Many books at once\n",
    }
)


def problems(source, text):
    return [message for _, message in check_document(source, text, REPO)]


class SlugTest(unittest.TestCase):
    def test_lowercase_with_hyphens(self):
        self.assertEqual(slugify("Search All Catalogs"), "search-all-catalogs")

    def test_punctuation_is_dropped_but_hyphens_and_underscores_stay(self):
        self.assertEqual(slugify("What's new? (1.7.0)"), "whats-new-170")
        self.assertEqual(slugify("Pre-release_notes"), "pre-release_notes")

    def test_markup_is_not_part_of_the_slug(self):
        self.assertEqual(slugify("The `SERIES:` **line** and [a link](https://example.org)"), "the-series-line-and-a-link")

    def test_a_dropped_character_between_spaces_leaves_two_hyphens(self):
        self.assertEqual(slugify("Settings → Updates"), "settings--updates")
        self.assertEqual(slugify("✨ Features"), "-features")

    def test_repeated_headings_are_numbered(self):
        self.assertEqual(anchors("# A\n## B\n## B\n## B\n"), {"a", "b", "b-1", "b-2"})

    def test_headings_in_code_blocks_are_not_anchors(self):
        self.assertEqual(anchors("# Real\n```bash\n# comment\n```\n"), {"real"})


class ExtractLinksTest(unittest.TestCase):
    def test_links_images_and_definitions_with_their_lines(self):
        text = '[a](one.md)\n![b](img.png "title")\n\n[ref]: two.md\n<img src="three.png">\n'
        self.assertEqual(
            extract_links(text),
            [(1, "one.md"), (2, "img.png"), (4, "two.md"), (5, "three.png")],
        )

    def test_code_blocks_and_code_spans_are_ignored(self):
        text = "`[a](one.md)`\n```\n[b](two.md)\n```\n~~~\n[c](three.md)\n~~~\n[d](four.md)\n"
        self.assertEqual(extract_links(text), [(8, "four.md")])

    def test_an_image_inside_a_link_gives_both_targets(self):
        self.assertEqual(extract_links("[![x](a.png)](b.md)"), [(1, "a.png"), (1, "b.md")])


class CheckDocumentTest(unittest.TestCase):
    def test_wiki_pages_are_linked_without_md(self):
        self.assertEqual(problems("docs/wiki/Home.md", "[u](Updating) [v](Views-and-Features#many-books-at-once)"), [])
        self.assertEqual(problems("docs/wiki/Home.md", "[u](Updatin)"), ["Updatin: docs/wiki/Updatin.md does not exist"])

    def test_an_absolute_wiki_address_is_a_page_of_docs_wiki(self):
        self.assertEqual(problems("README.md", f"[w]({WIKI}) [u]({WIKI}/Updating#what-a-check-sends)"), [])
        self.assertEqual(
            problems("README.md", f"[u]({WIKI}/Updating#no-such)"),
            [f"{WIKI}/Updating#no-such: docs/wiki/Updating.md has no heading #no-such"],
        )
        self.assertEqual(problems("README.md", f"[u]({WIKI}/Missing)"), [f"{WIKI}/Missing: docs/wiki/Missing.md does not exist"])

    def test_a_broken_anchor_is_reported_with_its_line(self):
        found = check_document("docs/wiki/Home.md", "# Home\n\n[x](Updating#roll-back-2) [y](Updating#roll-back-1)\n", REPO)
        self.assertEqual(found, [(3, "Updating#roll-back-2: docs/wiki/Updating.md has no heading #roll-back-2")])

    def test_an_anchor_in_the_same_file(self):
        self.assertEqual(problems("docs/wiki/Home.md", "# Home\n\n## Part two\n\n[a](#part-two)"), [])
        self.assertEqual(problems("docs/wiki/Home.md", "# Home\n\n[a](#part-two)"), ["#part-two: docs/wiki/Home.md has no heading #part-two"])

    def test_the_repository_addresses_are_files_of_the_checkout(self):
        base = "https://github.com/greywolf1499/opds_plus.koplugin"
        raw = "https://raw.githubusercontent.com/greywolf1499/opds_plus.koplugin/main"
        self.assertEqual(
            problems("docs/wiki/Home.md", f"[c]({base}/blob/main/CONTRIBUTING.md#wiki) [t]({base}/tree/main/docs/wiki) ![i]({raw}/.github/screenshots/list_view.png)"),
            [],
        )
        self.assertEqual(
            problems("docs/wiki/Home.md", f"![i]({raw}/.github/screenshots/gone.png)"),
            [f"{raw}/.github/screenshots/gone.png: .github/screenshots/gone.png does not exist"],
        )

    def test_other_urls_are_ignored(self):
        text = "[a](https://example.org/x#y) [b](mailto:a@example.org) [c](https://github.com/greywolf1499/opds_plus.koplugin/issues)"
        self.assertEqual(problems("CONTRIBUTING.md", text), [])

    def test_relative_files_outside_docs_wiki_need_their_extension(self):
        self.assertEqual(problems("CONTRIBUTING.md", "[l](LICENSE) [w](docs/wiki/Updating.md#roll-back)"), [])
        self.assertEqual(problems("CONTRIBUTING.md", "[w](docs/wiki/Updating)"), ["docs/wiki/Updating: docs/wiki/Updating does not exist"])

    def test_a_link_cannot_leave_the_repository(self):
        self.assertEqual(problems("CONTRIBUTING.md", "[x](../elsewhere.md)"), ["../elsewhere.md: leads outside the repository"])

    def test_readme_links_must_be_absolute_except_github_images(self):
        self.assertEqual(problems("README.md", "# Top\n![i](.github/screenshots/list_view.png) [t](#top)"), [])
        self.assertEqual(
            problems("README.md", "[c](CONTRIBUTING.md)"),
            ["CONTRIBUTING.md: README.md ships in the release archive, so its links must be absolute"],
        )
        self.assertEqual(problems("README.md", "![i](.github/screenshots/gone.png)"), [".github/screenshots/gone.png: .github/screenshots/gone.png does not exist"])


if __name__ == "__main__":
    unittest.main()
