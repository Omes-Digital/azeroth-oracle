-- Loads the hand-made optimiser instances of tests/fixtures/optimiser (format in its index.lua).
--
--   local fixtures = require("tests.lua.optimiser.fixtures")
--   for _, name in ipairs(fixtures.names()) do
--     local fx = fixtures.load(name)
--     local problem = fixtures.problem(fx, "crafts")   -- fresh copy with the objective set
--   end

local M = {}

M.dir = "tests/fixtures/optimiser/"

function M.names()
	return dofile(M.dir .. "index.lua")
end

function M.load(name)
	return dofile(M.dir .. name .. ".lua")
end

-- A fresh problem from a fresh load of the fixture, with `objective` and any overrides applied.
function M.problem(fx, objective, overrides)
	local problem = M.load(fx.name).problem
	problem.objective = objective or problem.objective
	for k, v in pairs(overrides or {}) do
		problem[k] = v
	end
	return problem
end

-- The same problem with its recipes in another order: "reverse" or a rotation by `k`.
function M.reordered(problem, how, k)
	local recipes, n = {}, #problem.recipes
	for i = 1, n do
		if how == "reverse" then
			recipes[i] = problem.recipes[n + 1 - i]
		else
			recipes[i] = problem.recipes[(i - 1 + k) % n + 1]
		end
	end
	local copy = {}
	for key, v in pairs(problem) do
		copy[key] = v
	end
	copy.recipes = recipes
	return copy
end

return M
