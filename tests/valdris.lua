-- Suite 44. Every case gets a fresh VM and the real addon's event handlers.
local AP, TP = AttuneParser, TalorianTP
local cases, inv, bags, earned = {}, {}, {}, {}
local ss, vp = AP.serverSync, AP.serverSync.valdris
local cursor
local function link(id, suffix)
    return "item:" .. id .. ":0:0:0:0:0:" .. (suffix or 0) .. ":0:80"
end

local function recv(op, msg)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_" .. op, msg, "WHISPER", "TestHero")
end

local function sent(op, n, body)
    local count = 0
    for _, list in ipairs({_SENT_SRV, _SENT_ADDON}) do
        for _, packet in ipairs(list) do
            if packet.prefix == "ACMSG_" .. op then
                if body then assert(packet.body == body, op .. " unexpected " .. packet.body) end
                count = count + 1
            end
        end
    end
    assert(count == n, op .. " sent " .. count .. " times, expected " .. n)
end

local function setup()
    _FireEvent("ADDON_LOADED", "AttuneParser")
    if TP then _FireEvent("ADDON_LOADED", "TalorianTP") end
    _FireEvent("PLAYER_LOGIN")
    AP:SetSetting("valdrisIncludeEquipped", true)
    AP:SetSetting("valdrisIncludeBank", true)
    ss.wh.loaded = true -- known empty index unless a case simulates login
    AP:SetSetting("valdrisMaxTier", 3)
    AP:SetSetting("valdrisAutoOpen", false)
    GetContainerNumSlots = function(b) return b == 0 and 5 or 0 end
    GetContainerItemLink = function(b, s) if b == 0 then return bags[s] end end
    GetContainerItemInfo = function() return nil, 1, false end
    GetInventoryItemLink = function(_, s) return inv[s] end
    GetItemInfo = function(item)
        local id = AP.ExtractItemId(item)
        if not id then return end
        return "Наручи", link(id), 4, id == 45111 and 226 or 300, 80, "Доспехи", "Латы", 1, "INVTYPE_WRIST", "icon"
    end
    IsInventoryItemLocked = function() return false end
    CursorHasItem = function() return cursor ~= nil end
    PickupInventoryItem = function(s) cursor, inv[s] = inv[s], cursor end
    PickupContainerItem = function(_, s) cursor, bags[s] = bags[s], cursor end
    EquipCursorItem = PickupInventoryItem
    CustomAttuneItemStatus = function(id, tier, suffix)
        return (earned[suffix] or -1) >= tier, false, nil, true
    end
    CustomAttuneAbsorbedTier = function(id, suffix) return earned[suffix] end
    GetRealmName = function() return "HARD TEST" end
    ItemProgressFrame = CreateFrame("Frame", "ItemProgressFrame")
    ItemProgressFrame:Show()
    ss.tryHookValdris()
    recv("IPROG_HELLO", "1:3:3000:18:1:1:1")
    recv("FORGE_MAP", "")
    _TIME = _TIME + 5
    _SENT_SRV, _SENT_ADDON = {}, {}
end

local four = {
    [6] = {2100038, "INVTYPE_WAIST", "Защитный ремень бесконечной весны"},
    [7] = {2100078, "INVTYPE_LEGS", "Лоскутные ножные латы"},
    [8] = {2100008, "INVTYPE_FEET", "Яшмовые когтеступы"},
    [9] = {45111, "INVTYPE_WRIST", "Раскаленные стяжки Мимирона"},
}
local function setupFour()
    setup()
    GetItemInfo = function(item)
        local id = AP.ExtractItemId(item)
        for _, spec in pairs(four) do
            if spec[1] == id then
                return spec[3], link(id), 4, id == 45111 and 226 or 300, 80, "Доспехи", "Латы", 1, spec[2], "icon"
            end
        end
    end
    for s, spec in pairs(four) do inv[s] = link(spec[1]) end
    CustomAttuneAbsorbedTier = function(id, suffix)
        if suffix == 0 then return id == 45111 and 2 or 0 end
    end
    CustomAttuneItemStatus = function(id, tier, suffix)
        return (CustomAttuneAbsorbedTier(id, suffix) or -1) >= tier, false, nil, true
    end
    recv("FORGE_MAP", "E:9:2")
end

function cases.ap_equipment_preview_is_not_an_order()
    setupFour()
    local bar = AP_ValdrisAutoBar
    local notes = {}
    AP.Chat = function(line) notes[#notes + 1] = line end
    local function press(btn) btn._scripts.OnClick(btn, "LeftButton") end
    press(bar.incEqChk)
    local sum = AP:GetValdrisUpgradeSummary()
    assert(not sum.includeEquipped and #sum.excludedEquipped == 4)
    assert(sum.equipCount == 0 and sum.eligibleCount == 0 and sum.totalEligible == 0 and not sum.nextCand)
    assert(bar.incEqChk.label:GetText():find("Надетые (+4)", 1, true))
    press(bar.goBtn)
    assert(not vp.running and table.concat(notes):find("«Надетые»", 1, true))
    for slot, spec in pairs(four) do assert(inv[slot] == link(spec[1])) end
    press(bar.incEqChk)
    sum = AP:GetValdrisUpgradeSummary()
    assert(sum.includeEquipped and sum.equipCount == 4 and #sum.excludedEquipped == 0)
    assert(bar.goBtn.label:GetText() == "Улучшать (4)" and not vp.running)
    sent("IPROG_QUERY", 0)
    sent("IPROG_DO", 0)
    sent("IB_OPEN", 0)
    sent("IB_TAKE", 0)
end

function cases.ap_equipment_preview_tracks_cursor_without_bag_event()
    setupFour()
    AP:SetValdrisIncludeEquipped(false)
    local chk = AP_ValdrisAutoBar.incEqChk
    for i = 1, 40 do _TickAll(0.1) end
    assert(#chk.preview == 4)
    PickupInventoryItem(6)
    _FireEvent("PLAYER_EQUIPMENT_CHANGED", 6, false)
    for i = 1, 10 do _TickAll(0.1) end
    assert(#chk.preview == 3 and chk.label:GetText():find("(+3)", 1, true))
    assert(cursor == link(2100038) and not vp.running)
    PickupInventoryItem(6)
    _FireEvent("PLAYER_EQUIPMENT_CHANGED", 6, true)
    _FireEvent("BAG_UPDATE", 0)
    for i = 1, 10 do _TickAll(0.1) end
    assert(#chk.preview == 4 and chk.label:GetText():find("(+4)", 1, true))
    assert(not cursor and inv[6] == link(2100038))
    sent("IPROG_QUERY", 0)
    sent("IPROG_DO", 0)
end

function cases.ap_equipment_preview_respects_filters()
    setupFour()
    AP:SetValdrisIncludeEquipped(false)
    AP:SetValdrisMaxTier(2) -- wrists at goal
    inv[8] = link(2100008, -98) -- only the plain version was absorbed
    AP.autoSwap.blacklist = {["2100078:0"] = true}
    local sum = AP:GetValdrisUpgradeSummary()
    assert(#sum.excludedEquipped == 1 and sum.excludedEquipped[1] == four[6][3])
    bags[1], inv[6] = inv[6], nil
    sum = AP:GetValdrisUpgradeSummary()
    assert(#sum.excludedEquipped == 0 and sum.bagCount == 1 and sum.nextCand.eid == 2100038)
    sent("IPROG_QUERY", 0)
end

function cases.ap_equipment_four_slots_one_pass()
    setupFour()
    local finished = {}
    assert(AP:StartValdrisAutoUpgrade())
    for i = 1, 60 do
        _TIME = _TIME + 0.6
        AP:RunValdrisStep()
        local q = vp.inFlightQuery
        if q then
            assert(not finished[q.entry])
            assert(q.forge == (q.entry == 45111 and 2 or 0) and q.sfx == 0)
            recv("IPROG_INFO", table.concat({q.bag, q.slot, i+700, q.entry, 0, q.forge, q.forge+1, 12, 0}, ":"))
        end
        local d = vp.inFlightDo
        if d then
            assert(not finished[d.entry])
            finished[d.entry] = true
            local t = d.entry == 45111 and 2 or 0
            bags[d.slot], bags[4] = nil, link(d.entry)
            recv("IPROG_RESULT", table.concat({0, d.bag, d.slot, d.entry, t, t+1, 800+i}, ":"))
        end
        if not vp.running then break end
    end
    assert(not vp.running and vp.doneCount == 4 and not next(bags))
    for slot, spec in pairs(four) do
        assert(finished[spec[1]] and inv[slot] == link(spec[1]))
        assert(AP:ResolveEquipForgeTier(slot, inv[slot], spec[1]) == (slot == 9 and 3 or 1))
    end
    sent("IPROG_QUERY", 4)
    sent("IPROG_DO", 4)
end

function cases.ap_class_denial_cannot_poison_other_characters()
    setupFour()
    AttuneParserDB.valdrisKnownSkip = {[45111] = 9, [2100038] = 21}
    assert(#AP:GetValdrisCandidates() == 3)
    recv("IPROG_INFO", "0:1:710:2100078:0:0:0:0:9")
    assert(#AP:GetValdrisCandidates() == 2)
    assert(not AttuneParserDB.valdrisKnownSkip[2100078])
    AP_ValdrisAutoBar.goBtn._scripts.OnClick(AP_ValdrisAutoBar.goBtn, "RightButton")
    assert(not AttuneParserDB.valdrisKnownSkip[45111] and AttuneParserDB.valdrisKnownSkip[2100038] == 21)
    assert(#AP:GetValdrisCandidates() == 2)
end

local function snapshot()
    recv("IB_RESET", "2\t100")
    recv("IB_ITEM", "756:45111:-98:0:0:0:0:0:0:17:0:0:0")
    recv("IB_ITEM", "755:45111:-97:0:0:0:0:0:0:17:0:0:0")
    recv("IB_DONE", "")
end

function cases.ap_zero_and_missing_suffix()
    setup()
    earned[0] = 0
    inv[9] = link(45111)
    bags[1] = link(45111, -98)
    recv("WH_IBG", "755:45111;756:45111")
    local list = AP:GetValdrisCandidates()
    assert(#list == 1 and list[1].invSlot == 9 and list[1].sfx == 0)
    assert(#AP:GetValdrisPickerItems("bank", "") == 0)
    sent("IB_OPEN", 0)
    AP:SetSetting("valdrisIncludeEquipped", false)
    assert(#AP:GetValdrisCandidates() == 0)
end

function cases.ap_exact_progress_and_caps()
    setup()
    earned[-97] = 0
    inv[9] = link(2100027, -97)
    bags[1] = link(2100027)
    CustomAttuneItemStatus = function() return false, false, 30, true end
    local list = AP:GetValdrisCandidates()
    assert(#list == 1 and list[1].sfx == -97)
    earned[-97] = 3
    assert(#AP:GetValdrisCandidates() == 0)
    earned[-97] = 0
    CustomAttuneItemStatus = function() return true, true, nil, true end
    assert(#AP:GetValdrisCandidates() == 0)
end

function cases.ap_bank_index_load_once()
    setup()
    earned[-97] = 0
    recv("WH_IBG", "755:45111;756:45111")
    assert(AP:StartValdrisAutoUpgrade())
    for i = 1, 5 do AP:RunValdrisStep() end
    sent("IB_OPEN", 1)
    sent("IB_TAKE", 0)
    snapshot()
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    sent("IB_TAKE", 1, "755")
    bags[2] = link(45111, -98)
    _FireEvent("BAG_UPDATE", 0)
    assert(vp.pendingBankTake and not vp.activeBankReturn)
    bags[4] = link(45111, -97)
    _FireEvent("BAG_UPDATE", 0)
    assert(vp.activeBankReturn.slot == 4)
    bags[4] = nil
    _TIME = _TIME + 1
    AP:StopValdrisAutoUpgrade()
    sent("IB_PUT", 0)
end

function cases.ap_cold_or_truncated_bank()
    setup()
    ss.wh.loaded = false
    assert(AP:StartValdrisAutoUpgrade())
    sent("IB_OPEN", 1)
    recv("IB_RESET", "2\t100")
    recv("IB_DONE", "")
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    assert(vp.bankWaitUntil and not ss.ib.fullLoaded)
    sent("IB_OPEN", 1)
    sent("IB_TAKE", 0)
end

function cases.ap_same_variant_swapped_during_return()
    setup()
    local first = "item:45111:0:0:0:0:0:0:131:80"
    bags[3] = first
    vp.activeBankReturn = {entry = 45111, sfx = 0, bag = 0, slot = 3, link = first}
    AP:StopValdrisAutoUpgrade()
    sent("IB_PUT", 1, "255:25")
    bags[3] = "item:45111:0:0:0:0:0:0:143:80"
    _TickAll(1.7)
    assert(not vp.pendingBankReturn and not vp.activeBankReturn)
    sent("IB_PUT", 1)
end

function cases.ap_native_bank_load()
    setup()
    earned[-97] = 0
    recv("IB_RESET", "2\t100")
    assert(AP:StartValdrisAutoUpgrade())
    sent("IB_OPEN", 0)
    _TIME = _TIME + 6
    AP:RunValdrisStep()
    assert(not vp.running)
    sent("IB_TAKE", 0)
    sent("IB_OPEN", 0)
end

function cases.ap_bank_short_link_and_partial_native()
    setup()
    earned[-97] = 0
    snapshot()
    PRIME_ItemBank = {items = {ss.ib.items[1]}}
    ss.ib.items[2].link = "item:45111"
    local list = AP:GetValdrisCandidates()
    local picker = AP:GetValdrisPickerItems("bank", "")
    assert(#list == 1 and list[1].sfx == -97 and list[1].ibGuid == 755)
    assert(picker[1].statusKey == "ready" and picker[1].sfx == -97)
end

function cases.ap_bank_guid_mismatch()
    setup()
    earned[-97] = 0
    snapshot()
    assert(AP:StartValdrisAutoUpgrade())
    bags[3] = link(45111, -97)
    _FireEvent("BAG_UPDATE", 0)
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    sent("IPROG_QUERY", 1, "0:3")
    recv("IPROG_INFO", "0:3:999:45111:-97:0:1:12:0")
    assert(not vp.running)
    sent("IPROG_DO", 0)
    sent("IB_PUT", 0)
end

function cases.ap_equipment_recreated_and_duplicate()
    setup()
    earned[0] = 0
    inv[9] = link(45111)
    bags[2] = link(45111, -98)
    ss.ib.worn = {[9] = 3}
    AP.forgeEquipEid, AP.forgeEquip = {[9] = 2100027}, {[9] = 3}
    local ok, why = AP:StartValdrisAutoUpgrade()
    assert(ok and why == "unequip", tostring(why))
    assert(not inv[9] and bags[1] == link(45111))
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    recv("IPROG_INFO", "0:1:712:45111:0:0:1:12:0")
    sent("IPROG_DO", 1, "0:1:712")
    bags[1], bags[4] = nil, link(45111)
    recv("IPROG_RESULT", "0:0:1:45111:0:1:713")
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    assert(inv[9] == link(45111) and bags[2] == link(45111, -98))
    assert(AP:ResolveEquipForgeTier(9, inv[9], 45111) == 1)
    inv[9] = link(45111, -98)
    assert(AP:ResolveEquipForgeTier(9, inv[9], 45111) == 0)
end

function cases.ap_late_equipment_move()
    setup()
    earned[0] = 0
    inv[9] = link(45111)
    assert(AP:StartValdrisAutoUpgrade())
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    recv("IPROG_INFO", "0:1:789:45111:0:0:1:12:0")
    sent("IPROG_DO", 1, "0:1:789")
    recv("IPROG_RESULT", "0:0:1:45111:0:1:790")
    _TickAll(0.27)
    assert(vp.pendingRelocate and not inv[9])
    bags[1], bags[5] = nil, link(45111)
    _FireEvent("BAG_UPDATE", 0)
    _TickAll(0.4)
    assert(not vp.pendingRelocate and inv[9] == link(45111) and not bags[5])
end

local function awaitDelayedResult(reopen)
    setup()
    earned[0], inv[9] = 0, link(45111)
    assert(AP:StartValdrisAutoUpgrade())
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    recv("IPROG_INFO", "0:1:789:45111:0:0:1:12:0")
    sent("IPROG_DO", 1)
    if reopen then
        ItemProgressFrame:Hide()
        ItemProgressFrame:Show()
    else
        _TIME = _TIME + 4.05
        AP:RunValdrisStep()
    end
    assert(not vp.running and vp.deferredDo and vp.activeEquippedRestore)
    assert(not AP:StartValdrisAutoUpgrade())
    bags[1], bags[5] = nil, link(45111)
    _FireEvent("BAG_UPDATE", 0)
    recv("IPROG_RESULT", "0:0:1:45111:0:1:790")
    for i = 1, 20 do _TickAll(0.1) end
    assert(inv[9] == link(45111) and not bags[5])
    assert(not AP.HasValdrisPendingOps(vp))
    sent("IPROG_DO", 1)
    sent("IPROG_QUERY", 1)
end

function cases.ap_late_result_after_timeout() awaitDelayedResult(false) end
function cases.ap_late_result_after_reopen() awaitDelayedResult(true) end

function cases.ap_confirmed_in_place_upgrade()
    setup()
    earned[0], inv[9] = 0, link(45111)
    assert(AP:StartValdrisAutoUpgrade())
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    recv("IPROG_INFO", "0:1:789:45111:0:0:1:12:0")
    recv("FORGE_MAP", "B:0:1:1")
    recv("IPROG_RESULT", "0:0:1:45111:0:1:790")
    _TickAll(0.4)
    assert(not vp.pendingRelocate and inv[9] == link(45111))
end

function cases.ap_mismatched_inventory_slot()
    setup()
    earned[-97] = 0
    inv[9] = link(2100027, -97)
    PickupContainerItem = function(_, s) bags[s], cursor = link(2100027, -98), nil end
    assert(AP:StartValdrisAutoUpgrade())
    assert(vp.pendingUnequip and not vp.activeEquippedRestore)
    _FireEvent("BAG_UPDATE", 0)
    assert(vp.pendingUnequip and not vp.activeEquippedRestore)
    sent("IPROG_DO", 0)
end

function cases.ap_batch_support_and_duplicate_click()
    setup()
    earned[0], inv[9] = 0, link(45111)
    PrimeHelperCfg = {allBags = true, qi = 2}
    GetRealmName = function() return "Hardmode" end
    assert(not AP:StartValdrisBatch())
    sent("IPROG_ALL", 0)
    recv("IPROG_ALL", "0:0:")
    _TIME = _TIME + 6
    assert(AP:StartValdrisBatch())
    assert(not AP:StartValdrisBatch() and not AP:StartValdrisAutoUpgrade())
    sent("IPROG_ALL", 1, "0:3")
    inv[9] = nil
    recv("IPROG_ALL", "1:0:")
    _TickAll(0.38)
    assert(vp.batch)
    bags[3] = link(45111)
    for i = 1, 8 do _TickAll(0.1) end
    assert(not vp.batch and inv[9] == link(45111) and bags[3] == nil)
    sent("IPROG_DO", 0)
end

function cases.ap_batch_timeout_no_paid_retry()
    setup()
    earned[0], inv[9] = 0, link(45111)
    PrimeHelperCfg = {qi = 3}
    assert(AP:StartValdrisBatch())
    _TickAll(9)
    assert(not vp.batch and not AP:StartValdrisBatch())
    sent("IPROG_ALL", 1, "1:4")
    sent("IPROG_DO", 0)
end

function cases.ap_shift_click_controls()
    setup()
    earned[0], inv[9] = 0, link(45111)
    IsShiftKeyDown = function() return true end
    local btn = AP_ValdrisAutoBar.goBtn
    local function press() btn._scripts.OnClick(btn, "LeftButton") end
    _IN_COMBAT = true
    press()
    sent("IPROG_ALL", 0)
    _IN_COMBAT = false
    AP.forgeMapLoaded = false
    press()
    sent("IPROG_ALL", 0)
    recv("FORGE_MAP", "")
    _TIME = _TIME + 2
    for _, only in ipairs({1, 0}) do
        for index = 1, 3 do
            PrimeHelperCfg = {qi = index, allBags = only == 0}
            _SENT_SRV, _SENT_ADDON = {}, {}
            press()
            press()
            sent("IPROG_ALL", 1, only .. ":" .. (index + 1))
            recv("IPROG_ALL", "0:0:")
            _TickAll(0.5)
            _TIME = _TIME + 5
        end
    end
end

function cases.ap_batch_limits()
    setup()
    earned[0], inv[9] = 1, link(45111)
    PrimeHelperCfg = {allBags = true, qi = 1}
    assert(not AP:StartValdrisBatch()) -- may get forged again during bag pass
    AP:SetSetting("valdrisMaxTier", 1)
    earned[-97], inv[10] = 0, link(2100027, -97)
    assert(not AP:StartValdrisBatch()) -- capped item must not get a second paid step
    AP:SetSetting("valdrisMaxTier", 3)
    inv[10] = nil
    PrimeHelperCfg.allBags = false
    AP:SetSetting("valdrisIncludeEquipped", false)
    assert(not AP:StartValdrisBatch())
    AP:SetSetting("valdrisIncludeEquipped", true)
    AP.autoSwap.blacklist = {["45111:-1"] = true}
    assert(not AP:StartValdrisBatch())
    AP.autoSwap.blacklist = {}
    bags[1] = inv[9]
    assert(not AP:StartValdrisBatch())
    sent("IPROG_ALL", 0)
end

if TP then
    function cases.tp_native_batch_quiet()
        setup()
        AP._observeSync("ACMSG_IPROG_ALL", GetTime(), "1:2", true)
        assert(vp.batch and not AP:StartValdrisAutoUpgrade())
        recv("IPROG_ALL", "0:0:far")
        for i = 1, 6 do _TickAll(0.1) end
        assert(not vp.batch)
        sent("IPROG_ALL", 0)
        sent("IPROG_QUERY", 0)
        sent("IPROG_DO", 0)
    end
end

return cases
