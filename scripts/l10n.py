#!/usr/bin/env python3
"""Translation tooling for OPDS Plus. The translator's guide is docs/wiki/Translating.md.

  scripts/l10n.py extract             rewrite l10n/opds_plus.pot from the source
  scripts/l10n.py update              merge the template into every l10n/<lang>/LC_MESSAGES/koreader.po
  scripts/l10n.py new <lang>          start a language, named as KOReader names it (de, it_IT, pt_BR)
  scripts/l10n.py check [--strict]    what CI runs: the template is current and every catalogue is sound
  scripts/l10n.py stats [--markdown]  how much of each language is translated
  scripts/l10n.py compile [--out DIR] build the koreader.mo files the plugin loads (git does not track them)

extract, update and new run GNU gettext (xgettext, msgmerge, msginit). check needs xgettext too, unless it is
given --no-extract. compile and stats need only Python 3.

The template is written by this script, not by xgettext, so the same source gives the same bytes with any
version of gettext: sorted, with no dates and no line numbers.
"""

import argparse
import re
import shutil
import struct
import subprocess
import sys
from dataclasses import dataclass, field
from pathlib import Path

import build_release

ROOT = Path(__file__).resolve().parent.parent
L10N = ROOT / "l10n"
POT = L10N / "opds_plus.pot"
# Where a language's catalogue is, below l10n/<lang>/
CATALOGUE = Path("LC_MESSAGES") / "koreader.po"
COMPILED = Path("LC_MESSAGES") / "koreader.mo"

# The functions of KOReader's gettext: _, N_ = ngettext, C_ = pgettext, NC_ = npgettext
XGETTEXT_KEYWORDS = ("_", "N_:1,2", "C_:1c,2", "NC_:1c,2,3")
LANGUAGE_CODE = re.compile(r"^[a-z]{2,3}(_[A-Z]{2})?$")
PLACEHOLDER = re.compile(r"%\d+|\{[A-Za-z]+\}")  # %1, and the names of a folder template, such as {Author}
HEADER = (
    "Project-Id-Version: opds_plus.koplugin",
    "MIME-Version: 1.0",
    "Content-Type: text/plain; charset=UTF-8",
    "Content-Transfer-Encoding: 8bit",
)


class L10nError(Exception):
    pass


@dataclass
class Entry:
    msgid: str
    msgstr: list = field(default_factory=lambda: [""])
    msgctxt: str = None
    msgid_plural: str = None
    flags: set = field(default_factory=set)
    comments: list = field(default_factory=list)  # "#." comments for translators, without the marker
    references: list = field(default_factory=list)  # "#:" source files

    @property
    def key(self):
        return (self.msgctxt or "", self.msgid)

    @property
    def fuzzy(self):
        return "fuzzy" in self.flags

    @property
    def translated(self):
        return bool(self.msgstr) and all(self.msgstr)

    @property
    def untranslated(self):
        return not any(self.msgstr)

    @property
    def is_header(self):
        return self.msgid == "" and self.msgctxt is None


# --- The PO format -----------------------------------------------------------------------------------------

_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "a": "\a", "b": "\b", "f": "\f", "v": "\v"}
_ESCAPE = re.compile(r'\\(?:([ntr"\\abfv])|([0-7]{1,3})|x([0-9a-fA-F]{1,2}))')


def unquote(token):
    token = token.strip()
    if len(token) < 2 or token[0] != '"' or token[-1] != '"':
        raise L10nError(f"not a quoted string: {token[:40]}")

    def replace(match):
        if match.group(1):
            return _ESCAPES[match.group(1)]
        return chr(int(match.group(2), 8) if match.group(2) else int(match.group(3), 16))

    return _ESCAPE.sub(replace, token[1:-1])


def quote(text):
    """A PO string: on one line, or, when it has line breaks inside, as the empty string and one line per line."""

    def one(part):
        escaped = part.replace("\\", "\\\\").replace('"', '\\"').replace("\t", "\\t").replace("\r", "\\r")
        return '"' + escaped.replace("\n", "\\n") + '"'

    lines = text.split("\n")
    pieces = [line + "\n" for line in lines[:-1]] + ([lines[-1]] if lines[-1] else [])
    if len(pieces) <= 1:
        return one(text)
    return '""\n' + "\n".join(one(piece) for piece in pieces)


def _parse_block(lines, name):
    entry = {"msgctxt": None, "msgid": None, "msgid_plural": None, "msgstr": {}, "flags": set(),
             "comments": [], "references": []}
    target = None  # what a line that is only a string continues
    for number, raw in lines:
        line = raw.strip()
        if line.startswith("#~") or line.startswith("#|"):
            continue
        try:
            if line.startswith("#,"):
                entry["flags"].update(flag.strip() for flag in line[2:].split(",") if flag.strip())
            elif line.startswith("#."):
                entry["comments"].append(line[2:].strip())
            elif line.startswith("#:"):
                entry["references"].extend(line[2:].split())
            elif line.startswith("#"):
                continue
            elif line.startswith('"'):
                if target is None:
                    raise L10nError("a string that continues nothing")
                kind, index = target
                if kind == "msgstr":
                    entry["msgstr"][index] += unquote(line)
                else:
                    entry[kind] += unquote(line)
            else:
                keyword, _, value = line.partition(" ")
                if keyword in ("msgctxt", "msgid", "msgid_plural"):
                    entry[keyword] = unquote(value)
                    target = (keyword, None)
                elif keyword == "msgstr" or re.fullmatch(r"msgstr\[\d+\]", keyword):
                    index = int(keyword[7:-1]) if keyword.endswith("]") else 0
                    if entry["msgid"] is None:
                        raise L10nError(f"{keyword} without a msgid before it")
                    if index in entry["msgstr"]:
                        raise L10nError(f"{keyword} appears twice in one entry")
                    entry["msgstr"][index] = unquote(value)
                    target = ("msgstr", index)
                else:
                    raise L10nError(f"unknown keyword {keyword}")
        except L10nError as error:
            raise L10nError(f"{name}:{number}: {error}") from None
    if entry["msgid"] is None:
        return None
    forms = [entry["msgstr"][index] for index in sorted(entry["msgstr"])] or [""]
    return Entry(msgid=entry["msgid"], msgstr=forms, msgctxt=entry["msgctxt"], msgid_plural=entry["msgid_plural"],
                 flags=entry["flags"], comments=entry["comments"], references=entry["references"])


def parse_po(text, name="catalogue"):
    """The entries of a PO or POT file, the header included. Obsolete entries (#~) are left out."""
    entries, block = [], []
    for number, line in enumerate(text.splitlines() + [""], 1):
        if line.strip():
            block.append((number, line))
            continue
        entry = _parse_block(block, name) if block else None
        if entry is not None:
            entries.append(entry)
        block = []
    return entries


def header_fields(entries):
    for entry in entries:
        if entry.is_header:
            fields = {}
            for line in entry.msgstr[0].split("\n"):
                key, colon, value = line.partition(":")
                if colon:
                    fields[key.strip()] = value.strip()
            return fields
    return None


def nplurals_of(plural_forms):
    match = re.search(r"nplurals\s*=\s*(\d+)", plural_forms or "")
    return int(match.group(1)) if match else None


# --- The template ------------------------------------------------------------------------------------------


def runtime_files():
    """The Lua files the plugin runs, relative to the repository root, sorted."""
    names = []
    for item in build_release.SHIPPED:
        path = ROOT / item
        if path.is_file() and item.endswith(".lua"):
            names.append(item)
        elif path.is_dir():
            names.extend(file.relative_to(ROOT).as_posix() for file in path.rglob("*.lua"))
    return sorted(names)


def need(tool):
    if not shutil.which(tool):
        raise L10nError(f"{tool} is not installed: install GNU gettext (the gettext package of your system)")


def extract_entries():
    """The translatable strings of the source, found by xgettext, sorted."""
    need("xgettext")
    command = ["xgettext", "--language=Lua", "--from-code=UTF-8", "--add-comments=translators",
               "--add-location=file", "--no-wrap", "--files-from=-", "--output=-",
               "--keyword"]  # without a word: none of xgettext's own keywords, only ours
    command += [f"--keyword={keyword}" for keyword in XGETTEXT_KEYWORDS]
    result = subprocess.run(command, cwd=ROOT, input="\n".join(runtime_files()), text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode != 0:
        raise L10nError("xgettext failed:\n" + result.stderr.strip())
    entries = [entry for entry in parse_po(result.stdout, "xgettext output") if not entry.is_header]
    for entry in entries:
        entry.msgstr = [""] * (2 if entry.msgid_plural else 1)
        entry.flags = set()
        entry.references = sorted(set(entry.references))
    return sorted(entries, key=lambda entry: entry.key)


def render_pot(entries):
    out = ["# OPDS Plus translation template, written by scripts/l10n.py extract. Do not edit it by hand.",
           'msgid ""', 'msgstr ""']
    out += [f'"{line}\\n"' for line in HEADER]
    out.append("")
    for entry in entries:
        out += [f"#. {comment}" for comment in entry.comments]
        if entry.references:
            out.append("#: " + " ".join(entry.references))
        if entry.msgctxt is not None:
            out.append("msgctxt " + quote(entry.msgctxt))
        out.append("msgid " + quote(entry.msgid))
        if entry.msgid_plural:
            out += ["msgid_plural " + quote(entry.msgid_plural), 'msgstr[0] ""', 'msgstr[1] ""']
        else:
            out.append('msgstr ""')
        out.append("")
    return "\n".join(out)


def extract():
    return render_pot(extract_entries())


# --- Catalogues --------------------------------------------------------------------------------------------


def catalogues():
    """{language: path of its .po}, sorted."""
    found = {}
    if L10N.is_dir():
        for directory in sorted(L10N.iterdir()):
            path = directory / CATALOGUE
            if directory.is_dir() and path.is_file():
                found[directory.name] = path
    return found


def placeholders(text):
    return set(PLACEHOLDER.findall(text))


def short(text):
    return repr(text if len(text) <= 50 else text[:47] + "...")


def check_catalogue(language, entries):
    """What is wrong with a catalogue, as sentences, and its counts of strings."""
    problems = []
    fields = header_fields(entries)
    nplurals = None
    if fields is None:
        problems.append("it has no header (an entry with an empty msgid)")
    else:
        nplurals = nplurals_of(fields.get("Plural-Forms"))
        if nplurals is None:
            problems.append('the header has no Plural-Forms line, such as "nplurals=2; plural=(n != 1);"; '
                            "KOReader fails to load a catalogue without it")
        if fields.get("Language", "").replace("-", "_") != language:
            problems.append(f"the header says Language: {fields.get('Language', '')!r}, the folder is {language!r}")
        if "utf-8" not in fields.get("Content-Type", "").lower():
            problems.append("the header must say charset=UTF-8")
    counts = {"total": 0, "translated": 0, "fuzzy": 0, "untranslated": 0}
    seen = set()
    for entry in entries:
        if entry.is_header:
            continue
        label = short(entry.msgid)
        if entry.key in seen:
            problems.append(f"{label} appears twice")
        seen.add(entry.key)
        counts["total"] += 1
        if entry.untranslated:
            counts["untranslated"] += 1
            continue
        counts["fuzzy" if entry.fuzzy else "translated"] += 1
        if entry.fuzzy:
            continue  # a guess of msgmerge: reviewed before it counts, and left out of the .mo until then
        if entry.msgid_plural:
            if nplurals and len(entry.msgstr) != nplurals:
                problems.append(f"{label} has {len(entry.msgstr)} plural forms, the header says {nplurals}")
            if not all(entry.msgstr):
                problems.append(f"{label} is translated in some plural forms only")
        allowed = placeholders(entry.msgid) | placeholders(entry.msgid_plural or "")
        for index, form in enumerate(entry.msgstr):
            if not form:
                continue
            used = placeholders(form)
            # A plural form may leave the number out ("Un livre"); a single string must keep every placeholder
            wrong = used - allowed if entry.msgid_plural else used ^ placeholders(entry.msgid)
            if wrong:
                problems.append(f"{label}: the placeholders {', '.join(sorted(wrong))} differ from the source")
            source = entry.msgid_plural if entry.msgid_plural and index > 0 else entry.msgid
            if source.startswith("\n") != form.startswith("\n") or source.endswith("\n") != form.endswith("\n"):
                problems.append(f"{label}: it must start and end with a line break exactly as the source does")
    return problems, counts


def check(strict=False, extract_template=True):
    """The problems of the template and of every catalogue, and the counts of each language."""
    if not POT.is_file():
        return [f"{POT.relative_to(ROOT)} does not exist: run scripts/l10n.py extract"], {}
    problems = []
    current = POT.read_text(encoding="utf-8")
    template = parse_po(current, POT.name)
    if extract_template:
        fresh = extract()
        if current != fresh:
            old = {entry.key for entry in template}
            new = {entry.key for entry in parse_po(fresh, "extraction")}
            detail = [f"  added: {key[1]!r}" for key in sorted(new - old)[:5]]
            detail += [f"  removed: {key[1]!r}" for key in sorted(old - new)[:5]]
            problems.append("l10n/opds_plus.pot is out of date: run scripts/l10n.py extract, then update"
                            + ("\n" + "\n".join(detail) if detail else ""))
    known = {entry.key for entry in template}
    results = {}
    for language, path in catalogues().items():
        entries = parse_po(path.read_text(encoding="utf-8"), f"{language}/{path.name}")
        found, counts = check_catalogue(language, entries)
        problems += [f"{language}: {problem}" for problem in found]
        counts["unknown"] = len([entry for entry in entries if not entry.is_header and entry.key not in known])
        results[language] = counts
        if strict:
            for name in ("fuzzy", "untranslated", "unknown"):
                if counts[name]:
                    problems.append(f"{language}: {counts[name]} {name} strings")
    return problems, results


# --- The .mo files -----------------------------------------------------------------------------------------


def compile_entries(entries, name="catalogue"):
    """The bytes of a .mo file: the header and the translated entries that are not fuzzy."""
    fields = header_fields(entries)
    if fields is None or nplurals_of(fields.get("Plural-Forms")) is None:
        raise L10nError(f"{name}: the header has no Plural-Forms line; KOReader fails to load such a catalogue")
    if "utf-8" not in fields.get("Content-Type", "").lower():
        raise L10nError(f"{name}: the header must say charset=UTF-8")
    messages = {}
    for entry in entries:
        if entry.is_header:
            messages[b""] = entry.msgstr[0].encode("utf-8")
        elif entry.translated and not entry.fuzzy:
            key = entry.msgid.encode("utf-8")
            if entry.msgid_plural:
                key += b"\x00" + entry.msgid_plural.encode("utf-8")
            if entry.msgctxt is not None:
                key = entry.msgctxt.encode("utf-8") + b"\x04" + key
            messages[key] = b"\x00".join(form.encode("utf-8") for form in entry.msgstr)
    keys = sorted(messages)
    count = len(keys)
    originals = b"".join(key + b"\x00" for key in keys)
    translations = b"".join(messages[key] + b"\x00" for key in keys)
    original_table, translation_table = [], []
    position = 28 + count * 16
    other = position + len(originals)
    for key in keys:
        original_table.append(struct.pack("<II", len(key), position))
        position += len(key) + 1
        translation_table.append(struct.pack("<II", len(messages[key]), other))
        other += len(messages[key]) + 1
    header = struct.pack("<IIIIIII", 0x950412DE, 0, count, 28, 28 + count * 8, 0, 0)
    return header + b"".join(original_table) + b"".join(translation_table) + originals + translations


def compile_po(path):
    return compile_entries(parse_po(path.read_text(encoding="utf-8"), path.name), path.name)


def compiled_catalogues():
    """{path in the plugin: bytes of the .mo} of every language, once the catalogues pass check.

    The release holds these and no .po: the plugin reads only the .mo, and git does not track it."""
    problems, _results = check(extract_template=False)
    if problems:
        raise L10nError("the translations are not fit to ship:\n  " + "\n  ".join(problems))
    return {f"l10n/{language}/{COMPILED.as_posix()}": compile_po(path) for language, path in catalogues().items()}


# --- Commands ----------------------------------------------------------------------------------------------


def command_extract(_args):
    POT.parent.mkdir(exist_ok=True)
    text = extract()
    POT.write_text(text, encoding="utf-8")
    print(f"Wrote {POT.relative_to(ROOT)}: {len(parse_po(text)) - 1} strings")


def command_update(_args):
    need("msgmerge")
    if not POT.is_file():
        raise L10nError("there is no template yet: run scripts/l10n.py extract")
    for path in catalogues().values():
        subprocess.run(["msgmerge", "--update", "--backup=none", "--no-wrap", "--quiet", str(path), str(POT)],
                       check=True)
        print(f"Updated {path.relative_to(ROOT)}")


def command_new(args):
    need("msginit")
    if not LANGUAGE_CODE.match(args.language):
        raise L10nError(f"{args.language!r} is not a language code: use KOReader's, such as de, it_IT or pt_BR")
    path = L10N / args.language / CATALOGUE
    if path.exists():
        raise L10nError(f"{path.relative_to(ROOT)} exists already")
    path.parent.mkdir(parents=True)
    subprocess.run(["msginit", "--no-translator", "--no-wrap", f"--locale={args.language}",
                    f"--input={POT}", f"--output-file={path}"], check=True, stdout=subprocess.DEVNULL)
    fields = header_fields(parse_po(path.read_text(encoding="utf-8"))) or {}
    if nplurals_of(fields.get("Plural-Forms")) is None:
        print(f"Add a Plural-Forms line to the header of {path.relative_to(ROOT)}, such as "
              '"Plural-Forms: nplurals=2; plural=(n != 1);\\n", before it can be built.')
    print(f"Created {path.relative_to(ROOT)}: translate its msgstr lines, then run scripts/l10n.py check")


def command_check(args):
    problems, results = check(strict=args.strict, extract_template=not args.no_extract)
    for language, counts in results.items():
        print(f"{language}: {counts['translated']}/{counts['total']} translated, {counts['fuzzy']} fuzzy, "
              f"{counts['untranslated']} untranslated, {counts['unknown']} not in the template")
    for problem in problems:
        print(f"error: {problem}", file=sys.stderr)
    if problems:
        return 1
    print("The template and the catalogues are in order.")
    return 0


def command_stats(args):
    template = parse_po(POT.read_text(encoding="utf-8"), POT.name) if POT.is_file() else []
    total = len([entry for entry in template if not entry.is_header])
    rows = []
    for language, path in catalogues().items():
        _problems, counts = check_catalogue(language, parse_po(path.read_text(encoding="utf-8"), path.name))
        rows.append((language, counts["translated"], counts["fuzzy"], total - counts["translated"] - counts["fuzzy"]))
    if args.markdown:
        print("| Language | Translated | Needs review | Missing |")
        print("| --- | ---: | ---: | ---: |")
        for language, done, fuzzy, missing in rows:
            print(f"| `{language}` | {done} of {total} ({100 * done // max(total, 1)}%) | {fuzzy} | {missing} |")
    else:
        for language, done, fuzzy, missing in rows:
            print(f"{language}: {done}/{total} translated, {fuzzy} to review, {missing} missing")


def command_compile(args):
    for language, path in catalogues().items():
        target = Path(args.out) / language / COMPILED if args.out else path.parent / COMPILED.name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(compile_po(path))
        print(f"Built {target}")


def main(argv=None):
    parser = argparse.ArgumentParser(description="Translation tooling for OPDS Plus.")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("extract", help="rewrite the template from the source").set_defaults(run=command_extract)
    commands.add_parser("update", help="merge the template into the catalogues").set_defaults(run=command_update)
    new = commands.add_parser("new", help="start a language")
    new.add_argument("language")
    new.set_defaults(run=command_new)
    check_parser = commands.add_parser("check", help="verify the template and the catalogues")
    check_parser.add_argument("--strict", action="store_true", help="also fail on fuzzy, missing and unknown strings")
    check_parser.add_argument("--no-extract", action="store_true", help="do not compare the template with the source")
    check_parser.set_defaults(run=command_check)
    stats = commands.add_parser("stats", help="how much of each language is translated")
    stats.add_argument("--markdown", action="store_true")
    stats.set_defaults(run=command_stats)
    compile_parser = commands.add_parser("compile", help="build the .mo files")
    compile_parser.add_argument("--out", help="a folder to build <lang>/LC_MESSAGES/koreader.mo in")
    compile_parser.set_defaults(run=command_compile)
    args = parser.parse_args(argv)
    try:
        return args.run(args) or 0
    except L10nError as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    except subprocess.CalledProcessError as error:
        print(f"error: {' '.join(map(str, error.cmd))} failed", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
