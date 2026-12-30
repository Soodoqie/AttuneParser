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
    recv("IB_DONE", "")
    _TIME = _TIME + 1
    AP:RunValdrisStep()
    assert(not vp.running and not ss.ib.fullLoaded and ss.ib.incomplete)
    earned[0], bags[1] = 0, link(45111)
    assert(not AP:StartValdrisAutoUpgrade())
    sent("IB_OPEN", 1)
    sent("IB_TAKE", 0)
    sent("IPROG_DO", 0)
    sent("IPROG_QUERY", 0)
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

-- A deliberately independent native handler. It owns the busy flag and
-- paid message. ATP may see the reply before its transport post-hook.
local function nativeButton(early)
    local f = ItemProgressFrame
    f.LeftInset = CreateFrame("Frame", nil, f)
    local button = CreateFrame("Button", "ItemProgressAllGo", f.LeftInset)
    local busy
    button:SetScript("OnClick", function()
        if busy then return end
        busy = true
        local cfg = PrimeHelperCfg or {}
        if early then early() end
        SendServerMessage("ACMSG_IPROG_ALL", (cfg.eqOnly and "1:" or "0:") .. (({2,3,4})[cfg.qi] or 2))
    end)
    ss.tryHookValdris()
    ss.tryHookValdris()
    return function()
        for _, name in ipairs({"PreClick","OnClick","PostClick"}) do
            button:GetScript(name)(button, "LeftButton")
        end
    end
end

function cases.ap_batch_support_and_duplicate_click()
    setup()
    earned[0], inv[9] = 0, link(45111)
    PrimeHelperCfg = {eqOnly = false, qi = 2}
    GetRealmName = function() return "Hardmode" end
    AP.isHardmode = true
    recv("FORGE_MAP","")
    local press = nativeButton()
    assert(AP:StartValdrisBatch() and AP:StartValdrisBatch())
    sent("IPROG_ALL", 0)
    press()
    press()
    assert(not AP:StartValdrisBatch() and not AP:StartValdrisAutoUpgrade())
    sent("IPROG_ALL", 1, "0:3")
    inv[9] = nil
    recv("IPROG_ALL", "1:0:")
    recv("IPROG_ALL", "1:0:")
    _TickAll(0.38)
    assert(vp.batch)
    bags[3] = link(45111)
    recv("FORGE_MAP","B:0:3:1")
    for i = 1, 8 do _TickAll(0.1) end
    assert(not vp.batch and inv[9] == link(45111) and bags[3] == nil)
    sent("IPROG_DO", 0)
end

function cases.ap_batch_timeout_no_paid_retry()
    setup()
    earned[0], inv[9] = 0, link(45111)
    PrimeHelperCfg = {qi = 3, eqOnly = true}
    recv("FORGE_MAP","")
    assert(AP:StartValdrisBatch())
    nativeButton()()
    inv[9], bags[2] = nil, link(45111)
    recv("FORGE_MAP","B:0:2:1")
    _TickAll(9)
    assert(not vp.batch and not AP:StartValdrisBatch())
    recv("IPROG_ALL", "1:0:")
    _TickAll(0.6)
    assert(not inv[9] and bags[2])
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
            PrimeHelperCfg = {qi = index, eqOnly = only == 1, allBags = only == 1}
            _SENT_SRV, _SENT_ADDON = {}, {}
            press()
            press()
            sent("IPROG_ALL", 0)
            nativeButton()()
            sent("IPROG_ALL", 1, only .. ":" .. (index + 1))
            recv("IPROG_ALL", "0:0:")
            _TickAll(0.5)
            _TIME = _TIME + 5
        end
    end
end

function cases.ap_batch_primescope_and_throttle()
    setup()
    AP.isHardmode = true
    PrimeHelperCfg = nil
    earned[0], inv[9] = 0, link(45111)
    recv("IPROG_HELLO", "2:3:2000:120:1:1:1")
    AP:SetValdrisDelaySec(0.5)
    assert(AP:GetValdrisEffectiveDelay() == 2)
    ss.ibSplit.running = true
    assert(not AP:StartValdrisBatch() and not AP:StartValdrisAutoUpgrade())
    ss.ibSplit.running = false
    local note
    AP.Chat = function(line) note = line end
    assert(AP:StartValdrisBatch())
    assert(note:find("надетые и сумки", 1, true) and note:find("Улучшить всё", 1, true))
    nativeButton()()
    sent("IPROG_ALL", 1, "0:2")
    assert(not AP:CanItemBankAutoEquipNow(true) and not AP:CanItemBankAutoPutNow(true))
    recv("IPROG_ALL", "1:0:")
    _TickAll(0.5)
    assert(not vp.batch and (vp.nextDoAt or 0) <= _TIME)
    sent("IPROG_QUERY", 0)
    sent("IPROG_DO", 0)
end

function cases.ap_batch_unknown_or_duplicate()
    setup()
    AP.isHardmode, PrimeHelperCfg = true, {}
    earned[0], bags[1], bags[2] = 0, link(45111), link(45111)
    assert(not AP:StartValdrisBatch())
    bags[2] = nil
    GetContainerItemInfo = function() return "icon",1,true end
    assert(not AP:StartValdrisBatch())
    sent("IPROG_ALL",0)
end

function cases.ap_batch_equipped_checkbox()
    setup()
    AP.isHardmode, PrimeHelperCfg = true, {eqOnly=1}
    earned[0], inv[9] = 0, link(45111)
    assert(AP:StartValdrisBatch())
    nativeButton()()
    sent("IPROG_ALL",1,"1:2")
end

function cases.ap_native_early_reply_and_delayed_bag()
    setup()
    earned[-27], inv[9], bags[2] = 0, link(45111,-27), link(45111)
    recv("FORGE_MAP","")
    PrimeHelperCfg = {eqOnly=true}
    nativeButton(function()
        inv[9] = nil
        recv("IPROG_ALL","1:0:")
    end)()
    assert(vp.batch and vp.batch.settle and not AP:StartValdrisBatch())
    _TickAll(0.4)
    bags[4] = link(45111,-27)
    _TickAll(0.2)
    assert(not inv[9] and bags[4])
    recv("FORGE_MAP","B:0:4:1")
    for i=1,10 do _TickAll(0.1) end
    assert(not vp.batch and inv[9] == link(45111,-27) and bags[2] == link(45111) and not bags[4])
    sent("IPROG_ALL",1,"1:2")
    sent("IPROG_DO",0)
end

function cases.ap_native_transport_only_and_current_snapshot()
    setup()
    earned[0], inv[9] = 0, link(45111)
    assert(AP:StartValdrisBatch())
    inv[9], earned[-27] = link(45111,-27), 1
    recv("FORGE_MAP","E:9:1")
    SendServerMessage("ACMSG_IPROG_ALL","1:2")
    assert(vp.batch and not AP:StartValdrisBatch() and not AP:StartValdrisAutoUpgrade())
    inv[9], bags[3] = nil, link(45111,-27)
    recv("FORGE_MAP","B:0:3:2")
    recv("IPROG_ALL","1:0:")
    for i=1,10 do _TickAll(0.1) end
    assert(inv[9] == link(45111,-27) and not bags[3] and not vp.batch)
    sent("IPROG_ALL",1)
end

function cases.ap_native_new_213_head_and_weapon()
    setup()
    GetItemInfo = function(item)
        local id = AP.ExtractItemId(item)
        if id == 2101000 then return "Дымчатый головной покров",link(id),3,213,80,"Доспехи","Латы",1,"INVTYPE_HEAD" end
        if id == 2101008 then return "Топор-громокол",link(id),3,213,80,"Оружие","Топоры",1,"INVTYPE_2HWEAPON" end
        return "Пыль",link(id),1,1,1,"","",1,""
    end
    earned[-27], earned[0] = 0, 0
    inv[1], inv[16] = link(2101000,-27), link(2101008)
    bags[1], bags[2], bags[3] = link(70017),link(70018),link(70019)
    recv("FORGE_MAP","")
    PrimeHelperCfg = {eqOnly=true,qi=2}
    assert(AP:StartValdrisBatch())
    nativeButton()()
    inv[1], inv[16], bags[1] = nil, nil, nil
    bags[4], bags[5] = link(2101008),link(2101000,-27)
    recv("FORGE_MAP","B:0:4:1;B:0:5:1")
    recv("IPROG_ALL","2:0:")
    for i=1,15 do _TickAll(0.1) end
    assert(not vp.batch and inv[1] == link(2101000,-27) and inv[16] == link(2101008))
    assert(not bags[1] and not bags[4] and not bags[5] and not cursor)
    sent("IPROG_ALL",1,"1:3")
    sent("IPROG_DO",0)
    -- A newly equipped off-hand must survive a delayed two-handed return.
    earned[0] = 1
    recv("FORGE_MAP","E:1:1;E:16:1")
    SendServerMessage("ACMSG_IPROG_ALL","1:3")
    inv[17], bags[4], inv[16] = link(2101007), inv[16], nil
    recv("FORGE_MAP","B:0:4:2")
    recv("IPROG_ALL","1:0:")
    for i=1,15 do _TickAll(0.1) end
    assert(not vp.batch and not inv[16] and inv[17] == link(2101007) and bags[4] == link(2101008))
end

function cases.ap_native_stop_pending_autoopen()
    setup()
    AP:SetSetting("valdrisAutoOpen",true)
    earned[0], inv[9] = 0, link(45111)
    recv("IPROG_OPEN","1")
    _TickAll(0.08)
    nativeButton()()
    recv("IPROG_ALL","0:0:")
    for i=1,35 do _TickAll(0.1) end
    assert(not vp.running and not vp.batch and inv[9] and not next(bags))
    sent("IPROG_ALL",1)
    sent("IPROG_QUERY",0)
    sent("IPROG_DO",0)
end

function cases.ap_native_declined_click_not_an_order()
    setup()
    earned[0], inv[9] = 0, link(45111)
    nativeButton()
    ItemProgressAllGo:GetScript("PreClick")(ItemProgressAllGo)
    ItemProgressAllGo:GetScript("PostClick")(ItemProgressAllGo)
    inv[9], bags[4] = nil, link(45111)
    recv("IPROG_ALL","1:0:")
    for i=1,15 do _TickAll(0.1) end
    assert(not vp.batch and not inv[9] and bags[4] and not cursor)
    sent("IPROG_ALL",0)
end

function cases.ap_native_ambiguous_or_interrupted()
    setup()
    earned[0] = 0
    local lk = link(45111)
    for _, mode in ipairs({"prior","duplicate","other","replaced","recent_swap","combat","unknown","declined","moved","occupied"}) do
        bags, inv = {}, {[9]=lk}
        if mode == "prior" then bags[1] = lk end
        if mode == "occupied" then bags[4] = link(2100078) end
        recv("FORGE_MAP","")
        SendServerMessage("ACMSG_IPROG_ALL", mode == "unknown" and "1:6" or "1:2")
        inv[9], bags[4] = nil, lk
        if mode == "prior" then bags[1] = nil end
        if mode == "duplicate" then bags[1] = lk end
        if mode == "other" then inv[9] = link(45111,-98) end
        if mode == "moved" then inv[8] = lk end
        if mode == "recent_swap" then ss.ibEq.lastSwapAt=GetTime()-0.15 end
        if mode == "replaced" or mode == "recent_swap" then
            inv[9] = link(2100078)
            _FireEvent("PLAYER_EQUIPMENT_CHANGED",9,true)
            inv[9] = nil
        end
        _IN_COMBAT = mode == "combat"
        recv("FORGE_MAP","B:0:4:1")
        recv("IPROG_ALL",mode == "declined" and "0:1:error" or "1:0:")
        for i=1,40 do _TickAll(0.1) end
        _IN_COMBAT = false
        assert(not vp.batch and not cursor and bags[4] == lk and inv[9] ~= lk,mode)
    end
    sent("IPROG_DO",0)
end

function cases.ap_native_unrelated_success_never_reverses_manual_removal()
    setup()
    for _, mode in ipairs({"unabsorbed","absent","wrong","unchanged","no_initial","stale","blacklist"}) do
        earned[0], earned[-27] = mode == "unabsorbed" and -1 or 1, 0
        bags, inv = {[1] = link(2100078,-27)}, {[9] = link(45111)}
        AP.autoSwap.blacklist = mode == "blacklist" and {["45111:-1"]=true} or {}
        if mode == "no_initial" then
            inv[9] = nil
            recv("FORGE_MAP","")
            inv[9] = link(45111)
        else
            recv("FORGE_MAP", mode == "unchanged" and "E:9:1" or "B:0:4:1")
        end
        SendServerMessage("ACMSG_IPROG_ALL","0:2")
        inv[9], bags[4] = nil, link(45111)
        _FireEvent("PLAYER_EQUIPMENT_CHANGED",9,false)
        recv("IPROG_ALL","1:0:")
        if mode ~= "stale" then
            local result = mode == "absent" and "" or mode == "wrong" and ";B:0:4:2" or ";B:0:4:1"
            recv("FORGE_MAP","B:0:1:1" .. result)
        end
        for i=1,40 do _TickAll(0.1) end
        assert(not vp.batch and not inv[9] and bags[4] and not cursor,mode)
    end
    sent("IPROG_DO",0)
    sent("IPROG_QUERY",0)
end

function cases.ap_batch_no_space_or_unknown_link()
    setup()
    earned[0], inv[9] = 0, link(45111)
    PrimeHelperCfg = {eqOnly=true}
    for i=1,5 do bags[i] = link(2100078) end
    assert(not AP:StartValdrisBatch())
    bags[1] = nil
    assert(AP:StartValdrisBatch())
    bags[2] = "item:45111"
    assert(not AP:StartValdrisBatch())
    sent("IPROG_ALL",0)
end

function cases.ap_batch_skip_fully_absorbed_variant()
    setup()
    PrimeHelperCfg = {eqOnly=true}
    earned[0], inv[9] = 0, link(45111)
    earned[-27], inv[10] = 3, link(2100027,-27)
    assert(AP:StartValdrisBatch()) -- FULLY_ABSORBED cannot spend dust
    AP:SetSetting("valdrisMaxTier", 1)
    assert(AP:StartValdrisBatch())
    earned[-27] = 1
    assert(not AP:StartValdrisBatch()) -- target reached, server could still charge
    earned[-27], earned[0] = 3, 3
    assert(not AP:StartValdrisBatch()) -- no candidates remain
    sent("IPROG_ALL",0)
end

function cases.ap_native_same_click_two_observers()
    setup()
    PrimeHelperCfg = {eqOnly=true}
    earned[0], inv[6] = 1, link(24109)
    recv("FORGE_MAP","E:6:1")
    local press = nativeButton(function()
        -- Stock SendServerMessage and its inner whisper can both be observed.
        AP._observeSync("ACMSG_IPROG_ALL", GetTime(), "1:2", true)
    end)
    press()
    assert(vp.batch and vp.batch.worn and #vp.batch.worn == 1)
    inv[6], bags[5] = nil, link(24109)
    recv("IPROG_ALL","1:9:unabsorbed")
    recv("FORGE_MAP","B:0:5:2")
    for i=1,10 do _TickAll(0.1) end
    assert(not vp.batch and inv[6] == link(24109) and not bags[5])
    sent("IPROG_ALL", 1)
    sent("IPROG_DO", 0)
end

function cases.ap_native_separate_orders_remain_ambiguous()
    setup()
    earned[0], inv[9] = 0, link(45111)
    recv("FORGE_MAP","")
    nativeButton()()
    SendServerMessage("ACMSG_IPROG_ALL","0:2")
    inv[9], bags[2] = nil, link(45111)
    recv("FORGE_MAP","B:0:2:1")
    recv("IPROG_ALL","1:0:")
    for i=1,10 do _TickAll(0.1) end
    assert(not vp.batch and not inv[9] and bags[2] and not cursor)
    sent("IPROG_ALL", 2)
end

function cases.ap_batch_limits()
    setup()
    earned[0], inv[9] = 1, link(45111)
    PrimeHelperCfg = {eqOnly = false, qi = 1}
    assert(not AP:StartValdrisBatch()) -- may get forged again during bag pass
    AP:SetSetting("valdrisMaxTier", 1)
    earned[-97], inv[10] = 0, link(2100027, -97)
    assert(not AP:StartValdrisBatch()) -- capped item must not get a second paid step
    AP:SetSetting("valdrisMaxTier", 3)
    inv[10] = nil
    PrimeHelperCfg.eqOnly = true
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
