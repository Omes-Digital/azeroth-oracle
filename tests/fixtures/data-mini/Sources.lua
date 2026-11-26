-- data-mini: hand-made test fixture in the shape of contract section 7 (unit B, owned by D later).
-- Records marked 'fixture' are invented for planner tests; the others copy build 1.60.1.70959 values.
local D = AzerothOracleData
D.fileBuild["Sources"] = 70959
D.sources = {}
D.npcs = {}
;(function(t)
t[2835]={{t="drop",npc=448,c=150}}
t[2844]={{t="craft",spell=2737,sl=164}}
t[2849]={{t="craft",spell=2741,sl=164}}
t[2851]={{t="craft",spell=2661,sl=164}}
t[2852]={{t="craft",spell=2662,sl=164}}
t[2853]={{t="craft",spell=2663,sl=164}}
t[2857]={{t="craft",spell=2666,sl=164}}
t[2862]={{t="craft",spell=2660,sl=164}}
t[2865]={{t="craft",spell=2668,sl=164}}
t[2868]={{t="craft",spell=2672,sl=164}}
t[2871]={{t="craft",spell=2674,sl=164}}
t[2880]={{t="vendor",npc=1416}}
t[3240]={{t="craft",spell=3116,sl=164}}
t[3466]={{t="vendor",npc=1416}}
t[3470]={{t="craft",spell=3320,sl=164}}
t[3471]={{t="craft",spell=3321,sl=164}}
t[3474]={{t="craft",spell=3325,sl=164}}
t[3478]={{t="craft",spell=3326,sl=164}}
t[3486]={{t="craft",spell=3337,sl=164}}
t[3609]={{t="vendor",npc=1416},{t="drop",npc=116,c=0}}
t[3835]={{t="craft",spell=3501,sl=164}}
t[3842]={{t="craft",spell=3506,sl=164}}
t[5191]={{t="drop",npc=639,c=2000}}
t[5193]={{t="drop",npc=639,c=3000}}
t[6040]={{t="craft",spell=7223,sl=164}}
t[6338]={{t="craft",spell=7818,sl=164}}
t[7071]={{t="craft",spell=8768,sl=164}}
t[7919]={{t="craft",spell=9928,sl=164}}
t[7956]={{t="craft",spell=9985,sl=164}}
t[15869]={{t="craft",spell=19666,sl=164}}
t[263408]={{t="quest",q=92463}}
t[263409]={{t="quest",q=92463}}
t[263410]={{t="quest",q=92463}}
end)(D.sources)
;(function(t)
t[116]={n="Defias Bandit",lo=9,hi=10,k="u",map=1429,x=520,y=650}
t[448]={n="Hogger",lo=11,hi=11,k="u",map=1429,x=265,y=868}
t[639]={n="Edwin VanCleef",lo=21,hi=21,k="w",map=36,x=-79,y=-822}
t[1416]={n="Grimand Elmore",lo=30,hi=30,k="u",map=1453,x=516,y=125}
t[920001]={n="Fixture Quartermaster",lo=15,hi=15,k="u",map=2521,x=455,y=512}
t[920002]={n="Fixture Scout",lo=12,hi=12,k="u",map=2521,x=402,y=380}
t[920003]={n="Fixture Watcher",lo=20,hi=20,k="u",map=1436,x=560,y=470}
end)(D.npcs)
