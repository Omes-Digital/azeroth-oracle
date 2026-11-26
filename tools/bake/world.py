"""ForeverDB filters and joins: npcs, quests, item sources (contract 7.1)."""
import re

from .client import half_up
from .errors import BakeError
from .luatable import LuaTable

BAD_TITLE = re.compile(r"^<|UNUSED|TEST|\(\d+\)")
ALLIANCE = 77 | (1 << 32)
HORDE = 178 | (1 << 33)
MAX_SOURCES = 6


def _num(v):
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    return v


def _arr(t):
    return t.array if isinstance(t, LuaTable) else []


class World:
    def __init__(self, capped, full, bits, client_quests, raid_maps):
        self.cap = capped
        self.full = full
        self.client_quests = client_quests
        self.raid_maps = set(raid_maps)
        need = {"client", "questie", "att"}
        if not need <= set(bits):
            raise BakeError("REPORT.md source list lacks client, questie or att")
        self.mask = sum(1 << bits[n] for n in need)
        self.src = {name: (full["src"].get(name).hash if isinstance(full["src"].get(name), LuaTable) else {})
                    for name in ("quest", "npc", "item")}
        if self.src["quest"].get(2) != 62:
            raise BakeError("ForeverDB src mask of quest 2 is %r, expected 62: the REPORT.md bit order "
                            "assumption no longer holds" % (self.src["quest"].get(2),))
        self.stats = {}

    def _keep(self, kind, ident):
        return (self.src[kind].get(ident, 0) & self.mask) != 0

    # ---- npcs ------------------------------------------------------------------------------------

    def npcs(self):
        spm, spw = self.cap["spm"], self.full["spw"]
        out = {}
        raid_only = set()
        for nid in sorted(self.cap["npc"]):
            row = self.cap["npc"][nid]
            if not self._keep("npc", nid) or not isinstance(row, LuaTable):
                continue
            name = row.get(1)
            if not isinstance(name, str) or name == "":
                continue
            key = "c%d" % nid
            pos = None
            maps = spm.get(key)
            if isinstance(maps, LuaTable):
                for umap in sorted(k for k in maps.hash if isinstance(k, int)):
                    xy = _arr(maps.hash[umap])
                    if len(xy) >= 2 and _num(xy[0]) is not None and _num(xy[1]) is not None:
                        pos = ("u", umap, xy[0], xy[1])
                        break
            groups = spw.get(key)
            if pos is None and isinstance(groups, LuaTable):
                for g in groups.array:
                    a = _arr(g)
                    if len(a) >= 3 and _num(a[0]) is not None and _num(a[1]) is not None and _num(a[2]) is not None:
                        pos = ("w", a[0], half_up(a[1]), half_up(a[2]))
                        break
            if isinstance(groups, LuaTable) and groups.array:
                ms = {_arr(g)[0] for g in groups.array if _arr(g)}
                if ms and ms <= self.raid_maps:
                    raid_only.add(nid)
            if pos is None:
                continue
            out[nid] = {"n": name, "lo": _num(row.get(3)) or 0, "hi": _num(row.get(4)) or 0,
                        "k": pos[0], "map": pos[1], "x": pos[2], "y": pos[3]}
        self.raid_only = raid_only
        return out

    # ---- quests ------------------------------------------------------------------------------------

    def quests(self, npcs):
        cap = self.cap
        start_item = {}
        for item, qid in cap["start"].items():
            if isinstance(qid, int):
                if qid not in start_item or item < start_item[qid]:
                    start_item[qid] = item
        rew_by_quest = {}
        for item, qs in self.full["rew"].items():
            for q in _arr(qs):
                if isinstance(q, int):
                    rew_by_quest.setdefault(q, set()).add(item)
        out = {}
        dropped = {"src": 0, "title": 0, "level": 0, "giver": 0}
        for qid in sorted(cap["quest"]):
            row = cap["quest"][qid]
            if not self._keep("quest", qid):
                dropped["src"] += 1
                continue
            title, level = row.get(1), _num(row.get(2)) or 0
            if not isinstance(title, str) or BAD_TITLE.search(title):
                dropped["title"] += 1
                continue
            if level <= 0:
                dropped["level"] += 1
                continue
            giver = None
            qg = cap["qg"].get(qid)
            for g in _arr(qg):
                if isinstance(g, str) and re.fullmatch(r"c\d+", g) and int(g[1:]) in npcs:
                    n = npcs[int(g[1:])]
                    giver = {"npc": int(g[1:]), "name": n["n"], "k": n["k"], "map": n["map"], "x": n["x"], "y": n["y"]}
                    break
            if giver is None and qid not in start_item:
                dropped["giver"] += 1
                continue
            qx = cap["qx"].get(qid)
            mask = _num(qx.get(1)) if isinstance(qx, LuaTable) else None
            mask = int(mask or 0)
            a, h = bool(mask & ALLIANCE), bool(mask & HORDE)
            side = 1 if (a and not h) else 2 if (h and not a) else 0
            rec = {"n": title, "lvl": int(level), "min": int(_num(row.get(3)) or 0), "side": side}
            zone = _num(qx.get(11)) if isinstance(qx, LuaTable) else None
            if zone and zone > 0:
                rec["zone"] = int(zone)
            elif zone and zone < 0:
                rec["sort"] = int(-zone)
            if giver:
                rec["giver"] = giver
            if qid in start_item:
                rec["start"] = start_item[qid]
            if isinstance(qx, LuaTable):
                pre = _arr(qx.get(3))
                if pre and isinstance(pre[0], int):
                    rec["pre"] = pre[0]
                nxt = _num(qx.get(7))
                if nxt:
                    rec["next"] = int(nxt)
            qrw = cap["qrw"].get(qid)
            rewards = set(rew_by_quest.get(qid, ()))
            if isinstance(qrw, LuaTable):
                for idx in (3, 4):
                    rewards.update(x for x in _arr(qrw.get(idx)) if isinstance(x, int))
                money, xp = _num(qrw.get(1)), _num(qrw.get(2))
                if money:
                    rec["money"] = int(money)
                if xp:
                    rec["xp"] = int(xp)
            if rewards:
                rec["rewards"] = sorted(rewards)
            if qid not in self.client_quests and qid not in cap["qx"]:
                rec["weak"] = True
            out[qid] = rec
        self.stats["quests_dropped"] = dropped
        return out

    # ---- sources ---------------------------------------------------------------------------------------

    def item_sources(self, item, npcs, quests, craft):
        """Ordered source list for one item id (contract 7.1)."""
        out = []
        for spell, sl in craft.get(item, ()):
            out.append({"t": "craft", "spell": spell, "sl": sl})
        fdb_ok = self._keep("item", item)
        if fdb_ok:
            for q in sorted({q for q in _arr(self.full["rew"].get(item)) if isinstance(q, int) and q in quests}):
                out.append({"t": "quest", "q": q})
            for n in sorted({n for n in _arr(self.full["vend"].get(item)) if isinstance(n, int) and n in npcs}):
                out.append({"t": "vendor", "npc": n})
            best = {}
            flat = _arr(self.full["drop"].get(item))
            for i in range(0, len(flat) - 1, 2):
                n, c = flat[i], flat[i + 1]
                if isinstance(n, int) and isinstance(c, int) and n in npcs and n not in self.raid_only:
                    if n not in best or c > best[n]:
                        best[n] = c
            for n, c in sorted(best.items(), key=lambda kv: (-kv[1], kv[0])):
                out.append({"t": "drop", "npc": n, "c": c})
        return out[:MAX_SOURCES]

    def fallback_item(self, item):
        """ForeverDB item row for ids the client ItemSparse export lacks: name and quality only."""
        row = self.cap["item"].get(item)
        if not isinstance(row, LuaTable) or not self._keep("item", item):
            return None
        name = row.get(1)
        if not isinstance(name, str) or name == "":
            return None
        q = _num(row.get(2)) or 0
        return {"n": name, "sell": 0, "buy": 0, "vs": 0, "q": int(q), "fb": True}

    def vendor_sold(self, item):
        return any(isinstance(n, int) for n in _arr(self.full["vend"].get(item)))
