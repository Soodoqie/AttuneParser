local AP, TP = AttuneParser, TalorianTP
local ss = AP.serverSync
local cases = {}
local function recv(op, msg)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_" .. op, msg, "WHISPER", UnitName("player"))
end

local function sent(op)
    local count, last = 0
    for _, list in ipairs({_SENT_SRV, _SENT_ADDON}) do
        for _, pkt in ipairs(list) do
            if pkt.prefix == "ACMSG_" .. op then count, last = count + 1, pkt.body end
        end
    end
    return count, last
end

function cases.ap_disperse_pref_waits_for_server()
    PRIME_Disperse = {alertOn=true}
    assert(AP:ToggleDisperseAlert())
    assert(not AP:ToggleDisperseAlert() and sent("DSP_PREF") == 1)
    assert(PRIME_Disperse.alertOn and AP:GetDisperseSummary().alertOn)
    recv("DSP_PREF", "bad")
    _TIME = _TIME + 1
    assert(not AP:ToggleDisperseAlert() and sent("DSP_PREF") == 1)
    recv("DSP_PREF", "0")
    assert(not AP:GetDisperseSummary().alertOn and PRIME_Disperse.alertOn)
    assert(AP:ToggleDisperseAlert())
    local n, body = sent("DSP_PREF")
    assert(n == 2 and body == "1" and not AP:GetDisperseSummary().alertOn)
    recv("DSP_PREF", "0")
    assert(not AP:GetDisperseSummary().alertOn and not AP:ToggleDisperseAlert())
end

function cases.ap_unlock_single_confirmation()
    StaticPopupDialogs, StaticPopup_Show = {}, function() end
    assert(AP:PromptUnlockAutoSell())
    local dialog = StaticPopupDialogs.ATTUNEPARSER_UNLOCK_AS
    dialog.OnCancel()
    dialog.OnAccept()
    assert(sent("AS_UNLOCK") == 0)
    assert(AP:PromptUnlockAutoSell())
    local accept = StaticPopupDialogs.ATTUNEPARSER_UNLOCK_AS.OnAccept
    accept()
    accept()
    assert(not AP:PromptUnlockAutoSell() and not AP.autoSwap.unlocked and sent("AS_UNLOCK") == 1)
    _TIME = _TIME + 12
    accept()
    assert(sent("AS_UNLOCK") == 1)
    assert(AP:PromptUnlockAutoSell())
    recv("AS_STATE", "1 5 1 1 0")
    StaticPopupDialogs.ATTUNEPARSER_UNLOCK_AS.OnAccept()
    assert(not AP:PromptUnlockAutoSell() and AP.autoSwap.unlocked and sent("AS_UNLOCK") == 1)
end

function cases.ap_native_setting_echoes()
    AP.InstallWhisperObserver()
    StaticPopupDialogs, StaticPopup_Show = {}, function() end
    SendServerMessage("ACMSG_AS_UNLOCK","1")
    SendServerMessage("ACMSG_DSP_PREF","1")
    assert(not AP:PromptUnlockAutoSell() and not AP:ToggleDisperseAlert())
    assert(sent("AS_UNLOCK") == 1 and sent("DSP_PREF") == 1)
end

function cases.ap_bank_loaded_empty_forge_map()
    AP:EnsureSettings()
    ss.wh.loaded = true
    recv("FORGE_MAP","")
    AP:SetItemBankAutoEquip(true)
    for i=1,30 do _TickAll(0.1) end
    assert(AP.forgeMapLoaded and sent("FORGE_SYNC") == 0 and sent("IB_WORN") == 0)
end

function cases.ap_morkel_unknown_item()
    local function step()
        recv("MORKEL_SET", "1\t1\tSet\tT10\t1:999999:0:1:1:49426,10")
        return ss.morkelLive.byEntry[999999]
    end
    GetItemInfo = function() return nil end
    assert(step().gradeKey == "T10")
    GetItemInfo = function() return "Test","item:999999",4,264,80,"Armor" end
    assert(step().gradeKey == "T10.1")
end

function cases.ap_morkel_all_steps()
    local r = AP.Rules
    assert(table.concat(r.MorKelSteps(-1,nil)) == "0123")
    assert(table.concat(r.MorKelSteps(0,nil)) == "123")
    assert(table.concat(r.MorKelSteps(2,0)) == "3")
    assert(table.concat(r.MorKelSteps(1,2)) == "3")
    assert(r.MorKelPrice(251,10,"MAGE",nil,0)[1].count == 60)
    assert(r.MorKelPrice(245,1,"WARRIOR",nil,0)[2].item == 47242)
    assert(r.MorKelPrice(258,1,"PALADIN",nil,0)[1].item == 47557)
    assert(r.MorKelPrice(264,1,"PALADIN",123,0)[2].item == 123)
    assert(r.MorKelPrice(277,1,"WARRIOR",123,3)[2].item == 52029)
    GetItemCount = function(id, bank) return bank and 99 or 2 end
    assert(AP:GetMorKelCostBreakdownLines({totals={[49426]=10}})[1].deficit == 8)
end

function cases.ap_morkel_live_tiers()
    AP.GetItemInfo = function() return {doneTier=-1} end
    local function piece()
        for _, group in ipairs(AP:GetMorKelSetsProgress({classFilter="ALL",tierFilter="T9"}).groups) do
            for _, item in ipairs(group.items) do
                if item.eid==47748 then return item end
            end
        end
    end
    recv("MORKEL_SET","0\t843\tTest\tT9\t1:47748:1:2:1:49426,1")
    local item = piece()
    assert(item.doneTier==1 and item.morkelCost.nextStep==2 and item.morkelCost.totals[49426]==76)
    recv("MORKEL_SET","0\t843\tTest\tT9\t1:47748:2:0:2:")
    item = piece()
    assert(item.doneTier==-1 and item.morkelCost.nextStep==3)
    AP._ownedEpoch = AP._ownedEpoch+1
    assert(piece().morkelCost.nextStep==0)
    recv("MORKEL_CLOSE","")
    assert(not next(ss.morkelLive.byEntry))
end

local function pending(kind, size)
    local sp = ss.ibSplit
    sp.running, sp.inFlightKind, sp.inFlightCount = true, kind, size
    sp.inFlightAt, sp.doneCount, sp.removed, sp.expected = GetTime(), 0, 0, {}
    for i=1,size do sp.expected[i] = true end
    return sp
end

function cases.ap_bank_wait_for_mass()
    local t = 500
    GetTime = function() return t end
    local sp = pending("splitn",3)
    assert(not AP:StartItemBankSplit(false))
    assert(not AP:CanItemBankAutoEquipNow(true) and not AP:CanItemBankAutoPutNow(true))
    for i = 1, 3 do
        t = t + 3
        recv("IB_DEL",tostring(i))
        local ok, why = AP:RunItemBankSplitStep()
        assert(not ok and why == "in_flight" and sp.doneCount == 0)
    end
    recv("DSP_MASS","3\t3\t\t413050:6,413051:2\t1\t280")
    assert(sp.doneCount == 3 and not sp.inFlightKind and ss.dsp.sessionDust == 8 and ss.ib.dspSkill == 280)
end

function cases.ap_bank_cancel_after_send()
    local sp = pending("splitn",2)
    AP:StopItemBankSplit("user")
    recv("IB_RES","0")
    recv("IB_RES","0\t")
    assert(AP.IsServerWorkBusy() and sp.doneCount == 0)
    assert(not sp.running and AP.BankActionBusy() and not AP:StartItemBankSplit(false))
    recv("IB_DEL","1")
    recv("IB_DEL","2")
    recv("DSP_MASS","2\t2\t\t413050:6\t0\t270")
    assert(not AP.BankActionBusy() and not sp.pending and sp.doneCount == 2)
end

function cases.ap_bank_partial_mass()
    local sp = pending("splitn",3)
    recv("IB_DEL","1")
    recv("DSP_MASS","1\t3\tspace\t413050:2\t0\t270")
    assert(not sp.running and not sp.pending and sp.doneCount == 1)
    recv("IB_RES","0\tsplit")
    assert(sp.doneCount == 1)
    ss.ib.loadingAt = GetTime()
    PRIME_ItemBank = {items={{entry=9999,guid=42}},dspSkill=500}
    assert(not AP:GetItemBankSplitPlan(false).available)
end

function cases.ap_bank_single_failed_cast()
    local sp = pending("split",1)
    recv("IB_DEL","1")
    recv("IB_RES","0\tsplit")
    assert(sp.doneCount == 0 and sp.inFlightKind)
    recv("DSP_RES","ok\tx\ty\t?\twrong\tN\t270")
    assert(sp.inFlightKind and sp.doneCount == 0)
    recv("DSP_RES","bad\t0\t0\t0\t0\t0\t270")
    assert(not sp.running and sp.doneCount == 0)
end

function cases.ap_bank_timeout_never_resubmits()
    local sp = pending("splitn",10)
    sp.inFlightAt = GetTime()-10
    local ok, why = AP:RunItemBankSplitStep()
    assert(not ok and why == "timeout" and not sp.running and not sp.pending)
end

local one = "10:45111:-27:0:0:0:0:0:0:0:0:20:0"
local two = "11:45111:0:0:0:0:0:1:0:0:0:20:0"
local function reset(count)
    recv("IB_RESET",count .. "\t100\t0\t0\t120\t1\t0\t4\t1")
end

function cases.ap_bank_only_active_snapshot_can_complete()
    local ib, ends = ss.ib, 0
    AP:RegisterCallback("SERVER_SYNC_UPDATED",function(_,prefix)
        if prefix == "ASMSG_IB_DONE" then ends = ends + 1 end
    end)
    recv("IB_ITEM",one)
    recv("IB_DONE","")
    assert(not ib.fullLoaded and not ib.loaded and #ib.items == 0)
    reset(2)
    recv("IB_ITEM",one)
    recv("IB_DONE","")
    recv("IB_ITEM",two)
    recv("IB_DONE","")
    assert(not ib.loaded and not ib.fullLoaded and ib.incomplete and #ib.items == 1 and ends == 0)
    reset(0)
    assert(ib.loadingAt and not ib.fullLoaded and not AP:CanItemBankAutoEquipNow(true))
    recv("IB_DONE","")
    recv("IB_DONE","")
    assert(ib.fullLoaded and not ib.incomplete and #ib.items == 0 and ends == 1)
    reset(2)
    recv("IB_ITEM",one .. ";" .. two)
    recv("IB_DONE","")
    assert(ib.fullLoaded and ib.snapshotId == 3 and ib.byGuid[10].suffix == -27 and ib.byGuid[11].suffix == 0)
    assert(ib.sfxBatch and ib.dspBatch and #ib.items == 2 and ends == 2)
    recv("IB_DEL","10")
    recv("IB_DEL","10")
    recv("IB_ADD",one)
    recv("IB_ADD",one)
    recv("IB_DONE","")
    assert(ib.fullLoaded and #ib.items == 2 and ib.byGuid[11].index == 1 and ends == 2)
end

function cases.ap_bank_uncertain_blocks_operations()
    PRIME_ItemBank = {items={{guid=10,entry=45111}},dspSkill=450}
    for _, pair in ipairs({
        {2,one .. ";" .. one}, {1,one .. ";" .. two}, {"?",one}, {-1,one}, {1,"bad"},
        {1,one:gsub("^10:","0:")}, {1,one:gsub(":-27:",":?:")}, {0,one},
    }) do
        reset(pair[1])
        recv("IB_ITEM",pair[2])
        recv("IB_DONE","")
        recv("IB_DONE","")
        assert(ss.ib.incomplete and not ss.ib.fullLoaded)
        assert(not AP:CanItemBankAutoEquipNow(true) and not AP:CanItemBankAutoPutNow(true))
        assert(not AP:GetItemBankSplitPlan(false).available and not AP:StartItemBankSplit(false))
        assert(not AP:TakeItemBankItem(10) and not AP:SplitItemBankItem(10) and not AP:PutAllToItemBank(1))
    end
    for _, op in ipairs({"IB_TAKE","IB_SPLIT","IB_SPLITN","IB_PUTALL","IB_EQUIP"}) do assert(sent(op) == 0) end
    reset(0)
    recv("IB_DONE","")
    assert(#ss._ibGetItems() == 0 and AP:GetItemBankSplitPlan(false).totalCount == 0)
end

function cases.ap_bank_public_actions_respect_valdris()
    reset(2)
    recv("IB_ITEM",one .. ";" .. two)
    recv("IB_DONE","")
    ss.valdris.batch = {started = GetTime()}
    assert(AP.IsServerWorkBusy())
    assert(not AP:TakeItemBankItem(10) and not AP:TakeItemBankItem(10))
    assert(not AP:SplitItemBankItem(11) and not AP:PutAllToItemBank(2))
    assert(sent("IB_TAKE") == 0 and sent("IB_SPLIT") == 0 and sent("IB_PUTALL") == 0)
    ss.valdris.batch = nil
    assert(AP:TakeItemBankItem(10) and not AP:TakeItemBankItem("10"))
    assert(AP.BankActionBusy() and AP.IsServerWorkBusy())
    assert(not AP:SplitItemBankItem(10) and not AP:PutAllToItemBank(2))
    assert(not AP:StartItemBankSplit(false) and not ss.ibSplit.running)
    assert(AP:TakeItemBankItem(11) and not AP:TakeItemBankItem(10))
    recv("IB_RES","0")
    assert(not AP:TakeItemBankItem(10))
    recv("IB_DEL","10")
    recv("IB_ADD",one)
    assert(AP:TakeItemBankItem(10) and not AP:TakeItemBankItem(11))
    _TIME = _TIME + 4
    assert(not AP.BankActionBusy() and sent("IB_SPLIT") == 0 and sent("IB_PUTALL") == 0)
    assert(sent("IB_TAKE") == 3 and AP:TakeItemBankItem(11))
end

function cases.ap_bank_reset_cancels_active_actions()
    local sp = pending("splitn",2)
    ss.ibEq.pending, ss.ibPut.pending = true, true
    reset(2)
    assert(not sp.running and sp.inFlightKind and not ss.ibEq.pending and not ss.ibPut.pending)
    recv("IB_ITEM",one)
    recv("IB_ADD",two)
    recv("IB_DONE","")
    assert(ss.ib.incomplete and not ss.ib.fullLoaded)
    reset(1)
    recv("IB_ITEM",one)
    recv("IB_DEL","10")
    recv("IB_DONE","")
    assert(ss.ib.incomplete and not ss.ib.fullLoaded)
end

function cases.ap_bank_dialog_must_match_snapshot()
    StaticPopupDialogs, StaticPopup_Show = {}, function() end
    CustomAttuneItemStatus = function() return true,false,100,true end
    reset(1)
    recv("IB_ITEM",one)
    recv("IB_DONE","")
    assert(AP:PromptItemBankSplit(false))
    local old = StaticPopupDialogs.ATTUNEPARSER_IB_SPLIT.OnAccept
    recv("IB_ADD",two)
    old()
    assert(not ss.ibSplit.running)
    assert(AP:PromptItemBankSplit(false))
    old = StaticPopupDialogs.ATTUNEPARSER_IB_SPLIT.OnAccept
    reset(1)
    recv("IB_ITEM",two)
    recv("IB_DONE","")
    old()
    assert(not ss.ibSplit.running and sent("IB_SPLIT") == 0 and sent("IB_SPLITN") == 0)
end

function cases.ap_bank_approval_bound_through_each_delay()
    StaticPopupDialogs, StaticPopup_Show = {}, function() end
    CustomAttuneItemStatus = function() return true,false,100,true end
    local other = one:gsub("^10:","12:")
    for _, action in ipairs({"expand","replace","change","blacklist"}) do
        AP.autoSwap.blacklist = {}
        reset(1)
        recv("IB_ITEM",one)
        recv("IB_DONE","")
        assert(AP:PromptItemBankSplit(false))
        AP._lastAddonWhispAt = GetTime()
        StaticPopupDialogs.ATTUNEPARSER_IB_SPLIT.OnAccept()
        assert(ss.ibSplit.running and not ss.ibSplit.inFlightKind)
        if action == "expand" then recv("IB_ADD",other)
        elseif action == "replace" then recv("IB_DEL","10"); recv("IB_ADD",other)
        elseif action == "change" then recv("IB_ADD",one:gsub(":-27:",":0:"))
        else AP.autoSwap.blacklist = {["45111:-1"]=true} end
        _TickAll(1.5)
        assert(not ss.ibSplit.running and not ss.ibSplit.inFlightKind,action)
        assert(sent("IB_SPLIT") == 0 and sent("IB_SPLITN") == 0)
    end
end

function cases.ap_bank_unexpected_change_between_batches()
    CustomAttuneItemStatus = function() return true,false,100,true end
    reset(2)
    recv("IB_ITEM",one .. ";" .. two)
    recv("IB_DONE","")
    _TIME = _TIME + 5
    assert(AP:StartItemBankSplit(false))
    local guid = ss.ibSplit.inFlightGuid
    assert(guid and sent("IB_SPLIT") == 1)
    recv("IB_ADD",one:gsub("^10:","12:"))
    recv("IB_DEL",tostring(guid))
    recv("IB_RES","0\tsplit")
    recv("DSP_RES","ok\t413050\t1\t0\t0\t0\t120")
    _TickAll(1.5)
    assert(not ss.ibSplit.running and ss.ibSplit.doneCount == 1)
    assert(sent("IB_SPLIT") == 1 and sent("IB_SPLITN") == 0)
end

function cases.ap_recycle_masks()
    local sent
    AP.autoSwap.unlocked = true
    AP.SendSetting = function(_, prefix, body)
        assert(prefix == "ACMSG_AS_QMASK_SET")
        sent = tonumber(body)
        return true
    end
    for mask = 0, 511 do
        for _, bit in ipairs({1,4,8,16,64,128,256}) do
            AP.autoSwap.sellMask, sent = mask, nil
            local expected = mask + (math.floor(mask / bit) % 2 == 1 and -bit or bit)
            assert(AP:SetAutoSellQualBit(bit) == expected and sent == expected)
        end
        for src = 0, 3 do
            local bags, worn, plain, forged = AP.Rules.RecycleActions(mask, src, true)
            assert(bags == (src >= 2 and mask % 2 == 1))
            assert(worn == (src % 2 == 1 and mask % 2 == 1))
            assert(plain == (src >= 2 and mask % 32 >= 4))
            assert(forged == (src >= 2 and mask >= 64))
        end
    end
    sent = nil
    for _, bit in ipairs({0,2,3,32,512}) do assert(not AP:SetAutoSellQualBit(bit)) end
    assert(not sent)
end

function cases.ap_sweep_confirmation()
    recv("AS_STATE","1 511 3 1 1")
    recv("AS_STATE","1 512 2 0 0")
    recv("AS_STATE","1 5 4 0 0")
    recv("AS_STATE","1 5 1 0 0x")
    assert(AP.autoSwap.sellMask == 511 and AP.autoSwap.active)
    local sent = 0
    AP.SendPrimeMessage = function(prefix, body)
        assert(prefix == "ACMSG_AS_SWEEP" and body == "1")
        sent = sent + 1
        return true
    end
    StaticPopupDialogs, StaticPopup_Show = {}, nil
    assert(not AP:PromptSweepAbsorbed() and sent == 0)
    local popup
    StaticPopup_Show = function(key) popup = StaticPopupDialogs[key] end
    assert(AP:PromptSweepAbsorbed() and sent == 0)
    assert(popup.text:find("последнюю копию",1,true) and popup.text:find("Титан",1,true))
    recv("AS_STATE","1 1 1 1 1")
    popup.OnAccept()
    assert(sent == 0 and not AP:SweepAbsorbedNow(false))
    recv("AS_STATE","1 34 3 0 1")
    assert(not AP:PromptSweepAbsorbed())
    recv("AS_STATE","1 64 1 0 1")
    assert(not AP:PromptSweepAbsorbed())
    recv("AS_STATE","1 64 2 0 1")
    assert(AP:PromptSweepAbsorbed() and not popup.text:find("Серый",1,true))
    assert(sent == 0)
    popup.OnAccept()
    assert(sent == 1)
end

function cases.ap_sweep_limits()
    recv("AS_STATE","1 511 3 1 1")
    recv("AS_BL","12345:0,23456:2")
    for tier=0,3 do assert(AP:IsItemBlacklisted(12345,tier)) end
    assert(not AP:IsItemBlacklisted(23456,1) and AP:IsItemBlacklisted(23456,2))
    assert(not AP:ToggleItemBlacklist(12345,2))
    ss.ibSplit.running = true
    assert(not AP:SweepAbsorbedNow(true))
    ss.ibSplit.running = false
    assert(AP:SweepAbsorbedNow(true))
    assert(not AP:SweepAbsorbedNow(false))
    recv("AS_STATE","1 511 3 1 0")
    assert(not AP:SweepAbsorbedNow(true))
end

function cases.ap_bank_index()
    local ib = ss.ib
    local function add(i)
        recv("IB_ADD", i .. ":60123:0:0:0:0:0:1:0:17:100:0:0")
    end
    for i=1,250 do add(i) end
    for i=1,250,2 do recv("IB_DEL",tostring(i)) end
    for i=2,250,2 do add(i) end
    assert(#ib.items == 125)
    for i,row in ipairs(ib.items) do
        assert(row.index == i and row.guid%2 == 0 and ib.byGuid[row.guid] == row)
    end
    for i=2,250,2 do recv("IB_DEL",tostring(i)) end
    assert(#ib.items == 0 and not next(ib.byGuid))
end

function cases.ap_atlas_chance()
    local id = 2100001
    local row = "1:59915:6125:1008:1:MSV:Boss:0:250:0:0:0"
    recv("ATC_ITEM",id.."\t0\t"..row)
    assert(not AP.serverItemSources[id])
    recv("ATC_ITEM",id.."\t1\t"..row)
    local src = AP:GetItemSources(id)
    assert(src.bestChance==2500 and AP.FormatChance(src.bestChance)=="25.0%")
    recv("ATC_ITEM",id.."\t1\t"..row)
    recv("ATC_ITEM",id.."\t0\t"..row..";bad")
    recv("ATC_ITEM",id.."\t1\t1:59915:6125:1008:1:MSV:Bo")
    assert(AP:GetItemSources(id)==src)
    local member = {id=id, sfx=0}
    assert(AP.ZoneItemMatches(member,6125,"","boss") and not AP.ZoneItemMatches(member,4812,"","boss"))
    recv("ATC_ITEM",id.."\t1\t")
    assert(not AP.ZoneItemMatches(member,6125,"","boss"))
    assert(#AP:GetItemSources(id).list==0)
end

function cases.ap_armor_and_sockets()
    assert(AP.Rules.ProjectArmor(101,1,0,-65) == 35)
    assert(AP.Rules.ProjectArmor(2147483640,100,0,0) == 2147483520)
    local state = AP.statsCalc.slotSockets
    recv("SSOCK_MAP","0:0:41339;4:0:40111")
    local map = state.map
    recv("SSOCK_MAP","0:0:41339;4:0:40111")
    recv("SSOCK_MAP","0:0:41339;bad")
    recv("SSOCK_MAP","100:500:41339")
    recv("SSOCK_MAP","3:0:41339")
    assert(map==state.map and map[4][0]==40111)
    recv("SSOCK_META","2:1:3:1")
    recv("SSOCK_META","0:0:0:9")
    assert(state.meta.met and state.meta.r==2)
    recv("SSOCK_MAP","")
    assert(not next(state.map))
end

function cases.ap_atlas_membership()
    local data = AP.Data
    local zones, count, ids, modes = 0, 0, {}, 0
    assert(data.atlasRevision and #data.atlasRevision == 16)
    for zid, masks in pairs(data.atlasModes) do
        zones = zones + 1
        local present = {}
        for _, eid in ipairs(data.ZoneItems[zid]) do
            assert(data.Items[eid] and not present[eid])
            count = count + 1
            present[eid], ids[eid] = true, true
        end
        for eid, mask in pairs(masks) do
            assert(present[eid] and mask > 0 and mask <= 15)
            modes = modes + 1
        end
        for _, eid in ipairs(data.warmZoneItems[zid]) do assert(present[eid]) end
    end
    local unique = 0
    for _ in pairs(ids) do unique = unique + 1 end
    assert(zones == 80 and count == 23070 and unique == 11315 and modes == 5697)
    assert(data.atlasModes[4500][40547] == 2 and AP:GetItemDiffTag(40547,4500) == "25о")
end

function cases.ap_atlas_bank_filter()
    local id = 25035
    assert(AP:GetItemInfo(id).primaryZone == 3562 and not AP.GetZonePoolLookup(3562)[id])
    PRIME_WhereItems = { bk = { [id] = 1 } }
    ss._ibGetItems = function() return { { entry = id, guid = 1000 } } end
    AP.CanHeroAbsorb = function() return true end
    local function count(zone)
        local found = 0
        for _, r in ipairs(AP:GetOwnedUpgradeCandidates(zone, true)) do
            if r.itemId == id then found = found + 1 end
        end
        return found
    end
    assert(count(nil) == 2 and count(3562) == 0)
    AP.serverZoneItems[3562] = { [id] = {} }
    assert(count(3562) == 2)
end

function cases.ap_atlas_reclassify()
    local before = AP:GetZoneAnalysis(2677)
    assert(AP.IsOnlyHeavyQuest(21529))
    recv("ATC_ITEM","21529\t1\t")
    local after = AP:GetZoneAnalysis(2677)
    assert(not AP.IsOnlyHeavyQuest(21529) and after.totalPool == before.totalPool + 1)
    assert(after.totalPool == AP:GetZoneAnalysis(2677,{includeItems=true}).totalPool)
    assert(AP:ZoneSourceText(21529,2677):find("без указания",1,true))
end

function cases.ap_atlas_source_by_zone()
    AP.GetItemSources = function() return {list={
        {zoneId=4812,name="Other",chance=10000},
        {zoneId=4500,name="Here",chance=2500},
    }} end
    local text = AP:ZoneSourceText(40547,4500)
    assert(text:find("Here",1,true) and not text:find("Other",1,true))
    assert(AP:ZoneSourceText(40547,2367):find("без указания",1,true))
end

if not TP then return cases end
TalorianTP_DB = {enabled=true,zoneCache={}}

function cases.tp_atlas_revision()
    CustomAttuneAbsorbedSet = nil
    AP.serverAttuneLoaded = false
    local key = UnitName("player") .. "@" .. GetRealmName()
    local snap = {t=12345}
    TalorianTP_DB.zoneCache[key] = {["4812:0"]=snap}
    local function read() return TP.GetZoneAnalysisCached({attune=4812},nil,AP,nil,true) end
    assert(not read()._fromSnapshot)
    snap.atlas = "stale"
    assert(not read()._fromSnapshot)
    snap.atlas = AP.Data.atlasRevision
    assert(read()._fromSnapshot and read().totalPool == 12345)
end

function cases.tp_atlas_visible_rows()
    local calls, old = 0, GetItemInfo
    AP.WarmZoneUncachedStubs = function() end
    GetItemInfo = function(...)
        calls = calls + 1
        return old(...)
    end
    assert(#AP.Data.ZoneItems[2367] > 1400)
    TalorianTP_OpenAnalysisForZone(2367,nil,{status="all",query=""})
    assert(TalorianAnalysisFrame.selTitle:GetText():find("Хилсбрада",1,true))
    assert(calls > 0 and calls <= 12, "Unexpected item lookups: " .. calls)
    local function cachedSources()
        local count = 0
        for _ in pairs(AP._mem.sourceCache) do count = count + 1 end
        return count
    end
    local before = cachedSources()
    calls = 0
    TalorianTP_OpenAnalysisForZone(2367,nil,{status="all",query="zzNoSuchItem123"})
    TalorianTP_OpenAnalysisForZone(2367,nil,{status="all",query="zzNoSuchItem1234"})
    assert(calls == 0, "Item lookups while searching: " .. calls)
    assert(cachedSources() == before, "Search populated the detailed tooltip cache")
end

function cases.tp_meter_bad_value()
    _FireEvent("PLAYER_REGEN_DISABLED")
    recv("PRIMEMTR",UnitGUID("player").."\t2\t1e9999")
    assert(TP.serverCtrl.mtr.totalDmg==0)
end

function cases.tp_vault_room()
    local sc = TP.serverCtrl
    local now = 100
    GetTime = function() return now end
    GetMoney = function() return 2147483645 end
    recv("GOLDVAULT","BAL\t100")
    assert(sc:GoldVaultTransfer("wd",50))
    local sent = _SENT_SRV[#_SENT_SRV] or _SENT_ADDON[#_SENT_ADDON]
    assert(sent.prefix == "ACMSG_GOLDVAULT" and sent.body == "wd:1")
    recv("GOLDVAULT","BAL\t1.5")
    recv("GOLDVAULT","BAL\t1e9999")
    recv("GOLDVAULT","ERR")
    assert(sc.gv.waiting and sc.gv.balance == 100)
    now = now + 4
    assert(not sc:GoldVaultTransfer("wd",1))
    recv("GOLDVAULT","ERR\tcap")
    assert(not sc.gv.waiting and sc.gv.lastErr == "cap")
    assert(not sc:GoldVaultTransfer("wd",math.huge))
end

return cases
