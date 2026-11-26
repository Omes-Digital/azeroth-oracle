# luacheck globals

`forever_globals.lua` is generated from Blizzard's `wow-ui-source` (branch `forever`). Do not edit it by hand.
`allowlist.lua` is hand-written: our own globals, third-party addon globals, and undocumented C globals that
Blizzard's Forever code calls (each with its call site). `/.luacheckrc` loads both.

Regenerate after a patch (from the repo root, after fetching the clone). Name the ref of the new build: without one
the generator takes the commit of the build `AzerothOracle_Data/manifest.json` names, which is still the old build
until the data is rebuilt.

    python3 tools/luacheck/generate_globals.py .cache/wow-ui-source <git ref of the new build>

Then run `luacheck .` and review the diff of `forever_globals.lua` (counts are in its header) and the allow-list.
A name removed from the allow-list because the generator now finds it is a good sign; a new warning for a
global we use means the client dropped it. Python 3.14, standard library only; luacheck 1.2.0 via luarocks.

The generator reads the tree through `git archive`, so the clone's working tree is never touched.

## Names looked up by string

luacheck cannot see a name inside a string, and the Game code reaches most Blizzard functions through
`Safe.api(namespace, name)`, `Safe.global(name)` and `Safe.addon(name)`. Those names are declared once in
`Safe.manifest` (`AzerothOracle/Game/Safe.lua`); a name outside it returns nil, is listed by `Safe.undeclared()` and
raises in the test stub. `tests/lua/game/api_manifest_spec.lua` checks every manifest entry against
`forever_globals.lua` or an `allowlist.lua` `readable` entry (namespaced ones are written `Namespace.Function`), reads
each cited proof line in `.cache/wow-ui-source`, and scans the Game source so every looked-up name is a literal.
