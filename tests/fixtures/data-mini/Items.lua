-- data-mini: hand-made test fixture in the shape of contract section 7 (unit B, owned by D later).
-- Records marked 'fixture' are invented for planner tests; the others copy build 1.60.1.70959 values.
local D = AzerothOracleData
D.fileBuild["Items"] = 70959
D.items = {}
D.vendorSold = {}
;(function(t)
t[774]={n="Malachite",sell=15,buy=60,vs=1,q=2}
t[818]={n="Tigerseye",sell=100,buy=400,vs=1,q=2}
t[1270]={n="Finely Woven Cloak",sell=200,buy=1000,vs=1,q=2}
t[2319]={n="Medium Leather",sell=50,buy=200,vs=1,q=1}
t[2589]={n="Linen Cloth",sell=13,buy=55,vs=1,q=1}
t[2605]={n="Green Dye",sell=25,buy=100,vs=1,q=1}
t[2835]={n="Rough Stone",sell=2,buy=8,vs=1,q=1}
t[2836]={n="Coarse Stone",sell=15,buy=60,vs=1,q=1}
t[2838]={n="Heavy Stone",sell=60,buy=240,vs=1,q=1}
t[2840]={n="Copper Bar",sell=10,buy=40,vs=1,q=1}
t[2841]={n="Bronze Bar",sell=50,buy=200,vs=1,q=1}
t[2842]={n="Silver Bar",sell=100,buy=400,vs=1,q=2}
t[2844]={n="Copper Mace",sell=106,buy=530,vs=1,q=1}
t[2849]={n="Bronze Axe",sell=917,buy=3668,vs=1,q=2}
t[2851]={n="Copper Chain Belt",sell=56,buy=282,vs=1,q=2}
t[2852]={n="Copper Chain Pants",sell=67,buy=335,vs=1,q=2}
t[2853]={n="Copper Bracers",sell=17,buy=85,vs=1,q=1}
t[2857]={n="Runed Copper Belt",sell=198,buy=991,vs=1,q=2}
t[2862]={n="Rough Sharpening Stone",sell=3,buy=12,vs=1,q=1}
t[2865]={n="Rough Bronze Leggings",sell=577,buy=2885,vs=1,q=2}
t[2868]={n="Patterned Bronze Bracers",sell=507,buy=2535,vs=1,q=2}
t[2871]={n="Heavy Sharpening Stone",sell=40,buy=160,vs=1,q=1}
t[2880]={n="Weak Flux",sell=25,buy=100,vs=1,q=1}
t[3240]={n="Coarse Weightstone",sell=10,buy=40,vs=1,q=1}
t[3466]={n="Strong Flux",sell=500,buy=2000,vs=1,q=1}
t[3470]={n="Rough Grinding Stone",sell=5,buy=20,vs=1,q=1}
t[3471]={n="Copper Chain Vest",sell=142,buy=712,vs=1,q=2}
t[3474]={n="Gemmed Copper Gauntlets",sell=216,buy=1083,vs=1,q=2}
t[3478]={n="Coarse Grinding Stone",sell=10,buy=40,vs=1,q=1}
t[3484]={n="Green Iron Boots",sell=1003,buy=5016,vs=1,q=2}
t[3486]={n="Heavy Grinding Stone",sell=100,buy=400,vs=1,q=1}
t[3575]={n="Iron Bar",sell=200,buy=800,vs=1,q=1}
t[3609]={n="Plans: Copper Chain Vest",sell=25,buy=100,vs=1,q=2}
t[3610]={n="Plans: Gemmed Copper Gauntlets",sell=50,buy=200,vs=1,q=2}
t[3835]={n="Green Iron Bracers",sell=1106,buy=5532,vs=1,q=2}
t[3842]={n="Green Iron Leggings",sell=2906,buy=14531,vs=1,q=2}
t[3859]={n="Steel Bar",sell=60,buy=240,vs=1,q=1}
t[3860]={n="Mithril Bar",sell=400,buy=1600,vs=1,q=1}
t[4338]={n="Mageweave Cloth",sell=250,buy=1000,vs=1,q=1}
t[5191]={n="Cruel Barb",sell=3305,buy=16526,vs=1,q=3}
t[5193]={n="Cape of the Brotherhood",sell=1072,buy=5361,vs=1,q=3}
t[6040]={n="Golden Scale Bracers",sell=1315,buy=5260,vs=1,q=2}
t[6338]={n="Silver Rod",sell=125,buy=500,vs=1,q=1}
t[7071]={n="Iron Buckle",sell=100,buy=400,vs=1,q=1}
t[7919]={n="Heavy Mithril Gauntlet",sell=2476,buy=12382,vs=1,q=2}
t[7956]={n="Bronze Warhammer",sell=1544,buy=6176,vs=1,q=2}
t[15869]={n="Silver Skeleton Key",sell=50,buy=200,vs=1,q=2}
t[263408]={n="Exterminator's Vest",sell=5,buy=25,vs=1,q=1}
t[263409]={n="Gardening Pants",sell=5,buy=25,vs=1,q=1}
t[263410]={n="Watcher's Mail Chest",sell=5,buy=25,vs=1,q=1}
t[900101]={n="Fixture Discovery Plate",sell=500,buy=2000,vs=1,q=2}
t[900102]={n="Fixture Suspect Buckle",sell=100,buy=400,vs=1,q=1}
t[900103]={n="Fixture Polished Ingot",sell=10,buy=40,vs=1,q=1}
t[910001]={n="Fixture Quest Start Letter",sell=0,buy=0,vs=1,q=1}
end)(D.items)
;(function(t)
t[2880]=true
t[3466]=true
t[2605]=true
t[2589]=true
t[3609]=true
end)(D.vendorSold)
