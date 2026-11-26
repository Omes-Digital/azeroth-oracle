"""Client-table joins (contract 7.1, preflight 03): professions, recipes, items, gear, zones, dungeons."""
import difflib
import math
import re

from .errors import BakeError

TRADESKILL_LINES = (185, 129, 356, 40)
PROFESSION_CATEGORY = 11
RAID_MAPS = (249, 309, 409, 469, 509, 531, 533)
QUALITY_NAME = {2: "Good", 3: "Superior", 4: "Epic", 5: "Epic", 6: "Epic"}

# Slot index of RandPropPoints columns by InventoryType (preflight 03 5.4; approximate).
SLOT_INDEX = {1: 0, 4: 0, 5: 0, 7: 0, 15: 0, 17: 0, 20: 0, 25: 0, 26: 0,
              3: 1, 6: 1, 8: 1, 10: 1, 12: 1,
              2: 2, 9: 2, 11: 2, 14: 2, 16: 2, 23: 2,
              13: 3, 21: 3, 22: 3}
# ArmorLocation row per InventoryType (robes use the chest row).
ARMOR_LOCATION = {1: 1, 3: 3, 5: 5, 20: 5, 6: 6, 7: 7, 8: 8, 9: 9, 10: 10, 16: 16}
ARMOR_COLUMN = {1: "Cloth", 2: "Leather", 3: "Mail", 4: "Plate"}
ARMOR_LOCATION_COLUMN = {1: "Clothmodifier", 2: "Leathermodifier", 3: "Chainmodifier", 4: "Platemodifier"}


def half_up(x):
    return int(math.floor(x + 0.5))


def _int(v):
    return int(v) if v not in ("", None) else 0


def _float(v):
    return float(v) if v not in ("", None) else 0.0


class Client:
    def __init__(self, cache):
        self.c = cache
        self._memo = {}

    def _idx(self, table, key, name=None):
        k = (table, key)
        if k not in self._memo:
            d = {}
            for r in self.c.rows(table):
                d.setdefault(_int(r[key]), r)
            self._memo[k] = d
        return self._memo[k]

    # ---- professions and recipes -------------------------------------------------------------

    def spell_names(self):
        if "spellnames" not in self._memo:
            d = {}
            for r in self.c.rows("SpellName"):
                if r["Name_lang"] != "":
                    d[_int(r["ID"])] = r["Name_lang"]
            self._memo["spellnames"] = d
        return self._memo["spellnames"]

    def spell_name(self, spell):
        return self.spell_names().get(spell) or "Spell %d" % spell

    def professions(self):
        """{skillLine: {"name": ..., "recipes": {spell: record}}} for every line with recipes."""
        skill_lines = {}
        for r in self.c.rows("SkillLine"):
            lid = _int(r["ID"])
            if _int(r["ParentSkillLineID"]) != 0:
                continue
            if _int(r["CategoryID"]) == PROFESSION_CATEGORY or lid in TRADESKILL_LINES:
                if "[DNT]" in r["DisplayName_lang"]:
                    continue
                skill_lines[lid] = r["DisplayName_lang"]
        sod_cats = {_int(r["ID"]) for r in self.c.rows("TradeSkillCategory")
                    if r["Name_lang"] == "SEASON OF DISCOVERY"}
        reagents = {}
        for r in self.c.rows("SpellReagents"):
            reagents.setdefault(_int(r["SpellID"]), r)
        outputs = {}
        for r in sorted(self.c.rows("SpellEffect"), key=lambda r: (_int(r["EffectIndex"]), _int(r["ID"]))):
            if _int(r["Effect"]) == 24 and _int(r["DifficultyID"]) == 0:
                outputs.setdefault(_int(r["SpellID"]), r)
        learn_spell = {}
        for r in self.c.rows("ItemEffect"):
            if _int(r["TriggerType"]) == 6:
                learn_spell[_int(r["ID"])] = _int(r["SpellID"])
        plan_items = {}
        for r in self.c.rows("ItemXItemEffect"):
            spell = learn_spell.get(_int(r["ItemEffectID"]))
            if spell is not None:
                plan_items.setdefault(spell, []).append(_int(r["ItemID"]))
        sparse = self._idx("ItemSparse", "ID")

        by_line = {}
        for r in sorted(self.c.rows("SkillLineAbility"), key=lambda r: _int(r["ID"])):
            line = _int(r["SkillLine"])
            if line not in skill_lines:
                continue
            if _int(r["SkillupSkillLineID"]) == 0 or _int(r["TrivialSkillLineRankHigh"]) <= 0:
                continue
            by_line.setdefault(line, {}).setdefault(_int(r["Spell"]), r)  # lowest ID wins

        out = {}
        for line in sorted(by_line):
            recipes = {}
            for spell in sorted(by_line[line]):
                a = by_line[line][spell]
                y = _int(a["TrivialSkillLineRankLow"])
                g = _int(a["TrivialSkillLineRankHigh"])
                rec = {"n": self.spell_name(spell), "y": y, "g": g, "k": _int(a["NumSkillUps"]),
                       "sla": _int(a["ID"]), "cat": _int(a["TradeSkillCategoryID"])}
                if _int(a["AcquireMethod"]) != 0:
                    rec["acq"] = _int(a["AcquireMethod"])
                reag = reagents.get(spell)
                rl = []
                if reag is not None:
                    for i in range(8):
                        item = _int(reag["Reagent_%d" % i])
                        if item > 0:
                            rl.append([item, _int(reag["ReagentCount_%d" % i])])
                rec["r"] = rl
                eff = outputs.get(spell)
                if eff is not None:
                    # the game clamps a created count below 1 to 1 (contract 7.1)
                    rec["o"] = [_int(eff["EffectItemType"]), max(1, half_up(_float(eff["EffectBasePointsF"])))]
                cands = []
                for item in sorted(set(plan_items.get(spell, []))):
                    row = sparse.get(item)
                    if row is not None:
                        cands.append((0 if _int(row["BuyPrice"]) > 0 else 1, _int(row["RequiredSkillRank"]), item, row))
                if cands:
                    cands.sort(key=lambda c: c[:3])
                    row = cands[0][3]
                    rec["plan"] = {"item": cands[0][2], "skill": _int(row["RequiredSkillRank"]),
                                   "buy": _int(row["BuyPrice"]), "bind": _int(row["Bonding"])}
                if rec["cat"] in sod_cats:
                    rec["sod"] = True
                if y > g:
                    rec["suspect"] = True
                recipes[spell] = rec
            out[line] = {"name": skill_lines[line], "recipes": recipes}
        return out

    # ---- items ---------------------------------------------------------------------------------

    def item_row(self, item):
        return self._idx("ItemSparse", "ID").get(item)

    def item_class(self, item):
        return self._idx("Item", "ID").get(item)

    def item_record(self, item):
        r = self.item_row(item)
        if r is None:
            return None
        return {"n": r["Display_lang"], "sell": _int(r["SellPrice"]), "buy": _int(r["BuyPrice"]),
                "vs": _int(r["VendorStackCount"]), "q": _int(r["OverallQualityID"])}

    def gear_candidates(self):
        """Item ids of class 2 or 4 with InventoryType > 0, quality >= 2, required level <= 60."""
        items = self._idx("Item", "ID")
        out = []
        for item, r in sorted(self._idx("ItemSparse", "ID").items()):
            it = items.get(item)
            if it is None or _int(it["ClassID"]) not in (2, 4):
                continue
            if _int(r["InventoryType"]) <= 0 or _int(r["OverallQualityID"]) < 2:
                continue
            if _int(r["RequiredLevel"]) > 60:
                continue
            out.append(item)
        return out

    def gear_record(self, item):
        r = self.item_row(item)
        it = self.item_class(item)
        inv = _int(r["InventoryType"])
        q = _int(r["OverallQualityID"])
        ilvl = _int(r["ItemLevel"])
        cls = _int(it["ClassID"])
        sub = _int(it["SubclassID"])
        rec = {"n": r["Display_lang"], "slot": inv, "lvl": _int(r["RequiredLevel"]), "ilvl": ilvl, "q": q,
               "cls": cls, "sub": sub}
        stats = []
        rpp = self._idx("RandPropPoints", "ID").get(ilvl)
        slot = SLOT_INDEX.get(inv)
        if rpp is not None and slot is not None and q in QUALITY_NAME:
            points = _float(rpp["%sF_%d" % (QUALITY_NAME[q], slot)])
            for i in range(10):
                stat = _int(r["StatModifier_bonusStat_%d" % i])
                pct = _int(r["StatPercentEditor_%d" % i])
                if stat >= 0 and pct != 0:
                    value = half_up(pct / 10000.0 * points)
                    if value != 0:
                        stats.append([stat, value])
        rec["stats"] = stats
        armor = self._armor(cls, sub, inv, ilvl, q)
        if armor:
            rec["armor"] = armor
        delay = _int(r["ItemDelay"])
        if cls == 2:
            dps = self._dps(sub, inv, ilvl, q)
            if dps:
                rec["dps"] = round(dps + 1e-9, 1)
            if delay > 0:
                rec["speed"] = delay
        allow = _int(r["AllowableClass"])
        if allow != -1:
            rec["classes"] = allow
        return rec

    def _armor(self, cls, sub, inv, ilvl, q):
        if cls != 4:
            return 0
        if sub == 6:  # shield
            row = self._idx("ItemArmorShield", "ItemLevel").get(ilvl)
            return half_up(_float(row["Quality_%d" % q])) if row else 0
        col = ARMOR_COLUMN.get(sub)
        loc = ARMOR_LOCATION.get(inv)
        if col is None or loc is None:
            return 0
        tot = self._idx("ItemArmorTotal", "ItemLevel").get(ilvl)
        qual = self._idx("ItemArmorQuality", "ID").get(ilvl)
        lrow = self._idx("ArmorLocation", "ID").get(loc)
        if tot is None or qual is None or lrow is None:
            return 0
        return half_up(_float(tot[col]) * _float(qual["Qualitymod_%d" % q]) * _float(lrow[ARMOR_LOCATION_COLUMN[sub_to_col(sub)]]))

    def _dps(self, sub, inv, ilvl, q):
        if inv == 17:
            table = "ItemDamageTwoHandCaster" if sub == 10 else "ItemDamageTwoHand"
        elif inv in (13, 21, 22):
            table = "ItemDamageOneHand"
        else:
            return 0.0  # ranged and thrown have no damage table in the exports
        row = self._idx(table, "ItemLevel").get(ilvl)
        return _float(row["Quality_%d" % q]) if row else 0.0

    # ---- zones and dungeons --------------------------------------------------------------------

    def area_names(self):
        return {_int(r["ID"]): r["AreaName_lang"] for r in self.c.rows("AreaTable")}

    def uimap_names(self):
        return {_int(r["ID"]): r["Name_lang"] for r in self.c.rows("UiMap")}

    def area_candidates(self):
        """{mapId: [(areaId, parentAreaId)]} for every AreaTable row, for the data-driven dungeon area."""
        out = {}
        for r in self.c.rows("AreaTable"):
            out.setdefault(_int(r["ContinentID"]), []).append((_int(r["ID"]), _int(r["ParentAreaID"])))
        return out

    def dungeons(self):
        areas = {}
        for r in self.c.rows("AreaTable"):
            if _int(r["ParentAreaID"]) == 0:
                cont = _int(r["ContinentID"])
                aid = _int(r["ID"])
                if cont not in areas or aid < areas[cont]:
                    areas[cont] = aid
        tuning = {_int(r["ID"]): _int(r["MinLevelSquish"]) for r in self.c.rows("ContentTuning")}
        lfg = [(norm(r["Name_lang"]), tuning.get(_int(r["ContentTuningID"]), 0))
               for r in self.c.rows("LFGDungeons") if _int(r["TypeID"]) == 0]
        out = {}
        for r in self.c.rows("Map"):
            itype = _int(r["InstanceType"])
            name = r["MapName_lang"]
            if itype not in (1, 2) or name.startswith("<") or "test" in name.lower():
                continue
            mid = _int(r["ID"])
            rec = {"n": name}
            if itype == 2 or mid in RAID_MAPS:
                rec["raid"] = True
            levels = [lvl for ln, lvl in lfg if lvl > 0 and name_match(norm(name), ln)]
            if levels:
                rec["lvl"] = min(levels)
            if mid in areas:
                rec["area"] = areas[mid]
            out[mid] = rec
        return out

    def quest_ids(self):
        return {_int(r["ID"]) for r in self.c.rows("QuestV2")}


def resolve_dungeon_areas(dungeons, candidates, zone_counts, zone_names):
    """Set dungeons[mapId]["area"] to the candidate area whose id is the zone of the most quests.

    Ties: ParentAreaID = 0 first, then lowest id. With no quest on any candidate the old rule's
    value (already in the record) stays, unless the dungeon name equals exactly one zone name that
    some quests carry. Returns [(mapId, name, area, quests)] for the bake's table."""
    rows = []
    for mid in sorted(dungeons):
        rec = dungeons[mid]
        cands = candidates.get(mid, [])
        if cands:
            best = min(cands, key=lambda c: (-zone_counts.get(c[0], 0), c[1] != 0, c[0]))
            if zone_counts.get(best[0], 0) > 0:
                rec["area"] = best[0]
        if not any(zone_counts.get(c[0], 0) > 0 for c in cands):
            named = [z for z in zone_counts if zone_names.get(z) == rec["n"]]
            if len(named) == 1:
                rec["area"] = named[0]
        rows.append((mid, rec["n"], rec.get("area"), zone_counts.get(rec.get("area"), 0)))
    return rows


def sub_to_col(sub):
    return sub


def norm(s):
    s = re.sub(r"[^a-z0-9]", "", s.lower())
    return s[3:] if s.startswith("the") else s


def name_match(a, b):
    if not a or not b:
        return False
    if a == b or a in b or b in a:
        return True
    return difflib.SequenceMatcher(None, a, b).ratio() >= 0.9
