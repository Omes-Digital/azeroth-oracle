-- data-mini: hand-made test fixture in the shape of contract section 7 (unit B, owned by D later).
-- Records marked 'fixture' are invented for planner tests; the others copy build 1.60.1.70959 values.
local D = AzerothOracleData
D.fileBuild["Gear"] = 70959
D.gear = {}
;(function(t)
t[1270]={n="Finely Woven Cloak",slot=16,lvl=10,ilvl=15,q=2,cls=4,sub=1,stats={{6,2}},armor=11}
t[2849]={n="Bronze Axe",slot=13,lvl=18,ilvl=23,q=2,cls=2,sub=0,stats={{4,3}},dps=11,speed=2500}
t[2851]={n="Copper Chain Belt",slot=6,lvl=6,ilvl=11,q=2,cls=4,sub=3,stats={{7,1}},armor=46}
t[2852]={n="Copper Chain Pants",slot=7,lvl=4,ilvl=10,q=2,cls=4,sub=3,stats={{7,1}},armor=64}
t[2865]={n="Rough Bronze Leggings",slot=7,lvl=16,ilvl=21,q=2,cls=4,sub=3,stats={{7,3},{6,2}},armor=113}
t[2868]={n="Patterned Bronze Bracers",slot=9,lvl=20,ilvl=25,q=2,cls=4,sub=3,stats={{4,3}},armor=73}
t[3471]={n="Copper Chain Vest",slot=5,lvl=5,ilvl=10,q=2,cls=4,sub=3,stats={{4,1}},armor=74}
t[3484]={n="Green Iron Boots",slot=8,lvl=24,ilvl=29,q=2,cls=4,sub=3,stats={{7,4},{4,2}},armor=124}
t[3835]={n="Green Iron Bracers",slot=9,lvl=28,ilvl=33,q=2,cls=4,sub=3,stats={{7,4},{4,3}},armor=96}
t[3842]={n="Green Iron Leggings",slot=7,lvl=26,ilvl=31,q=2,cls=4,sub=3,stats={{7,6},{4,6}},armor=176}
t[5191]={n="Cruel Barb",slot=13,lvl=19,ilvl=24,q=3,cls=2,sub=7,stats={{4,12}},dps=13.7,speed=2800}
t[5193]={n="Cape of the Brotherhood",slot=16,lvl=19,ilvl=24,q=3,cls=4,sub=1,stats={{3,6}},armor=24}
t[6040]={n="Golden Scale Bracers",slot=9,lvl=32,ilvl=37,q=2,cls=4,sub=3,stats={{7,5},{4,6}},armor=108}
t[7956]={n="Bronze Warhammer",slot=17,lvl=20,ilvl=25,q=2,cls=2,sub=5,stats={{7,5},{4,5}},dps=15.6,speed=3500}
t[263408]={n="Exterminator's Vest",slot=5,lvl=2,ilvl=5,q=1,cls=4,sub=2,stats={},armor=17}
t[263409]={n="Gardening Pants",slot=7,lvl=1,ilvl=5,q=1,cls=4,sub=1,stats={},armor=6}
t[263410]={n="Watcher's Mail Chest",slot=5,lvl=1,ilvl=5,q=1,cls=4,sub=3,stats={},armor=34,classes=1035}
end)(D.gear)
