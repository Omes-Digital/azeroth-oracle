-- data-mini: hand-made test fixture in the shape of contract section 7 (unit B, owned by D later).
-- Records marked 'fixture' are invented for planner tests; the others copy build 1.60.1.70959 values.
local D = AzerothOracleData
D.fileBuild["Professions"] = 70959
D.professions = {}
D.professions[164] = {name="Blacksmithing",recipes={}}
D.professions[165] = {name="Leatherworking",recipes={}}
D.professions[186] = {name="Mining",recipes={}}
D.professions[197] = {name="Tailoring",recipes={}}
;(function(t)
t[2660]={n="Rough Sharpening Stone",y=15,g=55,k=1,sla=1631,cat=2460,acq=1,r={{2835,1}},o={2862,1},wt={skill=1,src={}}}
t[2661]={n="Copper Chain Belt",y=70,g=110,k=1,sla=1632,cat=2466,r={{2840,6}},o={2851,1},wt={skill=30,cost=100,src={"trainer"}}}
t[2662]={n="Copper Chain Pants",y=50,g=90,k=1,sla=1633,cat=2467,r={{2840,4}},o={2852,1},wt={skill=15,cost=50,src={"trainer"}}}
t[2663]={n="Copper Bracers",y=20,g=60,k=1,sla=1634,cat=2464,acq=1,r={{2840,2}},o={2853,1},wt={skill=1,src={}}}
t[2666]={n="Runed Copper Belt",y=85,g=125,k=1,sla=1637,cat=2466,r={{2840,10}},o={2857,1},wt={skill=45,cost=200,src={"trainer"}}}
t[2668]={n="Rough Bronze Leggings",y=120,g=150,k=1,sla=1639,cat=2467,r={{2841,6}},o={2865,1},wt={skill=80,cost=300,src={"trainer"}}}
t[2672]={n="Patterned Bronze Bracers",y=125,g=155,k=1,sla=1642,cat=2464,r={{2841,5},{3478,2}},o={2868,1},wt={skill=95,cost=500,src={"trainer"}}}
t[2674]={n="Heavy Sharpening Stone",y=100,g=115,k=1,sla=1644,cat=2460,r={{2838,1}},o={2871,1},wt={skill=100,cost=1000,src={"trainer"}}}
t[2737]={n="Copper Mace",y=55,g=95,k=1,sla=1646,cat=2484,r={{2840,6},{2880,1},{2589,2}},o={2844,1},wt={skill=15,cost=50,src={"trainer"}}}
t[2741]={n="Bronze Axe",y=120,g=150,k=1,sla=1650,cat=2481,r={{2841,7},{2880,4},{2319,1}},o={2849,1},wt={skill=90,cost=200,src={"trainer"}}}
t[3116]={n="Coarse Weightstone",y=40,g=55,k=1,sla=1800,cat=2460,r={{2836,1}},o={3240,1},wt={skill=40,cost=100,src={"trainer"}}}
t[3320]={n="Rough Grinding Stone",y=45,g=85,k=1,sla=1856,cat=2459,r={{2835,2}},o={3470,1},wt={skill=25,cost=100,src={"trainer"}}}
t[3321]={n="Copper Chain Vest",y=70,g=110,k=1,sla=1857,cat=2463,r={{2840,8},{774,1},{3470,2}},o={3471,1},plan={item=3609,skill=30,buy=100,bind=0},wt={skill=30,src={"drop","quest"}}}
t[3325]={n="Gemmed Copper Gauntlets",y=75,g=115,k=1,sla=1860,cat=2465,r={{2840,8},{818,1},{774,1}},o={3474,1},plan={item=3610,skill=35,buy=200,bind=0},wt={skill=35,src={"drop"}}}
t[3326]={n="Coarse Grinding Stone",y=50,g=90,k=1,sla=1861,cat=2459,r={{2836,2}},o={3478,1},wt={skill=50,cost=250,src={"trainer"}}}
t[3337]={n="Heavy Grinding Stone",y=100,g=125,k=1,sla=1868,cat=2459,r={{2838,3}},o={3486,1},wt={skill=100,cost=1000,src={"trainer"}}}
t[3501]={n="Green Iron Bracers",y=165,g=190,k=1,sla=1993,cat=2464,r={{3575,6},{2605,1}},o={3835,1},wt={skill=140,cost=1000,src={"trainer"}}}
t[3506]={n="Green Iron Leggings",y=155,g=180,k=1,sla=1998,cat=2467,r={{3575,8},{3486,1},{2605,1}},o={3842,1},wt={skill=130,cost=5000,src={"trainer"}}}
t[7223]={n="Golden Scale Bracers",y=185,g=210,k=1,sla=4206,cat=2464,r={{3859,5},{3486,2}},o={6040,1},wt={skill=160,cost=1000,src={"trainer"}}}
t[7818]={n="Silver Rod",y=80,g=85,k=1,sla=4390,cat=2488,r={{2842,1},{3470,2}},o={6338,1},wt={skill=75,cost=100,src={"trainer"}}}
t[8768]={n="Iron Buckle",y=125,g=130,k=1,sla=4847,cat=2459,r={{3575,1}},o={7071,2},wt={skill=125,cost=250,src={"trainer"}}}
t[9928]={n="Heavy Mithril Gauntlet",y=200,g=220,k=1,sla=5316,cat=2473,r={{3860,6},{4338,4}},o={7919,1},wt={skill=180,cost=5000,src={"trainer"}}}
t[9985]={n="Bronze Warhammer",y=155,g=185,k=1,sla=5339,cat=2478,r={{2841,8},{3466,1},{2319,1}},o={7956,1},wt={skill=100,cost=250,src={"trainer"}}}
t[19666]={n="Silver Skeleton Key",y=75,g=95,k=1,sla=11183,cat=2487,r={{2842,1},{3470,1}},o={15869,2},wt={skill=75,cost=100,src={"trainer"}}}
-- fixture records: a Season of Discovery recipe, a suspect one (y > g) and one without skill-ups
t[900001]={n="Fixture Discovery Plate",y=100,g=130,k=1,sla=900001,cat=2593,r={{2841,4}},o={900101,1},sod=true}
t[900002]={n="Fixture Suspect Buckle",y=140,g=120,k=1,sla=900002,cat=2459,r={{3575,1}},o={900102,1},suspect=true}
t[900003]={n="Fixture Polished Ingot",y=60,g=100,k=0,sla=900003,cat=2459,r={{2840,1}},o={900103,1}}
end)(D.professions[164].recipes)
