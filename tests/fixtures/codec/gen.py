#!/usr/bin/env python3
"""Codec fixtures for the AO1 envelope (docs/contracts.md section 6).

    python3 tests/fixtures/codec/gen.py           # (re)write every generated fixture
    python3 tests/fixtures/codec/gen.py --check   # exit 1 when a committed file differs from what this script makes

This is an independent implementation (Python stdlib only: zlib.crc32, base64.urlsafe_b64encode); it never calls
the Lua or TypeScript codec. Payloads are defined here, written as canonical JSON (`<name>.json`, section 4: sorted
keys, no whitespace, raw UTF-8, no trailing newline) and wrapped into `<name>.ao1` from those bytes. Invalid fixtures
get only `<name>.ao1` (and `<name>.payload` for the bad JSON or schema payloads wrapped in a correct envelope).
Entries of index.json with "source": "in-game" are kept as they are and their files are never touched.
"""

import base64
import json
import os
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
MAX_LEN = 1048576
NOW = 1795392000
BUILD = "1.60.1.70959"

REFERENCE_PAYLOAD = '{"at":1795392000,"items":[{"at":1795392000,"id":2835,"source":"synthetic","unit":40}],"v":1}'
REFERENCE_TEXT = ("AO1.prices.92.f9113fce.eyJhdCI6MTc5NTM5MjAwMCwiaXRlbXMiOlt7ImF0IjoxNzk1MzkyMDAwLCJpZCI6MjgzNSwic291"
                  "cmNlIjoic3ludGhldGljIiwidW5pdCI6NDB9XSwidiI6MX0")


def canonical(value):
    # Python sorts keys by code point; every key here is ASCII, so this is the bytewise order of rule 4.2.
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False).encode("utf-8")


def b64(data):
    return base64.urlsafe_b64encode(data).decode("ascii").rstrip("=")


def envelope(kind, data, length=None, crc=None, body=None):
    length = len(data) if length is None else length
    crc = "%08x" % (zlib.crc32(data) & 0xFFFFFFFF) if crc is None else crc
    body = b64(data) if body is None else body
    return "AO1.%s.%s.%s.%s" % (kind, length, crc, body)


def wrap(text, width=76, sep="\n"):
    return sep.join(text[i:i + width] for i in range(0, len(text), width))


# ------------------------------------------------------------------------------------------------
# payloads

def snapshot():
    return {
        "bags": {"at": NOW, "items": [{"count": 12, "id": 2835}]},
        "character": {"at": NOW, "class": "WARRIOR", "classId": 1, "faction": "Alliance", "level": 24,
                      "name": "Testchar", "race": "Human", "raceId": 1, "realm": "Synthetic"},
        "client": {"at": NOW, "build": 70959, "interface": 16001, "locale": "enUS", "version": "1.60.1"},
        "equipped": {"at": NOW, "slots": [{"id": 3484, "slot": 8}]},
        "money": {"at": NOW, "copper": 154321},
        "professions": {"at": NOW, "list": [{"max": 150, "name": "Blacksmithing", "skill": 95, "skillLine": 164}]},
        "quests": {"at": NOW, "completed": [6],
                   "log": [{"complete": False, "id": 93089, "level": 13, "title": "What Comes Next"}]},
        "recipes": {"bySkillLine": [{"at": NOW, "known": [{"difficulty": "grey", "grey": 95, "skillUps": 1,
                                                            "spell": 19666}],
                                     "partial": False, "skill": 95, "skillLine": 164}]},
        "savedAt": NOW, "seq": 3, "synthetic": True, "v": 1,
    }


def example_card():
    return {
        "actions": [{"data": {"items": [2841, 2842]}, "label": "Scan prices", "type": "scan"}],
        "at": NOW, "kind": "profession",
        "sections": [{"heading": "Summary", "lines": ["Expected gold: 12g 40s"]}],
        "sources": [{"build": BUILD, "name": "Client tables (wago.tools)"}],
        "title": "Blacksmithing 1 to 200", "v": 1,
        "warnings": ["Skill-up rule classic-linear-v1 is an assumption."],
    }


def answer(cards, question_id="q1795392000-7"):
    a = {"answerId": "a1795392042-1", "build": BUILD, "cards": cards, "createdAt": NOW + 42, "v": 1}
    if question_id:
        a["questionId"] = question_id
    return a


def escapes_answer():
    # Every escape class of rule 4.6 plus raw bytes that stay raw (/, |, DEL, non-ASCII, a supplementary character).
    text = ('quote " backslash \\ slash / pipe || bs \b ff \f nl \n cr \r tab \t nul \x00 soh \x01 us \x1f '
            'del \x7f e-acute é han 鍍 emoji \U0001F600 end')
    card = {
        "actions": [{"data": {"text": text}, "label": "Copy é\U0001F600", "type": "copy"}],
        "at": NOW, "kind": "answer",
        "sections": [{"heading": "Übersicht — 鍍冶", "lines": ["Grüße aus Azeroth \U0001F409",
                                                                              "pipe | stays | raw"]},
                     {"table": {"columns": ["Item", "価格"], "rows": [["Bronze Bar", "1g 02s 03c"],
                                                                          ["", "\U0001F4B0"]]}}],
        "sources": [{"name": "Azeroth Oracle", "note": "Built-in answer ✓"}],
        "title": "Smiðja 鍍冶 \U0001F528 escapes",
        "v": 1, "warnings": [],
    }
    return answer([card], question_id=None)


def big_snapshot(target=200 * 1024):
    s = snapshot()
    s.pop("synthetic")
    s["seq"] = 41
    s["bags"]["items"] = [{"count": (i * 7) % 20 + 1, "id": 2000 + i * 3} for i in range(160)]
    s["equipped"]["slots"] = [{"id": 3000 + slot, "link": "item:%d::::::::24" % (3000 + slot), "slot": slot}
                              for slot in range(1, 20)]
    s["quests"]["log"] = [{"complete": i % 3 == 0, "id": 90000 + i, "level": 10 + i % 15,
                           "title": "Synthetic quest %d" % i} for i in range(25)]
    s["spells"] = {"at": NOW, "known": [100, 772, 6673]}
    completed = []
    n = 1
    while True:
        completed.append(n)
        n += 3
        if len(completed) % 500 == 0:
            s["quests"]["completed"] = completed
            if len(canonical(s)) >= target:
                break
    s["quests"]["completed"] = completed
    return s


def guide_snapshot():
    # A snapshot with the part `guide` (5.2). Every id and the name are made up: no step of a real guide is here.
    s = snapshot()
    s["guide"] = {
        "accountDone": [940002],
        "at": NOW,
        "current": 2,
        "flights": [2, 4],
        "name": "Fixture Guide 20-30",
        "partial": True,
        "steps": [
            {"done": False, "els": [{"quest": 940001, "t": "turnin"}, {"quest": 94946, "t": "accept"}], "i": 2,
             "level": 22, "shown": True, "skipped": False},
            {"done": False, "els": [{"obj": 1, "quest": 94946, "t": "complete"},
                                    {"bank": True, "item": 2841, "qty": 20, "quest": 94946, "t": "collect"}],
             "i": 4, "shown": True, "skipped": False},
            {"done": False, "els": [{"fp": 2, "t": "fp"}, {"t": "fly"}, {"t": "hs"}, {"t": "home"}], "i": 5,
             "shown": True, "skipped": True},
            {"done": True, "els": [{"item": 2835, "t": "bankdeposit"}, {"item": 2840, "t": "bankwithdraw"},
                                   {"t": "bankwithdraw"}], "i": 6, "shown": True, "skipped": False},
            {"done": False, "els": [{"level": 26, "t": "xp", "xp": 1500}, {"level": 30, "t": "maxlevel", "xp": 0}],
             "i": 7, "shown": True, "skipped": False},
            {"done": False, "els": [{"account": True, "quest": 940002, "t": "isQuestTurnedIn"},
                                    {"quest": 8, "t": "isOnQuest"}, {"quest": 9, "t": "daily"},
                                    {"quest": 9, "t": "dailyturnin"}], "i": 8, "shown": True, "skipped": False},
            {"done": False, "els": [], "i": 9, "shown": False, "skipped": False},
        ],
        "total": 40,
        "truncated": True,
    }
    return s


def more_snapshot():
    # A snapshot with every part of the wider character data (5.2): xp, talents, reputation, achievements, bank,
    # mail, guildBank and others, each with every optional field at least once. All values are made up.
    s = snapshot()
    s["xp"] = {"at": NOW, "max": 21300, "rested": 6390, "resting": True, "xp": 4200}
    s["talents"] = {
        "at": NOW,
        "taken": [{"rank": 3, "spell": 12282, "tree": 1}, {"rank": 5, "spell": 12319, "tree": 2},
                  {"rank": 5, "spell": 12321}],
        "trees": [{"name": "Arms", "points": 3}, {"name": "Fury", "points": 10}, {"name": "Protection", "points": 0}],
        "truncated": True,
    }
    s["reputation"] = {
        "at": NOW, "collapsed": True,
        "factions": [{"id": 47, "max": 3000, "min": 0, "name": "Ironforge", "standing": 4, "value": 1200},
                     {"id": 72, "max": 9000, "min": 3000, "name": "Stormwind", "standing": 5, "value": 4200},
                     {"id": 87, "max": 0, "min": -36000, "name": "Bloodsail Buccaneers", "standing": 1,
                      "value": -6500},
                     {"id": 910, "name": "Brood of Nozdormu", "standing": 2}],
        "truncated": True,
    }
    s["achievements"] = {"at": NOW, "completed": 14, "points": 120}
    s["bank"] = {"at": NOW - 3600, "items": [{"count": 14, "id": 2841}, {"count": 60, "id": 2842}],
                 "truncated": True}
    s["mail"] = {"at": NOW - 7200, "items": [{"count": 20, "id": 2840}], "mails": 2, "money": 15000,
                 "partial": True, "truncated": True}
    s["guildBank"] = {
        "at": NOW - 600,
        "tabs": [{"at": NOW - 86400, "items": [{"count": 40, "id": 2835}], "tab": 1},
                 {"at": NOW - 600, "items": [], "tab": 3}],
        "truncated": True,
    }
    s["others"] = {
        "at": NOW,
        "list": [{"at": NOW - 86400, "class": "MAGE", "level": 5, "money": 990000, "name": "Bankalt",
                  "professions": [{"max": 150, "name": "Alchemy", "skill": 120, "skillLine": 171}],
                  "realm": "Synthetic"},
                 {"at": NOW - 9 * 86400, "class": "ROGUE", "level": 31, "name": "Otherchar", "professions": [],
                  "realm": "Synthetic"}],
        "truncated": True,
    }
    return s


def auctions_snapshot():
    # The wider snapshot plus the part `auctions` (5.2): the player's own auctions with every optional field at
    # least once, a row with a bid only and a row with no price. All values are made up.
    s = more_snapshot()
    s["auctions"] = {
        "at": NOW - 720,
        "items": [{"count": 20, "id": 2835, "timeLeft": 7200, "unit": 60},
                  {"bid": 850, "count": 10, "id": 2840, "timeLeft": 600, "unit": 900},
                  {"count": 5, "id": 2840, "unit": 950},
                  {"bid": 4000, "count": 1, "id": 2841},
                  {"count": 3, "id": 2842}],
        "partial": True,
        "truncated": True,
    }
    return s


def tsm_prices():
    # A price book with TradeSkillMaster entries (5.3): each `basis`, a full `tsm` table, a partial one and none,
    # beside a scan and an Auctionator entry of the same item in the schema's source order. All values are made up.
    return {
        "at": NOW, "faction": "Alliance", "realm": "Synthetic", "v": 1,
        "items": [
            {"at": NOW - 300, "book": [{"qty": 40, "unit": 880}], "id": 2840, "qty": 40, "source": "scan",
             "unit": 880},
            {"at": NOW, "basis": "min", "id": 2840, "source": "tsm",
             "tsm": {"avgSell": 990, "historical": 900, "market": 1000, "num": 12, "recent": 980,
                     "regionMarket": 1100, "regionSale": 950},
             "unit": 900},
            {"at": NOW - 86400, "id": 2840, "source": "auctionator", "unit": 910},
            {"at": NOW, "basis": "market", "id": 2841, "source": "tsm", "unit": 5000},
            {"at": NOW, "basis": "recent", "id": 2842, "source": "tsm", "tsm": {"num": 1, "recent": 700},
             "unit": 700},
        ],
    }


def public_prices():
    # A price book the helper made from TradeSkillMaster's public price files (5.3): `tsm` entries with
    # `from` = "public" and the two sale figures in thousandths (0 is a value), an entry the TSM addon gave, a scan
    # entry that stays, the `region` rows of items without an entry from a file, and `public`, which names the
    # file. All values are made up.
    return {
        "at": NOW, "faction": "Alliance", "realm": "Synthetic", "v": 1,
        "items": [
            {"at": NOW - 300, "id": 2840, "qty": 40, "source": "scan", "unit": 880},
            {"at": NOW - 7200, "basis": "min", "id": 2840, "source": "tsm",
             "tsm": {"avgSell": 990, "from": "public", "historical": 900, "market": 1000, "num": 12, "recent": 980,
                     "regionHistorical": 1050, "regionMarket": 1100, "regionSale": 950, "saleRate": 412,
                     "soldPerDay": 8200000},
             "unit": 900},
            {"at": NOW - 7200, "basis": "market", "id": 2841, "source": "tsm",
             "tsm": {"from": "public", "saleRate": 0, "soldPerDay": 0}, "unit": 5000},
            {"at": NOW, "basis": "recent", "id": 2842, "source": "tsm", "tsm": {"from": "addon", "recent": 700},
             "unit": 700},
        ],
        "public": {"faction": "Alliance", "realm": "normal", "region": "eu"},
        "region": [
            {"at": NOW - 90000, "id": 2842, "regionMarket": 720, "saleRate": 55},
            {"at": NOW - 90000, "id": 2844, "regionMarket": 400, "regionSale": 380, "saleRate": 1000,
             "soldPerDay": 3100},
        ],
    }


# ------------------------------------------------------------------------------------------------
# fixture table

def fixtures():
    """Returns [(index entry, {filename: bytes})]."""
    out = []

    def valid(name, kind, payload, ao1=None):
        data = canonical(payload)
        text = ao1(envelope(kind, data)) if ao1 else envelope(kind, data)
        out.append(({"kind": kind, "name": name, "valid": True},
                    {name + ".json": data, name + ".ao1": text.encode("ascii")}))
        return data

    def invalid(name, kind, text, error, expect=None, payload=None):
        entry = {"error": error, "kind": kind, "name": name, "valid": False}
        if expect:
            entry["expect"] = expect
        files = {name + ".ao1": text.encode("utf-8")}
        if payload is not None:
            files[name + ".payload"] = payload
        out.append((entry, files))

    ref = valid("valid-prices", "prices", json.loads(REFERENCE_PAYLOAD))
    assert ref.decode("utf-8") == REFERENCE_PAYLOAD, "canonical form of the reference payload changed"
    assert envelope("prices", ref) == REFERENCE_TEXT, "reference vector of section 6 not reproduced"
    valid("valid-snap", "snap", snapshot())
    valid("valid-ask", "ask", {"question": "Where should I level Blacksmithing from 95?", "snapshot": snapshot(),
                               "v": 1})
    valid("valid-ask-thread", "ask", {"question": "And after 150?", "snapshot": snapshot(), "v": 1, "thread": [
        {"question": "Where should I level Blacksmithing from 95?", "answer": "Rough Sharpening Stones to 125.\nThen Copper Chain Belts."},
    ]})
    valid("valid-cards", "cards", answer([example_card()]))
    valid("valid-escapes", "cards", escapes_answer())
    valid("valid-cards-lookups", "cards", dict(answer([example_card()]), lookups=[
        {"tool": "profession_plan", "args": {"profession": "Mining", "target": 150}},
        {"tool": "character_snapshot", "args": {}},
    ]))
    big = valid("valid-snap-200k", "snap", big_snapshot())
    assert 200 * 1024 <= len(big) < 210 * 1024, len(big)
    valid("valid-wrapped", "cards", answer([example_card()]), ao1=wrap)
    valid("valid-wrapped-crlf", "snap", snapshot(), ao1=lambda t: "  " + wrap(t, 76, "\r\n") + "\r\n\t")
    valid("valid-snap-guide", "snap", guide_snapshot())
    valid("valid-snap-more", "snap", more_snapshot())
    valid("valid-snap-auctions", "snap", auctions_snapshot())
    valid("valid-prices-tsm", "prices", tsm_prices())
    valid("valid-prices-public", "prices", public_prices())

    body = b64(ref)
    crc = "%08x" % zlib.crc32(ref)
    invalid("invalid-empty", "prices", " \r\n\t \n", "empty")
    invalid("invalid-not-oracle", "prices", "Hello, this is not an Oracle string.", "not_oracle")
    invalid("invalid-version", "prices", "AO2.prices.92.%s.%s" % (crc, body), "version")
    invalid("invalid-format-fields", "prices", "AO1.prices.92.%s" % crc, "format")
    invalid("invalid-format-extra-field", "prices", "AO1.prices.92.%s.%s.AAAA" % (crc, body), "format")
    invalid("invalid-format-len", "prices", "AO1.prices.092.%s.%s" % (crc, body), "format")
    invalid("invalid-format-crc", "prices", "AO1.prices.92.%s.%s" % (crc.upper(), body), "format")
    invalid("invalid-kind", "prices", "AO1.price.92.%s.%s" % (crc, body), "kind")
    invalid("invalid-wrong-kind", "prices", REFERENCE_TEXT, "wrong_kind", expect="cards")
    invalid("invalid-too-large", "snap", "AO1.snap.1048577.%s.%s" % (crc, body), "too_large")
    invalid("invalid-alphabet", "prices", "AO1.prices.92.%s.%s" % (crc, body[:40] + "+" + body[41:]), "alphabet")
    invalid("invalid-alphabet-padding", "prices", "AO1.prices.92.%s.%s=" % (crc, body), "alphabet")
    odd = body + "A" * ((1 - len(body)) % 4)
    assert len(odd) % 4 == 1
    invalid("invalid-body-length", "prices", "AO1.prices.92.%s.%s" % (crc, odd), "body")
    assert len(body) % 4 == 3 and body[-1] == "0"
    invalid("invalid-body-bits", "prices", "AO1.prices.92.%s.%s" % (crc, body[:-1] + "1"), "body")
    invalid("invalid-truncated", "prices", envelope("prices", ref[:60], length=92, crc=crc), "truncated")
    invalid("invalid-length", "prices", envelope("prices", ref, length=91), "length")
    invalid("invalid-crc", "prices", envelope("prices", ref, crc="%08x" % (zlib.crc32(ref) ^ 1)), "crc")

    def bad_payload(name, kind, raw, error):
        invalid(name, kind, envelope(kind, raw), error, payload=raw)

    bad_payload("invalid-json", "prices", b'{"at":1795392000,"items":[', "json")
    bad_payload("invalid-json-lone-surrogate", "prices",
                b'{"at":1795392000,"items":[],"realm":"Sy\\ud800nthetic","v":1}', "json")
    bad_payload("invalid-json-duplicate-key", "prices", b'{"at":1795392000,"at":1795392001,"items":[],"v":1}', "json")
    bad_payload("invalid-schema", "prices", canonical({"at": NOW, "items": [], "v": 2}), "schema")
    bad_payload("invalid-schema-cards", "cards", canonical(answer([dict(example_card(), title="")])), "schema")
    return out


def build():
    files = {}
    index = []
    for entry, fs in fixtures():
        index.append(entry)
        for name, data in fs.items():
            assert name not in files, name
            files[name] = data
    # keep hand-added in-game fixtures
    index_path = os.path.join(HERE, "index.json")
    if os.path.exists(index_path):
        with open(index_path, "rb") as f:
            for entry in json.loads(f.read().decode("utf-8")):
                if entry.get("source") == "in-game":
                    index.append(entry)
    files["index.json"] = canonical(index)
    return files


def main(argv):
    check = "--check" in argv
    files = build()
    bad = []
    for name, data in sorted(files.items()):
        path = os.path.join(HERE, name)
        if check:
            try:
                with open(path, "rb") as f:
                    current = f.read()
            except OSError:
                current = None
            if current != data:
                bad.append(name)
        else:
            with open(path, "wb") as f:
                f.write(data)
    if check:
        for name in bad:
            print("differs: " + name)
        print("checked %d files, %d differ" % (len(files), len(bad)))
        return 1 if bad else 0
    print("wrote %d files" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
