-- data-mini: hand-made test fixture in the shape of contract section 7 (unit B, owned by D later).
-- Records marked 'fixture' are invented for planner tests; the others copy build 1.60.1.70959 values.
local D = AzerothOracleData
D.fileBuild["Quests"] = 70959
D.quests = {}
;(function(t)
-- 94369 -> 93089 -> 94946 is a pre/next chain (titles of 94369 and 94946 are fixture names)
t[92463]={n="The Cirrusfly Queen",lvl=3,min=2,side=0,zone=16593,giver={npc=920002,name="Fixture Scout",k="u",map=2521,x=402,y=380},rewards={263408,263409,263410},money=100,xp=320}
t[93089]={n="What Comes Next",lvl=13,min=7,side=1,zone=16593,giver={npc=920001,name="Fixture Quartermaster",k="u",map=2521,x=455,y=512},pre=94369,next=94946}
t[94369]={n="Fixture: Before What Comes Next",lvl=11,min=6,side=1,zone=16593,giver={npc=920001,name="Fixture Quartermaster",k="u",map=2521,x=455,y=512},next=93089,money=250,xp=600}
t[94946]={n="Fixture: After What Comes Next",lvl=15,min=9,side=1,zone=16593,giver={npc=920001,name="Fixture Quartermaster",k="u",map=2521,x=455,y=512},pre=93089,rewards={3484},xp=900}
t[166]={n="The Defias Brotherhood",lvl=22,min=14,side=1,zone=40,giver={npc=920003,name="Fixture Watcher",k="u",map=1436,x=560,y=470},next=930001,xp=1500}
t[930001]={n="Fixture: Into the Deadmines",lvl=24,min=16,side=1,zone=1581,giver={npc=920003,name="Fixture Watcher",k="u",map=1436,x=560,y=470},pre=166,rewards={5193},money=1500,xp=2500}
t[930002]={n="Fixture: Red Bandanas",lvl=20,min=15,side=0,zone=1581,start=910001,xp=1800,weak=true}
t[930003]={n="Fixture: Deep Waters",lvl=24,min=18,side=0,zone=719,giver={npc=920003,name="Fixture Watcher",k="u",map=1436,x=560,y=470},pre=94946,xp=2400}
-- fixture quests for what_next: a gear reward in Westfall, a Horde-only quest, a quest above the minimum level
t[940001]={n="Fixture: Westfall Patrol",lvl=23,min=17,side=0,zone=40,giver={npc=920003,name="Fixture Watcher",k="u",map=1436,x=560,y=470},rewards={2849},xp=2000}
t[940002]={n="Fixture: Stormwind Errand",lvl=22,min=16,side=2,zone=40,giver={npc=920003,name="Fixture Watcher",k="u",map=1436,x=560,y=470},xp=1700}
t[940003]={n="Fixture: Far Delivery",lvl=25,min=30,side=0,zone=12,giver={npc=920001,name="Fixture Quartermaster",k="u",map=2521,x=455,y=512},xp=2600}
t[940004]={n="Fixture: Elwynn Cleanup",lvl=25,min=20,side=0,zone=12,giver={npc=920001,name="Fixture Quartermaster",k="u",map=2521,x=455,y=512},xp=2600}
-- a Paladin class quest (QuestSort 141) inside the level 24 window
t[940005]={n="Fixture: Paladin Trial",lvl=24,min=18,side=0,sort=141,start=910001,xp=2400}
end)(D.quests)
