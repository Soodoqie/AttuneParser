-- Suite 42. A fresh Lua state and real addon load order for every scenario.
local AP, TP = AttuneParser, TalorianTP
local cases = {}

function geterrorhandler() return error end

local function ticks(n, dt)
    for i = 1, n do _TickAll(dt or 0.1) end
end

function cases.ap_cancel_in_same_frame()
    local calls = 0
    AP.After(0, function() AP.Cancel("second") end)
    AP.After(0.01, function() calls = calls + 1 end, "second")
    ticks(1)
    assert(calls == 0)
end

function cases.ap_replace_in_same_frame()
    local log = ""
    AP.After(0, function()
        AP.After(0, function() log = log .. "new" end, "pending")
    end)
    AP.After(0.01, function() log = log .. "old" end, "pending")
    ticks(1)
    assert(log == "")
    ticks(1)
    assert(log == "new")
end

function cases.ap_deadline_then_registration_order()
    local log = ""
    for i = 1, 8 do
        AP.After(i == 3 and 0 or 0.1, function() log = log .. i end)
    end
    ticks(1, 1)
    assert(log == "31245678", log)
end

local function deferRead(fn)
    _IN_COMBAT = true
    AP.AfterServerRead(0, fn, "read")
    ticks(1)
end

local function resumeReads()
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(2)
end

function cases.ap_cancel_in_combat()
    local calls = 0
    deferRead(function() calls = calls + 1 end)
    AP.Cancel("read")
    resumeReads()
    assert(calls == 0)
end

function cases.ap_replace_deferred_with_regular_timer()
    local log = ""
    deferRead(function() log = log .. "old" end)
    AP.After(0.5, function() log = log .. "new" end, "read")
    resumeReads()
    ticks(5)
    assert(log == "new", log)
end

function cases.ap_reenter_combat_before_replay()
    local calls = 0
    deferRead(function() calls = calls + 1 end)
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    _IN_COMBAT = true
    ticks(2)
    assert(calls == 0)
    resumeReads()
    resumeReads()
    assert(calls == 1)
end

function cases.ap_callback_identity_and_snapshot()
    local log = ""
    local function third() log = log .. "3" end
    local function first()
        log = log .. "1"
        AP:UnregisterCallback("test", first)
        AP:RegisterCallback("test", third)
    end
    local function second() log = log .. "2" end
    AP:RegisterCallback("test", first)
    AP:RegisterCallback("test", second)
    AP:RegisterCallback("test", second)
    AP:Fire("test")
    assert(log == "12", log)
    AP:Fire("test")
    assert(log == "1223", log)
end

function cases.ap_rearm_and_error_isolation()
    local calls, errors = 0, 0
    function geterrorhandler() return function() errors = errors + 1 end end
    local function step()
        calls = calls + 1
        if calls < 3 then AP.After(0, step, "loop") end
    end
    AP.After(0, function() error("expected error") end)
    AP.After(0, step, "loop")
    ticks(1)
    assert(calls == 1 and errors == 1)
    ticks(4)
    assert(calls == 3 and errors == 1)
end

function cases.ap_continuous_auras()
    local calls = 0
    function AP:GetActiveDailyGift() calls = calls + 1; return {} end
    _FireEvent("UNIT_AURA", "target")
    ticks(5)
    assert(calls == 0)
    for i = 1, 60 do
        _FireEvent("UNIT_AURA", "player")
        ticks(1, 1 / 60)
    end
    assert(calls >= 2 and calls <= 4, calls)
end

function cases.ap_auction_refresh_burst()
    AuctionFrame = CreateFrame("Frame")
    local calls = 0
    function AP:RefreshAuctionHelper() calls = calls + 1 end
    _FireEvent("AUCTION_HOUSE_SHOW")
    for i = 1, 10 do
        _FireEvent("PLAYER_MONEY")
        _FireEvent("BAG_UPDATE")
        AP:Fire("AUCTION_ENGINE_UPDATED")
        AP:Fire("FORGE_UPDATED")
    end
    ticks(5)
    assert(calls == 1, calls)
    AP:Fire("AUCTION_ENGINE_UPDATED")
    AuctionFrame:Hide()
    _FireEvent("AUCTION_HOUSE_CLOSED")
    calls = 0
    ticks(5)
    assert(calls == 0, calls)
end

function cases.ap_ej_hidden_and_badges_only()
    EncounterJournal = CreateFrame("Frame")
    local button = CreateFrame("Button")
    button._apBadge = CreateFrame("Frame")
    EncounterJournal.encounter = { info = { lootScroll = { buttons = { button } } } }
    AP:SetSetting("showEJOverlay", false)
    AP:SetSetting("showEJBadges", false)
    _FireEvent("ADDON_LOADED", "Blizzard_EncounterJournal")
    ticks(3)
    assert(not button._apBadge:IsShown())
    local settings, contexts = 0, 0
    local original = AP.GetSetting
    function AP:GetSetting(k)
        if k == "showEJOverlay" or k == "showEJBadges" then settings = settings + 1 end
        return original(self, k)
    end
    function AP:GetCurrentEJContext() contexts = contexts + 1; return {} end
    ticks(60, 1 / 60)
    assert(settings == 0 and contexts == 0, settings)
    AP:SetSetting("showEJBadges", true)
    ticks(10)
    assert(settings > 0 and contexts == 0)
    EncounterJournal:Hide()
    settings = 0
    ticks(10)
    assert(settings == 0)
end

function cases.ap_ej_docking_at_large_ui_scale()
    local ej = CreateFrame("Frame", "EncounterJournal", UIParent)
    ej:SetSize(800, 496)
    ej:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 15, -114)
    function ej:IsProtected() return true end
    local function scaled(frame)
        function frame:GetScale() return self.scale or 1 end
        function frame:SetScale(s)
            assert(self ~= ej or not InCombatLockdown())
            self.scale = s
        end
        frame.GetEffectiveScale = frame.GetScale
    end
    scaled(ej)
    local oldSlots, oldLayout = GetUIPanel, UpdateUIPanelPositions
    local slots = { doublewide = ej }
    function GetUIPanel(slot) return slots[slot] end
    function UpdateUIPanelPositions() end
    function ej:GetLeft() return 15 end
    function ej:GetRight() return 815 end
    function ej:GetTop() return 739 end
    UIParent:SetSize(2039, 853)
    function AP:GetCurrentEJContext() return {} end
    _FireEvent("ADDON_LOADED", "Blizzard_EncounterJournal")
    ej:Show()
    ticks(3)
    local side = assert(AttuneParserEJOverlay)
    scaled(side)
    local function fits()
        assert(side:IsShown())
        local point, parent, rel, gap = side:GetPoint()
        assert(point == "TOPLEFT" and parent == ej and rel == "TOPRIGHT" and gap > 0)
        local right = 815 * ej:GetScale() + (gap + 318) * side:GetScale()
        assert(right <= UIParent:GetWidth() + .01, right)
        assert(610 * ej:GetScale() <= UIParent:GetHeight() + .01)
    end
    fits()
    -- Crazy Fun: the journal and talents can both stay open on a wide display.
    local talents = CreateFrame("Frame", nil, UIParent)
    scaled(talents)
    talents:SetScale(.8)
    function talents:GetLeft() return 863 / .8 end
    function talents:GetRight() return 1509 / .8 end
    local function besideTalents()
        local point, parent, rel, x, y = side:GetPoint()
        assert(side:IsShown() and point == "TOPLEFT" and parent == UIParent and rel == "TOPLEFT")
        assert(math.abs(x - 1513) < .01 and y == -114, "overlay covers talents")
        assert(x + side:GetWidth() <= UIParent:GetWidth())
    end
    slots.right = talents
    talents:Show()
    UpdateUIPanelPositions()
    ticks(2)
    besideTalents()
    ej:Hide()
    ej:Show()
    ticks(3)
    besideTalents()
    local oldMeter = PrimeSkada
    local meter = CreateFrame("Frame", nil, UIParent)
    meter:SetSize(240, 200)
    function meter:GetLeft() return 1794 end
    function meter:GetRight() return 2034 end
    function meter:GetTop() return 358 end
    function meter:IsVisible() return self:IsShown() end
    PrimeSkada = { GetWindows = function() return { { bargroup = meter } } end }
    _IN_COMBAT = true
    meter:Show()
    _FireEvent("PLAYER_REGEN_DISABLED")
    ticks(2)
    local _, _, _, x, y = side:GetPoint()
    local z = side:GetScale()
    assert(side:IsShown() and z < 1 and z >= .8)
    assert(math.abs(x * z - 1513) < .01 and math.abs(y * z + 114) < .01)
    assert((x + side:GetWidth()) * z <= meter:GetLeft() - 3.99)
    local oldDebuff = DebuffButton1
    local aura = CreateFrame("Frame", nil, UIParent)
    function aura:GetLeft() return 1730 end
    function aura:GetRight() return 1760 end
    function aura:GetTop() return 740 end
    function aura:GetBottom() return 710 end
    DebuffButton1 = aura
    aura:Show()
    _FireEvent("UNIT_AURA", "player")
    ticks(5)
    local _, _, _, _, lowY = side:GetPoint()
    assert(math.abs(853 + lowY * side:GetScale() - 706) < .01, "debuff under header")
    aura:Hide()
    _FireEvent("UNIT_AURA", "player")
    ticks(5)
    local _, _, _, _, backY = side:GetPoint()
    assert(math.abs(backY * z + 114) < .01, "stale offset after debuff expired")
    -- The header clears the icon but the bottom now reaches a lower meter.
    function meter:GetTop() return 245 end
    UpdateUIPanelPositions()
    ticks(2)
    besideTalents()
    assert(side:GetScale() == 1)
    aura:Show()
    _FireEvent("UNIT_AURA", "player")
    ticks(5)
    local _, _, _, offset, lowered = side:GetPoint()
    z = side:GetScale()
    assert(side:IsShown() and math.abs(853 + lowered * z - 706) < .01)
    assert((offset + side:GetWidth()) * z <= meter:GetLeft() - 3.99
        or 706 - side:GetHeight() * z >= meter:GetTop() + 3.99, "shifted panel overlaps meter")
    function meter:GetLeft() return 1710 end
    function meter:GetTop() return 335 end
    UpdateUIPanelPositions()
    ticks(2)
    assert(not side:IsShown(), "no readable slot below debuff and above meter")
    aura:Hide()
    _FireEvent("UNIT_AURA", "target")
    ticks(5)
    assert(not side:IsShown(), "unrelated unit moved the journal")
    _FireEvent("UNIT_AURA", "player")
    ticks(5)
    assert(side:IsShown() and side:GetScale() >= .8, "no recovery after debuff expired")
    DebuffButton1 = oldDebuff
    meter:Hide()
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(2)
    besideTalents()
    assert(side:GetScale() == 1)
    PrimeSkada = oldMeter
    UIParent:SetSize(1660, 853)
    _FireEvent("DISPLAY_SIZE_CHANGED")
    ticks(2)
    assert(not side:IsShown(), "no room for the attached overlay")
    talents:Hide()
    UpdateUIPanelPositions()
    ticks(2)
    fits()
    talents:Show()
    UpdateUIPanelPositions()
    ej:Hide()
    ticks(3)
    assert(not side:IsShown(), "stale layout reopened the overlay")
    slots.right = nil
    ej:Show()
    ticks(3)
    fits()
    GetUIPanel, UpdateUIPanelPositions = oldSlots, oldLayout
    _IN_COMBAT = true
    UIParent:SetSize(890, 668)
    _FireEvent("UI_SCALE_CHANGED")
    ticks(2)
    assert(not side:IsShown() and ej:GetScale() == 1)
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(2)
    fits()
    assert(ej:GetScale() < 1 and ej:GetScale() == side:GetScale())
    local size = ej:GetScale()
    local stops = 0
    function side:StopMovingOrSizing() stops = stops + 1 end
    for i = 1, 2 do
        side._scripts.OnDragStart(side)
        ej:Hide()
        if i == 2 then side._scripts.OnDragStop(side) end
        assert(stops == i and not side._dragging and not side:IsShown(), "drag survived journal close")
        assert(AP:GetSetting("ejDocked") ~= false, "late mouse release detached hidden panel")
        ej:Show()
        ticks(3)
        fits()
    end
    AP:SetSetting("ejOverlaySide", "LEFT")
    fits()
    for i=1,4 do _FireEvent("DISPLAY_SIZE_CHANGED"); ticks(1) end
    assert(ej:GetScale() == size, "layout must not compound scaling")
    _IN_COMBAT = true
    ej:Hide()
    assert(ej:GetScale() == size)
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(2)
    assert(ej:GetScale() == 1)
    ej:Show()
    ticks(3)
    fits()
    UIParent:SetSize(2039, 853)
    _FireEvent("DISPLAY_SIZE_CHANGED")
    ticks(2)
    assert(ej:GetScale() == 1 and side:GetScale() == 1)
    ej:SetScale(.9)
    UIParent:SetSize(890, 668)
    _FireEvent("UI_SCALE_CHANGED")
    ticks(2)
    fits()
    AP:SetSetting("showEJOverlay", false)
    assert(ej:GetScale() == .9 and not side:IsShown())
end

function cases.ap_zone_queue_busy()
    local visits, busy = 0, true
    function AP.IsValdrisBusy() visits = visits + 1; return busy end
    AP:QueueServerRequest("ACMSG_IB_WORN")
    ticks(120, 1 / 60)
    assert(visits > 0 and visits <= 16, visits)
    assert(#_SENT_SRV == 0 and #_SENT_ADDON == 0)
    busy = false
    ticks(10)
    assert(#_SENT_SRV + #_SENT_ADDON == 1)
end

function cases.ap_itembank_resumes_after_loading_screen()
    local calls = 0
    local get = AP.GetSetting
    function AP:GetSetting(k)
        if k == "ibAutoPut" then return true end
        return get(self, k)
    end
    function AP:RunItemBankAutoPut() calls = calls + 1 end
    AP:ScheduleItemBankAutoPut(15)
    ticks(1)
    _TIME = _TIME + 20
    _FireEvent("PLAYER_ENTERING_WORLD")
    ticks(35)
    assert(calls == 1, calls)
end

function cases.ap_itembank_due_events_keep_deadline()
    local equip, put = 0, 0
    AP:SetSetting("ibAutoEquip", true)
    AP:SetSetting("ibAutoPut", true)
    function AP:RunItemBankAutoEquip() equip = equip + 1 end
    function AP:RunItemBankAutoPut() put = put + 1 end
    AP:ScheduleItemBankAutoEquip(0.1)
    AP:ScheduleItemBankAutoPut(0.1)
    _TIME = _TIME + 0.12
    AP:ScheduleItemBankAutoEquip(1.0)
    AP:ScheduleItemBankAutoPut(1.0)
    ticks(1)
    assert(equip == 1 and put == 1)
end

function cases.ap_itembank_independent_deadlines()
    local log = ""
    local get = AP.GetSetting
    function AP:GetSetting(k)
        if k == "ibAutoEquip" or k == "ibAutoPut" then return true end
        return get(self, k)
    end
    function AP:RunItemBankAutoEquip()
        log = log .. "E"
        if log == "E" then self:ScheduleItemBankAutoEquip(0.5) end
    end
    function AP:RunItemBankAutoPut() log = log .. "P" end
    AP:ScheduleItemBankAutoEquip(0.12)
    AP:ScheduleItemBankAutoPut(0.35)
    AP:ScheduleItemBankAutoEquip(1.0)
    ticks(2)
    assert(log == "E", log)
    ticks(3)
    assert(log == "EP", log)
    ticks(5)
    assert(log == "EPE", log)
end

function cases.ap_morkel_pause_and_resume()
    local log, updates, inside, probes = "", 0, false, 0
    function AP:GetMorKelSetsProgress()
        return { groups = { { items = { { eid = 1 }, { eid = 2 }, { eid = 1 } } } } }
    end
    function AP:WarmItemStatsFromCache(id) log = log .. id; return true end
    function AP:IsStoreCacheBusy() return false end
    GetItemInfo = function() return "cached" end
    IsInInstance = function() probes = probes + 1; return inside end
    AP:RegisterCallback("SERVER_SYNC_UPDATED", function(_, kind)
        if kind == "MORKEL_WARM" then updates = updates + 1 end
    end)
    assert(AP:WarmMorKelSetsCache() == 2)
    ticks(1)
    assert(log == "1" and AP:WarmMorKelSetsCache() == 1)
    inside, probes = true, 0
    ticks(30)
    assert(probes == 1 and log == "1")
    inside, _IN_COMBAT = false, true
    _FireEvent("PLAYER_ENTERING_WORLD")
    ticks(3)
    assert(log == "1")
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(8)
    assert(log == "12" and updates == 1, log .. "/" .. updates)
end

function cases.ap_morkel_bounded_retries()
    local tries = 0
    function AP:GetMorKelSetsProgress()
        return { groups = { { items = { { eid = 3 } } } } }
    end
    AP.serverSync._ibWarmCache = function() tries = tries + 1 end
    function AP:IsStoreCacheBusy() return false end
    GetItemInfo = function() return nil end
    assert(AP:WarmMorKelSetsCache() == 1)
    ticks(80)
    assert(tries == 4, tries)
end

function cases.ap_boss_cooldown_stops()
    local calls = 0
    function AP:GetWorldBossList()
        calls = calls + 1
        return { { entry = 1, ready = calls >= 2 } }
    end
    local box = AP.BuildServerSyncTab(UIParent)
    calls = 0
    box.RefreshData()
    ticks(4, 0.25)
    assert(calls == 2, calls)
    ticks(12, 0.25)
    assert(calls == 2 and not box:GetScript("OnUpdate"))
end

function cases.ap_background_scan_sleeps_and_cancels()
    local inside, probes = true, 0
    IsInInstance = function() probes = probes + 1; return inside end
    function AP:IsStoreCacheBusy() return false end
    assert(AP:StartBackgroundScan() > 0)
    ticks(25)
    assert(probes == 1, probes)
    AP:StopBackgroundScan()
    inside = false
    _FireEvent("PLAYER_ENTERING_WORLD")
    ticks(5)
    local running, done = AP:GetScanProgress()
    assert(not running and done == 0)
    assert(AP:StartBackgroundScan() > 0)
    ticks(5)
    running, done = AP:GetScanProgress()
    assert(running and done > 0)
end

function cases.ap_regen_unit_flag_lags_one_frame()
    local warmed, lag = 0, true
    function AP:GetMorKelSetsProgress()
        return { groups = { { items = { { eid = 1 } } } } }
    end
    function AP:WarmItemStatsFromCache() warmed = warmed + 1 end
    function AP:IsStoreCacheBusy() return false end
    GetItemInfo = function() return "cached" end
    assert(AP:WarmMorKelSetsCache() == 1)
    _IN_COMBAT = true
    ticks(3)
    _IN_COMBAT = false
    UnitAffectingCombat = function() return lag end
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(2)
    assert(warmed == 0)
    lag = false
    ticks(4)
    assert(warmed == 1)
end

if not TP then return cases end

TalorianTP_DB.enabled = true

local function retinueReads()
    local n = 0
    for _, list in ipairs({_SENT_SRV, _SENT_ADDON}) do
        for _, packet in ipairs(list) do
            if packet.prefix == "ACMSG_PRIMERET" and packet.body == "get" then n = n + 1 end
        end
    end
    return n
end

function cases.tp_companion_burst()
    local calls = 0
    AP:RegisterCallback("TALORIAN_BRIDGE_UPDATED", function() calls = calls + 1 end)
    for i = 1, 15 do
        _FireEvent("COMPANION_UPDATE")
        _FireEvent("COMPANION_LEARNED")
        _FireEvent("UNIT_PET", "player")
    end
    ticks(12)
    assert(calls == 1 and retinueReads() == 1, calls)
end

function cases.tp_mount_cadence_while_waiting()
    local calls = 0
    IsMounted = function() calls = calls + 1; return false end
    TP.ScheduleRetinueSync(2.5)
    ticks(120, 1 / 60)
    assert(calls >= 6 and calls <= 8, calls)
    ticks(10)
    assert(retinueReads() == 1)
end

function cases.tp_dismount()
    local mounted = true
    IsMounted = function() return mounted end
    ticks(3)
    mounted = false
    ticks(15)
    assert(retinueReads() == 1)
end

function cases.tp_dismount_coincides_with_retinue_send()
    local mounted = true
    IsMounted = function() return mounted end
    ticks(3)
    _FireEvent("COMPANION_UPDATE")
    ticks(4)
    mounted = false
    _FireEvent("COMPANION_UPDATE")
    ticks(35)
    assert(retinueReads() == 1, retinueReads())
end

function cases.tp_disable_before_send()
    TP.ScheduleRetinueSync(0.55)
    TP:ToggleEnabled()
    _FireEvent("ZONE_CHANGED_NEW_AREA")
    ticks(40)
    assert(retinueReads() == 0)
    assert(not TalorianEventFrame:IsShown())
    TP:ToggleEnabled()
    assert(TalorianEventFrame:IsShown())
end

function cases.tp_disabled_manual_retinue_read()
    TP:ToggleEnabled()
    TP.ScheduleRetinueSync(0.55, nil, nil, true)
    ticks(10)
    assert(retinueReads() == 1 and not TalorianEventFrame:IsShown())
end

function cases.tp_repeated_schedule_preserves_native_read()
    TP.ScheduleRetinueSync(0.65)
    AP.SendServerWhisp("ACMSG_PRIMERET", "get")
    TP.ScheduleRetinueSync(0.55)
    ticks(30)
    assert(retinueReads() == 1, retinueReads())
end

function cases.tp_no_popup_polling()
    -- A confirmation belonging to another interaction must stay untouched,
    -- even when a stale pre-upgrade deadline is present.
    StaticPopup1 = {which = "GOSSIP_CONFIRM", IsVisible = function() return true end}
    StaticPopup1Text = {GetText = function() return "Переместить вещь?" end}
    StaticPopup1Button1 = {IsVisible = function() return true end, Click = function() error("foreign popup") end}
    for _, offset in ipairs({-0.1, 2.5}) do
        TP._tpConfirmUntil = GetTime() + offset
        _FireEvent("GOSSIP_CONFIRM")
        ticks(30)
    end
    assert(not TalorianEventFrame._events.GOSSIP_CONFIRM)
end

function cases.tp_state_sync_busy()
    local visits, busy = 0, true
    function AP.IsValdrisBusy() visits = visits + 1; return busy end
    TP.serverCtrl.ret.loaded = true
    TP.serverCtrl:RequestAllStates(false)
    ticks(120, 1 / 60)
    assert(visits > 0 and visits <= 21, visits)
    assert(#_SENT_SRV + #_SENT_ADDON == 0)
    busy = false
    ticks(50)
    assert(#_SENT_SRV + #_SENT_ADDON > 0)
end

function cases.tp_single_instance_refresh()
    _FireEvent("ADDON_LOADED", "TalorianTP")
    TP:OpenUI(1)
    local calls = 0
    function TalorianMainFrame:RefreshButtons() calls = calls + 1 end
    _FireEvent("UPDATE_INSTANCE_INFO")
    ticks(3)
    assert(calls == 1, calls)
end

function cases.tp_clear_pending_search()
    TalorianTP_ToggleAnalysisWindow()
    local f = TalorianAnalysisFrame
    local edit = f.searchEdit
    edit:SetText("test")
    edit._scripts.OnTextChanged(edit, true)
    f.clearSearchBtn._scripts.OnClick()
    f.itemScroll.offset = 15
    ticks(3)
    assert(f.itemScroll.offset == 15, f.itemScroll.offset)
end

function cases.tp_top_refresh_is_scoped()
    _FireEvent("ADDON_LOADED", "TalorianTP")
    TP:OpenUI(1)
    TalorianTP_ToggleAnalysisWindow()
    TalorianTP_ToggleTopWindow()
    ticks(6)
    local buttons, analysis, top = 0, 0, 0
    function TalorianMainFrame:RefreshButtons() buttons = buttons + 1 end
    function TalorianTP_RefreshAnalysisLive() analysis = analysis + 1 end
    function TalorianTP_RefreshTopLive() top = top + 1 end
    AP:Fire("MILESTONES_UPDATED")
    ticks(3)
    assert(buttons == 0 and analysis == 0 and top == 1)
    AP:Fire("ATTUNE_UPDATED")
    AP:Fire("MILESTONES_UPDATED")
    ticks(3)
    assert(buttons == 1 and analysis == 1 and top == 2)
end

function cases.tp_search_resets_both_lists_once()
    TalorianTP_ToggleAnalysisWindow()
    ticks(8)
    local f = TalorianAnalysisFrame
    local resets = 0
    FauxScrollFrame_SetOffset = function(scroll)
        if scroll == f.zoneScroll or scroll == f.itemScroll then resets = resets + 1 end
    end
    f.searchEdit:SetText("test")
    f.searchEdit._scripts.OnTextChanged(f.searchEdit, true)
    ticks(3)
    assert(resets == 2, resets)
end

return cases
