-- data-mini: hand-made test fixture in the shape of contract section 7 (unit B, owned by D later).
-- Records marked 'fixture' are invented for planner tests; the others copy build 1.60.1.70959 values.
local D = AzerothOracleData
D.fileBuild["Zones"] = 70959
D.zones = {[12]="Elwynn Forest",[40]="Westfall",[719]="Blackfathom Deeps",[1519]="Stormwind City",[1581]="The Deadmines",[16593]="Zephras Isle"}
D.uimaps = {[1429]="Elwynn Forest",[1436]="Westfall",[1453]="Stormwind City",[2521]="Zephras Isle"}
D.dungeons = {
[36]={n="Deadmines",lvl=16,area=1581},
[48]={n="Blackfathom Deeps",lvl=22,area=719},
[409]={n="Molten Core",raid=true,lvl=60},
}
