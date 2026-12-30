-- Hardmode reference cases, one fresh Lua state per test.
local AP, TP = AttuneParser, TalorianTP
local cases = {}
function geterrorhandler() return error end

local function setup()
    function UnitClass() return "Паладин", "PALADIN" end
    function UnitFactionGroup() return "Horde" end
    function UnitRace() return "Эльф крови", "BloodElf" end
    function GetItemInfo() return nil end
    AP:EnsureSettings()
    AP:SetSetting("scope", "hero")
    AP:SetSetting("wedAuto", false)
    AP:SetSetting("onlyUnlocked", false)
    AP:SetSetting("sortBy", "stats")
    AP:SetSetting("excludeGreen", false)
    AP:SetSetting("excludeHeavyQuests", true)
    AP:SetSetting("topMode", "new")
    AP.serverAttuneLoaded = true
    TalorianTP_DB = { enabled = true, zoneCache = {} }
end

function cases.ap_replacement_rounds_each_signed_line()
    local lines = {}
    assert(AP:ProjectGain(45111, 0, 90, 50, lines) == 119)
    assert(lines[4] == 21 and lines[7] == 43 and lines[12] == 18)
    assert(lines[13] == 20 and lines[31] == 17 and lines[1000] == 410)
    lines = {}
    assert(AP:ProjectGain(9243, 0, 90, 0, lines) == 4)
    assert(lines[7] == 14 and lines[4] == -5 and lines[6] == -5)
    lines = {}
    assert(AP:ProjectGain(47835, 0, 90, 0, lines) == 536)
    assert(lines[48] == 305 and lines[14] == 41 and lines[1000] == 7164)
    assert(AP:ProjectGain(2100008, 0, 20) == 145)
    assert(AP:ProjectGain(2100008, 0, 90, 20) == 512)
    assert(AP:ProjectGain(2100078, 0, 90) == 886)
    assert(AP:ProjectGain(2100038, 0, 90) == 648)
    local info = AP:GetItemInfo(2100008)
    assert(info.immediateNewStats == 145 and info.fullMaxStats == 657)
end

function cases.ap_weapon_fallback_and_suffix_rules()
    for _, row in ipairs({ {2100094, 43, 270}, {36694, 36, 125}, {833, 31, 41} }) do
        local lines = {}
        local lo, hi = AP:ProjectGain(row[1], 0, 90, 0, lines)
        assert(lo == row[3] and lo == hi and lines[row[2]] == lo)
        assert(not lines[45] and not lines[1000])
    end
    local low, high = AP:ProjectGain(2100209, 0, 90)
    assert(low == 84 and high == 152)
    for suffix, expected in pairs({ [-27]=84, [-45]=152, [-47]=110, [-75]=129 }) do
        local a, b = AP:ProjectGain(2100209, suffix, 90)
        assert(a == expected and a == b)
    end
    local _, _, warning = AP:ProjectGain(2100209, -27, 90, 50)
    assert(warning == "legacy")
    local lines = {}
    assert(AP:ProjectGain(862, 213, 90, 0, lines) == 12 and lines[5] == 12)
    assert(AP:ProjectGain(2100094, 0, 90, 50) == 120)
end

function cases.ap_melee_quality_minimum()
    setup()
    for _, row in ipairs({
        {647,11,17,29,51}, {13053,11,16,27,49}, {46017,54,81,135,243},
        {49623,62,94,156,281}, {50730,57,85,142,256}, {36694,28,42,70,125},
    }) do
        local last = 0
        for i, pct in ipairs({20,30,50,90}) do
            local low, high = AP:ProjectGain(row[1],0,pct,last)
            assert(low == high and low == row[i+1] - (i==1 and 0 or row[i]), row[1])
            last = pct
        end
    end
    local stats=AP.ParseItemRecord(647).stats
    stats[7]=103
    assert(AP:ProjectGain(647,0,90)==93, "largest eligible stat must win")
end

function cases.ap_progress_flags_and_shared_item()
    setup()
    local function send(zid, payload)
        _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATC_ZONE", zid .. "\t1\t" .. payload, "WHISPER", UnitName("player"))
    end
    for _, pct in ipairs({99, 100, 99}) do
        send(6125, "2100008:4:8:1:0:1:" .. pct)
        assert(AP:GetItemServerStatus(2100008, 0).isNew)
    end
    send(6125, "2100209:3:11:1:1:1:100")
    assert(AP:GetItemServerStatus(2100209, 0).isNew)
    local unrelated = AP:GetZoneAnalysis(6125)
    local before = AP:GetZoneAnalysis(4603)
    send(4812, "51171:4:7:1:1:2:100")
    local after = AP:GetZoneAnalysis(4603)
    assert(after.newCount == before.newCount - 1 and after.forgeCount == before.forgeCount + 1)
    assert(before.newMaxStats - after.newMaxStats == 645)
    assert(AP:GetZoneAnalysis(6125) == unrelated)
    send(4812, "51171:4:7:1:1:2:100")
    assert(AP:GetZoneAnalysis(4603) == after)
end

function cases.ap_expanded_dungeons()
    setup()
    local data, ids = AP.Data, {}
    local rows = {
        {5035,657,26,26,3}, {4950,670,34,34,4}, {5088,725,32,32,4},
        {6182,994,13,20,3}, {6932,1176,33,33,4},
    }
    local total, random = 0, 0
    for _, row in ipairs(rows) do
        local zone, map = row[1], row[2]
        local z = assert(data.Zones[zone])
        assert(z.mapId==map and not z.isRaid and AP:GetZoneMaxDiffs(zone)==2)
        assert(data.attuneMapMult[map]==1.2 and #data.ZoneItems[zone]==row[3])
        assert(AP.Rules.InstanceXP(4,map,0,{step=10,absorb=1.25}).mobMult==3)
        for _,id in ipairs(data.ZoneItems[zone]) do
            local rec = assert(AP.ParseItemRecord(id))
            assert(not ids[id] and rec.quality==3 and rec.ilvl==213 and rec.req==80)
            assert(rec.primaryZone==zone and rec.allowCls>0)
            ids[id]=true
            total=total+1
            if rec.hasRandomSuffix then
                random=random+1
                local group=data.hardmode.group[id]
                assert(data.runWeights[group] and data.hardmode.factor[id]>0)
                for _,suffix in ipairs(data.hardmode.rolls[group]) do
                    local lo, hi, reason=AP:ProjectGain(id,suffix,90,0,nil,true)
                    assert(lo==hi and lo>0 and not reason, id)
                end
            end
        end
        local n=0
        for id,mask in pairs(AP.Run.Pool(zone)) do
            assert(mask==3 and AP.ParseItemRecord(id).statsKnown)
            n=n+1
        end
        assert(n==row[4])
        for mode=1,2 do
            local normal=AP:GetZoneAnalysis(zone,{scope="account", diffId=mode})
            assert(normal.totalPool==row[3] and normal.newCount==row[3])
            local pool=assert(data.runLoot[zone][mode])
            assert(pool.sources==row[5])
            local count=0
            for _,batch in ipairs(pool) do
                assert(batch[1]==batch[2] and batch[3]==0)
                count=count+batch[1]*(#batch-3)
            end
            assert(math.abs(count-row[5])<1e-8)
        end
    end
    assert(total==138 and random==124)
    assert(data.Zones[1176].mapId==209 and data.Zones[6932].mapId==1176)
    assert(data.Zones[6125].isRaid and data.attuneMapMult[1008]==2)
    assert(AP:ProjectGain(2101000,-27,90)>0)
    assert(data.hardmode.block[2101307]==220)
    AP.serverZoneItems[5035]={[2101000]={modeMask=0}}
    assert(AP:GetItemDiffTag(2101000,5035):find("Гер",1,true))
end

function cases.ap_live_boss_loot_for_mage()
    setup()
    UnitClass = function() return "Маг", "MAGE" end
    GetItemInfo = function() return nil end
    AP:InvalidateCaches(false)
    -- HARD TEST 29.12.2026. Zone, difficulty, boss, item, suffix, forge, mage.
    -- Each actual drop must be possible. No distribution is inferred here.
    local drops = {
        {5035,1,43878,2101001,-47,0,true},
        {4950,1,39625,2101303,-45,1,false},
        {5088,1,42188,2101216,-18,0,true},
        {6182,1,61243,2100210,-37,0,true},
        {6932,1,75509,2101402,-37,0,true},
        {5035,2,43878,2101008,-92,0,false},
        {5035,2,43873,2101009,-37,0,true},
        {4950,2,39625,2101303,-75,0,false},
        {5088,2,42188,2101222,-92,2,false},
        {6182,2,61243,2101106,0,0,true},
        {6932,2,75509,2101401,-5,0,true},
    }
    for i, drop in ipairs(drops) do
        local zone,mode,boss,id,suffix,tier,wearable = unpack(drop)
        local found
        for _, src in ipairs(AP:GetItemSources(id).list) do
            if src.zoneId == zone and src.smp == boss then found = true end
        end
        assert(found, id)
        local group = AP.Data.hardmode.group[id]
        local legal = not group and suffix == 0
        for _,s in ipairs(group and AP.Data.hardmode.rolls[group] or {}) do
            if s == suffix then legal = true end
        end
        assert(legal, id)
        local link = AP.PetLootLink({dbId=i,itemId=id,sfx=suffix,forgeTier=tier})
        assert(AP.ExtractSuffix(link)==suffix and AP:CanHeroAbsorb(id, link)==wearable, id)
        for _,scope in ipairs({"hero","account"}) do
            local pool=AP:GetZoneAnalysis(zone,{scope=scope,diffId=mode,runLoot=true})
            local visible=false
            for _,member in ipairs(pool.members) do
                if member.id==id then visible=true end
            end
            assert(visible == (scope=="account" or wearable), id)
        end
    end
end

function cases.ap_palace_drop_status_by_suffix()
    setup()
    local id = 2100210
    local suffixes=AP.Data.hardmode.rolls[AP.Data.hardmode.group[id]]
    local tiers={}
    local calls=0
    CustomAttuneAbsorbedTier=function(entry,s)
        if entry==id then calls=calls+1; return tiers[s] end
    end
    local function cloak(mode)
        local z=AP:GetZoneAnalysis(6182,{scope="account",runLoot=true,diffId=mode})
        for _,m in ipairs(z.members) do if m.id==id then return m,z end end
        error("missing cloak")
    end
    local first,empty=cloak(1)
    assert(first.tier==-1 and first.high>0)
    for _,s in ipairs(suffixes) do tiers[s]=3 end
    AP:InvalidateCaches(true)
    local done,full=cloak(1)
    assert(done.tier==3 and done.remStats==0 and done.high==0)
    assert(full.completedCount==empty.completedCount+1 and full.newCount==empty.newCount-1)
    assert(AP:GetItemServerStatus(id,0).doneTier==-1, "an actual unsuffixed item is independent")
    local reads=calls
    assert(cloak(2).tier==3 and calls==reads, "repeated suffix reads across modes")
    local pending=suffixes[1]
    tiers[pending]=nil
    AP:InvalidateCaches(true)
    local mixed=cloak(2)
    assert(mixed.tier==-1 and mixed.remStats==0 and mixed.high==AP:ProjectGain(id,pending,90,0))
    assert(mixed.variants.learned==#suffixes-1 and mixed.variants.total==#suffixes)
    assert(AP.ZoneItemRow(mixed,6182,"new","").variantText:find("17/18",1,true))
    tiers[pending]=1
    AP:InvalidateCaches(true)
    local forging=cloak(2)
    assert(forging.tier==1 and forging.remStats==0 and forging.high==AP:ProjectGain(id,pending,90,AP.TIER_PCT[1]))
    assert(forging.variants.complete==#suffixes-1)
    assert(AP:GetItemServerStatus(id,pending).doneTier==1)
    AP.serverZoneItems[6182]={[id]={suffix=pending}}
    AP:InvalidateCaches(true)
    local exact=cloak(2)
    assert(exact.sfx==pending and not exact.variants and exact.remStats==forging.high)
end

function cases.ap_run_unmarked_drop_independent_of_completed_rolls()
    setup()
    local id, zid = 36622, 990090
    local group = AP.Data.hardmode.group[id]
    local weights = AP.Data.runWeights[group]
    local unmarked = 0
    for i=1,#weights,2 do
        if weights[i] == 0 then unmarked = weights[i+1] end
    end
    assert(unmarked > 0)
    CustomAttuneAbsorbedTier = function(entry,s)
        if entry==id and s~=0 then return 3 end
    end
    local st, variants = AP:ZoneItemStatus(id,0)
    assert(st.doneTier==3 and AP:GetItemServerStatus(id,0).doneTier==-1)
    AP.Data.runLoot[zid]={{sources=1,{1,1,0,id}}}
    AP.ProjectGain=function(_,entry,s,to,from)
        assert(entry==id and s==0)
        return from==0 and 1 or 0
    end
    local z = {zoneId=zid,zoneName="Fixture",progressReady=true,isSingleDiff=true,maxDiffs=1,
        members={{id=id,sfx=0,tier=3,variants=variants}}}
    local v=AP.Run.Best(z,AP.Run.Context({}),nil,{})
    assert(math.abs(v.low-unmarked)<1e-14 and math.abs(v.high-unmarked)<1e-14)
end

function cases.ap_palace_keeps_secondary_drop()
    setup()
    for _,id in ipairs({2100205,2100206,2100207,2100210,2100220,2100221,2100222}) do
        assert(AP.ParseItemRecord(id).primaryZone==6125 and AP.Run.Pool(6182)[id])
        AP.serverItemSources[id]={{st=1,smp=60576,z=6125,mp=1008,zn="MSV",sn="Trash"}}
        local found={}
        for _,src in ipairs(AP:GetItemSources(id).list) do
            assert(not found[src.mapId])
            found[src.mapId]=true
        end
        assert(found[994] and found[1008])
    end
end

function cases.ap_zone_filter_and_search()
    setup()
    assert(not AP:CanHeroAbsorb(47069))
    local z = AP:GetZoneAnalysis(4722)
    assert(z.totalPool == 175 and z.newMaxStats == 59487)
    local m = AP:GetZoneAnalysis(6125)
    assert(m.totalPool == 105 and m.newMaxStats == 37605 and m.newHigh == 40379)
    local fixed = 0
    for _, n in pairs(m.statBreakdown) do fixed = fixed + n end
    assert(fixed + m.rollLow == m.newMaxStats and fixed + m.rollHigh == m.newHigh)
    assert(m.armorGain > 0 and not m.statBreakdown[1000])
    AP.serverAttuneLoaded = false
    AP:OpenUI("top")
    local p = AttuneParserFrame.tabPanels.top
    p.RefreshData()
    assert(#p.data == 0)
    AP.serverAttuneLoaded = true
    p.searchQuery = "Непроглядная Пучина"
    p.RefreshData()
    assert(#p.data == 1 and p.data[1].zone.zoneId == 719)
end

function cases.ap_requirements_and_dynamic_tiers()
    setup()
    function UnitLevel() return 79 end
    local usable, account = AP:CanHeroAbsorb(2100008)
    assert(not usable and account)
    function UnitLevel() return 80 end
    _FireEvent("PLAYER_LEVEL_UP", 80)
    assert(AP:CanHeroAbsorb(2100008))
    local z = AP:GetZoneAnalysis(6125)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATTUNE_TIERS", "0:20;1:30;2:50;3:85", "WHISPER", UnitName("player"))
    assert(AP:GetItemInfo(2100094).fullMaxStats == 255)
    assert(AP:GetZoneAnalysis(6125).newMaxStats < z.newMaxStats)
    function GetNumSkillLines() return 1 end
    function GetSpellInfo() return "Горное дело" end
    function GetSkillLineInfo() return "Горное дело", false, false, 174 end
    assert(AP.HeroRestriction(AP.ParseItemRecord(9465)) == "skill")
    function GetSkillLineInfo() return "Горное дело", false, false, 175 end
    assert(not AP.HeroRestriction(AP.ParseItemRecord(9465)))
end

function cases.ap_class_filters()
    setup()
    function UnitClass() return "Шаман", "SHAMAN" end
    CanDualWield, IsSpellKnown, GetSpellInfo = nil, nil, nil
    assert(not AP:CanHeroAbsorb(13399, nil, nil, true))
    function IsSpellKnown(id) return id == 30798 end
    _FireEvent("SPELLS_CHANGED")
    assert(AP:CanHeroAbsorb(13399, nil, nil, true))
    IsSpellKnown = nil
    local classes = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST",
        "DEATHKNIGHT", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
    for _, cls in ipairs(classes) do
        UnitClass = function() return cls, cls end
        AP:InvalidateCaches(false)
        local zones = AP:GetRecommendations({scope="hero", mode="new", limit=0, onlyInstances=true})
        assert(#zones > 0)
        for _, z in ipairs(zones) do
            local low, high, seen = 0, 0, {}
            for _, m in ipairs(z.members) do
                local key = m.id .. ":" .. m.sfx
                assert(not seen[key] and m.high >= m.remStats)
                seen[key] = true
                low, high = low + m.remStats, high + m.high
            end
            assert(z.totalRemainStats == low and z.totalHigh == high and #z.members == z.totalPool)
            assert(z.unknownStatsCount == 0)
        end
    end
end

function cases.ap_unique_drop_identity()
    local summary = { seen={}, total=0, new=0, done=0, forge=0, low=0, high=0 }
    local a = { id=42, sfx=-5, tier=0, remStats=4, high=4 }
    local b = { id=42, sfx=-6, tier=-1, remStats=5, high=7 }
    AP.AddUniqueDrops(summary, { members={a,b} })
    AP.AddUniqueDrops(summary, { members={a} })
    assert(summary.total == 2 and summary.forge == 1 and summary.new == 1)
    assert(summary.low == 9 and summary.high == 11)
end

if not TP then return cases end

function cases.tp_scope_modes_and_exact_destinations()
    setup()
    local function open(id, scope, status, count)
        assert(AP:OpenInstanceItems(id, { scope=scope, status=status }))
        local f = TalorianAnalysisFrame
        assert(f.selTitle:GetText():find(AP.Data.Zones[id].name, 1, true))
        if count then assert(f.selSub:GetText():find("Показано " .. count .. " ", 1, true)) end
        return f
    end
    open(6125, "account", "new", 227)
    open(6125, "hero", "new", 105)
    open(4812, "hero", "new", 383)
    for id = 990001, 990006 do assert(not open(id, "hero", "new").targetBtn:IsShown()) end
    assert(not open(3535, "hero", "new").targetBtn:IsShown())
    assert(not TalorianTP_OpenAnalysisForZone(99999998, "Цитадель Ледяной Короны"))
    CustomAttuneProgress = function(id) return id % 2 == 0 and 0 or -1 end
    AP:InvalidateCaches(true)
    AP:OpenUI("top")
    local p = AttuneParserFrame.tabPanels.top
    for mode, count in pairs({new=181, forge=202}) do
        AP:SetSetting("topMode", mode)
        p.RefreshData()
        local found = false
        for _, row in ipairs(p.rows) do
            local z = row._rowData and row._rowData.zone
            if z and z.zoneId == 4812 then
                row.ejBtn._scripts.OnClick(row.ejBtn, "LeftButton")
                assert(TalorianAnalysisFrame.selSub:GetText():find("Показано " .. count .. " ", 1, true))
                found = true
            end
        end
        assert(found)
    end
end

function cases.tp_wednesday_and_snapshot()
    setup()
    local dest = { attune=4812, isRaid=true, exp="WotLK" }
    local live = TP.GetZoneAnalysisCached(dest, 4, AP)
    AP.serverAttuneLoaded = false
    local saved = TP.GetZoneAnalysisCached(dest, 4, AP, nil, true)
    assert(saved._fromSnapshot and not saved.progressReady)
    for _, key in ipairs({"newImmediateStats", "newMaxStats", "forgeRemainStats", "immediateHigh", "newHigh", "forgeHigh"}) do
        assert(saved[key] ~= nil and saved[key] == live[key])
        assert(saved.byDiff[4][key] == live.byDiff[4][key])
    end
    AP.serverAttuneLoaded = true
    CustomAttuneProgress = function() return 0 end
    AP.GetActiveDailyGift = function() return {isWednesday=true} end
    TalorianTP_ToggleTopWindow()
    for _, row in ipairs(_FRAMES) do
        local d = rawget(row, "rowData")
        if d and d.kind == "zone" and d.rank == 1 then
            assert(d.status == "need" and d.za.newCount == 0 and d.za.forgeRemainStats > 0)
            assert(d.statsText == "+" .. AP.GainText(d.za.forgeRemainStats, d.za.forgeHigh))
            return
        end
    end
    error("Wednesday list empty")
end

return cases
