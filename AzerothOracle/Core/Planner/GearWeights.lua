local _, ns = ...
ns.GearWeights = ns.GearWeights or {}
local GearWeights = ns.GearWeights

-- Approximate stat weights per class and role (contract 11.4). They are judgement, not measurement: a stat that is
-- not listed counts for nothing. Stat ids as the baked `gear[id].stats` uses them (ItemModType; unverified on
-- Forever): 3 agility, 4 strength, 5 intellect, 6 spirit, 7 stamina, 12 defense, 13 dodge, 14 parry, 15 block,
-- 31 hit, 32 crit, 35 resilience, 36 haste, 37 expertise, 38 attack power, 41 healing, 42 spell damage, 43 mana per
-- 5 seconds, 45 spell power, 48 block value.
--
-- Armor subclasses (Item.SubclassID of armor): 0 other (rings, necks, trinkets), 1 cloth, 2 leather, 3 mail,
-- 4 plate, 6 shield, 7 libram, 8 idol, 9 totem. Weapon subclasses: 0 axe, 1 two-hand axe, 2 bow, 3 gun, 4 mace,
-- 5 two-hand mace, 6 polearm, 7 sword, 8 two-hand sword, 10 staff, 13 fist, 15 dagger, 16 thrown, 18 crossbow,
-- 19 wand.

local function copyList(list)
	local out = {}
	for i = 1, #list do
		out[i] = list[i]
	end
	return out
end

-- Role templates: stats, armor weight per point of armor, dps weight per point of weapon dps.
local TEMPLATES = {
	tank = {
		stats = { [7] = 1.0, [4] = 0.5, [3] = 0.6, [12] = 1.2, [13] = 1.0, [14] = 1.0, [15] = 0.6, [48] = 0.2,
			[37] = 0.6, [31] = 0.5, [32] = 0.3, [38] = 0.1 },
		armor = 0.04,
		dps = 1.0,
	},
	melee = {
		stats = { [4] = 1.0, [3] = 1.0, [38] = 0.5, [31] = 1.0, [32] = 1.0, [37] = 0.5, [36] = 0.5, [7] = 0.3 },
		armor = 0.02,
		dps = 3.0,
	},
	ranged = {
		stats = { [3] = 1.0, [38] = 0.5, [31] = 1.0, [32] = 1.0, [5] = 0.2, [7] = 0.3, [4] = 0.2 },
		armor = 0.02,
		dps = 3.0,
	},
	caster = {
		stats = { [5] = 1.0, [45] = 1.0, [42] = 1.0, [43] = 0.6, [7] = 0.4, [6] = 0.2, [31] = 1.2, [32] = 0.8 },
		armor = 0.01,
		dps = 0.5,
	},
	healer = {
		stats = { [5] = 1.0, [41] = 1.0, [45] = 0.9, [43] = 1.0, [6] = 0.6, [7] = 0.3, [32] = 0.4 },
		armor = 0.01,
		dps = 0.2,
	},
}

-- Per class: default role, armor and weapon subclasses it can use, the roles it plays, and per-role overrides of
-- single stat weights.
local CLASSES = {
	WARRIOR = {
		default = "melee",
		armorSub = { 3, 4, 6 },
		weaponSub = { 0, 1, 4, 5, 6, 7, 8, 10, 13, 15, 2, 3, 18, 16 },
		roles = { "melee", "tank" },
	},
	PALADIN = {
		default = "melee",
		armorSub = { 3, 4, 6, 7 },
		weaponSub = { 0, 1, 4, 5, 6, 7, 8 },
		roles = { "melee", "tank", "healer" },
	},
	HUNTER = {
		default = "ranged",
		armorSub = { 2, 3 },
		weaponSub = { 0, 1, 6, 7, 8, 10, 13, 15, 2, 3, 18 },
		roles = { "ranged", "melee" },
	},
	ROGUE = {
		default = "melee",
		armorSub = { 2 },
		weaponSub = { 0, 4, 7, 13, 15, 2, 3, 18, 16 },
		roles = { "melee" },
		overrides = { melee = { [3] = 1.2, [4] = 0.6 } },
	},
	PRIEST = {
		default = "healer",
		armorSub = { 1 },
		weaponSub = { 4, 10, 15, 19 },
		roles = { "healer", "caster" },
	},
	SHAMAN = {
		default = "melee",
		armorSub = { 2, 3, 6, 9 },
		weaponSub = { 0, 1, 4, 5, 10, 13, 15 },
		roles = { "melee", "healer", "caster" },
	},
	MAGE = {
		default = "caster",
		armorSub = { 1 },
		weaponSub = { 7, 10, 15, 19 },
		roles = { "caster" },
	},
	WARLOCK = {
		default = "caster",
		armorSub = { 1 },
		weaponSub = { 7, 10, 15, 19 },
		roles = { "caster" },
	},
	DRUID = {
		default = "melee",
		armorSub = { 2, 8 },
		weaponSub = { 4, 5, 6, 10, 13, 15 },
		roles = { "melee", "tank", "healer", "caster" },
	},
}

local function build(class, role)
	local tpl = TEMPLATES[role]
	local stats = {}
	for id, w in pairs(tpl.stats) do
		stats[id] = w
	end
	for id, w in pairs((class.overrides or {})[role] or {}) do
		stats[id] = w
	end
	return {
		stats = stats,
		armor = tpl.armor,
		dps = tpl.dps,
		armorSub = copyList(class.armorSub),
		weaponSub = copyList(class.weaponSub),
		approximate = true,
	}
end

GearWeights.byClass = {}
for file, class in pairs(CLASSES) do
	local roles = {}
	for i = 1, #class.roles do
		roles[class.roles[i]] = build(class, class.roles[i])
	end
	GearWeights.byClass[file] = { default = class.default, roles = roles }
end

GearWeights.ROLES = { "tank", "healer", "melee", "ranged", "caster" }

-- get(classFile, role) -> weights record, or nil for an unknown class, or a role the class does not play.
-- A nil role gives the class's default role.
function GearWeights.get(classFile, role)
	local class = GearWeights.byClass[classFile]
	if not class then
		return nil
	end
	local w = class.roles[role or class.default]
	return w
end

function GearWeights.defaultRole(classFile)
	local class = GearWeights.byClass[classFile]
	return class and class.default or nil
end
