-- Suite 43. Each case has fresh SavedVariables and the real TOC modules.
local AP, TP = AttuneParser, TalorianTP
local cases = {}

function geterrorhandler() return error end

local function message(prefix, body)
    _FireEvent("CHAT_MSG_ADDON", prefix, body, "WHISPER", UnitName("player"))
end

local function close(a, b)
    assert(math.abs(a - b) < 0.00001, tostring(a) .. " vs " .. tostring(b))
end

function cases.ap_unknown_tooltips_not_retained()
    GetItemInfo = function() end
    AP.ExtractLiveStatsAndMeta = function() end
    for id = 8500000, 8500099 do
        AP:GetItemInfo(id)
        AP:GetItemStats(id, -100)
        AP.IsOnlyHeavyQuest(id)
        assert(not AP._mem.itemMetaCache[id] and not AP._mem.sourceCache[id])
        assert(not AP._mem.statusCache()[id] and AP._mem.heavyQuestCache()[id] == nil)
        assert(not (AttuneParserDB and AttuneParserDB.seenSuffixes and AttuneParserDB.seenSuffixes[id]))
    end
end

function cases.ap_zone_misses_and_valid_keys()
    for id = 8500000, 8500099 do
        assert(AP:GetZoneAnalysis(id).totalPool == 0)
    end
    assert(not next(AP._mem.zoneCache()))
    assert(AP:GetZoneAnalysis(4812) == AP:GetZoneAnalysis(4812, { scope = "invalid", diffId = 500 }))
end

function cases.ap_suffix_factor_and_cold_link()
    local n = 0
    AP.ExtractLiveStatsAndMeta = function(id, link)
        n = n + 1
        local val = tonumber(link:match(":(%d+):80$"))
        if val ~= 99 then return { stats = { [5] = val }, coreSum = val } end
    end
    local function score(uid)
        return select(2, AP:GetItemStats(2100119, "item:2100119:0:0:0:0:0:-39:" .. uid .. ":80"))
    end
    assert(score(40) == 40 and score(40) == 40 and n == 1)
    assert(score(60) == 60 and n == 2)
    assert(score(99) == 0 and score(60) == 60 and n == 3)
end

function cases.ap_msv_pre_patch_suffix()
    AttuneParserDB = { seenSuffixes = { [2100119] = { [-6] = { coreSum = 999, stats = {} } } } }
    AP.ExtractLiveStatsAndMeta = function() return { coreSum = 47, stats = { [5] = 47 } } end
    assert(select(2, AP:GetItemStats(2100119, -6)) == 47)
    assert(AttuneParserDB.seenSuffixes[2100119][-6].revision == 1303)
end

function cases.ap_source_and_spawn_replay()
    local id = 2100119
    local function packet(first, src, pt)
        message("ASMSG_ATC_ITEM", id .. "\t" .. first .. "\t1:60576:6125:1008:17:MSV:" .. src .. ":0:0:0:0:0")
        message("ASMSG_ATC_SPAWNS", "60576\t" .. first .. "\t1008:6125:50:" .. pt)
    end
    packet(1, "a", 1)
    packet(0, "b", 2)
    local cached = AP:GetItemSources(id)
    for i = 1, 30 do packet(0, "b", 2) end
    assert(#AP.serverItemSources[id] == 2 and #AP.serverSpawns[60576] == 2)
    assert(AP:GetItemSources(id) == cached)
    packet(1, "c", 3)
    assert(#AP.serverItemSources[id] == 1 and AP.serverSpawns[60576][1].y == 3)
end

function cases.ap_tier_replay_and_changes()
    local function tiers(last) message("ASMSG_ATTUNE_TIERS", "0:20;1:30;2:50;3:" .. last) end
    tiers(90)
    local z = AP:GetZoneAnalysis(4812)
    tiers(90)
    assert(AP:GetZoneAnalysis(4812) == z)
    tiers(91)
    assert(AP:GetZoneAnalysis(4812) ~= z and AP.TIER_PCT[3] == 91)
end

function cases.ap_zone_batches_owned_invalidation()
    local before = AP._ownedEpoch
    message("ASMSG_ATC_ZONE", "6125\t1\t2100000:4:1:1:1:1:100;2100001:4:1:1:1:1:100")
    assert(AP.serverAbsorbedItems[2100000] and AP.serverAbsorbedItems[2100001])
    assert(AP._ownedEpoch == before + 1)
end

function cases.ap_msv_loot_and_sources()
    local ids = AP.Data.ZoneItems[6125]
    assert(#ids == 227 and AP:GetZoneMaxDiffs(6125) == 1)
    local counts, suffix, epic = {}, 0, 0
    for i, id in ipairs(ids) do
        local rec, source = AP.ParseItemRecord(id), AP:GetItemSources(id).list[1]
        assert(id == 2099999 + i and rec.primaryZone == 6125 and rec.req == 80 and rec.allowCls > 0)
        assert(source.mapId == 1008 and source.name ~= "" and rec.name and rec.name ~= "")
        if source.st == 2 then assert(source.smp == 214383 and source.name:find("Элегон", 1, true)) end
        counts[source.smp] = (counts[source.smp] or 0) + 1
        if rec.hasRandomSuffix then
            assert(rec.coreSum == 0 and not next(rec.stats))
            assert((rec.ilvl == 188 and rec.quality == 2) or (rec.ilvl == 213 and rec.quality == 3))
            suffix = suffix + 1
        else
            assert(rec.ilvl == 300 and rec.coreSum > 0 and rec.quality == 4)
            epic = epic + 1
        end
    end
    assert(suffix == 108 and epic == 119 and counts[214383] == 19 and counts[60576] == 108)
    for _, npc in ipairs({ 59915, 60009, 60143, 60709, 60399 }) do assert(counts[npc] == 20) end
end

function cases.ap_suffix_counts_match_filtered_pool()
    local z = AP:GetZoneAnalysis(6125, { scope = "account", includeItems = true, excludeGreen = false })
    assert(z.totalPool == 227 and z.randomSuffixNew == 108 and #z.newItems == 227)
    assert(z.newCount == z.byDiff[1].newCount and z.newCount == z.totalPool)
    local green = AP:GetZoneAnalysis(6125, { scope = "account", excludeGreen = true })
    assert(green.totalPool == 173 and green.randomSuffixNew == 54)
    CustomAttuneAbsorbedSet = { [2100119] = true }
    z = AP:GetZoneAnalysis(6125, { scope = "account", includeItems = true, excludeGreen = false })
    -- Entry-wide completion does not identify a particular roll.
    assert(z.newCount == 227 and z.forgeCount == 0)
    CustomAttuneProgress = function(id, suffix)
        if id == 2100119 and suffix == 0 then return 0 end
        return -1
    end
    AP:InvalidateItemStatus(2100119)
    z = AP:GetZoneAnalysis(6125, { scope = "account", includeItems = true, excludeGreen = false })
    assert(z.newCount == 226 and z.forgeCount == 1 and z.randomSuffixForge == 1)
    assert(z.forgeByTier[0] == 1 and #z.forgeItems == 1 and z.forgeItems[1].gainRem > 0)
end

function cases.ap_xp_no_extra_inventory_scan()
    local calls = 0
    GetInventoryItemLink = function() calls = calls + 1 end
    AP:GetParagonXPBreakdown()
    assert(calls == 0)
    local eq = AP:GetEquippedAttuneProgress()
    AP:GetParagonXPBreakdown(eq)
    assert(calls == 19)
end

function cases.ap_profession_guild_quest_rounding()
    IsInGuild = function() return true end
    AP.mentorWhere = { v2 = true, guildPct = 25 }
    IsSpellKnown = function(id) return id == 413025 end
    GetInventoryItemLink = function(_, slot) if slot == 1 then return "item:2100000" end end
    AP.CanHeroAbsorb = function() return true end
    AP.GetItemServerStatus = function() return { ipTier = 0, ipNeed = 1392, ipXp = 0 } end
    local eq = AP:GetEquippedAttuneProgress({ xpMult = 3, professionPct = 1 })
    close(eq.xpMult, 3.975)
    assert(eq.professionPct == 6 and eq.dungeonXP == 1392 and eq.normalXP == 396)
    assert(eq.questsToFinishAllDungeon == 1 and eq.questsToFinishAllNormal == 4)
    assert(AP.EstimateItemRequiredXp(1) == 1 and AP.EstimateItemRequiredXp(300) == 21600)
end

function cases.ap_profession_highest_aura()
    IsSpellKnown = nil
    UnitAura = function(_, i)
        if i <= 2 then return "Чутьё эссенций", nil, nil, nil, nil, nil, nil, nil, nil, nil, i == 1 and 413023 or 413021 end
    end
    local eq = AP:GetEquippedAttuneProgress()
    assert(eq.professionPct == 4 and eq.normalXP == 104)
end

function cases.ap_msv_key_and_limit()
    local function xp(l, m, k) return AP:GetAttuneInstanceXP(l, m, k) end
    close(xp(1, 1008).mobMult, 2)
    close(xp(4, 1008).mobMult, 4)
    assert(xp(4, 1008).cap == 8000 and xp(3, 1008).cap == 6000)
    close(xp(1, 33, 1).mobMult, 1.2)
    close(xp(1, 269, 21).mobMult, 1.2 * 1.4)
    close(xp(1, 269, 22).mobMult, 1.2 * 1.44)
    close(xp(1, 269, 99).mobMult, 1.2 * 3)
    assert(xp(1, 999999).mobMult == nil)
end

local function rankMessage(active)
    message("ASMSG_TITAN_RANK", "10\t2\t10\t1\t" .. active ..
        "\t2:1:1:0:0:1.04:0:0:0:10:0:0:0:0:0;10:1:1:0:0:1.25:0:0:0:60:0:0:0:0:0")
end

function cases.ap_titan_instance_not_selection()
    rankMessage(10)
    local rank = AP.instanceRank
    assert(rank and rank.step == 10)
    local x = AP:GetAttuneInstanceXP(4, 1008, nil, rank)
    assert(x.cap == 20000 and x.mobMult == 5)
    assert(AP:GetAttuneInstanceXP(3, 1008, nil, rank).cap == 6000)
    rankMessage(0)
    assert(not AP.instanceRank)
    rankMessage(2)
    _FireEvent("PLAYER_ENTERING_WORLD")
    assert(not AP.instanceRank)
end

function cases.ap_paragon_live_and_passive()
    serverData = nil
    message("ASMSG_PARAGON_DATA_RESPONSE", "level:500;stat19:30;stat19Pending:10;dlvl:4;dlvlBonus:25;mapXP:50;x2:1;")
    rankMessage(10)
    local p = AP:GetParagonXPBreakdown()
    assert(p.paragonPerkPts == 20 and p.paragonDlvlBonus == 85 and p.paragonVowPct == 10)
    close(p.paragonMobMult, 2 * 1.10 * 1.85 * 0.5 * 1.1)
    message("ASMSG_PARAGON_XP", "1\t100\t1000")
    assert(AP:GetParagonXPBreakdown().paragonVowPct == 20)
    serverData = { level = 499, mapXP = 0, dlvl = 3, dlvlBonus = 15 }
    p = AP:GetParagonXPBreakdown()
    assert(p.paragonVowPct == 20 and p.paragonMapXP == 50 and p.paragonDlvlBonus == 85)
end

function cases.ap_keep_permanent_bonuses_across_maps()
    serverData = nil
    message("ASMSG_PARAGON_DATA_RESPONSE", "level:1000;stat19:32;dlvl:4;dlvlBonus:25;mapXP:0;")
    rankMessage(10)
    _FireEvent("PLAYER_ENTERING_WORLD")
    local p = AP:GetParagonXPBreakdown()
    assert(p.paragonVowPct == 20 and p.paragonPerkPct == 16)
    assert(p.paragonDlvl == 0 and p.paragonMapXP == 100 and not p.instanceRank)
end

function cases.ap_modifier_events_only_on_changes()
    local changes, auras = 0, 0
    AP:RegisterCallback("XP_MODIFIERS_UPDATED", function() changes = changes + 1 end)
    AP:RegisterCallback("DAILY_GIFT_UPDATED", function() auras = auras + 1 end)
    rankMessage(10)
    rankMessage(10)
    rankMessage(0)
    assert(changes == 2)
    AP:GetActiveDailyGift()
    UnitAura = function(_, i)
        if i == 1 then return "Чутьё", nil, nil, nil, nil, nil, nil, nil, nil, nil, 413025 end
    end
    for i = 1, 2 do
        _FireEvent("UNIT_AURA", "player")
        for j = 1, 5 do _TickAll(0.1) end
    end
    assert(auras == 1 and AP.activeGift.professionPct == 6)
end

function cases.ap_trim_only_empty_legacy_rows()
    local saved = { [123] = {}, [456] = { [-3] = { coreSum = 50 } } }
    AttuneParserDB = { seenSuffixes = saved }
    _FireEvent("ADDON_LOADED", "AttuneParser")
    assert(saved[123] == nil and saved[456][-3].coreSum == 50)
end

function cases.ap_valdris_two_scaling_factors()
    local calls = 0
    local links = { "item:2100119:0:0:0:0:0:-39:40:80", "item:2100119:0:0:0:0:0:-39:60:80" }
    GetContainerNumSlots = function(b) return b == 0 and 2 or 0 end
    GetContainerItemLink = function(b, s) if b == 0 then return links[s] end end
    GetItemInfo = function(arg)
        if type(arg) == "number" then
            return "Belt", "item:2100119:0:0:0:0:0:0:0:80", 3, 213, 80, "armor", "", 1, "INVTYPE_WAIST", "icon"
        end
    end
    AP.ExtractLiveStatsAndMeta = function(_, link)
        calls = calls + 1
        return { coreSum = tonumber(link:match(":(%d+):80$")), stats = {} }
    end
    AP.forgeBag = { [0] = { [1] = 0, [2] = 0 } }
    AP:SetValdrisSort("stats_desc")
    local p = AP:GetValdrisPickerItems("bags", "")
    assert(#p == 2 and p[1].coreStats == 60 and p[2].coreStats == 40)
    assert(p[1].link == links[2] and p[2].link == links[1])
    AP:GetValdrisPickerItems("bags", "")
    assert(calls == 2)
end

function cases.ap_map_ids_match_sources()
    local maps = {}
    for _, sources in pairs(AP.Data.Sources) do
        for zone, map in sources:gmatch("%d+:%d+:(%d+):(%d+):%d+:%d+:%d+:%d+") do
            local id = AP.Data.TopMap[tonumber(zone)] or tonumber(zone)
            local z = AP.Data.Zones[id]
            if z and z.mapId and AP.Data.attuneMapMult[tonumber(map)] then
                assert(z.mapId == tonumber(map))
                maps[id] = true
            end
        end
    end
    local n = 0
    for _ in pairs(maps) do n = n + 1 end
    assert(n == 80 and maps[6125] and maps[4812] and maps[6182] and maps[6932])
end

function cases.ap_no_duplicate_static_stats_pass()
    local reads, original = 0, AP.GetItemStats
    function AP:GetItemStats(...)
        reads = reads + 1
        return original(self, ...)
    end
    local z = AP:GetZoneAnalysis(6125, { scope = "account", excludeGreen = false })
    assert(z.totalRemainStats > 0 and reads == 0)
end

local function plain(text)
    return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function xpHelp()
    AP:OpenUI("summary")
    local card = AttuneParserFrame.tabPanels.summary._c2
    local btn = card._xpHelpBtn
    btn._scripts.OnEnter(btn)
    return AP_XPHelpFrame, card, btn
end

local function page(hf, id)
    local tab = hf.tabs[id]
    tab._scripts.OnClick(tab)
    assert(hf.page.id == id and hf:IsShown() and hf.pinned)
    return plain(hf.intro:GetText() .. "\n" .. hf.body:GetText())
end

local function rowText(hf, index)
    local cells = {}
    for _, cell in ipairs(hf.rows[index]) do
        if cell:IsShown() then cells[#cells + 1] = plain(cell:GetText()) end
    end
    return table.concat(cells, "|")
end

function cases.ap_forge_help_rank_and_day()
    serverData = {level=700,stat19=10,dlvl=4,dlvlBonus=100,mapXP=100}
    local hf = xpHelp()
    assert(page(hf,"forge"):find("после ответа",1,true))
    local function click() hf.forgeSwitch._scripts.OnClick(hf.forgeSwitch) end
    local rows = {}
    for i=1,10 do
        local bonus = i==10 and 6 or i/2
        rows[i] = table.concat({i,1,1,0,0,1,bonus,bonus,0,0,0,0,0,0,0},":")
    end
    message("ASMSG_TITAN_RANK","10\t2\t10\t1\t10\t"..table.concat(rows,";"))
    for i=1,10 do _TickAll(0.1) end
    assert(hf.intro:GetText():find("Титан 10",1,true))
    assert(rowText(hf,5)=="4. Титан|до 5%|5-10%|5-10%|15-20%")
    assert(rowText(hf,15)=="Титан 10|5-10%|10-15%|5-10%|25-30%")
    local nr,srv,addon = #_REGIONS,#_SENT_SRV,#_SENT_ADDON
    click()
    assert(rowText(hf,15)=="Титан 10|15-20%|15-20%|10-15%|50-55%")
    assert(not AP:GetActiveDailyGift().isWednesday and hf.forgeSwitch:IsShown())
    page(hf,"hero")
    assert(not hf.forgeSwitch:IsShown() and rowText(hf,15)=="")
    for i=1,12 do page(hf,"forge"); click(); click(); page(hf,"items") end
    assert(#_REGIONS==nr and #_SENT_SRV==srv and #_SENT_ADDON==addon)
    assert(page(hf,"forge"):find("Без Дара Среды",1,true))
end

function cases.ap_xp_help_explains_both_totals()
    IsInGuild = function() return true end
    IsSpellKnown = function(id) return id == 413025 end
    GetGuildNumPerks = function() return 2 end
    GetGuildXP = function() return 25 end
    GetGuildPerks = function(i) return i == 1 and 900064 or 900068, 1 end
    AP.mentorWhere = { v2 = true, guildPct = 25 }
    serverData = { level = 700, stat19 = 50, dlvl = 0, dlvlBonus = 0, mapXP = 100 }
    local hf, card = xpHelp()
    local summary = plain(card.body:GetText())
    assert(hf.page.id == "items" and not hf.pinned)
    local items = page(hf, "items")
    for _, bonus in ipairs({ "Гильдия +25%", "Чутьё эссенций +6%" }) do
        assert(items:find(bonus, 1, true) and summary:find(bonus, 1, true), bonus)
    end
    assert(rowText(hf, 2) == "Разговор или доставка|40|53")
    assert(rowText(hf, 3) == "Обычное задание|100|132")
    assert(rowText(hf, 4) == "Групповое задание|200|265")
    assert(rowText(hf, 5) == "Подземелье или рейд|350|464")
    assert(summary:find("132", 1, true) and summary:find("веха 500 +10%", 1, true))
    local paragon = page(hf, "paragon")
    assert(paragon:find("получите 137", 1, true))
    assert(rowText(hf, 4) == "Опыт Парагона|+25%|125" and rowText(hf, 6) == "Вехи|500 +10%|137")
    local hero = page(hf, "hero")
    assert(hero:find("«Опытность» +25%", 1, true) and not summary:find("оп. ги", 1, true))
    assert(rowText(hf, 5) == "Дар и эликсир вместе|300|300|200" and rowText(hf, 6) == "")
    local dungeon = page(hf, "dungeons")
    assert(rowText(hf, 2) == "Необычная|+0%|+0%|+30%|4 000")
    assert(rowText(hf, 5) == "Титаническая|+100%|+100%|+200%|8 000")
    assert(dungeon:find("15 минут", 1, true))
    local all = items .. paragon .. hero .. dungeon .. summary
    assert(not all:find("ilvl") and not all:find("%d%d%d%d%d%d") and not all:find("римерно", 1, true))
    assert(not all:find("~", 1, true) and not all:match("x1[,.]%d"))
end

function cases.ap_xp_help_refreshes_without_new_hover()
    serverData = { level = 499, stat19 = 0, dlvl = 0, mapXP = 100 }
    local hf, _, btn = xpHelp()
    btn._scripts.OnClick(btn)
    btn._scripts.OnLeave(btn)
    page(hf, "paragon")
    assert(rowText(hf, 6) == "Вехи|Нет|100")
    serverData.level, serverData.dlvl, serverData.dlvlBonus = 500, 4, 25
    rankMessage(10)
    for i = 1, 5 do _TickAll(0.1) end
    assert(hf.pinned and hf.page.id == "paragon")
    assert(rowText(hf, 3) == "Сложность|Титан 10 +85%|185" and rowText(hf, 6) == "Вехи|500 +10%|203")
    page(hf, "dungeons")
    assert(hf.intro:GetText():find("20 000", 1, true))
    rankMessage(0)
    for i = 1, 5 do _TickAll(0.1) end
    assert(not hf.intro:GetText():find("20 000", 1, true) and hf.intro:GetText():find("базовый Титан", 1, true))
    assert(not page(hf, "paragon"):find("Ждём данные о ступени", 1, true) and rowText(hf, 3) == "Сложность|Титаническая +25%|125")
end

function cases.ap_xp_help_names_passive_bonus()
    serverData = { level = 80, stat19 = 0, dlvl = 0, x2 = 1, x2src = 1040174, mapXP = 100 }
    local hf = xpHelp()
    local text = page(hf, "paragon")
    assert(rowText(hf, 2) == "Удвоение|Благословение новичка|200" and not text:find("1040174", 1, true))
    serverData.x2src = 987654
    assert(AP:GetParagonXPBreakdown().paragonX2Source == "Удвоение опыта")
end

function cases.ap_xp_help_waits_for_data()
    serverData, AP.paragonMods = nil, nil
    local hf = xpHelp()
    local text = page(hf, "paragon")
    assert(text:find("данные ещё загружаются", 1, true))
    assert(not text:find("вы получите 100", 1, true) and rowText(hf, 2) == "")
    serverData = { level = 200, stat19 = 0, dlvl = 0 }
    assert(not AP.GetParagonMobExample(AP:GetParagonXPBreakdown()))
    serverData.mapXP, serverData.dlvl = 100, 2
    assert(not AP.GetParagonMobExample(AP:GetParagonXPBreakdown()))
end

function cases.ap_xp_help_map_zero()
    serverData = { level = 1000, stat19 = 40, dlvl = 0, mapXP = 0 }
    local hf = xpHelp()
    local text = page(hf, "paragon")
    assert(text:find("Опыт не начисляется", 1, true) and text:find("Смените зону", 1, true))
    assert(text:find("вехи 500 и 1000 +20%", 1, true) and rowText(hf, 2) == "")
end

function cases.ap_xp_help_steps_keep_only_confirmed_points()
    serverData = { level = 500, stat19 = 29, stat19Pending = 8, dlvl = 4, dlvlBonus = 25, mapXP = 50, x2 = 1 }
    rankMessage(10)
    local hf = xpHelp()
    page(hf, "paragon")
    assert(rowText(hf, 4) == "Опыт Парагона|+10,5%|408")
    assert(rowText(hf, 5) == "Место боя|50% награды|204")
    assert(rowText(hf, 6) == "Вехи|500 +10%|224")
end

function cases.ap_xp_help_missing_guild()
    IsInGuild = function() return true end
    GetGuildXP, GetGuildNumPerks, AP.mentorWhere, AP.guildAttuneBonusPct = nil, nil, nil, nil
    local hf, card = xpHelp()
    assert(rowText(hf, 3) == "Обычное задание|100|-")
    assert(hf.intro:GetText():find("бонус гильдии пока неизвестен", 1, true))
    assert(not card.body:GetText():find("За обычное задание", 1, true))
end

function cases.ap_xp_help_mouse_and_reuse()
    serverData = { level = 700, stat19 = 50, dlvl = 0, mapXP = 100 }
    local hf, card, btn = xpHelp()
    btn._scripts.OnLeave(btn)
    hf.tabs.paragon._scripts.OnEnter(hf.tabs.paragon)
    for i = 1, 5 do _TickAll(0.1) end
    assert(hf:IsShown() and not hf.pinned)
    page(hf, "paragon")
    page(hf, "dungeons")
    page(hf, "hero")
    local regions, sent, addon = #_REGIONS, #_SENT_SRV, #_SENT_ADDON
    AP.GetAttuneXPBonuses = function() error("tab switch scanned auras") end
    AP.GetParagonXPBreakdown = function() error("tab switch re-read character") end
    for i = 1, 10 do
        page(hf, "dungeons")
        page(hf, "hero")
        page(hf, "paragon")
        page(hf, "items")
        assert(rowText(hf, 3):match("^Обычное задание|100|[^|]+$"))
    end
    assert(#_REGIONS == regions and #_SENT_SRV == sent and #_SENT_ADDON == addon)
    card:Hide()
    assert(not hf:IsShown() and not hf.pinned and not hf.eq)
end

function cases.ap_xp_help_incomplete_titan()
    serverData = { level = 700, dlvl = 4, mapXP = 100, stat19 = 0 }
    rankMessage(10)
    local hf, card = xpHelp()
    page(hf, "dungeons")
    assert(hf.intro:GetText():find("Ждём бонус Парагона", 1, true))
    assert(not hf.intro:GetText():find("+60%", 1, true))
    assert(not card.body:GetText():find("Титан 10 +60%", 1, true))
    page(hf, "paragon")
    assert(rowText(hf, 2) == "")
end

function cases.ap_xp_help_mentor_confirms_only_items()
    IsInGuild = function() return true end
    GetGuildXP, GetGuildNumPerks = nil, nil
    AP.mentorWhere, AP.guildAttuneBonusPct = { v2 = true, guildPct = 25 }, 25
    local hf = xpHelp()
    assert(rowText(hf, 3) == "Обычное задание|100|125")
    assert(page(hf, "hero"):find("Бонус «Опытности» пока неизвестен", 1, true))
end

function cases.ap_xp_help_new_item_is_not_complete()
    CustomAttuneProgress, CustomAttuneAbsorbedSet = nil, nil
    GetInventoryItemLink = function(_, slot) if slot == 1 then return "item:51215" end end
    local _, card = xpHelp()
    assert(not card.body:GetText():find("100%", 1, true))
    assert(card.body:GetText():find("Нет данных для расчёта", 1, true))
end

function cases.ap_xp_help_compact_card_keeps_detail()
    AP.mentorWhere = { v2 = true, guildPct = 25 }
    serverData = { level = 700, stat19 = 50, dlvl = 0, mapXP = 100 }
    local hf, card = xpHelp()
    page(hf, "paragon")
    card.body.GetStringHeight = function() return 800 end
    hf.body.GetStringHeight = function() return 210 end
    AP:Fire("XP_MODIFIERS_UPDATED")
    for i = 1, 5 do _TickAll(0.1) end
    local text = plain(card.body:GetText())
    assert(text:find("до 125", 1, true) and text:find("Опыт и ковка", 1, true))
    assert(text:find("Пыль", 1, true) and text:find("Нет данных для расчёта", 1, true))
    assert(hf:GetHeight() > 400 and rowText(hf, 6) == "Вехи|500 +10%|137")
end

function cases.ap_xp_help_other_realm()
    AP.isHardmode = false
    serverData = { level = 500, stat19 = 50, dlvl = 4, dlvlBonus = 25, mapXP = 100 }
    local hf = xpHelp()
    local text = page(hf, "paragon")
    assert(not text:find("Титана", 1, true) and not text:find("500", 1, true))
    assert(not page(hf, "hero"):find("Подземелья", 1, true))
    assert(not page(hf, "dungeons"):find("Могу", 1, true))
end

function cases.ap_xp_saturday_is_realm_specific()
    UnitAura = function(_, i)
        if i == 1 then return "Дар Субботы", nil, nil, nil, nil, nil, nil, nil, nil, nil, 900214 end
    end
    assert(AP.isHardmode and not AP:GetActiveDailyGift().isSaturday)
    AP.isHardmode = false
    assert(AP:GetActiveDailyGift().isSaturday)
end

if not TP then return cases end
TalorianTP_DB = { enabled = true, zoneCache = {} }

local icc = { attune = 4812, isRaid = true, exp = "WotLK" }

function cases.tp_request_map_is_output_only()
    local req = {}
    local one = TP.GetZoneAnalysisCached(icc, 1, AP, req)
    local two = TP.GetZoneAnalysisCached(icc, 2, AP, req)
    assert(two ~= one and two.diffId == 2 and req[4812] == two)
    AP:InvalidateZoneCache(4812)
    assert(TP.GetZoneAnalysisCached(icc, 2, AP, req) ~= two)
end

function cases.tp_snapshot_and_readiness()
    AP.serverAttuneLoaded = true
    local live = TP.GetZoneAnalysisCached(icc, 4, AP)
    AP.serverAttuneLoaded = false
    CustomAttuneAbsorbedSet = {}
    TP.GetZoneAnalysisCached(icc, 4, AP, nil, false)
    local saved = TP.GetZoneAnalysisCached(icc, 4, AP, nil, true)
    assert(saved._fromSnapshot and saved.byDiff[4].total == live.byDiff[4].total)
    assert(saved.byDiff[4].completed == live.byDiff[4].completed)
    assert(saved.byDiff[4].inProgressCount == live.byDiff[4].inProgressCount)
    CustomAttuneAbsorbedSet[51215] = true
    local current = TP.GetZoneAnalysisCached(icc, 4, AP, nil, true)
    assert(not current._fromSnapshot)
end

function cases.tp_empty_native_set_fills_after_cold_scan()
    CustomAttuneAbsorbedSet = {}
    local z = TP.GetZoneAnalysisCached(icc, nil, AP)
    local scan = TalorianTP_ScanAbsorbedItems()
    assert(scan.total == 0 and TalorianTP_ScanAbsorbedItems() == scan)
    CustomAttuneAbsorbedSet[51215] = true
    local live = TP.GetZoneAnalysisCached(icc, nil, AP, nil, true)
    assert(live.forgeCount == z.forgeCount + 1 and TalorianTP_ScanAbsorbedItems().total == 1)
end

function cases.tp_old_snapshot_suffixes_once()
    CustomAttuneAbsorbedSet = nil
    local key = UnitName("player") .. "@" .. GetRealmName()
    TalorianTP_DB.zoneCache[key] = { ["4812:0"] = { atlas = AP.Data.atlasRevision, t = 8, c = 1, n = 2, rn = 3, f = 1, rf = 1 } }
    local s = TP.GetZoneAnalysisCached(icc, nil, AP, nil, true)
    assert(s._fromSnapshot and s.newCount == 5 and s.forgeCount == 2)
end

function cases.tp_unchanged_locks_reuse_epoch()
    GetNumSavedInstances = function() return 1 end
    GetSavedInstanceInfo = function() return "ICC", 1, 60, 1, true, false, nil, true, 10 end
    TP.RefreshRaidLocks()
    local before = TP._lockEpoch
    TP.RefreshRaidLocks()
    assert(TP._lockEpoch == before)
    GetNumSavedInstances = function() return 0 end
    TP.RefreshRaidLocks()
    assert(TP._lockEpoch == before + 1)
end

function cases.tp_ported_targets_are_analysis_only()
    local calls = 0
    TalorianTP_SetTarget = function() calls = calls + 1 end
    TP.EnsureAttuneParserBridge()
    AP.serverAttuneLoaded=true
    for _,zone in ipairs({5035,6182,5088,4950,6932}) do
        assert(not AP:HasTalorianDestination(zone))
        assert(not TalorianTP_SelectZone(zone, "Нексус"))
        for mode=1,2 do
            assert(TalorianTP_OpenAnalysisForZone(zone,nil,{scope="account",diffId=mode,status="new"}))
            local f=TalorianAnalysisFrame
            assert(not f.targetBtn:IsShown() and f.itemRows[1]:IsShown() and f.itemRows[1].itemData)
        end
    end
    assert(calls==0 and AP:HasTalorianDestination(4812))
end

function cases.tp_msv_gate_is_not_a_teleport()
    local calls = 0
    TalorianTP_SetTarget = function() calls = calls + 1 end
    assert(TalorianTP_OpenAnalysisForZone(6125, nil, { query = "Элегон" }))
    local f = TalorianAnalysisFrame
    assert(f.selTitle:GetText():find("Могу", 1, true) and f.targetBtn.txt:GetText() == "Вход в Даларане")
    f.targetBtn._scripts.OnClick(f.targetBtn)
    assert(calls == 0 and not TalorianTP_SelectZone(6125))
end

function cases.tp_search_without_full_item_rebuild()
    local calls, original = 0, AP.GetItemInfo
    function AP:GetItemInfo(...)
        calls = calls + 1
        return original(self, ...)
    end
    TalorianTP_OpenAnalysisForZone(4812, nil, { query = "z_no_such_item_987654321" })
    assert(calls == 0)
end

function cases.tp_live_zone_wins_without_poisoning_saved_progress()
    CustomAttuneAbsorbedSet = nil
    AP.serverAttuneLoaded = false
    local key = UnitName("player") .. "@" .. GetRealmName()
    TalorianTP_DB.zoneCache[key] = { ["4812:0"] = { atlas = AP.Data.atlasRevision, t = 528, f = 10 } }
    message("ASMSG_ATC_ZONE", "6125\t1\t2100000:4:1:1:1:1:100")
    assert(TP.GetZoneAnalysisCached(icc, nil, AP, nil, true)._fromSnapshot)
    message("ASMSG_ATC_ZONE", "4812\t1\t51215:0:4:3:1:8:100")
    local z = TP.GetZoneAnalysisCached(icc, nil, AP, nil, true)
    assert(not z._fromSnapshot and z.forgeCount == 1)
    assert(TalorianTP_DB.zoneCache[key]["4812:0"].f == 10)
end

function cases.tp_search_cold_suffix_name()
    GetItemInfo = function() end
    AP.serverZoneItems[6125] = { [2100143] = { suffix = -23 } }
    AttuneParserDB = { seenSuffixes = { [2100143] = { [-23] = {
        name = "SURVIVAL", stats = { [7] = 32 }, coreSum = 32, uid = 1090, revision = 1303,
    } } } }
    TalorianTP_OpenAnalysisForZone(6125, nil, { status = "all", query = "SURVIVAL" })
    assert(TalorianAnalysisFrame.selTitle:GetText():find("Могу", 1, true))
end

function cases.tp_search_after_item_load()
    GetItemInfo = function() end
    local opts = { status = "all", query = "SURVIVAL" }
    TalorianTP_OpenAnalysisForZone(4812, nil, opts)
    GetItemInfo = function(id) if id == 51215 then return "SURVIVAL" end end
    AP:GetItemInfo(51215) -- client provided a new name while inspecting this item
    TalorianTP_OpenAnalysisForZone(4812, nil, opts)
    assert(TalorianAnalysisFrame.selTitle:GetText():find("Цитадель", 1, true))
end

function cases.tp_held_forge_is_not_progress()
    GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end
    GetContainerItemLink = function() return "item:2100000" end
    AP.forgeBag = { [0] = { [1] = 3 } }
    CustomAttuneProgress = function() return 0, nil, 0, 0 end
    PrimeAttuneCore = { forgeTierCache = {}, absorbedCache = {} }
    local scan = TalorianTP_ScanAbsorbedItems(true)
    local info = TalorianTP_GetItemForgeInfo(2100000)
    assert(scan.total == 1 and scan.absorbedCount == 0)
    assert(info.tier == 4 and info.absTier == 1 and info.pct == 20 and not info.isAbs)
    assert(not PrimeAttuneCore.absorbedCache[2100000] and not PrimeAttuneCore.forgeTierCache[2100000])
end

function cases.tp_scan_waits_for_forged_item_metadata()
    GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end
    GetContainerItemLink = function() return "item:2999999" end
    AP.forgeBag = { [0] = { [1] = 3 } }
    GetItemInfo = function() end
    assert(TalorianTP_ScanAbsorbedItems().total == 0)
    GetItemInfo = function() return "Helm", nil, 4, 260, 80, nil, nil, nil, "INVTYPE_HEAD" end
    assert(TalorianTP_ScanAbsorbedItems().total == 1)
end

return cases
