#!/usr/bin/env python3
"""Extract gettext strings to l10n/opds_plus.pot and compile l10n/<lang>/LC_MESSAGES/koreader.mo."""
import ast, pathlib, re, struct

ROOT = pathlib.Path(__file__).resolve().parent.parent
L10N = ROOT / "l10n"
POT = L10N / "opds_plus.pot"
NON_RUNTIME = {"spec", "tools", "scripts", "docs", ".lua_env"}

PAT_S = re.compile(r'(?<![A-Za-z0-9_])_\(\s*(["\'])(.*?)(?<!\\)\1\s*\)', re.S)
PAT_P = re.compile(r'(?<![A-Za-z0-9_])N_\(\s*(["\'])(.*?)(?<!\\)\1\s*,\s*(["\'])(.*?)(?<!\\)\3', re.S)

def unescape_lua(s):
    return s.replace("\\n", "\n").replace("\\t", "\t").replace('\\"', '"').replace("\\'", "'").replace("\\\\", "\\")

def escape_po(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", '\\n"\n"') + '"'

def extract():
    singles, plurals = {}, {}
    for p in sorted(ROOT.rglob("*.lua")):
        if any(part in NON_RUNTIME for part in p.parts): continue
        rel = p.relative_to(ROOT).as_posix()
        txt = p.read_text(encoding="utf-8")
        for _, raw in PAT_S.findall(txt):
            s = unescape_lua(raw)
            singles.setdefault(s, []).append(rel)
        for _, r1, _, r2 in PAT_P.findall(txt):
            s1, s2 = unescape_lua(r1), unescape_lua(r2)
            plurals.setdefault((s1, s2), []).append(rel)
    return singles, plurals

def write_pot(singles, plurals):
    L10N.mkdir(exist_ok=True)
    out = [
        'msgid ""', 'msgstr ""',
        '"Project-Id-Version: opds_plus.koplugin\\n"',
        '"Content-Type: text/plain; charset=UTF-8\\n"',
        '"Content-Transfer-Encoding: 8bit\\n"', ""
    ]
    for s in sorted(singles):
        refs = " ".join(sorted(set(singles[s])))
        out += [f"#: {refs}", f"msgid {escape_po(s)}", 'msgstr ""', ""]
    for (s1, s2) in sorted(plurals):
        refs = " ".join(sorted(set(plurals[(s1, s2)])))
        out += [f"#: {refs}", f"msgid {escape_po(s1)}", f"msgid_plural {escape_po(s2)}", 'msgstr[0] ""', 'msgstr[1] ""', ""]
    POT.write_text("\n".join(out), encoding="utf-8")

def parse_po(po_path):
    entries = {}
    cur_id, cur_id_pl, cur_strs, mode = None, None, {}, None
    def flush():
        if cur_id is not None:
            key = cur_id if cur_id_pl is None else f"{cur_id}\x00{cur_id_pl}"
            vals = [cur_strs[k] for k in sorted(cur_strs)]
            if any(vals): entries[key] = "\x00".join(vals)
    for line in po_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"): continue
        if line.startswith("msgid_plural "):
            mode = ("pl", 0); cur_id_pl = ast.literal_eval(line[13:])
        elif line.startswith("msgid "):
            flush(); cur_id, cur_id_pl, cur_strs, mode = ast.literal_eval(line[6:]), None, {}, ("id", 0)
        elif line.startswith("msgstr["):
            idx = int(line[7:line.index("]")]); mode = ("str", idx); cur_strs[idx] = ast.literal_eval(line[line.index("]")+2:])
        elif line.startswith("msgstr "):
            mode = ("str", 0); cur_strs[0] = ast.literal_eval(line[7:])
        elif line.startswith('"') and mode:
            val = ast.literal_eval(line)
            if mode[0] == "id": cur_id += val
            elif mode[0] == "pl": cur_id_pl += val
            else: cur_strs[mode[1]] += val
    flush()
    return entries

def compile_mo(po_path, mo_path):
    entries = parse_po(po_path)
    keys = sorted(entries.keys())
    ids = b"".join(k.encode("utf-8") + b"\x00" for k in keys)
    strs = b"".join(entries[k].encode("utf-8") + b"\x00" for k in keys)
    n = len(keys)
    k_off, s_off = 28 + n * 16, 28 + n * 16 + len(ids)
    k_tab, s_tab, ko, so = [], [], k_off, s_off
    for k in keys:
        kb, sb = k.encode("utf-8"), entries[k].encode("utf-8")
        k_tab.append(struct.pack("<II", len(kb), ko)); ko += len(kb) + 1
        s_tab.append(struct.pack("<II", len(sb), so)); so += len(sb) + 1
    mo_path.write_bytes(struct.pack("<Iiiiiii", 0x950412de, 0, n, 28, 28 + n * 8, 0, 0) + b"".join(k_tab) + b"".join(s_tab) + ids + strs)

if __name__ == "__main__":
    s, p = extract()
    write_pot(s, p)
    for po in L10N.rglob("*.po"):
        compile_mo(po, po.with_suffix(".mo"))
    print(f"POT generated ({len(s)} singular, {len(p)} plural) and .mo compiled.")
