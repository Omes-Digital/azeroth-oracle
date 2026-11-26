local _, wt = ...
local class = wt.forClass("WARRIOR")

-- reduced copy for the bake parser tests
local battleShout = {6673, 5242, 6192, 11549, 11550, 11551}
local charge = {100, 6178, 11578}
local rend = {772, 6546, 6547, 6548, 11572, 11573, 11574}
local thunderClap = {6343, 8198, 8204, 8205, 11580, 11581}
local hamstring = {1715, 7372, 7373}
local heroicStrike = {78, 284, 285, 1608, 11564, 11565, 11566, 11567}
local overpower = {7384, 7887, 11584, 11585}
local shieldBash = {72, 1671, 1672}
local demoralizingShout = {1160, 6190, 11554, 11555, 11556}
local revenge = {6572, 6574, 7379, 11600, 11601}
local mockingBlow = {694, 7400, 7402, 20559, 20560}
local cleave = {845, 7369, 11608, 11609, 20569}
local slam = {1240193, 1464, 8820, 11604, 11605}
local sunderArmor = {7386, 7405, 8380, 11596, 11597}
local execute = {5308, 20658, 20660, 20661, 20662}
local pummel = {6552, 6554}
local intercept = {20252, 20616, 20617}
local bloodthirst = {23881, 23892, 23893, 23894}
local mortalStrike = {12294, 21551, 21552, 21553}
local shieldSlam = {23922, 23923, 23924, 23925}

class.overriddenGroups = {
	battleShout,
	charge,
	rend,
	thunderClap,
	hamstring,
	heroicStrike,
	overpower,
	shieldBash,
	demoralizingShout,
	revenge,
	mockingBlow,
	cleave,
	slam,
	sunderArmor,
	execute,
	pummel,
	intercept,
	bloodthirst,
	mortalStrike,
	shieldSlam
}

class.spellsByLevel = {
	[1] = {{id = 6673, cost = 10}},
	[4] = {{id = 100, cost = 100}, {id = 772, cost = 100}},
	[6] = {{id = 3127, cost = 100}, {id = 6343, cost = 100}},
	[8] = {{id = 1715, cost = 200}, {id = 284, cost = 200, requiredIds = {78}}},
	[10] = {{id = 2687, cost = 700}, {id = 6546, cost = 700, requiredIds = {772}}}
}
