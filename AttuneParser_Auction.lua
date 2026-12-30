-- AttuneParser_Auction.lua - Серверный сканер аукциона и самодостаточный помощник автовыкупа (PrimeAH + 3.3.5)
local AP = rawget(_G, "AttuneParser")
if not AP then return end

local PS = AP.Skin
local ItemColorName = AP.ItemColorName
local math_floor = math.floor

local function FormatCoinsPlain(c)
    c = tonumber(c) or 0
    if c <= 0 then return "-" end
    local g = math_floor(c / 10000)
    local s = math_floor((c % 10000) / 100)
    if g > 0 then
        return string.format("%d зол. %d сер.", g, s)
    end
    return string.format("%d сер. %d мед.", s, c % 100)
end

local TAG_BACKDROP = {
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 8, edgeSize = 8,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
}

---------------------------------------------------------------------------
-- 2A. Серверный сканер аукциона и безопасный автовыкуп (PrimeAH + 3.3.5)
---------------------------------------------------------------------------
do
    local math_max = math.max
    local math_min = math.min
    local AH_GAP = 0.34
    local AH_BUSY_RETRY = 0.40
    local AH_TIMEOUT = 6.0
    local LOT_LIFETIME = 6.0

    -- PrimeAH may buy the same lot while the local queue is waiting for
    -- its next send slot. Never count that purchase as our own.
    local nativeBids = {}
    local function ObserveNativeBid(_, body, now)
        if type(body) ~= "string" then return end
        local id = tonumber(body:match("^(%d+)\t"))
        if not id then return end
        for lot, deadline in pairs(nativeBids) do
            if now >= deadline then nativeBids[lot] = nil end
        end
        nativeBids[id] = now + LOT_LIFETIME
        local engine = AP.aucEngine
        local bid = engine and engine.state == "BUY_WAIT_RESULT" and engine.pendingBid
        if bid then
            bid.concurrent = true
            if bid.lot and bid.lot.id == id then bid.sameLot = true end
        end
    end
    AP:RegisterCallback("NATIVE_AUCTION_BID", ObserveNativeBid)
    local QMASK_ATTUNE = 124 -- q=2..6 (Необычное..Артефакт; серые и белые не поглощаются)
    local QMASK_RECIPE = 126 -- q=1..6 (включая обычные белые рецепты q=1)

    local CLASS_ARMOR_INFO = {
        WARRIOR     = { sub = 4, name = "Латы" },
        PALADIN     = { sub = 4, name = "Латы" },
        DEATHKNIGHT = { sub = 4, name = "Латы" },
        HUNTER      = { sub = 3, name = "Кольчуга" },
        SHAMAN      = { sub = 3, name = "Кольчуга" },
        ROGUE       = { sub = 2, name = "Кожа" },
        DRUID       = { sub = 2, name = "Кожа" },
        DEMONHUNTER = { sub = 2, name = "Кожа" },
        MAGE        = { sub = 1, name = "Ткань" },
        PRIEST      = { sub = 1, name = "Ткань" },
        WARLOCK     = { sub = 1, name = "Ткань" },
    }

    local function SplitTab(s)
        local t, i = {}, 1
        s = tostring(s or "")
        while true do
            local j = string.find(s, "\t", i, true)
            if not j then t[#t + 1] = string.sub(s, i); break end
            t[#t + 1] = string.sub(s, i, j - 1)
            i = j + 1
        end
        return t
    end

    local function GetOpenAuctionKind()
        local pf = rawget(_G, "PrimeAuctionHouseFrame")
        if pf and pf:IsShown() then return "prime", pf end
        local af = rawget(_G, "AuctionFrame")
        if af and af:IsShown() then return "blizz", af end
        return nil, nil
    end

    local eng = {
        state = "IDLE", -- IDLE | WAIT_HELLO | SCANNING | BUY_FETCH_LOTS | BUY_SEND_BID | BUY_WAIT_RESULT | BLIZZ_BUY
        seq = 900000,
        curSeq = nil,
        lastSendAt = -10,
        waitUntil = 0,
        timeoutAt = 0,
        waitHelloGoal = nil,
        retries = 0,

        -- Scan state
        scanPasses = {},
        scanPassIdx = 0,
        rawByKey = {},
        scanForgeMap = {},
        scanResults = nil,
        hasScan = false,
        scanTime = 0,

        -- Buy queue state
        buyQueue = {},
        buyIdx = 0,
        buyTotal = 0,
        singleMode = false,
        singleTargetMax = nil,
        curItem = nil,
        fetchedLots = nil,
        pendingBid = nil,
        pendingBlizzBuy = nil,

        -- Session accounting & anti-dup
        sessionBought = {},
        boughtLotIds = {},
        sessionSkipped = {},
        failedLotIds = {},
        boughtCount = 0,
        spentCopper = 0,
        pendingSpentCopper = 0,
        gainedStats = 0,
        skippedCount = 0,
        failedCount = 0,
        statusText = "",
        lastErr = nil,
    }
    AP.aucEngine = eng

    local FireEngineUpdate

    local function NextSeq()
        eng.seq = (eng.seq or 900000) + 1
        return eng.seq
    end

    local function NextSafeSendAt()
        local base = math_max(eng.lastSendAt or 0, AP._lastAddonWhispAt or 0) + AH_GAP
        local hold = AP._whisperHoldUntil or 0
        return (hold > base) and hold or base
    end

    local function SendAH(op, ...)
        local args = { ... }
        for i = 1, #args do args[i] = tostring(args[i] or "") end
        local body = table.concat(args, "\t")
        if not AP.SendServerWhisp("ACMSG_AH_" .. op, body) then return false end
        eng.lastSendAt = GetTime()
        return true
    end

    local function GetAutoBuyOpts(moneyOverride)
        local maxG = tonumber(AP:GetSetting("aucMaxPriceGold")) or 0
        local gpsG = tonumber(AP:GetSetting("aucMaxPerStatGold")) or 0
        local resG = tonumber(AP:GetSetting("aucReserveGold")) or 0
        return {
            maxPriceCopper = (maxG > 0) and math_floor(maxG * 10000 + 0.5) or 0,
            maxPerStatCopper = (gpsG > 0) and math_floor(gpsG * 10000 + 0.5) or 0,
            reserveCopper = (resG > 0) and math_floor(resG * 10000 + 0.5) or 0,
            buyNew = AP:GetSetting("aucBuyNew") ~= false,
            buyForge = AP:GetSetting("aucBuyForge") ~= false,
            buyToTitan = AP:GetSetting("aucBuyToTitan") == true,
            buyRecipes = AP:GetSetting("aucBuyRecipes") == true,
            skipOwned = AP:GetSetting("aucSkipOwned") ~= false,
            money = moneyOverride,
            sessionBought = eng.sessionBought,
            boughtLotIds = eng.boughtLotIds,
            sessionSkipped = eng.sessionSkipped,
        }
    end
    eng.GetAutoBuyOpts = GetAutoBuyOpts

    local CLASS_WEP_PASS1 = {
        WARRIOR     = "2:0:-1,2:4:-1,2:7:-1,2:13:-1,2:15:-1",
        PALADIN     = "2:0:-1,2:4:-1,2:7:-1",
        DEATHKNIGHT = "2:0:-1,2:4:-1,2:7:-1",
        HUNTER      = "2:0:-1,2:7:-1,2:13:-1,2:15:-1",
        SHAMAN      = "2:0:-1,2:4:-1,2:13:-1,2:15:-1",
        ROGUE       = "2:0:-1,2:4:-1,2:7:-1,2:13:-1,2:15:-1",
        DRUID       = "2:4:-1,2:13:-1,2:15:-1",
        DEMONHUNTER = "2:0:-1,2:7:-1,2:13:-1,2:15:-1",
        PRIEST      = "2:4:-1,2:15:-1,2:19:-1",
        MAGE        = "2:7:-1,2:15:-1,2:19:-1",
        WARLOCK     = "2:7:-1,2:15:-1,2:19:-1",
    }
    local CLASS_WEP_PASS2 = {
        WARRIOR     = "2:1:-1,2:5:-1,2:6:-1,2:8:-1,2:10:-1,2:2:-1,2:3:-1,2:16:-1,2:18:-1",
        PALADIN     = "2:1:-1,2:5:-1,2:6:-1,2:8:-1",
        DEATHKNIGHT = "2:1:-1,2:5:-1,2:6:-1,2:8:-1",
        HUNTER      = "2:1:-1,2:6:-1,2:8:-1,2:10:-1,2:2:-1,2:3:-1,2:16:-1,2:18:-1",
        SHAMAN      = "2:1:-1,2:5:-1,2:10:-1",
        ROGUE       = "2:2:-1,2:3:-1,2:16:-1,2:18:-1",
        DRUID       = "2:5:-1,2:6:-1,2:10:-1",
        DEMONHUNTER = "2:0:-1,2:7:-1,2:13:-1",
        PRIEST      = "2:10:-1",
        MAGE        = "2:10:-1",
        WARLOCK     = "2:10:-1",
    }
    local CLASS_SHIELD_OK = { WARRIOR = true, PALADIN = true, SHAMAN = true }
    local CLASS_RELIC_SUB = { PALADIN = 7, DRUID = 8, SHAMAN = 9, DEATHKNIGHT = 10 }

    local function BuildScanPasses()
        local cls = (type(UnitClass) == "function") and select(2, UnitClass("player")) or nil
        local ai = cls and CLASS_ARMOR_INFO[cls] or nil
        local wantNew = AP:GetSetting("aucBuyNew") ~= false
        local wantForge = AP:GetSetting("aucBuyForge") ~= false
        local wantTitan = AP:GetSetting("aucBuyToTitan") == true
        local wantRecipes = AP:GetSetting("aucBuyRecipes") == true
        local wantGear = wantNew or wantForge or wantTitan or (not wantRecipes)
        local passes = {}
        if wantGear then
            passes[#passes + 1] = { label = "Оружие (1H)", filter = (cls and CLASS_WEP_PASS1[cls]) or "2:0:-1,2:4:-1,2:7:-1,2:13:-1,2:15:-1,2:19:-1" }
            passes[#passes + 1] = { label = "Оружие (2H/Дальн.)", filter = (cls and CLASS_WEP_PASS2[cls]) or "2:1:-1,2:5:-1,2:6:-1,2:8:-1,2:10:-1,2:2:-1,2:3:-1,2:16:-1,2:18:-1" }
            if ai then
                passes[#passes + 1] = { label = "Доспехи (" .. ai.name .. ")", filter = "4:" .. ai.sub .. ":-1" }
            else
                passes[#passes + 1] = { label = "Доспехи", filter = "4:-1:-1" }
            end
            local p4 = { "4:0:2", "4:0:11", "4:0:12", "4:0:23", "4:1:16" }
            if not cls or CLASS_SHIELD_OK[cls] then p4[#p4 + 1] = "4:6:-1" end
            if cls and CLASS_RELIC_SUB[cls] then
                p4[#p4 + 1] = "4:" .. CLASS_RELIC_SUB[cls] .. ":-1"
            elseif not cls then
                p4[#p4 + 1] = "4:7:-1"
                p4[#p4 + 1] = "4:8:-1"
                p4[#p4 + 1] = "4:9:-1"
                p4[#p4 + 1] = "4:10:-1"
            end
            passes[#passes + 1] = { label = "Бижутерия / Плащи / Щиты", filter = table.concat(p4, ",") }
        end
        if wantRecipes then
            local profs = (type(AP.GetPlayerProfessions) == "function") and AP:GetPlayerProfessions() or { subs = {}, list = {}, count = 0 }
            if profs.count > 0 then
                local rFilt, rLbls = {}, {}
                for _, rec in ipairs(profs.list) do
                    rFilt[#rFilt + 1] = "9:" .. rec.sub .. ":-1"
                    rLbls[#rLbls + 1] = rec.short
                end
                passes[#passes + 1] = {
                    label = "Рецепты (" .. table.concat(rLbls, "/") .. ")",
                    filter = table.concat(rFilt, ","),
                    qmask = QMASK_RECIPE,
                    isRecipePass = true,
                    profSubs = profs.subs,
                }
            else
                passes[#passes + 1] = {
                    label = "Рецепты",
                    filter = "9:-1:-1",
                    qmask = QMASK_RECIPE,
                    isRecipePass = true,
                }
            end
        end
        return passes
    end

    local aucWarmTip = nil
    local function WarmAHItemEntry(entry)
        if not entry or entry <= 0 then return false end
        if type(GetItemInfo) == "function" and GetItemInfo(entry) then return false end
        if AP.IsInCombat() then
            return false
        end
        if type(AP.IsStoreCacheBusy) == "function" and AP:IsStoreCacheBusy() then return false end
        local pah = rawget(_G, "PrimeAH")
        if type(pah) == "table" and type(pah.CacheItem) == "function" then
            pcall(pah.CacheItem, entry)
            return true
        end
        if not aucWarmTip and type(CreateFrame) == "function" then
            aucWarmTip = CreateFrame("GameTooltip", "AP_AHWarmScanTip", UIParent, "GameTooltipTemplate")
        end
        if aucWarmTip and type(aucWarmTip.SetHyperlink) == "function" then
            aucWarmTip:SetOwner(UIParent, "ANCHOR_NONE")
            pcall(aucWarmTip.SetHyperlink, aucWarmTip, "item:" .. entry)
            aucWarmTip:Hide()
            return true
        end
        return false
    end

    local function RebuildScanResults()
        local out = {}
        local uncached = {}
        local uncachedSeen = {}
        local ownedIdx = (type(AP.BuildOwnedItemsIndex) == "function") and AP:BuildOwnedItemsIndex() or nil
        for _, row in pairs(eng.rawByKey) do
            if row and row.entry and type(GetItemInfo) == "function" and not GetItemInfo(row.entry) then
                if not uncachedSeen[row.entry] then
                    uncachedSeen[row.entry] = true
                    uncached[#uncached + 1] = row.entry
                end
            end
            local c = AP:BuildAuctionCandidate(row.entry, row.randProp, row.minBuy, row.qty, row.own, row.name, row.quality, {
                commodity = row.commodity,
                ilvl = row.ilvl,
                class = row.class,
                slots = row.slots,
                primeRow = row,
                forgeMap = eng.scanForgeMap,
                ownedIndex = ownedIdx,
            })
            if c then out[#out + 1] = c end
        end
        AP:SortAuctionCandidates(out)
        eng.scanResults = out
        eng.hasScan = true
        eng.scanTime = GetTime()
        eng.uncachedCount = #uncached
        return out, uncached
    end

    local function ScheduleScanWarmRefresh(uncached, wave)
        wave = tonumber(wave) or 1
        if not uncached or #uncached == 0 or wave > 3 then return end
        local warmed = 0
        for i = 1, #uncached do
            if warmed >= 40 then break end
            if WarmAHItemEntry(uncached[i]) then warmed = warmed + 1 end
        end
        if warmed > 0 and type(AP.After) == "function" then
            AP.After(0.75, function()
                if not eng.hasScan or eng.state ~= "IDLE" then return end
                local kind = GetOpenAuctionKind()
                if kind ~= "prime" then return end
                local res, stillUncached = RebuildScanResults()
                local elig, estC, estS = AP:GetAuctionAutoBuyPreview(res)
                eng.statusText = string.format("Скан готов: %d лотов (под выкуп: %d, ~%s, +%d стат)%s",
                    #res, #elig, FormatCoinsPlain(estC), estS,
                    (#stillUncached > 0 and wave < 3) and (" | кэш: " .. #stillUncached) or "")
                FireEngineUpdate()
                if #stillUncached > 0 and wave < 3 then
                    ScheduleScanWarmRefresh(stillUncached, wave + 1)
                end
            end, "ap_ah_warm_rebuild")
        end
    end

    function AP:GetActiveAuctionCandidates()
        local kind = GetOpenAuctionKind()
        if kind == "prime" and eng.hasScan and type(eng.scanResults) == "table" then
            -- Refresh dynamic ownership/blacklist/stats/sort in O(N) using single-pass ownership index
            local ownedIdx = (type(AP.BuildOwnedItemsIndex) == "function") and AP:BuildOwnedItemsIndex() or nil
            local out = {}
            for _, it in ipairs(eng.scanResults) do
                if it and it.itemId then
                    if it.isRecipe then
                        if AP:GetSetting("aucBuyRecipes") == true then
                            local owned, ownedWhere = AP:GetItemOwnedWhere(it.itemId, 0, ownedIdx)
                            it.isOwned = owned
                            it.ownedWhere = ownedWhere
                            it.isBlacklisted = AP:IsItemBlacklisted(it.itemId, nil)
                            if it.uncachedMeta and type(GetItemInfo) == "function" and GetItemInfo(it.itemId) then
                                local rebuilt = AP:BuildAuctionRecipeCandidate(it.itemId, it.buyout, it.count, it.own, it.name, it.quality, {
                                    link = it.link, minBid = it.minBid, commodity = it.commodity,
                                    primeRow = it.primeRow, ownedIndex = ownedIdx,
                                })
                                if rebuilt then out[#out + 1] = rebuilt end
                            else
                                local tipChk = (not it.uncachedMeta) and type(AP.InspectRecipeTooltip) == "function" and AP:InspectRecipeTooltip(it.itemId, it.link) or nil
                                local dropRec = tipChk and (tipChk.known or tipChk.redSkillReq or tipChk.redLevelReq or tipChk.redOtherReq)
                                if not dropRec and not (type(AP.IsRecipeKnownCached) == "function" and AP:IsRecipeKnownCached(it.itemId, it.link)) then
                                    out[#out + 1] = it
                                end
                            end
                        end
                    else
                        local rp = tonumber(it.randProp) or 0
                        local owned, ownedWhere = AP:GetItemOwnedWhere(it.itemId, rp, ownedIdx)
                        it.isOwned = owned
                        it.ownedWhere = ownedWhere
                        it.isBlacklisted = AP:IsItemBlacklisted(it.itemId, it.lotTier)
                        local dropUncachedUnusable = false
                        if it.uncachedMeta and type(GetItemInfo) == "function" then
                            local gn, _, gq, gil, _, _, _, _, geq = GetItemInfo(it.link or it.itemId)
                            if not gn then gn, _, gq, gil, _, _, _, _, geq = GetItemInfo(it.itemId) end
                            if gn then
                                it.uncachedMeta = false
                                if gq and gq > 0 then it.quality = gq end
                                if gil and gil > 0 then it.ilvl = gil end
                                if (not it.name) or it.name == "" or it.name:find("^Предмет #") then it.name = gn end
                                local canNow = AP:CanHeroAbsorb(it.itemId, it.link, { ilvl = it.ilvl, quality = it.quality, eqLoc = geq })
                                if not canNow then dropUncachedUnusable = true end
                            end
                        end
                        if not dropUncachedUnusable and (it.coreStatsSum or 0) <= 0 and type(AP.GetItemStats) == "function" then
                            local _, cs = AP:GetItemStats(it.itemId, it.link or rp, {
                                ilvl = it.ilvl,
                                quality = it.quality,
                                uidEstimated = (it.uidEstimated == true) or (rp < 0 and it.primeLot == nil),
                            })
                            if cs and cs > 0 then
                                it.coreStatsSum = cs
                                it.statsKnown = true
                                local pct = tonumber(it.gainNowPct) or 0
                                it.gainNowStats = AP:ProjectGain(it.itemId, rp, (it.curPct or 0) + pct, it.curPct)
                                it.immediateNewStats = AP:ProjectGain(it.itemId, rp, it.newBasePct or 20)
                                if (it.buyout or 0) > 0 and (it.gainNowStats or 0) > 0 then
                                    it.goldPerStat = (it.buyout / 10000) / it.gainNowStats
                                end
                            end
                        end
                        -- Re-check if item was absorbed or tier advanced since scan
                        local st = (not dropUncachedUnusable) and AP:GetItemServerStatus(it.itemId, it.sfx or rp) or nil
                        if dropUncachedUnusable then
                            -- Cached metadata revealed item is not absorbable by this hero
                        elseif st and st.isCompleted then
                            it.isCompleted = true
                        elseif st and it.lotTier ~= nil and (st.doneTier or -1) >= it.lotTier and AP:GetSetting("aucBuyToTitan") ~= true then
                            -- Absorbed this tier since scan; lot no longer gives an upgrade
                        else
                            if st then
                                local newDone = st.doneTier or -1
                                if newDone ~= it.doneTier then
                                    it.doneTier = newDone
                                    it.curPct = st.curPct or 0
                                    it.isNew = (newDone < 0)
                                    if it.lotTier == nil and not it.isNew then
                                        it.needsForgeCheck = true
                                        it.gainNowPct = 0
                                        it.gainNowStats = 0
                                        it.goldPerStat = nil
                                    else
                                        local maxPct = (AP.TIER_PCT and AP.TIER_PCT[3]) or 90
                                        local targetPct = (it.lotTier ~= nil and AP.TIER_PCT and AP.TIER_PCT[it.lotTier]) or (it.isNew and (it.newBasePct or 20) or maxPct)
                                        it.gainNowPct = math_max(0, targetPct - (it.curPct or 0))
                                        it.gainNowStats = AP:GainNow(it)
                                        if (it.buyout or 0) > 0 and (it.gainNowStats or 0) > 0 then
                                            it.goldPerStat = (it.buyout / 10000) / it.gainNowStats
                                        else
                                            it.goldPerStat = nil
                                        end
                                    end
                                end
                            end
                            out[#out + 1] = it
                        end
                    end
                end
            end
            AP:SortAuctionCandidates(out)
            eng.scanResults = out
            return out
        end
        return AP:GetAuctionForgeCandidates()
    end

    function AP:GetAuctionAutoBuyPreview(cands)
        cands = cands or AP:GetActiveAuctionCandidates()
        local opts = GetAutoBuyOpts()
        local money = (type(GetMoney) == "function" and GetMoney()) or 0
        local simMoney = money
        local seen = {}
        local eligible, estCopper, estStats, estRecipes = {}, 0, 0, 0
        for _, it in ipairs(cands) do
            local dkey = it.dedupKey or tostring(it.itemId)
            if not seen[dkey] then
                opts.money = simMoney
                local ok = AP:EvaluateAuctionAutoBuy(it, opts)
                if ok then
                    seen[dkey] = true
                    eligible[#eligible + 1] = it
                    estCopper = estCopper + (it.buyout or 0)
                    estStats = estStats + (it.gainNowStats or 0)
                    if it.isRecipe then estRecipes = estRecipes + 1 end
                    simMoney = simMoney - (it.buyout or 0)
                end
            end
        end
        return eligible, estCopper, estStats, estRecipes
    end

    local driver = CreateFrame("Frame")
    driver:Hide()

    FireEngineUpdate = function()
        AP:Fire("AUCTION_ENGINE_UPDATED", eng.state)
    end

    local function EffectiveMoneyCopper()
        local raw = (type(GetMoney) == "function" and GetMoney()) or 0
        return math_max(0, raw - (eng.pendingSpentCopper or 0))
    end

    local function ResetEngineToIdle()
        eng.state = "IDLE"
        eng.curSeq = nil
        eng.waitUntil = 0
        eng.timeoutAt = 0
        eng.waitHelloGoal = nil
        eng.curItem = nil
        eng.fetchedLots = nil
        eng.pendingBid = nil
        eng.pendingBlizzBuy = nil
        eng.pendingSpentCopper = 0
        eng.buyQueue = {}
        eng.buyIdx = 0
        eng.buyTotal = 0
        eng.singleMode = false
        eng.singleTargetMax = nil
        driver:Hide()
    end

    local function BeginWaitHello(goal)
        local now = GetTime()
        eng.state = "WAIT_HELLO"
        eng.waitHelloGoal = goal
        eng.helloReopenAt = math_max(now + 1.2, NextSafeSendAt())
        eng.helloReopenSent = false
        eng.timeoutAt = now + 5.0
        eng.statusText = "Ожидание ответа аукциона..."
        driver:Show()
        FireEngineUpdate()
        return true
    end

    local function IsAuctionBuyState(st)
        return st == "BUY_FETCH_LOTS" or st == "BUY_SEND_BID" or st == "BUY_WAIT_RESULT" or st == "BLIZZ_BUY" or st == "BLIZZ_WAIT_RESULT"
    end

    function AP:StopAuctionEngine(reason, silent)
        local wasBusy = (eng.state ~= "IDLE")
        local wasBuying = IsAuctionBuyState(eng.state)
        ResetEngineToIdle()
        if reason and reason ~= "" then
            eng.statusText = reason
        elseif wasBusy then
            eng.statusText = "Остановлено"
        end
        if wasBuying and not silent and DEFAULT_CHAT_FRAME then
            AP.Chat(string.format(
                "|cff38bdf8[AttuneParser Аук]|r %s (куплено за сессию: |cff40ff40%d|r, потрачено: %s, +%d стат).",
                reason or "Автовыкуп остановлен", eng.boughtCount, FormatCoinsPlain(eng.spentCopper), eng.gainedStats
            ))
        end
        FireEngineUpdate()
    end

    function AP:ResetAuctionSession()
        eng.sessionBought = {}
        eng.boughtLotIds = {}
        eng.sessionSkipped = {}
        eng.failedLotIds = {}
        eng.boughtCount = 0
        eng.spentCopper = 0
        eng.pendingSpentCopper = 0
        eng.gainedStats = 0
        eng.skippedCount = 0
        eng.failedCount = 0
        eng.lastErr = nil
        eng.statusText = "Сессия сброшена"
        FireEngineUpdate()
    end

    function AP:ToggleAuctionSessionSkip(it)
        if not it or not it.itemId then return end
        local dkey = it.dedupKey or tostring(it.itemId)
        if eng.sessionSkipped[dkey] then
            eng.sessionSkipped[dkey] = nil
        else
            eng.sessionSkipped[dkey] = true
        end
        FireEngineUpdate()
    end

    local function FinishAutoBuy(note)
        local bought = eng.boughtCount
        local spent = eng.spentCopper
        local stats = eng.gainedStats
        local skipped = eng.skippedCount
        local wasSingle = eng.singleMode
        ResetEngineToIdle()
        eng.statusText = note or (wasSingle and "Готово" or string.format("Готово: куплено %d (+%d стат)", bought, stats))
        if not wasSingle and DEFAULT_CHAT_FRAME then
            AP.Chat(string.format(
                "|cff38bdf8[AttuneParser Аук]|r Автовыкуп завершен: куплено |cff40ff40%d|r шт. (|cff40ff40+%d стат|r), потрачено %s%s. Заберите лоты на почте.",
                bought, stats, FormatCoinsPlain(spent),
                skipped > 0 and string.format(", пропущено: %d", skipped) or ""
            ))
        end
        FireEngineUpdate()
    end

    local function EnsureAuctionOpenOrStop()
        if AP.IsInCombat() then
            AP:StopAuctionEngine("Остановлено: вход в бой")
            return nil
        end
        local kind = GetOpenAuctionKind()
        if not kind then
            AP:StopAuctionEngine("Аукцион закрыт")
            return nil
        end
        return kind
    end

    local function IsTransientAuctionErr(msg)
        if type(msg) ~= "string" or msg == "" then return false end
        local low = AP.Norm and AP.Norm(msg) or msg:lower()
        return (low:find("busy", 1, true) or low:find("занят", 1, true)
            or low:find("слишком част", 1, true) or low:find("подожд", 1, true)
            or low:find("охлажд", 1, true) or low:find("throttl", 1, true)
            or low:find("cooldown", 1, true)) and true or false
    end

    local function IsBlizzAuctionFailMsg(msg)
        if type(msg) ~= "string" or msg == "" then return false end
        local low = AP.Norm and AP.Norm(msg) or msg:lower()
        return (low:find("не удал", 1, true) or low:find("недостаточн", 1, true)
            or low:find("уже выкуп", 1, true) or low:find("лот не найд", 1, true)
            or low:find("не найден", 1, true) or low:find("слишком част", 1, true)
            or low:find("внутренн", 1, true) or low:find("нельзя", 1, true)
            or low:find("не можете", 1, true) or low:find("закрыт", 1, true)
            or low:find("not enough", 1, true) or low:find("internal auction", 1, true)) and true or false
    end

    local function IsBlizzAuctionWinMsg(msg)
        if type(msg) ~= "string" or msg == "" then return false end
        local low = AP.Norm and AP.Norm(msg) or msg:lower()
        if low:find("вы выкупили", 1, true) or low:find("вы выиграли", 1, true)
           or low:find("ставка принята", 1, true) or low:find("you won an auction", 1, true)
           or low:find("bid accepted", 1, true) then
            return true
        end
        for _, gName in ipairs({ "ERR_AUCTION_WON_S", "ERR_AUCTION_BID_PLACED" }) do
            local pat = rawget(_G, gName)
            if type(pat) == "string" and pat ~= "" then
                local pfx = pat:gsub("%%s", ""):gsub("^%s+", ""):gsub("%s+$", "")
                if #pfx >= 6 then
                    local pLow = AP.Norm and AP.Norm(pfx) or pfx:lower()
                    if low:find(pLow, 1, true) then return true end
                end
            end
        end
        return false
    end

    local function AnnounceAuctionPurchase(it, boPaid, stGain)
        if not it then return end
        if it.isRecipe then
            AP.Chat(string.format(
                "|cff38bdf8[AttuneParser Аук]|r |cff40ff40Куплен рецепт:|r %s (|cff38bdf8%s|r) за %s",
                ItemColorName(it), tostring(it.recipeProfName or "Рецепт"), FormatCoinsPlain(boPaid)
            ))
        elseif stGain <= 0 and (it.remainStats or 0) > 0 then
            AP.Chat(string.format(
                "|cff38bdf8[AttuneParser Аук]|r |cff40ff40Куплен дубль (до Титана):|r %s (до 90%%: |cff40ff40+%d стат|r) за %s",
                ItemColorName(it), it.remainStats or 0, FormatCoinsPlain(boPaid)
            ))
        else
            AP.Chat(string.format(
                "|cff38bdf8[AttuneParser Аук]|r |cff40ff40Куплено:|r %s (|cff40ff40+%d стат|r) за %s",
                ItemColorName(it), stGain, FormatCoinsPlain(boPaid)
            ))
        end
    end

    local AdvanceBuyQueue

    local function ConfirmBlizzBuy()
        local b = eng.pendingBlizzBuy
        if not b then return false end
        eng.pendingBlizzBuy = nil
        local now = GetTime()
        if b.dkey then eng.sessionBought[b.dkey] = true end
        eng.lastBlizzBuy = { dkey = b.dkey, buyout = b.buyout, stats = b.stats or 0, at = now }
        eng.boughtCount = eng.boughtCount + 1
        eng.spentCopper = eng.spentCopper + (b.buyout or 0)
        local moneyAfter = (type(GetMoney) == "function" and tonumber(GetMoney())) or (b.moneyBefore or 0)
        local unreflected = math_min(b.buyout or 0, math_max(0, moneyAfter - ((b.moneyBefore or 0) - (b.buyout or 0))))
        eng.pendingSpentCopper = (eng.pendingSpentCopper or 0) + unreflected
        eng.gainedStats = eng.gainedStats + (b.stats or 0)
        AnnounceAuctionPurchase(b.item, b.buyout or 0, b.stats or 0)
        FireEngineUpdate()
        AdvanceBuyQueue()
        return true
    end

    local function RejectBlizzBuy(reason)
        local b = eng.pendingBlizzBuy
        if not b then return false end
        eng.pendingBlizzBuy = nil
        eng.failedCount = (eng.failedCount or 0) + 1
        eng.lastErr = reason
        eng.statusText = tostring(reason or "Выкуп не подтвержден")
        if DEFAULT_CHAT_FRAME then
            AP.Chat("|cff38bdf8[AttuneParser Аук]|r |cffff7070Отказ:|r " .. tostring(b.item and b.item.name or "?") .. " - " .. eng.statusText)
        end
        FireEngineUpdate()
        AdvanceBuyQueue()
        return true
    end

    local function ExecuteBlizzBuyStep()
        local cur = eng.curItem
        if not cur or not cur.itemId or type(PlaceAuctionBid) ~= "function" or type(GetAuctionItemInfo) ~= "function" then
            eng.skippedCount = eng.skippedCount + 1
            AdvanceBuyQueue()
            return
        end
        local abOpts = GetAutoBuyOpts(EffectiveMoneyCopper())
        local maxAllow = eng.singleMode and (eng.singleTargetMax or cur.buyout or 0) or (abOpts.maxPriceCopper or 0)
        if (cur.buyout or 0) > 0 and (maxAllow <= 0 or cur.buyout < maxAllow) then
            maxAllow = cur.buyout
        end
        local maxPerStat = (not eng.singleMode) and (abOpts.maxPerStatCopper or 0) or 0
        local resAllow = (not eng.singleMode) and (abOpts.reserveCopper or 0) or 0
        local availMoney = EffectiveMoneyCopper()
        local wantRp = tonumber(cur.randProp) or 0
        local meName = (type(UnitName) == "function") and UnitName("player") or nil

        local batchN = (type(GetNumAuctionItems) == "function" and tonumber((GetNumAuctionItems("list")))) or 0
        local scanStart = (batchN > 0) and 1 or (cur.auctionIndex or 1)
        local scanEnd = (batchN > 0) and math_min(50, batchN) or (cur.auctionIndex or 1)
        local bestIdx, bestBo = nil, nil
        for li = scanStart, scanEnd do
            local nm, _, count, _, _, _, _, _, bo9, bo10, _, own12, _, own14, _, _, id17 = GetAuctionItemInfo("list", li)
            local lnk = (type(GetAuctionItemLink) == "function") and GetAuctionItemLink("list", li) or nil
            local liveId = id17 or (lnk and AP.ExtractItemId(lnk))
            local liveBo = (id17 and bo10) or bo9 or 0
            local liveOwn = (id17 and own14) or own12
            local liveRp = (lnk and AP.ExtractSuffix(lnk)) or 0
            local isOwn = (meName and liveOwn and liveOwn == meName) and true or false
            if nm and liveId == cur.itemId and liveRp == wantRp and (not isOwn) and liveBo > 0 then
                local forgeOk = true
                local recipeOk = (not cur.isRecipe) or not (type(AP.IsRecipeKnownCached) == "function" and AP:IsRecipeKnownCached(cur.itemId, cur.link))
                local titanDupOk = (eng.singleMode or abOpts.buyToTitan == true) and (not cur.isCompleted) and ((cur.doneTier or -1) < 3)
                if (not cur.isRecipe) and (not cur.isNew) and (not titanDupOk) then
                    local fk = cur.itemId .. ":" .. liveBo .. ":" .. (count or 1)
                    local fk1 = ((count or 1) ~= 1) and (cur.itemId .. ":" .. liveBo .. ":1") or nil
                    local lt = (AP.auctionForge and (AP.auctionForge[fk] or (fk1 and AP.auctionForge[fk1])))
                        or (eng.scanForgeMap and (eng.scanForgeMap[fk] or (fk1 and eng.scanForgeMap[fk1])))
                    if lt == nil or lt <= (cur.doneTier or -1) then
                        forgeOk = false
                    end
                end
                local stGain = (cur.gainNowStats and cur.gainNowStats > 0) and cur.gainNowStats or (titanDupOk and (cur.remainStats or 0) or 0)
                local gpsOk = cur.isRecipe or (maxPerStat <= 0) or (stGain > 0 and (liveBo / stGain) <= maxPerStat)
                if recipeOk and forgeOk and gpsOk and (maxAllow <= 0 or liveBo <= maxAllow) and liveBo <= availMoney and (availMoney - liveBo) >= resAllow then
                    if (bestBo == nil) or liveBo < bestBo then
                        bestIdx, bestBo = li, liveBo
                    end
                end
            end
        end
        if bestIdx and bestBo then
            local now = GetTime()
            eng.lastSendAt = now
            local moneyBefore = (type(GetMoney) == "function" and tonumber(GetMoney())) or 0
            if type(_G.SetSelectedAuctionItem) == "function" then
                pcall(_G.SetSelectedAuctionItem, "list", bestIdx)
            end
            local dkey = cur.dedupKey or tostring(cur.itemId)
            eng.pendingBlizzBuy = {
                item = cur,
                dkey = dkey,
                buyout = bestBo,
                stats = cur.gainNowStats or 0,
                moneyBefore = moneyBefore,
                at = now,
            }
            eng.state = "BLIZZ_WAIT_RESULT"
            eng.timeoutAt = now + 2.5
            eng.statusText = string.format("Подтверждение выкупа: %s...", tostring(cur.name or "?"))
            local okCall, placed = pcall(PlaceAuctionBid, "list", bestIdx, bestBo)
            if not okCall or placed == false then
                RejectBlizzBuy("Ошибка вызова PlaceAuctionBid")
                return
            end
            if not eng.pendingBlizzBuy then
                return
            end
            local moneyNow = (type(GetMoney) == "function" and tonumber(GetMoney())) or moneyBefore
            if moneyBefore > 0 and moneyNow <= (moneyBefore - bestBo) then
                ConfirmBlizzBuy()
                return
            end
            driver:Show()
            FireEngineUpdate()
        else
            eng.skippedCount = eng.skippedCount + 1
            AdvanceBuyQueue()
        end
    end

    AdvanceBuyQueue = function()
        if eng.state == "IDLE" then return end
        local kind = EnsureAuctionOpenOrStop()
        if not kind then return end

        while eng.buyIdx < #eng.buyQueue do
            eng.buyIdx = eng.buyIdx + 1
            local it = eng.buyQueue[eng.buyIdx]
            if it and it.itemId then
                local opts = GetAutoBuyOpts(EffectiveMoneyCopper())
                if eng.singleMode then
                    opts.maxPriceCopper = 0
                    opts.maxPerStatCopper = 0
                    opts.reserveCopper = 0
                    opts.buyNew = true
                    opts.buyForge = true
                    opts.buyToTitan = true
                    opts.allowDuplicateForge = true
                    opts.buyRecipes = true
                    opts.skipOwned = false
                end
                local ok, code, rtxt = AP:EvaluateAuctionAutoBuy(it, opts)
                if not ok then
                    if (code == "reserve" or code == "no_money") and (eng.singleMode or EffectiveMoneyCopper() <= (opts.reserveCopper or 0)) then
                        FinishAutoBuy("Стоп: " .. (rtxt or "лимит золота"))
                        return
                    end
                    eng.skippedCount = eng.skippedCount + 1
                else
                    eng.curItem = it
                    eng.fetchedLots = nil
                    eng.pendingBid = nil
                    if kind == "prime" then
                        eng.state = "BUY_FETCH_LOTS"
                        eng.curSeq = nil
                        eng.waitUntil = math_max(GetTime(), NextSafeSendAt())
                        eng.timeoutAt = 0
                        eng.statusText = string.format("Проверка %d/%d: %s", eng.buyIdx, eng.buyTotal, tostring(it.name or "?"))
                        driver:Show()
                        FireEngineUpdate()
                        return
                    else
                        eng.state = "BLIZZ_BUY"
                        eng.waitUntil = math_max(GetTime(), NextSafeSendAt())
                        eng.timeoutAt = 0
                        eng.statusText = string.format("Выкуп %d/%d: %s", eng.buyIdx, eng.buyTotal, tostring(it.name or "?"))
                        driver:Show()
                        FireEngineUpdate()
                        return
                    end
                end
            end
        end

        FinishAutoBuy()
    end

    local function SendNextScanPass()
        if eng.scanPassIdx >= #eng.scanPasses then
            local res, uncached = RebuildScanResults()
            local elig, estC, estS = AP:GetAuctionAutoBuyPreview(res)
            eng.state = "IDLE"
            eng.curSeq = nil
            driver:Hide()
            if (eng.scanRespondedPasses or 0) == 0 and #res == 0 then
                eng.postScanNoteUntil = 0
                eng.statusText = "Сервер аукциона не ответил (охлаждение) - повторите через пару сек."
            else
                eng.scanFinishedAt = GetTime()
                eng.postScanNoteUntil = eng.scanFinishedAt + 5.0
                eng.statusText = string.format("Скан готов: %d лотов (под выкуп: %d, ~%s, +%d стат)%s | Охлаждение: покупка сразу недоступна",
                    #res, #elig, FormatCoinsPlain(estC), estS,
                    (uncached and #uncached > 0) and (" | кэш: " .. #uncached) or "")
                AP.After(5.1, function() AP:RefreshAuctionHelper() end, "ap_auc_cd_note")
            end
            FireEngineUpdate()
            if uncached and #uncached > 0 then
                ScheduleScanWarmRefresh(uncached, 1)
            end
            return
        end
        eng.scanPassIdx = eng.scanPassIdx + 1
        eng.passRowCount = 0
        eng.retries = 0
        eng.curSeq = nil
        eng.waitUntil = math_max(GetTime(), NextSafeSendAt())
        eng.timeoutAt = 0
        local p = eng.scanPasses[eng.scanPassIdx]
        eng.statusText = string.format("Скан (%d/%d): %s...", eng.scanPassIdx, #eng.scanPasses, p.label)
        driver:Show()
        FireEngineUpdate()
    end

    local function StartScanActual()
        local kind = GetOpenAuctionKind()
        if kind == "blizz" then
            eng.hasScan = false
            eng.scanResults = nil
            eng.statusText = "Обновлена текущая страница 3.3.5"
            FireEngineUpdate()
            return true
        end
        if kind ~= "prime" then
            eng.statusText = "Откройте аукцион у аукциониста"
            FireEngineUpdate()
            return false
        end
        local pah = rawget(_G, "PrimeAH")
        if pah and pah.serverOk == false then
            eng.statusText = "Сервер не видит аукциониста (подойдите ближе)"
            FireEngineUpdate()
            return false
        end
        if pah and pah.serverOk == nil then
            return BeginWaitHello("SCAN")
        end

        eng.state = "SCANNING"
        eng.scanPasses = BuildScanPasses()
        eng.scanPassIdx = 0
        eng.scanRespondedPasses = 0
        eng.rawByKey = {}
        eng.scanForgeMap = {}
        for k, v in pairs(AP.auctionForge or {}) do
            eng.scanForgeMap[k] = v
        end
        SendNextScanPass()
        return true
    end

    function AP:StartAuctionScan()
        if eng.state ~= "IDLE" then
            AP:StopAuctionEngine("Скан остановлен", true)
            return false
        end
        return StartScanActual()
    end

    local function LaunchBuyQueue(queue, isSingle, singleMaxCopper)
        if not queue or #queue == 0 then
            eng.statusText = "Нет подходящих позиций под текущие лимиты"
            FireEngineUpdate()
            return false
        end
        if AP.IsInCombat() then
            eng.statusText = "Недоступно в бою"
            FireEngineUpdate()
            return false
        end
        local kind = GetOpenAuctionKind()
        if not kind then
            eng.statusText = "Откройте аукцион"
            FireEngineUpdate()
            return false
        end
        eng.postScanNoteUntil = 0
        if kind == "prime" then
            local pah = rawget(_G, "PrimeAH")
            if pah and pah.serverOk == false then
                eng.statusText = "Сервер не видит аукциониста"
                FireEngineUpdate()
                return false
            end
            if pah and pah.serverOk == nil then
                return BeginWaitHello({ kind = "BUY", queue = queue, single = isSingle, singleMax = singleMaxCopper })
            end
            -- Prevent PrimeAH Buy.lua OnResult handlers from firing colliding packets during multi-buy
            if not isSingle and pah and pah.panels and type(pah.ShowBrowse) == "function"
               and ((pah.panels.itemBuy and pah.panels.itemBuy:IsShown())
                    or (pah.panels.commBuy and pah.panels.commBuy:IsShown())
                    or (pah.panels.auctions and pah.panels.auctions:IsShown())) then
                pcall(pah.ShowBrowse, true)
            end
        end

        eng.buyQueue = queue
        eng.buyIdx = 0
        eng.buyTotal = #queue
        eng.singleMode = isSingle and true or false
        eng.singleTargetMax = singleMaxCopper
        eng.skippedCount = 0
        eng.failedCount = 0
        eng.pendingSpentCopper = 0
        eng.pendingBlizzBuy = nil
        eng.retries = 0
        eng.state = "BUY_FETCH_LOTS"
        AdvanceBuyQueue()
        if isSingle and kind == "blizz" and eng.state == "BLIZZ_BUY" and GetTime() >= NextSafeSendAt() then
            ExecuteBlizzBuyStep()
        end
        return true
    end

    function AP:StartAuctionAutoBuy()
        if eng.state ~= "IDLE" then
            AP:StopAuctionEngine("Остановлено пользователем")
            return false
        end
        local elig = AP:GetAuctionAutoBuyPreview()
        return LaunchBuyQueue(elig, false, nil)
    end

    function AP:BuySingleAuctionCandidate(it)
        if not it or not it.itemId then return false end
        if eng.state ~= "IDLE" then
            if eng.timeoutAt and eng.timeoutAt > 0 and GetTime() > (eng.timeoutAt + 1.0) then
                ResetEngineToIdle()
            else
                eng.statusText = "Дождитесь завершения текущей операции"
                FireEngineUpdate()
                return false
            end
        end
        local bo = tonumber(it.buyout) or 0
        if bo <= 0 then
            eng.statusText = "У лота нет цены выкупа"
            FireEngineUpdate()
            return false
        end
        return LaunchBuyQueue({ it }, true, bo)
    end

    local function PickBestLiveLot(cur, lots)
        if not cur or type(lots) ~= "table" or #lots == 0 then return nil, "no_lots", "Лот уже продан" end
        table.sort(lots, function(a, b)
            local ax = (a.buyout and a.buyout > 0) and a.buyout or 1e15
            local bx = (b.buyout and b.buyout > 0) and b.buyout or 1e15
            if ax ~= bx then return ax < bx end
            return (a.id or 0) < (b.id or 0)
        end)

        local opts = GetAutoBuyOpts(EffectiveMoneyCopper())
        if eng.singleMode then
            opts.maxPriceCopper = eng.singleTargetMax or cur.buyout or 0
            opts.maxPerStatCopper = 0
            opts.reserveCopper = 0
            opts.buyNew = true
            opts.buyForge = true
            opts.buyToTitan = true
            opts.allowDuplicateForge = true
            opts.buyRecipes = true
            opts.skipOwned = false
        end

        local lastCode, lastReason = "no_buyout", "Нет подходящего лота"
        local lowestNonOwnBuyout = nil
        for _, lot in ipairs(lots) do
            if lot.id and lot.id > 0 and not lot.own and not eng.failedLotIds[lot.id] and not eng.boughtLotIds[lot.id] and (lot.buyout or 0) > 0 then
                if lowestNonOwnBuyout == nil or lot.buyout < lowestNonOwnBuyout then
                    lowestNonOwnBuyout = lot.buyout
                end
                local probe
                local gainStats = 0
                if cur.isRecipe then
                    probe = {
                        itemId = cur.itemId,
                        link = cur.link,
                        dedupKey = cur.dedupKey,
                        isRecipe = true,
                        isCompleted = false,
                        own = lot.own,
                        commodity = cur.commodity,
                        isBlacklisted = cur.isBlacklisted,
                        ownedWhere = cur.ownedWhere,
                        isNew = true,
                        lotTier = 0,
                        needsForgeCheck = false,
                        gainNowPct = 0,
                        gainNowStats = 0,
                        buyout = lot.buyout,
                    }
                else
                    local forgeKey = cur.itemId .. ":" .. lot.buyout .. ":" .. (lot.count or 1)
                    local forgeKeyOne = ((lot.count or 1) ~= 1) and (cur.itemId .. ":" .. lot.buyout .. ":1") or nil
                    local liveTier = (AP.auctionForge and (AP.auctionForge[forgeKey] or (forgeKeyOne and AP.auctionForge[forgeKeyOne])))
                        or eng.scanForgeMap[forgeKey] or (forgeKeyOne and eng.scanForgeMap[forgeKeyOne])
                    local lotTier = cur.lotTier
                    local needsCheck = cur.needsForgeCheck
                    local gainPct = cur.gainNowPct or 0
                    local liveCore = cur.coreStatsSum or 0
                    local exactCoreFound = nil
                    local rpLive = (lot.randProp and lot.randProp ~= 0) and lot.randProp or (cur.randProp or 0)
                    if rpLive ~= 0 and type(AP.GetItemStats) == "function" then
                        local liveLink = "item:" .. cur.itemId .. ":" .. (lot.ench or 0) .. ":0:0:0:0:" .. rpLive .. ":" .. (lot.suffix or 0)
                        local _, exactCore = AP:GetItemStats(cur.itemId, liveLink, { ilvl = cur.ilvl, quality = cur.quality })
                        if exactCore and exactCore > 0 then
                            liveCore = exactCore
                            exactCoreFound = exactCore
                        end
                    end
                    gainStats = AP:ProjectGain(cur.itemId, rpLive, (cur.curPct or 0) + gainPct, cur.curPct)
                    if liveTier ~= nil then
                        if liveTier > (cur.doneTier or -1) then
                            lotTier = liveTier
                            needsCheck = false
                            local lp = (AP.TIER_PCT and AP.TIER_PCT[liveTier]) or 20
                            gainPct = math_max(0, lp - (cur.curPct or 0))
                            gainStats = AP:ProjectGain(cur.itemId, rpLive, lp, cur.curPct)
                        else
                            lotTier = nil
                            needsCheck = true
                        end
                    elseif not cur.isNew then
                        -- Require confirmed forge tier for non-new items
                        if cur.lotTier == nil or lot.buyout ~= cur.buyout then
                            lotTier = nil
                            needsCheck = true
                        end
                    else
                        lotTier = 0
                        needsCheck = false
                    end
                    probe = {
                        itemId = cur.itemId,
                        dedupKey = cur.dedupKey,
                        isCompleted = cur.isCompleted,
                        own = lot.own,
                        commodity = cur.commodity,
                        isBlacklisted = cur.isBlacklisted,
                        ownedWhere = cur.ownedWhere,
                        isNew = cur.isNew,
                        doneTier = cur.doneTier,
                        curPct = cur.curPct,
                        remainStats = cur.remainStats,
                        lotTier = lotTier,
                        needsForgeCheck = needsCheck,
                        gainNowPct = gainPct,
                        gainNowStats = gainStats,
                        buyout = lot.buyout,
                    }
                    if exactCoreFound then cur._exactCoreTemp = exactCoreFound end
                end
                local ok, code, rtxt = AP:EvaluateAuctionAutoBuy(probe, opts)
                if ok then
                    if cur._exactCoreTemp then cur.coreStatsSum = cur._exactCoreTemp; cur._exactCoreTemp = nil end
                    if gainStats > 0 then cur.gainNowStats = gainStats end
                    return lot, "ok", "ok", gainStats, lowestNonOwnBuyout
                else
                    cur._exactCoreTemp = nil
                    lastCode, lastReason = code, rtxt
                end
            end
        end
        return nil, lastCode, lastReason, nil, lowestNonOwnBuyout
    end

    driver:SetScript("OnUpdate", function()
        local now = GetTime()
        if eng.state == "IDLE" then
            driver:Hide()
            return
        end
        local kind = EnsureAuctionOpenOrStop()
        if not kind then return end

        if eng.state == "WAIT_HELLO" then
            local pah = rawget(_G, "PrimeAH")
            if pah and pah.serverOk == true then
                local goal = eng.waitHelloGoal
                eng.waitHelloGoal = nil
                eng.state = "IDLE"
                if goal == "SCAN" then
                    StartScanActual()
                elseif type(goal) == "table" and goal.kind == "BUY" then
                    LaunchBuyQueue(goal.queue, goal.single, goal.singleMax)
                end
            elseif pah and pah.serverOk == false then
                AP:StopAuctionEngine("Сервер не видит аукциониста")
            elseif eng.timeoutAt > 0 and now >= eng.timeoutAt then
                AP:StopAuctionEngine("Таймаут подключения к аукциону (подождите 2-3 сек.)")
            elseif (not eng.helloReopenSent) and (eng.helloReopenAt or 0) > 0 and now >= eng.helloReopenAt then
                local npcGuid = (type(UnitGUID) == "function") and (UnitGUID("npc") or "") or ""
                if now < NextSafeSendAt() or AP:RecentCommand("ACMSG_AH_OPEN", npcGuid, 1.2) then return end
                eng.helloReopenSent = true
                if not SendAH("OPEN", npcGuid) then
                    AP:StopAuctionEngine("Не удалось отправить запрос открытия аукциона")
                    return
                end
                eng.statusText = "Повторное подключение к аукциону..."
                FireEngineUpdate()
            end
            return
        end

        if (eng.state == "SCANNING" or eng.state == "BUY_FETCH_LOTS") and not eng.curSeq
            and now >= eng.waitUntil + AH_TIMEOUT then
            AP:StopAuctionEngine("Ожидание отправки запроса аукциона истекло")
            return
        end
        if eng.state == "SCANNING" then
            if eng.curSeq == nil then
                if now >= eng.waitUntil and now >= NextSafeSendAt() then
                    local pass = eng.scanPasses[eng.scanPassIdx]
                    if not pass then
                        SendNextScanPass()
                        return
                    end
                    local seq = NextSeq()
                    eng.curSeq = seq
                    eng.timeoutAt = now + AH_TIMEOUT
                    if not SendAH("SEARCH", seq, -1, -1, pass.qmask or QMASK_ATTUNE, 0, pass.filter, "") then
                        AP:StopAuctionEngine("Не удалось отправить поиск на аукционе")
                    end
                end
            elseif eng.timeoutAt > 0 and now >= eng.timeoutAt then
                eng.curSeq = nil
                if (eng.retries or 0) < 2 then
                    eng.retries = (eng.retries or 0) + 1
                    eng.waitUntil = now + 1.5
                    eng.timeoutAt = 0
                    eng.statusText = string.format("Охлаждение сервера, повтор %d/2...", eng.retries)
                    FireEngineUpdate()
                else
                    SendNextScanPass()
                end
            end
            return
        end

        if eng.state == "BUY_FETCH_LOTS" then
            if eng.curSeq == nil then
                if now >= eng.waitUntil and now >= NextSafeSendAt() then
                    local cur = eng.curItem
                    if not cur then AdvanceBuyQueue(); return end
                    local seq = NextSeq()
                    eng.curSeq = seq
                    eng.fetchedLots = {}
                    eng.timeoutAt = now + AH_TIMEOUT
                    if not SendAH("ITEMS", seq, cur.itemId, cur.randProp or 0) then
                        AP:StopAuctionEngine("Не удалось запросить список лотов")
                    end
                end
            elseif eng.timeoutAt > 0 and now >= eng.timeoutAt then
                eng.curSeq = nil
                eng.skippedCount = eng.skippedCount + 1
                AdvanceBuyQueue()
            end
            return
        end

        if eng.state == "BUY_SEND_BID" then
            local deadline = eng.pendingBid and eng.pendingBid.expiresAt
            if deadline and now >= deadline then
                AP:StopAuctionEngine("Данные о лоте устарели. Выкуп не отправлен.")
                return
            end
            if now >= eng.waitUntil and now >= NextSafeSendAt() then
                local pb = eng.pendingBid
                if not pb or not pb.lot then
                    AdvanceBuyQueue()
                    return
                end
                if (nativeBids[pb.lot.id] or 0) > now then
                    AP:StopAuctionEngine("На этот лот уже отправлена ставка из другого окна. Проверьте результат.")
                    return
                end
                eng.state = "BUY_WAIT_RESULT"
                eng.timeoutAt = now + AH_TIMEOUT
                for _, expires in pairs(nativeBids) do
                    if expires > now then pb.concurrent = true; break end
                end
                pb.sentAt = now
                pb.moneyBefore = (type(GetMoney) == "function" and tonumber(GetMoney())) or 0
                eng.statusText = string.format("Выкуп %d/%d: %s (%s)",
                    eng.buyIdx, eng.buyTotal, tostring(pb.item.name or "?"), FormatCoinsPlain(pb.lot.buyout))
                if not SendAH("BID", pb.lot.id, pb.lot.buyout) then
                    eng.failedLotIds[pb.lot.id] = true
                    eng.failedCount = eng.failedCount + 1
                    eng.pendingBid = nil
                    eng.statusText = "Ошибка отправки выкупа"
                    FireEngineUpdate()
                    AdvanceBuyQueue()
                    return
                end
                FireEngineUpdate()
            end
            return
        end

        if eng.state == "BUY_WAIT_RESULT" then
            if eng.timeoutAt > 0 and now >= eng.timeoutAt then
                -- A delayed money update cannot prove a BID failed. Never replay a
                -- purchase or move on to another lot without a definite response.
                eng.lastErr = "Нет подтверждения выкупа. Проверьте почту и баланс."
                AP:StopAuctionEngine(eng.lastErr)
            end
            return
        end

        if eng.state == "BLIZZ_BUY" then
            if now >= eng.waitUntil then
                ExecuteBlizzBuyStep()
            end
            return
        end

        if eng.state == "BLIZZ_WAIT_RESULT" then
            local b = eng.pendingBlizzBuy
            if not b then
                AdvanceBuyQueue()
                return
            end
            local curM = (type(GetMoney) == "function" and tonumber(GetMoney())) or b.moneyBefore
            if (b.moneyBefore or 0) > 0 and curM <= ((b.moneyBefore or 0) - (b.buyout or 0)) then
                ConfirmBlizzBuy()
                return
            end
            if eng.timeoutAt > 0 and now >= eng.timeoutAt then
                RejectBlizzBuy("Сервер не подтвердил списание золота (покупка не прошла)")
            end
            return
        end
    end)

    local function OnAHAddonMessage(prefix, msg)
        if type(prefix) ~= "string" or string.sub(prefix, 1, 9) ~= "ASMSG_AH_" then return end
        local op = string.sub(prefix, 10)
        local t = SplitTab(msg or "")

        if op == "HELLO" then
            local pah = rawget(_G, "PrimeAH")
            if pah then
                pah.serverOk = (t[1] == "1")
            end
            return
        end

        if op == "SR" and eng.state == "SCANNING" and eng.curSeq and tonumber(t[1]) == eng.curSeq then
            local entry = tonumber(t[2])
            if entry then
                local rp = tonumber(t[3]) or 0
                local minBuy = tonumber(t[4]) or 0
                local qty = tonumber(t[5]) or 0
                local flags = tonumber(t[6]) or 0
                local curPassSR = eng.scanPasses and eng.scanPasses[eng.scanPassIdx]
                local srvCls = tonumber(t[10]) or 0
                if srvCls == 0 and curPassSR and curPassSR.isRecipePass then srvCls = 9 end
                local row = {
                    entry = entry,
                    randProp = rp,
                    minBuy = minBuy,
                    qty = qty,
                    flags = flags,
                    commodity = (flags % 2) == 1,
                    own = (math_floor(flags / 2) % 2) == 1,
                    quality = tonumber(t[7]) or 0,
                    req = tonumber(t[8]) or 0,
                    ilvl = tonumber(t[9]) or 0,
                    class = srvCls,
                    slots = tonumber(t[11]) or 0,
                    name = t[12] or "",
                    link = (type(GetItemInfo) == "function" and select(2, GetItemInfo("item:" .. entry .. ":0:0:0:0:0:" .. rp))) or nil,
                }
                local k = entry .. ":" .. rp
                eng.passRowCount = (eng.passRowCount or 0) + 1
                local prev = eng.rawByKey[k]
                if not prev or (row.minBuy > 0 and (prev.minBuy <= 0 or row.minBuy < prev.minBuy)) then
                    eng.rawByKey[k] = row
                end
            end
        elseif op == "SE" and eng.state == "SCANNING" and eng.curSeq and tonumber(t[1]) == eng.curSeq then
            eng.curSeq = nil
            local seStatus = tostring(t[4] or "")
            local isBusyOrCd = seStatus == "busy" or seStatus == "throttle" or seStatus == "cooldown"
            if seStatus ~= "" and seStatus ~= "ok" and not isBusyOrCd then
                AP:StopAuctionEngine(seStatus == "npc" and "Сервер не видит аукциониста" or "Поиск на аукционе отклонён")
                return
            end
            if isBusyOrCd and (eng.retries or 0) < 4 then
                eng.retries = (eng.retries or 0) + 1
                local waitSec = (eng.retries == 1 and AH_BUSY_RETRY) or (eng.retries == 2 and 1.0) or (eng.retries == 3 and 1.6) or 2.4
                eng.waitUntil = GetTime() + waitSec
                eng.timeoutAt = 0
                eng.statusText = string.format("Охлаждение аукциона (%d/4)...", eng.retries)
                FireEngineUpdate()
                return
            end
            eng.scanRespondedPasses = (eng.scanRespondedPasses or 0) + 1
            -- If a combined q=2..6 search pass hit a server cap (truncated / >=200 rows), enqueue a dedicated green-only pass (qmask=4)
            local curPass = eng.scanPasses[eng.scanPassIdx]
            local totSrv = tonumber(t[2]) or 0
            local shownSrv = tonumber(t[3]) or 0
            local maybeTrunc = (totSrv > shownSrv and shownSrv > 0) or ((eng.passRowCount or 0) >= 200)
            if curPass and curPass.isRecipePass and curPass.profSubs and #curPass.profSubs > 1 and maybeTrunc and #eng.scanPasses < 16 then
                for _, pSub in ipairs(curPass.profSubs) do
                    eng.scanPasses[#eng.scanPasses + 1] = {
                        label = "Рецепты (#" .. pSub .. ")",
                        filter = "9:" .. pSub .. ":-1",
                        qmask = QMASK_RECIPE,
                        isRecipePass = true,
                    }
                end
            elseif curPass and not curPass.qmask and maybeTrunc and #eng.scanPasses < 10 then
                eng.scanPasses[#eng.scanPasses + 1] = {
                    label = curPass.label .. " (зеленые)",
                    filter = curPass.filter,
                    qmask = 4,
                }
            end
            SendNextScanPass()
        elseif op == "IT" and eng.state == "BUY_FETCH_LOTS" and eng.curSeq and tonumber(t[1]) == eng.curSeq then
            local fl = tonumber(t[8]) or 0
            eng.fetchedLots = eng.fetchedLots or {}
            eng.fetchedLots[#eng.fetchedLots + 1] = {
                id = tonumber(t[2]),
                receivedAt = GetTime(),
                count = tonumber(t[3]) or 1,
                bid = tonumber(t[4]) or 0,
                minBid = tonumber(t[5]) or 0,
                buyout = tonumber(t[6]) or 0,
                time = tonumber(t[7]) or 4,
                own = (fl % 2) == 1,
                myBid = (math_floor(fl / 2) % 2) == 1,
                hasBid = (math_floor(fl / 4) % 2) == 1,
                randProp = tonumber(t[9]) or 0,
                suffix = tonumber(t[10]) or 0,
                ench = tonumber(t[11]) or 0,
            }
        elseif op == "IE" and eng.state == "BUY_FETCH_LOTS" and eng.curSeq and tonumber(t[1]) == eng.curSeq then
            eng.curSeq = nil
            local ieSt = tostring(t[4] or t[3] or ""):lower()
            if (ieSt == "busy" or ieSt == "throttle" or ieSt == "cooldown") and (eng.retries or 0) < 3 then
                eng.retries = (eng.retries or 0) + 1
                eng.fetchedLots = nil
                eng.waitUntil = GetTime() + ((eng.retries == 1 and 0.45) or (0.75 * eng.retries))
                eng.timeoutAt = 0
                return
            end
            eng.retries = 0
            local cur = eng.curItem
            local bestLot, code, rtxt, liveStats, liveLowest = PickBestLiveLot(cur, eng.fetchedLots)
            eng.fetchedLots = nil
            if bestLot then
                eng.pendingBid = { item = cur, lot = bestLot, liveStats = liveStats or cur.gainNowStats or 0,
                    expiresAt = (bestLot.receivedAt or GetTime()) + LOT_LIFETIME }
                eng.state = "BUY_SEND_BID"
                eng.waitUntil = NextSafeSendAt()
                eng.timeoutAt = 0
                driver:Show()
            else
                -- Keep scan list synced with real live price when lot sold or price spiked
                if cur then
                    cur.buyout = liveLowest or 0
                    if cur.buyout > 0 and (cur.gainNowStats or 0) > 0 then
                        cur.goldPerStat = (cur.buyout / 10000) / cur.gainNowStats
                    else
                        cur.goldPerStat = nil
                    end
                    FireEngineUpdate()
                end
                if (code == "reserve" or code == "no_money") and (eng.singleMode or EffectiveMoneyCopper() <= (GetAutoBuyOpts().reserveCopper or 0)) then
                    FinishAutoBuy("Стоп: " .. (rtxt or "лимит золота"))
                    return
                end
                eng.skippedCount = eng.skippedCount + 1
                if eng.singleMode and DEFAULT_CHAT_FRAME then
                    AP.Chat("|cff38bdf8[AttuneParser Аук]|r |cffffb040Пропуск:|r " .. tostring(cur and cur.name or "?") .. " - " .. tostring(rtxt or code))
                end
                AdvanceBuyQueue()
            end
        elseif op == "R" and eng.state == "BUY_WAIT_RESULT" and eng.pendingBid then
            local what, ok, srvMsg = t[1], (t[2] == "1"), t[3] or ""
            if what == "BID" then
                local pb = eng.pendingBid
                -- PrimeAH includes the lot ID after the message. Legacy replies
                -- and explicit rate-limit errors may have no fourth field.
                local resultId = tonumber(t[4])
                if resultId and pb.lot and resultId ~= pb.lot.id then return end
                if (t[2] ~= "0" and t[2] ~= "1") or (t[4] and not resultId)
                    or (ok and (resultId or t[5]) and t[5] ~= "buyout") then
                    AP:StopAuctionEngine("Выкуп не подтверждён. Проверьте ставки и почту.")
                    return
                end
                if pb.sameLot or (pb.concurrent and not resultId) then
                    AP:StopAuctionEngine("Одновременные ставки. Проверьте результат на почте и баланс.")
                    return
                end
                eng.pendingBid = nil
                -- If PrimeAH itemBuy panel is open, its OnResult.BID fires ib:Load() immediately:
                -- advance lastSendAt so our next packet respects the server 250ms anti-flood gap.
                local pah = rawget(_G, "PrimeAH")
                if ok and pah and pah.panels and pah.panels.itemBuy and pah.panels.itemBuy:IsShown() then
                    local nextPahAt = GetTime() + 0.12
                    eng.lastSendAt = nextPahAt
                    AP._lastAddonWhispAt = math_max(AP._lastAddonWhispAt or 0, nextPahAt)
                end
                if ok then
                    local dkey = pb.item.dedupKey or tostring(pb.item.itemId)
                    if pb.lot and pb.lot.id then
                        eng.boughtLotIds = eng.boughtLotIds or {}
                        eng.boughtLotIds[pb.lot.id] = true
                    end
                    if pb.item.count and pb.item.count > 0 then
                        pb.item.count = math_max(0, pb.item.count - 1)
                    end
                    if (not pb.item.primeLot) and ((not eng.singleMode) or (pb.item.count or 0) <= 0) then
                        eng.sessionBought[dkey] = true
                    end
                    if pb.item.primeLot and pah and pah.panels and pah.panels.itemBuy and pah.panels.itemBuy:IsShown()
                       and pah.panels.itemBuy.ItemList and type(pah.panels.itemBuy.ItemList.Refresh) == "function" then
                        pcall(pah.panels.itemBuy.ItemList.Refresh, pah.panels.itemBuy.ItemList)
                    end
                    eng.boughtCount = eng.boughtCount + 1
                    local boPaid = pb.lot.buyout or 0
                    eng.spentCopper = eng.spentCopper + boPaid
                    local curMoney = (type(GetMoney) == "function" and tonumber(GetMoney())) or 0
                    if pb.moneyBefore and pb.moneyBefore > 0 then
                        local unreflected = math_min(boPaid, math_max(0, curMoney - (pb.moneyBefore - boPaid)))
                        eng.pendingSpentCopper = (eng.pendingSpentCopper or 0) + unreflected
                    else
                        eng.pendingSpentCopper = (eng.pendingSpentCopper or 0) + boPaid
                    end
                    local stGain = pb.liveStats or pb.item.gainNowStats or 0
                    eng.gainedStats = eng.gainedStats + stGain
                    AnnounceAuctionPurchase(pb.item, pb.lot.buyout or 0, stGain)
                else
                    if IsTransientAuctionErr(srvMsg) and (pb.retries or 0) < 2 then
                        pb.retries = (pb.retries or 0) + 1
                        eng.pendingBid = pb
                        eng.state = "BUY_SEND_BID"
                        eng.waitUntil = math_max(NextSafeSendAt(), GetTime() + (0.85 * pb.retries))
                        eng.timeoutAt = 0
                        eng.statusText = string.format("Охлаждение сервера, повтор %d/2...", pb.retries)
                        FireEngineUpdate()
                        return
                    end
                    if pb.lot and pb.lot.id then eng.failedLotIds[pb.lot.id] = true end
                    eng.failedCount = eng.failedCount + 1
                    eng.lastErr = srvMsg
                    if DEFAULT_CHAT_FRAME and srvMsg ~= "" then
                        AP.Chat("|cff38bdf8[AttuneParser Аук]|r |cffff7070Отказ:|r " .. tostring(pb.item.name or "?") .. " - " .. srvMsg)
                    end
                end
                FireEngineUpdate()
                AdvanceBuyQueue()
            end
        end
    end

    AP:RegisterCallback("AUCTION_FORGE_UPDATED", function()
        if eng.state == "SCANNING" or eng.hasScan then
            for k, v in pairs(AP.auctionForge or {}) do
                eng.scanForgeMap[k] = v
            end
        end
    end)

    local IsServerAHMsg = AP.IsServerAddonMsg

    local engEv = CreateFrame("Frame")
    engEv:RegisterEvent("CHAT_MSG_ADDON")
    engEv:RegisterEvent("AUCTION_HOUSE_CLOSED")
    engEv:RegisterEvent("PLAYER_REGEN_DISABLED")
    engEv:RegisterEvent("PLAYER_MONEY")
    engEv:RegisterEvent("AUCTION_ITEM_LIST_UPDATE")
    engEv:RegisterEvent("CHAT_MSG_SYSTEM")
    engEv:RegisterEvent("UI_ERROR_MESSAGE")
    engEv:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
        if event == "CHAT_MSG_ADDON" then
            if IsServerAHMsg(a3, a4) then
                OnAHAddonMessage(a1, a2)
            end
        elseif event == "PLAYER_MONEY" then
            eng.pendingSpentCopper = 0
            if eng.state == "BLIZZ_WAIT_RESULT" and eng.pendingBlizzBuy then
                local b = eng.pendingBlizzBuy
                local curM = (type(GetMoney) == "function" and tonumber(GetMoney())) or (b.moneyBefore or 0)
                if curM < (b.moneyBefore or 0) then
                    ConfirmBlizzBuy()
                end
            end
        elseif event == "UI_ERROR_MESSAGE" and eng.state == "BLIZZ_WAIT_RESULT" and eng.pendingBlizzBuy then
            RejectBlizzBuy(type(a1) == "string" and a1 or "Ошибка выкупа")
        elseif event == "CHAT_MSG_SYSTEM" and type(a1) == "string" then
            if eng.state == "BLIZZ_WAIT_RESULT" and eng.pendingBlizzBuy then
                if IsBlizzAuctionFailMsg(a1) then
                    RejectBlizzBuy(a1)
                    return
                elseif IsBlizzAuctionWinMsg(a1) then
                    ConfirmBlizzBuy()
                    return
                end
            end
            if eng.lastBlizzBuy then
                local lb = eng.lastBlizzBuy
                if (GetTime() - (lb.at or 0)) <= 2.5 then
                    if IsBlizzAuctionFailMsg(a1) then
                        eng.lastBlizzBuy = nil
                        if lb.dkey then eng.sessionBought[lb.dkey] = nil end
                        eng.boughtCount = math_max(0, (eng.boughtCount or 1) - 1)
                        eng.spentCopper = math_max(0, (eng.spentCopper or 0) - (lb.buyout or 0))
                        eng.gainedStats = math_max(0, (eng.gainedStats or 0) - (lb.stats or 0))
                        eng.failedCount = (eng.failedCount or 0) + 1
                        eng.statusText = a1
                        FireEngineUpdate()
                    end
                else
                    eng.lastBlizzBuy = nil
                end
            end
        elseif event == "AUCTION_ITEM_LIST_UPDATE" then
            if eng.state == "BLIZZ_BUY" then
                local now = GetTime()
                if (eng.waitUntil or 0) > (now + 0.05) then
                    eng.waitUntil = now + 0.05
                end
            end
        elseif event == "AUCTION_HOUSE_CLOSED" then
            eng.postScanNoteUntil = 0
            if eng.state ~= "IDLE" then
                AP:StopAuctionEngine("Аукцион закрыт")
            end
            eng.hasScan = false
            eng.scanResults = nil
            eng.scanForgeMap = {}
            FireEngineUpdate()
        elseif event == "PLAYER_REGEN_DISABLED" then
            if eng.state ~= "IDLE" then
                AP:StopAuctionEngine("Остановлено: вход в бой")
            end
        end
    end)
end

---------------------------------------------------------------------------
-- 2B. Самодостаточный помощник аукциона (PrimeAuctionHouse + 3.3.5 UI)
---------------------------------------------------------------------------
do
    local math_floor = math.floor
    local aucBtn, aucFrame
    local aucRows = {}
    local aucData = {}
    local hookState = { prime = false, blizz = false }

    local SORT_ORDER = { "gps", "stats", "price" }
    local SORT_LABELS = {
        gps   = "Сорт: зол./ст.",
        stats = "Сорт: +стат",
        price = "Сорт: цена",
    }

    local function IsAnyAuctionOpen()
        local pf = rawget(_G, "PrimeAuctionHouseFrame")
        if pf and pf:IsShown() then return true, "prime", pf end
        local af = rawget(_G, "AuctionFrame")
        if af and af:IsShown() then return true, "blizz", af end
        return false, nil, nil
    end

    local function ApplyDefaultAuctionBtnSkin(b)
        b:SetSize(134, 24)
        PS.StyleBtn(b, "gold")

        local fs = PS.MakeText(b, "B", 11.5, "GameFontNormalSmall")
        fs:SetPoint("CENTER", 0, 0)
        fs:SetText("|cffffd200Поглощение|r")
        b.label = fs

        if PS.AttachBtnIcon then
            PS.AttachBtnIcon(b, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", 14)
        end
    end

    local curAucAnchor = nil

    local function PositionAuctionBtn(anchor)
        if not aucBtn then return end
        local saved = AP:GetSetting("aucBtnPos")
        aucBtn:ClearAllPoints()
        if type(saved) == "table" and saved.point and saved.x and saved.y then
            aucBtn:SetPoint(saved.point, UIParent, saved.relPoint or saved.point, saved.x, saved.y)
        elseif anchor then
            local aname = anchor.GetName and anchor:GetName() or ""
            if aname == "PrimeAuctionHouseFrame" then
                aucBtn:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -12, 6)
            else
                aucBtn:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -38, -6)
            end
        else
            aucBtn:SetPoint("TOP", UIParent, "TOP", 0, -40)
        end
    end

    local function AnchorAuctionFrame(anchor)
        if not aucFrame then return end
        anchor = anchor or curAucAnchor or select(3, IsAnyAuctionOpen())
        curAucAnchor = anchor
        local docked = AP:GetSetting("aucDocked") ~= false
        if aucFrame.dockBtn and aucFrame.dockBtn.label then
            aucFrame.dockBtn.label:SetText(docked and "Открепить" or "Прикрепить")
        end
        aucFrame:ClearAllPoints()
        if not docked then
            local pos = AP:GetSetting("aucFramePos")
            if type(pos) == "table" and pos.point and pos.x and pos.y then
                aucFrame:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x, pos.y)
                return
            end
        end
        if anchor then
            local right = anchor.GetRight and anchor:GetRight() or 0
            local uiRight = UIParent.GetRight and UIParent:GetRight() or 1280
            local w = aucFrame:GetWidth() or 458
            if right > 0 and (right + w + 8) > uiRight then
                aucFrame:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -4, 0)
            else
                aucFrame:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 4, 0)
            end
        else
            aucFrame:SetPoint("RIGHT", UIParent, "RIGHT", -24, 20)
        end
    end

    local function FormatCoins(c)
        c = tonumber(c) or 0
        if c <= 0 then return "-" end
        local g = math_floor(c / 10000)
        local s = math_floor((c % 10000) / 100)
        if g >= 100 then
            return string.format("%d з.", g)
        elseif g > 0 then
            return string.format("%dз %02dс", g, s)
        end
        return string.format("%dс %02dм", s, c % 100)
    end

    local FormatCoinsFull = FormatCoinsPlain

    local lastAucErr = nil
    local function ReportAucErr(where, err)
        local msg = tostring(where) .. ": " .. tostring(err)
        if lastAucErr ~= msg then
            lastAucErr = msg
            AP.Chat("|cffff4040[AttuneParser AucErr]|r " .. msg)
        end
    end

    local function IsEBFocused(eb)
        if not eb then return false end
        if type(GetCurrentKeyBoardFocus) == "function" and GetCurrentKeyBoardFocus() == eb then return true end
        if eb._apFocused then return true end
        if type(eb.HasFocus) == "function" and eb:HasFocus() then return true end
        return false
    end

    local function MakeNumericInput(parent, labelText, x, y, boxW, settingKey, tipTitle, tipText, allowDecimal)
        local lbl = PS.MakeText(parent, "R", 11)
        lbl:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 3)
        lbl:SetText("|cffcbd5e1" .. labelText .. "|r")

        local wrap = CreateFrame("Frame", nil, parent)
        wrap:SetSize(boxW, 20)
        wrap:SetPoint("LEFT", lbl, "RIGHT", 4, 0)
        PS.StyleInput(wrap)

        local eb = CreateFrame("EditBox", nil, wrap)
        eb:SetPoint("TOPLEFT", wrap, "TOPLEFT", 4, -2)
        eb:SetPoint("BOTTOMRIGHT", wrap, "BOTTOMRIGHT", -4, 2)
        if not allowDecimal and eb.SetNumeric then eb:SetNumeric(true) end
        if eb.SetMaxLetters then eb:SetMaxLetters(allowDecimal and 7 or 6) end
        if eb.SetJustifyH then eb:SetJustifyH("CENTER") end
        if PS.ApplyFont then PS.ApplyFont(eb, "B", 11) end
        PS.WireEditBox(eb, wrap)
        local function FormatNum(v)
            v = tonumber(v) or 0
            if allowDecimal and v > 0 and v ~= math_floor(v) then
                return (string.format("%.2f", v):gsub("%.?0+$", ""))
            end
            return tostring(math_floor(v + 0.5))
        end
        eb:SetText(FormatNum(AP:GetSetting(settingKey)))

        local function Commit()
            local raw = tostring(eb:GetText() or ""):gsub(",", "."):gsub("[^0-9%.]", "")
            local v = tonumber(raw) or 0
            if v < 0 then v = 0 end
            if not allowDecimal then v = math_floor(v + 0.5) else v = math_floor(v * 100 + 0.5) / 100 end
            AP:SetSetting(settingKey, v)
            eb:SetText(FormatNum(v))
        end
        eb:HookScript("OnEditFocusGained", function(self) self._apFocused = true end)
        eb:HookScript("OnEditFocusLost", function(self) self._apFocused = false; Commit() end)
        eb:SetScript("OnEnterPressed", function(self) self:ClearFocus(); Commit() end)
        eb:SetScript("OnEscapePressed", function(self) self:SetText(FormatNum(AP:GetSetting(settingKey))); self:ClearFocus() end)

        local function ShowTip(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200" .. tipTitle .. "|r")
            GameTooltip:AddLine(tipText, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end
        wrap:SetScript("OnEnter", ShowTip)
        wrap:SetScript("OnLeave", function() GameTooltip:Hide() end)
        eb:HookScript("OnEnter", ShowTip)
        eb:HookScript("OnLeave", function() GameTooltip:Hide() end)
        return eb, wrap
    end

    local function MakeCompactToggle(parent, x, y, w, labelText, settingKey, tipTitle, tipText)
        local b = CreateFrame("Button", nil, parent)
        b:SetSize(w, 20)
        b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
        b:RegisterForClicks("LeftButtonUp")

        local chk = CreateFrame("Frame", nil, b)
        chk:SetSize(14, 14)
        chk:SetPoint("LEFT", b, "LEFT", 0, 0)
        local mark = chk:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        mark:SetPoint("CENTER", 0, 0)
        b.chk = chk
        b.mark = mark

        local fs = PS.MakeText(b, "R", 11)
        fs:SetPoint("LEFT", chk, "RIGHT", 5, 0)
        fs:SetText(labelText)
        b.label = fs

        function b:Sync()
            local on = (AP:GetSetting(settingKey) == true)
            PS.StyleCheck(self.chk, self.mark, on)
            self.label:SetTextColor(on and 0.94 or 0.56, on and 0.96 or 0.60, on and 0.98 or 0.68)
        end
        b:SetScript("OnClick", function(self)
            AP:SetSetting(settingKey, not (AP:GetSetting(settingKey) == true))
            self:Sync()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200" .. tipTitle .. "|r")
            GameTooltip:AddLine(tipText, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:Sync()
        return b
    end

    local function EnsureAuctionFrame()
        if aucFrame then return aucFrame end
        local f = CreateFrame("Frame", "AP_AuctionFrame", UIParent)
        f:SetSize(458, 538)
        f:SetPoint("RIGHT", UIParent, "RIGHT", -24, 20)
        f:SetFrameStrata("MEDIUM")
        f:SetToplevel(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", function(self)
            self._dragging = true
            self:StartMoving()
        end)
        f:SetScript("OnDragStop", function(self)
            if not self._dragging then return end
            self._dragging = false
            self:StopMovingOrSizing()
            local pt, _, rpt, x, y = self:GetPoint(1)
            if pt then
                AP:SetSetting("aucFramePos", { point = pt, relPoint = rpt or pt, x = math_floor(x + 0.5), y = math_floor(y + 0.5) })
            end
            AP:SetSetting("aucDocked", false)
            AnchorAuctionFrame()
        end)
        f:SetClampedToScreen(true)
        f:Hide()
        PS.ApplyWindow(f)
        table.insert(UISpecialFrames, "AP_AuctionFrame")

        local cl = CreateFrame("Button", nil, f)
        cl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -10)
        PS.StyleClose(cl, 22)
        cl:SetScript("OnClick", function()
            AP:SetSetting("aucFrameOpen", false)
            f:Hide()
        end)

        f.dockBtn = PS.MakeBtn(f, 84, 20, "Открепить", "dark")
        f.dockBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -38, -10)
        f.dockBtn:SetScript("OnClick", function()
            if AP:GetSetting("aucDocked") == false then
                AP:SetSetting("aucFramePos", nil)
                AP:SetSetting("aucDocked", true)
            else
                local pt, _, rpt, x, y = f:GetPoint(1)
                if pt then
                    AP:SetSetting("aucFramePos", { point = pt, relPoint = rpt or pt, x = math_floor(x + 0.5), y = math_floor(y + 0.5) })
                end
                AP:SetSetting("aucDocked", false)
            end
            AnchorAuctionFrame()
        end)
        f.dockBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:SetText("|cffffd200Закрепление окна|r")
            GameTooltip:AddLine("Прикреплено: панель прилипает к интерфейсу аукциона.", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("Откреплено: можно перетаскивать за рамку в любое место.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        f.dockBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        if PS.MakeMedallion then
            local aEmb = PS.MakeMedallion(f, 22, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", false)
            aEmb:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -10)
            f._emblem = aEmb
        end

        local hdr = PS.MakeText(f, "H", 13.5, "GameFontNormal")
        hdr:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 38 or 14, -12)
        hdr:SetSize(290, 16)
        hdr:SetJustifyH("LEFT")
        if hdr.SetWordWrap then hdr:SetWordWrap(false) end
        hdr:SetText("|cffffd200AttuneParser - Аукцион и Автовыкуп|r")

        f.sub = PS.MakeText(f, "R", 11.2)
        f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 38 or 14, -31)
        f.sub:SetSize(408, 16)
        f.sub:SetJustifyH("LEFT")
        if f.sub.SetWordWrap then f.sub:SetWordWrap(false) end
        f.sub:SetText("Нажмите «Скан аука», чтобы найти выгодные вещи к поглощению")

        -- Control Panel (Scan, AutoBuy, Sort, Limits, Filters)
        local ctrl = CreateFrame("Frame", nil, f)
        ctrl:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -51)
        ctrl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -51)
        ctrl:SetHeight(76)
        PS.StyleBox(ctrl, 0.44, false)
        ctrl:SetBackdropBorderColor(0.62, 0.56, 0.36, 0.16)

        -- Row 1: Primary action buttons + Sort
        f.scanBtn = PS.MakeBtn(ctrl, 118, 22, "Скан аука", "gold")
        f.scanBtn:SetPoint("TOPLEFT", ctrl, "TOPLEFT", 6, -6)
        f.scanBtn:SetScript("OnClick", function() AP:StartAuctionScan() end)
        f.scanBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Серверный скан аукциона|r")
            GameTooltip:AddLine("Сканирует Оружие, Доспехи вашего класса, Бижутерию, Плащи и Щиты через серверный протокол PrimeAH (без ручного перелистывания).", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("Внимание: после скана предметов действует серверное охлаждение - покупка сразу после скана недоступна, подождите несколько секунд.", 1.0, 0.80, 0.35, true)
            GameTooltip:Show()
        end)
        f.scanBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        f.buyAllBtn = PS.MakeBtn(ctrl, 186, 22, "Автовыкуп (0)", "green")
        f.buyAllBtn:SetPoint("LEFT", f.scanBtn, "RIGHT", 6, 0)
        f.buyAllBtn:SetScript("OnClick", function() AP:StartAuctionAutoBuy() end)
        f.buyAllBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Безопасный автовыкуп|r")
            GameTooltip:AddLine("По очереди проверяет живые лоты и выкупает только подходящие под лимиты.", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("Защита: перепроверка цены перед выкупом, пропуск своих/уже имеющихся вещей, ЧС и неподтвержденной ковки.", 0.65, 0.92, 0.72, true)
            GameTooltip:AddLine("После скана предметов действует серверное охлаждение: покупка сразу после скана недоступна, подождите несколько секунд.", 1.0, 0.80, 0.35, true)
            GameTooltip:AddLine("Повторное нажатие мгновенно останавливает очередь.", 0.95, 0.75, 0.45, true)
            GameTooltip:Show()
        end)
        f.buyAllBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        f.sortBtn = PS.MakeBtn(ctrl, 110, 22, SORT_LABELS[AP:GetSetting("aucSortBy") or "gps"] or SORT_LABELS.gps, "dark")
        f.sortBtn:SetPoint("TOPRIGHT", ctrl, "TOPRIGHT", -6, -6)
        f.sortBtn:SetScript("OnClick", function()
            local cur = AP:GetSetting("aucSortBy") or "gps"
            local nextIdx = 1
            for i, k in ipairs(SORT_ORDER) do
                if k == cur then nextIdx = (i % #SORT_ORDER) + 1; break end
            end
            AP:SetSetting("aucSortBy", SORT_ORDER[nextIdx])
        end)
        f.sortBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Сортировка списка|r")
            GameTooltip:AddLine("Переключает порядок: зол./стат (лучшая выгода), +стат (макс. прирост), цена (дешевле).", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("Недостающие вещи всегда сверху; уже имеющиеся, купленные и пропущенные автоматически уходят вниз.", 0.65, 0.92, 0.72, true)
            GameTooltip:Show()
        end)
        f.sortBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        -- Row 2: Numeric limits
        f.maxPriceEB, f.maxPriceWrap = MakeNumericInput(ctrl, "Макс. з.:", 8, -32, 54, "aucMaxPriceGold",
            "Максимальная цена за 1 вещь (золото)", "Лоты дороже этой суммы не будут выкупаться автоматически. 0 - без лимита цены (осторожно).")
        f.maxGpsEB, f.maxGpsWrap = MakeNumericInput(ctrl, "з./стат:", 142, -32, 46, "aucMaxPerStatGold",
            "Максимум золота за +1 стат", "Например, при лимите 1.5 лот с +10 стат купится не дороже 15 зол. Поддерживаются дробные значения (0.5, 2.5). 0 - отключено.", true)
        f.reserveEB, f.reserveWrap = MakeNumericInput(ctrl, "Резерв з.:", 268, -32, 58, "aucReserveGold",
            "Несгораемый остаток золота", "Автовыкуп остановится, если покупка опустит ваш баланс ниже этой суммы. 0 - без резерва.")

        -- Row 3: Quick toggles (all 5 fit cleanly within 434px)
        f.chkNew = MakeCompactToggle(ctrl, 8, -54, 62, "Новые", "aucBuyNew",
            "Автовыкуп новых вещей", "Выкупать непоглощенные предметы (дадут минимум +20% статов).")
        f.chkForge = MakeCompactToggle(ctrl, 72, -54, 60, "Ковка", "aucBuyForge",
            "Автовыкуп подтвержденной ковки", "Выкупать вещи с тиром ковки выше текущего.")
        f.chkTitan = MakeCompactToggle(ctrl, 134, -54, 82, "До Титана", "aucBuyToTitan",
            "Автовыкуп вещей без фул Титана (для ковки)", "Разрешает автовыкуп 1 копии вещей, которые еще не поглощены до Титана (90%), даже если тир лота обычный - чтобы перековать их у Вальдриса. Всегда соблюдает Макс. з., Резерв з. и «Без дублей».")
        f.chkRecipes = MakeCompactToggle(ctrl, 218, -54, 74, "Рецепты", "aucBuyRecipes",
            "Скан и автовыкуп неизученных рецептов", "Ищет и выкупает только те неизученные рецепты ваших профессий, которые можно изучить прямо сейчас (хватает навыка профессии, уровня персонажа и остальных требований; проверяет «Уже известно», сумки/банк, лимит «Макс. з.» и резерв).")
        f.chkSkipOwned = MakeCompactToggle(ctrl, 296, -54, 130, "Без дублей", "aucSkipOwned",
            "Пропускать уже имеющиеся (сумки/банк)", "Не покупать вещь или рецепт, если они уже лежат в сумках, надеты, в банке, Банке вещей или у сборщика.")

        local listBox = CreateFrame("Frame", nil, f)
        listBox:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -133)
        listBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 36)
        PS.StyleBox(listBox, 0.38, false)
        listBox:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.11)

        f.emptyTxt = PS.MakeText(listBox, "R", 12)
        if f.emptyTxt.SetSpacing then f.emptyTxt:SetSpacing(3) end
        f.emptyTxt:SetPoint("CENTER", listBox, "CENTER", 0, 0)
        f.emptyTxt:SetSize(380, 56)
        f.emptyTxt:SetJustifyH("CENTER")
        f.emptyTxt:SetText("|cff94a3b8Подходящих лотов пока нет.\nНажмите «Скан аука» сверху или выберите категорию на аукционе.|r")
        f.emptyTxt:Hide()

        local RVIS = 12
        local RH = 30
        local sf
        sf = PS.AttachScroll(listBox, RVIS * RH, RH, RVIS, function(offArg)
            local off = offArg or (sf and sf.offset) or 0
            local eng = AP.aucEngine
            local opts = eng and eng.GetAutoBuyOpts and eng.GetAutoBuyOpts() or {}
            local engineBusy = eng and eng.state ~= "IDLE"
            for i = 1, RVIS do
                local r = aucRows[i]
                local it = aucData[off + i]
                if r then
                    if it then
                        r._it = it
                        local elig, code, rtxt = AP:EvaluateAuctionAutoBuy(it, opts)
                        r._elig = elig
                        r._eligCode = code
                        r._eligReason = rtxt
                        if r.ic then
                            local tx = (it.itemId and type(GetItemIcon) == "function" and GetItemIcon(it.itemId))
                                or (it.itemId and type(GetItemInfo) == "function" and select(10, GetItemInfo(it.link or it.itemId)))
                                or "Interface\\Icons\\INV_Misc_QuestionMark"
                            r.ic:SetTexture(tx)
                        end
                        if r.icBox and ITEM_QUALITY_COLORS then
                            local qc = ITEM_QUALITY_COLORS[it.quality or 2]
                            if qc then r.icBox:SetBackdropBorderColor(qc.r, qc.g, qc.b, elig and 0.65 or 0.35) end
                        end
                        local tg
                        if code == "bought" then
                            tg = "|cff34d399[Купл.]|r "
                        elseif code == "skipped" then
                            tg = "|cff94a3b8[Проп.]|r "
                        elseif code == "owned" then
                            tg = "|cff94a3b8[Есть]|r "
                        elseif code == "own" or it.own then
                            tg = "|cff94a3b8[Свой]|r "
                        elseif code == "blacklist" then
                            tg = "|cffff6060[ЧС]|r "
                        elseif it.ownedWhere then
                            tg = "|cfffbbf24[Есть]|r "
                        elseif it.isRecipe then
                            tg = "|cff38bdf8[Рец]|r "
                        elseif it.isNew then
                            tg = "|cff40ff40[Нов]|r "
                        elseif it.needsForgeCheck then
                            tg = (opts.buyToTitan == true) and "|cffc084fc[Тит]|r " or "|cffffd200[Пров.]|r "
                        else
                            tg = "|cffffd200[Ков]|r "
                        end
                        r.nameTxt:SetText(tg .. ItemColorName(it))
                        local statStr
                        if it.isRecipe then
                            local rCol = it.uncachedMeta and "|cff94a3b8" or (it.recipeSkillLow and "|cfffbbf24" or "|cff38bdf8")
                            statStr = rCol .. tostring(it.lotTierName or "Рецепт") .. "|r"
                        elseif (it.gainNowStats or 0) > 0 then
                            if it.goldPerStat then
                                statStr = string.format("|cff40ff40+%d|r |cff94a3b8(%.1fз)|r", it.gainNowStats, it.goldPerStat)
                            else
                                statStr = "|cff40ff40+" .. it.gainNowStats .. " ст.|r"
                            end
                        elseif it.needsForgeCheck and (it.remainStats or 0) > 0 and opts.buyToTitan == true then
                            statStr = "|cffc084fcдо 90%:|r |cff40ff40+" .. it.remainStats .. "|r"
                        else
                            statStr = "|cff94a3b8" .. (it.lotTierName or "?") .. "|r"
                        end
                        r.tierTxt:SetText(statStr)
                        local pCol = elig and "|cfffbbf24" or ((code == "over_max_price" or code == "over_gps" or code == "reserve" or code == "no_money") and "|cffff7878" or "|cff94a3b8")
                        r.priceTxt:SetText(pCol .. FormatCoins(it.buyout) .. "|r")

                        if r.buyBtn then
                            local baseCanBuy = (not engineBusy) and (not it.own) and (not it.commodity) and ((it.buyout or 0) > 0) and code ~= "bought" and (not it.isCompleted)
                            local isDupDash = baseCanBuy and (code == "unverified_forge")
                            local canSingle = baseCanBuy and (code ~= "unverified_forge")
                            r._isDupDash = isDupDash
                            r._canAnySingle = canSingle or isDupDash
                            -- Keep buyBtn enabled so clicks never fall through to parent row's SearchByName
                            r.buyBtn:Enable()
                            PS.PaintBtn(r.buyBtn, "dark")
                            if code == "bought" then
                                r._buyAction = "bought"
                                r.buyBtn.label:SetText("|cff34d399ОК|r")
                                r.buyBtn:SetAlpha(0.65)
                            elseif canSingle then
                                r._buyAction = "buy"
                                r.buyBtn.label:SetText(elig and "|cff86efacКуп.|r" or "Куп.")
                                r.buyBtn:SetAlpha(elig and 1.0 or 0.72)
                            elseif isDupDash then
                                r._buyAction = "dup"
                                r.buyBtn.label:SetText("|cffcbd5e1-|r")
                                r.buyBtn:SetAlpha(0.75)
                            elseif engineBusy then
                                r._buyAction = "busy"
                                r.buyBtn.label:SetText("|cff94a3b8...|r")
                                r.buyBtn:SetAlpha(0.55)
                            elseif it.commodity and (not it.own) and ((it.buyout or 0) > 0) then
                                r._buyAction = "commodity"
                                r.buyBtn.label:SetText("|cff38bdf8Откр|r")
                                r.buyBtn:SetAlpha(0.85)
                            else
                                r._buyAction = "none"
                                r.buyBtn.label:SetText("-")
                                r.buyBtn:SetAlpha(0.35)
                            end
                        end
                        r:SetAlpha((code == "bought" or code == "skipped" or code == "owned" or code == "own" or it.own or code == "blacklist") and 0.62 or 1.0)
                        r:Show()
                    else
                        r._it = nil
                        r:Hide()
                    end
                end
            end
        end)
        sf:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
        sf:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -4, 4)
        f.sf = sf

        for i = 1, RVIS do
            local r = CreateFrame("Button", nil, sf)
            r:SetHeight(RH - 2)
            r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * RH)
            r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", -16, -(i - 1) * RH)
            r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            PS.StyleScrollRow(r, (i % 2) == 1)

            r.icBox = CreateFrame("Frame", nil, r)
            r.icBox:SetSize(21, 21)
            r.icBox:SetPoint("LEFT", r, "LEFT", 5, 0)
            PS.StyleBox(r.icBox, 0.72, false)
            r.ic = r.icBox:CreateTexture(nil, "ARTWORK")
            r.ic:SetPoint("TOPLEFT", 1, -1)
            r.ic:SetPoint("BOTTOMRIGHT", -1, 1)
            r.ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r.ic:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")

            r.buyBtn = PS.MakeBtn(r, 46, 20, "Куп.", "dark")
            r.buyBtn:SetPoint("RIGHT", r, "RIGHT", -4, 0)
            r.buyBtn:SetScript("OnClick", function()
                local it = r._it
                if not it then return end
                local act = r._buyAction
                if act == "buy" or act == "dup" or (not act and r._canAnySingle) then
                    AP:BuySingleAuctionCandidate(it)
                elseif act == "busy" then
                    if AP.aucEngine then
                        AP.aucEngine.statusText = "Дождитесь завершения текущей операции"
                        AP:Fire("AUCTION_ENGINE_UPDATED", AP.aucEngine.state)
                    end
                elseif act == "commodity" then
                    local pah = rawget(_G, "PrimeAH")
                    local openRow = it.primeRow or (it.itemId and {
                        entry = it.itemId, randProp = it.randProp or 0,
                        name = it.name, quality = it.quality, commodity = true,
                    })
                    if pah and pah.frame and pah.frame:IsShown() and openRow and type(pah.ShowCommodityBuy) == "function" then
                        pcall(pah.ShowCommodityBuy, openRow)
                    end
                end
            end)
            r.buyBtn:SetScript("OnEnter", function(self)
                local it = r._it
                if not it then return end
                if r._isDupDash then
                    self.label:SetText("|cff38bdf8Дубль|r")
                    self:SetAlpha(1.0)
                    PS.PaintBtn(self, "gold")
                end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if r._isDupDash then
                    GameTooltip:SetText("|cffffd200Купить дубль для ковки до Титана|r")
                    GameTooltip:AddLine("Предмет: " .. ItemColorName(it), 1, 1, 1)
                    GameTooltip:AddLine(string.format("Сейчас поглощено: %s (%d%%) | До Титана (90%%): |cff40ff40+%d стат|r",
                        tostring(it.doneTierName or "Обычный"), tonumber(it.curPct) or 0, tonumber(it.remainStats) or 0), 0.78, 0.90, 1.0, true)
                    GameTooltip:AddLine("Макс. цена выкупа: " .. FormatCoinsFull(it.buyout), 1, 0.85, 0.35)
                    GameTooltip:AddLine("ЛКМ: выкупить 1 копию, чтобы перековать ее у Вальдриса до Титана. Перед покупкой перепроверяется живой лот (цена не вырастет выше указанной).", 0.8, 0.85, 0.9, true)
                else
                    GameTooltip:SetText("|cffffd200Мгновенный выкуп 1 шт.|r")
                    GameTooltip:AddLine("Предмет: " .. ItemColorName(it), 1, 1, 1)
                    GameTooltip:AddLine("Макс. цена выкупа: " .. FormatCoinsFull(it.buyout), 1, 0.85, 0.35)
                    GameTooltip:AddLine("Перед покупкой перепроверяется живой лот (цена не может вырасти выше указанной).", 0.8, 0.85, 0.9, true)
                end
                GameTooltip:Show()
            end)
            r.buyBtn:SetScript("OnLeave", function(self)
                if r._isDupDash then
                    self.label:SetText("|cffcbd5e1-|r")
                    self:SetAlpha(0.75)
                    PS.PaintBtn(self, "dark")
                end
                GameTooltip:Hide()
            end)

            r.priceTxt = PS.MakeText(r, "B", 11)
            r.priceTxt:SetPoint("RIGHT", r.buyBtn, "LEFT", -5, 0)
            r.priceTxt:SetSize(64, 16)
            r.priceTxt:SetJustifyH("RIGHT")
            if r.priceTxt.SetWordWrap then r.priceTxt:SetWordWrap(false) end

            r.tierTxt = PS.MakeText(r, "R", 10.8)
            r.tierTxt:SetPoint("RIGHT", r.priceTxt, "LEFT", -4, 0)
            r.tierTxt:SetSize(78, 16)
            r.tierTxt:SetJustifyH("RIGHT")
            if r.tierTxt.SetWordWrap then r.tierTxt:SetWordWrap(false) end

            r.nameTxt = PS.MakeText(r, "R", 11.2)
            r.nameTxt:SetPoint("LEFT", r.icBox, "RIGHT", 6, 0)
            r.nameTxt:SetPoint("RIGHT", r.tierTxt, "LEFT", -4, 0)
            r.nameTxt:SetHeight(16)
            r.nameTxt:SetJustifyH("LEFT")
            if r.nameTxt.SetWordWrap then r.nameTxt:SetWordWrap(false) end

            r:SetScript("OnClick", function(self, mBtn)
                local it = self._it
                if not it then return end
                if IsControlKeyDown() and it.itemId and type(DressUpItemLink) == "function" then
                    local lnk = AP:GetItemHyperlink(it.itemId, it.link or it.sfx, it.name, it.quality)
                    if lnk then
                        pcall(DressUpItemLink, lnk)
                        return
                    end
                end
                if (IsShiftKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK"))) and it.itemId then
                    AP:InsertItemLink(it.itemId, it.link or it.sfx, it.name, it.quality)
                    return
                end
                if IsAltKeyDown() and mBtn == "LeftButton" then
                    if r._canAnySingle then
                        AP:BuySingleAuctionCandidate(it)
                    end
                    return
                end
                if mBtn == "RightButton" then
                    AP:ToggleAuctionSessionSkip(it)
                    return
                end
                local pah = rawget(_G, "PrimeAH")
                if pah and pah.frame and pah.frame:IsShown() then
                    if pah.panels and pah.panels.itemBuy and pah.panels.itemBuy:IsShown() and it.primeLot and type(pah.panels.itemBuy.Select) == "function" then
                        pcall(pah.panels.itemBuy.Select, pah.panels.itemBuy, it.primeLot)
                        return
                    end
                    local openRow = it.primeRow or (it.itemId and {
                        entry = it.itemId,
                        randProp = it.randProp or 0,
                        name = it.name,
                        quality = it.quality,
                        commodity = it.commodity and true or false,
                    })
                    if openRow then
                        if it.commodity and type(pah.ShowCommodityBuy) == "function" then
                            pcall(pah.ShowCommodityBuy, openRow)
                            return
                        elseif type(pah.ShowItemBuy) == "function" then
                            pcall(pah.ShowItemBuy, openRow)
                            return
                        end
                    end
                    if type(pah.SearchByName) == "function" and it.name then
                        pcall(pah.SearchByName, it.name)
                    end
                elseif _G.BrowseName and it.name then
                    _G.BrowseName:SetText(it.name)
                    if type(_G.AuctionFrameBrowse_Search) == "function" then
                        pcall(_G.AuctionFrameBrowse_Search)
                    end
                end
            end)

            r:SetScript("OnEnter", function(self)
                local it = self._it
                if not it then return end
                if PS.AnchorSideTooltip then
                    PS.AnchorSideTooltip(GameTooltip, self, aucFrame)
                else
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                end
                local abLine = self._elig
                    and "|cff40ff40Автовыкуп: Подходит|r"
                    or ("|cffffa040Автовыкуп: Пропуск - " .. tostring(self._eligReason or "?") .. "|r")
                if it.isRecipe then
                    local okH = pcall(GameTooltip.SetHyperlink, GameTooltip, it.link or ("item:" .. it.itemId))
                    if not okH then
                        GameTooltip:SetText(ItemColorName(it))
                    end
                    GameTooltip:AddLine(" ")
                    local skNote = (it.recipeReqSkill and it.recipeReqSkill > 0)
                        and string.format(" (навык %d, ваш %d)", it.recipeReqSkill, it.recipeMySkill or 0) or ""
                    GameTooltip:AddLine(string.format("|cff38bdf8Рецепт:|r %s%s | Выкуп: %s%s",
                        tostring(it.recipeProfName or "Профессия"), skNote, FormatCoinsFull(it.buyout), it.own and " (ваш)" or ""), 0.9, 0.94, 1.0, true)
                    GameTooltip:AddLine(abLine, 1, 1, 1, true)
                    GameTooltip:AddLine("|cff94a3b8ЛКМ: открыть лот | ПКМ: пропустить в сессии | Alt+ЛКМ / Куп.: выкупить | Shift+ЛКМ: в чат|r", 0.7, 0.75, 0.85, true)
                else
                    local gpsPart = it.goldPerStat and string.format(" | %.1f зол./стат", it.goldPerStat) or ""
                    AP:BuildItemTooltip(GameTooltip, it.itemId, {
                        sfx = it.sfx,
                        link = it.link,
                        name = it.name,
                        quality = it.quality,
                        tier = it.lotTier,
                        extraLine = string.format("Лот аука: %s | Выкуп: %s%s (+%d%%, +%d стат%s)\n%s",
                            tostring(it.lotTierName or "?"), FormatCoinsFull(it.buyout), it.own and " (ваш)" or "",
                            it.gainNowPct or 0, it.gainNowStats or 0, gpsPart, abLine),
                        hint = "|cff94a3b8ЛКМ: открыть лот | ПКМ: пропустить в сессии | Alt+ЛКМ / Куп.: выкупить | Shift+ЛКМ: в чат|r",
                    })
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)

            aucRows[i] = r
        end
        f.rows = aucRows

        f.footTxt = PS.MakeText(f, "R", 11)
        f.footTxt:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 12)
        f.footTxt:SetSize(230, 16)
        f.footTxt:SetJustifyH("LEFT")
        if f.footTxt.SetWordWrap then f.footTxt:SetWordWrap(false) end
        f.footTxt:SetText("|cff94a3b8Сессия: куплено 0|r")

        local resetBtn = PS.MakeBtn(f, 76, 22, "Сброс", "dark")
        resetBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -134, 8)
        resetBtn:SetScript("OnClick", function() AP:ResetAuctionSession() end)
        resetBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Сброс сессии аукциона|r")
            GameTooltip:AddLine("Очищает счетчики покупок и список вручную пропущенных позиций.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        resetBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        local openAp = PS.MakeBtn(f, 116, 22, "AttuneParser", "dark")
        openAp:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 8)
        openAp:SetScript("OnClick", function() AP:OpenUI("top") end)

        f:HookScript("OnHide", function()
            for _, eb in ipairs({ f.maxPriceEB, f.maxGpsEB, f.reserveEB }) do
                if eb and eb.ClearFocus then eb:ClearFocus() end
                if eb then eb._apFocused = false end
            end
        end)

        aucFrame = f
        return f
    end

    local function UpdatePrimeAHRowBadges()
        local pah = rawget(_G, "PrimeAH")
        if not pah or not pah.browse or not pah.browse.list or not pah.browse.list.rows then return end
        if AP:GetSetting("showAuctionUI") == false then
            for _, row in ipairs(pah.browse.list.rows) do
                if row and row._apTagBox then row._apTagBox:Hide() end
            end
            return
        end
        for _, row in ipairs(pah.browse.list.rows) do
            if row and row:IsShown() and row.data and row.data.entry then
                local eid = row.data.entry
                local sfx = row.data.randProp or 0
                local rec0 = AP.ParseItemRecord and AP.ParseItemRecord(eid) or nil
                local giEq
                if type(GetItemInfo) == "function" then
                    giEq = select(9, GetItemInfo(eid))
                end
                local eqHint = (giEq and giEq ~= "" and giEq) or (rec0 and rec0.inv) or nil
                local metaH = { ilvl = row.data.ilvl, quality = row.data.quality, class = row.data.class, eqLoc = giEq, uidEstimated = (sfx < 0) or nil }
                local uidP = (sfx < 0 and AP.EstimateRandomSuffixFactor) and AP.EstimateRandomSuffixFactor(row.data.ilvl, row.data.quality, eqHint) or 0
                local link = "item:" .. eid .. ":0:0:0:0:0:" .. sfx .. ":" .. uidP
                local host = (row.cells and row.cells[2]) or row
                if not row._apTag then
                    local holder = CreateFrame("Frame", nil, host)
                    holder:SetSize(44, 16)
                    holder:SetFrameLevel((host:GetFrameLevel() or 1) + 6)
                    holder:SetBackdrop(TAG_BACKDROP)
                    holder:SetBackdropColor(0.05, 0.08, 0.12, 0.88)
                    holder:SetBackdropBorderColor(0.25, 0.55, 0.45, 0.7)
                    if host ~= row then
                        holder:SetPoint("RIGHT", host, "RIGHT", -6, 0)
                    else
                        holder:SetPoint("RIGHT", row, "RIGHT", -156, 0)
                    end
                    local fs = PS.MakeText(holder, "B", 10.5)
                    fs:SetPoint("CENTER", holder, "CENTER", 0, 0)
                    fs:SetJustifyH("CENTER")
                    row._apTagBox = holder
                    row._apTag = fs
                end
                local usable = AP:CanHeroAbsorb(eid, link, metaH)
                local info = usable and AP:GetItemInfo(eid, link, metaH) or nil
                local isBl = AP.IsItemBlacklisted and AP:IsItemBlacklisted(eid, nil)
                if info and not info.isCompleted then
                    if isBl then
                        row._apTag:SetText("|cffff5050[ЧС]|r")
                        row._apTagBox:SetBackdropBorderColor(0.85, 0.25, 0.25, 0.85)
                        row._apTagBox:Show()
                    elseif info.isNew then
                        row._apTag:SetText("|cff40ff40+Нов|r")
                        row._apTagBox:SetBackdropBorderColor(0.25, 0.85, 0.35, 0.85)
                        row._apTagBox:Show()
                    elseif info.needsForge then
                        row._apTag:SetText("|cffffd200" .. (info.curPct or 0) .. "%|r")
                        row._apTagBox:SetBackdropBorderColor(0.95, 0.72, 0.18, 0.85)
                        row._apTagBox:Show()
                    else
                        row._apTagBox:Hide()
                    end
                elseif AP:GetSetting("aucBuyRecipes") == true and AP:IsRecipeItem(eid, link, metaH) then
                    local recCand = AP:BuildAuctionRecipeCandidate(eid, row.data.minBuy or 0, 1, row.data.own, row.data.name, row.data.quality, { link = link, class = row.data.class })
                    if recCand and not recCand.uncachedMeta then
                        row._apTag:SetText("|cff38bdf8Рец.|r")
                        row._apTagBox:SetBackdropBorderColor(0.22, 0.74, 0.97, 0.85)
                        row._apTagBox:Show()
                    else
                        row._apTagBox:Hide()
                    end
                else
                    row._apTagBox:Hide()
                end
            elseif row and row._apTagBox then
                row._apTagBox:Hide()
            end
        end
    end

    function AP:RefreshAuctionHelper()
        local isOpen, kind, anchor = IsAnyAuctionOpen()
        if AP:GetSetting("showAuctionUI") == false or not isOpen then
            if aucBtn then aucBtn:Hide() end
            if aucFrame then aucFrame:Hide() end
            return
        end
        curAucAnchor = anchor

        if not aucBtn then
            local b = CreateFrame("Button", "AP_AuctionButton", UIParent)
            b:SetFrameStrata("HIGH")
            b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            b:SetMovable(true)
            b:SetClampedToScreen(true)
            ApplyDefaultAuctionBtnSkin(b)

            b:SetScript("OnMouseDown", function(self, mBtn)
                if mBtn == "LeftButton" and IsShiftKeyDown() then
                    self._dragging = true
                    self:StartMoving()
                end
            end)
            b:SetScript("OnMouseUp", function(self)
                if self._dragging then
                    self._dragging = false
                    self._justDragged = true
                    self:StopMovingOrSizing()
                    local pt, _, rpt, x, y = self:GetPoint(1)
                    if pt and x and y then
                        AP:SetSetting("aucBtnPos", { point = pt, relPoint = rpt or pt, x = math_floor(x + 0.5), y = math_floor(y + 0.5) })
                    end
                end
            end)
            b:SetScript("OnClick", function(self, mBtn)
                if self._justDragged then
                    self._justDragged = false
                    return
                end
                if mBtn == "RightButton" then
                    AP:OpenUI("settings")
                else
                    local ok, af = pcall(EnsureAuctionFrame)
                    if not ok or not af then
                        ReportAucErr("EnsureAuctionFrame(click)", af)
                        return
                    end
                    if af:IsShown() then
                        AP:SetSetting("aucFrameOpen", false)
                        af:Hide()
                    else
                        AP:SetSetting("aucFrameOpen", true)
                        af:Show()
                        local okA, errA = pcall(AnchorAuctionFrame, curAucAnchor or anchor)
                        if not okA then ReportAucErr("AnchorAuctionFrame(click)", errA) end
                        AP:RefreshAuctionHelper()
                    end
                end
            end)
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
                GameTooltip:SetText("|cffffd200AttuneParser: Аукцион и Автовыкуп|r")
                GameTooltip:AddLine("ЛКМ: Открыть/скрыть панель скана и автовыкупа", 0.9, 0.9, 0.9)
                GameTooltip:AddLine("ПКМ: Настройки | Shift+ЛКМ: Переместить", 0.9, 0.9, 0.9)
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            aucBtn = b
        end

        PositionAuctionBtn(anchor)
        aucBtn:Show()

        if AP:GetSetting("aucDocked") ~= false and AP:GetSetting("aucFrameOpen") ~= false then
            local okF, af = pcall(EnsureAuctionFrame)
            if okF and af then
                local okA, errA = pcall(AnchorAuctionFrame, anchor)
                if not okA then ReportAucErr("AnchorAuctionFrame", errA) end
                if not af:IsShown() then af:Show() end
            else
                ReportAucErr("EnsureAuctionFrame", af)
            end
        elseif aucFrame and aucFrame:IsShown() then
            local okA, errA = pcall(AnchorAuctionFrame, anchor)
            if not okA then ReportAucErr("AnchorAuctionFrame(shown)", errA) end
        end

        local okC, cands = pcall(AP.GetActiveAuctionCandidates, AP)
        if not okC or type(cands) ~= "table" then
            if not okC then ReportAucErr("GetActiveAuctionCandidates", cands) end
            cands = {}
        end
        local elig, estCopper, estStats, estRecipes = AP:GetAuctionAutoBuyPreview(cands)
        local eng = AP.aucEngine

        if #elig > 0 then
            aucBtn.label:SetText(string.format("Выкуп: |cff40ff40%d|r", #elig))
        elseif #cands > 0 then
            aucBtn.label:SetText(string.format("Лоты: |cffffd200%d|r", #cands))
        else
            aucBtn.label:SetText("Поглощение")
        end

        if aucFrame and aucFrame:IsShown() then
            aucData = cands
            local isScanning = eng and (eng.state == "SCANNING" or (eng.state == "WAIT_HELLO" and eng.waitHelloGoal == "SCAN"))
            local isBuying = eng and (eng.state == "BUY_FETCH_LOTS" or eng.state == "BUY_SEND_BID" or eng.state == "BUY_WAIT_RESULT" or eng.state == "BLIZZ_BUY" or eng.state == "BLIZZ_WAIT_RESULT" or (eng.state == "WAIT_HELLO" and type(eng.waitHelloGoal) == "table"))

            if isScanning then
                aucFrame.scanBtn.label:SetText("|cffff7878Стоп скан|r")
                aucFrame.buyAllBtn:Disable()
            else
                aucFrame.scanBtn.label:SetText(kind == "prime" and "Скан аука" or "Обновить")
                aucFrame.buyAllBtn:Enable()
            end

            if isBuying then
                aucFrame.buyAllBtn.label:SetText(string.format("|cffff7878Стоп (%d/%d)|r", eng.buyIdx or 0, eng.buyTotal or 0))
                PS.PaintBtn(aucFrame.buyAllBtn, "red")
                aucFrame.buyAllBtn:Enable()
                aucFrame.scanBtn:Disable()
            else
                aucFrame.scanBtn:Enable()
                aucFrame.buyAllBtn.label:SetText(string.format("Автовыкуп (%d)", #elig))
                PS.PaintBtn(aucFrame.buyAllBtn, #elig > 0 and "green" or "dark")
                if #elig > 0 and not isScanning then aucFrame.buyAllBtn:Enable() else aucFrame.buyAllBtn:Disable() end
            end

            local sortKey = AP:GetSetting("aucSortBy") or "gps"
            aucFrame.sortBtn.label:SetText(SORT_LABELS[sortKey] or SORT_LABELS.gps)

            if not IsEBFocused(aucFrame.maxPriceEB) then
                local mp = tonumber(AP:GetSetting("aucMaxPriceGold")) or 0
                aucFrame.maxPriceEB:SetText(tostring(mp))
                if aucFrame.maxPriceWrap then
                    aucFrame.maxPriceWrap:SetBackdropBorderColor(mp == 0 and 0.95 or 0.42, mp == 0 and 0.55 or 0.46, mp == 0 and 0.20 or 0.56, mp == 0 and 0.65 or 0.22)
                end
            end
            if not IsEBFocused(aucFrame.maxGpsEB) then
                aucFrame.maxGpsEB:SetText(tostring(tonumber(AP:GetSetting("aucMaxPerStatGold")) or 0))
            end
            if not IsEBFocused(aucFrame.reserveEB) then
                aucFrame.reserveEB:SetText(tostring(tonumber(AP:GetSetting("aucReserveGold")) or 0))
            end
            if aucFrame.chkNew then aucFrame.chkNew:Sync() end
            if aucFrame.chkForge then aucFrame.chkForge:Sync() end
            if aucFrame.chkTitan then aucFrame.chkTitan:Sync() end
            if aucFrame.chkRecipes then aucFrame.chkRecipes:Sync() end
            if aucFrame.chkSkipOwned then aucFrame.chkSkipOwned:Sync() end

            local postScanCooldown = (kind == "prime") and eng and ((eng.postScanNoteUntil or 0) > GetTime())
            if isScanning or isBuying then
                aucFrame.sub:SetText("|cff38bdf8" .. tostring(eng.statusText or "Выполнение...") .. "|r")
            elseif postScanCooldown then
                aucFrame.sub:SetText("|cffffd200Охлаждение после скана: покупка сразу недоступна (~5 сек)|r")
            elseif #elig > 0 then
                local recTail = (estRecipes and estRecipes > 0) and string.format(", |cff38bdf8рец: %d|r", estRecipes) or ""
                if estStats > 0 then
                    aucFrame.sub:SetText(string.format("Лотов: %d | Под выкуп: |cff40ff40%d|r (~%s, |cff40ff40+%d стат|r%s)",
                        #cands, #elig, FormatCoins(estCopper), estStats, recTail))
                else
                    aucFrame.sub:SetText(string.format("Лотов: %d | Под выкуп: |cff40ff40%d|r (~%s%s)",
                        #cands, #elig, FormatCoins(estCopper), recTail))
                end
            elseif eng and eng.statusText ~= "" and #cands == 0 then
                aucFrame.sub:SetText("|cffcbd5e1" .. eng.statusText .. "|r")
            else
                aucFrame.sub:SetText(string.format("Найдено лотов: |cffffd200%d|r | Под текущие лимиты: 0", #cands))
            end

            if aucFrame.footTxt then
                if eng and eng.boughtCount > 0 then
                    aucFrame.footTxt:SetText(string.format("Куплено: |cff40ff40%d|r (-%s, |cff40ff40+%d стат|r)",
                        eng.boughtCount, FormatCoins(eng.spentCopper), eng.gainedStats))
                else
                    aucFrame.footTxt:SetText(kind == "prime"
                        and "|cff94a3b8Режим: PrimeAH (серверный протокол)|r"
                        or "|cff94a3b8Режим: Классический аукцион 3.3.5|r")
                end
            end

            if aucFrame.emptyTxt then
                if #cands == 0 then aucFrame.emptyTxt:Show() else aucFrame.emptyTxt:Hide() end
            end
            local scanTs = (eng and eng.scanTime) or 0
            local keepScroll = (aucFrame._lastScanTime == scanTs and aucFrame._lastSortKey == sortKey)
            aucFrame._lastScanTime = scanTs
            aucFrame._lastSortKey = sortKey
            local okS, errS = pcall(aucFrame.sf.SetTotal, aucFrame.sf, #cands, keepScroll)
            if not okS then ReportAucErr("SetTotal", errS) end
        end

        local okB, errB = pcall(UpdatePrimeAHRowBadges)
        if not okB then ReportAucErr("UpdatePrimeAHRowBadges", errB) end
    end

    function AP:DebugAuction()
        local isOpen, kind = IsAnyAuctionOpen()
        local pah = rawget(_G, "PrimeAH")
        local eng = AP.aucEngine
        local brCnt = (pah and pah.browse and pah.browse.list and type(pah.browse.list.data) == "table") and #pah.browse.list.data or -1
        local cCnt = #AP:GetActiveAuctionCandidates()
        local eCnt = #AP:GetAuctionAutoBuyPreview()
        AP.Chat(string.format(
            "|cff38bdf8[AP AucDebug]|r open=%s (%s) srvOk=%s state=%s scan=%s rows=%d cands=%d elig=%d bought=%d err=%s",
            tostring(isOpen), tostring(kind), tostring(pah and pah.serverOk),
            tostring(eng and eng.state), tostring(eng and eng.hasScan),
            brCnt, cCnt, eCnt, tonumber(eng and eng.boughtCount) or 0, tostring(lastAucErr)
        ))
    end

    local function RefreshOpenAuction()
        if IsAnyAuctionOpen() then AP:RefreshAuctionHelper() end
    end

    local AfterOnce = AP.AfterOnce or AP.After
    local function QueueAuctionRefresh(delay)
        if IsAnyAuctionOpen() then AfterOnce(delay, RefreshOpenAuction, "ap_auc_refresh") end
    end

    local function TryHookAuctionFrames()
        local pf = rawget(_G, "PrimeAuctionHouseFrame")
        if pf and not hookState.prime then
            hookState.prime = true
            pf:HookScript("OnShow", function() QueueAuctionRefresh(0.08) end)
            pf:HookScript("OnHide", function()
                if AP.aucEngine and AP.aucEngine.state ~= "IDLE" then
                    AP:StopAuctionEngine("Аукцион закрыт")
                end
                AP:RefreshAuctionHelper()
            end)
            local pah = rawget(_G, "PrimeAH")
            if pah and type(hooksecurefunc) == "function" then
                if type(pah.Send) == "function" and not hookState.primeSend then
                    hookState.primeSend = true
                    pcall(hooksecurefunc, pah, "Send", function()
                        local tNow = GetTime()
                        if AP.aucEngine then AP.aucEngine.lastSendAt = math.max(AP.aucEngine.lastSendAt or 0, tNow) end
                        AP._lastAddonWhispAt = math.max(AP._lastAddonWhispAt or 0, tNow)
                    end)
                end
                if type(pah.SetTab) == "function" then
                    pcall(hooksecurefunc, pah, "SetTab", function()
                        QueueAuctionRefresh(0.05)
                    end)
                end
                if pah.browse and pah.browse.list then
                    pcall(hooksecurefunc, pah.browse.list, "Refresh", function()
                        QueueAuctionRefresh(0.05)
                    end)
                end
                if pah.panels and pah.panels.itemBuy and pah.panels.itemBuy.ItemList then
                    pcall(hooksecurefunc, pah.panels.itemBuy.ItemList, "Refresh", function()
                        QueueAuctionRefresh(0.05)
                    end)
                end
            end
        end
        local af = rawget(_G, "AuctionFrame")
        if af and not hookState.blizz then
            hookState.blizz = true
            af:HookScript("OnShow", function() QueueAuctionRefresh(0.08) end)
            af:HookScript("OnHide", function()
                if AP.aucEngine and AP.aucEngine.state ~= "IDLE" then
                    AP:StopAuctionEngine("Аукцион закрыт")
                end
                AP:RefreshAuctionHelper()
            end)
            if type(rawget(_G, "AuctionFrameBrowse_Update")) == "function" and type(hooksecurefunc) == "function" then
                pcall(hooksecurefunc, "AuctionFrameBrowse_Update", function()
                    QueueAuctionRefresh(0.05)
                end)
            end
        end
    end

    AP:RegisterCallback("AUCTION_FORGE_UPDATED", function() QueueAuctionRefresh(0.06) end)
    AP:RegisterCallback("AUCTION_ENGINE_UPDATED", function() QueueAuctionRefresh(0.03) end)
    local function OnAttuneChanged() QueueAuctionRefresh(0.12) end
    AP:RegisterCallback("ATTUNE_UPDATED", OnAttuneChanged)
    AP:RegisterCallback("FORGE_UPDATED", OnAttuneChanged)
    AP:RegisterCallback("PETLOOT_UPDATED", function() QueueAuctionRefresh(0.15) end)
    AP:RegisterCallback("SERVER_SYNC_UPDATED", function(_, tag)
        if tag == "ASMSG_WH_SET" or tag == "ASMSG_IB_RES" then QueueAuctionRefresh(0.15) end
    end)
    AP:RegisterCallback("SETTINGS_UPDATED", function(_, k)
        if k == "showAuctionUI" or k == "aucBtnPos" or k == "aucDocked" or k == "aucFramePos"
            or k == "aucMaxPriceGold" or k == "aucMaxPerStatGold" or k == "aucReserveGold"
            or k == "aucBuyNew" or k == "aucBuyForge" or k == "aucBuyToTitan" or k == "aucBuyRecipes" or k == "aucSkipOwned" or k == "aucSortBy" then
            AP:RefreshAuctionHelper()
        end
    end)

    local aucEv = CreateFrame("Frame")
    aucEv:RegisterEvent("PLAYER_LOGIN")
    aucEv:RegisterEvent("ADDON_LOADED")
    aucEv:RegisterEvent("AUCTION_HOUSE_SHOW")
    aucEv:RegisterEvent("AUCTION_HOUSE_CLOSED")
    aucEv:RegisterEvent("AUCTION_ITEM_LIST_UPDATE")
    aucEv:RegisterEvent("PLAYER_MONEY")
    aucEv:RegisterEvent("BAG_UPDATE")
    aucEv:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    aucEv:RegisterEvent("SKILL_LINES_CHANGED")
    aucEv:RegisterEvent("TRADE_SKILL_UPDATE")
    aucEv:RegisterEvent("PLAYER_LEVEL_UP")
    aucEv:RegisterEvent("CHAT_MSG_SYSTEM")
    aucEv:SetScript("OnEvent", function(_, event, a1)
        if event == "PLAYER_LOGIN" or (event == "ADDON_LOADED" and (a1 == "PrimeAuctionHouse" or a1 == "Blizzard_AuctionUI")) then
            TryHookAuctionFrames()
        elseif event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_ITEM_LIST_UPDATE" or event == "PLAYER_MONEY" then
            if event ~= "PLAYER_MONEY" then TryHookAuctionFrames() end
            QueueAuctionRefresh(0.10)
        elseif event == "BAG_UPDATE" or event == "PLAYER_EQUIPMENT_CHANGED" then
            QueueAuctionRefresh(0.15)
        elseif event == "SKILL_LINES_CHANGED" or event == "TRADE_SKILL_UPDATE" or event == "PLAYER_LEVEL_UP" then
            if type(AP.InvalidateRecipeKnownCache) == "function" then AP:InvalidateRecipeKnownCache() end
            QueueAuctionRefresh(0.15)
        elseif event == "CHAT_MSG_SYSTEM" and type(a1) == "string" then
            local low = AP.Norm and AP.Norm(a1) or a1:lower()
            if low:find("вы изучили", 1, true) or low:find("новый рецепт", 1, true) or low:find("learned how to create", 1, true) then
                if type(AP.InvalidateRecipeKnownCache) == "function" then AP:InvalidateRecipeKnownCache() end
                QueueAuctionRefresh(0.15)
            end
        elseif event == "AUCTION_HOUSE_CLOSED" then
            if AP.Cancel then AP.Cancel("ap_auc_refresh") end
            AP:RefreshAuctionHelper()
        end
    end)
end
