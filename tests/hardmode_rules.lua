local AP, TP = AttuneParser, TalorianTP
local cases = {}
local function send(k, payload)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_" .. k, payload, "WHISPER", UnitName("player"))
end

function cases.ap_progress_snapshot_readiness()
    CustomAttuneAbsorbedSet, ATC_StatsLoaded = {}, false
    send("ATTUNE_LIST", "0\t2101000:0:0:10000:1:1")
    assert(not AP:IsAttuneReady())
    send("ATTUNE_STATS", "broken")
    assert(not AP:IsAttuneReady())
    send("ATTUNE_STATS", "1\t2|7=55|9:3:0")
    ATC_StatsLoaded, CustomAttuneAbsorbedSet[9] = true, true
    assert(not AP:IsAttuneReady() and #AP:GetRecommendations({mode="run"}) == 0)
    send("ATTUNE_STATS", "0\t||9:3:0")
    assert(not AP:IsAttuneReady(), "a duplicate cannot complete two pairs")
    send("ATTUNE_STATS", "0\t||9:1:-45")
    assert(AP:IsAttuneReady() and AP.Run.Context().haveCount)
    send("ATTUNE_STATS", "1\t2||9:3:0")
    assert(not AP:IsAttuneReady(), "stale snapshot marked complete")
    send("ATTUNE_STATS", "1\t0||")
    assert(AP:IsAttuneReady() and AP.Run.Context().bonusHi==0)
end

function cases.ap_progress_missing_chunk_recovers_once()
    AP:EnsureSettings()
    AP.InstallWhisperObserver()
    ATC_StatsLoaded = true
    local reads = function()
        local n = 0
        for _,list in ipairs({_SENT_ADDON,_SENT_SRV}) do
            for _,p in ipairs(list) do
                if p.prefix=="ACMSG_ATTUNE_STATS_REQUEST" then n=n+1 end
            end
        end
        return n
    end
    send("ATTUNE_STATS","1\t2|7=55|9:3:0")
    for i=1,130 do _TickAll(.1) end
    assert(not AP:IsAttuneReady() and reads()==1, tostring(reads()))
    send("ATTUNE_STATS","1\t2|7=55|9:3:0")
    for i=1,110 do _TickAll(.1) end
    assert(reads()==1)
    send("ATTUNE_STATS","1\t2|7=55|9:3:0,10:1:0")
    assert(AP:IsAttuneReady())
end

function cases.ap_progress_coalesces_patches()
    send("ATTUNE_STATS","1\t0||")
    for i=1,4 do _TickAll(.1) end
    AP:EnsureSettings()
    local unrelated=AP:GetZoneAnalysis(4812)
    local changed=AP:GetZoneAnalysis(6125)
    local epoch=AP._zoneEpoch
    local n=0
    AP:RegisterCallback("ATTUNE_UPDATED",function() n=n+1 end)
    for i=1,20 do send("ATTUNE_LIST","0\t2100008:0:0:10000:1:1") end
    for i=1,6 do _TickAll(.1) end
    assert(AP._zoneEpoch==epoch+1 and n==1, "list burst "..n)
    assert(AP:GetZoneAnalysis(4812)==unrelated and AP:GetZoneAnalysis(6125)~=changed)
    epoch=AP._zoneEpoch
    for i=1,20 do send("ATTUNE_STATS","1\t1|7=20|2100008:0:0") end
    for i=1,4 do _TickAll(.1) end
    assert(AP._zoneEpoch==epoch+1 and n==2)
end

function cases.ap_progress_orphans_and_native_flags()
    AP:EnsureSettings()
    ATC_StatsLoaded, CustomAttuneAbsorbedSet = true, {[9]=1}
    send("ATTUNE_STATS","0\t||9:1:0")
    assert(not AP:IsAttuneReady())
    send("ATTUNE_STATS","1\tbad|7=55|9:1:0")
    assert(not AP:IsAttuneReady())
    send("ATTUNE_STATS","1\t2|7=55|9:1:0,09:1:-0")
    assert(not AP:IsAttuneReady())
    send("ATTUNE_STATS","0\t||10:3:-27")
    assert(AP:IsAttuneReady())
    send("ATTUNE_STATS","0\t||10:3:-27")
    assert(AP:IsAttuneReady(), "a late duplicate must not reopen an accepted snapshot")
    send("ATTUNE_STATS","1\tbad|7=55|9:1:0")
    assert(not AP:IsAttuneReady(), "native progress has just been cleared")
    send("ATTUNE_STATS","1\t1|7=55|9:1:0")
    assert(AP:IsAttuneReady())
end

function cases.ap_progress_gain_before_account_snapshot()
    ATC_StatsLoaded, CustomAttuneAbsorbedSet=true,{[9]=true}
    send("ATTUNE_GAINED","9|7=12|1|0")
    assert(not AP:IsAttuneReady())
    send("ATTUNE_STATS","1\t1|7=12|9:1:0")
    assert(AP:IsAttuneReady())
end

function cases.ap_progress_stats_only_duplicates()
    local first, last = "1\t2|7=55,45=-3|9:3:0", "0\t||10:1:-45"
    local events=0
    AP:RegisterCallback("ATTUNE_UPDATED",function() events=events+1 end)
    local before=AP._zoneEpoch or 1
    for i=1,20 do
        send("ATTUNE_STATS",first)
        send("ATTUNE_STATS",last)
        _TickAll(.1)
    end
    assert(AP:IsAttuneReady() and events==1 and AP._zoneEpoch==before+1,events)
    send("ATTUNE_STATS",first)
    send("ATTUNE_STATS","0\t||10:2:-45")
    _TickAll(.1)
    assert(events==2, "same header, different last tier")
    send("ATTUNE_STATS","1\t2|7=65|9:3:0")
    send("ATTUNE_STATS","0\t||10:2:-45")
    _TickAll(.1)
    assert(events==3, "changed totals with identical entries")
end

function cases.ap_progress_repeat_wakes_a_waiting_window()
    local first, last = "1\t2|7=55|9:3:0", "0\t||10:1:-45"
    send("ATTUNE_STATS",first)
    send("ATTUNE_STATS",last)
    _TickAll(.2)
    local events=0
    AP:RegisterCallback("ATTUNE_UPDATED",function() events=events+1 end)
    send("ATTUNE_STATS",first)
    assert(not AP:IsAttuneReady())
    send("ATTUNE_STATS",last)
    _TickAll(.2)
    assert(AP:IsAttuneReady() and events==1)
end

function cases.ap_progress_malformed_totals()
    for _,bad in ipairs({"1\t0|nonsense|","1\t1|7=3,7=2|9:3:0","1\t1|7=|9:3:0",
            "1\t1|3=5,,4=3|9:3:0","1\t1|5=2147483648|9:3:0"}) do
        send("ATTUNE_STATS",bad)
        assert(not AP:IsAttuneReady() and not AP.Run.Context().haveCount,bad)
        send("ATTUNE_STATS","1\t1|7=1,45=-3|9:3:0")
        assert(AP:IsAttuneReady() and AP.Run.Context().haveCount)
    end
end

function cases.ap_progress_duplicate_across_frames()
    send("ATTUNE_STATS","1\t0||")
    _TickAll(.2)
    local epoch=AP._zoneEpoch
    for i=1,20 do
        send("ATTUNE_LIST","0\t2100008:0:0:3210:10:30")
        _TickAll(.1)
    end
    assert(AP._zoneEpoch==epoch+1,AP._zoneEpoch-epoch)
    send("ATTUNE_LIST","0\t2100008:0:0:4000:12:30")
    _TickAll(.1)
    assert(AP._zoneEpoch==epoch+2)
end

function cases.ap_progress_has_a_real_finish_line()
    for total = 1, 2000 do
        assert(AP.Rules.Progress(total - 1, total) < 100)
        assert(AP.Rules.Progress(total, total) == 100)
    end
    assert(AP.Rules.Progress(0, 0) == 0)
    assert(AP.Rules.Progress(-10, 10) == 0)
    assert(AP.Rules.Progress(23, 12) == 100)
    send("ATC_SUMMARY", "999:1000:1100:900:2")
    assert(AP:GetAccountCatalogSummary().pctBase == 99)
    send("PARAGON_XP", "999\t1000\t499")
    assert(AP:GetParagonInfo().pct == 99)
end

function cases.ap_paragon_out_of_order()
    serverData = {level = 499, experience = 999, expMax = 1000, dlvl = 0, mapXP = 100, stat19 = 10}
    send("PARAGON_XP", "5\t2000\t500")
    send("PARAGON_XP", "4\t2000\t500")
    send("PARAGON_DATA_RESPONSE", "level:499;experience:999;expMax:1000;dlvl:0;stat19:10;mapXP:100;")
    local p = AP:GetParagonInfo()
    assert(p.level == 500 and p.curXP == 5 and p.maxXP == 2000)
    assert(AP:GetParagonXPBreakdown().paragonVowPct == 10)
    assert(serverData.level == 499)
    if TP then assert(TP.serverCtrl.neck.level == 500) end
end

function cases.ap_live_paragon_modifiers_and_map_change()
    serverData = {level=499, experience=999, expMax=1000, dlvl=1, dlvlBonus=0, mapXP=0, stat19=10}
    send("PARAGON_DATA_RESPONSE", "level:500;experience:5;expMax:2000;maxLevel:20000;dlvl:4;dlvlBonus:100;mapXP:100;stat19:50;")
    local p = AP:GetParagonXPBreakdown()
    assert(p.paragonMapXP == 100 and p.paragonPerkPts == 50 and p.paragonDlvlBonus == 100)
    assert(AP:GetParagonInfo().maxLvl == 20000)
    _FireEvent("PLAYER_ENTERING_WORLD")
    p = AP:GetParagonXPBreakdown()
    assert(p.paragonMapXP == 100 and not p.paragonDifficultyKnown and p.paragonPerkPts == 50)
    assert(serverData.mapXP == 0)
end

function cases.ap_zero_guild_bonus()
    IsInGuild = function() return true end
    GetGuildXP = function() return 30 end
    GetGuildNumPerks = function() return 1 end
    GetGuildPerks = function() return 900064, 5 end
    AP.mentorWhere = {v2 = true, guildPct = 0}
    assert(AP:GetAttuneXPBonuses().normalXP == 100)
    _FireEvent("PLAYER_GUILD_UPDATE")
    assert(AP:GetAttuneXPBonuses().normalXP == 125)
end

function cases.ap_live_perk_definition()
    serverData = {level = 200, stat19 = 24, stat19Pending = 4, dlvl = 0, mapXP = 100}
    assert(AP:GetParagonXPBreakdown().paragonPerkPct == 10)
    send("PARAGON_STATDEFS","1:100:100;19:75:16;20:25:0")
    local p = AP:GetParagonXPBreakdown()
    assert(p.paragonPerkPts == 16 and p.paragonPerkPct == 12)
    serverData.stat1, serverData.stat1Pending = 9, 3
    ParagonStats = {Spent = function() return 99 end}
    local panel = AP:CollectHeroStatsBreakdown({}).paragon
    assert(panel.xpBonusPct == 12 and panel.flat.str == 6 and panel.spentPoints == 22)
    send("PARAGON_STATDEFS","19:75:0")
    assert(AP:GetParagonXPBreakdown().paragonPerkPct == 15)
    send("PARAGON_STATDEFS","19:75")
    assert(AP:GetParagonXPBreakdown().paragonPerkPct == 15)
    send("PARAGON_STATDEFS","1:100:100")
    assert(AP:GetParagonXPBreakdown().paragonPerkPct == 0)
end

function cases.ap_boss_daily_limit()
    local px = { paragonX2Mult = 2, paragonDlvlBonus = 25, paragonPerkPct = 0.5, paragonMapXP = 30, paragonVowPct = 10 }
    local function kill(n, key) return AP.Rules.ParagonKill(px, 103, n, key) end
    assert(kill(10, false)[5] == 84 and kill(11, true)[5] == 84)
    local reduced = kill(11, false)
    assert(reduced[1] == 82 and reduced[2] == 102 and reduced[5] == 33)
end

function cases.ap_multi_level_xp()
    local r, need = AP.Rules, 50000
    for level = 1, 20000 do
        if level > 1 then need = need + 1000 + math.max(0,level-100)*10 + (level%3)*50 end
        assert(r.RequiredXP(level) == need)
    end
    local n = {}
    r.TrackXP(n, 98, 50, r.RequiredXP(98), 100)
    r.TrackXP(n, 103, 250, r.RequiredXP(103), 200)
    local gain = 200
    for i = 98, 102 do gain = gain + r.RequiredXP(i) end
    assert(n.gainedXP == gain)
end

local zones = "1\t4812:20:0:1:2:10:0:0:0:1:0;4987:20:0:1:2:10:0:0:0:1:0"
function cases.ap_one_time_claims()
    send("ATZ_HEAD", "1\t80\t100\t0")
    send("ATZ_LIST", zones)
    send("ATZ_RESULT","0\t1\t4812\t10")
    send("ATZ_LIST", zones)
    send("ATZ_RESULT","0\t1\t4812\t10")
    assert(AP.serverAtz.week == 90 and AP.serverAtz.byId[4812].stN == 2)
    send("ATZ_RESULT","3\t1\t4987\t0")
    assert(AP.serverAtz.week == 90 and not AP:ClaimAtzReward(1,4987))
    send("ATM_LIST","1200\t1\t10:1000:1:2:1:0:0:0")
    send("ATM_RESULT","3\t10")
    assert(not AP:ClaimMilestone(10) and AP:GetMilestonesSummary().claimable == 0)
end

function cases.ap_manual_and_batch_share_budget()
    send("ATZ_HEAD", "1\t90\t100\t0")
    send("ATZ_LIST", zones)
    local s = AP:GetMilestonesSummary()
    assert(s.claimableZone == 2 and s.batchCount == 1)
    assert(AP:ClaimAtzReward(1,4987))
    assert(not AP:ClaimAtzReward(1,4812))
    assert(AP:ClaimAllMilestones() == 0 and AP:GetPendingClaimCount() == 1)
    send("ATZ_HEAD","1\t100\t100\t0")
    send("ATZ_RESULT","0\t1\t4987\t10")
    assert(AP.serverAtz.week == 100)
end

function cases.ap_exchange_inventory_only()
    local ids = AP.FORGE_ITEM_IDS
    AP.GetResourceBankCounts = function() return {[ids.dustEpic] = 300, [ids.frostEmblem] = 60},2,100 end
    GetItemCount = function(id, bank)
        assert(not bank)
        return ({[ids.dustEpic]=40, [ids.dustLeg]=5, [ids.triumphEmblem]=7,
            [45624]=8, [40753]=3, [40752]=4, [ids.frostEmblem]=2})[id] or 0
    end
    send("BAGUM_OPEN","4\t3\t8\t7\t2\t0\t8\t6\t0\t1\t40\t5\t0\t4\t5\t3\t3\t15000")
    local m = AP:GetForgeMaterialStock()
    assert(m.rbDustEpic == 300 and m.dustEpic == 40 and m.epicToLeg == 10 and m.legToTit == 3)
    assert(m.bagumTitCostCopper == 30000 and m.triToFrost == 1 and m.totalFrostPotential == 6)
    send("BAGUM_OPEN","4\t3\t8\t7\t2\t0\t8\t6\t0\t0\t40\t5\t0\t4\t5\t3\t3\t15000")
    m = AP:GetForgeMaterialStock()
    assert(AP.Rules.QuickExchange(m) == 3)
    m.triToFrost = 0
    assert(AP.Rules.QuickExchange(m) == 2)
    m.conquestToFrost = 0
    assert(AP.Rules.QuickExchange(m) == 0)
    assert(m.craftableTit == 0 and m.bagumTitCostCopper == 0 and not AP:ExchangeBagum(0,5,1))
end

function cases.ap_difficulty_and_stats()
    UnitClass = function() return "Паладин", "PALADIN" end
    UnitStat = function() return 100,100,0,0 end
    UnitAttackPower = function() return 1000,0,0 end
    GetSpellBonusDamage = function() return 0 end
    GetSpellBonusHealing = function() return 200 end
    UnitArmor = function() return 3500,3500,3500,0,0 end
    UnitDebuff = function(_,i)
        if i == 1 then return "Титан",nil,nil,nil,nil,nil,nil,nil,nil,nil,91102 end
    end
    send("TITAN_RANK","10\t2\t10\t1\t10\t10:80:200:50:30:1.25:6:6:35:60:60:35:20:50:2")
    local s = AP:CollectHeroStatsBreakdown({mightInt=true})
    assert(s.live.sp == 0 and s.sim.sp == 0 and s.sim.ap == 1687)
    assert(s.sim.armor == 3500 and s.diff.id == 4 and s.diff.mobHp == 304)
    assert(math.abs(s.sim.receivedHeal - 0.1) < 0.00001)
    s = AP:CollectHeroStatsBreakdown({diff=0})
    assert(s.sim.armor == 10000 and s.sim.block == nil)
    assert(AP.Rules.MeleeAP("DRUID",5,6,true) == 16)
    assert(AP.Rules.MeleeAP("MAGE",5,6) == 5)
    assert(AP.Rules.StaminaHP(18) == 18 and AP.Rules.StaminaHP(22) == 40)
    local r = AP.Rules.RatingBonus
    assert(math.abs(r("haste",32.7899895,80,"PALADIN",true)-1.3)<1e-6)
    assert(math.abs(r("haste",32.7899895,80,"PALADIN",false)-1)<1e-6)
    assert(math.abs(r("arp",15.3952999,80,"HUNTER")-1.1)<1e-6)
end

function cases.ap_vault_atomic_and_reset()
    local t = 10
    GetTime = function() return t end
    send("MPLUS_M_VAULT","0")
    assert(not AP:GetMPlusVaultSummary().loaded)
    send("MPLUS_VAULT","1\t15\tTest\t2\t300\t15\tTest\t2\t300\t0\t60\t2\t0")
    send("MPLUS_VAULT_OPT","0\t101")
    send("MPLUS_VAULT_END","")
    assert(not AP:GetMPlusVaultSummary().loaded)
    send("MPLUS_VAULT","1\t15\tTest\t2\t300\t15\tTest\t2\t300\t0\t60\t2\t0")
    send("MPLUS_VAULT_OPT","0\t101")
    send("MPLUS_VAULT_OPT","1\t102")
    send("MPLUS_VAULT_END","")
    local v = AP:GetMPlusVaultSummary()
    assert(v.loaded and v.opts[2] == 102 and v.quick == 1)
    t = 71
    send("MPLUS_M_VAULT","1")
    v = AP:GetMPlusVaultSummary()
    assert(not v.loaded and v.quick == 1 and not v.opts[1] and v.best == 0 and v.ilvl == 0)
end

function cases.ap_master_snapshot()
    local function open(n, kind, where, level)
        local a = {}
        for i = 1, 39 do a[i] = 0 end
        a[1], a[2], a[9], a[14], a[15] = 1, "Season", 22, n, n
        a[26], a[27], a[29], a[30] = kind, where, 631, level
        send("MPLUS_M_OPEN", table.concat(a, "\t"))
    end
    local function finish()
        send("MPLUS_M_STATS", "13\t5\t6\t2\t0\t0\t22\t22\t3")
        send("MPLUS_M_END", "")
        return AP:GetMKeySummary()
    end
    open(1, 1, 1, 17)
    assert(not finish().loaded)
    open(1, 1, 1, 17)
    send("MPLUS_M_VAULT", "2")
    send("MPLUS_M_KEY", "0\t1\t631\ticc\tЦЛК\t17\t1\t30\t0\t0\t0\t1")
    assert(not AP:GetMKeySummary().loaded)
    local k = finish()
    assert(k.level == 17 and k.best == 22 and k.runs == 13 and k.chest and k.dungeon == "ЦЛК")
    assert(AP:GetMPlusVaultSummary().quick == 2)
    open(0, 0, 0, 0)
    send("MPLUS_M_STATS", "-4\t0\t0\t0\t0\t0\t0\t0\t0")
    send("MPLUS_M_END", "")
    assert(AP:GetMKeySummary().level == 17)
    send("MPLUS_M_OPEN", string.rep("0\t",26) .. "0")
    assert(finish().level == 17)
    open(0, 1, 2, 19)
    k = finish()
    assert(k.level == 19 and k.where == 2 and k.dungeon == "" and not k.chest)
    assert(AP.FormatKeySlot(k, true):find("(банк)", 1, true))
    open(0, 2, 3, 20)
    k = finish()
    assert(k.level == 0 and k.choice == 20 and k.where == 3)
    assert(AP.FormatKeySlot(k) == "выбор подземелья +20 (почта)")
    open(0, 0, 0, 0)
    k = finish()
    assert(k.loaded and k.level == 0 and k.choice == 0 and k.dungeon == "")
end

function cases.ap_lock_modes()
    local mode, active, extended = 1,true,false
    local name = "Цитадель Ледяной Короны"
    function GetNumSavedInstances() return 1 end
    function GetSavedInstanceInfo() return name,1,3600,mode,active,extended,0,true,mode%2==1 and 10 or 25 end
    for i=1,4 do
        mode = i
        if TP then TP.RefreshRaidLocks() end
        for d=1,4 do
            assert(AP:IsZoneLocked(4812,name,d) == (d == mode))
            if TP then assert(TP.IsInstanceLocked(name,d,true,"WotLK") == (d == mode)) end
        end
    end
    active = false
    assert(not AP:IsZoneLocked(4812,name,4))
    extended = true
    assert(AP:IsZoneLocked(4812,name,4))
    name = "Око"
    assert(AP:IsZoneLocked(3845,nil) and not AP:IsZoneLocked(4500,nil))
end

if not TP then return cases end

function cases.tp_damage_native_and_replacement()
    UnitGUID = function() return "0x0000000000000001" end
    _FireEvent("PLAYER_REGEN_DISABLED")
    _FireEvent("COMBAT_LOG_EVENT_UNFILTERED",1,"SWING_DAMAGE",UnitGUID(),"Me",1,"0x02","Boss",0,150)
    _FireEvent("COMBAT_LOG_EVENT_UNFILTERED",1,"SPELL_DAMAGE","0x03","Other",2,"0x02","Boss",0,1,"Hit",4,300)
    send("PRIMEMTR","0000000000000001\t0000000000000002\t3000000000")
    _FireEvent("COMBAT_LOG_EVENT_UNFILTERED",2,"SPELL_DAMAGE",UnitGUID(),"Me",1,"0x02","Boss",0,1,"Hit",4,2000000000)
    _FireEvent("COMBAT_LOG_EVENT_UNFILTERED",3,"SPELL_PERIODIC_DAMAGE","0x04","Pet",1,"0x02","Boss",0,1,"Dot",4,50)
    assert(TP.serverCtrl.mtr.totalDmg == 3000000200)
end

function cases.tp_lost_combat_log_entry()
    UnitGUID = function() return "0x0000000000000001" end
    local t = 10
    GetTime = function() return t end
    _FireEvent("PLAYER_REGEN_DISABLED")
    send("PRIMEMTR","1\t2\t5000")
    t = 27
    _FireEvent("COMBAT_LOG_EVENT_UNFILTERED",27,"SWING_DAMAGE",UnitGUID(),"Me",1,"0x02","Boss",0,500)
    assert(TP.serverCtrl.mtr.totalDmg == 5500)
end

function cases.tp_zero_native_after_replacement()
    UnitGUID = function() return "0x0000000000000001" end
    _FireEvent("PLAYER_REGEN_DISABLED")
    send("PRIMEMTR", UnitGUID() .. "\t2\t5000")
    for _, amount in ipairs({0, 500}) do
        _FireEvent("COMBAT_LOG_EVENT_UNFILTERED",1,"SWING_DAMAGE",UnitGUID(),"Me",1,"0x02","Boss",0,amount)
    end
    assert(TP.serverCtrl.mtr.totalDmg == 5500)
end

function cases.tp_opening_hit_expires()
    local t = 100
    function GetTime() return t end
    UnitGUID = function() return "0x0000000000000001" end
    send("PRIMEMTR", UnitGUID() .. "\t2\t1000")
    t = 120
    send("PRIMEMTR", UnitGUID() .. "\t2\t150")
    _FireEvent("PLAYER_REGEN_DISABLED")
    assert(TP.serverCtrl.mtr.active and TP.serverCtrl.mtr.totalDmg == 150)
end

function cases.tp_combat_pause_is_not_a_new_fight()
    local t = 100
    function GetTime() return t end
    function UnitGUID() return "0x0000000000000001" end
    local sc = TP.serverCtrl
    _FireEvent("PLAYER_REGEN_DISABLED")
    t = 101
    send("PRIMEMTR", UnitGUID() .. "\t2\t1000")
    t = 102
    send("PRIMEMTR", UnitGUID() .. "\t2\t1000")
    t = 118
    send("PRIMEMTR", UnitGUID() .. "\t2\t500")
    t = 120
    _FireEvent("PLAYER_REGEN_ENABLED")
    assert(sc.mtr.totalDmg == 2500 and sc.mtr.peakHit == 1000 and sc.mtr.dps == 125)
    t = 121
    send("PRIMEMTR", UnitGUID() .. "\t2\t100")
    assert(sc.mtr.totalDmg == 2600 and sc.mtr.dps == 130 and not sc.mtr.active)
    _FireEvent("PLAYER_REGEN_DISABLED")
    assert(sc.mtr.totalDmg == 0)
end

function cases.tp_pace_out_of_order()
    local t = 100
    function GetTime() return t end
    local sc = TP.serverCtrl
    sc:UpdateParagonProgress(50, 0, 5000)
    t = 160
    for _, xp in ipairs({1000, 850, 1000}) do sc:UpdateParagonProgress(50, xp, 5000) end
    assert(sc.neck.gainedXP == 1000 and sc.neck.ratePerHr == 60000)
    t = 220
    AP.Rules.RefreshPace(sc.neck, t)
    assert(sc.neck.ratePerHr == 30000 and sc.neck.etaSec == 480)
end

return cases
