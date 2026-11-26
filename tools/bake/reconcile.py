"""Reconcile the baked Lua files against the cached client tables and What's Training files.

Independent of the bake on purpose: it imports nothing from tools.bake, reads the emitted
`AzerothOracle_Data/*.lua` record lines with its own parser, reads the CSVs with its own
joins and the What's Training files with its own brace scanner. Last output line:
{"checked":N,"failed":M}
"""
import argparse
import csv
import hashlib
import io
import json
import math
import os
import random
import re
import sys

CACHE = ".cache/wago"  # the only thing shared with the bake: where the CSVs live
FIXED = ((3326, 164, 50, 90), (2668, 164, 120, 150), (19666, 164, 75, 95))
# the thirteen profession skill lines, pinned here so a whole dropped line cannot hide (never derived from the baked file)
PROFESSION_LINES = (40, 129, 164, 165, 171, 182, 185, 186, 197, 202, 333, 356, 393)
# SAF-T Tabs: the client table says EffectBasePointsF = 0 and the game creates one
PINNED_OUTPUT = (1266893, 202, [260784, 1])
CLASS_FILES = ("Druid", "Hunter", "Mage", "Paladin", "Priest", "Rogue", "Shaman", "Warlock", "Warrior")


def sha256_bytes(b):
    return hashlib.sha256(b).hexdigest()


# ---------------------------------------------------------------------------------------------
# baked Lua: parser for the subset the bake emits (numbers, "strings", true/false, tables)

class _Lit:
    def __init__(self, s):
        self.s = s
        self.i = 0

    def ws(self):
        while self.i < len(self.s) and self.s[self.i] in " \t\r\n":
            self.i += 1

    def value(self):
        self.ws()
        c = self.s[self.i]
        if c == "{":
            return self.table()
        if c == '"':
            return self.string()
        m = re.compile(r"-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?").match(self.s, self.i)
        if m:
            self.i = m.end()
            t = m.group(0)
            return float(t) if ("." in t or "e" in t.lower()) else int(t)
        for word, val in (("true", True), ("false", False), ("nil", None)):
            if self.s.startswith(word, self.i):
                self.i += len(word)
                return val
        raise ValueError("bad literal at %d: %r" % (self.i, self.s[self.i:self.i + 40]))

    def string(self):
        self.i += 1
        out = []
        while True:
            c = self.s[self.i]
            if c == '"':
                self.i += 1
                return "".join(out)
            if c == "\\":
                n = self.s[self.i + 1]
                if n.isdigit():
                    m = re.compile(r"\d{1,3}").match(self.s, self.i + 1)
                    out.append(chr(int(m.group(0))))
                    self.i = m.end()
                else:
                    out.append({"n": "\n", "r": "\r", "t": "\t"}.get(n, n))
                    self.i += 2
            else:
                out.append(c)
                self.i += 1

    def table(self):
        self.i += 1
        arr, keyed = [], {}
        while True:
            self.ws()
            c = self.s[self.i]
            if c == "}":
                self.i += 1
                return Table(arr, keyed)
            if c == ",":
                self.i += 1
                continue
            m = re.compile(r"([A-Za-z_]\w*)=").match(self.s, self.i)
            if m:
                self.i = m.end()
                keyed[m.group(1)] = self.value()
                continue
            m = re.compile(r"\[(-?\d+)\]=").match(self.s, self.i)
            if m:
                self.i = m.end()
                keyed[int(m.group(1))] = self.value()
                continue
            arr.append(self.value())


class Table:
    def __init__(self, arr, keyed):
        self.arr, self.keyed = arr, keyed

    def parts(self):
        """(positional entries, named fields) of a table that may mix both, as plain Python."""
        conv = lambda v: v.py() if isinstance(v, Table) else v
        return [conv(v) for v in self.arr], {k: conv(v) for k, v in self.keyed.items()}

    def py(self):
        if self.keyed and not self.arr:
            return {k: v.py() if isinstance(v, Table) else v for k, v in self.keyed.items()}
        if self.arr and not self.keyed:
            return [v.py() if isinstance(v, Table) else v for v in self.arr]
        if not self.arr and not self.keyed:
            return []
        raise ValueError("mixed table")


_REC = re.compile(r"^t\[(-?\d+)\]=(.*)$")
_PROF = re.compile(r"^D\.professions\[(\d+)\]=\{name=")
_CLASS = re.compile(r"^D\.classSpells\.([A-Z]+) = \{\}")


def read_baked(path, handler):
    """Walk one data file, calling handler(context, key, value) per record line."""
    ctx = None
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            m = _PROF.match(line)
            if m:
                ctx = ("prof", int(m.group(1)))
                continue
            m = _CLASS.match(line)
            if m:
                ctx = ("class", m.group(1))
                continue
            m = _REC.match(line)
            if m:
                handler(ctx, int(m.group(1)), _Lit(m.group(2)).value())


def baked_recipes(data):
    out = {}

    def h(ctx, key, val):
        if ctx and ctx[0] == "prof":
            out[(ctx[1], key)] = val.py()
    read_baked(os.path.join(data, "Professions.lua"), h)
    return out


def baked_class_spells(data):
    out = {}

    def h(ctx, key, val):
        if ctx and ctx[0] == "class":
            out.setdefault(ctx[1], []).append(val.parts())
    read_baked(os.path.join(data, "Training.lua"), h)
    return out


# ---------------------------------------------------------------------------------------------
# client CSVs, own reader

def _read_csv(path):
    with open(path, "rb") as f:
        raw = f.read()
    text = raw.decode("utf-8-sig")
    return sha256_bytes(raw), list(csv.DictReader(io.StringIO(text, newline="")))


class Tables:
    def __init__(self, cache, version, manifest):
        self.dir = os.path.join(cache, version)
        self.manifest = manifest
        self.rows = {}
        self.mismatch = []

    def get(self, name):
        if name not in self.rows:
            sha, rows = _read_csv(os.path.join(self.dir, name + ".csv"))
            want = self.manifest.get("tables", {}).get(name, {}).get("sha256")
            if want != sha:
                self.mismatch.append(name)
            self.rows[name] = rows
        return self.rows[name]


def half_up(x):
    return int(math.floor(x + 0.5))


class Expect:
    """Expected recipe values straight from the CSVs, grouped by the key each lookup needs."""

    def __init__(self, tables):
        t = tables
        self.abilities = {}
        for r in t.get("SkillLineAbility"):
            if int(r["SkillupSkillLineID"]) != 0 and int(r["TrivialSkillLineRankHigh"]) > 0:
                key = (int(r["SkillLine"]), int(r["Spell"]))
                if key not in self.abilities or int(r["ID"]) < int(self.abilities[key]["ID"]):
                    self.abilities[key] = r
        self.names = {}
        for r in t.get("SpellName"):
            self.names.setdefault(int(r["ID"]), r["Name_lang"])
        self.reagents = {}
        for r in t.get("SpellReagents"):
            self.reagents.setdefault(int(r["SpellID"]), r)
        self.effects = {}
        for r in t.get("SpellEffect"):
            if r["Effect"] == "24" and r["DifficultyID"] == "0":
                self.effects.setdefault(int(r["SpellID"]), []).append(r)
        learn = {}
        for r in t.get("ItemEffect"):
            if r["TriggerType"] == "6":
                learn.setdefault(r["ID"], []).append(int(r["SpellID"]))
        self.plan_items = {}
        for r in t.get("ItemXItemEffect"):
            for spell in learn.get(r["ItemEffectID"], ()):
                self.plan_items.setdefault(spell, set()).add(int(r["ItemID"]))
        self.sparse = {int(r["ID"]): r for r in t.get("ItemSparse")}

    def recipe(self, line, spell):
        a = self.abilities.get((line, spell))
        if a is None:
            return None
        name = self.names.get(spell)
        exp = {"n": name if name else "Spell %d" % spell,
               "y": int(a["TrivialSkillLineRankLow"]), "g": int(a["TrivialSkillLineRankHigh"]),
               "k": int(a["NumSkillUps"])}
        rr = self.reagents.get(spell)
        exp["r"] = [] if rr is None else [[int(rr["Reagent_%d" % i]), int(rr["ReagentCount_%d" % i])]
                                          for i in range(8) if int(rr["Reagent_%d" % i]) > 0]
        eff = sorted(self.effects.get(spell, []), key=lambda r: (int(r["EffectIndex"]), int(r["ID"])))
        if eff:
            # a created count below 1 is 1 in the game, so a zero in the client table expects 1
            exp["o"] = [int(eff[0]["EffectItemType"]), max(1, half_up(float(eff[0]["EffectBasePointsF"])))]
        best = None
        for item in self.plan_items.get(spell, ()):
            row = self.sparse.get(item)
            if row is None:
                continue
            score = (0 if int(row["BuyPrice"]) > 0 else 1, int(row["RequiredSkillRank"]), item)
            if best is None or score < best[0]:
                best = (score, item, row)
        if best:
            exp["plan"] = {"item": best[1], "skill": int(best[2]["RequiredSkillRank"]),
                           "buy": int(best[2]["BuyPrice"]), "bind": int(best[2]["Bonding"])}
        return exp


# ---------------------------------------------------------------------------------------------
# What's Training files: own brace scanner

def _slurp(path):
    with open(path, "r", encoding="utf-8") as f:
        return f.read()


def strip_comments(text):
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if c == '"' or c == "'":
            j = i + 1
            while j < n and text[j] != c:
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("--", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        else:
            out.append(c)
            i += 1
    return "".join(out)


def block_after(text, start):
    """Text of the {...} block whose opening brace is at `start` (string aware)."""
    depth, i, n = 0, start, len(text)
    while i < n:
        c = text[i]
        if c in "\"'":
            j = i + 1
            while text[j] != c:
                j += 2 if text[j] == "\\" else 1
            i = j
        elif c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return text[start:i + 1]
        i += 1
    raise ValueError("unbalanced braces")


def children(block):
    """The {...} blocks one level inside `block`, in order."""
    out, i = [], 1
    n = len(block)
    while i < n - 1:
        c = block[i]
        if c in "\"'":
            j = i + 1
            while block[j] != c:
                j += 2 if block[j] == "\\" else 1
            i = j
        elif c == "{":
            b = block_after(block, i)
            out.append((i, b))
            i += len(b) - 1
        i += 1
    return out


def depth1_text(block):
    """`block` with every nested {...} replaced by a placeholder, so top-level fields are visible."""
    res, i, n = [], 1, len(block) - 1
    while i < n:
        c = block[i]
        if c == "{":
            b = block_after(block, i)
            res.append("{}")
            i += len(b)
            continue
        if c in "\"'":
            j = i + 1
            while block[j] != c:
                j += 2 if block[j] == "\\" else 1
            res.append(block[i:j + 1])
            i = j + 1
            continue
        res.append(c)
        i += 1
    return "".join(res)


def wt_recipe_rows(path):
    text = strip_comments(_slurp(path))
    m = re.search(r"ns\.Recipes\[(\d+)\]\s*=\s*\{", text)
    line = int(m.group(1))
    block = block_after(text, m.end() - 1)
    rows = {}
    for _, row in children(block):
        d = depth1_text(row)
        spell = int(re.search(r"\bspell\s*=\s*(\d+)", d).group(1))
        skill = int(re.search(r"\bskill\s*=\s*(\d+)", d).group(1))
        cost = re.search(r"\bcost\s*=\s*(\d+)", d)
        src = []
        for cb_i, cb in children(row):
            head = row[:cb_i].rstrip()
            if re.search(r"\bsource\s*=\s*$", head):
                src = [s.lower() for s in re.findall(r'"([^"]*)"', cb)]
        rows[spell] = {"skill": skill, "src": src, **({"cost": int(cost.group(1))} if cost else {})}
    return line, rows


def wt_class_rows(path):
    text = strip_comments(_slurp(path))
    token = re.search(r'forClass\("([A-Z]+)"\)', text).group(1)
    m = re.search(r"class\.spellsByLevel\s*=\s*\{", text)
    block = block_after(text, m.end() - 1)
    rows = {}
    for ci, cb in children(block):
        head = block[:ci].rstrip()
        level = int(re.search(r"\[(\d+)\]\s*=\s*$", head).group(1))
        for _ri, row in children(cb):
            d = depth1_text(row)
            sid = int(re.search(r"\bid\s*=\s*(\d+)", d).group(1))
            cost = int(re.search(r"\bcost\s*=\s*(\d+)", d).group(1))
            req = None
            for qi, qb in children(row):
                if re.search(r"\brequiredIds\s*=\s*$", row[:qi].rstrip()):
                    req = [int(x) for x in re.findall(r"\d+", qb)]
            fac = race = None
            if re.search(r"\braces\s*=", d):
                raise ValueError("%s spell %d: unknown race form in %r" % (path, sid, d))
            if re.search(r"\bfaction\s*=", d):
                m = re.search(r'\bfaction\s*=\s*"(Alliance|Horde)"\s*(?:,|$)', d)
                if m is None:
                    raise ValueError("%s spell %d: unknown faction form in %r" % (path, sid, d))
                fac = m.group(1)
            if re.search(r"\brace\s*=", d):
                m = re.search(r"\brace\s*=\s*(\d+)\s*(?:,|$)", d)
                if m is None:
                    raise ValueError("%s spell %d: unknown race form in %r" % (path, sid, d))
                race = int(m.group(1))
            rows.setdefault((level, sid), []).append({"cost": cost, "req": req or None, "fac": fac, "race": race})
    return token, rows


# ---------------------------------------------------------------------------------------------

def run(data, cache, version, wt_root, sample, seed, wt_sample, class_sample, out=sys.stdout):
    checked = failed = 0
    with open(os.path.join(data, "manifest.json"), "r", encoding="utf-8") as f:
        manifest = json.load(f)
    tables = Tables(cache, version, manifest)
    exp = Expect(tables)
    recipes = baked_recipes(data)
    rng = random.Random(seed)

    def fail(msg):
        nonlocal failed
        failed += 1
        print("FAIL " + msg, file=out)

    def recipe_problems(key):
        base = recipes.get(key)
        want = exp.recipe(*key)
        if base is None:
            return ["recipe %s missing from the baked data" % (key,)], None
        if want is None:
            return ["recipe %s not found in the client tables" % (key,)], None
        got = {k: base[k] for k in ("n", "y", "g", "k", "r", "o", "plan") if k in base}
        if got != want:
            return ["recipe %s baked %s expected %s" % (key, json.dumps(got, sort_keys=True),
                                                       json.dumps(want, sort_keys=True))], want
        return [], want

    def finish(label, problems):
        """One check; it fails at most once however many things are wrong with it."""
        nonlocal checked
        checked += 1
        if problems:
            fail("%s: %s" % (label, "; ".join(problems)))

    keys = sorted(recipes)
    for key in rng.sample(keys, min(sample, len(keys))):
        finish("sample", recipe_problems(key)[0])
    for spell, line, y, g in FIXED:
        problems, want = recipe_problems((line, spell))
        if want is not None and (want["y"], want["g"]) != (y, g):
            problems.append("client table value for %d is %d/%d, pinned %d/%d" % (spell, want["y"], want["g"], y, g))
        base = recipes.get((line, spell))
        if base is not None and (base.get("y"), base.get("g")) != (y, g):
            problems.append("baked value for %d is %s/%s, pinned %d/%d" % (spell, base.get("y"), base.get("g"), y, g))
        finish("fixed", problems)

    # a created count below 1 is 1: one pinned recipe, and no baked output quantity below 1 anywhere
    spell, line, want_o = PINNED_OUTPUT
    base = recipes.get((line, spell))
    problems = []
    if base is None:
        problems.append("pinned output recipe %d/%d missing from the baked data" % (line, spell))
    elif base.get("o") != want_o:
        problems.append("baked output of %d/%d is %s, pinned %s" % (line, spell, base.get("o"), want_o))
    finish("pinned output", problems)
    low = sorted(k for k, v in recipes.items() if "o" in v and v["o"][1] < 1)
    finish("output quantity", ["%d recipes bake an output quantity below 1, first %s" % (len(low), low[:5])] if low else [])

    # every recipe the client tables hold for the profession lines is baked, and nothing else is
    want_keys = {k for k in exp.abilities if k[0] in PROFESSION_LINES}
    missing, extra = sorted(want_keys - set(recipes)), sorted(set(recipes) - want_keys)
    problems = []
    if missing:
        problems.append("%d client recipes are not baked, first %s" % (len(missing), missing[:5]))
    if extra:
        problems.append("%d baked recipes are not in the client tables, first %s" % (len(extra), extra[:5]))
    finish("recipe set", problems)

    # What's Training: recipes
    recipe_dir = os.path.join(wt_root, "Crafting", "Recipes", "Camelot")
    wt_hash_expected = manifest.get("whatstraining", {}).get("sha256", {})

    def check_wt_hash(path):
        rel = os.path.relpath(path, wt_root).replace(os.sep, "/")
        with open(path, "rb") as f:
            sha = sha256_bytes(f.read())
        if wt_hash_expected.get(rel) != sha:
            fail("sha256 of %s does not match manifest.json" % rel)

    wt_rows = {}
    for name in sorted(os.listdir(recipe_dir)):
        if name.endswith(".lua"):
            path = os.path.join(recipe_dir, name)
            check_wt_hash(path)
            line, rows = wt_recipe_rows(path)
            wt_rows[line] = rows
    # every What's Training recipe row that matches a baked recipe is baked as `wt`, and every baked `wt` has a row
    problems = []
    for line in sorted(wt_rows):
        for spell in sorted(wt_rows[line]):
            if (line, spell) in recipes and "wt" not in recipes[(line, spell)]:
                problems.append("recipe %d/%d has a What's Training row but no baked wt" % (line, spell))
    for key in sorted(k for k, v in recipes.items() if "wt" in v):
        if key[1] not in wt_rows.get(key[0], {}):
            problems.append("recipe %d/%d has wt baked but no What's Training row" % key)
    finish("wt coverage", problems[:5] + (["... %d problems" % len(problems)] if len(problems) > 5 else []))
    with_wt = sorted(k for k, v in recipes.items() if "wt" in v)
    for line, spell in rng.sample(with_wt, min(wt_sample, len(with_wt))):
        want = wt_rows.get(line, {}).get(spell)
        got = recipes[(line, spell)]["wt"]
        if want is None:
            finish("wt", ["recipe %d/%d has wt baked but no What's Training row" % (line, spell)])
        else:
            finish("wt", [] if got == want else ["recipe %d/%d baked %s expected %s" % (
                line, spell, json.dumps(got, sort_keys=True), json.dumps(want, sort_keys=True))])

    # What's Training: class spells
    class_dir = os.path.join(wt_root, "Classes", "Camelot")
    wt_class = {}
    for name in CLASS_FILES:
        path = os.path.join(class_dir, name + ".lua")
        check_wt_hash(path)
        token, rows = wt_class_rows(path)
        wt_class[token] = rows
    baked_class = baked_class_spells(data)

    def split(e):
        """A baked class row as (level, id, cost, name, req, fac, race)."""
        arr, named = e
        return (arr[0], arr[1], arr[2], arr[3], arr[4] if len(arr) > 4 else None, named.get("fac"), named.get("race"))

    # the baked class rows are exactly the What's Training rows per class, compared whole: level, id, cost, req,
    # fac and race (the name comes from the client tables and is checked on the sampled rows below)
    def row_key(t):
        return json.dumps(t)

    problems = []
    for token in sorted(set(wt_class) | set(baked_class)):
        want_rows = sorted((row_key((l, i, r["cost"], r["req"], r["fac"], r["race"]))
                            for (l, i), rs in wt_class.get(token, {}).items() for r in rs))
        got_rows = sorted(row_key((t[0], t[1], t[2], t[4], t[5], t[6]))
                          for t in map(split, baked_class.get(token, [])))
        if want_rows != got_rows:
            problems.append("%s: %d baked class rows, %d in What's Training, first difference %s" % (
                token, len(got_rows), len(want_rows), sorted(set(want_rows) ^ set(got_rows))[:3]))
    finish("class rows", problems)

    entries = [(c, i) for c in sorted(baked_class) for i in range(len(baked_class[c]))]
    for c, i in rng.sample(entries, min(class_sample, len(entries))):
        level, sid, cost, name, req, fac, race = split(baked_class[c][i])
        want = wt_class.get(c, {}).get((level, sid))
        spell_name = exp.names.get(sid) or "Spell %d" % sid
        problems = []
        if not want or {"cost": cost, "req": req, "fac": fac, "race": race} not in want:
            problems.append("%s level %d spell %d baked cost %s req %s fac %s race %s expected %s" % (
                c, level, sid, cost, req, fac, race, want))
        if name != spell_name:
            problems.append("%s spell %d baked name %r expected %r" % (c, sid, name, spell_name))
        finish("class", problems)

    for name in tables.mismatch:
        fail("sha256 of cached %s.csv does not match manifest.json" % name)
    return checked, failed


def main(argv=None):
    p = argparse.ArgumentParser(prog="python3 -m tools.bake.reconcile")
    p.add_argument("--version", default=None, help="client build to reconcile against (default: the build in <data>/manifest.json)")
    p.add_argument("--data", default="AzerothOracle_Data")
    p.add_argument("--cache", default=CACHE)
    p.add_argument("--whatstraining", default=".cache/addons/WhatsTraining")
    p.add_argument("--sample", type=int, default=30)
    p.add_argument("--seed", type=int, default=20261123)
    p.add_argument("--wt-sample", type=int, default=10)
    p.add_argument("--class-sample", type=int, default=10)
    a = p.parse_args(argv)
    if a.version is None:
        path = os.path.join(a.data, "manifest.json")
        try:
            with open(path, "r", encoding="utf-8") as f:
                a.version = json.load(f)["build"]
        except (OSError, ValueError, KeyError, TypeError) as e:
            p.error("give --version: %s names no build (%s: %s)" % (path, type(e).__name__, e))
        if not isinstance(a.version, str):
            p.error("give --version: %s names no build" % path)
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+", a.version):
        p.error("the build must look like 1.60.1.71037, got %r" % (a.version,))
    checked, failed = run(a.data, a.cache, a.version, a.whatstraining, a.sample, a.seed, a.wt_sample, a.class_sample)
    print(json.dumps({"checked": checked, "failed": failed}, separators=(",", ":")))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
