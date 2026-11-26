-- data-mini: hand-made test fixture in the shape of contract section 7 (unit B, owned by D later).
-- Records marked 'fixture' are invented for planner tests; the others copy build 1.60.1.70959 values.
AzerothOracleData = AzerothOracleData or {}
local D = AzerothOracleData
D.meta = {schema=1,build="1.60.1.70959",buildNumber=70959,bakedAt=1795392000,questieGenerated=true,sources={
{name="Client tables (wago.tools)",version="1.60.1.70959",license="Blizzard client data"},
{name="ForeverDB",commit="ebc70c0b59c659ca89e779b3505080dd1d49bd40",license="GPLv3"},
{name="What's Training",commit="0de3283e92421a1339c1e890f4369a1b21a00a78",license="MIT"},
{name="Benchmark route (Wowhead guide, hand transcription)",version="2026-11-04",license="n/a: facts transcribed by hand"},
}}
D.fileBuild = {}
D.fileBuild["Meta"] = 70959
D.ranks = {unverified=true,source="guide sites (brief), not client data",apprenticeCap=75,list={
{name="Journeyman",trainAt=50,level=10,cap=150},
{name="Expert",trainAt=125,level=20,cap=225},
{name="Artisan",trainAt=200,level=35,cap=300},
}}
D.hotfixes = {
{sl=164,spell=2672,field="g",value=160,was=155,date="2026-11-20",post="fixture: invented hotfix for planner tests"},
}
D.benchmark = {}
D.benchmark[164] = {profession="Blacksmithing",from=1,to=200,sourceDate="2026-11-04",bands={{from=1,to=30,spell=2660,name="Rough Sharpening Stone",statedCrafts=32},{from=30,to=65,spell=3320,name="Rough Grinding Stone",statedCrafts=42},{from=65,to=75,spell=2661,name="Copper Chain Belt",statedCrafts=10},{from=75,to=80,spell=19666,name="Silver Skeleton Key",statedCrafts=5},{from=80,to=90,spell=2668,name="Rough Bronze Leggings",statedCrafts=10},{from=90,to=100,spell=2666,name="Runed Copper Belt",statedCrafts=13},{from=100,to=105,spell=2674,name="Heavy Sharpening Stone",statedCrafts=5},{from=105,to=110,spell=2666,name="Runed Copper Belt",statedCrafts=10},{from=110,to=125,spell=2668,name="Rough Bronze Leggings",statedCrafts=15},{from=125,to=129,spell=8768,name="Iron Buckle",statedCrafts=6},{from=129,to=140,spell=9985,name="Bronze Warhammer",statedCrafts=11},{from=140,to=147,spell=2672,name="Patterned Bronze Bracers",statedCrafts=17},{from=147,to=155,spell=3501,name="Green Iron Bracers",statedCrafts=8},{from=155,to=165,spell=3506,name="Green Iron Leggings",statedCrafts=12},{from=165,to=183,spell=3501,name="Green Iron Bracers",statedCrafts=31},{from=183,to=190,spell=9928,name="Heavy Mithril Gauntlet",statedCrafts=7},{from=190,to=200,spell=7223,name="Golden Scale Bracers",statedCrafts=16}}}
