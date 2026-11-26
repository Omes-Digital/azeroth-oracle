# Profession optimiser: the model

This is the contract for `AzerothOracle/Core/Planner/Optimiser.lua` and for the exhaustive
search in the tests. The two are written independently from this page, by different agents
(unit C and checker X in `docs/contracts.md` section 1). If they disagree, one
of them does not follow the page.

The optimiser is pure mathematics over a `problem` table. It knows nothing about the game,
the baked data or the snapshot. `Planner/ProfessionProblem.lua` builds the problem from those
and `Planner/Profession.lua` turns the solution into a result card.

## Problem

```lua
problem = {
  from = 1,            -- current skill (integer)
  to = 200,            -- target skill (integer, > from)
  objective = "gold",  -- or "crafts"
  recipes = {          -- array
    { id = 3320,           -- recipe spell id (unique)
      learnAt = 1,         -- lowest skill at which the recipe can be used
      yellow = 15, grey = 55,
      skillUps = 1,        -- points gained per successful craft; integer >= 1, else the problem is rejected
      learnCost = 0,       -- copper, paid once, 0 when already known
      known = true,        -- already in the learned set at the start
      reagents = { { item = 2835, qty = 1 } },
      output = { item = 2862, qty = 1 },   -- or nil
    },
  },
  price  = { [2835] = 40 },   -- copper per unit to buy; absent = cannot be bought
  vendor = { [2862] = 3 },    -- copper per unit when sold to a vendor; absent = 0
  chance = function(recipe, skill) return p end,  -- skill-up chance in [0, 1]
  forced = nil,        -- optional { [skill] = recipeId }: only that recipe may be used at that skill
  epsilon = 0,         -- dominance slack per comparison, in objective units (0 = exact)
  maxLabels = nil,     -- optional cap on labels kept per skill value (nil = no cap)
  maxWork = nil,       -- optional work budget, integer >= 1 (nil = run to the end); see "Work budget"
  checkpoint = nil,    -- optional function called often, so a host can yield: no long stretch of work
                       -- between two calls (the tests bound it in VM instructions); the result never depends on it
}
```

Everything is in copper. Fractions are allowed everywhere: the model works in expected
quantities.

## Policy

A plan chooses, for every skill value `s` it visits from `from` up to (not including) `to`:

1. one recipe `r` with `r.learnAt <= s` and `chance(r, s) > 0` (and `r.id == forced[s]` when
   `forced[s]` is set), crafted again and again until the skill rises;
2. optionally, a set of *makers* to learn at this step. A maker is a recipe whose output item
   is needed, directly or through other makers, by the reagents of `r`. A maker may be learned
   at `s` only when its `learnAt <= s` and it is not yet in the learned set.

Nothing else is a decision. Supply of reagents follows fixed rules (below).

## State

- `skill`
- `learned`: set of recipe ids. Starts as every recipe with `known = true`.
- `inv`: quantity per item, produced by earlier steps of the plan and not yet used. Starts empty.
  Only items that are a reagent of some recipe in the problem are tracked.
- `J`: objective so far.

## One step at skill `s` with recipe `r`

1. Learn: if `r` is not in `learned`, pay `r.learnCost` and add it. For each maker chosen at
   this step, pay its `learnCost` and add it.
2. Crafts: `n = 1 / chance(r, s)`.
3. Reagents: for each `{item = I, qty = q}` of `r`, `need = n * q`.
   - `alt = unit(I)`, the unit cost of getting `I` without inventory (definition below);
     `alt` may be infinite.
   - If `vendor[I] <= alt` (in objective units, see "Objective"), take
     `use = min(inv[I], need)` from inventory: `inv[I] -= use`, cost `use * vendor[I]`
     (the vendor credit that was booked when it was produced is given back).
     Otherwise `use = 0`.
   - The rest, `need - use`, costs `(need - use) * alt`. If the rest is positive and `alt` is
     infinite, this recipe cannot be used at this step.
4. Output: if `r.output`, `made = n * r.output.qty`. Credit `made * vendor[item]` (subtract it
   from the cost) and, when the item is tracked, `inv[item] += made`.
5. Skill becomes `min(s + r.skillUps, to)`.

`unit(I)` under the current learned set, defined recursively:

```
unit(I) = min( price[I] if present,
               min over recipes m in learned with m.output.item == I of
                   ( sum over reagents (J, q) of m: q * unit(J) ) / m.output.qty )
```

It is infinite when neither applies. Precisely, `unit(I)` is the minimum cost over derivation
trees rooted at `I` in which every leaf is bought and every inner node is a learned recipe, and no
item appears twice on any root-to-leaf path (an item already being resolved higher up the
recursion counts as infinite). The set of such trees is finite, so the minimum exists even when
recipes form a cycle that yields more than it consumes. This is not a fixed point of the equation
above: with a gainful cycle and no price, the equation also admits 0. Implementations may compute
it any way that gives this value. With plain recursion, a result may be cached only when its
subtree never hit an item that was on the stack above it; a value computed under such a cut is
valid only in that context and MUST NOT be reused. The hand-made instances include a 1:1 cycle
(transmute style), a gainful cycle and an item reachable both inside and outside a cycle.
Making a reagent this way is "off-plan" crafting: it gives no
skill and never touches `inv`. `m.learnAt` is not checked again, because being in `learned`
is enough.

## Objective

- `"gold"`: `J` is the sum of step costs in copper, including learn costs.
- `"crafts"`: a weighted sum, `J = crafts * 1e9 + copper`: one craft weighs as much as 1e9 copper
  (100,000 gold), and 1e-9 craft as much as 1 copper. Because crafts are expected values, this is
  not a strict "fewest crafts, then gold" order (0.0001 craft outweighs 10 gold, not every amount
  of gold); both implementations use this weighted sum and nothing else. Crafts counts `n` for each step plus every off-plan craft
  (`units made / m.output.qty`, recursively). Under this objective a unit of an item costs
  `crafts-to-make * 1e9 + copper`; buying costs zero crafts; vendor values carry no crafts.
  All comparisons in the rules above (`vendor[I] <= alt`, the `min` in `unit`) are made in
  these objective units.

The result reports gold and crafts separately for both objectives.

## Result

```lua
result = {
  feasible = true,          -- false when `to` cannot be reached
  objective = J,
  gold = ..., crafts = ..., -- expected copper and expected crafts, off-plan crafts included
  steps = {                 -- one entry per visited skill value, in order
    { skill = 1, recipe = 3320, crafts = 1, cost = 37,
      learnedNow = { 3320 },            -- recipe ids learned at this step
      supply = { { item = I, fromInventory = x, bought = y, made = z, unitCost = c } } },
  },
  exact = true,             -- false when epsilon > 0, a label cap dropped a label or the work budget
                            -- stopped the search, unless the plan's cost meets the lower bound
  budgetExhausted = false,  -- true when maxWork stopped the search
  work = 59559,             -- work units spent
  labelsPeak = 12,          -- most labels alive at one skill value
  lowerBound = ...,         -- a valid lower bound on the optimum (may be weak)
}
```

`Optimiser.evaluate(problem, plan)` runs the step rules over a given list of
`{ skill, recipe, makers }` and returns the same totals. The optimiser's own result must equal
`evaluate` of its own plan. The tests check that.

## Algorithm requirement

A label-setting dynamic programme forward over skill values. A label is `(skill, learned,
inv, J, back-pointer)`. Label `A` dominates label `B` at the same skill when

```
J_A + sum over m in learned_B \ learned_A of learnCost(m)
    + sum over tracked I of max(0, inv_B[I] - inv_A[I]) * max(0, unitUnion(I) - vendor[I])
  <= J_B + epsilon
```

with `unitUnion(I)` computed under `learned_A ∪ learned_B`. (A can buy what B has and then
follow B's continuation.) When `unitUnion(I)` is infinite and `inv_B[I] > inv_A[I]`, A does not
dominate B. With `epsilon = 0` and no label cap the result is the optimum of the model; that
is what the exhaustive-search test checks. Labels may also be pruned against an incumbent
using a valid lower bound on the remaining cost. Any pruning that can lose the optimum must
set `exact = false`.

Step costs can be negative: the vendor credit of the output can exceed the reagent cost. A lower
bound MUST NOT assume a remaining cost of at least 0. A valid one: for each remaining skill value
`v`, `b(v)` = the minimum over recipes `r` and start skills `s` (current skill <= `s` <= `v` <
`s + r.skillUps`, `r.learnAt <= s`, chance > 0, `forced` respected) of `c(r, s) / w`, where `w` is
the number of values the step covers (`min(s + r.skillUps, to) - s`) and `c(r, s)` is the step
cost with learn cost 0, each reagent unit at `min(vendor[I], unitAll(I))` (`unitAll` under every
recipe) and the output credit subtracted; the bound is `sum of b(v)`. An implementation that
cannot show its bound is valid uses no incumbent pruning when `exact = true` is reported.

Determinism. The game (Lua 5.1) and the companion (LuaJIT) must return the same plan for the
same problem. No result may depend on `pairs` order: iterate recipes, items and labels in sorted
order (ids ascending). Between plans or labels with equal `J`, prefer fewer expected crafts, then
the lexicographically smaller step sequence, each step compared as (skill, recipe id, sorted maker
ids). When `maxLabels` is set, the cap keeps the `maxLabels` labels with the lowest `J` at that
skill value, ties broken the same way.

## Work budget

Exact search does not finish on every real profession: the label count grows with the number of
intermediates a plan can stockpile. So the optimiser searches three times, each time pruning against
the best plan the earlier searches found:

1. greedy, keeping one label per skill value;
2. capped at 32 labels per skill value;
3. uncapped.

A label is dropped when its cost plus a lower bound on the rest is above the best plan found. The
bound is valid for the model (a Lagrangian bound over stockpiled intermediates, plus learn charges;
the proof is in the source file), so this pruning never loses the optimum. A search that dropped no
label by a cap proves its plan, and a plan whose cost meets the lower bound is proven too: both
report `exact = true`.

`maxWork` bounds searches 2 and 3. One work unit is one step evaluated; a dominance test costs 1/8.
When the budget runs out, the result is the best plan found, `exact = false`, `budgetExhausted =
true`, and `lowerBound` taken from the labels not yet expanded. The greedy search and the bound
tables run outside the budget; both are bounded by the size of the problem.

With `maxWork = nil`, `maxLabels = nil` and `epsilon = 0` the result is the optimum of the model.
That is the setting the exhaustive-search test uses.

## Skill-up chance

`Core/Rules.lua` holds the named rule. The default is `classic-linear`:

```
p = 1                               for skill <  yellow
p = (grey - skill) / (grey - yellow)  for yellow <= skill < grey
p = 0                               for skill >= grey
```

The rule name is printed on every plan. See `docs/preflight/06-skillup-rule.md` for the
evidence behind it.

## Simulation

`Optimiser.simulate(problem, plan, runs, seed)` plays the plan with whole crafts: at each
skill value it draws the number of crafts from the geometric distribution with the step's
chance, using a seeded generator written in plain Lua (no `math.random`), and applies the same
supply rules with whole items. It returns the 10th, 50th and 90th percentile of gold and of
crafts. The card shows that as the cost range.

## What the exhaustive search does

For a small problem it enumerates every plan in the policy space (every allowed recipe at
every visited skill, every subset of learnable makers at every step), evaluates each with its
own implementation of the step rules, and returns the minimum. The test asserts that this
minimum equals the optimiser's objective (relative tolerance 1e-9) on a set of hand-made
instances and on a few hundred seeded random instances covering: chances below 1, recipes that
are not learnable at the start, learn costs, intermediates produced by one recipe and consumed
by another, intermediates that can also be bought, recipe cycles, output vendor values above
reagent cost (negative step costs), `skillUps > 1`, both objectives, and `forced` steps.
