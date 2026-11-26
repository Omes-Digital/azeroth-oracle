local _, wt = ...
local class = wt.forClass("MAGE")

class.spellsByLevel = {
	[1] = {{id = 1459, cost = 10}},
	[4] = {{id = 5504, cost = 100}, {id = 116, cost = 100}},
	[6] = {
		{id = 1296017, cost = 100},
		{id = 587, cost = 100},
		{id = 2136, cost = 100},
		{id = 143, cost = 100, requiredIds = {133}}
	},
	[8] = {{id = 5143, cost = 200}, {id = 205, cost = 200, requiredIds = {116}}, {id = 118, cost = 200}},
	[10] = {
		{id = 5505, cost = 300, requiredIds = {5504}},
		{id = 7300, cost = 300, requiredIds = {168}},
		{id = 122, cost = 300}
	}
}
