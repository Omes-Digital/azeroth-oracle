#!/usr/bin/env python3
"""Generate forever_globals.lua (luacheck read_globals) from Blizzard's wow-ui-source.

Usage:
    python3 tools/luacheck/generate_globals.py <wow-ui-source checkout> [git ref] [--out FILE] [--date YYYY-MM-DD]

The default ref is the commit whose version.txt reads the build in
AzerothOracle_Data/manifest.json (the Forever build the game data was baked from). Files are
read through "git archive", so the checkout is never modified.
Python 3.14, standard library only.
"""

import argparse
import datetime
import io
import json
import re
import subprocess
import sys
import tarfile
import xml.etree.ElementTree as ET
from pathlib import Path

# the build the committed game data was baked from; the default ref is the commit of that build
with open(Path(__file__).resolve().parents[2] / "AzerothOracle_Data" / "manifest.json", encoding="utf-8") as _f:
    DEFAULT_VERSION = json.load(_f)["build"]
DOC_DIR = "Interface/AddOns/Blizzard_APIDocumentationGenerated/"

# Names the WoW client puts in the Lua environment that are not defined by any Lua/XML/doc file in the
# tree. Anything the tree already defines is simply merged; this list only guarantees the base set.
# (name -> why it is listed by hand)
BUILTIN_GLOBALS = {
    # Lua 5.1 string/table/math/os aliases that the client exposes as bare globals (C side, undocumented).
    "format": "alias of string.format",
    "strbyte": "alias of string.byte", "strchar": "alias of string.char", "strfind": "alias of string.find",
    "strlen": "alias of string.len", "strlower": "alias of string.lower", "strmatch": "alias of string.match",
    "strrep": "alias of string.rep", "strrev": "alias of string.reverse", "strsub": "alias of string.sub",
    "strupper": "alias of string.upper", "gmatch": "alias of string.gmatch", "gsub": "alias of string.gsub",
    "tinsert": "alias of table.insert", "tremove": "alias of table.remove", "sort": "alias of table.sort",
    "getn": "alias of table.getn", "foreach": "alias of table.foreach", "foreachi": "alias of table.foreachi",
    "date": "alias of os.date", "time": "alias of os.time", "difftime": "alias of os.difftime",
    "abs": "alias of math.abs", "acos": "alias of math.acos", "asin": "alias of math.asin",
    "atan": "alias of math.atan", "atan2": "alias of math.atan2", "ceil": "alias of math.ceil",
    "cos": "alias of math.cos", "deg": "alias of math.deg", "exp": "alias of math.exp",
    "floor": "alias of math.floor", "frexp": "alias of math.frexp", "ldexp": "alias of math.ldexp",
    "log": "alias of math.log", "log10": "alias of math.log10", "max": "alias of math.max",
    "min": "alias of math.min", "mod": "alias of math.fmod", "fmod": "alias of math.fmod",
    "rad": "alias of math.rad", "random": "alias of math.random", "sin": "alias of math.sin",
    "sqrt": "alias of math.sqrt", "tan": "alias of math.tan",
    # Client-defined helpers: C functions without a documentation entry in this build.
    "wipe": "C function clearing a table",
    "strsplit": "C string helper", "strjoin": "C string helper", "strtrim": "C string helper",
    "strconcat": "C string helper", "tostringall": "C helper",
    "hooksecurefunc": "C function (secure hooks)", "issecurevariable": "C function (taint)",
    "securecall": "C function (taint)", "forceinsecure": "C function (taint)",
    "geterrorhandler": "C function", "seterrorhandler": "C function",
    "debugstack": "C debug helper", "debuglocals": "C debug helper",
    "gcinfo": "Lua 5.0 memory helper kept by the client",
    # C-created objects and functions that Blizzard code uses everywhere but no file in the tree defines
    # (found by running luacheck over the whole tree: 374, 311, 37, 132, 41, 32, 60 uses respectively).
    "CreateFrame": "C function; the only CreateFrame in the docs is C_PingSecure.CreateFrame",
    "UIParent": "root frame created by the client",
    "WorldFrame": "3D world frame created by the client",
    "securecallfunction": "C function (taint)", "secureexecuterange": "C function (taint)",
    "issecure": "C function (taint)", "strcmputf8i": "C string compare",
    "_G": "the global table", "_VERSION": "Lua version string",
}
# The bit library the client provides. Fields listed by hand; the library is not in the tree.
BIT_FIELDS = ["arshift", "band", "bnot", "bor", "bxor", "lshift", "mod", "rshift"]

LUA_KEYWORDS = {
    "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "if", "in", "local", "nil",
    "not", "or", "repeat", "return", "then", "true", "until", "while",
}

IDENT = r"[A-Za-z_]\w*"
RE_FUNC = re.compile(r"^function\s+(" + IDENT + r")\s*(?:([.:])\s*(" + IDENT + r"))?", re.M)
RE_ASSIGN = re.compile(r"^(" + IDENT + r")\s*=(?!=)([^\n]*)", re.M)
RE_FIELD_ASSIGN = re.compile(r"^(" + IDENT + r")\s*\.\s*(" + IDENT + r")(?:\s*\.\s*\w+)*\s*=(?!=)([^\n]*)", re.M)
RE_MULTI = re.compile(r"^((?:" + IDENT + r"\s*,\s*)+" + IDENT + r")\s*=(?!=)", re.M)
RE_G_DOT = re.compile(r"^_G\s*\.\s*(" + IDENT + r")\s*=(?!=)", re.M)
RE_G_IDX = re.compile(r"""^_G\s*\[\s*["'](\w+)["']\s*\]\s*=(?!=)""", re.M)
RE_LONG = re.compile(r"(--)?\[(=*)\[.*?\]\2\]", re.S)


def run_git(repo: str, *args: str) -> bytes:
    res = subprocess.run(["git", "-C", repo, *args], capture_output=True, check=False)
    if res.returncode != 0:
        sys.exit(f"git {' '.join(args)} failed: {res.stderr.decode(errors='replace')}")
    return res.stdout


def resolve_ref(repo: str, ref: str | None) -> str:
    if ref:
        return run_git(repo, "rev-parse", ref).decode().strip()
    for sha in run_git(repo, "log", "--format=%H", "-n", "200").decode().split():
        ver = run_git(repo, "show", f"{sha}:version.txt").decode(errors="replace").strip()
        if ver == DEFAULT_VERSION:
            return sha
    sys.exit(f"no commit with version.txt == {DEFAULT_VERSION} in the last 200 commits")


def read_tree(repo: str, sha: str) -> dict[str, str]:
    """All Interface/**.lua and .xml files at the ref, via git archive (working tree untouched)."""
    data = run_git(repo, "archive", "--format=tar", sha, "Interface")
    files: dict[str, str] = {}
    with tarfile.open(fileobj=io.BytesIO(data), mode="r:") as tar:
        for member in tar:
            if member.isfile() and member.name.endswith((".lua", ".xml")):
                files[member.name] = tar.extractfile(member).read().decode("utf-8", errors="replace")
    return files


def strip_long(text: str) -> str:
    return RE_LONG.sub(lambda m: "\n" * m.group(0).count("\n"), text)


def scan_lua(text: str, funcs: set, assigns: set, fields: dict) -> None:
    """Collect file-scope global names. Only column-0 statements count (Blizzard indents nested code)."""
    text = strip_long(text)
    for m in RE_FUNC.finditer(text):
        root, sep, field = m.groups()
        if root in LUA_KEYWORDS:
            continue
        if sep:
            assigns.add(root)
            fields.setdefault(root, set()).add(field)
        else:
            funcs.add(root)
    for m in RE_ASSIGN.finditer(text):
        if m.group(1) not in LUA_KEYWORDS and not m.group(2).rstrip().endswith(","):
            assigns.add(m.group(1))
    for m in RE_FIELD_ASSIGN.finditer(text):
        root, field, rest = m.groups()
        if root not in LUA_KEYWORDS and not rest.rstrip().endswith(","):
            assigns.add(root)
            fields.setdefault(root, set()).add(field)
    for m in RE_MULTI.finditer(text):
        for name in re.split(r"\s*,\s*", m.group(1)):
            if name not in LUA_KEYWORDS:
                assigns.add(name)
    for rx in (RE_G_DOT, RE_G_IDX):
        for m in rx.finditer(text):
            assigns.add(m.group(1))


def parse_doc(text: str, out: dict) -> None:
    """Parse one *Documentation.lua file by tab depth (the generated files are strictly formatted)."""
    namespace = None
    for m in re.finditer(r"^\tNamespace = \"(\w*)\"", text, re.M):
        namespace = m.group(1)
    section = None
    entry: dict | None = None
    entries: list[tuple[str, dict]] = []
    for line in text.split("\n"):
        m = re.match(r"^\t(\w+) =\s*$", line)
        if m:
            if entry is not None:
                entries.append((section, entry))
                entry = None
            section = m.group(1)
            continue
        if section in ("Functions", "Tables"):
            if line == "\t\t{":
                if entry is not None:
                    entries.append((section, entry))
                entry = {}
            else:
                m = re.match(r"^\t\t\t(Name|Type|Namespace) = \"(\w*)\"", line)
                if m and entry is not None:
                    entry[m.group(1)] = m.group(2)
    if entry is not None:
        entries.append((section, entry))
    for sec, e in entries:
        name = e.get("Name")
        if not name:
            continue
        if sec == "Functions" and e.get("Type") == "Function":
            ns = e.get("Namespace", namespace)
            if ns:
                out["ns"].setdefault(ns, set()).add(name)
            else:
                out["funcs"].add(name)
        elif sec == "Tables":
            if e.get("Type") == "Enumeration":
                out["enums"].add(name)
            elif e.get("Type") == "Constants":
                out["constants"].add(name)
    if namespace:
        out["ns"].setdefault(namespace, set())


def scan_xml(text: str, names: set, scripts: list) -> None:
    try:
        root = ET.fromstring(text.encode("utf-8"))
    except ET.ParseError:
        for m in re.finditer(r"""<\w+\s[^>]*?\bname=["']([A-Za-z_]\w*)["'][^>]*>""", text):
            if 'virtual="true"' not in m.group(0) and "$" not in m.group(1):
                names.add(m.group(1))
        return

    def walk(el: ET.Element, parent: str | None) -> None:
        tag = el.tag.rsplit("}", 1)[-1]
        if tag == "Script" and el.text and el.text.strip():
            scripts.append(el.text)
        name = el.get("name")
        resolved = None
        if name:
            virtual = el.get("virtual") == "true"
            if "$parent" in name:
                if parent:
                    name = name.replace("$parent", parent)
                else:
                    name = None
            if name and "$" not in name:
                if tag == "Font" or not virtual:
                    names.add(name)
                if not virtual:
                    resolved = name
        for child in el:
            walk(child, resolved or (parent if not name else None))

    walk(root, None)


def lua_str(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def lua_key(s: str) -> str:
    return s if re.fullmatch(IDENT, s) and s not in LUA_KEYWORDS else f"[{lua_str(s)}]"


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("repo", help="path to the wow-ui-source checkout")
    ap.add_argument("ref", nargs="?", help=f"git ref (default: commit with version.txt {DEFAULT_VERSION})")
    ap.add_argument("--out", default=str(Path(__file__).with_name("forever_globals.lua")))
    ap.add_argument("--date", default=datetime.date.today().isoformat(), help="generation date for the header")
    args = ap.parse_args()

    sha = resolve_ref(args.repo, args.ref)
    version = run_git(args.repo, "show", f"{sha}:version.txt").decode().strip()
    files = read_tree(args.repo, sha)

    docs = {"ns": {}, "funcs": set(), "enums": set(), "constants": set()}
    lua_funcs: set[str] = set()
    lua_assigns: set[str] = set()
    lua_fields: dict[str, set[str]] = {}
    xml_names: set[str] = set()
    scripts: list[str] = []
    for path in sorted(files):
        text = files[path]
        if path.endswith(".xml"):
            scan_xml(text, xml_names, scripts)
        elif path.startswith(DOC_DIR):
            parse_doc(text, docs)
        else:
            scan_lua(text, lua_funcs, lua_assigns, lua_fields)
    import textwrap
    for body in scripts:
        scan_lua(textwrap.dedent(body), lua_funcs, lua_assigns, lua_fields)

    # Enum and Constants are global tables; Lua code adds fields too (Enum.Foo = ..., Constants.Foo = ...).
    enums = docs["enums"] | lua_fields.get("Enum", set())
    constants = docs["constants"] | lua_fields.get("Constants", set())
    namespaces = {k: set(v) | lua_fields.get(k, set()) for k, v in docs["ns"].items()}
    # Extension namespaces of the Lua standard tables are merged into the std tables by luacheck.
    std_ext = {k: namespaces.pop(k) for k in ("string", "table", "math") if k in namespaces}
    builtin = set(BUILTIN_GLOBALS) | {"bit"}
    if "bit" in namespaces:
        BIT = sorted(set(BIT_FIELDS) | namespaces.pop("bit"))
    else:
        BIT = sorted(BIT_FIELDS)

    plain = (docs["funcs"] | lua_funcs | lua_assigns | xml_names | builtin) - set(namespaces) - set(std_ext)
    plain -= {"Enum", "Constants", "bit"}
    plain = {n for n in plain if re.fullmatch(IDENT, n) and n not in LUA_KEYWORDS}

    counts = [
        ("documented namespaces (fields = documented functions)", len(namespaces)),
        ("documented namespace functions", sum(len(v) for v in namespaces.values())),
        ("documented global functions", len(docs["funcs"])),
        ("documented Enum tables", len(enums)),
        ("documented Constants tables", len(constants)),
        ("std extension functions (string/table/math)", sum(len(v) for v in std_ext.values())),
        ("Lua file-scope global functions", len(lua_funcs)),
        ("Lua file-scope global assignments/tables", len(lua_assigns)),
        ("XML named frames/fonts", len(xml_names)),
        ("built-in client globals (hand list)", len(builtin)),
        ("plain global names written", len(plain)),
    ]

    out = io.StringIO()
    w = out.write
    w("-- GENERATED by tools/luacheck/generate_globals.py. Do not edit by hand.\n")
    w("-- Source repo : Blizzard wow-ui-source (Interface tree, branch forever), local clone\n")
    w(f"-- Ref         : {sha}\n")
    w(f"-- Build       : {version}\n")
    w(f"-- Generated   : {args.date}\n")
    w(f"-- Interface files read: {len(files)} (.lua and .xml)\n")
    w("-- Counts:\n")
    for label, n in counts:
        w(f"--   {label}: {n}\n")
    w("--\n-- Shape: array part = plain global names (any field allowed);\n")
    w("-- named part = namespaces { fields = ... } (unknown fields are flagged), Enum, Constants, bit,\n")
    w("-- and string/table/math extension fields under the key _std_extensions (merged by .luacheckrc).\n")
    w("return {\n")
    for n in sorted(plain):
        w(f"\t{lua_str(n)},\n")
    for ns in sorted(namespaces):
        w(f"\t{lua_key(ns)} = {{ fields = {{\n")
        for f in sorted(namespaces[ns]):
            w(f"\t\t{lua_key(f)} = {{}},\n")
        w("\t} },\n")
    w("\tEnum = { fields = {\n")
    for n in sorted(enums):
        w(f"\t\t{lua_key(n)} = {{ other_fields = true }},\n")
    w("\t} },\n")
    w("\tConstants = { fields = {\n")
    for n in sorted(constants):
        w(f"\t\t{lua_key(n)} = {{ other_fields = true }},\n")
    w("\t} },\n")
    w("\tbit = { fields = {\n")
    for f in BIT:
        w(f"\t\t{lua_key(f)} = {{}},\n")
    w("\t} },\n")
    w("\t_std_extensions = {\n")
    for lib in sorted(std_ext):
        w(f"\t\t{lib} = {{\n")
        for f in sorted(std_ext[lib]):
            w(f"\t\t\t{lua_str(f)},\n")
        w("\t\t},\n")
    w("\t},\n")
    w("}\n")

    Path(args.out).write_text(out.getvalue(), encoding="utf-8")
    for label, n in counts:
        print(f"{n:7d}  {label}")
    print(f"wrote {args.out} ({len(out.getvalue())} bytes) from {sha[:7]} build {version}")


if __name__ == "__main__":
    main()
