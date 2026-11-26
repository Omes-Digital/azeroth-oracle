local _, ns = ...
ns.Rules = ns.Rules or {}
local Rules = ns.Rules

local floor = math.floor

-- Named skill-up rules (contracts 2.2, preflight 06). A rule is `chance(recipe, skill) -> p` in [0, 1] and reads
-- only `recipe.yellow` and `recipe.grey` (the optimiser problem shape, never the baked `y`/`g`). Neither rule reads
-- the rank cap. A recipe without numeric thresholds gets nil, which the optimiser rejects as a bad problem.
Rules.DEFAULT = "classic-linear-v1"

-- Difficulty colour at `skill` for thresholds y (yellow) and g (grey); green starts at floor((y + g) / 2).
function Rules.colour(y, g, skill)
	if skill < y then
		return "orange"
	end
	if skill >= g then
		return "grey"
	end
	if skill < floor((y + g) / 2) then
		return "yellow"
	end
	return "green"
end

local function thresholds(recipe)
	if type(recipe) ~= "table" then
		return nil
	end
	local y, g = recipe.yellow, recipe.grey
	if type(y) ~= "number" or type(g) ~= "number" then
		return nil
	end
	return y, g
end

local rules = {}

-- 1 below yellow, (g - skill) / (g - y) from yellow up to grey, 0 from grey on.
rules["classic-linear-v1"] = function(recipe, skill)
	local y, g = thresholds(recipe)
	if not y or type(skill) ~= "number" then
		return nil
	end
	if skill < y then
		return 1
	end
	if skill >= g then
		return 0
	end
	return (g - skill) / (g - y)
end

local STEP = { orange = 1, yellow = 0.75, green = 0.25, grey = 0 }

-- Orange 1, yellow 0.75, green 0.25, grey 0 by Rules.colour.
rules["classic-step-v1"] = function(recipe, skill)
	local y, g = thresholds(recipe)
	if not y or type(skill) ~= "number" then
		return nil
	end
	return STEP[Rules.colour(y, g, skill)]
end

-- The chance function of a named rule, or nil, err for an unknown name.
function Rules.get(name)
	local rule = type(name) == "string" and rules[name] or nil
	if not rule then
		return nil, { code = "unknown_rule", message = "Unknown skill-up rule: " .. tostring(name) }
	end
	return rule
end
