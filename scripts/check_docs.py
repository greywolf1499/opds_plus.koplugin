#!/usr/bin/env python3
"""Check the links in the documentation: README.md, CONTRIBUTING.md, SECURITY.md, CHANGELOG.md and docs/wiki/*.md.

A link is broken when the file it points to does not exist, or when its #anchor matches no heading of that
file. Anchors follow GitHub's rules: the heading is lowercased, spaces become hyphens, punctuation other than
hyphens and underscores is dropped, and a repeated heading gets -1, -2, ... after its slug.

Links are resolved the way GitHub shows them:
  * a relative link is resolved from the folder of the file that holds it; in docs/wiki a page is named without
    .md, as in the wiki ([Updating](Updating#roll-back) is docs/wiki/Updating.md)
  * https://github.com/greywolf1499/opds_plus.koplugin/wiki/<Page> is docs/wiki/<Page>.md, and a blob/main,
    tree/main or raw.githubusercontent.com/.../main address of this repository is the same path in the checkout
  * any other URL is ignored, and so is everything in code blocks and code spans

README.md ships in the release archive, where relative links lead nowhere, so apart from #anchors and the
images in .github/ its links must be absolute.

Usage: scripts/check_docs.py [FILE ...]   (repository-relative; default: all of the above)
Exits 1 and lists every broken link.

Needs only Python 3.
"""

import html
import posixpath
import re
import sys
from pathlib import Path
from urllib.parse import unquote

ROOT = Path(__file__).resolve().parent.parent
REPO_URL = r"https?://(?:www\.)?github\.com/greywolf1499/opds_plus\.koplugin"
RAW_URL = r"https?://raw\.githubusercontent\.com/greywolf1499/opds_plus\.koplugin"
WIKI_DIR = "docs/wiki"
# Documents whose links must be absolute (they ship in the release archive), except for these folders
ABSOLUTE_ONLY = {"README.md": (".github/",)}
DOCUMENTS = ("README.md", "CONTRIBUTING.md", "SECURITY.md", "CHANGELOG.md")

FENCE = re.compile(r"^[ \t]*(`{3,}|~{3,})")
HEADING = re.compile(r"^ {0,3}#{1,6}[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$")
CODE_SPAN = re.compile(r"(?<!`)(`+)(?!`)(.+?)(?<!`)\1(?!`)")
INLINE_LINK = re.compile(r"\]\(\s*(<[^>\n]+>|[^()\s]+(?:\([^()\s]*\)[^()\s]*)*)(?:\s+(?:\"[^\"\n]*\"|'[^'\n]*'))?\s*\)")
LINK_DEFINITION = re.compile(r"^ {0,3}\[[^\]\n]+\]:[ \t]*(<[^>\n]+>|\S+)", re.MULTILINE)
HTML_LINK = re.compile(r"<(?:a|img)\b[^>]*?\s(?:href|src)=[\"']([^\"']+)[\"']", re.IGNORECASE)
HTML_ANCHOR = re.compile(r"<a\b[^>]*?\s(?:id|name)=[\"']([^\"']+)[\"']", re.IGNORECASE)
SCHEME = re.compile(r"^[a-zA-Z][a-zA-Z0-9+.-]*:")


def strip_fences(text):
    """The text with the lines of fenced code blocks emptied, so that line numbers stay the same."""
    lines = text.split("\n")
    fence = None
    for number, line in enumerate(lines):
        match = FENCE.match(line)
        if fence is None and match:
            fence = match.group(1)
            lines[number] = ""
        elif fence is not None:
            if match and match.group(1)[0] == fence[0] and len(match.group(1)) >= len(fence) \
                    and not line.strip().strip(fence[0]):
                fence = None
            lines[number] = ""
    return "\n".join(lines)


def strip_code_spans(text):
    return "\n".join(CODE_SPAN.sub(lambda match: " " * len(match.group()), line) for line in text.split("\n"))


def heading_text(markup):
    """The text GitHub shows for a heading, which is what its anchor is made from."""
    text = re.sub(r"!?\[([^\]]*)\]\([^)]*\)", r"\1", markup)
    text = re.sub(r"\[([^\]]*)\]\[[^\]]*\]", r"\1", text)
    text = re.sub(r"<[^>]+>", "", text)
    text = html.unescape(text)
    text = re.sub(r"\\([!-/:-@\[-`{-~])", r"\1", text)
    text = text.replace("`", "").replace("*", "")
    return re.sub(r"(?<!\w)_+|_+(?!\w)", "", text)


def slugify(markup):
    text = re.sub(r"[^\w\- ]", "", heading_text(markup).strip().lower())
    return text.replace(" ", "-")


def anchors(text):
    """Every anchor a document offers: its headings' slugs (a repeated one numbered) and its HTML anchors."""
    found = set()
    seen = {}
    for line in strip_fences(text).split("\n"):
        match = HEADING.match(line)
        if not match:
            continue
        slug = slugify(match.group(1))
        count = seen.get(slug, 0)
        seen[slug] = count + 1
        found.add(slug if count == 0 else f"{slug}-{count}")
    found.update(name.lower() for name in HTML_ANCHOR.findall(text))
    return found


def extract_links(text):
    """(line, target) of every link and image outside code, in the order they appear."""
    text = strip_code_spans(strip_fences(text))
    links = []
    for pattern in (INLINE_LINK, LINK_DEFINITION, HTML_LINK):
        for match in pattern.finditer(text):
            target = match.group(1).strip()
            if target.startswith("<") and target.endswith(">"):
                target = target[1:-1]
            links.append((text.count("\n", 0, match.start()) + 1, match.start(), target))
    return [(line, target) for line, _, target in sorted(links, key=lambda link: link[1])]


class Repo:
    """The checkout on disk."""

    def __init__(self, root):
        self.root = Path(root)

    def exists(self, path):
        return (self.root / path).exists()

    def read(self, path):
        return (self.root / path).read_text(encoding="utf-8")


def locate(target, source):
    """(repo path, anchor) a link points at, or None for a link that is not about this repository's files.

    A relative link gives its path as written (from the folder of source) and the wiki page it may stand for."""
    if target.startswith("#"):
        return [source], target[1:]
    for pattern, kind in (
        (REPO_URL + r"/wiki(?:/([^#?]*))?(?:\?[^#]*)?(?:#(.*))?$", "wiki"),
        (REPO_URL + r"/(?:blob|tree)/main/([^#?]*)(?:\?[^#]*)?(?:#(.*))?$", "file"),
        (RAW_URL + r"/main/([^#?]*)(?:\?[^#]*)?(?:#(.*))?$", "file"),
    ):
        match = re.match(pattern, target, re.IGNORECASE)
        if match:
            path = unquote(match.group(1) or "").strip("/")
            if kind == "wiki":
                return [f"{WIKI_DIR}/{path or 'Home'}.md"], match.group(2) or ""
            return [path], match.group(2) or ""
    if SCHEME.match(target) or target.startswith("//"):
        return None
    path, _, anchor = target.partition("#")
    path = unquote(path.partition("?")[0])
    if not path:
        return [source], anchor
    if path.startswith("/"):
        path = path.lstrip("/")
    else:
        path = posixpath.join(posixpath.dirname(source), path)
    path = posixpath.normpath(path)
    candidates = [path]
    if source.startswith(WIKI_DIR + "/"):
        candidates.append(path + ".md")
    return candidates, anchor


def check_document(source, text, repo):
    """The problems of one document as (line, message)."""
    problems = []
    for line, target in extract_links(text):
        located = locate(target, source)
        if located is None:
            continue
        candidates, anchor = located
        relative = not target.startswith("#") and not re.match(r"(?i)https?://", target)
        if relative and source in ABSOLUTE_ONLY and not candidates[0].startswith(ABSOLUTE_ONLY[source]):
            problems.append((line, f"{target}: {source} ships in the release archive, so its links must be absolute"))
            continue
        if any(path == ".." or path.startswith("../") for path in candidates):
            problems.append((line, f"{target}: leads outside the repository"))
            continue
        path = next((path for path in candidates if repo.exists(path)), None)
        if path is None:
            problems.append((line, f"{target}: {candidates[-1]} does not exist"))
            continue
        if anchor and path.endswith(".md"):
            wanted = unquote(anchor).lower().removeprefix("user-content-")
            offered = anchors(text if path == source else repo.read(path))
            if wanted not in offered:
                problems.append((line, f"{target}: {path} has no heading #{wanted}"))
    return problems


def default_documents(root):
    return list(DOCUMENTS) + sorted(path.relative_to(root).as_posix() for path in (root / WIKI_DIR).glob("*.md"))


def main(argv):
    repo = Repo(ROOT)
    documents = argv or default_documents(ROOT)
    problems = []
    for document in documents:
        path = Path(document)
        source = (path.resolve().relative_to(ROOT) if path.is_absolute() else Path(document)).as_posix()
        if not repo.exists(source):
            problems.append(f"{source}: no such file")
            continue
        problems.extend(f"{source}:{line}: {message}" for line, message in check_document(source, repo.read(source), repo))
    for problem in problems:
        print(problem)
    if problems:
        print(f"{len(problems)} broken link(s) in {len(documents)} document(s)", file=sys.stderr)
        return 1
    print(f"Checked the links of {len(documents)} documents: all good")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
