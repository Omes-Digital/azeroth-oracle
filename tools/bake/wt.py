"""What's Training extraction (contract 7.3): parsed, never executed."""
import glob
import hashlib
import os
import re

from .errors import BakeError
from .luatable import LuaTable, Opaque, parse_table_assignment, LuaError

CLASS_FILES = ("Druid", "Hunter", "Mage", "Paladin", "Priest", "Rogue", "Shaman", "Warlock", "Warrior")
RECIPE_DIR = os.path.join("Crafting", "Recipes", "Camelot")
CLASS_DIR = os.path.join("Classes", "Camelot")
FACTIONS = ("Alliance", "Horde")


def _int(v, what, where):
    if isinstance(v, bool) or not isinstance(v, int):
        raise BakeError("%s: %s is not an integer: %r" % (where, what, v))
    return v


def _read(path):
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def _sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        h.update(f.read())
    return h.hexdigest()


def read_recipe_file(path):
    """Return (skillLine, [row LuaTable, ...]) from `ns.Recipes[<skillLine>] = { ... }`."""
    text = _read(path)
    m = re.search(r"^[ \t]*ns\.Recipes\[(\d+)\][ \t]*=[ \t]*\{", text, re.M)
    if m is None:
        raise BakeError("%s: no `ns.Recipes[<skillLine>] = {` assignment" % path)
    skill_line = int(m.group(1))
    try:
        table = parse_table_assignment(text, "ns.Recipes[%d]" % skill_line)
    except LuaError as e:
        raise BakeError("%s: %s" % (path, e)) from None
    if table is None:
        raise BakeError("%s: assignment not found" % path)
    return skill_line, table.array


def recipe_rows(path):
    """Validated rows: [{spell, skill, cost?, source}] of one recipe file."""
    skill_line, rows = read_recipe_file(path)
    out = []
    for i, row in enumerate(rows):
        where = "%s row %d" % (path, i + 1)
        if not isinstance(row, LuaTable):
            raise BakeError("%s: not a table" % where)
        spell = _int(row.hash.get("spell"), "spell", where)
        skill = _int(row.hash.get("skill"), "skill", where)
        rec = {"spell": spell, "skill": skill}
        if "cost" in row.hash:
            rec["cost"] = _int(row.hash["cost"], "cost", where)
        src = row.hash.get("source")
        srcs = []
        if isinstance(src, LuaTable):
            for s in src.array:
                if not isinstance(s, str):
                    raise BakeError("%s: source entry is not a string: %r" % (where, s))
                srcs.append(s.lower())
        elif src is not None:
            raise BakeError("%s: source is not a table" % where)
        rec["source"] = srcs
        out.append(rec)
    return skill_line, out


# Keys a class spell row may carry. `requiredTalentId` and `skills` are read by What's Training's own filters and
# are not baked (contracts 7.3); every other key fails the bake.
CLASS_ROW_KEYS = frozenset(("id", "cost", "requiredIds", "requiredTalentId", "skills", "faction", "race"))


def class_spells(path):
    """Return (CLASSFILE, [(level, id, cost, req or None, faction or None, race or None)]) from a class file.

    `faction` is "Alliance" or "Horde" and `race` an integer race id; any other form fails the bake.
    """
    text = _read(path)
    m = re.search(r'wt\.forClass\("([A-Z]+)"\)', text)
    if m is None:
        raise BakeError("%s: no wt.forClass(\"<CLASSFILE>\")" % path)
    token = m.group(1)
    try:
        table = parse_table_assignment(text, "class.spellsByLevel")
    except LuaError as e:
        raise BakeError("%s: %s" % (path, e)) from None
    if table is None:
        raise BakeError("%s: no class.spellsByLevel assignment" % path)
    rows = []
    if table.array:
        raise BakeError("%s: spellsByLevel has positional entries" % path)
    for level, group in table.hash.items():
        where = "%s level %r" % (path, level)
        _int(level, "level key", where)
        if not isinstance(group, LuaTable):
            raise BakeError("%s: not a table" % where)
        for j, row in enumerate(group.array):
            w = "%s entry %d" % (where, j + 1)
            if not isinstance(row, LuaTable):
                raise BakeError("%s: not a table" % w)
            # a key the bake does not know could be a restriction (What's Training also has `races = {...}`):
            # stop rather than bake the row without it
            extra = sorted(str(k) for k in row.hash if k not in CLASS_ROW_KEYS)
            if extra or row.array:
                raise BakeError("%s: unsupported keys %s%s" % (
                    w, extra, " and positional entries" if row.array else ""))
            sid = _int(row.hash.get("id"), "id", w)
            cost = _int(row.hash.get("cost"), "cost", w)
            req = None
            r = row.hash.get("requiredIds")
            if r is not None:
                if not isinstance(r, LuaTable):
                    raise BakeError("%s: requiredIds is not a table" % w)
                req = [_int(x, "requiredIds entry", w) for x in r.array]
            fac = row.hash.get("faction")
            if fac is not None and fac not in FACTIONS:
                raise BakeError("%s: faction is not \"Alliance\" or \"Horde\": %r" % (w, fac))
            race = row.hash.get("race")
            if race is not None:
                _int(race, "race", w)
                if race <= 0:
                    raise BakeError("%s: race is not a positive race id: %r" % (w, race))
            rows.append((level, sid, cost, req or None, fac, race))
    rows.sort(key=lambda r: (r[0], r[1]))
    return token, rows


def load(root, class_names=CLASS_FILES):
    """Read every needed file. Returns a dict with recipes by skillLine, classes, file hashes."""
    recipes = {}
    hashes = {}
    for path in sorted(glob.glob(os.path.join(root, RECIPE_DIR, "*.lua"))):
        skill_line, rows = recipe_rows(path)
        if skill_line in recipes:
            raise BakeError("%s: duplicate skill line %d" % (path, skill_line))
        recipes[skill_line] = rows
        hashes[os.path.relpath(path, root).replace(os.sep, "/")] = _sha(path)
    classes = {}
    for name in class_names:
        path = os.path.join(root, CLASS_DIR, name + ".lua")
        if not os.path.exists(path):
            raise BakeError("missing class file %s" % path)
        token, rows = class_spells(path)
        classes[token] = rows
        hashes[os.path.relpath(path, root).replace(os.sep, "/")] = _sha(path)
    if not recipes:
        raise BakeError("no recipe files under %s" % os.path.join(root, RECIPE_DIR))
    return {"recipes": recipes, "classes": classes, "hashes": hashes}


def attach(professions, wt_recipes):
    """Add `wt` to baked recipes (in place). Returns (matched, unmatched)."""
    matched = 0
    unmatched = 0
    for skill_line, rows in sorted(wt_recipes.items()):
        prof = professions.get(skill_line)
        for row in rows:
            rec = prof["recipes"].get(row["spell"]) if prof else None
            if rec is None:
                unmatched += 1
                continue
            wt = {"skill": row["skill"]}
            if "cost" in row:
                wt["cost"] = row["cost"]
            wt["src"] = list(row["source"])
            rec["wt"] = wt
            matched += 1
    return matched, unmatched
