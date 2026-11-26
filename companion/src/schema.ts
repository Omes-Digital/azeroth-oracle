// Wire schemas v1 (contract section 5): twin of AzerothOracle/Core/Schema.lua. validate(name, value)
// returns every issue with JSON Pointer paths (rule 4.9); it never throws.

import { codePointLength, compareBytes } from "./json.ts";

export type SchemaName = "card" | "answer" | "snapshot" | "prices" | "ask";
export interface Issue {
  path: string;
  message: string;
}

export const schemaNames: SchemaName[] = ["card", "answer", "snapshot", "prices", "ask"];

type Spec =
  | { t: "any" }
  | { t: "bool" }
  | { t: "int"; min?: number; max?: number; const?: number }
  | { t: "str"; min?: number; max?: number; enum?: string[]; pattern?: RegExp; noControl?: boolean }
  | { t: "arr"; item: Spec; min?: number; max?: number; order?: OrderFn }
  | { t: "obj"; fields: Record<string, Spec>; required: Set<string>; check?: ObjCheck }
  | { t: "ref"; get: () => Spec };

type State = { errors: Issue[]; hidden: Set<string> | null };
type OrderFn = (v: unknown[], path: string, st: State) => void;
type ObjCheck = (v: Record<string, unknown>, path: string, st: State) => void;

const TWO53 = 9007199254740992;

function isInt(v: unknown): v is number {
  return typeof v === "number" && Number.isInteger(v) && v < TWO53 && v > -TWO53;
}

function isObject(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === "object" && !Array.isArray(v);
}

function token(k: string): string {
  return k.replace(/~/g, "~0").replace(/\//g, "~1");
}

function join(path: string, k: string): string {
  return path + "/" + token(k);
}

function own(v: Record<string, unknown>, k: string): unknown {
  return Object.hasOwn(v, k) ? v[k] : undefined;
}

const int = (o: { min?: number; max?: number; const?: number } = {}): Spec => ({ t: "int", ...o });
const str = (o: { min?: number; max?: number; enum?: string[]; pattern?: RegExp; noControl?: boolean } = {}): Spec => ({
  t: "str",
  ...o,
});
const bool = (): Spec => ({ t: "bool" });
const arr = (item: Spec, o: { min?: number; max?: number; order?: OrderFn } = {}): Spec => ({ t: "arr", item, ...o });
const obj = (fields: Record<string, Spec>, required: string[] = [], check?: ObjCheck): Spec => ({
  t: "obj",
  fields,
  required: new Set(required),
  check,
});
const ANY: Spec = { t: "any" };
const EPOCH = int({ min: 0 });

function add(st: State, path: string, message: string): void {
  st.errors.push({ path, message });
}

function dotted(path: string): string {
  return path.replace(/^\//, "").replace(/\//g, ".");
}

function checkString(spec: Extract<Spec, { t: "str" }>, v: unknown, path: string, st: State): void {
  if (typeof v !== "string") return add(st, path, "expected a string");
  const len = codePointLength(v);
  if (len === null) return add(st, path, "not valid UTF-8");
  if (spec.min !== undefined && len < spec.min) add(st, path, `shorter than ${spec.min} chars`);
  if (spec.max !== undefined && len > spec.max) add(st, path, `longer than ${spec.max} chars`);
  if (spec.enum && !spec.enum.includes(v)) add(st, path, "not one of " + spec.enum.join(" "));
  if (spec.pattern && !spec.pattern.test(v)) add(st, path, "does not match " + spec.pattern.source);
  if (spec.noControl && /[\u0000-\u001f\u007f]/.test(v)) add(st, path, "contains a control character");
}

function checkInt(spec: Extract<Spec, { t: "int" }>, v: unknown, path: string, st: State): void {
  if (!isInt(v)) return add(st, path, "expected an integer");
  if (spec.const !== undefined && v !== spec.const) add(st, path, `must be ${spec.const}`);
  if (spec.min !== undefined && v < spec.min) add(st, path, `less than ${spec.min}`);
  if (spec.max !== undefined && v > spec.max) add(st, path, `greater than ${spec.max}`);
}

function check(spec: Spec, v: unknown, path: string, st: State): void {
  if (v === null) return add(st, path, "null is not allowed");
  switch (spec.t) {
    case "any":
      return;
    case "str":
      return checkString(spec, v, path, st);
    case "int":
      return checkInt(spec, v, path, st);
    case "bool":
      if (typeof v !== "boolean") add(st, path, "expected a boolean");
      return;
    case "arr": {
      if (!Array.isArray(v)) return add(st, path, "expected an array");
      if (spec.min !== undefined && v.length < spec.min) add(st, path, `fewer than ${spec.min} items`);
      if (spec.max !== undefined && v.length > spec.max) add(st, path, `more than ${spec.max} items`);
      for (let i = 0; i < v.length; i++) check(spec.item, v[i], `${path}/${i}`, st);
      if (spec.order) spec.order(v, path, st);
      return;
    }
    case "obj": {
      if (!isObject(v)) return add(st, path, "expected an object");
      for (const k of Object.keys(v)) {
        if (!Object.hasOwn(spec.fields, k)) add(st, join(path, k), "unknown field");
      }
      for (const name of Object.keys(spec.fields)) {
        const fv = own(v, name);
        const fpath = join(path, name);
        if (fv === undefined) {
          if (spec.required.has(name) && !(st.hidden && st.hidden.has(dotted(fpath)))) add(st, fpath, "required");
        } else {
          check(spec.fields[name], fv, fpath, st);
        }
      }
      if (spec.check) spec.check(v, path, st);
      return;
    }
    case "ref":
      return check(spec.get(), v, path, st);
  }
}

function ascending(key: string | null, strict = true): OrderFn {
  return (v, path, st) => {
    let prev: number | undefined;
    for (let i = 0; i < v.length; i++) {
      const item = v[i];
      const x = key === null ? item : isObject(item) ? own(item, key) : undefined;
      if (isInt(x)) {
        if (prev !== undefined && (x < prev || (strict && x === prev))) {
          add(st, `${path}/${i}`, "not sorted" + (key !== null ? " by " + key : ""));
        }
        prev = x;
      }
    }
  };
}

// ---------------------------------------------------------------------------------------------
// card (5.1)

const KINDS = [
  "profession", "gear", "whatnext", "snapshot", "price", "lookup", "training", "answer", "pending", "missing",
  "error", "help",
];
const ID = /^[A-Za-z0-9_-]+$/;

const TABLE = obj(
  {
    columns: arr(str({ max: 120 }), { min: 1, max: 12 }),
    rows: arr(arr(str({ max: 120 })), { max: 200 }),
    // optional, one entry a row: the id of the item the row is about (0: none), and a whole percentage the game's
    // window draws as a small bar (-1: none)
    items: arr(int({ min: 0, max: 2147483647 }), { max: 200 }),
    shares: arr(int({ min: -1, max: 100 }), { max: 200 }),
  },
  ["columns", "rows"],
  (v, path, st) => {
    if (!Array.isArray(v.columns) || !Array.isArray(v.rows)) return;
    const nc = v.columns.length;
    for (const field of ["items", "shares"]) {
      const list = v[field];
      if (Array.isArray(list) && list.length !== v.rows.length) {
        add(st, `${path}/${field}`, `has ${list.length} entries, expected one a row: ${v.rows.length}`);
      }
    }
    v.rows.forEach((row, i) => {
      if (Array.isArray(row) && row.length !== nc) {
        add(st, `${path}/rows/${i}`, `row has ${row.length} cells, expected ${nc}`);
      }
    });
  },
);

const SECTION: Spec = obj(
  {
    heading: str({ min: 1, max: 120 }),
    lines: arr(str({ min: 1, max: 400, noControl: true }), { min: 1, max: 60 }),
    table: TABLE,
    columns: arr({ t: "ref", get: () => SECTION }, { min: 2, max: 2 }),
    // optional: how far along, counted; the game's window draws it as a bar under the heading
    progress: obj({ done: int({ min: 0, max: 100000 }), total: int({ min: 1, max: 100000 }) }, ["done", "total"]),
  },
  [],
  (v, path, st) => {
    if (v.lines === undefined && v.table === undefined && v.columns === undefined) {
      add(st, path, "needs lines, table or columns");
    }
    const p = v.progress;
    if (isObject(p) && typeof p.done === "number" && typeof p.total === "number" && p.done > p.total) {
      add(st, `${path}/progress`, "done is more than total");
    }
    if (Array.isArray(v.columns)) {
      v.columns.forEach((inner, i) => {
        if (isObject(inner) && Object.hasOwn(inner, "columns") && inner.columns !== undefined) {
          add(st, `${path}/columns/${i}/columns`, "columns inside columns");
        }
      });
    }
  },
);

/** A spot on a uiMap, x and y in hundredths of a percent: the data of map_show and of tomtom_waypoint. */
const MAP_SPOT: Spec = obj(
  {
    title: str({ min: 1 }),
    map: int(),
    x: int({ min: 0, max: 10000 }),
    y: int({ min: 0, max: 10000 }),
  },
  ["title", "map", "x", "y"],
);

const ACTION_DATA: Record<string, Spec> = {
  auctionator_list: obj(
    {
      name: str({ min: 1, max: 60 }),
      items: arr(obj({ name: str({ min: 1 }), qty: int({ min: 1 }) }, ["name", "qty"]), { min: 1, max: 100 }),
    },
    ["name", "items"],
  ),
  map_show: MAP_SPOT,
  tomtom_waypoint: MAP_SPOT,
  copy: obj({ text: str() }, ["text"]),
  fill: obj({ text: str({ min: 1, max: 500 }) }, ["text"]),
  open_companion: obj({ question: str({ min: 1, max: 500 }) }, ["question"]),
  ask_reload: obj({ question: str({ min: 1, max: 500 }) }, ["question"]),
  load_answer: obj({ id: str({ min: 8, max: 40, pattern: ID }) }, ["id"]),
  scan: obj({ items: arr(int(), { min: 1, max: 80 }) }, ["items"]),
};
const ACTION_REQUIRES: Record<string, string> = { auctionator_list: "Auctionator", tomtom_waypoint: "TomTom" };
const ACTION_TYPES = Object.keys(ACTION_DATA).sort(compareBytes);

const ACTION = obj(
  {
    type: str({ enum: ACTION_TYPES }),
    label: str({ min: 1, max: 40 }),
    requires: str(),
    data: ANY,
  },
  ["type", "label"],
  (v, path, st) => {
    const type = v.type;
    if (typeof type !== "string" || !Object.hasOwn(ACTION_DATA, type)) return;
    const want = ACTION_REQUIRES[type];
    if (want && v.requires !== want) add(st, `${path}/requires`, `must be "${want}"`);
    else if (!want && v.requires !== undefined) add(st, `${path}/requires`, `not used by ${type}`);
    if (v.data === undefined) add(st, `${path}/data`, "required");
    else check(ACTION_DATA[type], v.data, `${path}/data`, st);
  },
);

const SOURCE = obj(
  {
    name: str({ min: 1, max: 120 }),
    build: str(),
    age: int(),
    note: str({ min: 1, max: 200 }),
  },
  ["name"],
);

const REF = obj(
  {
    type: str({ enum: ["item", "spell"] }),
    id: int({ min: 1, max: 2147483647 }),
    name: str({ min: 1, max: 120, noControl: true }),
    quality: int({ min: 0, max: 7 }),
  },
  ["type", "id", "name"],
  (v, path, st) => {
    if (v.type === "spell" && v.quality !== undefined) add(st, `${path}/quality`, "not used by spell");
  },
);

const CARD = obj(
  {
    v: int({ const: 1 }),
    kind: str({ enum: KINDS }),
    title: str({ min: 1, max: 120 }),
    subtitle: str({ min: 1, max: 200 }),
    at: EPOCH,
    sections: arr(SECTION, { max: 30 }),
    actions: arr(ACTION, { max: 8 }),
    sources: arr(SOURCE, { min: 1 }),
    warnings: arr(str({ min: 1, max: 300 }), { max: 20 }),
    refs: arr(REF, { max: 200 }),
  },
  ["v", "kind", "title", "at", "sections", "actions", "sources", "warnings"],
);

// ---------------------------------------------------------------------------------------------
// snapshot (5.2)

// The part `guide`: the player's active RestedXP guide from the current step on, as the game copied it out of
// RestedXP's tables. Ids and counts only; `name` is the guide's title. `truncated`: steps beyond a limit were not
// read. `partial`: every step was read, but a limit cut inside a step, in the flight points or in `accountDone`.
// The helper never sends this part to a model (12.5): it goes to the local tool host with the rest of the snapshot
// and stops there. What a model can receive is the guide check's result card.
const GUIDE_ID = int({ min: 1, max: 2147483647 });
const GUIDE_TAGS = [
  "accept", "turnin", "daily", "dailyturnin", "complete", "collect", "fp", "fly", "hs", "home", "bankdeposit", "bankwithdraw", "xp", "maxlevel",
  "isQuestTurnedIn", "isQuestAvailable", "isQuestComplete", "isQuestNotComplete", "isOnQuest", "isNotOnQuest",
];
const GUIDE = obj(
  {
    at: EPOCH,
    name: str({ max: 80 }),
    current: int({ min: 1, max: 4000 }),
    total: int({ min: 1, max: 4000 }),
    truncated: bool(),
    partial: bool(),
    steps: arr(
      obj(
        {
          i: int({ min: 1, max: 4000 }),
          level: int({ min: 1, max: 1000 }),
          shown: bool(),
          skipped: bool(),
          done: bool(),
          els: arr(
            obj(
              {
                t: str({ enum: GUIDE_TAGS }),
                quest: GUIDE_ID,
                item: GUIDE_ID,
                fp: GUIDE_ID,
                qty: GUIDE_ID,
                obj: GUIDE_ID,
                level: int({ min: 1, max: 1000 }),
                xp: int({ min: 0, max: 2147483647 }),
                bank: bool(),
                account: bool(),
              },
              ["t"],
            ),
            { max: 12 },
          ),
        },
        ["i", "shown", "skipped", "done", "els"],
      ),
      { max: 2500, order: ascending("i") },
    ),
    flights: arr(GUIDE_ID, { max: 600, order: ascending(null) }),
    accountDone: arr(GUIDE_ID, { max: 3000, order: ascending(null) }),
  },
  ["at", "name", "current", "total", "steps", "flights", "accountDone"],
);

// The wider character data (5.2). Every part is optional and carries the time it was read. `items` are item ids
// with their counts, summed by id. A part holds numbers, flags and the game's own names of talent trees, factions
// and professions; mail has no field for a sender, a subject or a text, the guild bank none for a tab's name, a
// member or the log, and `others` none for an account or a BattleTag. The helper sends none of these parts to a
// model (12.5): they go to the local tool host with the rest of the snapshot.
const ITEM_ID = int({ min: 1, max: 2147483647 });
// A name the game cleaned (9.2): 1 to 80 characters, none of them a control character.
const gameName = (max = 80) => str({ min: 1, max, noControl: true });
const stock = (max: number) =>
  arr(obj({ id: ITEM_ID, count: int({ min: 1, max: 2147483647 }) }, ["id", "count"]), { max, order: ascending("id") });
// At the level cap a level needs no experience: the part is { at, resting, cap: true } and holds none of `xp`,
// `max` and `rested`. Below the cap `xp` and `max` are required and there is no `cap`.
const XP = obj(
  {
    at: EPOCH,
    xp: int({ min: 0, max: 2147483647 }),
    max: int({ min: 1, max: 2147483647 }),
    rested: int({ min: 1, max: 2147483647 }),
    resting: bool(),
    cap: bool(),
  },
  ["at", "resting"],
  (v, path, st) => {
    const cap = own(v, "cap");
    if (cap === true) {
      for (const name of ["xp", "max", "rested"]) {
        if (own(v, name) !== undefined) add(st, join(path, name), "not at the level cap");
      }
      return;
    }
    if (cap !== undefined) add(st, join(path, "cap"), "must be true when present");
    for (const name of ["xp", "max"]) {
      const fpath = join(path, name);
      if (own(v, name) === undefined && !(st.hidden && st.hidden.has(dotted(fpath)))) add(st, fpath, "required");
    }
  },
);
const TALENTS = obj(
  {
    at: EPOCH,
    trees: arr(obj({ name: gameName(), points: int({ min: 0, max: 1000 }) }, ["name", "points"]), { max: 8 }),
    taken: arr(
      obj({ spell: ITEM_ID, rank: int({ min: 1, max: 100 }), tree: int({ min: 1, max: 8 }) }, ["spell", "rank"]),
      { max: 150, order: ascending("spell") },
    ),
    truncated: bool(),
  },
  ["at", "trees", "taken"],
);
const REPUTATION = obj(
  {
    at: EPOCH,
    factions: arr(
      obj(
        { id: ITEM_ID, name: gameName(), standing: int({ min: 1, max: 8 }), value: int(), min: int(), max: int() },
        ["id", "name", "standing"],
        (v, path, st) => {
          // the progress of a standing: all three or none
          const n = ["value", "min", "max"].filter((k) => own(v, k) !== undefined).length;
          if (n !== 0 && n !== 3) add(st, path, "value, min and max go together");
        },
      ),
      { max: 150, order: ascending("id") },
    ),
    truncated: bool(),
    collapsed: bool(),
  },
  ["at", "factions"],
);
const ACHIEVEMENTS = obj(
  { at: EPOCH, points: int({ min: 0, max: 2147483647 }), completed: int({ min: 0, max: 2147483647 }) },
  ["at", "points", "completed"],
);
// `late` on bank, mail and guild bank: the window closed while a read still waited, so the last change before
// the close is not in the part (9.3).
const BANK = obj({ at: EPOCH, items: stock(600), truncated: bool(), late: bool() }, ["at", "items"]);
// The player's own auctions: one row per auction, by item. `unit` is the buyout and `bid` the bid per single item,
// `timeLeft` seconds. No auction id, no bidder and no name. `truncated`: the player had more than the addon keeps.
// `partial`: the game did not hand over the whole list.
const COPPER = int({ min: 1 });
const AUCTIONS = obj(
  {
    at: EPOCH,
    items: arr(
      obj(
        { id: ITEM_ID, count: int({ min: 1, max: 2147483647 }), unit: COPPER, bid: COPPER, timeLeft: int({ min: 0, max: 2147483647 }) },
        ["id", "count"],
      ),
      { max: 200, order: ascending("id", false) },
    ),
    partial: bool(),
    truncated: bool(),
  },
  ["at", "items"],
);
const MAIL = obj(
  {
    at: EPOCH,
    mails: int({ min: 0, max: 100000 }),
    money: int({ min: 0 }),
    items: stock(200),
    truncated: bool(),
    partial: bool(),
    late: bool(),
  },
  ["at", "mails", "money", "items"],
);
const GUILD_BANK = obj(
  {
    at: EPOCH,
    tabs: arr(obj({ tab: int({ min: 1, max: 8 }), at: EPOCH, items: stock(1000) }, ["tab", "at", "items"]), {
      min: 1,
      max: 8,
      order: ascending("tab"),
    }),
    truncated: bool(),
    late: bool(),
  },
  ["at", "tabs"],
  (v, path, st) => {
    // at most 1,000 item rows over all tabs, and the part's time is the time of its newest tab
    const tabs = own(v, "tabs");
    if (!Array.isArray(tabs)) return;
    let rows = 0;
    let newest: number | undefined;
    for (const tab of tabs) {
      if (!isObject(tab)) continue;
      const items = own(tab, "items");
      if (Array.isArray(items)) rows += items.length;
      const at = own(tab, "at");
      if (isInt(at) && (newest === undefined || at > newest)) newest = at;
    }
    if (rows > 1000) add(st, `${path}/tabs`, "more than 1000 item rows over all tabs");
    const at = own(v, "at");
    if (newest !== undefined && isInt(at) && at !== newest) add(st, `${path}/at`, "is not the time of the newest tab");
  },
);
const OTHERS = obj(
  {
    at: EPOCH,
    list: arr(
      obj(
        {
          name: gameName(),
          realm: gameName(),
          class: gameName(40),
          level: int({ min: 1, max: 1000 }),
          money: int({ min: 0 }),
          professions: arr(
            obj(
              { skillLine: int(), name: gameName(), skill: int(), max: int() },
              ["skillLine", "name", "skill", "max"],
            ),
            { max: 12, order: ascending("skillLine") },
          ),
          at: EPOCH,
        },
        ["name", "realm", "class", "level", "professions", "at"],
      ),
      { max: 20 },
    ),
    truncated: bool(),
  },
  ["at", "list"],
);

const SNAPSHOT = obj(
  {
    v: int({ const: 1 }),
    synthetic: bool(),
    seq: int({ min: 0 }),
    savedAt: EPOCH,
    client: obj(
      { at: EPOCH, build: int(), version: str(), interface: int(), locale: str() },
      ["at", "build", "version", "interface", "locale"],
    ),
    character: obj(
      {
        at: EPOCH,
        name: str(),
        realm: str(),
        class: str(),
        classId: int(),
        race: str(),
        raceId: int(),
        faction: str({ enum: ["Alliance", "Horde", "Neutral"] }),
        level: int(),
      },
      ["at", "realm", "class", "classId", "race", "raceId", "faction", "level"],
    ),
    money: obj({ at: EPOCH, copper: int() }, ["at", "copper"]),
    zone: obj({ at: EPOCH, mapId: int(), name: str() }, ["at"]),
    professions: obj(
      {
        at: EPOCH,
        list: arr(
          obj(
            { skillLine: int(), name: str(), skill: int(), max: int() },
            ["skillLine", "name", "skill", "max"],
          ),
          { order: ascending("skillLine") },
        ),
      },
      ["at", "list"],
    ),
    recipes: obj(
      {
        bySkillLine: arr(
          obj(
            {
              skillLine: int(),
              at: EPOCH,
              skill: int(),
              partial: bool(),
              known: arr(
                obj(
                  {
                    spell: int(),
                    difficulty: str({ enum: ["orange", "yellow", "green", "grey"] }),
                    skillUps: int(),
                    grey: int({ min: 1 }),
                  },
                  ["spell"],
                ),
                { order: ascending("spell") },
              ),
            },
            ["skillLine", "at", "skill", "partial", "known"],
          ),
          { order: ascending("skillLine") },
        ),
      },
      ["bySkillLine"],
    ),
    trainer: obj(
      {
        bySkillLine: arr(
          obj(
            {
              skillLine: int(),
              at: EPOCH,
              partial: bool(),
              services: arr(
                obj(
                  {
                    name: str(),
                    sub: str(),
                    spell: int(),
                    mapped: str({ enum: ["tooltip", "name", "none"] }),
                    skillReq: int(),
                    levelReq: int(),
                    cost: int(),
                    state: str({ enum: ["available", "unavailable", "used"] }),
                  },
                  ["name", "mapped", "skillReq", "levelReq", "cost", "state"],
                ),
              ),
            },
            ["skillLine", "at", "partial", "services"],
          ),
          { order: ascending("skillLine") },
        ),
      },
      ["bySkillLine"],
    ),
    bags: obj(
      {
        at: EPOCH,
        items: arr(obj({ id: int(), count: int() }, ["id", "count"]), { order: ascending("id") }),
      },
      ["at", "items"],
    ),
    equipped: obj(
      {
        at: EPOCH,
        slots: arr(obj({ slot: int({ min: 1, max: 19 }), id: int(), link: str() }, ["slot", "id"]), {
          order: ascending("slot"),
        }),
      },
      ["at", "slots"],
    ),
    quests: obj(
      {
        at: EPOCH,
        log: arr(
          obj({ id: int(), title: str(), level: int(), complete: bool() }, ["id", "title", "level", "complete"]),
          { order: ascending("id") },
        ),
        completed: arr(int(), { order: ascending(null) }),
      },
      ["at", "log"],
    ),
    spells: obj({ at: EPOCH, known: arr(int(), { order: ascending(null) }) }, ["at", "known"]),
    guide: GUIDE,
    xp: XP,
    talents: TALENTS,
    reputation: REPUTATION,
    achievements: ACHIEVEMENTS,
    bank: BANK,
    mail: MAIL,
    guildBank: GUILD_BANK,
    auctions: AUCTIONS,
    others: OTHERS,
    hidden: arr(str()),
    omitted: arr(str()),
  },
  ["v", "seq", "savedAt", "client", "character", "money", "professions", "bags", "equipped", "quests"],
);

// ---------------------------------------------------------------------------------------------
// price book (5.3)

export const SOURCES = ["scan", "tsm", "auctionator", "vendor", "synthetic"];
// What TradeSkillMaster knows about an item beside the unit price (9.5d), each in copper per single item, `num` a
// number of auctions.
const TSM_FIELDS = ["market", "recent", "historical", "regionMarket", "regionHistorical", "regionSale", "avgSell", "num"];
// What only a public price file knows (12.9): the share of listings that sell and the items sold a day, both in
// thousandths so they stay integers (4.5); 0 is a value here. `from` says where the entry came from.
const TSM_SPEC: Record<string, Spec> = {
  ...Object.fromEntries(TSM_FIELDS.map((name) => [name, int({ min: 1 })])),
  saleRate: int({ min: 0, max: 1000 }),
  soldPerDay: int({ min: 0, max: 1000000000 }),
  from: str({ enum: ["addon", "public"] }),
};
// A row of `region`: the region file's values for an item whose `tsm` entry is not from a price file.
const REGION_VALUES = ["regionMarket", "regionHistorical", "regionSale", "saleRate", "soldPerDay"];

const PRICES = obj(
  {
    v: int({ const: 1 }),
    at: EPOCH,
    realm: str(),
    faction: str(),
    items: arr(
      obj(
        {
          id: int(),
          source: str({ enum: SOURCES }),
          unit: int({ min: 1 }),
          at: EPOCH,
          qty: int(),
          book: arr(obj({ unit: int({ min: 1 }), qty: int() }, ["unit", "qty"]), {
            min: 1,
            max: 50,
            order: ascending("unit", false),
          }),
          basis: str({ enum: ["min", "recent", "market"] }),
          tsm: obj(TSM_SPEC, [], (v, path, st) => {
            if (Object.keys(v).length === 0) add(st, path, "an empty tsm table is left out");
          }),
        },
        ["id", "source", "unit", "at"],
        (v, path, st) => {
          if (v.source !== "scan") {
            if (v.qty !== undefined) add(st, `${path}/qty`, "only scan entries carry qty");
            if (v.book !== undefined) add(st, `${path}/book`, "only scan entries carry book");
          }
          if (v.source !== "tsm") {
            if (v.basis !== undefined) add(st, `${path}/basis`, "only tsm entries carry basis");
            if (v.tsm !== undefined) add(st, `${path}/tsm`, "only tsm entries carry tsm");
          } else if (v.basis === undefined) {
            add(st, `${path}/basis`, "a tsm entry says what its unit is");
          }
        },
      ),
      {
        order: (v, path, st) => {
          let prevId: number | undefined;
          let prevRank = 0;
          for (let i = 0; i < v.length; i++) {
            const e = v[i];
            if (!isObject(e)) continue;
            const id = own(e, "id");
            const rank = typeof e.source === "string" ? SOURCES.indexOf(e.source) + 1 : 0;
            if (isInt(id) && rank > 0) {
              if (prevId !== undefined && (id < prevId || (id === prevId && rank <= prevRank))) {
                add(st, `${path}/${i}`, "not sorted by id and source, or a duplicate (id, source)");
              }
              prevId = id;
              prevRank = rank;
            }
          }
        },
      },
    ),
    region: arr(
      obj({ id: int({ min: 1 }), at: EPOCH, ...Object.fromEntries(REGION_VALUES.map((name) => [name, TSM_SPEC[name]])) }, ["id", "at"], (v, path, st) => {
        if (!REGION_VALUES.some((name) => own(v, name) !== undefined)) add(st, path, "a region row without a value is left out");
      }),
      { min: 1, order: ascending("id") },
    ),
    public: obj(
      {
        region: str({ enum: ["us", "eu", "kr", "tw", "cn"] }),
        realm: str({ enum: ["normal", "pvp", "roleplay", "roleplay-pvp"] }),
        faction: str({ enum: ["Horde", "Alliance"] }),
        // the date of the region file whose figures the entries from the realm file carry
        regionAt: EPOCH,
      },
      ["region", "realm", "faction"],
    ),
  },
  ["v", "at", "items"],
);

// ---------------------------------------------------------------------------------------------
// answer and ask (5.1)

const ANSWER = obj(
  {
    v: int({ const: 1 }),
    answerId: str({ min: 8, max: 40, pattern: ID }),
    createdAt: EPOCH,
    build: str(),
    questionId: str({ min: 8, max: 40, pattern: ID }),
    cards: arr(CARD, { min: 1, max: 10 }),
    // the tools the model used, which the game runs again with its live data (9.8)
    lookups: arr(
      obj(
        { tool: str({ min: 1, max: 40, pattern: /^[a-z_]+$/ }), args: ANY },
        ["tool", "args"],
        (v, path, st) => {
          const a = v.args;
          if (a === null || typeof a !== "object" || Array.isArray(a)) st.errors.push({ path: `${path}/args`, message: "expected an object" });
        },
      ),
      { max: 4 },
    ),
  },
  ["v", "answerId", "createdAt", "build", "cards"],
);

/** The newest turns of a topic (9.8): the player's earlier questions and the answers' text, at most four. */
const THREAD = arr(obj({ question: str({ min: 1, max: 500 }), answer: str({ min: 1, max: 1500 }) }, ["question", "answer"]), { min: 1, max: 4 });

const ASK = obj(
  {
    v: int({ const: 1 }),
    question: str({ min: 1, max: 500 }),
    snapshot: SNAPSHOT,
    // the newest entries of the game's stored price book (9.8): this session's scans, without a reload
    prices: PRICES,
    thread: THREAD,
  },
  ["v", "question", "snapshot"],
);

const SCHEMAS: Record<SchemaName, Spec> = { card: CARD, answer: ANSWER, snapshot: SNAPSHOT, prices: PRICES, ask: ASK };

function hiddenSet(snapshot: unknown): Set<string> | null {
  if (!isObject(snapshot) || !Array.isArray(snapshot.hidden) || snapshot.hidden.length === 0) return null;
  const set = new Set<string>();
  for (const h of snapshot.hidden) if (typeof h === "string") set.add(h);
  return set;
}

/** Issues of a thread on its own (9.8): a pending question in SavedVariables carries one outside an ask payload. */
export function validateThread(value: unknown): Issue[] {
  const st: State = { errors: [], hidden: null };
  check(THREAD, value, "", st);
  st.errors.sort((a, b) => compareBytes(a.path, b.path) || compareBytes(a.message, b.message));
  return st.errors;
}

export function validate(name: SchemaName, value: unknown): Issue[] {
  const spec = Object.hasOwn(SCHEMAS, name) ? SCHEMAS[name] : undefined;
  if (!spec) return [{ path: "", message: `unknown schema ${String(name)}` }];
  const st: State = { errors: [], hidden: null };
  if (name === "snapshot") {
    st.hidden = hiddenSet(value);
  } else if (name === "ask" && isObject(value)) {
    const h = hiddenSet(value.snapshot);
    if (h) st.hidden = new Set([...h].map((k) => "snapshot." + k));
  }
  check(spec, value, "", st);
  st.errors.sort((a, b) => compareBytes(a.path, b.path) || compareBytes(a.message, b.message));
  return st.errors;
}
