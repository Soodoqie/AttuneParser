-- Hardmode protocol regressions. Each scenario loads fresh TOCs and in-memory transports.
local AP, TP = AttuneParser, TalorianTP
local cases = {}
local function recv(op, msg)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_" .. op, msg, "WHISPER", UnitName("player"))
end

local function ticks(n)
    for i=1,n do _TickAll(0.1) end
end

local function calls(op, body)
    local n = 0
    for _, list in ipairs({_SENT_ADDON, _SENT_SRV}) do
        for _, pkt in ipairs(list) do
            if pkt.prefix == "ACMSG_" .. op and (not body or pkt.body == body) then n = n + 1 end
        end
    end
    return n
end

local titan10 = "10:80.00:200.00:50.00:30.00:1.25:6.00:6.00:35.00:60.00:60.00:35.00:20.00:50.00:2"
local function titan(active, row)
    recv("TITAN_RANK", "10\t2\t10\t1\t" .. active .. "\t" .. (row or titan10))
end

function cases.ap_titan_base_is_a_reply()
    recv("PARAGON_DATA_RESPONSE", "level:450;experience:55;expMax:1000;dlvl:4;dlvlBonus:100;mapXP:100;stat19:0;")
    assert(not AP.GetParagonMobExample(AP:GetParagonXPBreakdown()))
    titan(0)
    local base = AP:GetParagonXPBreakdown()
    assert(base.rankKnown and not base.instanceRank and base.paragonDlvlBonus == 100)
    assert(AP.GetParagonMobExample(base))
    titan(10)
    local bonus = AP:GetParagonXPBreakdown()
    assert(bonus.paragonDlvlBonus == 160 and bonus.instanceRank.step == 10)
    titan(0)
    assert(AP:GetParagonXPBreakdown().paragonDlvlBonus == 100)
    _FireEvent("PLAYER_ENTERING_WORLD")
    assert(not AP.instanceRank and not AP.instanceRankKnown)
end

function cases.ap_rank_atomic()
    local changes = 0
    AP:RegisterCallback("XP_MODIFIERS_UPDATED", function() changes = changes + 1 end)
    titan(10)
    local saved = AP.instanceRank
    titan(10)
    titan(10,titan10 .. ";" .. titan10)
    titan(10,titan10:sub(1, -3))
    titan(10,titan10:gsub("80%.00","1e9999"))
    titan(10,titan10:gsub("50%.00","101.00"))
    titan(9)
    recv("TITAN_RANK","0\t1\t10\tX\t0\t")
    assert(changes == 1 and AP.instanceRank == saved and saved.damage == 200 and saved.crit == 30)
    titan(10,titan10:gsub("30%.00","31.00"))
    assert(changes == 2 and AP.instanceRank.crit == 31)
end

function cases.ap_difficulty_base_and_rank()
    titan(10)
    local r = AP.Rules.Difficulty(4, AP.instanceRank, "PRIEST")
    assert(r.mobHp == 304 and r.npcDamage == 200 and r.paragon == 160)
    assert(r.classDR == 45 and r.heal == -90 and r.crit == 78 and r.bossCrit == 87.6)
    local base = AP.Rules.Difficulty(4, nil, "PALADIN")
    assert(base.mobHp == 3.8 and base.heal == -80 and base.crit == 48 and base.paragon == 100)
    local epic = AP.Rules.Difficulty(2, AP.instanceRank, "DRUID")
    assert(epic.mobHp == 2.184 and epic.classDR == 35 and epic.bossMelee == 120 and epic.crit == 33)
end

local function inRaid() return true, "raid" end

function cases.ap_forge_conditional_outcomes()
    titan(10)
    local f = AP.Rules.LootForgeChances
    local expected = {
        [0] = {1,1.98,3.8808,6.8608}, [1] = {1,1.98,3.8808,6.8608},
        [2] = {2,2.94,9.506,14.446}, [3] = {2,5.88,9.212,17.092}, [4] = {3,5.82,9.118,17.938},
    }
    local function verify(p, values)
        for i,k in ipairs({"titan","legendary","epic","any"}) do
            assert(math.abs(p[k] - values[i]) < 1e-9, k .. " " .. tostring(p[k]))
        end
    end
    for level = 0,4 do
        verify(f(level,nil,false),expected[level])
        if level < 4 then verify(f(level,AP.instanceRank,false),expected[level]) end
    end
    verify(f(4,AP.instanceRank,false), {9,10.92,8.008,27.928})
    verify(f(4,AP.instanceRank,true), {18,19.68,12.464,50.144})
    verify(f(4,nil,true), {6,11.28,16.544,33.824})
    verify(f(4,{forgeTitan=55,forgeLegendary=9},true),{100,0,0,100})
    assert(f(nil)==nil and f(5)==nil)
end

function cases.ap_forge_chance_bands()
    local band=AP.Rules.ForgeChanceBand
    local forced=AP.Rules.LootForgeChances(4,{forgeTitan=0.1,forgeLegendary=44},true)
    assert(band(forced.epic)=="нет" and band(0)=="нет")
    assert(band(0.01)=="до 5%" and band(4.999)=="до 5%")
    assert(band(5)=="5-10%" and band(10)=="10-15%" and band(100)=="95-100%")
    for level=0,4 do
        for _,wed in ipairs({false,true}) do
            local odds=AP.Rules.LootForgeChances(level,nil,wed)
            for _,p in pairs(odds) do
                local text=band(p)
                assert(not text:find("[.,]") and not text:find("^%d+%%$"), text)
            end
        end
    end
end

function cases.ap_forge_catalogue_not_selection()
    local one = "1:1.45:1.6:0:2:1.02:0.5:1.5:3:5:8:0:0:0:0"
    local rows = titan10 .. ";" .. one
    titan(0,rows)
    assert(not AP.instanceRank and AP.titanRanks[10].gold == 35)
    local snapshot = AP.titanRanks
    titan(1,rows)
    assert(AP.titanRanks==snapshot and AP.instanceRank==snapshot[1])
    local p=AP.Rules.LootForgeChances(4,AP.instanceRank)
    assert(p.titan==3.5 and p.legendary==7.2375)
    titan(10,rows..";"..one)
    titan(10,rows..";11:1:1:0:2:1:1:1:1:1:1:1:1:1:0")
    titan(10,rows:gsub("0%.5:1%.5","0.5:"))
    assert(AP.instanceRank==snapshot[1] and AP.titanRanks==snapshot)
    titan(1,rows:gsub("0%.5:1%.5","1.5:0.5"))
    assert(AP.instanceRank.forgeTitan==1.5 and AP.instanceRank.forgeLegendary==0.5)
    _FireEvent("PLAYER_ENTERING_WORLD")
    assert(not AP.instanceRank and AP.titanRanks[1].forgeTitan==1.5)
    AP:EnsureTitanCatalogue()
    ticks(15)
    assert(calls("TITAN_RANK_INFO")==0)
end

function cases.ap_forge_catalogue_demand()
    IsInInstance = function() return false,"none" end
    AP:EnsureTitanCatalogue()
    IsInInstance = inRaid
    for i=1,20 do AP:EnsureInstanceRank(4); AP:EnsureTitanCatalogue() end
    ticks(30)
    assert(calls("TITAN_RANK_INFO")==1)
    titan(0)
    ticks(110)
    AP:EnsureTitanCatalogue()
    ticks(30)
    assert(calls("TITAN_RANK_INFO")==1)
    AP.isHardmode=false
    AP.titanRanks=nil
    AP:EnsureTitanCatalogue()
    ticks(30)
    assert(calls("TITAN_RANK_INFO")==1 and AP:GetLootForgeHint(4)==nil)
end

local function setGift(id)
    UnitAura = function(_,i)
        if i==1 then return "Дар Среды",nil,nil,nil,nil,nil,nil,nil,nil,nil,id end
    end
end

function cases.ap_forge_hardmode_gift_id()
    setGift(900214)
    assert(not AP:GetActiveDailyGift(true).isWednesday)
    setGift(900203)
    assert(AP:GetActiveDailyGift(true).isWednesday)
    assert(AP:GetLootForgeHint(4):find("30-35%",1,true))
end

function cases.ap_titan_single_demand()
    IsInInstance = inRaid
    AP.InstallWhisperObserver()
    for i=1,30 do AP:EnsureInstanceRank(4) end
    ticks(70)
    AP:EnsureInstanceRank(4)
    ticks(20)
    assert(calls("TITAN_RANK_INFO")==1)
end

function cases.ap_titan_manual_reopen()
    IsInInstance = inRaid
    AP:EnsureInstanceRank(4,true)
    ticks(80)
    AP:EnsureInstanceRank(4,true)
    ticks(60)
    AP:EnsureInstanceRank(4)
    assert(calls("TITAN_RANK_INFO")==1)
    AP:EnsureInstanceRank(4,true)
    ticks(20)
    assert(calls("TITAN_RANK_INFO")==2)
    titan(0)
    ticks(120)
    AP:EnsureInstanceRank(4,true)
    ticks(20)
    assert(calls("TITAN_RANK_INFO")==2)
end

function cases.ap_titan_queued_in_combat_then_answered()
    IsInInstance = inRaid
    _IN_COMBAT=true
    AP:EnsureInstanceRank(4)
    ticks(120)
    AP:EnsureTitanCatalogue()
    titan(10)
    _IN_COMBAT=false
    ticks(60)
    assert(calls("TITAN_RANK_INFO")==0)
end

function cases.ap_titan_native_before_first_hover()
    IsInInstance = inRaid
    AP.InstallWhisperObserver()
    SendServerMessage("ACMSG_TITAN_RANK_INFO", "")
    AP:EnsureInstanceRank(4)
    ticks(55)
    AP:EnsureInstanceRank(4)
    ticks(70)
    AP:EnsureInstanceRank(4)
    ticks(15)
    assert(calls("TITAN_RANK_INFO")==1)
    AP:EnsureTitanCatalogue()
    ticks(20)
    assert(calls("TITAN_RANK_INFO")==2)
end

function cases.ap_titan_outside_late_reply()
    IsInInstance = inRaid
    AP:EnsureInstanceRank(4)
    ticks(15)
    IsInInstance = function() return false,"none" end
    _FireEvent("PLAYER_ENTERING_WORLD")
    titan(10)
    assert(not AP.instanceRank and AP.titanRanks[10])
    AP:EnsureTitanCatalogue()
    ticks(80)
    assert(calls("TITAN_RANK_INFO")==1)
end

function cases.ap_titan_late_reply_while_entering_another_raid()
    IsInInstance = inRaid
    AP:EnsureInstanceRank(4)
    ticks(15)
    _FireEvent("PLAYER_ENTERING_WORLD")
    AP:EnsureInstanceRank(4)
    titan(10)
    assert(not AP.instanceRank and not AP.instanceRankKnown and AP.titanRanks[10])
    ticks(70)
    assert(calls("TITAN_RANK_INFO")==2)
    titan(0)
    assert(AP.instanceRankKnown and not AP.instanceRank)
end

function cases.ap_forge_empty_catalogue()
    titan(0,"")
    assert(not AP.titanRanks and not AP.instanceRankKnown)
    recv("TITAN_RANK","0\t0\t0\t1\t0\t")
    assert(AP.instanceRankKnown and AP.titanRanks.maximum==0)
end

function cases.ap_forge_passive_read_during_gift_change()
    AP:OpenUI("summary")
    local b=AttuneParserFrame.tabPanels.summary._c2._xpHelpBtn
    b._scripts.OnEnter(b)
    local hf=AP_XPHelpFrame
    hf.tabs.forge._scripts.OnClick(hf.tabs.forge)
    local n=0
    AP:RegisterCallback("DAILY_GIFT_UPDATED",function() n=n+1 end)
    setGift(900203)
    _FireEvent("UNIT_AURA","player")
    assert(AP:GetLootForgeHint(4):find("30-35%",1,true))
    ticks(15)
    assert(n==1 and hf.intro:GetText():find("С Даром Среды",1,true))
    _FireEvent("UNIT_AURA","player")
    ticks(15)
    assert(n==1)
    UnitAura=function() end
    _FireEvent("UNIT_AURA","player")
    AP:GetActiveDailyGift()
    ticks(15)
    assert(n==2 and hf.intro:GetText():find("Без Дара Среды",1,true))
end

function cases.ap_forge_reopen_lost_reply()
    IsInInstance=function() return false,"none" end
    AP:OpenUI("summary")
    local b=AttuneParserFrame.tabPanels.summary._c2._xpHelpBtn
    b._scripts.OnEnter(b)
    local hf=AP_XPHelpFrame
    hf.tabs.forge._scripts.OnClick(hf.tabs.forge)
    ticks(200)
    assert(calls("TITAN_RANK_INFO")==1)
    hf:Hide()
    b._scripts.OnEnter(b)
    ticks(150)
    assert(hf.page.id=="forge" and calls("TITAN_RANK_INFO")==2)
end

function cases.ap_titan_native_during_queue()
    IsInInstance = inRaid
    AP.InstallWhisperObserver()
    AP:EnsureInstanceRank(4)
    SendServerMessage("ACMSG_TITAN_RANK_INFO", "")
    ticks(30)
    assert(calls("TITAN_RANK_INFO")==1)
end

function cases.ap_titan_canceled_read()
    IsInInstance = function() return false,"none" end
    AP:EnsureInstanceRank(4)
    ticks(12)
    IsInInstance = inRaid
    AP:EnsureInstanceRank(3)
    ticks(12)
    AP:EnsureInstanceRank(4)
    titan(0)
    ticks(20)
    assert(calls("TITAN_RANK_INFO")==0)
end

function cases.ap_titan_change_before_dispatch()
    IsInInstance = inRaid
    AP:EnsureInstanceRank(4)
    _FireEvent("PLAYER_ENTERING_WORLD")
    AP:EnsureInstanceRank(4)
    ticks(80)
    assert(calls("TITAN_RANK_INFO")==1)
end

function cases.ap_titan_change_during_cooldown()
    IsInInstance = inRaid
    AP:EnsureInstanceRank(4)
    ticks(13)
    _FireEvent("PLAYER_ENTERING_WORLD")
    for i=1,15 do AP:EnsureInstanceRank(4) end
    ticks(30)
    assert(calls("TITAN_RANK_INFO")==1)
    ticks(70)
    assert(calls("TITAN_RANK_INFO")==2)
end

local function storage(mask, rev, count, flags, skill, proto, sort, rows)
    local f = {}
    for i=1,(proto == 10 and 29 or 32) do f[i]=0 end
    f[7], f[9], f[10], f[19], f[20], f[21], f[23] = 4, count or 4, 700, sort or 0, proto or 11, rev or 41, flags or 8
    f[28], f[29] = 1, skill or 120
    if proto ~= 10 then f[30], f[31] = mask or 16191, rows or 20 end
    recv("PETLOOT_STATE", table.concat(f, ":"))
end

local function prepare(proto)
    AP.InstallWhisperObserver()
    StaticPopupDialogs, StaticPopup_Show = {}, function() end
    storage(nil,nil,nil,nil,nil,proto)
end

local function native(body)
    SendAddonMessage("ACMSG_PETLOOT", body, "WHISPER",UnitName("player"))
end

local function summary(cat,n,busy,opts)
    local forged = AP.petLootState.proto >= 12 and 0 or nil
    recv("PETLOOT_JUNK", table.concat({cat, n,n,0,0,0,0,opts or 0,1,busy or 0,forged}, ":"))
end

local function prompt()
    assert(AP:ScanPetLootJunk())
    summary(0, 3)
    return assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
end

function cases.ap_storage_suffix_and_revision()
    prepare()
    recv("PETLOOT_ITEMS","0:1:4:0:4:4:0:0:0:0")
    local row = "0:9001:40384:4:2:5000:0:-12:150:24761:1"
    recv("PETLOOT_ITEM", row)
    local it = AP.petLootItems[9001]
    assert(it.absState == 1 and AP.PetLootLink(it):match(":0:%-12:24761:%d+$"))
    local epoch = AP._ownedEpoch
    recv("PETLOOT_ITEM", row)
    recv("PETLOOT_ITEM", "0:9001:40384:4:2:10000:1:0:0")
    native("list:0:3:16191:20")
    recv("PETLOOT_ITEMS", "0:1:0:3:0:0:0:0:0:0")
    storage()
    assert(it == AP.petLootItems[9001] and epoch == AP._ownedEpoch and AP.petLootState.total==0)
    assert(AP:GetItemOwnedWhere(40384, -12))
    PRIME_PetLoot = {items = {it}}
    storage(nil,42)
    assert(not next(AP.OwnedPetLoot()) and AP._ownedEpoch > epoch)
    assert(not AP:GetItemOwnedWhere(40384,-12))
    native("list:0:0:16191:20")
    recv("PETLOOT_ITEMS","0:1:4:0:4:4:0:0:0:0")
    recv("PETLOOT_ITEM",row)
    assert(next(AP.OwnedPetLoot()))
    storage(nil,42,3)
    assert(not next(AP.OwnedPetLoot()))
end

function cases.ap_storage_take_uses_current_item()
    prepare(13)
    storage(16191,42,0,8,nil,13)
    assert(not AP:TakePetLootItem(999,1))
    storage(16191,43,2,8,nil,13)
    native("list:0:1:16191:20")
    recv("PETLOOT_ITEMS","0:1:2:1:2:2:0:0:0:0")
    recv("PETLOOT_ITEM","0:999:45111:3:0:0:0:0:10:123:0")
    recv("PETLOOT_ITEM","1:1001:45111:1:0:0:0:0:10:123:0")
    assert(not AP:TakePetLootItem(999,4) and not AP:TakePetLootItem(999,1,123))
    AP.serverSync.valdris.batch={started=GetTime()}
    assert(not AP:TakePetLootItem(999,1))
    AP.serverSync.valdris.batch=nil
    assert(AP:TakePetLootItem(999,1,45111) and not AP:TakePetLootItem(999,3))
    assert(not AP:SplitPetLootItem(999))
    native("take:1001:1")
    assert(not AP:TakePetLootItem(1001,1))
    assert(calls("PETLOOT","take:999:1")==1 and calls("PETLOOT","take:1001:1")==1)
    storage(16191,44,1,8,nil,13)
    assert(not AP:TakePetLootItem(999,1,45111))
end

function cases.ap_storage_quantity()
    assert(AP:TakePetLootItem(41,1))
    assert(AP:TakePetLootItem(42,"3"))
    for _,bad in ipairs({0,-1,1.2, "3:1","x", math.huge}) do
        assert(not AP:TakePetLootItem(41,bad) and not AP:TakePetLootItem(bad,1))
    end
    assert(calls("PETLOOT")==2 and calls("PETLOOT","take:41:1")==1 and calls("PETLOOT","take:42:3")==1)
end

function cases.ap_storage_filtered_preview()
    prepare()
    native("list:0:1:65793:15")
    recv("PETLOOT_ITEMS", "0:1:4:1:4:4:0:0:0:0")
    assert(AP.petLootState.filterMask==65793)
    for i=1,12 do AP:ScanPetLootJunk(); ticks(2) end
    assert(calls("PETLOOT","junkscanf:1:65793")==1)
    summary(1,270)
    local p=assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
    assert(p.text:find("250") and not AP:RunPetLootJunk(1))
    p.OnAccept(); p.OnAccept()
    assert(calls("PETLOOT","junkgof:1:65793")==1 and calls("PETLOOT","junkgo:1")==0)
    assert(not AP:StopPetLootJunk() and AP.BankActionBusy())
    summary(1,270,1)
    assert(not AP:StopPetLootJunk())
    recv("DSP_PROG","junk\t3\t250")
    assert(AP:StopPetLootJunk() and not AP:StopPetLootJunk())
    recv("DSP_MASS","3\t250\tcancel\t452:3\t1\t121")
    assert(not AP.BankActionBusy() and not AP:StopPetLootJunk() and AP.petLootState.dspSkill==121)
end

function cases.ap_storage_zero_and_invalid_filter()
    prepare()
    storage(0)
    for _,cat in ipairs({"abc",-1,0.5,5,math.huge}) do assert(not AP:ScanPetLootJunk(cat)) end
    assert(AP:ScanPetLootJunk())
    summary(0,0)
    assert(calls("PETLOOT","junkscanf:0:0")==1 and not AP.petLootJunk.preview)
    native("list:1:1:64:15")
    assert(not AP:ScanPetLootJunk())
    assert(calls("PETLOOT","junkscan:0")==0)
end

function cases.ap_storage_change_during_preview()
    prepare()
    local p=prompt()
    storage(nil,42)
    p.OnAccept()
    ticks(9)
    p=prompt()
    native("list:0:1:16191:20")
    p.OnAccept()
    ticks(9)
    native("list:0:0:16191:20")
    recv("PETLOOT_ITEMS","0:1:4:0:4:4:0:0:0:0")
    p=prompt()
    native("junkopt:0:0")
    p.OnAccept()
    summary(0,3,0,1)
    ticks(9)
    p=prompt()
    recv("DSP_RES","ok\t1\t1\t0\t0\t1\t121")
    p.OnAccept()
    assert(calls("PETLOOT","junkgof:0:16191")==0 and not AP.petLootJunk.preview)
end

function cases.ap_storage_late_replies()
    prepare()
    assert(AP:ScanPetLootJunk())
    native("list:0:0:16:10")
    recv("PETLOOT_ITEMS","0:1:4:0:4:4:0:0:0:0")
    assert(not AP:ScanPetLootJunk())
    summary(0,5)
    assert(not AP.petLootJunk.preview)
    assert(AP:ScanPetLootJunk())
    recv("PETLOOT_JUNK","0:5:0:0:0:0:0:0:1:0")
    assert(not AP.petLootJunk.preview)
    ticks(90)
    local p=prompt()
    ticks(210)
    p.OnAccept()
    assert(calls("PETLOOT","junkgof:0:16")==0)
end

function cases.ap_storage_foreign_batch()
    prepare()
    summary(0,3,1)
    assert(not AP:StopPetLootJunk() and not AP:ScanPetLootJunk())
    recv("DSP_PROG","junk\t1\t3")
    assert(not AP:StopPetLootJunk())
    recv("DSP_MASS","3\t3\t\t452:3\t1\t121")
    assert(not AP.BankActionBusy())
    AP.serverSync.ibSplit.running = true
    assert(not AP:ScanPetLootJunk() and not AP:StopPetLootJunk())
    assert(calls("PETLOOT","junkstop")==0)
end

function cases.ap_storage_cancel_and_timeout()
    prepare()
    local p=prompt()
    p.OnCancel(); p.OnAccept()
    assert(not AP.petLootJunk.busy)
    ticks(8)
    prompt().OnAccept()
    recv("DSP_PROG","junk\t2\t3")
    ticks(112)
    assert(not AP:StopPetLootJunk() and not AP.BankActionBusy())
    assert(calls("PETLOOT","junkgof:0:16191")==1)
end

function cases.ap_storage_out_of_order()
    prepare()
    native("list:0:1:7:10")
    native("list:0:3:8:10")
    recv("PETLOOT_ITEMS","0:1:1:1:1:1:0:0:0:0")
    storage(7)
    assert(not AP:ScanPetLootJunk())
    recv("PETLOOT_ITEMS","0:1:1:3:1:0:0:1:0:0")
    assert(AP:ScanPetLootJunk())
    summary(3,3)
    StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK.OnAccept()
    assert(calls("PETLOOT","junkgof:3:8")==1 and calls("PETLOOT","junkgof:1:8")==0)
end

local sameSize = "0:1:2:1:2:2:0:0:0:0"
local function lootPair(db, first, second, header)
    recv("PETLOOT_ITEMS", header or sameSize)
    recv("PETLOOT_ITEM", "0:" .. db .. ":" .. first .. ":1:0:0:0:0:10:123:0")
    recv("PETLOOT_ITEM", "1:" .. (db+1) .. ":" .. second .. ":1:1:5000:0:0:10:456:1")
end

function cases.ap_storage_coverage_across_pages()
    UnitClass = function() return "Маг", "MAGE" end
    GetItemInfo = function() return nil end
    AP:InvalidateCaches(false)
    prepare(13)
    local opened = 0
    PRIME_PetLoot = {Open=function() opened=opened+1 end}
    local labels,make={},AP.Skin.MakeText
    AP.Skin.MakeText=function(...)
        local fs=make(...)
        labels[#labels+1]=fs
        return fs
    end
    AP:OpenUI("bags")
    AP.Skin.MakeText=make
    local panel=AttuneParserFrame.tabPanels.bags
    for _,button in ipairs(_FRAMES) do
        if type(button.label)=="table" and button.label:GetText()=="Сборщик" then
            local click=button:GetScript("OnClick")
            click(button,"LeftButton")
            assert(opened==0 and panel.filterWhere=="petloot")
            click(button,"RightButton")
            assert(opened==1)
            break
        end
    end
    assert(opened==1)
    local function has(text)
        panel.RefreshData()
        for _,fs in ipairs(labels) do
            if fs:IsShown() and (fs:GetText() or ""):find(text,1,true) then return true end
        end
        return false
    end
    storage(16191,42,11,8,nil,13,0,10)
    assert(has("0 из 11") and has("страниц"))
    native("list:0:0:16191:10")
    recv("PETLOOT_ITEMS","0:2:11:0:11:11:0:0:0:0")
    for row=0,9 do
        -- Same item ID in different stacks and different forge tiers.
        local payload=row..":"..(9700+row)..":2101303:1:"..(row%2)..":0:0:-45:0:123:0"
        recv("PETLOOT_ITEM",payload)
        recv("PETLOOT_ITEM",payload)
    end
    assert(has("10 из 11") and has("страниц"))
    storage(16191,42,11,8,nil,13,0,10)
    assert(has("10 из 11"))
    native("list:1:0:16191:10")
    recv("PETLOOT_ITEMS","1:2:11:0:11:11:0:0:0:0")
    recv("PETLOOT_ITEM","0:9710:2101402:1:0:10000:1:-37:0:456:2")
    assert(has("11 из 11"))
    storage(16191,43,10,8,nil,13,0,10)
    assert(has("0 из 10"))
    storage(16191,44,0,8,nil,13,0,10)
    assert(has("Хранилище Кладбоши пусто"))
end

function cases.ap_storage_excess_stacks()
    prepare(13)
    storage(16191,41,2,8,nil,13,0,10)
    native("list:0:1:16191:10")
    lootPair(9101,2100205,2100206)
    assert(AP.petLootState.known==2)
    native("list:0:1:81727:10")
    lootPair(9103,2100210,2100220)
    assert(not next(AP.OwnedPetLoot()) and AP.petLootState.invalid and AP.petLootState.known==0)
    assert(not AP:CanPetLootJunk() and not AP:TakePetLootItem(9103))
    storage(81727,41,2,8,nil,13,0,10)
    native("list:0:1:81727:10")
    lootPair(9103,2100210,2100220)
    assert(not AP.petLootState.invalid and AP.petLootState.known==2 and AP.petLootItems[9103])
end

function cases.ap_storage_reopen_partial_list()
    prepare(13)
    local requests=0
    local window={S={got=true,proto=13,rev=41},lastRev=41,Open=function() end}
    window.RequestItems=function()
        requests=requests+1
        native("list:0:1:16191:10")
    end
    PRIME_PetLoot=window
    native("list:0:1:16191:10")
    recv("PETLOOT_ITEMS",sameSize)
    recv("PETLOOT_ITEM","0:9101:2100205:1:0:0:0:0:10:123:0")
    AP:OpenPetLootStorage()
    assert(requests==0)
    _TIME=_TIME+4
    AP:OpenPetLootStorage()
    AP:OpenPetLootStorage()
    assert(requests==1)
    lootPair(9101,2100205,2100206)
    _TIME=_TIME+4
    AP:OpenPetLootStorage()
    assert(requests==1 and AP.petLootState.known==2)
end

function cases.ap_storage_same_header_filters()
    prepare(13)
    for _,mask in ipairs({1,2}) do
        local body = "list:0:1:" .. mask .. ":10"
        native(body)
        -- The nested whisper and its SendServerMessage post-hook observe one list.
        AP._observeSync("ACMSG_PETLOOT", GetTime(), body, true)
    end
    lootPair(9101,2100205,2100206)
    assert(AP.petLootItems[9101] and AP.petLootItems[9102])
    assert(not AP:CanPetLootJunk() and not AP:TakePetLootItem(9101) and not AP:SplitPetLootItem(9102))
    local epoch = AP._ownedEpoch
    lootPair(9101,2100205,2100206)
    assert(AP._ownedEpoch == epoch and not AP:CanPetLootJunk())
    -- Same members in a different order with newer progress are still one result.
    recv("PETLOOT_ITEMS",sameSize)
    recv("PETLOOT_ITEM","0:9102:2100206:1:1:7000:0:0:10:456:1")
    recv("PETLOOT_ITEM","1:9101:2100205:1:0:0:0:0:10:123:0")
    assert(AP.petLootItems[9102].absBP==7000 and not AP:CanPetLootJunk())
    storage(1,41,4,8,nil,13,0,10)
    recv("PETLOOT_ITEMS",sameSize)
    recv("PETLOOT_ITEM","0:9103:2100210:1:0:0:0:0:10:123:0")
    assert(not AP:TakePetLootItem(9101) and not AP:ScanPetLootJunk())
    recv("PETLOOT_ITEM","1:9104:2100220:1:1:5000:0:0:10:456:1")
    assert(AP:CanPetLootJunk() and AP.petLootState.filterMask == 0x3C32)
    for _,id in ipairs({9101,9102,9103,9104}) do assert(AP.OwnedPetLoot()[id]) end
    assert(calls("PETLOOT")==2 and AP:ScanPetLootJunk())
    assert(calls("PETLOOT","junkscanf:1:" .. 0x3C32)==1)
end

function cases.ap_storage_same_members_new_counts()
    prepare(13)
    native("list:0:1:15409:10")
    native("list:0:1:15417:10")
    lootPair(9101,2100205,2100206)
    assert(not AP:CanPetLootJunk())
    local epoch = AP._ownedEpoch
    lootPair(9101,2100205,2100206,"0:1:2:1:3:2:1:0:0:0")
    assert(AP:CanPetLootJunk() and AP.petLootState.filterMask==15417)
    assert(AP._ownedEpoch==epoch and calls("PETLOOT")==2)
end

function cases.ap_storage_interrupted_filter_replies()
    prepare(13)
    native("list:0:1:1:10")
    native("list:0:1:2:10")
    recv("PETLOOT_ITEMS",sameSize)
    recv("PETLOOT_ITEM","0:9101:2100205:1:0:0:0:0:10:123:0")
    lootPair(9103,2100210,2100220)
    assert(AP.petLootItems[9103] and AP.petLootItems[9104] and not AP:CanPetLootJunk())
    -- A manual refresh resolves the missing answer.
    native("list:0:1:2:10")
    lootPair(9103,2100210,2100220)
    assert(AP:CanPetLootJunk())
    native("list:0:1:1:10")
    native("list:0:1:2:10")
    lootPair(9101,2100205,2100206)
    recv("PETLOOT_ITEMS",sameSize)
    recv("PETLOOT_ITEM","0:9103:2100210:1:0:0:0:0:10:123:0")
    recv("PETLOOT_ITEMS",sameSize)
    recv("PETLOOT_ITEM","1:9102:2100206:1:1:5000:0:0:10:456:1")
    assert(not AP:TakePetLootItem(9103) and not AP:SplitPetLootItem(9102) and not AP:ScanPetLootJunk())
    assert(calls("PETLOOT")==5)
end

function cases.ap_storage_filter_reversal()
    prepare(13)
    for _,mask in ipairs({1,2,1}) do native("list:0:1:"..mask..":10") end
    lootPair(9101,2100205,2100206)
    lootPair(9103,2100210,2100220)
    assert(not AP:CanPetLootJunk())
    lootPair(9101,2100205,2100206) -- indistinguishable from a replay of the first reply
    assert(not AP:TakePetLootItem(9101) and not AP:CanPetLootJunk() and calls("PETLOOT")==3)
    native("list:0:1:1:10")
    lootPair(9101,2100205,2100206)
    assert(AP:CanPetLootJunk() and AP.petLootState.filterMask==0x3C31 and calls("PETLOOT")==4)
end

function cases.ap_storage_same_header_duplicate_without_request()
    prepare(13)
    local body = "list:0:1:2:10"
    native(body)
    AP._observeSync("ACMSG_PETLOOT",GetTime(),body,true)
    recv("PETLOOT_ITEMS",sameSize)
    recv("PETLOOT_ITEM","0:9101:2100205:1:0:0:0:0:10:123:0")
    recv("PETLOOT_ITEMS",sameSize) -- ordinary retransmission, only one filter
    recv("PETLOOT_ITEM","1:9102:2100206:1:1:5000:0:0:10:456:1")
    assert(AP.petLootItems[9101] and AP.petLootItems[9102])
    local epoch = AP._ownedEpoch
    lootPair(9101,2100205,2100206)
    assert(AP:CanPetLootJunk() and AP._ownedEpoch==epoch)
    lootPair(9103,2100210,2100220)
    assert(not AP.petLootItems[9103] and not AP:TakePetLootItem(9101) and not AP:CanPetLootJunk())
    assert(calls("PETLOOT")==1)
end

function cases.ap_storage_missing_filter_reply()
    prepare(13)
    native("list:0:1:1:10")
    native("list:0:1:2:10")
    lootPair(9101,2100205,2100206)
    ticks(120)
    assert(not AP:ScanPetLootJunk() and not AP:TakePetLootItem(9101) and calls("PETLOOT")==2)
    native("list:0:1:2:10")
    lootPair(9103,2100210,2100220)
    assert(AP:CanPetLootJunk() and AP.petLootItems[9103] and calls("PETLOOT")==3)
    native("list:0:1:1:10")
    native("list:0:1:2:10")
    lootPair(9101,2100205,2100206)
    storage(2,42,4,8,nil,13,0,10)
    lootPair(9103,2100210,2100220)
    assert(not next(AP.OwnedPetLoot()) and not AP:TakePetLootItem(9103))
    native("list:0:1:2:10")
    lootPair(9105,2100221,2100222)
    assert(AP:CanPetLootJunk() and AP.petLootItems[9106] and not AP.petLootItems[9101])
end

function cases.ap_storage_old_header_after_page()
    prepare()
    native("list:0:1:7:10")
    native("list:0:3:8:10")
    recv("PETLOOT_ITEMS","0:1:1:3:1:0:0:1:0:0")
    recv("PETLOOT_ITEMS","0:1:1:1:1:1:0:0:0:0")
    assert(not AP:ScanPetLootJunk())
    summary(1,3)
    assert(not AP.petLootJunk.preview and calls("PETLOOT","junkscanf:1:8")==0)
end

function cases.ap_storage_bank_already_accepted()
    prepare()
    local sp = AP.serverSync.ibSplit
    sp.running, sp.inFlightKind, sp.inFlightCount = true, "splitn", 2
    sp.inFlightAt, sp.doneCount, sp.removed, sp.expected = GetTime(), 0, 0, {[1]=true,[2]=true}
    native("split:53")
    recv("DSP_RES","busy\t0\t0\t0\t0\t0\t100")
    assert(AP.BankActionBusy() and not sp.running and not AP:ScanPetLootJunk())
    recv("IB_DEL","1")
    recv("IB_DEL","2")
    recv("DSP_MASS","2\t2\t\t413050:6\t0\t270")
    assert(not AP.BankActionBusy() and sp.doneCount==2)
end

function cases.ap_storage_stale_items()
    prepare()
    storage(7,42,0)
    storage(8,41,4)
    recv("PETLOOT_ITEMS","0:1:1:1:1:1:0:0:0:0")
    recv("PETLOOT_ITEM","0:9001:40384:4:2:5000:0:-12:150:24761:1")
    assert(AP.petLootState.rev==42 and AP.petLootState.count==0 and not next(AP.OwnedPetLoot()))
end

function cases.ap_storage_singles()
    prepare()
    native("list:0:1:16191:20")
    recv("PETLOOT_ITEMS","0:1:4:1:4:4:0:0:0:0")
    recv("PETLOOT_ITEM","0:55:45111:1:0:0:0:0:10:123:0")
    local ib = AP.serverSync.ibSplit
    ib.running = true
    assert(not AP:SplitPetLootItem(55))
    ib.running = false
    assert(AP:SplitPetLootItem(55))
    assert(AP.BankActionBusy() and not AP:SplitItemBankItem(7))
    recv("DSP_RES","ok\t1\t1\t0\t0\t0\t120")
    assert(not AP.BankActionBusy())
    native("split:56")
    assert(not AP:SplitItemBankItem(7))
    recv("DSP_RES","ok\t1\t1\t0\t0\t0\t120")
    assert(AP:SplitItemBankItem(7) and not AP:ScanPetLootJunk())
end

function cases.ap_storage_native_after_lost_end()
    prepare()
    native("junkstop")
    prompt().OnAccept()
    recv("DSP_PROG","junk\t1\t3")
    assert(AP.petLootJunk.running and not AP.petLootJunk.stopping)
    SendAddonMessage("ACMSG_IB_SPLITN","12:3","WHISPER",UnitName("player"))
    recv("DSP_PROG","junk\t2\t3")
    assert(not AP:StopPetLootJunk() and calls("PETLOOT","junkstop")==1)
end

function cases.ap_storage_busy_never_grants_stop()
    prepare()
    prompt().OnAccept()
    recv("DSP_PROG","junk\t1\t3")
    ticks(85)
    summary(0,3,1)
    ticks(25)
    assert(not AP:StopPetLootJunk())
end

function cases.ap_storage_v10_legacy()
    prepare(10)
    native("items:0:1:0")
    recv("PETLOOT_ITEMS","0:1:4:1:4:4:0:0:0:0")
    recv("PETLOOT_ITEM","0:9001:40384:4:2:5000:0:-12:150")
    assert(AP.petLootItems[9001].sfx == -12)
    assert(AP:ScanPetLootJunk() and calls("PETLOOT","junkscan:1")==1)
    summary(1,3)
    local p = assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
    assert(p.text:find("без фильтра"))
    storage(nil,40,0,nil,nil,10)
    p.OnAccept()
    assert(AP.petLootState.rev==41 and calls("PETLOOT","junkgo:1")==0)
    ticks(8)
    assert(AP:ScanPetLootJunk())
    summary(1,3)
    StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK.OnAccept()
    assert(calls("PETLOOT","junkgo:1")==1)
end

local function modernStorage(proto, expected, sort, sale)
    prepare(proto)
    -- An old window can submit both the old class bit and unset forced bits.
    storage(0x10101,42,4,0x3008+sale,nil,proto,sort)
    assert(AP.petLootState.filterMask==expected)
    native("list:0:1:65793:15")
    assert(not AP:ScanPetLootJunk())
    recv("PETLOOT_ITEMS","0:1:4:1:4:4:0:0:0:0")
    assert(AP.petLootState.filterMask==expected and AP.petLootState.rows==15)
    assert(AP:ScanPetLootJunk() and calls("PETLOOT","junkscanf:1:"..expected)==1)
    summary(1,3)
    local p = assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
    assert((not not p.text:find("Только мой класс")) == (proto==12))
    assert(not p.text:find("титаническ") and not p.text:find("Включены эпические"))
    p.OnCancel()
    p.OnAccept()
    assert(calls("PETLOOT","junkgof:1:"..expected)==0)

    -- The current window sends a normalized filter. Recipes and sale options
    -- are independent of the five summary bits.
    storage(expected,43,4,0x3E88+sale,nil,proto,sort)
    native("list:0:1:"..expected..":25")
    recv("PETLOOT_ITEMS","0:1:4:1:4:4:0:0:0:0")
    ticks(8)
    assert(AP:ScanPetLootJunk())
    local reply = "1:6:1:2:0:2:7:29:1:0:3"
    recv("PETLOOT_JUNK",reply)
    p = assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
    assert(p.text:find("по титанической ковке - 3", 1, true) and p.text:find("с тем же суффиксом"))
    assert(p.text:find("не на ваш класс - 2", 1, true) and not p.text:find("Включены эпические"))
    recv("PETLOOT_JUNK",reply)
    assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK==p)
    p.OnAccept(); p.OnAccept()
    assert(calls("PETLOOT","junkgof:1:"..expected)==1 and not AP:StopPetLootJunk())
    recv("PETLOOT_JUNK","1:6:1:2:0:2:7:29:1:1:3")
    assert(not AP:StopPetLootJunk())
    recv("DSP_PROG","junk\t1\t6")
    assert(AP:StopPetLootJunk() and not AP:StopPetLootJunk())
    recv("DSP_MASS","1\t6\tcancel\t452:1\t0\t120")
    assert(not AP.BankActionBusy())
end

function cases.ap_storage_v12_live()
    modernStorage(12,0x3D31,1,0)
end

function cases.ap_storage_v13_test()
    modernStorage(13,0x13D31,4,0x4000)
end

function cases.ap_storage_native_popup_owns_confirmation()
    prepare(12)
    local visible=true
    StaticPopup_Visible=function(which) return visible and which=="PRIME_PETLOOT_JUNK" end
    assert(not AP:ScanPetLootJunk())
    visible=false
    local p=prompt()
    visible=true
    p.OnAccept()
    assert(calls("PETLOOT","junkgof:0:16191")==0 and visible)
    visible=false
    StaticPopup_Visible=nil
    StaticPopup2=CreateFrame("Frame")
    StaticPopup2.which="PRIME_PETLOOT_JUNK"
    StaticPopup2:Show()
    ticks(9)
    assert(not AP:ScanPetLootJunk() and StaticPopup2:IsShown())
end

function cases.ap_storage_window_filter_authority()
    prepare(13)
    PRIME_PetLoot = { fInit=true, fmask=81727, rows=10, page=0, cat=1, S={proto=13,rev=41} }
    native("list:0:1:81727:10")
    recv("PETLOOT_ITEMS","0:1:4:1:4:4:0:0:0:0")
    assert(AP:CanPetLootJunk())
    storage(16191,41,4,8,nil,13,0,20)
    -- Same revision, but an older saved selection. Never widen the filter.
    assert(not AP:ScanPetLootJunk() or calls("PETLOOT","junkscanf:1:81727")==1)
    assert(calls("PETLOOT","junkscanf:1:16191")==0)
    ticks(82)
    native("list:0:1:81727:10")
    recv("PETLOOT_ITEMS","0:1:4:1:4:4:0:0:0:0")
    assert(AP:ScanPetLootJunk())
    summary(1,3)
    local p=assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
    PRIME_PetLoot.fmask=16191
    p.OnAccept()
    assert(calls("PETLOOT","junkgof:1:81727")==0)
    PRIME_PetLoot.fmask,PRIME_PetLoot.cat=81727,2
    assert(not AP:CanPetLootJunk())
    PRIME_PetLoot.cat,PRIME_PetLoot.page=1,1
    assert(not AP:CanPetLootJunk())
end

function cases.ap_storage_foreign_end_during_own_batch()
    prepare(12)
    local p=prompt()
    p.OnAccept()
    summary(0,3,1)
    recv("DSP_PROG","junk\t1\t3")
    assert(AP.BankActionBusy())
    recv("DSP_MASS","2\t2\t\t452:2\t0\t120")
    assert(AP.BankActionBusy())
    recv("DSP_MASS","3\t3\t\t452:3\t0\t120")
    assert(not AP.BankActionBusy())
end

function cases.ap_storage_reject_unknown_format()
    prepare(12)
    for _,bad in ipairs({64, 128, 0x4000, 0x8000, 999999}) do
        storage(bad,42,nil,nil,nil,12)
        assert(not AP:ScanPetLootJunk() and AP.petLootState.filterMask ~= bad)
        storage(16191,42,nil,nil,nil,12)
        native("list:0:1:"..bad..":20")
        recv("PETLOOT_ITEMS","0:1:4:1:4:4:0:0:0:0")
        assert(not AP:ScanPetLootJunk())
    end
    storage(16191,42,nil,nil,nil,12,2)
    assert(not AP:CanPetLootJunk())
    storage(16191,42,nil,0x4008,nil,12)
    assert(not AP:CanPetLootJunk())
    storage(81727,42,nil,nil,nil,13,5)
    assert(not AP:CanPetLootJunk())
    storage(81727,42,nil,nil,nil,13,4,17)
    assert(not AP:CanPetLootJunk())
    storage(81727,42,nil,0x4008,nil,13,4,10)
    assert(AP:CanPetLootJunk() and AP.petLootState.flags==16392)
    storage(81727,42,nil,nil,nil,14)
    assert(not AP:ScanPetLootJunk() and not AP:SplitPetLootItem(55) and not AP:TakePetLootItem(55))
    assert(AP.petLootState.count==4 and AP.petLootState.tier==4)
    storage(16191,44,0,8,nil,14)
    storage(81727,41,4,8,nil,13)
    assert(not AP:CanPetLootJunk() and AP.petLootState.count==0)
end

function cases.ap_storage_modern_summaries()
    for _,proto in ipairs({12,13}) do
        prepare(proto)
        storage(nil,42,nil,3592,nil,proto)
        for _,bad in ipairs({
            "0:3:3:0:0:0:0:0:1:0", "0:3:0:0:0:0:0:28:1:0:2", "0:3:0:0:0:0:0:28:1:0:3:0",
            "0:3:0:0:0:0:0:32:1:0:3", "0:3:0:0:0:0:0:0:1:0:3", "0:3:0:0:0:0:0:12:1:0:3",
            "0:3:0:1:0:0:0:28:1:0:2", "0:3:0:0:0:0:0:28:0:0:3", "0:0:0:0:0:0:0:28:1:0:0",
        }) do
            ticks(82)
            assert(AP:ScanPetLootJunk())
            recv("PETLOOT_JUNK",bad)
            assert(not AP.petLootJunk.preview and not StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK, bad)
        end
        ticks(82)
        assert(AP:ScanPetLootJunk())
        recv("PETLOOT_JUNK","0:3:0:0:0:0:0:28:1:0:3")
        local p=assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
        recv("PETLOOT_JUNK","0:2:0:0:0:0:0:28:1:0:2")
        p.OnAccept()
        assert(not AP.petLootJunk.preview and calls("PETLOOT","junkgof:0:16191")==0)
    end
end

function cases.ap_storage_modern_pages()
    for _,proto in ipairs({12,13}) do
        prepare(proto)
        ticks(9)
        local rev = proto * 10
        storage(nil,rev,12,nil,nil,proto)
        local row = "0:802:2101000:1:0:0:0:-12:10:123:0"
        local header = "1:2:12:1:12:12:0:0:0:0"
        recv("PETLOOT_ITEM",row)
        assert(not AP.petLootItems[802])
        native("list:1:1:16191:10")
        for _,bad in ipairs({"1:2:12:1", "1:2:12:1:12:11:0:0:0:0", "0:2:12:1:12:12:0:0:0:0",
            "1:2:12:3:12:0:0:12:0:0", "1:3:12:1:12:12:0:0:0:0", "1:2:12:1:12:12:0:0:0:2"}) do
            recv("PETLOOT_ITEMS",bad)
            recv("PETLOOT_ITEM",row)
            assert(not AP.petLootItems[802] and not AP:ScanPetLootJunk(),bad)
        end
        recv("PETLOOT_ITEMS",header)
        assert(AP.petLootState.awaitingPage==nil and AP.petLootState.page==1)
        for _,bad in ipairs({"2:802:2101000:1:0:0:0:0:10:123:0","0:802:2101000:1:0:0:0:0:10:123",
            "0:802:2101000::0:0:0:0:10:123:0","0:802:2101000:1:0:0:0:0:10:123:4"}) do
            recv("PETLOOT_ITEM",bad)
            assert(not AP.petLootItems[802],bad)
        end
        recv("PETLOOT_ITEM",row)
        local it, epoch = assert(AP.petLootItems[802]), AP._ownedEpoch
        recv("PETLOOT_ITEMS",header)
        recv("PETLOOT_ITEM",row)
        assert(AP.petLootItems[802]==it and AP._ownedEpoch==epoch)
        assert(AP:ScanPetLootJunk())
        summary(1,3)
        local p=assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
        recv("PETLOOT_ITEM","0:803:2101001:1:0:0:0:0:10:123:0")
        p.OnAccept()
        assert(not AP.petLootItems[803] and calls("PETLOOT","junkgof:1:16191")==0)
        storage(nil,rev+1,0,nil,nil,proto)
        storage(nil,rev,12,nil,nil,proto)
        recv("PETLOOT_ITEMS",header)
        recv("PETLOOT_ITEM",row)
        assert(AP.petLootState.rev==rev+1 and AP.petLootState.count==0 and not next(AP.OwnedPetLoot()))
    end
end

function cases.ap_storage_modern_confirm_identity()
    prepare(12)
    local p=prompt()
    storage(nil,41,nil,nil,nil,13)
    p.OnAccept()
    ticks(9)
    p=prompt()
    storage(nil,41,nil,0x4008,nil,13)
    p.OnAccept()
    ticks(9)
    p=prompt()
    storage(nil,41,nil,0x4008,121,13)
    p.OnAccept()
    ticks(9)
    p=prompt()
    storage(nil,40,nil,0x4008,121,13)
    p.OnAccept()
    ticks(9)
    p=prompt()
    recv("PETLOOT_ITEMS","0:1:4:3:4:0:0:4:0:0")
    p.OnAccept()
    assert(calls("PETLOOT","junkgof:0:16191")==0)

    storage(0x13F3F,42,nil,0,nil,13)
    p=prompt()
    p.OnAccept()
    assert(calls("PETLOOT","junkgof:0:81727")==0)
end

function cases.ap_storage_native_summary_is_not_a_preview()
    prepare(12)
    assert(AP:ScanPetLootJunk())
    native("junkopt:2:0")
    storage(nil,41,nil,3592,nil,12)
    summary(1,3)
    summary(0,3)
    assert(not AP:ScanPetLootJunk())
    recv("PETLOOT_JUNK","0:3:0:0:0:0:0:28:1:0:3")
    assert(not AP.petLootJunk.preview and not StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
    ticks(9)
    assert(AP:ScanPetLootJunk())
    recv("PETLOOT_JUNK","0:3:0:0:0:0:0:28:1:0:3")
    local p = assert(StaticPopupDialogs.ATTUNEPARSER_PETLOOT_JUNK)
    native("junkgof:0:16191")
    p.OnAccept()
    recv("PETLOOT_JUNK","0:3:0:0:0:0:0:28:1:1:3")
    recv("DSP_PROG","junk\t1\t3")
    assert(not AP:StopPetLootJunk() and calls("PETLOOT","junkgof:0:16191")==1)
end

function cases.ap_storage_modern_foreign_batch()
    prepare(13)
    prompt().OnAccept()
    recv("DSP_PROG","junk\t1\t3")
    assert(not AP:StopPetLootJunk())
    summary(0,3)
    assert(AP.BankActionBusy())
    recv("DSP_MASS","3\t3\t\t452:3\t0\t120")
    ticks(9)
    prompt().OnAccept()
    summary(1,3,1)
    recv("DSP_PROG","junk\t1\t3")
    assert(not AP:StopPetLootJunk())
    recv("DSP_MASS","3\t3\t\t452:3\t0\t120")
    ticks(9)
    prompt().OnAccept()
    recv("PETLOOT_JUNK","0:3:1:0:2:0:0:0:1:1:0")
    recv("DSP_PROG","junk\t1\t3")
    assert(not AP:StopPetLootJunk())
    recv("DSP_MASS","3\t3\t\t452:3\t0\t120")
    ticks(9)
    prompt().OnAccept()
    summary(0,3,1)
    recv("DSP_PROG","junk\t1\t4")
    assert(not AP:StopPetLootJunk() and calls("PETLOOT","junkstop")==0)
end

local function closeRun(a,b)
    assert(math.abs(a-b) < 1e-7, tostring(a) .. " vs " .. tostring(b))
end

function cases.ap_run_reference_groups_and_modes()
    AP.serverAttuneLoaded = true
    local zones, tables = 0, 0
    for zid, modes in pairs(AP.Data.runLoot) do
        zones = zones+1
        for slot, pool in pairs(modes) do
            tables = tables+1
            assert(pool.sources>0 and (slot<=AP:GetZoneMaxDiffs(zid) or zid==6125))
            for _,batch in ipairs(pool) do
                assert(#batch>=4 and batch[1]>=0 and batch[2]>=0 and batch[1]<=1 and batch[2]<=1)
                assert(batch[3]==0 or batch[3]==1)
                for j=4,#batch do
                    local group = AP.Data.hardmode.group[batch[j]]
                    assert(not group or AP.Data.runWeights[group])
                end
            end
        end
    end
    assert(zones==80 and tables==135)
    local pools=AP.Data.runLoot
    for _,zid in ipairs({4415,4723}) do
        for mode=1,2 do
            local pool=pools[zid][mode]
            local drops=0
            for _,batch in ipairs(pool) do drops=drops+(#batch-3)*batch[1] end
            assert(pool.sources==3)
            closeRun(drops,zid==4415 and 4 or 5)
        end
    end
    for _,zid in ipairs({3535,4265,4416,4494}) do
        assert(pools[zid][2].sources==pools[zid][1].sources+1)
    end
    for _,v in pairs(AP.Data.runWeights) do
        local sum = 0
        for j=2,#v,2 do sum=sum+v[j] end
        closeRun(sum,1)
    end
    local zone=AP:GetZoneAnalysis(6125,{runLoot=true})
    for level=1,4 do
        recv("DUNGEON_LEVEL_INFO_RESPONSE",tostring(level))
        for _,vip in ipairs({false,true}) do
            local ctx=AP.Run.Context({hasVip=vip})
            assert(ctx.level==level)
            local v=AP.Run.Best(zone,ctx,nil,{})
            assert(v.sources==6 and not v.scaled and v.low>0)
            local base=({6,9,12,15})[level]
            closeRun(v.count,base+(vip and level%2==0 and .3 or 0))
            closeRun(v.count,v.countHigh)
            closeRun(v.low,v.high)
            assert(AP.Run.Best(zone,ctx,nil,{})==v)
            local wed=AP.Run.Best(zone,AP.Run.Context({hasVip=vip,isWednesday=true}),nil,{})
            closeRun(v.count,wed.count)
            assert(wed.low>v.low)
        end
    end
    assert(calls("TITAN_RANK_INFO")==0 and calls("DUNGEON_LEVEL_INFO_REQUEST")==0)
end

function cases.ap_run_stats_bounds_and_aura()
    local function bonus(n) return .30*(1-math.exp(-n/60)) end
    assert(AP.Run.Context().bonusHi==.30)
    recv("ATTUNE_STATS","1\t2|7=55|9:3:0")
    assert(not AP.Run.Context().haveCount and not AP:IsAttuneReady())
    recv("ATTUNE_STATS","0\t||9:1:-45")
    closeRun(AP.Run.Context().bonusLo,bonus(2))
    closeRun(AP.Run.Context().bonusHi,bonus(6))
    recv("ATTUNE_GAINED","9")
    assert(AP.Run.Context().bonusHi==.30 and not AP.Run.Context().haveCount)
    recv("ATTUNE_STATS","1\t0||")
    assert(AP.Run.Context().bonusHi==0)
    local changes=0
    AP:RegisterCallback("DAILY_GIFT_UPDATED",function() changes=changes+1 end)
    local vip = false
    UnitAura=function(_,i)
        if i==1 then return "Среда",nil,nil,nil,nil,nil,nil,nil,nil,nil,900203 end
        if i==2 and vip then return "VIP",nil,nil,nil,nil,nil,nil,nil,nil,nil,90000 end
    end
    _FireEvent("UNIT_AURA","player")
    ticks(8)
    local n=changes
    vip=true
    local c=AP.Run.Context()
    assert(c.vip and c.wed)
    _FireEvent("UNIT_AURA","player")
    ticks(8)
    assert(changes==n+1)
    vip=false
    _FireEvent("UNIT_AURA","player")
    ticks(8)
    assert(changes==n+2 and not AP.Run.Context().vip)
end

function cases.ap_run_selection_vs_active_and_read_dedup()
    IsInInstance = function() return false,"none" end
    for _=1,20 do AP.Run.Open() end
    ticks(30)
    assert(calls("DUNGEON_LEVEL_INFO_REQUEST")==1 and calls("TITAN_RANK_INFO")==1)
    recv("DUNGEON_LEVEL_INFO_RESPONSE","4")
    recv("TITAN_RANK","10\t10\t10\t1\t0\t"..titan10)
    local c=AP.Run.Context()
    assert(c.level==4 and c.rank.step==10)
    closeRun(c.odds.any,27.928)
    recv("TITAN_RANK","10\t0\t10\t1\t0\t"..titan10)
    assert(not AP.Run.Context().rank)
    IsInInstance=inRaid
    recv("PARAGON_DATA_RESPONSE","level:405;dlvl:0;mapXP:100;")
    closeRun(AP.Run.Context().odds.any,6.8608)
    recv("PARAGON_DATA_RESPONSE","level:405;dlvl:4;mapXP:100;")
    titan(10)
    closeRun(AP.Run.Context({isWednesday=true}).odds.any,50.144)
    AP.Run.Click("RightButton")
    assert(AP.Run.Context().manual and AP.Run.Context().level==1)
    for _=1,4 do AP.Run.Click("RightButton") end
    assert(AP.Run.Context().rank.step==10)
    IsShiftKeyDown=function() return true end
    AP.Run.Click("RightButton")
    assert(not AP.Run.Context().manual and AP.Run.Context().rank.step==10)
    ticks(30)
    assert(calls("DUNGEON_LEVEL_SET")==0 and calls("TITAN_RANK_SET")==0)
    assert(calls("DUNGEON_LEVEL_INFO_REQUEST")==1 and calls("TITAN_RANK_INFO")==1)
end

function cases.ap_run_best_copy_and_suffix()
    local r=AP.Run
    local id,zid=9944992,990090
    AP.Data.runLoot[zid]={{sources=2,{.5,.55,1,id,id}}}
    AP.ProjectGain=function(_,item,s,to,from) assert(item==id);return to-from,to-from end
    local function zone(done)
        return {zoneId=zid,zoneName="Fixture",progressReady=true,isSingleDiff=true,maxDiffs=1,
            members={{id=id,sfx=0,tier=done}}}
    end
    AP.TIER_PCT={[0]=20,30,50,90}
    local c=r.Context({hasVip=true})
    local function best(done,prob,weight)
        local result = 0
        for i=done+1,3 do
            local p=prob*c.threshold[i]*weight
            result=result+(AP.TIER_PCT[i]-(AP.TIER_PCT[i-1] or 0))*(2*p-p*p)
        end
        return result
    end
    for done=-1,3 do
        local v=r.Best(zone(done),c,nil,{})
        closeRun(v.count,1.1)
        closeRun(v.countHigh,1.43)
        closeRun(v.low,best(done,.55,1))
        closeRun(v.high,best(done,.715,1))
    end
    AP.Data.hardmode.group[id]=9988
    AP.Data.runWeights[9988]={-1,.25,-2,.75}
    AP.GetItemServerStatus=function(_,_,s) return {doneTier=s==-1 and 3 or 0} end
    local v=r.Best(zone(-1),c,nil,{})
    closeRun(v.low,best(0,.55,.75))
    closeRun(v.high,best(0,.715,.75))
end

function cases.ap_run_exclusive_modes_and_lockouts()
    AP.serverAttuneLoaded=true
    local zone=AP:GetZoneAnalysis(4812,{runLoot=true})
    local ctx=AP.Run.Context()
    local best=AP.Run.Best(zone,ctx,nil,{})
    local locks={[AP.NormWords(zone.zoneName)]={[best.mode]=true}}
    local other=AP.Run.Best(zone,ctx,nil,locks,true)
    assert(other and other.mode~=best.mode and other.low<=best.low)
    assert(not AP.Run.Best(zone,ctx,best.mode,locks,true))
    local _,locked=AP.Run.Best(zone,ctx,best.mode,locks,false)
    assert(locked)
    assert(not AP.Run.Best(AP:GetZoneAnalysis(6125),ctx,2,{}))
    local list=AP:GetRecommendations({mode="run",limit=0,onlyInstances=true})
    local last=math.huge
    for _,row in ipairs(list) do
        assert(row.run and row.recScore==row.run.low and row.recScore<=last)
        last=row.recScore
    end
    assert(#list>40 and zone.run==nil)
    AP.serverAttuneLoaded=false
    CustomAttuneAbsorbedSet=nil
    assert(#AP:GetRecommendations({mode="run"})==0)
end

function cases.ap_run_covers_shared_reference_outside_atlas()
    AP.serverAttuneLoaded=true
    assert(not AP:GetZoneAnalysis(719,{scope="account"}).pool[9804])
    local zone=AP:GetZoneAnalysis(719,{scope="account",excludeGreen=false,runLoot=true})
    assert(zone.pool[9804])
    local project,n=AP.ProjectGain,0
    AP.ProjectGain=function(self,id,...)
        if id==9804 then n=n+1 end
        return project(self,id,...)
    end
    local before=AP.Run.Best(zone,AP.Run.Context({}),nil,{})
    local cost=n
    assert(n>0 and before.partial)
    AP.Run.Best(zone,AP.Run.Context({hasVip=true}),nil,{})
    assert(n==cost)
    CustomAttuneProgress=function(id) if id==9804 then return 3 end end
    AP:InvalidateItemStatus(9804)
    zone=AP:GetZoneAnalysis(719,{scope="account",excludeGreen=false,runLoot=true})
    local after=AP.Run.Best(zone,AP.Run.Context({}),nil,{})
    assert(after.low<before.low)
    local filtered=AP:GetZoneAnalysis(719,{scope="account",excludeGreen=true,runLoot=true})
    local green=AP.Run.Best(filtered,AP.Run.Context({}),nil,{})
    closeRun(green.count,before.count)
    for _,m in ipairs(green.members) do assert(m.id~=9804) end
end

function cases.ap_run_search_selected_mode_only()
    AP.serverAttuneLoaded=true
    AP:EnsureSettings()
    AP:SetSetting("topMode","run")
    AP:SetSetting("scope","account")
    AP:SetSetting("diffFilter",2)
    AP:SetSetting("onlyUnlocked",false)
    AP:OpenUI("top")
    local box=AttuneParserFrame.tabPanels.top
    box.searchQuery="Клинок очищения Рамаладни"
    box.RefreshData()
    for _,row in ipairs(box.data) do assert(row.zone.zoneId~=4812) end
    AP:SetSetting("diffFilter",1)
    box.RefreshData()
    local found=false
    for _,row in ipairs(box.data) do
        if row.zone.zoneId==4812 then
            assert(row.matchItemId==50798 and row.zone.run.mode==1)
            found=true
        end
    end
    assert(found)
    box.searchQuery=""
    AP:SetSetting("diffFilter",0)
    box.RefreshData()
    local opened
    AP.OpenInstanceItems=function(_,_,opts) opened=opts end
    box.rows[1]:GetScript("OnClick")(box.rows[1],"LeftButton")
    assert(opened.diffId==box.data[1].zone.run.mode and opened.scope=="account")
end

function cases.ap_run_drilldown_preserves_zone()
    AP:EnsureSettings()
    AP.serverAttuneLoaded=true
    AP:SetSetting("topMode","run")
    AP:SetSetting("scope","account")
    AP:SetSetting("diffFilter",0)
    AP:SetSetting("excludeGreen",false)
    AP:SetSetting("onlyUnlocked",false)
    TalorianTP_DB={zoneCache={},enabled=true}
    AP:OpenUI("top")
    local box=AttuneParserFrame.tabPanels.top
    box.searchQuery=AP.ParseItemRecord(9804).name
    box.RefreshData()
    local found, collected = nil,nil
    for i,row in ipairs(box.data) do
        if row.zone.zoneId==719 then
            found=i
            assert(row.matchItemId==9804)
        end
    end
    local forward=AP.ZoneItemRow
    AP.ZoneItemRow=function(member,zid,...)
        if member.id==9804 then collected=zid end
        return forward(member,zid,...)
    end
    assert(found)
    local row=box.rows[1]
    row._rowData=box.data[found]
    row:GetScript("OnClick")(row,"LeftButton")
    assert(collected==719,tostring(collected))
end

local function checkRunHover(row)
    local label, chance, paints = nil, nil, 0
    GameTooltip.AddLine=function(_,line)
        if line:find("VIP",1,true) and line:find("Среды",1,true) then label=line end
    end
    GameTooltip.AddDoubleLine=function(_,left,right)
        assert(left~="Из них с ковкой")
        if left=="Шанс ковки при подборе вещи" then chance=right; paints=paints+1 end
    end
    local function verify(band,level,vip,wed)
        local zone=row._rowData and row._rowData.zone or row.rowData.za
        local c=zone.run.context
        assert(c.level==level and c.vip==vip and c.wed==wed)
        assert(label==AP.Run.Label(c) and chance==band,tostring(label).." "..tostring(chance))
        local n,server,addon=paints,#_SENT_SRV,#_SENT_ADDON
        AP.Run.RefreshTooltip(row,zone,zone)
        assert(paints==n and #_SENT_SRV==server and #_SENT_ADDON==addon)
        return zone
    end
    ticks(10)
    row:GetScript("OnEnter")(row)
    row:HookScript("OnEnter", function() error("refresh must not trigger hover hooks") end)
    verify("10-15%",1,false,true)
    recv("PARAGON_DATA_RESPONSE","level:405;dlvl:3;mapXP:100;")
    ticks(15)
    verify("30-35%",3,false,true)
    setGift(90000)
    _FireEvent("UNIT_AURA","player")
    ticks(15)
    verify("15-20%",3,true,false)
    recv("PARAGON_DATA_RESPONSE","level:405;dlvl:4;mapXP:100;")
    titan(10)
    ticks(15)
    local last=verify("25-30%",4,true,false)
    closeRun(last.run.context.odds.any,27.928)
    AP.Run.RefreshTooltip(row,last,nil)
    assert(not GameTooltip:IsShown())
    GameTooltip:SetOwner(UIParent,"ANCHOR_TOP")
    GameTooltip:Show()
    local n=paints
    titan(0)
    ticks(15)
    assert(paints==n and GameTooltip:IsShown() and GameTooltip:GetOwner()==UIParent)
    assert(calls("DUNGEON_LEVEL_SET")==0 and calls("TITAN_RANK_SET")==0)
end

function cases.ap_run_hover_follows_forecast()
    AP:EnsureSettings()
    AP.serverAttuneLoaded=true
    AP:SetSetting("topMode","run")
    AP:SetSetting("onlyUnlocked",false)
    setGift(900203)
    AP:OpenUI("top")
    checkRunHover(AttuneParserFrame.tabPanels.top.rows[1])
end

if not TP then return cases end
local sc = TP.serverCtrl

function cases.tp_forge_shared_tooltips()
    IsInInstance = inRaid
    TP.BuildServerCtrlPanel(UIParent,{})
    local serverBtn
    for _,f in ipairs(_FRAMES) do
        if f.txt and f.txt.GetText and f.txt:GetText()=="4: Титаническая" then serverBtn=f end
    end
    assert(serverBtn)
    local statsBtn = AP:OpenStatsCalc("summary").diffBtns[4]
    local body
    GameTooltip.AddLine = function(_,s)
        if s:find("Шанс ковки ",1,true) then body=s end
    end
    for i=1,12 do
        statsBtn._scripts.OnEnter(statsBtn)
        serverBtn._scripts.OnEnter(serverBtn)
    end
    assert(body:find("15-20%",1,true))
    ticks(25)
    assert(calls("TITAN_RANK_INFO")==1)
    titan(10)
    assert(body:find("25-30%",1,true) and body:find("Золото с существ +35%",1,true))
    statsBtn._scripts.OnEnter(statsBtn)
    assert(body==AP:GetLootForgeHint(4))
    setGift(900203)
    AP:Fire("DAILY_GIFT_UPDATED")
    assert(body:find("50-55%",1,true) and body:find("легендарная 15-20%",1,true))
    assert(not body:find("%d[.,]%d+%%"))
    GameTooltip:SetOwner(UIParent, "ANCHOR_TOP")
    body=nil
    titan(0)
    ticks(15)
    assert(not body and calls("TITAN_RANK_INFO")==1)
end

local ret = "0\t4\t3\t2\t0\t0\t0\t1\t0\t1\t1"
local swapped = "0\t3\t4\t2\t0\t0\t0\t1\t0\t1\t1"

function cases.tp_retinue_atomic()
    recv("PRIMERET",ret.."\t34854")
    local saved = sc.ret
    assert(saved.miniSpell==34854 and saved.near[2] and not saved.near[3])
    for _,bad in ipairs({"1\t2",ret.."\tbad",ret.."\t0\t0",ret:gsub("^0","4"),
        ret:gsub("^0","5"),ret:gsub("1$","9"),ret:sub(1,-3)}) do
        recv("PRIMERET",bad)
    end
    assert(saved==sc.ret)
    recv("PRIMERET",ret)
    assert(sc.ret.loaded and not sc.ret.miniSpell)
end

function cases.tp_retinue_swap()
    recv("PRIMERET",ret)
    assert(sc:CycleRetinueSlot(2)==4 and sc.ret.slots[2]==3)
    ticks(4)
    recv("PRIMERET",ret)
    assert(not sc:ToggleRetResummon() and not sc:CycleRetinueSlot(2))
    recv("PRIMERET",swapped.."\t0")
    assert(sc.ret.slots[1]==3 and sc.ret.slots[2]==4)
    assert(sc:ResetRetinue() and sc.ret.slots[2]==4)
    recv("PRIMERET",ret)
    assert(not sc.ret.resummon and sc.ret.slots[1]==4 and sc.ret.slots[2]==3)
    assert(calls("PRIMERET","set:2:4")==1 and calls("PRIMERET","reset")==1)
end

function cases.tp_retinue_manual_dismissal()
    recv("PRIMERET",ret)
    TP._comp.manualDismissed = { [2]=true }
    assert(sc:ToggleRetResummon() and not sc.ret.resummon and TP._comp.manualDismissed[2])
    ticks(45)
    assert(not sc.ret.loaded and TP._comp.manualDismissed[2])
    assert(not sc:ToggleRetResummon() and calls("PRIMERET","resummon:1")==1)
    recv("PRIMERET",ret)
    ticks(5)
    assert(sc:ToggleRetResummon())
    recv("PRIMERET","0\t4\t3\t2\t1\t0\t0\t1\t0\t1\t1\t0")
    assert(sc.ret.resummon and not TP._comp.manualDismissed[2])
end

local function merchant(cur, mask)
    TalorianTP_DB.serverCtrl = {autoPepeMerchant=true,pepePresets={merchant={skin=1,mask=mask or 2}}}
    recv("PEPE_STATE",tostring(cur).." 7 1 3")
    return TalorianTP_DB.serverCtrl
end

function cases.tp_pepe_held_close()
    local db = merchant(1)
    AP._whisperHoldUntil = GetTime()+2
    _FireEvent("MERCHANT_SHOW")
    _FireEvent("MERCHANT_CLOSED")
    ticks(46)
    assert(calls("PEPE")==0 and sc.pepe.sel==1 and not db.pendingMerchRestoreByChar[db._charKey])
end

function cases.tp_pepe_restore_requires_both_replies()
    local db = merchant(0)
    _FireEvent("MERCHANT_SHOW")
    ticks(18)
    recv("PEPE_STATE","1 7 2 3")
    _FireEvent("MERCHANT_CLOSED")
    ticks(17)
    assert(sc.pepe.lastMerchSwap==1 and db.pendingMerchRestoreByChar[db._charKey].wasOff)
    recv("PEPE_STATE","1 7 1 3")
    assert(sc.pepe.lastMerchSwap==1 and sc.pepe.cur==1)
    recv("PEPE_STATE","0 7 1 3")
    assert(not sc.pepe.lastMerchSwap and not db.pendingMerchRestoreByChar[db._charKey])
    assert(calls("PEPE","perks:1")==1 and calls("PEPE","off")==1)
end

function cases.tp_pepe_queued_restore_combat()
    local db = merchant(1)
    _FireEvent("MERCHANT_SHOW")
    ticks(12)
    recv("PEPE_STATE","1 7 2 3")
    AP._whisperHoldUntil = GetTime()+0.9
    _FireEvent("MERCHANT_CLOSED")
    _IN_COMBAT=true
    ticks(20)
    assert(calls("PEPE","perks:1")==0 and db.pendingMerchRestoreByChar[db._charKey].mask==1)
    _IN_COMBAT=false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(12)
    recv("PEPE_STATE","1 7 1 3")
    assert(not sc.pepe.lastMerchSwap and calls("PEPE","perks:1")==1)
end

function cases.tp_pepe_invalid_responses()
    merchant(1)
    for _,bad in ipairs({"22 7 2 3","1 7 9 3","1 7 2 6","1 7 2 3x","1 7 7 1","1 7 2","1 2097152 0 1"}) do
        recv("PEPE_STATE",bad)
    end
    PrimePepe = {cur=0,mask=3,sel=2,slots=2}
    sc:SyncPepeFromGlobal()
    assert(sc.pepe.cur==1 and sc.pepe.mask==7 and sc.pepe.sel==1 and sc.pepe.slots==3)
    _IN_COMBAT=true
    assert(not sc:ApplyPepePreset("merchant"))
    TalorianTP_DB.serverCtrl.pepePresets.merchant.mask=0
    assert(sc:ApplyPepePreset("merchant"))
    ticks(10)
    assert(calls("PEPE","perks:0")==1 and calls("PEPE","perks:2")==0 and sc.pepe.sel==1)
end

function cases.tp_talorian_invalid_mask()
    recv("TALORIAN_STATE","7\t1")
    for _,s in ipairs({"-1 0","3x","11 2","2048 0","9 0 hello","0"}) do recv("TALORIAN_STATE",s) end
    assert(sc.tal.mask==7 and sc.tal.auto)
    assert(not sc:ToggleTalBuffBit(11,false) and calls("TALORIAN")==0)
end

function cases.tp_pepe_early_reply()
    local db = merchant(1)
    _FireEvent("MERCHANT_SHOW")
    _FireEvent("MERCHANT_CLOSED")
    recv("PEPE_STATE","1 7 1 3")
    assert(db.pendingMerchRestoreByChar[db._charKey])
    recv("PEPE_STATE","1 7 2 3")
    ticks(16)
    assert(calls("PEPE","perks:1")==1)
    recv("PEPE_STATE","1 7 1 3")
    assert(not db.pendingMerchRestoreByChar[db._charKey])
end

function cases.tp_pepe_early_reply_in_combat()
    local db = merchant(1)
    _FireEvent("MERCHANT_SHOW")
    _IN_COMBAT = true
    _FireEvent("MERCHANT_CLOSED")
    recv("PEPE_STATE","1 7 1 3")
    recv("PEPE_STATE","1 7 2 3")
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(16)
    assert(calls("PEPE","perks:1")==1 and db.pendingMerchRestoreByChar[db._charKey])
end

function cases.tp_pepe_last_manual_request()
    local db = merchant(1)
    recv("PEPE_STATE","1 7")
    assert(sc.pepe.sel==1)
    db.pepePresets.travel = {mask=1}
    assert(sc:ApplyPepePreset("merchant"))
    assert(sc:ApplyPepePreset("travel"))
    ticks(16)
    assert(calls("PEPE","perks:2")==1 and calls("PEPE","perks:1")==1)
end

function cases.tp_pepe_denied_retry()
    merchant(1)
    assert(sc:ApplyPepePreset("merchant"))
    recv("PEPE_ERR","combat")
    recv("PEPE_STATE","1 7 1 3")
    ticks(13)
    assert(sc:ApplyPepePreset("merchant"))
    assert(calls("PEPE","perks:2")==2)
end

function cases.tp_pepe_native_wins()
    merchant(1)
    AP.InstallWhisperObserver()
    AP._whisperHoldUntil=GetTime()+1
    assert(sc:ApplyPepePreset("merchant"))
    SendAddonMessage("ACMSG_PEPE","perks:2","WHISPER",UnitName("player"))
    recv("PEPE_STATE","1 7 2 3")
    ticks(25)
    assert(calls("PEPE","perks:2")==1)
end

function cases.tp_pepe_v5_labels()
    recv("PEPE_STATE","0 262668 262668 4")
    local text=sc:PepeSelectionText()
    for _,word in ipairs({"снят","поклёвки","падения","плавание","сундуков"}) do assert(text:find(word,1,true)) end
end

function cases.tp_talorian_clicks()
    assert(not sc:SetTalAuto(false) and calls("TALORIAN","auto:0")==0)
    recv("TALORIAN_STATE","0 1")
    assert(not sc:CastTalBuffNow())
    assert(sc:ToggleTalBuffBit(0)==1 and sc:ToggleTalBuffBit(2)==5)
    assert(calls("TALORIAN","set:1")==1 and calls("TALORIAN","set:5")==0)
    recv("TALORIAN_STATE","1 1")
    assert(sc:ToggleTalBuffBit(4)==21)
    recv("TALORIAN_STATE","5 1")
    recv("TALORIAN_STATE","21 1")
    assert(sc.tal.mask==21 and calls("TALORIAN","set:21")==1)
    _IN_COMBAT=true
    assert(not sc:CastTalBuffNow() and calls("TALORIAN","buff")==0)
end

function cases.tp_tier_confirmation()
    IsInInstance = function() return false,"none" end
    GetDungeonDifficulty = function() return 1 end
    recv("DUNGEON_LEVEL_INFO_RESPONSE","2")
    for i=1,12 do assert(sc:SetDungeonTier(2)); ticks(6) end
    assert(calls("DUNGEON_LEVEL_SET")==0)
    assert(sc:SetDungeonTier(4))
    for _, raw in ipairs({"0","2.5","9","1e9999","2:4"}) do recv("DUNGEON_LEVEL_INFO_RESPONSE",raw) end
    assert(sc.dung.tier==2 and not sc:SetDungeonTier(3))
    recv("DUNGEON_LEVEL_INFO_RESPONSE","2")
    assert(sc.dung.tier==2 and calls("DUNGEON_LEVEL_SET")==1)
    IsInInstance = inRaid
    assert(not sc:SetDungeonTier(3))
    assert(calls("DUNGEON_LEVEL_SET")==1)
end

function cases.tp_tier_timeout_only_reads()
    IsInInstance = function() return false,"none" end
    GetDungeonDifficulty = function() return 2 end
    recv("DUNGEON_LEVEL_INFO_RESPONSE","2")
    assert(sc:SetDungeonTier(3))
    sc:RequestAllStates(true)
    ticks(40)
    assert(calls("DUNGEON_LEVEL_INFO_REQUEST")==0 and sc.dung.tier==2)
    ticks(60)
    assert(calls("DUNGEON_LEVEL_SET")==1 and calls("DUNGEON_LEVEL_INFO_REQUEST")==1)
    assert(not sc.dung.tierLoaded)
    recv("DUNGEON_LEVEL_INFO_RESPONSE","3")
    assert(sc.dung.tier==3 and sc.dung.tierLoaded)
end

function cases.tp_mythic_without_panel()
    IsInInstance = function() return false,"none" end
    GetDungeonDifficulty = function() return 3 end
    recv("DUNGEON_LEVEL_INFO_RESPONSE", "1")
    MPlusV3 = nil
    sc.dung.mythic = true
    assert(sc:SetDungeonTier(4))
    assert(calls("MPLUS_DLEVEL","4")==1 and calls("DUNGEON_LEVEL_SET")==0)
    recv("MPLUS_EPIC_OFF","0\t4")
    assert(sc.dung.mythic)
    recv("MPLUS_EPIC_OFF","1\t4")
    recv("DUNGEON_LEVEL_INFO_RESPONSE","4")
    assert(not sc.dung.mythic and sc.dung.tier==4)
    ticks(8)
    assert(sc:SetDungeonTier(4) and not sc:SetDungeonTier(2))
    assert(calls("MPLUS_DLEVEL")==1)
    GetDungeonDifficulty = function() return 2 end
    assert(sc:SetDungeonTier(2) and calls("DUNGEON_LEVEL_SET")==1)
end

function cases.tp_cold_and_expired_tier()
    for i=1,10 do assert(not sc:SetDungeonTier(3)) end
    ticks(15)
    assert(calls("DUNGEON_LEVEL_INFO_REQUEST")==1 and calls("DUNGEON_LEVEL_SET")==0)
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    assert(sc:SetDungeonTier(3))
    ticks(51)
    assert(not sc:SetDungeonTier(3))
    ticks(15)
    assert(calls("DUNGEON_LEVEL_SET")==1 and calls("DUNGEON_LEVEL_INFO_REQUEST")==2)
end

function cases.tp_tier_read_before_write()
    AP.InstallWhisperObserver()
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    SendAddonMessage("ACMSG_DUNGEON_LEVEL_INFO_REQUEST","","WHISPER",UnitName("player"))
    ticks(8)
    assert(not sc:SetDungeonTier(2))
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    assert(sc:SetDungeonTier(2))
    ticks(7)
    assert(sc:SetDungeonTier(2) and calls("DUNGEON_LEVEL_SET")==1)
end

function cases.tp_native_overlap()
    AP.InstallWhisperObserver()
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    local function read() SendAddonMessage("ACMSG_DUNGEON_LEVEL_INFO_REQUEST","","WHISPER",UnitName("player")) end
    read(); read()
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    assert(not sc:SetDungeonTier(2))
    SendAddonMessage("ACMSG_DUNGEON_LEVEL_SET","2","WHISPER",UnitName("player"))
    ticks(7)
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    assert(sc:SetDungeonTier(2) and calls("DUNGEON_LEVEL_SET")==1)
    recv("DUNGEON_LEVEL_INFO_RESPONSE","2")
    assert(sc.dung.tier==2 and sc:SetDungeonTier(3))
end

function cases.tp_native_tier_delayed()
    AP.InstallWhisperObserver()
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    SendAddonMessage("ACMSG_DUNGEON_LEVEL_SET","3","WHISPER",UnitName("player"))
    ticks(10)
    assert(sc:SetDungeonTier(3) and not sc:SetDungeonTier(2))
    assert(calls("DUNGEON_LEVEL_SET")==1)
end

function cases.tp_mythic_change_locks_tier()
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    GetDungeonDifficulty = function() return 1 end
    SetDungeonDifficulty = function() end
    assert(sc:ToggleMythic() and not sc.dung.mythic)
    assert(not sc:SetDungeonTier(3))
    ticks(10)
    assert(calls("DUNGEON_LEVEL_SET")==0 and calls("MPLUS_EPIC")==1)
end

function cases.tp_aoe_no_unconfirmed_probe()
    for i=1,4 do sc:RequestAllStates(true); ticks(30) end
    assert(not sc:ToggleAoELoot() and calls("AOE_LOOT_TOGGLE")==0)
    recv("AOE_LOOT_TOGGLE","0")
    assert(sc:ToggleAoELoot() and calls("AOE_LOOT_TOGGLE","1")==1)
end

function cases.tp_run_preview_cycle_matches_visible_rows()
    AP.serverAttuneLoaded=true
    TalorianTP_DB={zoneCache={},enabled=true}
    AP:EnsureSettings()
    AP:SetSetting("onlyUnlocked",false)
    AP:SetSetting("sortBy","stats")
    AP:SetSetting("diffFilter",0)
    TP.EnsureAttuneParserBridge()
    setGift(900203)
    local ranks={}
    for i=1,10 do ranks[i]=titan10:gsub("^10:",i..":") end
    recv("DUNGEON_LEVEL_INFO_RESPONSE","1")
    recv("TITAN_RANK","10\t0\t10\t1\t0\t"..table.concat(ranks,";"))
    AP:OpenUI("top")
    TalorianTP_ToggleTopWindow()
    local a,b=AttuneParserFrame.tabPanels.top,TalorianTopFrame
    local function click(frame,which)
        local button=frame.runButton
        button:GetScript("OnClick")(button,which or "LeftButton")
    end
    click(a)
    click(b)
    for i=1,15 do
        ticks(4)
        local expect=i==15 and 1 or math.min(i,4)
        local seen=false
        for n=1,math.min(#a.rows,#b.rows,#a.data) do
            local x,y=a.data[n].zone,b.rows[n].rowData
            assert(x.zoneId==y.zoneId and x.run==y.za.run)
            local c=x.run.context
            assert(c.level==expect and (c.rank and c.rank.step or 0)==(i==15 and 0 or math.max(0,i-4)))
            assert(y.statsText==AP.Run.Gain(x.run))
            local label=a.rows[n].statTxt
            assert(label._wrap and label:GetText():find(AP.Run.Gain(x.run,true),1,true))
            if x.zoneId==6125 then
                seen=true
                assert(b.rows[n].icon._tex==a.rows[n].ic._tex)
                closeRun(x.run.count,({6,9,12,15})[expect])
            end
        end
        assert(seen)
        if i<15 then click(i%2==1 and b or a,"RightButton") end
    end
    assert(calls("DUNGEON_LEVEL_SET")==0 and calls("TITAN_RANK_SET")==0)
end

function cases.tp_run_hover_follows_forecast()
    AP:EnsureSettings()
    AP.serverAttuneLoaded=true
    TalorianTP_DB={zoneCache={},enabled=true}
    TP.EnsureAttuneParserBridge()
    setGift(900203)
    TalorianTP_ToggleTopWindow()
    local button=TalorianTopFrame.runButton
    button:GetScript("OnClick")(button,"LeftButton")
    checkRunHover(TalorianTopFrame.rows[1])
end

function cases.tp_run_both_windows_same_forecast()
    AP.serverAttuneLoaded=true
    TalorianTP_DB={zoneCache={},enabled=true}
    AP:EnsureSettings()
    AP:SetSetting("onlyUnlocked",false)
    AP:SetSetting("sortBy","stats")
    AP:SetSetting("wedAuto",true)
    AP:SetSetting("diffFilter",2)
    TP.EnsureAttuneParserBridge()
    setGift(900203)
    AP:OpenUI("top")
    TalorianTP_ToggleTopWindow()
    local a,b=AttuneParserFrame.tabPanels.top,TalorianTopFrame
    local function click(button, key) button:GetScript("OnClick")(button,key or "LeftButton") end
    click(a.runButton)
    click(b.runButton)
    local function verify(level)
        local x,y=a.data[1].zone,b.rows[1].rowData
        assert(x.zoneId==y.zoneId and x.run==y.za.run and x.run.mode==2)
        assert(x.run.context.wed and x.run.context.level==level)
        assert(y.statsText==AP.Run.Gain(x.run))
        for _,entry in ipairs(a.data) do assert(entry.zone.run.mode==2) end
    end
    verify(1)
    recv("PARAGON_DATA_RESPONSE","level:405;dlvl:3;mapXP:100;")
    ticks(15)
    verify(3)
    click(b.runButton,"RightButton")
    ticks(15)
    verify(4)
    for _,row in ipairs({a.rows[1],b.rows[1]}) do row:GetScript("OnEnter")(row) end
    assert(calls("DUNGEON_LEVEL_SET")==0)
end

return cases
