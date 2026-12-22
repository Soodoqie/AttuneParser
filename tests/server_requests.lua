-- Suite 41. Only the test harness provides _TickAll, _FireEvent and the two
-- in-memory transports. This file is deliberately outside the addon TOC.
local AP, TP = AttuneParser, TalorianTP
local cases = {}

function geterrorhandler() return error end

local function ticks(n)
    for i = 1, n do _TickAll(0.1) end
end

local function expect(prefix, count, body)
    local n = 0
    for _, list in ipairs({_SENT_SRV, _SENT_ADDON}) do
        for _, packet in ipairs(list) do
            if packet.prefix == prefix and (not body or packet.body == body) then n = n + 1 end
        end
    end
    assert(n == count, prefix .. " expected " .. count .. ", got " .. n)
end

function cases.ap_milestones_first_open()
    AP:OpenMilestonesFrame("all")
    assert(AttuneParserMilestonesFrame:IsShown())
    ticks(50)
    expect("ACMSG_ATM_LIST", 1)
    expect("ACMSG_ATZ_LIST", 1)
end

function cases.ap_milestones_manual()
    AP:OpenUI("top")
    AP.serverMilestones.loaded, AP.serverAtz.loaded = true, true
    local btn = AttuneParserFrame.claimBtn
    for i = 1, 10 do btn._scripts.OnClick(btn, "RightButton") end
    ticks(35)
    expect("ACMSG_ATM_LIST", 1)
    expect("ACMSG_ATZ_LIST", 1)
    ticks(30)
    btn._scripts.OnClick(btn, "RightButton")
    ticks(30)
    expect("ACMSG_ATM_LIST", 2)
    expect("ACMSG_ATZ_LIST", 2)
end

function cases.ap_summary_partial_refresh()
    AP:OpenUI("top")
    ticks(20)
    AP.serverMilestones.loaded = true
    AttuneParserFrame:Hide()
    AP:OpenUI("summary")
    ticks(30)
    expect("ACMSG_ATM_LIST", 0)
    expect("ACMSG_ATZ_LIST", 1)
end

function cases.ap_tab_changed()
    AP:OpenUI("server")
    AP:OpenUI("top")
    ticks(50)
    expect("ACMSG_WH_SYNC", 0)
    expect("ACMSG_WB_CD", 0)
    AP:OpenUI("server")
    ticks(50)
    expect("ACMSG_WH_SYNC", 1)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_native_request_while_queued()
    assert(AP:QueueServerRequest("ACMSG_ATZ_LIST", ""))
    assert(not AP:QueueServerRequest("ACMSG_ATZ_LIST"))
    AP.SendServerWhisp("ACMSG_ATZ_LIST", "")
    ticks(20)
    expect("ACMSG_ATZ_LIST", 1)
    assert(not AP:QueueServerRequest("ACMSG_ATZ_LIST"))
    ticks(12)
    assert(AP:QueueServerRequest("ACMSG_ATZ_LIST"))
    ticks(10)
    expect("ACMSG_ATZ_LIST", 2)
end

function cases.ap_read_ids_and_failed_send()
    local send = SendServerMessage
    SendServerMessage = function() return false end
    AP:RequestItemSources(98101)
    AP:RequestZoneSync(101)
    AP:RequestNpcSpawns(701)
    AP:WarmCreatureCache({701, 702})
    ticks(30)
    SendServerMessage = send
    AP:RequestItemSources(98101)
    AP:RequestZoneSync(101)
    AP:RequestNpcSpawns(701)
    AP:WarmCreatureCache({701, 702})
    for i = 1, 5 do
        AP:RequestItemSources(98101, true)
        AP:RequestZoneSync(102, true)
        AP:RequestNpcSpawns(701, true)
    end
    ticks(35)
    expect("ACMSG_ATC_ITEM", 1, "98101")
    expect("ACMSG_ATC_ZONE", 1, "101")
    expect("ACMSG_ATC_ZONE", 1, "102")
    expect("ACMSG_ATC_SPAWNS", 1, "701")
    expect("ACMSG_ATC_CACHE", 1, "701;702")
end

function cases.ap_storage_cooldown()
    local send = SendServerMessage
    SendServerMessage = function() return false end
    AP:RequestWhereItemsSync(false)
    AP:RequestWorldBossCD(false)
    ticks(15)
    SendServerMessage = send
    assert(AP:RequestWhereItemsSync(false))
    assert(AP:RequestWorldBossCD(false))
    ticks(50)
    assert(not AP:RequestWhereItemsSync(false))
    assert(not AP:RequestWorldBossCD(false))
    expect("ACMSG_WH_SYNC", 1)
    expect("ACMSG_WB_CD", 1)
    ticks(120)
    assert(AP:RequestWhereItemsSync(false))
    assert(AP:RequestWorldBossCD(false))
end

function cases.ap_refresh_spam()
    for i = 1, 10 do AP:RequestServerSync(true) end
    ticks(180)
    for _, op in ipairs({"ATC_SUMMARY", "ATC_ZONES", "ATM_LIST", "ATZ_LIST", "WB_CD", "WH_SYNC"}) do
        expect("ACMSG_" .. op, 1)
    end
end

function cases.ap_claim_rejections()
    AP:ClaimMilestone(31)
    AP:ClaimAtzReward(1, 81)
    for i = 1, 10 do
        _TickAll(1.9)
        local packet = _SENT_SRV[i]
        if not packet then break end
        if packet.prefix == "ACMSG_ATM_CLAIM" then
            _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATM_RESULT", "4\t31", "WHISPER", "TestHero")
        else
            _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATZ_RESULT", "4\t1\t81\t0", "WHISPER", "TestHero")
        end
    end
    expect("ACMSG_ATM_CLAIM", 2, "31")
    expect("ACMSG_ATZ_CLAIM", 2, "1:81")
    assert(AP:GetPendingClaimCount() == 0)
end

function cases.ap_claim_unrelated_reply()
    AP:ClaimMilestone(31)
    AP:ClaimMilestone(32)
    ticks(7)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATM_RESULT", "4\t99", "WHISPER", "TestHero")
    ticks(18)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATM_RESULT", "4\t31", "WHISPER", "TestHero")
    ticks(60)
    expect("ACMSG_ATM_CLAIM", 2)
end

function cases.ap_claim_in_flight()
    AP:ClaimMilestone(31)
    ticks(7)
    AP:ClaimMilestone(31)
    assert(AP:GetPendingClaimCount() == 0)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATM_RESULT", "0\t31", "WHISPER", "TestHero")
    ticks(40)
    expect("ACMSG_ATM_CLAIM", 1, "31")
end

function cases.ap_claim_late_success()
    AP:ClaimMilestone(31)
    AP:ClaimMilestone(32)
    ticks(7)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATM_RESULT", "4\t31", "WHISPER", "TestHero")
    assert(AP:GetPendingClaimCount() == 2)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_ATM_RESULT", "0\t31", "WHISPER", "TestHero")
    ticks(60)
    expect("ACMSG_ATM_CLAIM", 1, "31")
    expect("ACMSG_ATM_CLAIM", 1, "32")
end

function cases.ap_claim_weekly_cap()
    local z = AP.serverAtz
    z.loaded, z.on, z.week, z.cap = true, true, 0, 100
    z.byId = {{id = 1, stN = 1, frostN = 100}, {id = 2, stN = 1, frostN = 100}}
    AP:OpenUI("top")
    IsShiftKeyDown = function() return true end
    local b = AttuneParserFrame.claimBtn
    b._scripts.OnClick(b, "LeftButton")
    b._scripts.OnClick(b, "LeftButton")
    ticks(8)
    b._scripts.OnClick(b, "LeftButton")
    ticks(70)
    expect("ACMSG_ATZ_CLAIM", 1)
end

function cases.ap_tooltip_dwell()
    local tt = CreateFrame("GameTooltip")
    tt:Show()
    for i = 1, 10 do
        AP:AppendSourcesLines(tt, 98000 + i)
        _TickAll(0.05)
    end
    ticks(12)
    expect("ACMSG_ATC_ITEM", 1)
    expect("ACMSG_ATC_ITEM", 1, "98010")
    AP:AppendSourcesLines(tt, 98011)
    tt:Hide()
    ticks(15)
    expect("ACMSG_ATC_ITEM", 1)
end

local function startBid(beforeSend, listDelay)
    local eng = AP.aucEngine
    PrimeAuctionHouseFrame = CreateFrame("Frame", "TestAuctionFrame")
    PrimeAuctionHouseFrame:Show()
    PrimeAH = {frame = PrimeAuctionHouseFrame, serverOk = true, panels = {}}
    local it = {itemId = 98101, name = "Test", isNew = true, dedupKey = "98101",
        buyout = 500000, curPct = 0, doneTier = -1, lotTier = 0,
        gainNowPct = 20, gainNowStats = 20, coreStatsSum = 100}
    assert(AP:BuySingleAuctionCandidate(it))
    _TickAll(1)
    local sq = assert(eng.curSeq)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IT",
        sq .. "\t7001\t1\t0\t450000\t500000\t4\t0\t0\t0\t0", "WHISPER", "TestHero")
    if listDelay then ticks(listDelay) end
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_IE", sq .. "\t1", "WHISPER", "TestHero")
    if beforeSend then return eng end
    _TickAll(1)
    assert(eng.state == "BUY_WAIT_RESULT")
    return eng
end

function cases.ap_buy_timeout()
    local eng = startBid()
    _TickAll(6.1)
    assert(eng.state == "IDLE" and eng.boughtCount == 0)
    ticks(100)
    expect("ACMSG_AH_BID", 1)
    expect("ACMSG_AH_ITEMS", 1)
end

function cases.ap_buy_late_lot()
    local eng = startBid()
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t1\tOK\t7000\tbuyout", "WHISPER", "TestHero")
    assert(eng.state == "BUY_WAIT_RESULT" and eng.boughtCount == 0)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t1\tOK\t7001\tbuyout", "WHISPER", "TestHero")
    assert(eng.boughtCount == 1)
    expect("ACMSG_AH_BID", 1)
end

function cases.ap_buy_explicit_busy()
    local eng = startBid()
    for i = 1, 3 do
        assert(eng.state == "BUY_WAIT_RESULT")
        _FireEvent("CHAT_MSG_ADDON", "ASMSG_AH_R", "BID\t0\tСлишком часто. Подождите секунду.", "WHISPER", "TestHero")
        ticks(22)
    end
    expect("ACMSG_AH_BID", 3)
    assert(eng.boughtCount == 0 and eng.state == "IDLE")
end

local function fireReply(op, body)
    _FireEvent("CHAT_MSG_ADDON", "ASMSG_" .. op, body, "WHISPER", "TestHero")
end

local function clickButton(text, n)
    for _, f in ipairs(_FRAMES) do
        if type(f.label) == "table" and f.label:GetText() == text and f._scripts.OnClick then
            for i = 1, n do f._scripts.OnClick(f, "LeftButton") end
            return
        end
    end
    error("Button missing: " .. text)
end

local function exerciseFilters(sendOrder)
    AP.autoSwap.unlocked = true
    AP:OpenUI("server")
    ticks(60)
    _SENT_SRV, _SENT_ADDON = {}, {}
    local quests = 0
    QueryQuestsCompleted = function() quests = quests + 1 end
    clickButton("Обновить фильтры", 5)
    local replied = false
    for i = 1, 120 do
        ticks(1)
        for _, pkt in ipairs(_SENT_SRV) do
            if pkt.prefix == "ACMSG_AAMASK_REQ" and not replied then
                replied = true
                fireReply("AAMASK", "3")
                fireReply("AAQUAL", "60")
                if sendOrder then fireReply("AAORDER", "0") end
            end
        end
    end
    assert(replied and quests == 0)
    for _, op in ipairs({"ATTUNE_SYNC", "AS_REQ", "AAMASK_REQ", "AABOE_REQ"}) do
        expect("ACMSG_" .. op, 1)
    end
    expect("ACMSG_AAQUAL_REQ", 0)
    expect("ACMSG_AAORDER_REQ", sendOrder and 0 or 1)
    assert(#_SENT_SRV + #_SENT_ADDON == (sendOrder and 4 or 5))
end

function cases.ap_filters_bundled() exerciseFilters(true) end
function cases.ap_filters_partial() exerciseFilters(false) end

function cases.ap_filters_click_after_reply()
    AP:RequestFilterSync()
    ticks(19)
    expect("ACMSG_AAMASK_REQ", 1)
    fireReply("AAMASK", "3")
    fireReply("AAQUAL", "60")
    fireReply("AAORDER", "0")
    AP:RequestFilterSync()
    ticks(90)
    expect("ACMSG_AAQUAL_REQ", 0)
    expect("ACMSG_AAORDER_REQ", 0)
    expect("ACMSG_AABOE_REQ", 1)
end

function cases.ap_login_preserves_manual_refresh()
    AP.serverSync.wh.loaded = true
    _FireEvent("PLAYER_LOGIN")
    ticks(40)
    assert(AP:RequestServerSync(true))
    ticks(190)
    expect("ACMSG_WH_SYNC", 1)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_top_refresh()
    AP:OpenUI("top")
    ticks(60)
    _SENT_SRV, _SENT_ADDON = {}, {}
    local raids, quests = 0, 0
    RequestRaidInfo = function() raids = raids + 1 end
    QueryQuestsCompleted = function() quests = quests + 1 end
    clickButton("Обновить", 10)
    ticks(140)
    assert(raids == 1 and quests == 1)
    for _, op in ipairs({"ATC_SUMMARY", "ATC_ZONES", "FORGE_SYNC", "ATTUNE_STATS_REQUEST",
                         "ATTUNE_SYNC", "PETLOOT", "WH_SYNC"}) do
        expect("ACMSG_" .. op, 1)
    end
    for _, op in ipairs({"ATM_LIST", "ATZ_LIST", "WB_CD", "AS_REQ", "FORGE_GSYNC"}) do
        expect("ACMSG_" .. op, 0)
    end
    assert(AP:RequestServerSync(true))
    ticks(140)
    expect("ACMSG_ATM_LIST", 1)
    expect("ACMSG_AS_REQ", 1)
end

local function combatWindow()
    ticks(1)
    _IN_COMBAT = true
    _FireEvent("PLAYER_REGEN_DISABLED")
    ticks(40)
    expect("ACMSG_WH_SYNC", 0)
    expect("ACMSG_WB_CD", 0)
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(140)
end

function cases.ap_tab_after_combat()
    AP:OpenUI("server")
    combatWindow()
    for _, op in ipairs({"WH_SYNC", "WB_CD", "ATC_SUMMARY", "ATC_ZONES"}) do
        expect("ACMSG_" .. op, 1)
    end
end

function cases.ap_closed_during_combat()
    AP:OpenUI("server")
    AP.After(1.5, function() AttuneParserFrame:Hide() end)
    combatWindow()
    expect("ACMSG_ATC_ZONES", 0)
    expect("ACMSG_WH_SYNC", 0)
    expect("ACMSG_WB_CD", 0)
end

function cases.ap_manual_after_combat()
    assert(AP:RequestServerSync(true))
    combatWindow()
    expect("ACMSG_WH_SYNC", 1)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_login_quest_overlap()
    local queries = 0
    QueryQuestsCompleted = function() queries = queries + 1 end
    _FireEvent("ADDON_LOADED", "AttuneParser")
    _FireEvent("PLAYER_LOGIN")
    ticks(40)
    AP:RequestServerSync(true)
    ticks(120)
    assert(queries == 1, "Duplicate completed quest query")
    AP:RequestServerSync(true)
    assert(queries == 1, "Full response should not be requested every click")
    ticks(40)
    AP:RequestServerSync(true)
    assert(queries == 2, "Explicit refresh must still be possible")
end

function cases.ap_atlas_silent_then_empty()
    local function read()
        AP:RequestZoneSync(781)
        AP:RequestItemSources(98201)
        AP:RequestNpcSpawns(701)
    end
    local function check(n)
        expect("ACMSG_ATC_ZONE", n, "781")
        expect("ACMSG_ATC_ITEM", n, "98201")
        expect("ACMSG_ATC_SPAWNS", n, "701")
    end
    read()
    ticks(40)
    read()
    ticks(320)
    check(1) -- no background retries
    read()
    ticks(40)
    check(2)
    fireReply("ATC_ZONE", "781\t1\t")
    fireReply("ATC_ITEM", "98201\t1\t")
    fireReply("ATC_SPAWNS", "701\t1\t")
    ticks(320)
    read()
    ticks(40)
    check(2)
end

local function requestAtlasIds()
    AP:RequestItemSources(98101)
    AP:RequestZoneSync(120)
    AP:RequestNpcSpawns(982)
end

local function nativeAtlasIds()
    SendServerMessage("ACMSG_ATC_ITEM", "98101")
    SendServerMessage("ACMSG_ATC_ZONE", "120")
    SendServerMessage("ACMSG_ATC_SPAWNS", "982")
end

local function checkAtlasIds(n)
    expect("ACMSG_ATC_ITEM", n, "98101")
    expect("ACMSG_ATC_ZONE", n, "120")
    expect("ACMSG_ATC_SPAWNS", n, "982")
end

function cases.ap_atlas_native_first()
    nativeAtlasIds()
    requestAtlasIds()
    ticks(40)
    checkAtlasIds(1)
    ticks(270)
    requestAtlasIds()
    ticks(40)
    checkAtlasIds(2)
end

function cases.ap_atlas_native_while_queued()
    requestAtlasIds()
    AP:RequestZoneSync(121)
    nativeAtlasIds()
    ticks(40)
    checkAtlasIds(1)
    expect("ACMSG_ATC_ZONE", 1, "121")
end

function cases.ap_atlas_force_by_id()
    nativeAtlasIds()
    AP:RequestItemSources(98101, true)
    AP:RequestItemSources(98102, true)
    ticks(25)
    expect("ACMSG_ATC_ITEM", 1, "98101")
    expect("ACMSG_ATC_ITEM", 1, "98102")
    AP:RequestItemSources(98101, true)
    ticks(10)
    expect("ACMSG_ATC_ITEM", 2, "98101")
end

function cases.ap_atlas_reply_while_queued()
    requestAtlasIds()
    fireReply("ATC_ITEM", "98101\t1\t")
    fireReply("ATC_ZONE", "120\t1\t")
    fireReply("ATC_SPAWNS", "982\t1\t")
    ticks(40)
    checkAtlasIds(0)
    assert(AP.serverItemSources[98101] and AP.serverSpawns[982])
end

function cases.ap_atlas_partial_cache()
    AP:WarmCreatureCache({1, 2, 3})
    SendServerMessage("ACMSG_ATC_CACHE", "1;2")
    ticks(20)
    AP:WarmCreatureCache({1, 3, 4})
    ticks(20)
    expect("ACMSG_ATC_CACHE", 3)
    for _, body in ipairs({"1;2", "3", "4"}) do expect("ACMSG_ATC_CACHE", 1, body) end
end

function cases.ap_atlas_native_cache_limit()
    local ids = {}
    for i = 1, 61 do ids[i] = tostring(i) end
    SendServerMessage("ACMSG_ATC_CACHE", table.concat(ids, ";"))
    AP:WarmCreatureCache({60, 61})
    ticks(15)
    expect("ACMSG_ATC_CACHE", 1, "61")
    ticks(300)
    AP:WarmCreatureCache({60, 61})
    ticks(15)
    expect("ACMSG_ATC_CACHE", 1, "60")
    expect("ACMSG_ATC_CACHE", 3)
end

function cases.ap_pet_self_read_only()
    SendAddonMessage("ACMSG_PETLOOT", "state", "WHISPER", "TestHero")
    for i = 1, 10 do AP:RequestPetLootState() end
    ticks(20)
    expect("ACMSG_PETLOOT", 1, "state")
    assert(AP:TakePetLootItem(7))
    assert(AP:TakePetLootItem(8))
    expect("ACMSG_PETLOOT", 1, "take:7")
    expect("ACMSG_PETLOOT", 1, "take:8")
end

function cases.ap_pet_unrelated_traffic()
    SendAddonMessage("ACMSG_PETLOOT", "state", "WHISPER", "Other")
    SendAddonMessage("ACMSG_PETLOOT", "state", "PARTY")
    SendAddonMessage("ACMSG_PETLOOT", "take:7", "WHISPER", "TestHero")
    AP:RequestPetLootState()
    ticks(20)
    expect("ACMSG_PETLOOT", 3, "state")
end

function cases.ap_bags_refresh_burst()
    AP:OpenUI("bags")
    ticks(50)
    _SENT_SRV, _SENT_ADDON = {}, {}
    clickButton("Обновить", 10)
    ticks(50)
    expect("ACMSG_PETLOOT", 1, "state")
    expect("ACMSG_FORGE_GSYNC", 1)
    assert(#_SENT_SRV + #_SENT_ADDON == 2)
end

function cases.ap_native_quests_and_raids()
    local raids, quests = 0, 0
    RequestRaidInfo = function() raids = raids + 1 end
    QueryQuestsCompleted = function() quests = quests + 1 end
    AP.InstallWhisperObserver()
    RequestRaidInfo()
    QueryQuestsCompleted()
    AP:RequestServerSync(true, {tab = "top"})
    ticks(160)
    assert(raids == 1 and quests == 1, "Native raid/quest reads repeated")
    AP:RequestServerSync(true, {tab = "top"})
    assert(raids == 2 and quests == 2)
end

function cases.ap_native_zone_rewards_only()
    AttuneAtz = {loaded = true, on = true}
    AP:OpenUI("summary")
    ticks(50)
    expect("ACMSG_ATM_LIST", 1)
    expect("ACMSG_ATZ_LIST", 0)
end

function cases.ap_login_native_reply()
    AP:RequestServerSync(false, {login = true})
    fireReply("ATTUNE_STATS", "1:2:3")
    fireReply("FORGE_MAP", "")
    ticks(50)
    expect("ACMSG_ATTUNE_STATS_REQUEST", 0)
    expect("ACMSG_FORGE_SYNC", 0)
end

function cases.ap_native_read_after_long_hold()
    AP._whisperHoldUntil = GetTime() + 8
    AP:RequestServerSync(true)
    ticks(1)
    SendServerMessage("ACMSG_ATZ_LIST")
    SendServerMessage("ACMSG_FORGE_SYNC")
    SendAddonMessage("ACMSG_PETLOOT", "state", "WHISPER", "TestHero")
    ticks(210)
    for _, op in ipairs({"ATZ_LIST", "FORGE_SYNC", "PETLOOT", "ATM_LIST"}) do
        expect("ACMSG_" .. op, 1)
    end
end

function cases.ap_mplus_vault_refresh()
    for i = 1, 10 do AP:RequestMPlusVault() end
    ticks(30)
    expect("ACMSG_MPLUS_VAULT", 1)
    AP:RequestMPlusVault()
    ticks(10)
    expect("ACMSG_MPLUS_VAULT", 1)
    AP:RequestMPlusVault()
    ticks(10)
    expect("ACMSG_MPLUS_VAULT", 2)
end

function cases.ap_sockets_map_while_queued()
    AP.statsCalc.RequestSlotSocketsSync(true)
    fireReply("SSOCK_MAP", "1:1:100")
    ticks(20)
    assert(AP.statsCalc.slotSockets.map[1][1] == 100)
    expect("ACMSG_SSOCK_SYNC", 0)
end

function cases.ap_failure_does_not_consume_read()
    local send = SendServerMessage
    SendServerMessage = function() return false end
    AP.InstallWhisperObserver()
    AP.statsCalc.RequestSlotSocketsSync(true)
    AP:RequestItemSources(98101)
    ticks(20)
    SendServerMessage = send
    AP.statsCalc.RequestSlotSocketsSync(true)
    AP:RequestItemSources(98101)
    ticks(20)
    expect("ACMSG_SSOCK_SYNC", 1)
    expect("ACMSG_ATC_ITEM", 1, "98101")
end

function cases.ap_native_while_opening_summary()
    AttuneAtz = {loaded = false}
    AP:OpenUI("summary")
    ticks(2)
    AttuneAtz.loaded = true
    ticks(35)
    expect("ACMSG_ATM_LIST", 1)
    expect("ACMSG_ATZ_LIST", 0)
end

function cases.ap_summary_native_missing()
    AttuneAtz = {loaded = false}
    AP:OpenUI("summary")
    ticks(150)
    expect("ACMSG_ATM_LIST", 0)
    expect("ACMSG_ATZ_LIST", 0)
    ticks(80)
    expect("ACMSG_ATM_LIST", 1)
    expect("ACMSG_ATZ_LIST", 1)
end

function cases.ap_summary_native_closed()
    AttuneAtz = {loaded = false}
    AP:OpenUI("summary")
    ticks(50)
    AttuneParserFrame:Hide()
    ticks(180)
    expect("ACMSG_ATM_LIST", 0)
    expect("ACMSG_ATZ_LIST", 0)
end

function cases.ap_vault_arrived_while_queued()
    AP:RequestMPlusVault()
    fireReply("MPLUS_VAULT", "1\t15\tTest\t2\t300\t15\tTest\t2\t300\t0\t4000")
    fireReply("MPLUS_VAULT_OPT", "0\t123")
    fireReply("MPLUS_VAULT_END", "")
    ticks(20)
    local v = AP.serverSync.vault
    assert(v.loaded and v.curBest == 15 and v.opts[1] == 123)
    expect("ACMSG_MPLUS_VAULT", 0)
end

function cases.ap_vault_unsolicited_end()
    AP:RequestMPlusVault()
    fireReply("MPLUS_VAULT_END", "")
    ticks(20)
    expect("ACMSG_MPLUS_VAULT", 1)
end

function cases.ap_valdris_rapid_reopen()
    local frame = CreateFrame("Frame", "ItemProgressFrame")
    frame:Hide()
    assert(AP.serverSync.tryHookValdris())
    frame:Show()
    ticks(1)
    frame:Hide()
    ticks(10)
    expect("ACMSG_FORGE_SYNC", 0)
    expect("ACMSG_IPROG_SYNC", 0)
    frame:Show()
    ticks(60)
    expect("ACMSG_FORGE_SYNC", 1)
    expect("ACMSG_IPROG_SYNC", 1)
end

function cases.ap_valdris_native_open()
    local frame = CreateFrame("Frame", "ItemProgressFrame")
    frame:Hide()
    assert(AP.serverSync.tryHookValdris())
    frame:Show()
    SendServerMessage("ACMSG_IPROG_SYNC", "")
    SendServerMessage("ACMSG_FORGE_SYNC")
    ticks(40)
    expect("ACMSG_FORGE_SYNC", 1)
    expect("ACMSG_IPROG_SYNC", 1)
    frame:Hide()
    frame:Show()
    ticks(40)
    expect("ACMSG_FORGE_SYNC", 2)
    expect("ACMSG_IPROG_SYNC", 2)
end

function cases.ap_atlas_continuation_does_not_cancel()
    requestAtlasIds()
    fireReply("ATC_ZONE", "120\t0\t")
    fireReply("ATC_ITEM", "98101\t0\t")
    fireReply("ATC_SPAWNS", "982\t0\t")
    ticks(40)
    checkAtlasIds(1)
end

local function nativeWhisper(prefix, body)
    SendAddonMessage("ACMSG_" .. prefix, body, "WHISPER", "TestHero")
end

function cases.ap_bank_burst_and_reopen()
    for i = 1, 10 do AP:OpenItemBank(); AP:OpenResourceBank() end
    expect("ACMSG_IB_OPEN", 1)
    expect("ACMSG_RB_OPEN", 1)
    ticks(4)
    AP:OpenItemBank()
    AP:OpenResourceBank()
    expect("ACMSG_IB_OPEN", 1)
    expect("ACMSG_RB_OPEN", 2)
    ticks(7)
    AP:OpenItemBank()
    expect("ACMSG_IB_OPEN", 2)
end

function cases.ap_native_bank_open()
    nativeWhisper("IB_OPEN", "")
    SendServerMessage("ACMSG_RB_OPEN", "")
    AP:OpenItemBank()
    AP:OpenResourceBank()
    expect("ACMSG_IB_OPEN", 1)
    expect("ACMSG_RB_OPEN", 1)
end

function cases.ap_bank_failure()
    local whisper, server = SendAddonMessage, SendServerMessage
    SendAddonMessage = function() return false end
    SendServerMessage = function() error("transport unavailable") end
    assert(not AP:OpenItemBank() and not AP:OpenResourceBank())
    SendAddonMessage, SendServerMessage = whisper, server
    assert(AP:OpenItemBank() and AP:OpenResourceBank())
end

function cases.ap_bank_actions_preserved()
    AP:OpenItemBank()
    AP:OpenResourceBank()
    AP:TakeItemBankItem(7)
    AP:TakeItemBankItem(8)
    AP:SplitItemBankItem(9)
    AP:PutAllToItemBank(2)
    AP:DepositAllResources(3)
    expect("ACMSG_IB_TAKE", 1, "7")
    expect("ACMSG_IB_TAKE", 1, "8")
    expect("ACMSG_IB_SPLIT", 1, "9")
    expect("ACMSG_IB_PUTALL", 1, "2")
    expect("ACMSG_RB_DEPOSIT_ALL", 1, "3")
end

local function queueBankAndBosses()
    AP:RequestWhereItemsSync(true)
    AP:RequestWorldBossCD(true)
    AP:QueueServerRequest("ACMSG_IB_WORN")
end

function cases.ap_bank_and_boss_snapshots()
    queueBankAndBosses()
    for _, source in ipairs({"BK", "PL", "IB"}) do fireReply("WH_RESET", source) end
    fireReply("WB_CD", "1700000000\t1\t117:55;")
    fireReply("IB_WORN", "4:2")
    ticks(30)
    assert(AP.serverSync.ib.worn[5] == 2 and AP.serverSync.wb.cd[117] == 55)
    expect("ACMSG_IB_WORN", 0)
    expect("ACMSG_WB_CD", 0)
    expect("ACMSG_WH_SYNC", 0)
end

function cases.ap_partial_bank_and_boss_snapshots()
    queueBankAndBosses()
    fireReply("WH_RESET", "IB")
    fireReply("WH_RESET", "PL")
    fireReply("WB_CD", "1700000000\t0\t117:55;")
    ticks(30)
    expect("ACMSG_IB_WORN", 1)
    expect("ACMSG_WB_CD", 1)
    expect("ACMSG_WH_SYNC", 1)
end

function cases.ap_wave_read_independent_of_cd()
    WaveTrial = {enabled = true, RequestBosses = function() SendServerMessage("ACMSG_WV2_INFO", "15") end}
    SendServerMessage("ACMSG_WV2_INFO", "14")
    AP:RequestWorldBossCD(true)
    ticks(20)
    expect("ACMSG_WV2_INFO", 1)
    expect("ACMSG_WB_CD", 1)
    ticks(110)
    AP:RequestWorldBossCD(true)
    ticks(20)
    expect("ACMSG_WV2_INFO", 2)
    expect("ACMSG_WB_CD", 2)
end

function cases.ap_wave_failure_retry_on_demand()
    local attempts = 0
    WaveTrial = {enabled = true, RequestBosses = function() attempts = attempts + 1; return false end}
    AP:RequestWorldBossCD(true)
    AP:RequestWorldBossCD(true)
    assert(attempts == 2)
end

local function setupParagon()
    ParagonCore = {hasData = false, RequestData = function() SendServerMessage("ACMSG_PARAGON_DATA_REQUEST", "") end}
    AP:RequestServerSync(false, {login = true})
    ticks(40)
    SendServerMessage("ACMSG_PARAGON_DATA_REQUEST", "101")
end

function cases.ap_native_paragon_arrived()
    setupParagon()
    fireReply("PARAGON_DATA_RESPONSE", "level:51;experience:12;expMax:200;")
    ticks(190)
    expect("ACMSG_PARAGON_DATA_REQUEST", 1)
    assert(AP.paragon.level == 51)
end

function cases.ap_native_paragon_silent()
    setupParagon()
    ticks(35)
    expect("ACMSG_PARAGON_DATA_REQUEST", 1)
    ticks(180)
    expect("ACMSG_PARAGON_DATA_REQUEST", 2)
end

function cases.ap_bagum_reply()
    fireReply("BAGUM_OPEN", "1\t2\t3\t4\t5")
    assert(AP:ExchangeBagum(0, 3, 1))
    fireReply("BAGUM_OPEN", "1\t2\t2\t4\t6")
    ticks(20)
    expect("ACMSG_BAGUM_EXCHANGE", 1)
    expect("ACMSG_BAGUM_OPEN", 0)
    assert(AP.bagum.frost == 6)
end

function cases.ap_bagum_silent_exchange()
    fireReply("BAGUM_OPEN", "1\t2\t3\t4\t5")
    AP:ExchangeBagum(0, 3, 1)
    ticks(3)
    AP:ExchangeBagum(0, 5, 1)
    ticks(30)
    expect("ACMSG_BAGUM_EXCHANGE", 1, "0 3 1")
    expect("ACMSG_BAGUM_EXCHANGE", 1, "0 5 1")
    expect("ACMSG_BAGUM_OPEN", 1)
end

function cases.ap_bagum_external_refresh()
    fireReply("BAGUM_OPEN", "1\t2\t3\t4\t5")
    AP:ExchangeBagum(0, 3, 1)
    SendServerMessage("ACMSG_BAGUM_OPEN", "")
    ticks(20)
    expect("ACMSG_BAGUM_OPEN", 1)
end

function cases.ap_rejected_commands()
    SendServerMessage = function() return false end
    AP.autoSwap.unlocked, AP.autoSwap.active, AP.autoSwap.groupMask = true, false, 1
    fireReply("BAGUM_OPEN", "1\t2\t3\t4\t5")
    assert(not AP:ExchangeBagum(0, 3, 1))
    assert(not AP:SetAutoSellActive(true) and not AP.autoSwap.active)
    assert(not AP:SetAutoAbsorbGroupBit(2, true) and AP.autoSwap.groupMask == 1)
    assert(not AP:ToggleItemBlacklist(98020, 2))
    assert(not AP:SweepAbsorbedNow(true))
    ticks(20)
    expect("ACMSG_BAGUM_OPEN", 0)
end

function cases.ap_repeated_settings()
    AP.autoSwap.unlocked = true
    for i = 1, 10 do
        AP:SetAutoSellConfirm(true)
        AP:SetAutoSellActive(true)
        AP:SetAutoAbsorbOrder(false)
        AP:SetAutoAbsorbBoE(true)
        AP:SetAutoAbsorb(true)
        AP:SetAutoAbsorbGroupBit(1, true)
        AP:SetAutoAbsorbQualBit(4, true)
        AP:SetAutoSellSrcBit(1, true)
        AP:SetAutoSellQualBit(4, true)
    end
    for _, op in ipairs({"AS_CONFIRM_SET", "AS_ACTIVE_SET", "AAORDER_SET", "AABOE_SET", "AUTOABSORB_ON",
                          "AAMASK_SET", "AAQUAL_SET", "AS_SRC_SET", "AS_QMASK_SET"}) do
        expect("ACMSG_" .. op, 1)
    end
    AP:SetAutoAbsorb(false)
    AP:SetAutoAbsorb(true)
    expect("ACMSG_AUTOABSORB_OFF", 1)
    expect("ACMSG_AUTOABSORB_ON", 2)
end

function cases.ap_external_setting_and_reversal()
    AP.autoSwap.unlocked = true
    SendServerMessage("ACMSG_AS_ACTIVE_SET", "1")
    AP:SetAutoSellActive(true)
    AP:SetAutoSellActive(false)
    AP:SetAutoSellActive(true)
    expect("ACMSG_AS_ACTIVE_SET", 2, "1")
    expect("ACMSG_AS_ACTIVE_SET", 1, "0")
    ticks(6)
    AP:SetAutoSellActive(true)
    expect("ACMSG_AS_ACTIVE_SET", 3, "1")
end

function cases.ap_junk_scan_correlation()
    AP.petLootState = {proto = 10, dspHas = 1}
    for i = 1, 10 do AP:ScanPetLootJunk(1) end
    expect("ACMSG_PETLOOT", 1, "junkscan:1")
    AP:ScanPetLootJunk(2)
    fireReply("PETLOOT_JUNK", "1:3:0:0:0:0:0:0:1:0")
    assert(AP.petLootJunk.askPending)
    fireReply("PETLOOT_JUNK", "2:3:0:0:0:0:0:0:1:0")
    assert(not AP.petLootJunk.askPending)
    expect("ACMSG_PETLOOT", 0, "junkgo:2")
end

function cases.ap_junk_rejected()
    AP.petLootState = {proto = 10, dspHas = 1}
    SendAddonMessage = function() return false end
    assert(not AP:ScanPetLootJunk(1))
    assert(not AP.petLootJunk.askPending)
end

local function startScan(serverOk)
    PrimeAuctionHouseFrame = CreateFrame("Frame", "TestAuctionFrame")
    PrimeAuctionHouseFrame:Show()
    PrimeAH = {frame = PrimeAuctionHouseFrame, serverOk = serverOk, panels = {}}
    assert(AP:StartAuctionScan())
end

function cases.ap_auction_native_hello()
    startScan(nil)
    ticks(9)
    nativeWhisper("AH_OPEN", UnitGUID("npc") or "")
    ticks(6)
    PrimeAH.serverOk = true
    ticks(8)
    expect("ACMSG_AH_OPEN", 1)
    expect("ACMSG_AH_SEARCH", 1)
end

function cases.ap_auction_late_frame()
    startScan(nil)
    _TickAll(6)
    expect("ACMSG_AH_OPEN", 0)
    assert(AP.aucEngine.state == "IDLE")
end

function cases.ap_auction_failed_search()
    startScan(true)
    local attempts = 0
    SendAddonMessage = function() attempts = attempts + 1; return false end
    ticks(60)
    assert(attempts == 1 and AP.aucEngine.state == "IDLE")
end

function cases.ap_auction_delayed_native_search()
    startScan(true)
    nativeWhisper("AH_SEARCH", "777\t-1\t-1\t126\t0\t9:\t")
    ticks(2)
    expect("ACMSG_AH_SEARCH", 1)
    ticks(5)
    expect("ACMSG_AH_SEARCH", 2)
    fireReply("AH_SE", "777\t0\t0")
    assert(AP.aucEngine.curSeq and AP.aucEngine.curSeq ~= 777)
end

function cases.ap_wh_previous_batch()
    fireReply("WH_RESET", "BK")
    fireReply("WH_RESET", "PL")
    ticks(10)
    assert(AP:RequestWhereItemsSync(true))
    fireReply("WH_RESET", "IB")
    ticks(35)
    expect("ACMSG_WH_SYNC", 1)
end

function cases.ap_auction_deferred_bid_expires()
    local eng = startBid(true)
    assert(eng.state == "BUY_SEND_BID")
    for i = 1, 25 do
        SendServerMessage("ACMSG_ATC_ZONE", tostring(i))
        ticks(3)
    end
    ticks(20)
    expect("ACMSG_AH_BID", 0)
    assert(eng.state == "IDLE" and eng.boughtCount == 0)
end

function cases.ap_auction_failed_bid()
    local eng = startBid(true)
    local calls = 0
    SendAddonMessage = function() calls = calls + 1; return false end
    ticks(10)
    assert(calls == 1 and eng.state == "IDLE" and eng.boughtCount == 0 and eng.failedCount == 1)
end

function cases.ap_auction_late_list_end()
    local eng = startBid(true, 55)
    for i = 1, 16 do
        SendServerMessage("ACMSG_ATC_ZONE", tostring(i))
        ticks(3)
    end
    ticks(8)
    expect("ACMSG_AH_BID", 0)
    assert(eng.state == "IDLE")
end

function cases.ap_auction_missing_npc()
    startScan(true)
    ticks(8)
    fireReply("AH_SE", assert(AP.aucEngine.curSeq) .. "\t0\t0\tnpc")
    ticks(90)
    expect("ACMSG_AH_SEARCH", 1)
    assert(AP.aucEngine.state == "IDLE")
end

function cases.ap_valdris_slot_identity()
    ItemProgressFrame = CreateFrame("Frame", "ItemProgressFrame")
    ItemProgressFrame:Show()
    local link = "item:98101"
    GetContainerItemLink = function() return link end
    SendServerMessage("ACMSG_IPROG_QUERY", "0:1")
    for i = 1, 5 do assert(AP:PickBagItemForValdris(0, 1)) end
    expect("ACMSG_IPROG_QUERY", 1, "0:1")
    link = "item:98102"
    assert(AP:PickBagItemForValdris(0, 1))
    expect("ACMSG_IPROG_QUERY", 2, "0:1")
    ItemProgressFrame.DispLeftInset = CreateFrame("Frame")
    ItemProgressFrame.DispLeftInset:Show()
    for i = 1, 5 do assert(AP:PickBagItemForValdris(0, 1)) end
    expect("ACMSG_IPROG_DQ", 1, "0:1")
    ticks(4)
    assert(AP:PickBagItemForValdris(0, 1))
    expect("ACMSG_IPROG_DQ", 2, "0:1")
end

function cases.ap_valdris_failed_slot()
    ItemProgressFrame = CreateFrame("Frame", "ItemProgressFrame")
    ItemProgressFrame:Show()
    GetContainerItemLink = function() return "item:98101" end
    SendServerMessage = function() return false end
    assert(not AP:PickBagItemForValdris(0, 1))
end

local function bossRow(entry)
    for _, row in ipairs(AP:GetWorldBossList({includeAll = true})) do
        if row.entry == entry then return row end
    end
end

function cases.ap_marathon_keeps_full_snapshot()
    fireReply("WB_CD", "1000\t1\t911000:1250;911001:1400")
    fireReply("WB_CD", "1001\t1\t909999:1500;909998:7;909997:2")
    local wb = AP.serverSync.wb
    assert(wb.cd[911000] == 1250 and wb.cd[911001] == 1400)
    assert(wb.cd[909999] == 1500 and wb.marathonDone == 7 and wb.marathonFail == 2)
    fireReply("WB_CD", "1002\t1\t911001:1400")
    assert(not wb.cd[911000] and not wb.cd[909999])
    assert(wb.marathonDone == 7 and wb.marathonFail == 2)
end

function cases.ap_marathon_is_not_full_read()
    AP:RequestWorldBossCD(true)
    fireReply("WB_CD", "1000\t1\t909999:0;909998:3;909997:0")
    assert(not AP.serverSync.wb.loaded)
    ticks(30)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_wb_ignores_corrupt_snapshot()
    fireReply("WB_CD", "1000\t1\t911000:1200")
    fireReply("WB_CD", "bad\t1\t")
    fireReply("WB_CD", "1001\t1\t911000:1500;911001:x")
    fireReply("WB_CD", "1002\t2\t911000:1700")
    assert(AP.serverSync.wb.cd[911000] == 1200 and AP.serverSync.wb.srvNow == 1000)
end

function cases.ap_wb_no_cross_snapshot_chunks()
    fireReply("WB_CD", "1000\t1\t911000:1300")
    fireReply("WB_CD", "1002\t1\t911001:1400")
    fireReply("WB_CD", "1000\t0\t911002:1600")
    fireReply("WB_CD", "1002\t0\t911003:1500")
    fireReply("WB_CD", "1001\t1\t911000:1700")
    local cd = AP.serverSync.wb.cd
    assert(cd[911001] == 1400 and cd[911003] == 1500 and not cd[911000] and not cd[911002])
end

function cases.ap_wave_pending_id_and_late_reply()
    SendAddonMessage("ACMSG_WV2_INFO", "11", "WHISPER", "TestHero")
    fireReply("WV2_WEEK", "11\t1\t1000")
    SendAddonMessage("ACMSG_WV2_INFO", "12", "WHISPER", "TestHero")
    fireReply("WV2_WEEK", "12\t1\t1005")
    fireReply("WV2_WBOSS", "12\t1\t40\t911000\t1\t1400\t0\tCurrent")
    fireReply("WV2_WEEK", "11\t1\t1000")
    fireReply("WV2_WBOSS", "11\t1\t40\t911000\t1\t0\t0\tOld")
    fireReply("WV2_INFO_END", "11")
    local wb = AP.serverSync.wb
    assert(not wb.loaded and not wb.cd[911000] and not wb.names[911000])
    fireReply("WV2_INFO_END", "12")
    assert(wb.loaded and wb.cd[911000] == 1400 and wb.names[911000] == "Current" and wb.srvNow == 1005)
end

function cases.ap_wave_orphan_end_does_not_confirm()
    fireReply("WV2_INFO_END", "41")
    assert(not AP.serverSync.wb.loaded)
    assert(not AP:GetLastReadAt("ACMSG_WV2_INFO"))
end

function cases.ap_wb_new_full_list_overrides_wave_cache()
    WaveTrial = {D = {bosses = {list = {
        {idx = 1, entry = 911000, readyAt = GetTime() + 900, readyUnix = 1900},
    }, marathonReadyAt = GetTime() + 900}}}
    fireReply("WB_CD", "1000\t1\t911000:1200")
    local row = bossRow(911000)
    assert(row and row.remSec == 200)
    fireReply("WB_CD", "1001\t1\t")
    assert(bossRow(911000).ready)
    local marathon = bossRow(909999)
    assert(not marathon or marathon.ready)
end

function cases.ap_wave_read_via_whisper()
    local calls = 0
    WaveTrial = {enabled = true, D = {}, RequestBosses = function()
        calls = calls + 1
        SendAddonMessage("ACMSG_WV2_INFO", tostring(calls), "WHISPER", "TestHero")
    end}
    for i = 1, 10 do AP:RequestWorldBossCD(true) end
    ticks(20)
    expect("ACMSG_WV2_INFO", 1)
    expect("ACMSG_WB_CD", 1)
    assert(calls == 1)
end

function cases.ap_matching_sort_and_normalization()
    assert(AP.LowerText("|cffaabbccЁж|r, 3.4%") == "ёж, 3.4%")
    assert(AP.Norm("|cffaabbccЁж|r, 3.4%") == "еж 3 4%")
    local first = {cat = "new", name = "X", id = 4, ilvl = 9, remainStats = 12}
    local second = {cat = "new", name = "X", id = 5, ilvl = 9, remainStats = 12}
    assert(AP.CompareZoneItems(first, second) and not AP.CompareZoneItems(second, first))
    second.ownedLabel = "Bag"
    assert(AP.CompareZoneItems(second, first) and not AP.CompareZoneItems(first, second))
    first.cat = "forge"
    second.ownedLabel = false
    assert(AP.CompareZoneItems(second, first) and not AP.CompareZoneItems(first, first))
end

function cases.ap_wave_late_after_end()
    SendAddonMessage("ACMSG_WV2_INFO", "11", "WHISPER", "TestHero")
    fireReply("WV2_WEEK", "11\t1\t1000")
    fireReply("WV2_WBOSS", "11\t1\t40\t911000\t1\t1400\t0\tCurrent")
    fireReply("WV2_INFO_END", "11")
    fireReply("WB_CD", "1010\t1\t911000:1700")
    fireReply("WV2_WBOSS", "11\t1\t40\t911000\t1\t0\t0\tOld")
    local wb = AP.serverSync.wb
    assert(wb.names[911000] == "Current" and wb.cd[911000] == 1700)
end

function cases.ap_wave_cancelled_snapshot()
    SendAddonMessage("ACMSG_WV2_INFO", "11", "WHISPER", "TestHero")
    fireReply("WV2_WEEK", "11\t1\t1000")
    fireReply("WV2_WBOSS", "11\t1\t40\t911000\t1\t1400\t0\tOld")
    SendAddonMessage("ACMSG_WV2_INFO", "12", "WHISPER", "TestHero")
    fireReply("WV2_INFO_END", "11")
    fireReply("WV2_WBOSS", "12\t1\t40\t911000\t1\t1400\t0\tTooEarly")
    local wb = AP.serverSync.wb
    assert(not wb.loaded and not wb.names[911000] and not wb.cd[911000])
end

function cases.ap_wave_precedes_older_cd_query()
    fireReply("WB_CD", "1010\t1\t911000:1400")
    fireReply("WV2_WEEK", "33\t1\t1020")
    fireReply("WV2_WBOSS", "33\t1\t40\t911000\t1\t1900\t0\tCurrent")
    fireReply("WV2_WBOSS", "33\t2\t40\t911001\t1\t0\t0\tReady")
    fireReply("WV2_INFO_END", "33")
    fireReply("WB_CD", "1010\t0\t911000:1500")
    fireReply("WB_CD", "1015\t1\t911000:1600;911001:1700;911002:1800")
    fireReply("WB_CD", "1021\t1\t909999:0;909998:2;909997:1;")
    local cd = AP.serverSync.wb.cd
    assert(cd[911000] == 1900 and not cd[911001] and cd[911002] == 1800)
end

function cases.ap_inventory_iterator()
    local order = {}
    GetContainerNumSlots = function(bag) return 1 end
    GetContainerItemLink = function(bag) return "item:" .. (bag + 100) end
    local function visit(link, bag, slot, bank)
        assert(link == "item:" .. (bag + 100) and slot == 1)
        order[#order+1] = bag
        if bank then return bag end
    end
    BankFrame = {IsShown = function() return false end}
    assert(not AP.VisitInventoryLinks(visit) and #order == 5)
    BankFrame.IsShown = function() return true end
    assert(AP.VisitInventoryLinks(visit) == -1 and #order == 11)
end

function cases.ap_zone_resolution()
    AP.Data = {TopMap = {[404] = 77}, Zones = {[77] = {name = "Raid"}}}
    local id, name = AP:ResolveZoneReference(404)
    assert(id == 77 and name == "Raid")
    AP.FindZoneByName = function() return nil end
    id, name = AP:ResolveZoneReference("Unknown")
    assert(not id and name == "Unknown")
    id, name = AP:ResolveZoneReference(999, "Hint")
    assert(id == 999 and name == "Hint")
end

function cases.ap_cancel_delayed_worn()
    AP.forgeEquip = {}
    AP:SetSetting("ibAutoEquip", true)
    _FireEvent("PLAYER_LOGIN")
    _FireEvent("PLAYER_ENTERING_WORLD")
    AP:SetSetting("ibAutoEquip", false)
    ticks(80)
    expect("ACMSG_IB_WORN", 0)
end

function cases.ap_tier_invalidates_cached_sort()
    local vp = AP.serverSync.valdris
    vp.sortMetaCache = {old = true}
    vp.activeBankReturn = {guid = 11}
    AP:SetValdrisMaxTier(2)
    assert(not next(vp.sortMetaCache) and vp.activeBankReturn.guid == 11)
end

function cases.ap_native_bid_cancels_same_lot()
    local eng = startBid(true)
    nativeWhisper("AH_BID", "7001\t500000")
    nativeWhisper("AH_BID", "7002\t450000")
    ticks(15)
    expect("ACMSG_AH_BID", 1, "7001\t500000")
    assert(eng.state == "IDLE" and eng.boughtCount == 0)
end

function cases.ap_native_bid_other_lot()
    local eng = startBid(true)
    nativeWhisper("AH_BID", "7002\t500000")
    ticks(12)
    expect("ACMSG_AH_BID", 1, "7001\t500000")
    assert(eng.state == "BUY_WAIT_RESULT")
end

function cases.ap_native_bid_after_busy()
    local eng = startBid()
    fireReply("AH_R", "BID\t0\tbusy\t7001")
    assert(eng.state == "BUY_SEND_BID")
    nativeWhisper("AH_BID", "7001\t500000")
    ticks(15)
    expect("ACMSG_AH_BID", 2)
    assert(eng.state == "IDLE" and eng.boughtCount == 0)
end

function cases.ap_scroll_only_tracks_input()
    local sf = AP.Skin.AttachScroll(UIParent, 120, 20, 6, function() end)
    sf:SetTotal(100)
    local down, bar = sf._dn, sf._bar
    assert(not bar._scripts.OnUpdate)
    down._scripts.OnMouseDown(down, "LeftButton")
    assert(bar._scripts.OnUpdate)
    down._scripts.OnMouseUp(down, "LeftButton")
    down._scripts.OnClick(down)
    ticks(3)
    assert(not bar._scripts.OnUpdate and sf.offset == 1)
    down._scripts.OnMouseDown(down, "LeftButton")
    bar._scripts.OnHide(bar)
    assert(not bar._scripts.OnUpdate and not down._held)
end

local function nativeWaveSnapshot(count, trailer, wrongEntry)
    nativeWhisper("WV2_INFO", "31")
    for i = 1, 10 do AP:RequestWorldBossCD(true) end
    ticks(4)
    fireReply("WV2_WEEK", "31\t1\t1000")
    for i = 1, count do
        local entry = (wrongEntry and i == 40) and 910060 or 910059 + i
        fireReply("WV2_WBOSS", "31\t"..i.."\t40\t"..entry.."\t111\t"..(1100+i).."\t0\tBoss"..i)
    end
    fireReply("WV2_INFO_END", "31")
    if trailer then fireReply("WB_CD", "1000\t1\t909999:1030;909998:2;909997:1") end
    ticks(25)
    expect("ACMSG_WV2_INFO", 1)
end

function cases.ap_complete_wave_covers_cd()
    nativeWaveSnapshot(40, true)
    expect("ACMSG_WB_CD", 0)
    local wb = AP.serverSync.wb
    assert(wb.cd[910060] == 1101 and wb.cd[910099] == 1140 and wb.cd[909999] == 1030)
    assert(wb.marathonDone == 2 and wb.marathonFail == 1)
    assert(not AP:RequestWorldBossCD(false))
    ticks(151)
    assert(AP:RequestWorldBossCD(false))
    ticks(20)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_wave_missing_boss_needs_cd()
    nativeWaveSnapshot(39, true)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_wave_wrong_boss_needs_cd()
    nativeWaveSnapshot(40, true, true)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_wave_without_trailer_needs_cd()
    nativeWaveSnapshot(40, false)
    expect("ACMSG_WB_CD", 1)
end

function cases.ap_wave_preserves_other_boss_domains()
    fireReply("WB_CD", "995\t1\t90060:1500")
    ticks(30)
    nativeWaveSnapshot(40, true)
    expect("ACMSG_WB_CD", 1)
end

local function queueWorn()
    AP.forgeEquip = {}
    AP.serverSync.wh.loaded = true
    AP._whisperHoldUntil = GetTime() + 4
    AP:SetItemBankAutoEquip(true)
    ticks(10)
end

function cases.ap_worn_setting_changes_in_queue()
    queueWorn()
    AP:SetItemBankAutoEquip(false)
    ticks(70)
    expect("ACMSG_IB_WORN", 0)
end

function cases.ap_forge_arrives_while_worn_queued()
    queueWorn()
    AP.forgeEquip[1] = 5
    ticks(70)
    expect("ACMSG_IB_WORN", 0)
end

function cases.ap_manual_worn_outlives_background_job()
    queueWorn()
    AP:QueueServerRequest("ACMSG_IB_WORN")
    AP:SetItemBankAutoEquip(false)
    ticks(70)
    expect("ACMSG_IB_WORN", 1)
end

function cases.ap_worn_after_login_combat()
    AP.forgeEquip = {}
    AP:SetSetting("ibAutoEquip", true)
    _FireEvent("PLAYER_LOGIN")
    _FireEvent("PLAYER_ENTERING_WORLD")
    ticks(50)
    _IN_COMBAT = true
    _FireEvent("PLAYER_REGEN_DISABLED")
    ticks(25)
    expect("ACMSG_IB_WORN", 0)
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(130)
    expect("ACMSG_IB_WORN", 1)
end

function cases.ap_bid_same_lot_after_send()
    local eng = startBid()
    nativeWhisper("AH_BID", "7001\t500000")
    fireReply("AH_R", "BID\t1\tOK\t7001\tbuyout")
    assert(eng.state == "IDLE" and eng.boughtCount == 0 and eng.spentCopper == 0)
end

function cases.ap_bid_ambiguous_receipt()
    local eng = startBid()
    nativeWhisper("AH_BID", "7002\t500000")
    fireReply("AH_R", "BID\t1\tOK")
    assert(eng.state == "IDLE" and eng.boughtCount == 0 and eng.spentCopper == 0)
end

function cases.ap_bid_receipt_for_different_lot()
    local eng = startBid()
    nativeWhisper("AH_BID", "7002\t500000")
    fireReply("AH_R", "BID\t1\tOK\t7002\tbuyout")
    assert(eng.state == "BUY_WAIT_RESULT" and eng.boughtCount == 0)
    fireReply("AH_R", "BID\t1\tOK\t7001\tbuyout")
    assert(eng.boughtCount == 1 and eng.spentCopper == 500000)
end

if not TP then return cases end
TalorianTP_DB.enabled = true
local sc = TP.serverCtrl

local function loginAndOpen(at)
    _FireEvent("ADDON_LOADED", "AttuneParser")
    _FireEvent("ADDON_LOADED", "TalorianTP")
    _FireEvent("PLAYER_LOGIN")
    sc.tal.loaded, sc.ret.loaded, sc.pepe.loaded, sc.pepe.mask = true, true, true, 5
    ticks(at)
    _SENT_SRV, _SENT_ADDON = {}, {}
    SlashCmdList.TALORIANTP("")
    ticks(100)
    expect("ACMSG_GOLDVAULT", 1)
    expect("ACMSG_DUNGEON_LEVEL_INFO_REQUEST", 1)
    expect("ACMSG_AOE_LOOT_TOGGLE", 1)
end

function cases.tp_open_before_login_timer() loginAndOpen(49) end
function cases.tp_open_after_login_timer() loginAndOpen(60) end

function cases.tp_merge_state()
    PrimePepe = {}
    TP.ScheduleRetinueSync(0.65)
    for i = 1, 10 do sc:RequestAllStates(true) end
    ticks(80)
    expect("ACMSG_PRIMERET", 1, "get")
    expect("ACMSG_GOLDVAULT", 1)
    expect("ACMSG_TALORIAN", 1, "get")
    expect("ACMSG_PEPE", 1, "req")
    sc:RequestAllStates(false)
    ticks(80)
    expect("ACMSG_AOE_LOOT_TOGGLE", 1)
    sc:RequestAllStates(true)
    ticks(80)
    expect("ACMSG_AOE_LOOT_TOGGLE", 2)
end

function cases.tp_skip_arrived_state()
    PrimePepe = {}
    sc:RequestAllStates(false)
    sc.gv.loaded, sc.dung.tierLoaded, sc.dung.aoeLoaded = true, true, true
    ticks(60)
    expect("ACMSG_PEPE", 1, "req")
    expect("ACMSG_GOLDVAULT", 0)
    expect("ACMSG_DUNGEON_LEVEL_INFO_REQUEST", 0)
    expect("ACMSG_AOE_LOOT_TOGGLE", 0)
end

function cases.tp_zone_filters()
    local count = 0
    for _, heavy in ipairs({false, true, false}) do
        for _, green in ipairs({true, false}) do
            AP:SetSetting("excludeHeavyQuests", heavy)
            AP:SetSetting("excludeGreen", green)
            for _, k in ipairs({"RAID_DESTS", "DUNGEONS_WOTLK", "DUNGEONS_TBC", "DUNGEONS_VANILLA"}) do
                for _, dest in ipairs(TP._ns[k]) do
                    if dest.attune then
                        count = count + 1
                        local a = TP.GetZoneAnalysisCached(dest, 1, AP, nil, false)
                        local b = AP:GetZoneAnalysis(dest.attune, {diffId = 1, isRaid = dest.isRaid,
                            exp = dest.exp, scope = "hero", excludeHeavyQuests = heavy, excludeGreen = green})
                        assert(a.totalPool == b.totalPool, dest.name .. " " .. a.totalPool .. "/" .. b.totalPool)
                    end
                end
            end
        end
    end
    assert(count > 0)
end

function cases.tp_no_companion()
    GetNumCompanions = function() return 0 end
    sc.tal.loaded, sc.tal.mask = true, 7
    assert(not TP:TriggerBufferAutoCast("slash"))
    ticks(50)
    expect("ACMSG_TALORIAN", 0, "buff")
end

local function summon()
    local calls = 0
    GetNumCompanions = function() return 1 end
    GetCompanionInfo = function() return 1, "Талориан", 91200, nil, false end
    CallCompanion = function() calls = calls + 1 end
    sc.tal.loaded, sc.tal.mask = true, 7
    sc.ret.loaded, sc.ret.near[2] = true, false
    assert(TP:TriggerBufferAutoCast("slash"))
    assert(TP:TriggerBufferAutoCast("slash"))
    assert(calls == 1)
    expect("ACMSG_TALORIAN", 0, "buff")
end

function cases.tp_summon_confirmed()
    summon()
    ticks(20)
    expect("ACMSG_TALORIAN", 0, "buff")
    sc.ret.near[2] = true
    ticks(40)
    expect("ACMSG_TALORIAN", 1, "buff")
end

function cases.tp_summon_expired()
    summon()
    sc.ret.near[2] = true
    _TickAll(4.5)
    expect("ACMSG_TALORIAN", 0, "buff")
end

function cases.tp_summon_combat()
    summon()
    _IN_COMBAT = true
    _FireEvent("PLAYER_REGEN_DISABLED")
    sc.ret.near[2] = true
    ticks(10)
    _IN_COMBAT = false
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(50)
    expect("ACMSG_TALORIAN", 0, "buff")
end

local function manualGossip(keepShift)
    UnitExists = function(u) return u == "target" or u == "npc" end
    UnitName = function(u)
        if u == "player" then return "TestHero" elseif UnitExists(u) then return "Талориан" end
    end
    UnitIsPlayer = function() return false end
    UnitGUID = function(u) return UnitExists(u) and "0xF1300007A1200001" or "0x0000000000000001" end
    local sel, closed, shift = nil, 0, true
    SelectGossipOption = function(i) sel = i end
    CloseGossip = function() closed = closed + 1 end
    IsShiftKeyDown = function() return shift end
    sc.tal.loaded, sc.tal.mask = true, 7
    sc.ret.loaded, sc.ret.near[2] = true, true
    GetGossipOptions = function() return "Телепорт", "gossip", "Баффер", "gossip", "Банк", "gossip" end
    TP:OpenUI(1)
    local btn
    for _, v in ipairs(TalorianMainFrame.modeBtns) do if v.id == "buffer" then btn = v end end
    assert(btn)
    btn._scripts.PostClick(btn, "LeftButton", false)
    shift = keepShift
    ticks(20)
    _FireEvent("GOSSIP_SHOW")
    assert(sel == 2)
    shift = false
    _FireEvent("GOSSIP_SHOW")
    assert(closed == 0)
    expect("ACMSG_TALORIAN", 0, "buff")
end

function cases.tp_shift_released() manualGossip(false) end
function cases.tp_shift_held() manualGossip(true) end

function cases.tp_partial_login_reopen()
    _FireEvent("ADDON_LOADED", "AttuneParser")
    _FireEvent("ADDON_LOADED", "TalorianTP")
    _FireEvent("PLAYER_LOGIN")
    _FireEvent("PLAYER_ENTERING_WORLD")
    ticks(120)
    SlashCmdList.TALORIANTP("")
    ticks(80)
    fireReply("GOLDVAULT", "BAL\t42")
    fireReply("DUNGEON_LEVEL_INFO_RESPONSE", "3")
    assert(sc.gv.loaded and sc.dung.tierLoaded and not sc.ret.loaded)
    TalorianMainFrame:Hide()
    _SENT_SRV, _SENT_ADDON = {}, {}
    SlashCmdList.TALORIANTP("")
    ticks(100)
    expect("ACMSG_TALORIAN", 1, "get")
    expect("ACMSG_PRIMERET", 1, "get")
    expect("ACMSG_PEPE", 1, "req")
    expect("ACMSG_GOLDVAULT", 0)
    expect("ACMSG_DUNGEON_LEVEL_INFO_REQUEST", 0)
    expect("ACMSG_AOE_LOOT_TOGGLE", 0)
end

function cases.tp_raid_info_shared()
    local n = 0
    RequestRaidInfo = function() n = n + 1 end
    _FireEvent("PLAYER_LOGIN")
    _FireEvent("PLAYER_ENTERING_WORLD")
    _FireEvent("ZONE_CHANGED_NEW_AREA")
    assert(n == 1, "Two raid lock requests on login")
    ticks(160)
    _FireEvent("ZONE_CHANGED_NEW_AREA")
    assert(n == 2)
end

function cases.tp_top_tooltip_dwell()
    TalorianTP_ToggleTopWindow()
    ticks(40)
    _SENT_SRV, _SENT_ADDON = {}, {}
    for i = 1, 10 do
        local r = TalorianTopFrame.rows[i]
        r.rowData = {kind = "item", itemId = 98000 + i, statusText = "Item", statsText = "Stats", sources = {}}
        r._scripts.OnEnter(r)
        _TickAll(0.05)
        if i ~= 10 then r._scripts.OnLeave(r) end
    end
    ticks(90)
    expect("ACMSG_ATC_ITEM", 1)
    expect("ACMSG_ATC_ITEM", 1, "98010")
end

local function nativeStateReads()
    SendAddonMessage("ACMSG_PRIMERET", "get", "WHISPER", "TestHero")
    SendServerMessage("ACMSG_TALORIAN", "get")
    SendAddonMessage("ACMSG_GOLDVAULT", "get", "WHISPER", "TestHero")
    SendAddonMessage("ACMSG_PEPE", "req", "WHISPER", "TestHero")
    SendAddonMessage("ACMSG_DUNGEON_LEVEL_INFO_REQUEST", "", "WHISPER", "TestHero")
    SendAddonMessage("ACMSG_AOE_LOOT_TOGGLE", "", "WHISPER", "TestHero")
end

local function checkStateReads()
    ticks(80)
    expect("ACMSG_PRIMERET", 1, "get")
    expect("ACMSG_TALORIAN", 1, "get")
    expect("ACMSG_GOLDVAULT", 1, "get")
    expect("ACMSG_PEPE", 1, "req")
    expect("ACMSG_DUNGEON_LEVEL_INFO_REQUEST", 1, "")
    expect("ACMSG_AOE_LOOT_TOGGLE", 1, "")
end

function cases.tp_native_state_first()
    nativeStateReads()
    sc:RequestAllStates(false)
    checkStateReads()
end

function cases.tp_native_during_state_queue()
    sc:RequestAllStates(false)
    nativeStateReads()
    checkStateReads()
end

function cases.tp_actions_are_not_reads()
    SendServerMessage("ACMSG_TALORIAN", "buff")
    SendAddonMessage("ACMSG_PRIMERET", "set:2:1", "WHISPER", "TestHero")
    SendAddonMessage("ACMSG_PEPE", "off", "WHISPER", "TestHero")
    SendAddonMessage("ACMSG_AOE_LOOT_TOGGLE", "1", "WHISPER", "TestHero")
    sc:RequestAllStates(false)
    checkStateReads()
end

function cases.tp_retinue_trigger_after_read()
    -- Both calls have the same GetTime(). The earlier one cannot confirm
    -- an action that has not happened yet.
    SendAddonMessage("ACMSG_PRIMERET", "get", "WHISPER", "TestHero")
    TP.ScheduleRetinueSync(0.55)
    ticks(40)
    expect("ACMSG_PRIMERET", 2, "get")
end

function cases.tp_pepe_arrived_while_queued()
    sc:RequestAllStates(false)
    PrimePepe = {cur = 1, mask = 3, sel = 1}
    ticks(80)
    expect("ACMSG_PEPE", 0, "req")
    assert(sc.pepe.loaded and sc.pepe.mask == 3)
end

local function staleRetinueReply(readFirst)
    if readFirst then SendAddonMessage("ACMSG_PRIMERET", "get", "WHISPER", "TestHero") end
    summon()
    ticks(1)
    if not readFirst then SendAddonMessage("ACMSG_PRIMERET", "get", "WHISPER", "TestHero") end
    ticks(1)
    fireReply("PRIMERET", "0\t4\t3\t2\t1\t0\t0\t0\t0\t1\t1")
    ticks(28)
    expect("ACMSG_PRIMERET", 2, "get")
    expect("ACMSG_TALORIAN", 0, "buff")
    fireReply("PRIMERET", "0\t4\t3\t2\t1\t0\t0\t1\t0\t1\t1")
    ticks(20)
    expect("ACMSG_TALORIAN", 1, "buff")
end

function cases.tp_summon_stale_reply() staleRetinueReply(true) end
function cases.tp_summon_early_native_read() staleRetinueReply(false) end

function cases.tp_summon_immediate_reply()
    summon()
    ticks(2)
    fireReply("PRIMERET", "0\t4\t3\t2\t1\t0\t0\t1\t0\t1\t1")
    ticks(40)
    expect("ACMSG_PRIMERET", 0, "get")
    expect("ACMSG_TALORIAN", 1, "buff")
end

function cases.tp_summary_then_top()
    AP:RequestServerSync(true)
    ticks(35)
    AP:RequestServerSync(true, {tab = "top"})
    ticks(190)
    expect("ACMSG_ATC_SUMMARY", 1)
    expect("ACMSG_PETLOOT", 1, "state")
    expect("ACMSG_WH_SYNC", 1)
end

local function topThenSummary(delayTicks)
    AP:OpenUI("summary")
    TalorianTP_ToggleTopWindow()
    ticks(120)
    _SENT_SRV, _SENT_ADDON = {}, {}
    local button
    for _, region in ipairs(_REGIONS) do
        if region._parent._parent == TalorianTopFrame and region._text:find("Синхронизировать с сервером", 1, true) then
            button = region._parent
        end
    end
    assert(button, "Missing Top sync button")
    button._scripts.OnClick(button, "LeftButton")
    ticks(delayTicks)
    clickButton("Обновить данные", 1)
    ticks(210)
    for _, op in ipairs({"ATC_SUMMARY", "ATC_ZONES", "PETLOOT", "FORGE_SYNC", "ATTUNE_STATS_REQUEST",
                         "WH_SYNC", "WB_CD", "ATM_LIST", "ATZ_LIST", "AS_REQ", "ATTUNE_SYNC"}) do
        expect("ACMSG_" .. op, 1)
    end
end

function cases.tp_top_then_ap_summary() topThenSummary(30) end
function cases.tp_top_then_ap_summary_late() topThenSummary(47) end

function cases.tp_forced_while_native_replies()
    sc:RequestAllStates(true)
    fireReply("TALORIAN_STATE", "7 1")
    fireReply("GOLDVAULT", "BAL\t42")
    fireReply("PEPE_STATE", "1 3 2 2")
    fireReply("DUNGEON_LEVEL_INFO_RESPONSE", "3")
    fireReply("AOE_LOOT_TOGGLE", "1")
    fireReply("PRIMERET", "0\t4\t3\t2\t1\t0\t0\t0\t0\t1\t1")
    ticks(80)
    assert(#_SENT_ADDON + #_SENT_SRV == 0)
    assert(sc.tal.mask == 7 and sc.gv.balance == 42 and sc.pepe.sel == 2 and sc.dung.tier == 3 and sc.dung.aoeLoot)
end

function cases.tp_forced_after_reply()
    sc:RequestAllStates(false)
    fireReply("GOLDVAULT", "BAL\t42")
    sc:RequestAllStates(true)
    ticks(80)
    expect("ACMSG_GOLDVAULT", 1, "get")
end

function cases.tp_bad_state_is_not_a_reply()
    sc:RequestAllStates(false)
    fireReply("GOLDVAULT", "BAL\t?")
    fireReply("TALORIAN_STATE", "missing")
    ticks(80)
    assert(not sc.gv.loaded and not sc.tal.loaded)
    expect("ACMSG_TALORIAN", 1, "get")
    expect("ACMSG_GOLDVAULT", 1, "get")
end

function cases.tp_disabled_login()
    local raids = 0
    RequestRaidInfo = function() raids = raids + 1 end
    TalorianTP_DB.enabled = false
    _FireEvent("ADDON_LOADED", "AttuneParser")
    _FireEvent("ADDON_LOADED", "TalorianTP")
    _FireEvent("PLAYER_LOGIN")
    _FireEvent("PLAYER_ENTERING_WORLD")
    _FireEvent("ZONE_CHANGED_NEW_AREA")
    ticks(150)
    assert(raids == 1)
    for _, op in ipairs({"PRIMERET", "PEPE", "TALORIAN", "ATC_ZONE"}) do expect("ACMSG_" .. op, 0) end
end

function cases.tp_disabled_manual_refresh()
    TalorianTP_DB.enabled = false
    sc:RequestAllStates(true)
    checkStateReads()
end

function cases.tp_native_tier_and_same_value()
    nativeWhisper("DUNGEON_LEVEL_SET", 2)
    for i = 1, 10 do sc:SetDungeonTier(2) end
    expect("ACMSG_DUNGEON_LEVEL_SET", 1)
    sc:SetDungeonTier(3)
    sc:SetDungeonTier(2)
    expect("ACMSG_DUNGEON_LEVEL_SET", 3)
end

function cases.tp_mplus_tier_cooldown()
    MPlusV3 = {on = true}
    GetDungeonDifficulty = function() return 3 end
    assert(sc:SetDungeonTier(2))
    assert(not sc:SetDungeonTier(3) and sc.dung.tier == 2)
    ticks(6)
    assert(sc:SetDungeonTier(3))
    expect("ACMSG_MPLUS_DLEVEL", 1, "2")
    expect("ACMSG_MPLUS_DLEVEL", 1, "3")
end

function cases.tp_mythic_off_never_enables()
    sc.dung.mythic = true
    local level = 3
    GetDungeonDifficulty = function() return level end
    SetDungeonDifficulty = function(d) level = d end
    assert(sc:ToggleMythic())
    ticks(30)
    assert(level == 1 and not sc.dung.mythic)
    expect("ACMSG_MPLUS_EPIC", 0)
end

function cases.tp_mythic_native_success()
    GetDungeonDifficulty = function() return _DUNGEON_DIFF or 1 end
    assert(sc:ToggleMythic())
    ticks(30)
    assert(sc.dung.mythic)
    expect("ACMSG_MPLUS_EPIC", 0)
end

local function delayedDifficulty()
    GetDungeonDifficulty = function() return 1 end
    SetDungeonDifficulty = function() end
    assert(sc:ToggleMythic())
end

function cases.tp_mythic_fallback()
    delayedDifficulty()
    ticks(4)
    expect("ACMSG_MPLUS_EPIC", 0)
    ticks(35)
    expect("ACMSG_MPLUS_EPIC", 1, "1")
    assert(not sc.dung.mythic)
end

function cases.tp_mythic_combat_before_fallback()
    delayedDifficulty()
    _IN_COMBAT = true
    ticks(10)
    assert(not sc.dung.mythic)
    _IN_COMBAT = false
    ticks(20)
    expect("ACMSG_MPLUS_EPIC", 0)
end

function cases.tp_mythic_cancel_before_fallback()
    delayedDifficulty()
    ticks(1)
    assert(sc:ToggleMythic())
    ticks(30)
    expect("ACMSG_MPLUS_EPIC", 0)
end

function cases.tp_mythic_rejected()
    SetDungeonDifficulty = function() return false end
    assert(not sc:ToggleMythic() and not sc.dung.mythic)
    ticks(30)
    expect("ACMSG_MPLUS_EPIC", 0)
end

function cases.tp_pepe_burst_and_order()
    for i = 1, 10 do sc:SendPepeQueued("perks:3") end
    sc:SendPepeQueued("off")
    sc:SendPepeQueued("set:1")
    sc:SendPepeQueued("perks:3")
    ticks(90)
    expect("ACMSG_PEPE", 4)
    for i, body in ipairs({"perks:3", "off", "set:1", "perks:3"}) do assert(_SENT_ADDON[i].body == body) end
end

function cases.tp_pepe_delayed_req()
    AP._whisperHoldUntil = GetTime() + 1
    for i = 1, 10 do sc:SendPepeQueued("req") end
    nativeWhisper("PEPE", "req")
    ticks(80)
    expect("ACMSG_PEPE", 1, "req")
end

function cases.tp_pepe_full_queue()
    AP._whisperHoldUntil = GetTime() + 2
    for i = 1, 12 do assert(sc:SendPepeQueued("perks:" .. i)) end
    assert(not sc:SendPepeQueued("off"))
    ticks(110)
    expect("ACMSG_PEPE", 12)
end

function cases.tp_retinue_change_cooldown()
    local old = sc.ret.slots[2] or 0
    for i = 1, 10 do sc:CycleRetinueSlot(2) end
    assert(sc.ret.slots[2] == (old + 1) % 5)
    expect("ACMSG_PRIMERET", 1)
    ticks(3)
    sc:CycleRetinueSlot(2)
    expect("ACMSG_PRIMERET", 2)
end

function cases.tp_tal_buff_and_auto()
    for i = 1, 10 do sc:CastTalBuffNow() end
    expect("ACMSG_TALORIAN", 1, "buff")
    for i = 1, 10 do sc:SetTalAuto(true) end
    sc:SetTalAuto(false)
    expect("ACMSG_TALORIAN", 1, "auto:1")
    expect("ACMSG_TALORIAN", 1, "auto:0")
end

function cases.tp_gold_and_settings_send_failure()
    GetMoney = function() return 500000 end
    local send = SendAddonMessage
    SendAddonMessage = function() return false end
    sc.dung.tier, sc.dung.aoeLoot = 1, false
    assert(not sc:GoldVaultTransfer("dep", 10000))
    assert(not sc:SetDungeonTier(3) and sc.dung.tier == 1)
    assert(not sc:ToggleAoELoot() and not sc.dung.aoeLoot)
    SendAddonMessage = send
    assert(not sc:GoldVaultTransfer("unknown", 10000))
    assert(sc:GoldVaultTransfer("dep", 10000))
    assert(not sc:GoldVaultTransfer("dep", 10000))
    expect("ACMSG_GOLDVAULT", 1, "dep:10000")
end

function cases.tp_reset_cooldown()
    local calls = 0
    SendChatMessage = function(s, channel)
        assert(s == ".in un all" and channel == "SAY")
        calls = calls + 1
    end
    for i = 1, 10 do TalorianTP_ResetAllCD() end
    assert(calls == 1)
    ticks(11)
    TalorianTP_ResetAllCD()
    assert(calls == 2)
end

local function prepareBuild()
    PearkProgress = {[101] = {active = true}, [102] = {active = true}}
    sc:CaptureBuildPreset(1, "Test")
    PearkProgress[101].active, PearkProgress[102].active = false, false
end

function cases.tp_build_repeated_start()
    prepareBuild()
    for i = 1, 10 do sc:ApplyBuildPreset(1) end
    ticks(40)
    expect("ACMSG_PERK_ACTIVATE", 1, "101")
    expect("ACMSG_PERK_ACTIVATE", 1, "102")
end

function cases.tp_build_state_changed()
    prepareBuild()
    sc:ApplyBuildPreset(1)
    PearkProgress[101].active, PearkProgress[102].active = true, true
    ticks(40)
    expect("ACMSG_PERK_ACTIVATE", 1)
end

function cases.tp_build_failure_stops()
    prepareBuild()
    local count = 0
    SendServerMessage = function() count = count + 1; return false end
    assert(not sc:ApplyBuildPreset(1))
    ticks(40)
    assert(count == 1)
end

function cases.tp_pepe_preset_burst()
    PrimePepe = {cur = 0, mask = 3, sel = 1, slots = 2}
    for i = 1, 10 do assert(sc:ApplyPepePreset("merchant")) end
    ticks(80)
    expect("ACMSG_PEPE", 2)
    assert(_SENT_ADDON[1].body:find("^set:") and _SENT_ADDON[2].body:find("^perks:"))
end

function cases.tp_pepe_held_native_req()
    AP._whisperHoldUntil = GetTime() + 8
    for i = 1, 10 do sc:SendPepeQueued("req") end
    nativeWhisper("PEPE", "req")
    ticks(110)
    expect("ACMSG_PEPE", 1, "req")
end

local function merchantFailure(hold)
    TalorianTP_DB.serverCtrl = {autoPepeMerchant = true, pepePresets = {merchant = {skin = 1, mask = 2}}}
    sc.pepe.mask, sc.pepe.sel, sc.pepe.cur, sc.pepe.slots = 7, 1, 1, 3
    _FireEvent("MERCHANT_SHOW")
    ticks(10)
    local send = SendAddonMessage
    if hold then AP._whisperHoldUntil = GetTime() + 0.6 end
    SendAddonMessage = function() return false end
    _FireEvent("MERCHANT_CLOSED")
    ticks(12)
    local db = TalorianTP_DB.serverCtrl
    assert(sc.pepe.lastMerchSwap == 1 and db.pendingMerchRestoreByChar[db._charKey].mask == 1)
    SendAddonMessage = send
    _FireEvent("PLAYER_REGEN_ENABLED")
    ticks(20)
    expect("ACMSG_PEPE", 1, "perks:2")
    expect("ACMSG_PEPE", 1, "perks:1")
    assert(sc.pepe.lastMerchSwap == nil and sc.pepe.sel == 1)
end

function cases.tp_merchant_direct_failure() merchantFailure(false) end
function cases.tp_merchant_queued_failure() merchantFailure(true) end

function cases.tp_buff_separate_from_auto()
    sc:CastTalBuffNow()
    sc:SetTalAuto(true)
    sc:CastTalBuffNow()
    expect("ACMSG_TALORIAN", 1, "buff")
    ticks(13)
    sc:CastTalBuffNow()
    expect("ACMSG_TALORIAN", 2, "buff")
end

function cases.tp_build_spec_native_first()
    local active, currency = 3, 2
    C_Talent = {
        GetActiveTalentGroup = function() return active end,
        GetSelectedCurrency = function() return currency end,
        SetActiveTalentGroup = function(id)
            SendServerMessage("ACMSG_ACTIVATE_SPEC", id .. ":" .. (currency - 1))
        end,
    }
    sc:CaptureBuildPreset(1, "Test")
    active = 1
    C_Talent.SetActiveTalentGroup(3)
    for i = 1, 10 do sc:ApplyBuildPreset(1) end
    expect("ACMSG_ACTIVATE_SPEC", 1, "3:1")
    currency = 3
    sc:ApplyBuildPreset(1)
    expect("ACMSG_ACTIVATE_SPEC", 1, "3:2")
end

function cases.tp_aoe_silent_native_read_only_once()
    SendAddonMessage("ACMSG_AOE_LOOT_TOGGLE", "", "WHISPER", "TestHero")
    ticks(70)
    sc:RequestAllStates(false)
    ticks(80)
    expect("ACMSG_AOE_LOOT_TOGGLE", 1, "")
    sc:RequestAllStates(true)
    ticks(80)
    expect("ACMSG_AOE_LOOT_TOGGLE", 2, "")
end

function cases.tp_aoe_timeout_is_not_success()
    assert(sc:ToggleAoELoot())
    for i = 1, 10 do sc:ToggleAoELoot() end
    ticks(25)
    expect("ACMSG_AOE_LOOT_TOGGLE", 1)
    assert(not sc.dung.aoeLoaded and sc.dung.aoeLoot == nil)
    assert(sc.statusLine:find("подтверд", 1, true))
end

function cases.tp_aoe_confirm_and_reject()
    fireReply("AOE_LOOT_TOGGLE", "0")
    sc:ToggleAoELoot()
    fireReply("AOE_LOOT_TOGGLE", "1")
    ticks(24)
    assert(sc.dung.aoeLoot == true)
    sc:ToggleAoELoot()
    fireReply("AOE_LOOT_TOGGLE", "1")
    assert(sc.dung.aoeLoot == true and sc.dung.aoeLoaded)
    expect("ACMSG_AOE_LOOT_TOGGLE", 1, "1")
    expect("ACMSG_AOE_LOOT_TOGGLE", 1, "0")
end

function cases.tp_aoe_restore_confirmed_value()
    fireReply("AOE_LOOT_TOGGLE", "0")
    sc:ToggleAoELoot()
    fireReply("AOE_LOOT_TOGGLE", "invalid")
    ticks(25)
    assert(sc.dung.aoeLoot == false)
    fireReply("AOE_LOOT_TOGGLE", "1")
    assert(sc.dung.aoeLoot == true)
end

local function captureDualSpec(setter)
    C_Talent = nil
    local active = 2
    GetActiveTalentGroup = function() return active end
    SetActiveTalentGroup = setter
    PearkProgress = {[101] = {active = true}}
    sc:CaptureBuildPreset(1, "Dual")
    active = 1
    PearkProgress[101].active = false
    return function() active = 2 end
end

function cases.tp_dual_spec_wait_before_perk()
    local switches = 0
    local confirm = captureDualSpec(function(group)
        assert(group == 2)
        switches = switches + 1
    end)
    for i = 1, 10 do sc:ApplyBuildPreset(1) end
    ticks(20)
    assert(switches == 1)
    expect("ACMSG_ACTIVATE_SPEC", 0)
    expect("ACMSG_PERK_ACTIVATE", 0)
    confirm()
    ticks(10)
    expect("ACMSG_PERK_ACTIVATE", 1, "101")
end

function cases.tp_spec_no_api_no_blind_message()
    captureDualSpec(nil)
    assert(not sc:ApplyBuildPreset(1))
    ticks(15)
    expect("ACMSG_ACTIVATE_SPEC", 0)
    expect("ACMSG_PERK_ACTIVATE", 0)
end

function cases.tp_spec_timeout_no_wrong_perks()
    local calls = 0
    captureDualSpec(function() calls = calls + 1 end)
    sc:ApplyBuildPreset(1)
    ticks(100)
    assert(calls == 1)
    expect("ACMSG_PERK_ACTIVATE", 0)
    assert(sc.statusLine:find("подтверд", 1, true))
end

function cases.tp_spec_rechecks_current_perk_table()
    local confirm = captureDualSpec(function() end)
    sc:ApplyBuildPreset(1)
    PearkProgress = {[101] = {active = true}, [102] = {active = true}}
    confirm()
    ticks(25)
    expect("ACMSG_PERK_ACTIVATE", 0)
    expect("ACMSG_PERK_DEACTIVATE", 1, "102")
end

function cases.tp_spec_rejected_call()
    captureDualSpec(function() return false end)
    assert(not sc:ApplyBuildPreset(1))
    ticks(20)
    expect("ACMSG_ACTIVATE_SPEC", 0)
    expect("ACMSG_PERK_ACTIVATE", 0)
end

function cases.tp_spec_missing_currency()
    local active = 3
    C_Talent = {GetActiveTalentGroup = function() return active end,
        SetActiveTalentGroup = function() error("currency is missing") end}
    sc:CaptureBuildPreset(1, "Extra")
    active = 1
    assert(not sc:ApplyBuildPreset(1))
    expect("ACMSG_ACTIVATE_SPEC", 0)
end

function cases.tp_spec_expired_confirmation()
    local confirm = captureDualSpec(function() end)
    sc:ApplyBuildPreset(1)
    confirm()
    _TickAll(10)
    ticks(10)
    expect("ACMSG_PERK_ACTIVATE", 0)
end

function cases.tp_spec_wait_for_perks()
    local confirm = captureDualSpec(function() end)
    sc:ApplyBuildPreset(1)
    confirm()
    PearkProgress = nil
    ticks(8)
    expect("ACMSG_PERK_ACTIVATE", 0)
    PearkProgress = {[101] = {active = false}}
    ticks(10)
    expect("ACMSG_PERK_ACTIVATE", 1)
end

local function applyTwoPerks()
    local confirm = captureDualSpec(function() end)
    TalorianTP_DB.serverCtrl.buildPresets[1].pearkSetIds = {101,102}
    PearkProgress[102] = {active = false}
    sc:ApplyBuildPreset(1)
    confirm()
    ticks(4)
    expect("ACMSG_PERK_ACTIVATE", 1)
end

function cases.tp_spec_changes_between_steps()
    applyTwoPerks()
    GetActiveTalentGroup = function() return 1 end
    ticks(12)
    expect("ACMSG_PERK_ACTIVATE", 1)
end

function cases.tp_perks_replaced_between_steps()
    applyTwoPerks()
    PearkProgress = {[101] = {active = true}, [102] = {active = true}}
    ticks(12)
    expect("ACMSG_PERK_ACTIVATE", 1)
end

function cases.tp_aoe_silent_retry_after_refusal()
    fireReply("AOE_LOOT_TOGGLE", "0")
    assert(sc:ToggleAoELoot())
    ticks(1)
    fireReply("AOE_LOOT_TOGGLE", "0")
    assert(not sc:ToggleAoELoot() and not sc.dung.aoeLoot)
    fireReply("AOE_LOOT_TOGGLE", "1")
    assert(sc.dung.aoeLoot and not sc.statusLine:find("прежнее", 1, true))
    expect("ACMSG_AOE_LOOT_TOGGLE", 1)
end

function cases.tp_perk_option_preflight()
    PearkProgress = {[101] = {active = true}}
    sc:CaptureBuildPreset(1, "Option")
    PearkProgress = {[102] = {active = true}}
    PerkInformRequiredTargetOption = {[101] = true}
    PearkTargetOptions = {}
    assert(not sc:ApplyBuildPreset(1))
    ticks(15)
    expect("ACMSG_PERK_DEACTIVATE", 0)
    expect("ACMSG_PERK_ACTIVATE", 0)
    assert(sc.statusLine:find("101", 1, true))
    PearkTargetOptions[101] = 2
    assert(sc:ApplyBuildPreset(1))
    ticks(15)
    expect("ACMSG_PERK_DEACTIVATE", 1)
    expect("ACMSG_PERK_ACTIVATE", 1)
end

function cases.tp_forge_changed_during_preset()
    PRIME_SetForge = {activeTree = 0, branches = {[0] = {tree = 0, v2 = 12, v4 = 34, active = true}}}
    PearkProgress = {[101] = {active = true}}
    sc:CaptureBuildPreset(1, "Forge")
    PearkProgress[101].active = false
    PRIME_SetForge.branches[0].v2 = 1
    assert(sc:ApplyBuildPreset(1))
    PRIME_SetForge.branches[0].v2 = 12
    ticks(15)
    expect("ACMSG_PERK_ACTIVATE", 1)
    expect("ACMSG_SFORGE_APPLY", 0)
end

function cases.tp_spec_cache_not_ready()
    GetActiveTalentGroup = function() return 2 end
    C_Talent = {GetActiveTalentGroup = function() return 1 end, GetSpecInfoCache = function() end}
    local preset = sc:CaptureBuildPreset(1, "Native")
    assert(preset.specGroup == 2)
end

function cases.tp_repeated_perk_ids()
    PearkProgress = {[101] = {active = true}}
    local preset = sc:CaptureBuildPreset(1, "Duplicate")
    preset.pearkSetIds = {"101", 101, 101}
    PearkProgress[101].active = false
    assert(sc:ApplyBuildPreset(1))
    ticks(30)
    expect("ACMSG_PERK_ACTIVATE", 1)
end

function cases.tp_malformed_preset_stops_before_send()
    PearkProgress = {[101] = {active = true}, [102] = {active = true}}
    local preset = sc:CaptureBuildPreset(1, "Broken")
    for _, invalid in ipairs({{[1] = 101, [3] = 102}, "wrong", {101, -5}, {101, {}}}) do
        preset.pearkSetIds = invalid
        assert(not sc:ApplyBuildPreset(1))
        ticks(10)
    end
    expect("ACMSG_PERK_DEACTIVATE", 0)
    expect("ACMSG_PERK_ACTIVATE", 0)
end

return cases
