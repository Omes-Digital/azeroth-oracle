"""ForeverDB reader: a line parser over the `t[<id>]=<value>` records. Nothing is executed."""
import glob
import hashlib
import os
import re

from .luatable import LuaError, parse_record_line

_HEAD = re.compile(r"^D\.(\w+) = D\.\w+ or \{\}")
_CHUNK = re.compile(r"^;\(function\(\) local t = D\.(\w+)")

# Tables read from the capped addon `ForeverDB` and from the uncapped `ForeverDB_Full`.
# Full holds the uncapped drop, vend, rew, spw lists and `src`; the entity tables (quest,
# npc, qg, qx, qrw, spm, start) exist only in `ForeverDB`. See contract deviation notes.
CAPPED_TABLES = ("quest", "qg", "qx", "qrw", "npc", "spm", "start", "item")
FULL_TABLES = ("drop", "vend", "rew", "spw", "src")


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def read_dir(path, wanted):
    """Return ({table: {key: value}}, {file name: sha256}) for the wanted tables of one addon dir."""
    files = sorted(glob.glob(os.path.join(path, "*.lua")))
    out = {t: {} for t in wanted}
    hashes = {}
    wanted = set(wanted)
    for fn in files:
        hashes[os.path.basename(fn)] = sha256_file(fn)
        cur = None
        with open(fn, "r", encoding="utf-8") as f:
            for line in f:
                if line.startswith("t["):
                    if cur in wanted:
                        rec = parse_record_line(line.rstrip("\n"))
                        if rec is None:
                            raise LuaError("unparsable record line in %s: %r" % (fn, line[:80]))
                        out[cur][rec[0]] = rec[1]
                    continue
                m = _HEAD.match(line) or _CHUNK.match(line)
                if m:
                    cur = m.group(1)
    return out, hashes


def source_bits(root):
    """Bit k = k-th name in the `Sources in priority order:` line of REPORT.md (client = bit 0)."""
    with open(os.path.join(root, "REPORT.md"), "r", encoding="utf-8") as f:
        for line in f:
            m = re.match(r"Sources in priority order:\s*([^()]*?)\s*(?:\(|$)", line)
            if m:
                names = [s.strip() for s in m.group(1).split(",") if s.strip()]
                return {name: i for i, name in enumerate(names)}
    raise LuaError("REPORT.md has no 'Sources in priority order:' line")


def toc_version(root):
    with open(os.path.join(root, "ForeverDB_Full", "ForeverDB_Full.toc"), "r", encoding="utf-8") as f:
        for line in f:
            m = re.match(r"##\s*Version:\s*(\S+)", line)
            if m:
                return m.group(1)
    return None


def licence_files(root):
    return {name: os.path.join(root, "ForeverDB_Full", name)
            for name in ("LICENSE-DATA.txt", "LICENSE-GPL.txt", "LICENSE-pfQuest.txt",
                         "LICENSE-AllTheThings.txt", "LICENSE-DropTables.txt")}
