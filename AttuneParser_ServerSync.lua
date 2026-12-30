-- AttuneParser_ServerSync.lua - Синхронизация с сервером (ASMSG/ACMSG), обёртки ядра и вкладка "Сервер и боссы"
local AP = rawget(_G, "AttuneParser")
if not AP or not AP.ModuleLoaded then return end

---------------------------------------------------------------------------
-- 1. ServerSync (отдельный модуль AttuneParser_ServerSync.lua)
---------------------------------------------------------------------------
do
local math_floor, math_max = math.floor, math.max
local tonumber, tostring, pairs, ipairs = tonumber, tostring, pairs, ipairs
local IsServerAddonMsg = AP.IsServerAddonMsg
local SendAddonWhisp = AP.SendServerWhisp
local HasBit = AP.HasBit
local SendSrv = AP.SendPrimeMessage
local function SendSetting(prefix, body)
    if AP.SendSetting then return AP:SendSetting(prefix, body) end
    return SendSrv(prefix, body)
end
local function RecentRead(prefix, interval)
    local last = AP.GetLastReadAt and AP:GetLastReadAt(prefix)
    return last and GetTime() - last < interval
end
local function GotRead(prefix)
    if AP._observeSync then AP._observeSync(prefix, GetTime()) end
end

local function ToggleBitVal(mask, bitVal, maxMask, on)
    mask = tonumber(mask) or 0
    local cur = AP.HasBitMask(mask, bitVal)
    local want
    if on == nil then
        want = not cur
    else
        want = on and true or false
    end
    if want == cur then return mask % maxMask end
    if want then
        return (mask + bitVal) % maxMask
    else
        return (mask - bitVal) % maxMask
    end
end

local function CharKey()
    local r = (type(GetRealmName) == "function" and GetRealmName()) or "Default"
    local p = (type(UnitName) == "function" and UnitName("player")) or "Player"
    return r .. "|" .. p
end

local function FormatDuration(sec)
    sec = math_max(0, math_floor(tonumber(sec) or 0))
    if sec >= 3600 then
        return string.format("%dч %02dм", math_floor(sec / 3600), math_floor((sec % 3600) / 60))
    elseif sec >= 60 then
        return string.format("%dм %02dс", math_floor(sec / 60), sec % 60)
    end
    return string.format("%dс", sec)
end

local SS = {
    ib = { items = {}, byGuid = {}, cap = 0, capLvl = 0, capMax = 0, dspSkill = 0, dspBatch = false, sfxBatch = false, loaded = false, fullLoaded = false },
    wh = { bk = {}, pl = {}, ib = {}, ibg = {}, loaded = false },
    rb = { contents = {}, used = 0, max = 0, loaded = false },
    dsp = { skill = 0, maxSkill = 0, rank = 0, alertOn = true, shards = {}, sessionDust = 0, sessionGained = 0 },
    wb = { cd = {}, names = {}, icons = {}, idx = {}, desc = {}, srvNow = nil, locSnap = nil, loaded = false, lastReq = 0, wvReqAt = 0 },
    vault = { state = 0, quick = 0, curBest = 0, curMap = "", curStage = 0, curIlvl = 0, best = 0, mapName = "", stage = 0, ilvl = 0, claimed = 0, resetIn = 0, resetAt = nil, opts = {}, pending = nil, loaded = false },
    mkey = { level = 0, best = 0, prevBest = 0, chest = false, runs = 0, dungeon = "", loaded = false },
    ibEq = { pending = false, scheduledAt = 0, inFlightGuid = nil, inFlightAt = 0, inFlightSlot = nil, inFlightSlotId = nil, prevForgeEquip = nil, prevIBWorn = nil, lastSwapAt = 0, lastTryAt = 0, graceUntil = 0, failUntil = {}, bagFailUntil = {}, lastError = nil, lastEquipped = nil, countSession = 0, warmRetries = 0, combatWaitRegen = false, ibCombatBlocked = false, bagNonWeaponCombatBlocked = false, bagAllCombatBlocked = false, lastBagSwapAt = 0, lastBagSwapGrp = nil, lastBagSwapKey = nil, lastBagSwapSlotId = nil, prevBagForgeEquip = nil, prevBagIBWorn = nil, combatNotified = false },
    ibPut = { pending = false, scheduledAt = 0, inFlightBag = nil, inFlightSlot = nil, inFlightKey = nil, inFlightAt = 0, lastTryAt = 0, manualPauseUntil = 0, fullUntil = 0, failUntil = {}, lastError = nil, lastPutName = nil, countSession = 0, warmRetries = 0 },
    ibSplit = { running = false, keepForgeCopy = true, inFlightAt = 0, inFlightKind = nil, inFlightGuid = nil, lastTryAt = 0, pending = false, scheduledAt = 0, failUntil = {}, doneCount = 0, lastError = nil },
    _ibSendAddon = SendAddonWhisp,

    valdris = { running = false, hookDone = false, altHookDone = false, slotHookDone = false, pending = false, scheduledAt = 0, nextDoAt = 0, throttleSec = 3.1, enabled = true, hello = nil, inFlightQuery = nil, inFlightDo = nil, readyInfo = {}, skip = {}, blockedByTier = {}, doneCount = 0, lastError = nil, lastName = nil, warmRetries = 0, pauseEquipUntil = 0, pendingUnequip = nil, pendingBankTake = nil, pendingBankReturn = nil, pendingRelocate = nil, activeEquippedRestore = nil, activeBankReturn = nil, lastPicked = nil, bankSpaceFull = false },
}
AP.serverSync = SS

---------------------------------------------------------------------------
-- 1. Parsing server messages & reading native Prime globals
---------------------------------------------------------------------------
local function ParseIBToken(tok)
    if type(tok) ~= "string" or tok == "" then return nil end
    local f = { strsplit(":", tok) }
    if #f < 11 or #f > 13 then return nil end
    for i, value in ipairs(f) do
        if not value:match(i == 3 and "^%-?%d+$" or "^%d+$") or math.abs(tonumber(value)) > 4294967295 then return nil end
    end
    local guid = tonumber(f[1])
    local entry = tonumber(f[2])
    if guid == 0 or entry == 0 or tonumber(f[8]) > 3 then return nil end
    local suffix = tonumber(f[3])
    local perm = tonumber(f[4]) or 0
    local g1 = tonumber(f[5]) or 0
    local g2 = tonumber(f[6]) or 0
    local g3 = tonumber(f[7]) or 0
    local forge = tonumber(f[8]) or 0
    local tier = tonumber(f[9]) or 0
    local flags = tonumber(f[10]) or 0
    local added = tonumber(f[11]) or 0
    local dsp = tonumber(f[12]) or 0
    local seed = tonumber(f[13]) or 0
    local lvl = (type(UnitLevel) == "function" and UnitLevel("player")) or 80
    local link = string.format("item:%d:%d:%d:%d:%d:0:%d:%d:%d", entry, perm, g1, g2, g3, suffix, seed, lvl)
    return {
        guid = guid, entry = entry, suffix = suffix, perm = perm,
        g1 = g1, g2 = g2, g3 = g3, forge = forge, tier = tier,
        flags = flags, added = added, dsp = dsp, seed = seed, link = link,
    }
end

local function SaveRBCacheToDB()
    if type(AttuneParserDB) ~= "table" then return end
    AttuneParserDB.rbCache = AttuneParserDB.rbCache or {}
    local copy = {}
    for id, cnt in pairs(SS.rb.contents) do
        if cnt and cnt > 0 then copy[id] = cnt end
    end
    AttuneParserDB.rbCache[CharKey()] = {
        contents = copy,
        used = SS.rb.used,
        max = SS.rb.max,
        ts = type(time) == "function" and time() or 0,
    }
end

local function LoadRBCacheFromDB()
    if SS.rb.loaded then return end
    if type(AttuneParserDB) ~= "table" or type(AttuneParserDB.rbCache) ~= "table" then return end
    local saved = AttuneParserDB.rbCache[CharKey()]
    if type(saved) == "table" and type(saved.contents) == "table" then
        for id, cnt in pairs(saved.contents) do
            if SS.rb.contents[id] == nil and (tonumber(cnt) or 0) > 0 then
                SS.rb.contents[tonumber(id)] = tonumber(cnt)
            end
        end
        if SS.rb.used == 0 then SS.rb.used = tonumber(saved.used) or 0 end
        if SS.rb.max == 0 then SS.rb.max = tonumber(saved.max) or 0 end
    end
end

-- byGuid owns the row, and each row knows its index in our dense list.
-- Resolve imported snapshots once on demand. No changes to the native ItemBank rows.
local function BankIndex(row)
    if row.index and SS.ib.items[row.index] == row then return row.index end
    for i, current in ipairs(SS.ib.items) do
        if current.guid == row.guid then return i end
    end
end

local function UpsertIBItem(it)
    if not it then return end
    local prev = SS.ib.byGuid[it.guid]
    it.index = (prev and BankIndex(prev)) or (#SS.ib.items + 1)
    SS.ib.items[it.index] = it
    SS.ib.byGuid[it.guid] = it
end

local function RemoveIBItem(guid)
    local items, byGuid = SS.ib.items, SS.ib.byGuid
    local row = byGuid[guid]
    if not row then return false end
    byGuid[guid] = nil
    local idx = BankIndex(row)
    if idx then
        local last = items[#items]
        items[idx] = last
        items[#items] = nil
        if last ~= row then last.index = idx end
    end
    return true
end

local function NormalizeShardGuid(raw)
    local g = tostring(raw or ""):gsub("%s+", "")
    if g == "" then return nil end
    if not g:find("^0[xX]") then g = "0x" .. g end
    return g:lower()
end

local wb = SS.wb
local MARATHON, WINS, LOSSES = 909999, 909998, 909997
local waveVersions = {}

local function SyncBossClock(stamp, localTime)
    if not wb.srvNow or stamp > wb.srvNow then
        wb.srvNow, wb.locSnap = stamp, localTime or GetTime()
    end
end

local function ApplyBossRow(row, stamp)
    local entry = row.entry
    if row.index > 0 then wb.idx[entry] = row.index end
    if row.icon then wb.icons[entry] = row.icon end
    if row.name and row.name ~= "" then
        wb.names[entry] = row.name
        local mirror
        if entry >= 90060 and entry <= 90099 then mirror = entry + 820000 end
        if entry >= 910060 and entry <= 910099 then mirror = entry - 820000 end
        if mirror then
            wb.names[mirror] = wb.names[mirror] or row.name
            wb.icons[mirror] = wb.icons[mirror] or row.icon
        end
    end
    if not stamp or stamp >= (wb.fullAt or 0) then
        wb.cd[entry] = row.ready > 0 and row.ready or nil
        waveVersions[entry] = stamp
    end
end

local function ReceiveWaveWeek(msg)
    local request, _, stamp = strsplit("\t", msg)
    local now = tonumber(stamp)
    if not tonumber(request) or not now or now <= 0 then return end
    if wb.expectedWave and request ~= wb.expectedWave then return end
    if wb.completedWave == request or (wb.lastWaveAt and now < wb.lastWaveAt) then return end
    if wb.pendingWave and now < wb.pendingWave.stamp then return end
    wb.pendingWave = { id = request, stamp = now, at = GetTime(), rows = {} }
end

local function ReceiveWaveBoss(msg, prefix)
    local request, index, total, entry, _, ready, icon, name = strsplit("\t", msg)
    local batch = wb.pendingWave
    if batch then
        if batch.id ~= request then return end
    elseif total ~= "0" or wb.expectedWave or wb.completedWave == request then
        return
    end
    index, entry, ready = tonumber(index), tonumber(entry), tonumber(ready)
    if not index or index < (batch and 1 or 0) or index > 100 then return end
    if not entry or entry <= 0 or not ready or ready < 0 then return end
    if icon == "" or icon == "0" then icon = nil end
    local row = { index = index, entry = entry, ready = ready, icon = icon, name = name, total = tonumber(total) }
    if batch then
        batch.rows[index] = row
        return
    end
    -- Legacy unframed rows have no total and no INFO_END.
    ApplyBossRow(row)
    AP.After(0.08, function() AP:Fire("SERVER_SYNC_UPDATED", prefix) end, "ap_wv2_wboss_fire")
end

-- Hardmode SendInfo returns exactly 40 known bosses, then a separate
-- marathon trailer. Other domains and older formats need their own read.
local function CoversCooldowns(rows)
    for i = 1, 40 do
        local row = rows[i]
        if not row or row.total ~= 40 or row.entry ~= 910059 + i then return false end
    end
    for entry in pairs(wb.cd) do
        if entry ~= MARATHON and (entry < 910060 or entry > 910099) then return false end
    end
    return true
end

local function FinishWaveInfo(request, prefix)
    local batch = wb.pendingWave
    if not batch or request ~= batch.id then return end
    wb.pendingWave, wb.expectedWave = nil, nil
    wb.completedWave, wb.lastWaveAt = request, batch.stamp
    SyncBossClock(batch.stamp, batch.at)
    for _, row in pairs(batch.rows) do ApplyBossRow(row, batch.stamp) end
    wb.trailerExpected = CoversCooldowns(batch.rows) and GetTime() or nil
    GotRead("ACMSG_WV2_INFO")
    wb.loaded = true
    AP:Fire("SERVER_SYNC_UPDATED", prefix)
end

-- Two messages have first=1. The trailer after WV2_INFO_END only contains
-- marathon counters. It cannot satisfy a queued full cooldown request.
local function ReceiveMarathon(now, ready, wins, losses)
    if wb.marathonAt and now < wb.marathonAt then return false end
    wb.marathonAt, wb.marathonDone, wb.marathonFail = now, wins, losses
    if not wb.fullAt or now >= wb.fullAt then
        wb.cd[MARATHON] = ready > 0 and ready or nil
    end
    return true
end

local function ReplaceCooldowns(now)
    -- Keep newer WaveTrial rows, including explicit ready=0 clears.
    local previous = wb.cd
    wb.cd, wb.fullAt, wb.loaded = {}, now, true
    for entry, version in pairs(waveVersions) do
        if version > now then
            wb.cd[entry] = previous[entry]
        else
            waveVersions[entry] = nil
        end
    end
    if wb.marathonAt and wb.marathonAt > now then wb.cd[MARATHON] = previous[MARATHON] end
    GotRead("ACMSG_WB_CD")
end

local function ReceiveCooldowns(msg, prefix)
    local stamp, first, chunk, extra = strsplit("\t", msg)
    local now = tonumber(stamp)
    if not now or now <= 0 or not chunk or extra or (first ~= "0" and first ~= "1") then return end
    local marathon, done, failed = chunk:match("^909999:(%d+);909998:(%d+);909997:(%d+);?$")
    if first == "1" and marathon then
        if not ReceiveMarathon(now, tonumber(marathon), tonumber(done), tonumber(failed)) then return end
        if wb.trailerExpected and GetTime() - wb.trailerExpected <= 1.2 and now >= wb.lastWaveAt then
            GotRead("ACMSG_WB_CD")
        end
        wb.trailerExpected = nil
    else
        if first == "0" and now ~= wb.fullAt then return end
        if wb.fullAt and now < wb.fullAt then return end
        if chunk:sub(1, 1) == ";" or chunk:find(";;", 1, true) then return end
        local updates = {}
        for pair in chunk:gmatch("[^;]+") do
            local entry, ready = pair:match("^(%d+):(%d+)$")
            if not entry or tonumber(entry) <= 0 then return end
            updates[tonumber(entry)] = tonumber(ready)
        end
        if first == "1" then ReplaceCooldowns(now) end
        for entry, ready in pairs(updates) do
            if entry == WINS then
                wb.marathonDone = ready
            elseif entry == LOSSES then
                wb.marathonFail = ready
            elseif now >= (waveVersions[entry] or 0)
                and (entry ~= MARATHON or now >= (wb.marathonAt or 0)) then
                wb.cd[entry] = ready
            end
        end
    end
    SyncBossClock(now)
    AP:Fire("SERVER_SYNC_UPDATED", prefix)
end

local whResets = {}
-- A new week can start while the panel is closed. Retire only published
-- fields; an incoming multi-packet reply may already belong to the next week.
local function RetireVault(nextState)
    local v = SS.vault
    if nextState ~= nil and v.state ~= nextState or v.resetAt and GetTime() >= v.resetAt then
        v.quick, v.state, v.loaded = nextState or 0, nextState or 0, false
        v.curBest, v.curMap, v.curStage, v.curIlvl = 0, "", 0, 0
        v.best, v.mapName, v.stage, v.ilvl, v.claimed = 0, "", 0, 0, 0
        v.resetIn, v.resetAt, v.opts = 0, nil, {}
    end
end

-- A master-window snapshot ends with STATS and END. END also occurs on its own.
-- Keep it separate from the weekly vault and from the level of a running key.
local master
local function IsUnsigned(n)
    return n and n >= 0 and n % 1 == 0
end

function SS.bankIncomplete()
    local native = rawget(_G, "PRIME_ItemBank")
    return SS.ib.loadingAt ~= nil or SS.ib.incomplete == true or (type(native) == "table" and native.loading == true)
end

local recentTakes = {}

local function InterruptBankActions()
    SS.ibEq.pending, SS.ibPut.pending = false, false
    if SS.ibSplit.running then AP:StopItemBankSplit("при смене списка банка", true) end
    local vp = SS.valdris
    if vp.running and AP:GetSetting("valdrisIncludeBank") ~= false and (not vp.bankWaitUntil or SS.ib.incomplete) then
        AP:StopValdrisAutoUpgrade("Список банка изменился. Дождитесь полной загрузки и проверьте вещи.")
    end
end

local function InvalidateBank()
    local ib = SS.ib
    ib.fullLoaded, ib.loaded, ib.incomplete = false, false, true
    ib.loadingAt, ib.expectedCount = nil, nil
    InterruptBankActions()
    AP:Fire("SERVER_SYNC_UPDATED", "IB_INCOMPLETE")
end

local SRV_HANDLERS = {
    ASMSG_IB_OPEN = function() GotRead("ACMSG_IB_OPEN") end,
    ASMSG_IB_RESET = function(msg)
        local a = { strsplit("\t", msg) }
        SS.ib.byGuid = {}
        SS.ib.items = {}
        SS.ib.cap = tonumber(a[2]) or SS.ib.cap
        SS.ib.dspSkill = tonumber(a[5]) or SS.ib.dspSkill
        SS.ib.dspBatch = (tonumber(a[6]) == 1)
        SS.ib.capLvl = tonumber(a[7]) or SS.ib.capLvl
        SS.ib.capMax = tonumber(a[8]) or SS.ib.capMax
        SS.ib.sfxBatch = (tonumber(a[9]) == 1)
        SS.ib.snapshotId = (SS.ib.snapshotId or 0) + 1
        SS.ib.loaded, SS.ib.fullLoaded, SS.ib.incomplete = false, false, false
        SS.ib.expectedCount = tonumber(a[1])
        SS.ib.loadingAt = GetTime()
        if not (a[1] or ""):match("^%d+$") or not IsUnsigned(SS.ib.expectedCount) then
            InvalidateBank()
            return
        end
        InterruptBankActions()
    end,

    ASMSG_IB_ITEM = function(msg)
        if not SS.ib.loadingAt then return end
        for tok in msg:gmatch("[^;]+") do
            local it = ParseIBToken(tok)
            if not it or SS.ib.byGuid[it.guid] or #SS.ib.items >= SS.ib.expectedCount then
                InvalidateBank()
                return
            end
            UpsertIBItem(it)
        end
    end,

    ASMSG_IB_ADD = function(msg, prefix)
        local it = ParseIBToken(msg)
        -- Deltas have no snapshot ID. Never count them as missing ITEM rows.
        if not it then InvalidateBank(); return end
        local previous = SS.ib.byGuid[it.guid]
        if SS.ib.loadingAt or (previous and previous.entry ~= it.entry) then InvalidateBank() end
        UpsertIBItem(it)
        SS.ib.revision = (SS.ib.revision or 0) + 1
        if it.guid and it.entry and SS.wh and SS.wh.ibg and SS.wh.ib then
            local prevEid = SS.wh.ibg[it.guid]
            if prevEid ~= it.entry then
                if prevEid and SS.wh.ib[prevEid] then
                    local dec = SS.wh.ib[prevEid] - 1
                    SS.wh.ib[prevEid] = (dec > 0) and dec or nil
                end
                SS.wh.ibg[it.guid] = it.entry
                SS.wh.ib[it.entry] = (SS.wh.ib[it.entry] or 0) + 1
            end
        end
        SS.ib.loaded = not SS.ib.incomplete
        if type(SS.onIBUpdate) == "function" then SS.onIBUpdate(prefix) end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
        AP:Fire("ATTUNE_UPDATED", prefix)
    end,

    ASMSG_IB_DEL = function(msg, prefix)
        local guid = tonumber(msg:match("^(%d+)$"))
        if not guid or guid <= 0 or guid > 4294967295 then InvalidateBank(); return end
        recentTakes[guid] = nil
        if SS.ib.loadingAt then InvalidateBank() end
        local removedIb = RemoveIBItem(guid)
        if removedIb then SS.ib.revision = (SS.ib.revision or 0) + 1 end
        local hadWh = guid and SS.wh and SS.wh.ibg and (SS.wh.ibg[guid] ~= nil) or false
        if SS.ibPut then SS.ibPut.fullUntil = 0 end
        if guid and type(SS.onIBDel) == "function" then SS.onIBDel(guid) end
        if removedIb or hadWh then
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
            AP:Fire("ATTUNE_UPDATED", prefix)
        end
    end,

    ASMSG_IB_DONE = function(_, prefix)
        if not SS.ib.loadingAt then return end
        if #SS.ib.items ~= SS.ib.expectedCount then
            InvalidateBank()
            return
        end
        SS.ib.loaded, SS.ib.fullLoaded, SS.ib.incomplete = true, true, false
        SS.ib.loadingAt, SS.ib.expectedCount = nil, nil
        if type(SS.onIBUpdate) == "function" then SS.onIBUpdate(prefix) end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
        AP:Fire("ATTUNE_UPDATED", prefix)
    end,

    ASMSG_IB_CAP = function(msg, prefix)
        local a = { strsplit("\t", msg) }
        SS.ib.capLvl = tonumber(a[1]) or SS.ib.capLvl
        SS.ib.capMax = tonumber(a[2]) or SS.ib.capMax
        SS.ib.cap = tonumber(a[3]) or SS.ib.cap
        if SS.ibPut then SS.ibPut.fullUntil = 0 end
        SS.ib.loaded = not SS.bankIncomplete()
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
        AP:Fire("ATTUNE_UPDATED", prefix)
    end,

    ASMSG_IB_RES = function(msg)
        local cStr, rTxt, nStr = strsplit("\t", msg)
        if type(SS.onIBRes) == "function" then
            if tonumber(cStr) then SS.onIBRes(tonumber(cStr), rTxt or "", tonumber(nStr)) end
        end
    end,

    ASMSG_IB_WORN = function(msg)
        if msg == "" or msg:match("^%d+:%d+") then GotRead("ACMSG_IB_WORN") end
        SS.ib.worn = SS.ib.worn or {}
        for k in pairs(SS.ib.worn) do SS.ib.worn[k] = nil end
        for sl, t in msg:gmatch("(%d+):(%d+)") do
            local sid = tonumber(sl)
            if sid then SS.ib.worn[sid + 1] = tonumber(t) or 0 end
        end
    end,

    ASMSG_WH_RESET = function(msg)
        local src = msg:match("^(%S+)")
        src = src and src:lower() or nil
        -- A single reset may also be an incremental update. Only a fresh
        -- set of all three snapshots replaces a pending WhereItems read.
        if src == "bk" or src == "ib" or src == "pl" then
            local now = GetTime()
            whResets[src] = now
            if whResets.bk and whResets.ib and whResets.pl
                and now - math.min(whResets.bk, whResets.ib, whResets.pl) < 3 then
                GotRead("ACMSG_WH_SYNC")
                whResets = {}
            end
        end
        if src == "bk" then SS.wh.bk = {}
        elseif src == "pl" then SS.wh.pl = {}
        elseif src == "ib" then SS.wh.ib = {}; SS.wh.ibg = {} end
        SS.wh.loaded = true
    end,

    ASMSG_WH_SET = function(msg, prefix)
        local src, body = msg:match("^(%S+)\t(.*)$")
        src = src and src:lower() or nil
        local dst = (src == "bk" and SS.wh.bk) or (src == "pl" and SS.wh.pl) or (src == "ib" and SS.wh.ib)
        if not dst then return end
        for e, c in (body or ""):gmatch("(%d+):(%d+)") do
            local eid, cnt = tonumber(e), tonumber(c)
            if eid then dst[eid] = (cnt and cnt > 0) and cnt or nil end
        end
        SS.wh.loaded = true
        if AP.After then
            AP.After(0.08, function()
                AP:Fire("SERVER_SYNC_UPDATED", prefix)
            end, "ap_wh_set_fire")
        else
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
        end
    end,

    ASMSG_WH_IBG = function(msg, prefix)
        -- ASMSG_WH_IBG is streamed in multiple chunks (~15 GUIDs per message); reset happens on ASMSG_WH_RESET\tIB.
        for g, e in msg:gmatch("(%d+):(%d+)") do
            local guid, eid = tonumber(g), tonumber(e)
            if guid and eid then
                local prevEid = SS.wh.ibg[guid]
                if prevEid ~= eid then
                    if prevEid and SS.wh.ib[prevEid] then
                        local dec = SS.wh.ib[prevEid] - 1
                        SS.wh.ib[prevEid] = (dec > 0) and dec or nil
                    end
                    SS.wh.ibg[guid] = eid
                    SS.wh.ib[eid] = (SS.wh.ib[eid] or 0) + 1
                end
            end
        end
        SS.wh.loaded = true
        if AP.After then
            AP.After(0.10, function()
                AP:Fire("SERVER_SYNC_UPDATED", prefix)
                AP:Fire("ATTUNE_UPDATED", prefix)
            end, "ap_wh_ibg_fire")
        else
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
            AP:Fire("ATTUNE_UPDATED", prefix)
        end
    end,

    ASMSG_RB_RESET = function(msg)
        local used, mx = msg:match("^%s*(%d+)%s*:%s*(%d+)%s*$")
        SS.rb.contents = {}
        SS.rb.used = tonumber(used) or 0
        SS.rb.max = tonumber(mx) or 0
        SS.rb.loaded = true
    end,

    ASMSG_RB_LIST = function(msg)
        for id, cnt in msg:gmatch("(%d+):(%d+)") do
            local iid, c = tonumber(id), tonumber(cnt)
            if iid then SS.rb.contents[iid] = (c and c > 0) and c or nil end
        end
        SS.rb.loaded = true
    end,

    ASMSG_RB_UPDATE = function(msg, prefix)
        local id, cnt = msg:match("(%d+):(%d+)")
        local iid, c = tonumber(id), tonumber(cnt)
        if not iid then return end
        local prev = SS.rb.contents[iid]
        SS.rb.contents[iid] = (c and c > 0) and c or nil
        if (prev == nil) and (c and c > 0) then SS.rb.used = (SS.rb.used or 0) + 1
        elseif prev and (not c or c == 0) then SS.rb.used = math_max(0, (SS.rb.used or 0) - 1) end
        SS.rb.loaded = true
        SaveRBCacheToDB()
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
        AP:Fire("ATTUNE_UPDATED", prefix)
    end,

    ASMSG_RB_OPEN = function(_, prefix)
        GotRead("ACMSG_RB_OPEN")
        SaveRBCacheToDB()
        AP:Fire("ATTUNE_UPDATED", prefix)
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_RB_RESULT = function(_, prefix)
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_DSP_END = function(msg, prefix)
        local sk, mx, rk = strsplit("\t", msg)
        if tonumber(sk) then SS.dsp.skill = tonumber(sk) end
        if tonumber(mx) then SS.dsp.maxSkill = tonumber(mx) end
        if tonumber(rk) then SS.dsp.rank = tonumber(rk) end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_DSP_RANK = function(msg, prefix)
        local code, nr = strsplit("\t", msg)
        if code == "ok" and tonumber(nr) then SS.dsp.rank = tonumber(nr) end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_DSP_PREF = function(msg, prefix)
        local value = strsplit("\t", msg)
        if value ~= "0" and value ~= "1" then return end
        SS.dsp.alertOn, SS.dsp.prefKnown, SS.dsp.prefPending = value == "1", true, nil
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_DSP_MASS = function(msg, prefix)
        local done, asked, why, loot, gains, skill = strsplit("\t", msg)
        done, asked, gains, skill = tonumber(done), tonumber(asked), tonumber(gains), tonumber(skill)
        if not IsUnsigned(done) or not IsUnsigned(asked) or done > asked or asked > 250
            or not IsUnsigned(gains) or not IsUnsigned(skill) then return end
        local own = AP.petLootJunk and AP.petLootJunk.own
        if own and own.confirmed and asked ~= math.min(250, own.total) then return end
        local total = 0
        for row in loot:gmatch("[^,]+") do
            local amount = row:match("^%d+:(%d+)$")
            if not amount then return end
            total = total + tonumber(amount)
        end
        SS.dsp.sessionDust = (SS.dsp.sessionDust or 0) + total
        SS.dsp.sessionGained = (SS.dsp.sessionGained or 0) + gains
        SS.dsp.skill, SS.ib.dspSkill = skill, skill
        local fromPet = AP.FinishPetLootBatch("splitn")
        AP.UpdatePetLootSkill(skill, prefix)
        if not fromPet and SS.onDisperseResult then SS.onDisperseResult("splitn", done, asked, why) end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_DSP_RES = function(msg, prefix)
        local code, dust, qty, bonus, bQty, gained, newSkill, extra = strsplit("\t", msg)
        if extra or not code or code == "" or not IsUnsigned(tonumber(dust)) or not IsUnsigned(tonumber(qty))
            or not IsUnsigned(tonumber(bonus)) or not IsUnsigned(tonumber(bQty))
            or (gained ~= "0" and gained ~= "1") or not IsUnsigned(tonumber(newSkill)) then return end
        if code == "ok" then
            SS.dsp.sessionDust = (SS.dsp.sessionDust or 0) + (tonumber(qty) or 0) + (tonumber(bQty) or 0)
            SS.dsp.sessionGained = (SS.dsp.sessionGained or 0) + (tonumber(gained) or 0)
        end
        if not AP.FinishPetLootBatch("split") and SS.onDisperseResult then
            SS.onDisperseResult("split", code == "ok" and 1 or 0, 1, code == "ok" and "" or code)
        end
        local nsk = tonumber(newSkill)
        AP.UpdatePetLootSkill(nsk, prefix)
        if nsk and nsk > 0 then
            SS.dsp.skill = nsk
            SS.ib.dspSkill = math_max(SS.ib.dspSkill or 0, nsk)
        end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_DSP_SHARD = function(msg, prefix)
        local g, k = strsplit("\t", msg)
        local key = NormalizeShardGuid(g)
        if not key then return end
        SS.dsp.shards[key] = { kind = tonumber(k) or 1, expiresAt = GetTime() + 95 }
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_DSP_SHARDX = function(msg, prefix)
        local key = NormalizeShardGuid(strsplit("\t", msg))
        if not key then return end
        SS.dsp.shards[key] = nil
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_WB_CD = ReceiveCooldowns,
    ASMSG_WV2_WEEK = ReceiveWaveWeek,
    ASMSG_WV2_WBOSS = ReceiveWaveBoss,
    ASMSG_WV2_INFO_END = FinishWaveInfo,

    ASMSG_MPLUS_M_VAULT = function(msg, prefix)
        local state = tonumber(msg)
        if state ~= 0 and state ~= 1 and state ~= 2 then return end
        -- A button badge does not contain a weekly record or a list of items.
        RetireVault(state)
        SS.vault.quick = state
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_MPLUS_VAULT = function(msg)
        local a = { strsplit("\t", msg) }
        SS.vault.pending = nil
        local state, expected = tonumber(a[1]), tonumber(a[12])
        if (state ~= 0 and state ~= 1 and state ~= 2) or not tonumber(a[11]) then return end
        if a[12] and (not expected or expected < 0 or expected > 3 or expected % 1 ~= 0) then return end
        SS.vault.pending = {
            state = state, expected = expected,
            curBest = tonumber(a[2]) or 0,
            curMap = a[3] or "",
            curStage = tonumber(a[4]) or 0,
            curIlvl = tonumber(a[5]) or 0,
            best = tonumber(a[6]) or 0,
            mapName = a[7] or "",
            stage = tonumber(a[8]) or 0,
            ilvl = tonumber(a[9]) or 0,
            claimed = tonumber(a[10]) or 0,
            resetIn = tonumber(a[11]) or 0,
            opts = {},
        }
    end,

    ASMSG_MPLUS_VAULT_OPT = function(msg)
        if not SS.vault.pending then return end
        local idx, entry = strsplit("\t", msg)
        local i, e = tonumber(idx), tonumber(entry)
        if i and e and e > 0 and i % 1 == 0 and i >= 0 and i < (SS.vault.pending.expected or 3) then
            SS.vault.pending.opts[i + 1] = e
        end
    end,

    ASMSG_MPLUS_VAULT_END = function(_, prefix)
        local p = SS.vault.pending
        if not p then return end
        SS.vault.pending = nil
        for i = 1, p.expected or 0 do if not p.opts[i] then return end end
        GotRead("ACMSG_MPLUS_VAULT")
        for k, v in pairs(p) do SS.vault[k] = v end
        SS.vault.resetAt = p.resetIn > 0 and GetTime() + p.resetIn or nil
        SS.vault.quick = (p.state == 1) and 1 or ((p.state == 2) and 2 or 0)
        SS.vault.loaded = true
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_MPLUS_M_OPEN = function(msg)
        master = nil
        local a = { strsplit("\t", msg) }
        local count, kind, where = tonumber(a[14]), tonumber(a[26]), tonumber(a[27])
        local level, best, chest = tonumber(a[30]), tonumber(a[9]), tonumber(a[15])
        if #a < 30 or not IsUnsigned(best) or not IsUnsigned(where) or not IsUnsigned(level) then return end
        if (count ~= 0 and count ~= 1) or (chest ~= 0 and chest ~= 1) then return end
        if kind ~= 0 and kind ~= 1 and kind ~= 2 then return end
        if kind > 0 and (level < 1 or where < 1 or where > 3) then return end
        if kind == 1 and not IsUnsigned(tonumber(a[29])) then return end
        master = { count = count, kind = kind, where = where, best = best, chest = chest == 1,
            level = kind == 1 and level or 0, choice = kind == 2 and level or 0, map = tonumber(a[29]) }
    end,
    ASMSG_MPLUS_M_KEY = function(msg)
        if not master or master.count ~= 1 then return end
        local index, _, map, _, name, level = strsplit("\t", msg)
        if index == "0" and master.kind == 1 and master.map == tonumber(map) and master.level == tonumber(level) then
            master.dungeon = name
        end
    end,
    ASMSG_MPLUS_M_STATS = function(msg)
        if not master then return end
        local stats = { strsplit("\t", msg) }
        if #stats < 9 then master = nil return end
        for i = 1, 9 do
            if not IsUnsigned(tonumber(stats[i])) then master = nil return end
        end
        master.runs = tonumber(stats[1])
    end,
    ASMSG_MPLUS_M_END = function(_, prefix)
        local m = master
        master = nil
        if not m or not m.runs or (m.count == 1 and not m.dungeon) then return end
        m.loaded = true
        SS.mkey = m
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,

    ASMSG_MKEY_STATE = function(msg, prefix)
        master, SS.mkey = nil, {}
        local a = { strsplit("\t", msg) }
        SS.mkey.level = tonumber(a[1]) or 0
        SS.mkey.best = tonumber(a[2]) or 0
        SS.mkey.prevBest = tonumber(a[3]) or 0
        SS.mkey.chest = (tonumber(a[4]) or 0) == 1
        SS.mkey.runs = tonumber(a[5]) or 0
        SS.mkey.dungeon = a[6] or ""
        SS.mkey.loaded = true
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end,
}

local function HandleServerAddon(prefix, msg)
    local fn = SRV_HANDLERS[prefix]
    if fn then
        fn(tostring(msg or ""), prefix)
    end
end

local evFrame = CreateFrame("Frame")
evFrame:RegisterEvent("ADDON_LOADED")
evFrame:RegisterEvent("PLAYER_LOGIN")
evFrame:RegisterEvent("CHAT_MSG_ADDON")
evFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
evFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
evFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
evFrame:RegisterEvent("EQUIP_BIND_CONFIRM")
evFrame:RegisterEvent("AUTOEQUIP_BIND_CONFIRM")
evFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
evFrame:RegisterEvent("BAG_UPDATE")
evFrame:RegisterEvent("UI_ERROR_MESSAGE")
evFrame:RegisterEvent("PLAYER_LEVEL_UP")
evFrame:RegisterEvent("SKILL_LINES_CHANGED")
evFrame:RegisterEvent("LEARNED_SPELL_IN_TAB")
evFrame:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
evFrame:RegisterEvent("UNIT_SPELLCAST_STOP")
evFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
evFrame:RegisterEvent("AUCTION_HOUSE_CLOSED")
evFrame:RegisterEvent("MERCHANT_CLOSED")
evFrame:RegisterEvent("MAIL_CLOSED")
evFrame:RegisterEvent("BANKFRAME_CLOSED")
evFrame:RegisterEvent("GUILDBANKFRAME_CLOSED")
evFrame:RegisterEvent("TRADE_CLOSED")
evFrame:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
    if not AP.TTP_API then return end
    if event == "ADDON_LOADED" and a1 == "AttuneParser" then
        LoadRBCacheFromDB()
    elseif event == "PLAYER_LOGIN" then
        LoadRBCacheFromDB()
        if type(AP.InstallWhisperObserver) == "function" then AP.InstallWhisperObserver() end
        if type(SS.tryHookValdris) == "function" then SS.tryHookValdris() end
        if type(SS.tryHookParagon) == "function" then SS.tryHookParagon() end
        local wt = rawget(_G, "WaveTrial")
        if wt and type(wt.On) == "function" and not SS.wb.wtHooked then
            SS.wb.wtHooked = true
            pcall(wt.On, "BOSSES", function()
                SS.wb.loaded = true
                AP:Fire("SERVER_SYNC_UPDATED", "WAVETRIAL_BOSSES")
            end)
        end
    elseif event == "CHAT_MSG_ADDON" then
        if type(a1) == "string" and IsServerAddonMsg(a3, a4) then
            if SRV_HANDLERS[a1] then
                HandleServerAddon(a1, a2)
            elseif a1:sub(1, 12) == "ASMSG_IPROG_" and type(SS.onIProgMsg) == "function" then
                SS.onIProgMsg(a1, a2)
            elseif a1:sub(1, 13) == "ASMSG_MORKEL_" and type(SS.onMorKelMsg) == "function" then
                SS.onMorKelMsg(a1, a2)
            end
        end
    elseif type(SS.onWoWEvent) == "function" then
        SS.onWoWEvent(event, a1, a2)
    end
end)

---------------------------------------------------------------------------
-- 2. Public actions & enriched queries on AP
---------------------------------------------------------------------------
-- The bank reports several operations through the same untagged IB_RES.
-- Never start a competing move while another owner awaits that result.
function AP.BankActionBusy(owner, guid)
    local now = GetTime()
    -- Different explicit GUIDs may be taken independently. Automatic jobs
    -- and PUTALL depend on the whole bank and must see every pending TAKE.
    for id, deadline in pairs(recentTakes) do
        if now >= deadline then recentTakes[id] = nil
        elseif owner ~= "manual" or not guid or id == guid then return true end
    end
    if AP.petLootJunk and AP.petLootJunk.busy then return true end
    local eq, put, split = SS.ibEq, SS.ibPut, SS.ibSplit
    if owner ~= "split" and (split.running or split.inFlightKind) then return true end
    if owner ~= "equip" and eq.inFlightGuid and now - (eq.inFlightAt or 0) < 3 then return true end
    if owner ~= "put" and put.inFlightKey and now - (put.inFlightAt or 0) < 2.5 then return true end
    return false
end

function AP.HasValdrisPendingOps(vp)
    vp = vp or (AP.serverSync and AP.serverSync.valdris)
    if not vp then return false end
    return (vp.batch ~= nil)
        or (vp.pendingBankTake ~= nil)
        or (vp.pendingBankReturn ~= nil)
        or (vp.pendingUnequip ~= nil)
        or (vp.pendingRelocate ~= nil)
        or (vp.activeEquippedRestore ~= nil)
        or (vp.activeBankReturn ~= nil)
        or (vp.deferredDo ~= nil)
end

function AP.IsValdrisBusy(includeFrame, extraGraceSec)
    local vp = AP.serverSync and AP.serverSync.valdris
    if not vp then return false end
    if vp.running or AP.HasValdrisPendingOps(vp) then
        return true
    end
    local now = (type(GetTime) == "function" and GetTime()) or 0
    if now < ((vp.pauseEquipUntil or 0) + (extraGraceSec or 0)) then
        return true
    end
    if includeFrame then
        local ipf = rawget(_G, "ItemProgressFrame")
        if type(ipf) == "table" and type(ipf.IsShown) == "function" and ipf:IsShown() then
            return true
        end
    end
    return false
end

function AP:RequestWhereItemsSync(force, sharedCooldown)
    local now = (type(GetTime) == "function" and GetTime()) or 0
    if not force then
        if (SS.wh.lastReqAt or 0) > 0 and (now - SS.wh.lastReqAt) < 15 then
            return false
        end
        local pwh = rawget(_G, "PRIME_WhereItems")
        if type(pwh) == "table" and ((type(pwh.ib) == "table" and next(pwh.ib) ~= nil)
           or (type(pwh.bk) == "table" and next(pwh.bk) ~= nil)
           or (type(pwh.pl) == "table" and next(pwh.pl) ~= nil)) then
            SS.wh.loaded = true
            SS.wh.lastReqAt = now
            return false
        end
    end
    if type(AP.QueueServerRequest) == "function" then
        local queued = AP:QueueServerRequest("ACMSG_WH_SYNC", "", sharedCooldown)
        if queued then whResets = {} end
        return queued
    end
    local sent = SendAddonWhisp("ACMSG_WH_SYNC", "")
    if sent then SS.wh.lastReqAt = now end
    return sent
end

function AP:RequestWorldBossCD(force)
    local now = GetTime()
    local wt = rawget(_G, "WaveTrial")
    if wt and wt.enabled and type(wt.RequestBosses) == "function" then
        local needWv = force or not (wt.D and wt.D.bosses and wt.D.bosses.list and #wt.D.bosses.list > 0)
        if needWv and not RecentRead("ACMSG_WV2_INFO", 12)
            and ((SS.wb.wvReqAt or 0) <= 0 or (now - SS.wb.wvReqAt) >= 12) then
            local ok, sent = pcall(wt.RequestBosses)
            if ok and sent ~= false then SS.wb.wvReqAt = now end
        end
    end
    if not force and (SS.wb.lastReq or 0) > 0 and (now - SS.wb.lastReq) < 15 then return false end
    if type(AP.QueueServerRequest) == "function" then
        return AP:QueueServerRequest("ACMSG_WB_CD")
    end
    local sent = SendSrv("ACMSG_WB_CD")
    if sent then SS.wb.lastReq = now end
    return sent
end

function AP:OpenItemBank()
    if RecentRead("ACMSG_IB_OPEN", 1) then return false end
    return SendAddonWhisp("ACMSG_IB_OPEN", "")
end

local function PublicBankBusy(guid)
    return AP.IsValdrisBusy(false, 0) or AP.BankActionBusy("manual", guid)
        or (AP.aucEngine and AP.aucEngine.state ~= "IDLE")
end

local function SendBankTake(guid, valdris)
    if not IsUnsigned(guid) or guid == 0 or guid > 4294967295 or SS.bankIncomplete()
        or (SS.ib.fullLoaded and not SS.ib.byGuid[guid]) then return false end
    -- Valdris owns pendingBankTake and confirms the bag location itself.
    if valdris then return SendAddonWhisp("ACMSG_IB_TAKE", tostring(guid)) end
    -- IB_RES carries no GUID. Release only on the matching DEL or timeout.
    recentTakes[guid] = GetTime() + 3.2
    local sent = SendAddonWhisp("ACMSG_IB_TAKE", tostring(guid))
    if not sent then recentTakes[guid] = nil end
    return sent
end

function SS.takeForValdris(request)
    local vp = SS.valdris
    if not request or vp.pendingBankTake ~= request or vp.batch or AP.BankActionBusy() then return false end
    return SendBankTake(request.guid, true)
end

function AP:TakeItemBankItem(guid)
    guid = tonumber(guid)
    if PublicBankBusy(guid) then return false end
    return SendBankTake(guid)
end

function AP:SplitItemBankItem(guid)
    guid = tonumber(guid)
    if not IsUnsigned(guid) or guid == 0 or guid > 4294967295 or SS.bankIncomplete()
        or (SS.ib.fullLoaded and not SS.ib.byGuid[guid]) or PublicBankBusy(guid) or AP.IsInCombat() then return false end
    if not SendAddonWhisp("ACMSG_IB_SPLIT", tostring(guid)) then return false end
    AP.BeginExternalDisperse("split")
    return true
end

function AP:PutAllToItemBank(tabMode)
    if SS.bankIncomplete() or PublicBankBusy() then return false end
    return SendAddonWhisp("ACMSG_IB_PUTALL", tostring(tonumber(tabMode) or 1))
end

function AP:OpenResourceBank()
    if RecentRead("ACMSG_RB_OPEN", 0.35) then return false end
    return SendSrv("ACMSG_RB_OPEN", "")
end

function AP:DepositAllResources(catId)
    local arg = (catId and tonumber(catId) and tonumber(catId) > 0) and tostring(tonumber(catId)) or ""
    return SendSrv("ACMSG_RB_DEPOSIT_ALL", arg)
end

function AP:ToggleDisperseAlert()
    local now = GetTime()
    if (SS.dsp.prefPending and now - SS.dsp.prefPending < 3)
        or AP:RecentCommand("ACMSG_DSP_PREF", "1", 0.5) or AP:RecentCommand("ACMSG_DSP_PREF", "0", 0.5) then return false end
    SS.dsp.prefPending = now
    local sent = SendSrv("ACMSG_DSP_PREF", self:GetDisperseSummary().alertOn and "0" or "1")
    if not sent then SS.dsp.prefPending = nil end
    return sent
end

function AP:RequestMPlusVault()
    return AP:QueueServerRequest("ACMSG_MPLUS_VAULT", "")
end

function AP:GetMPlusVaultSummary()
    RetireVault()
    return {
        state = SS.vault.state or 0,
        quick = SS.vault.quick or 0,
        curBest = SS.vault.curBest or 0,
        curMap = SS.vault.curMap or "",
        curIlvl = SS.vault.curIlvl or 0,
        best = SS.vault.best or 0,
        mapName = SS.vault.mapName or "",
        ilvl = SS.vault.ilvl or 0,
        claimed = SS.vault.claimed or 0,
        loaded = SS.vault.loaded == true,
        opts = SS.vault.opts or {},
    }
end

function AP:GetMKeySummary()
    local mk = SS.mkey or {}
    return {
        level = mk.level or 0,
        choice = mk.choice or 0,
        where = mk.where or 0,
        best = mk.best or 0,
        prevBest = mk.prevBest or 0,
        chest = mk.chest == true,
        runs = mk.runs or 0,
        dungeon = mk.dungeon or "",
        loaded = mk.loaded == true,
    }
end

function AP:GetResourceBankCounts()
    LoadRBCacheFromDB()
    local out = {}
    local used, maxCap = SS.rb.used or 0, SS.rb.max or 0
    local rb = rawget(_G, "ResourceBank")
    if type(rb) == "table" and type(rb.contents) == "table" and next(rb.contents) ~= nil then
        for id, cnt in pairs(rb.contents) do
            local iid, c = tonumber(id), tonumber(cnt)
            if iid and c and c > 0 then out[iid] = c end
        end
        used = tonumber(rb.usedEntries) or used
        maxCap = tonumber(rb.maxEntries) or maxCap
    else
        for id, cnt in pairs(SS.rb.contents) do
            if cnt and cnt > 0 then out[id] = cnt end
        end
    end
    return out, used, maxCap
end

function AP:GetDisperseSummary()
    local pd = rawget(_G, "PRIME_Disperse")
    local st = (type(pd) == "table" and type(pd.state) == "table") and pd.state or {}
    local now = GetTime()
    local merged = {}
    local function CollectShards(tbl, pruneExpired)
        if type(tbl) ~= "table" then return end
        for k, v in pairs(tbl) do
            if type(v) == "table" then
                local alive = (v.expiresAt and v.expiresAt > now) or (v.at and (now - v.at) < 95)
                if alive then
                    local gk = tostring(k):lower()
                    if not gk:find("^0x") then gk = "0x" .. gk end
                    merged[gk] = v.kind or 1
                elseif pruneExpired and v.expiresAt then
                    tbl[k] = nil
                end
            end
        end
    end
    CollectShards(type(pd) == "table" and pd.shards or nil, false)
    CollectShards(SS.dsp.shards, true)
    local activeShards, cnt1, cnt2, cnt3 = 0, 0, 0, 0
    for _, kind in pairs(merged) do
        activeShards = activeShards + 1
        if kind == 1 then cnt1 = cnt1 + 1
        elseif kind == 2 then cnt2 = cnt2 + 1
        elseif kind == 3 then cnt3 = cnt3 + 1 end
    end
    local alertOn
    if not SS.dsp.prefKnown and type(pd) == "table" and pd.alertOn ~= nil then
        alertOn = (pd.alertOn == true)
    else
        alertOn = (SS.dsp.alertOn ~= false)
    end
    return {
        skill = tonumber(st.srvSkill) or tonumber(st.skill) or SS.dsp.skill or 0,
        maxSkill = tonumber(st.srvMax) or tonumber(st.maxSkill) or SS.dsp.maxSkill or 0,
        rank = tonumber(st.srvRank) or tonumber(st.rank) or SS.dsp.rank or 0,
        alertOn = alertOn,
        activeShards = activeShards,
        violetShards = cnt1,
        orangeShards = cnt2,
        radiantShards = cnt3,
        sessionDust = SS.dsp.sessionDust or 0,
        sessionGained = SS.dsp.sessionGained or 0,
    }
end

local WB_NAMES_40 = {
    "Хмуродроб Лютый", "Рокмора", "Фенрир", "Уларогг Скаломол", "Ана-Муз",
    "Слияние душ", "Корстилакс", "Хирья", "Смотрящий", "Король-бог Сковальд",
    "Нал'тира", "Дубосерд", "Дресарон", "Тень Ксавия", "Харбарон",
    "Хелия", "Урсок", "Скорпирон", "Тихондрий", "Великий магистр Элисанда",
    "Гул'дан", "Горот", "Харджатан", "Госпожа Сашж'ин", "Атриган",
    "Бдительная дева", "Разрушитель миров Кин'гарота", "Агграмар", "Кил'джеден", "Аргус Порабощенный",
    "Вариматрас", "Л'ура", "Властитель преисподней Веролом", "Госпожа Аллюрадель", "Инквизитор Мето",
    "Наместник Незжар", "Хранительница порталов Азабель", "Виз'адуум Всевидящий", "Гарм", "Один",
}

local function GetWorldBossIndex(entry)
    entry = tonumber(entry)
    if not entry then return nil end
    if entry >= 910060 and entry <= 910099 then return entry - 910059 end
    if entry >= 90060 and entry <= 90099 then return entry - 90059 end
    if entry >= 911000 and entry <= 911039 then return entry - 910999 end
    if entry >= 170100 and entry <= 170139 then return entry - 170099 end
    if entry >= 900060 and entry <= 900099 then return entry - 900059 end
    return nil
end

do
    local function ProbeWorldBossTooltipName(entry)
        if not entry or entry <= 0 then return nil end
        if AP.IsInCombat() then return nil end
        local tip = rawget(_G, "AttuneParserScanTip")
        if not tip or type(tip.SetHyperlink) ~= "function" then return nil end
        if type(tip.SetOwner) == "function" and UIParent then
            tip:SetOwner(UIParent, "ANCHOR_NONE")
        end
        if type(tip.ClearLines) == "function" then tip:ClearLines() end
        local ok = pcall(tip.SetHyperlink, tip, "unit:Creature-0-0-0-0-" .. entry .. "-0")
        local txt = nil
        if ok then
            local fs = rawget(_G, "AttuneParserScanTipTextLeft1")
            txt = fs and type(fs.GetText) == "function" and fs:GetText() or nil
        end
        if type(tip.Hide) == "function" then tip:Hide() end
        if type(txt) == "string" and txt ~= "" and txt ~= tostring(entry) and not txt:find("^Неизвестно") then
            SS.wb.names[entry] = txt
            return txt
        end
        return nil
    end

    local WB_L_PORTRAITS = {
        [1]  = "Interface\\EncounterJournal\\ui-ej-boss-smashspite the hateful",
        [2]  = "Interface\\EncounterJournal\\ui-ej-boss-rokmora",
        [3]  = "Interface\\EncounterJournal\\ui-ej-boss-fenryr",
        [4]  = "Interface\\EncounterJournal\\ui-ej-boss-ularogg cragshaper",
        [5]  = "Interface\\EncounterJournal\\ui-ej-boss-ana-mouz",
        [6]  = "Interface\\EncounterJournal\\ui-ej-boss-the amalgam of souls",
        [7]  = "Interface\\EncounterJournal\\ui-ej-boss-corstilax",
        [8]  = "Interface\\EncounterJournal\\ui-ej-boss-hyrja",
        [9]  = "Interface\\EncounterJournal\\ui-ej-boss-glazer",
        [10] = "Interface\\EncounterJournal\\ui-ej-boss-god-king skovald",
        [11] = "Interface\\EncounterJournal\\ui-ej-boss-naltira",
        [12] = "Interface\\EncounterJournal\\ui-ej-boss-oakheart",
        [13] = "Interface\\EncounterJournal\\ui-ej-boss-dresaron",
        [14] = "Interface\\EncounterJournal\\ui-ej-boss-shade of xavius",
        [15] = "Interface\\EncounterJournal\\ui-ej-boss-harbaron",
        [16] = "Interface\\EncounterJournal\\ui-ej-boss-helya",
        [17] = "Interface\\EncounterJournal\\ui-ej-boss-ursoc",
        [18] = "Interface\\EncounterJournal\\ui-ej-boss-skorpyron",
        [19] = "Interface\\EncounterJournal\\ui-ej-boss-tichondrius",
        [20] = "Interface\\EncounterJournal\\ui-ej-boss-grand magistrix elisande",
        [21] = "Interface\\EncounterJournal\\ui-ej-boss-guldan",
        [22] = "Interface\\EncounterJournal\\ui-ej-boss-goroth",
        [23] = "Interface\\EncounterJournal\\ui-ej-boss-nagabrute",
        [24] = "Interface\\EncounterJournal\\ui-ej-boss-mistresssasszine",
        [25] = "Interface\\EncounterJournal\\ui-ej-boss-inquisition",
        [26] = "Interface\\EncounterJournal\\ui-ej-boss-feltitan",
        [27] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-garothiworldbreaker",
        [28] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-aggramar",
        [29] = "Interface\\EncounterJournal\\ui-ej-boss-kiljaeden",
        [30] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-argustheunmaker",
        [31] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-varimathras",
        [32] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-lura",
        [33] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-pitlordvilemus",
        [34] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-mistressalluradel",
        [35] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-inquisitormeto",
        [36] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-viceroynezhar",
        [37] = "Interface\\WaveR2\\Portraits\\ui-ej-boss-portalkeeperhasabel",
        [38] = "Interface\\EncounterJournal\\ui-ej-boss-vizaduum the watcher",
        [39] = "Interface\\EncounterJournal\\ui-ej-boss-guarm",
        [40] = "Interface\\EncounterJournal\\ui-ej-boss-odyn",
    }
    local WB_OLD_PORTRAITS = {
        [1]  = "Ancient Stone Keeper", [2]  = "Sartharion", [3]  = "Fenrus-the-Devourer",
        [4]  = "Ignis the Furnace Master", [5]  = "Baroness Anastari", [6]  = "Archaedas",
        [7]  = "Thorim", [8]  = "Ingvar the Plunderer", [9]  = "Ras Frostwhisper",
        [10] = "KelThuzad", [11] = "Sapphiron", [12] = "Baron Geddon",
        [13] = "Gortok Palehoof", [14] = "Twin Valkyr", [15] = "Lord Marrowgar",
        [16] = "Falric", [17] = "Magmadar", [18] = "Maexxna",
        [19] = "Grandmaster Vorpil", [20] = "Gothik the Harvester", [21] = "Ichoron",
        [22] = "Garr", [23] = "Cyanigosa", [24] = "Lord Jaraxxus",
        [25] = "Razorscale", [26] = "Deathbringer Saurfang", [27] = "Gurtogg Bloodboil",
        [28] = "Magtheridon", [29] = "King Dred", [30] = "Supremus",
        [31] = "MalGanis", [32] = "Anubesset", [33] = "Anubarak",
        [34] = "Emalon the Storm Watcher", [35] = "Herald Volazj", [36] = "Ormorok the Tree Shaper",
        [37] = "CThun", [38] = "Morogrim Tidewalker", [39] = "Freya",
        [40] = "Yogg Saron",
    }

    function AP:GetWorldBossPortrait(entry, iconHint)
        if type(iconHint) == "string" and iconHint ~= "" and iconHint ~= "0" then
            return iconHint
        end
        entry = tonumber(entry) or 0
        if entry >= 909997 and entry <= 909999 then
            return "Interface\\Icons\\INV_Misc_Bone_Skull_01"
        end
        if SS.wb.icons[entry] then return SS.wb.icons[entry] end
        local idx = GetWorldBossIndex(entry)
        if idx then
            local cachedIc = SS.wb.icons[911000 + (idx - 1)] or SS.wb.icons[910059 + idx] or SS.wb.icons[90059 + idx]
            if cachedIc then return cachedIc end
            if WB_L_PORTRAITS[idx] then return WB_L_PORTRAITS[idx] end
            if WB_OLD_PORTRAITS[idx] then return "Interface\\EncounterJournal\\UI-EJ-BOSS-" .. WB_OLD_PORTRAITS[idx] end
        end
        return "Interface\\EncounterJournal\\UI-EJ-BOSS-Default"
    end

    function AP:SetWorldBossPortrait(tex, entry, iconHint)
        if not tex or type(tex.SetTexture) ~= "function" then return nil end
        entry = tonumber(entry) or 0
        if entry >= 909997 and entry <= 909999 then
            local sk = "Interface\\Icons\\INV_Misc_Bone_Skull_01"
            tex:SetTexture(sk)
            if tex.SetTexCoord then tex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
            return sk
        end
        local wt = rawget(_G, "WaveTrial")
        if wt and type(wt.SetPortrait) == "function" then
            local okW, resW = pcall(wt.SetPortrait, tex, iconHint, entry)
            if okW and type(resW) == "string" and resW ~= "" then
                if tex.SetTexCoord then
                    if resW:find("Icons\\", 1, true) then tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    else tex:SetTexCoord(0.02, 0.98, 0.04, 0.96) end
                end
                return resW
            end
        end
        local idx = GetWorldBossIndex(entry)
        local tries = {
            (type(iconHint) == "string" and iconHint ~= "" and iconHint ~= "0") and iconHint or nil,
            SS.wb.icons[entry],
            idx and (SS.wb.icons[911000 + (idx - 1)] or SS.wb.icons[910059 + idx] or SS.wb.icons[90059 + idx]) or nil,
            idx and WB_L_PORTRAITS[idx] or nil,
            (entry > 0) and ("Interface\\WaveR2\\Boss\\wb_" .. entry) or nil,
            (idx and WB_OLD_PORTRAITS[idx]) and ("Interface\\EncounterJournal\\UI-EJ-BOSS-" .. WB_OLD_PORTRAITS[idx]) or nil,
            "Interface\\EncounterJournal\\UI-EJ-BOSS-Default",
            "Interface\\Icons\\Achievement_Boss_LichKing",
        }
        local firstTry = nil
        for i = 1, 8 do
            local p = tries[i]
            if p and p ~= "" then
                if not firstTry then firstTry = p end
                if tex:SetTexture(p) then
                    if tex.SetTexCoord then
                        if p:find("Icons\\", 1, true) then tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                        else tex:SetTexCoord(0.02, 0.98, 0.04, 0.96) end
                    end
                    return p
                end
            end
        end
        if firstTry then
            tex:SetTexture(firstTry)
            if tex.SetTexCoord then
                if firstTry:find("Icons\\", 1, true) then tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                else tex:SetTexCoord(0.02, 0.98, 0.04, 0.96) end
            end
        end
        return firstTry
    end

    local function ResolveWorldBossName(entry)
        entry = tonumber(entry) or 0
        if SS.wb.names[entry] then return SS.wb.names[entry] end
        local idx = GetWorldBossIndex(entry)
        if idx then
            local cached = SS.wb.names[911000 + (idx - 1)] or SS.wb.names[910059 + idx] or SS.wb.names[90059 + idx] or SS.wb.names[910999 + idx]
            if cached then return cached end
        end
        if entry == 909999 then return "Марафон мировых боссов (откат)" end
        if entry == 909998 then return "Марафон: завершен" end
        if entry == 909997 then return "Марафон: провален" end
        local wt = rawget(_G, "WaveTrial")
        local byE = wt and wt.D and wt.D.bosses and wt.D.bosses.byEntry
        if not byE then byE = wt and wt.data and wt.data.bosses and wt.data.bosses.byEntry end
        if byE then
            local bObj = byE[entry] or (idx and (byE[911000 + (idx - 1)] or byE[910059 + idx] or byE[90059 + idx] or byE[910999 + idx]))
            if bObj and bObj.name and bObj.name ~= "" then
                SS.wb.names[entry] = bObj.name
                return bObj.name
            end
        end
        local je = rawget(_G, "JOURNALENCOUNTER")
        if type(je) == "table" then
            local enc1 = entry + 80040
            local encIdx = idx and (170099 + idx) or nil
            for cid = 990001, 990004 do
                local catList = je[cid]
                if type(catList) == "table" then
                    for _, row in ipairs(catList) do
                        if type(row) == "table" and (row[1] == enc1 or (encIdx and row[1] == encIdx) or row[1] == entry) and row[2] and row[2] ~= "" then
                            SS.wb.names[entry] = row[2]
                            return row[2]
                        end
                    end
                end
            end
        end
        local builtin = idx and WB_NAMES_40[idx] or nil
        if builtin then
            SS.wb.names[entry] = builtin
            return builtin
        end
        local cre = AP.Data and AP.Data.Creatures
        if cre and cre[entry] then
            local raw = tostring(cre[entry])
            return raw:match("^([^|]+)") or raw
        end
        local probed = ProbeWorldBossTooltipName(entry)
        if probed then return probed end
        return "Мировой босс #" .. tostring(entry)
    end

    function AP:GetWorldBossName(entry)
        return ResolveWorldBossName(entry)
    end

    function AP:GetWorldBossList(opts)
        local includeAll = (type(opts) == "table" and opts.includeAll == true) or (opts == true)
        local nowLoc = GetTime()
        local nowOffset = 0
        if SS.wb.srvNow and SS.wb.locSnap then
            nowOffset = SS.wb.srvNow + (nowLoc - SS.wb.locSnap)
        end

        local seen, byIdx, out = {}, {}, {}
        local function AddBoss(entry, recMeta)
            entry = tonumber(entry)
            if not entry or entry <= 0 then return end
            local idx = (recMeta and recMeta.idx) or SS.wb.idx[entry] or GetWorldBossIndex(entry)
            local existing = (idx and byIdx[idx]) or seen[entry]
            -- WaveTrial caches readyAt for missing entries. A newer complete
            -- cooldown snapshot is authoritative even when a boss is absent.
            local cached = not wb.fullAt and not waveVersions[entry] and (entry ~= MARATHON or not wb.marathonAt)
            local readyUnix = SS.wb.cd[entry] or (cached and recMeta and recMeta.readyUnix) or 0
            local rem = 0
            if nowOffset > 0 and readyUnix > nowOffset then
                rem = readyUnix - nowOffset
            elseif cached and recMeta and recMeta.readyAt and recMeta.readyAt > nowLoc then
                rem = recMeta.readyAt - nowLoc
            elseif cached and recMeta and recMeta.remSec and recMeta.remSec > 0 then
                rem = recMeta.remSec
            end

            if recMeta then
                if recMeta.name and recMeta.name ~= "" then SS.wb.names[entry] = recMeta.name end
                if recMeta.icon and recMeta.icon ~= "" and recMeta.icon ~= "0" then SS.wb.icons[entry] = recMeta.icon end
                if idx then SS.wb.idx[entry] = idx end
                if recMeta.desc and recMeta.desc ~= "" then SS.wb.desc[entry] = recMeta.desc end
            end

            local iconHint = (recMeta and recMeta.icon) or SS.wb.icons[entry]
            local descTxt = (recMeta and recMeta.desc) or SS.wb.desc[entry]
            if existing then
                local remSecNew = (rem > 0) and math_max(1, math_floor(rem)) or 0
                if remSecNew > (existing.remSec or 0) then
                    existing.remSec = remSecNew
                    existing.ready = (remSecNew <= 0)
                    existing.remText = (remSecNew > 0) and FormatDuration(remSecNew) or "Готов"
                end
                if iconHint and iconHint ~= "" and iconHint ~= "0" then existing.icon = iconHint end
                if descTxt and descTxt ~= "" then existing.desc = descTxt end
                if recMeta and recMeta.name and recMeta.name ~= "" then existing.name = recMeta.name end
                seen[entry] = existing
                return
            end

            local remSec = (rem > 0) and math_max(1, math_floor(rem)) or 0
            local row = {
                entry = entry,
                idx = idx,
                name = ResolveWorldBossName(entry),
                icon = iconHint,
                portrait = AP:GetWorldBossPortrait(entry, iconHint),
                desc = descTxt,
                ready = (remSec <= 0),
                remSec = remSec,
                remText = (remSec > 0) and FormatDuration(remSec) or "Готов",
                isMarathon = (entry >= 909997 and entry <= 909999),
            }
            seen[entry] = row
            if idx and not row.isMarathon then byIdx[idx] = row end
            out[#out + 1] = row
        end

        -- 1. Живой список из WaveTrial (Custom_WaveTrial R2), если уже загружен
        local wt = rawget(_G, "WaveTrial")
        local wtBs = wt and ((wt.D and wt.D.bosses) or (wt.data and wt.data.bosses)) or nil
        if wtBs and type(wtBs.list) == "table" then
            for i, b in ipairs(wtBs.list) do
                if type(b) == "table" and b.entry then
                    AddBoss(b.entry, {
                        idx = b.idx or i,
                        name = b.name,
                        icon = b.icon,
                        desc = b.desc,
                        readyAt = b.readyAt,
                        readyUnix = b.readyUnix,
                    })
                end
            end
            if wtBs.marathonReadyAt and wtBs.marathonReadyAt > nowLoc then
                AddBoss(909999, { readyAt = wtBs.marathonReadyAt })
            end
        end

        -- 2. Активные откаты и данные ASMSG_WB_CD / ASMSG_WV2_WBOSS
        for e in pairs(SS.wb.cd) do
            AddBoss(e)
        end

        -- 3. Легаси-источник JOURNALENCOUNTER (если остался на клиенте)
        local je = rawget(_G, "JOURNALENCOUNTER")
        if type(je) == "table" then
            for cid = 990001, 990004 do
                for _, row in ipairs(je[cid] or {}) do
                    local rawId = type(row) == "table" and tonumber(row[1]) or nil
                    if rawId and rawId > 80040 then
                        local entry = rawId - 80040
                        local idx = GetWorldBossIndex(entry)
                        if row[2] and row[2] ~= "" then
                            SS.wb.names[entry] = row[2]
                            if idx then
                                local realE = 910059 + idx
                                SS.wb.names[realE] = SS.wb.names[realE] or row[2]
                            end
                        end
                        AddBoss(entry)
                    end
                end
            end
        end

        -- 4. Базовый пул 40 мировых боссов для вкладки "События и Боссы" (чтобы список не пустел, когда 40/40 готовы)
        if includeAll then
            for i = 1, 40 do
                if not byIdx[i] then
                    AddBoss(911000 + (i - 1), { idx = i, name = WB_NAMES_40[i] })
                end
            end
        end

        table.sort(out, function(a, b)
            if a.isMarathon ~= b.isMarathon then return a.isMarathon end
            if a.ready ~= b.ready then return not a.ready end
            if not a.ready and a.remSec ~= b.remSec then return a.remSec < b.remSec end
            local ia, ib = a.idx or 9999, b.idx or 9999
            if ia ~= ib then return ia < ib end
            return a.entry < b.entry
        end)
        return out
    end
end

-- AutoAbsorb & AutoSell direct server setters
local function SetAutoAbsorbBit(field, prefix, defaultMask, limit, bitVal, on)
    AP.autoSwap = AP.autoSwap or {}
    local nxt = ToggleBitVal(AP.autoSwap[field] or defaultMask, bitVal, limit, on)
    if not SendSetting(prefix, tostring(nxt)) then return nil end
    if AP.autoSwap[field] ~= nxt then
        AP.autoSwap[field] = nxt
        AP:Fire("AUTOSWAP_UPDATED", "LOCAL", field)
    end
    return nxt
end

function AP:SetAutoAbsorbGroupBit(bitVal, on)
    return SetAutoAbsorbBit("groupMask", "ACMSG_AAMASK_SET", 3, 32, bitVal, on)
end

function AP:SetAutoAbsorbQualBit(bitVal, on)
    return SetAutoAbsorbBit("qualMask", "ACMSG_AAQUAL_SET", 60, 64, bitVal, on)
end

function AP:SetAutoSellQualBit(bitVal, on)
    if not (AP.autoSwap and AP.autoSwap.unlocked) then return nil end
    if not AP.Rules.RecycleBits[bitVal] then return nil end
    local cur = AP.autoSwap.sellMask or 0
    local nxt = ToggleBitVal(cur, bitVal, 512, on)
    if not SendSetting("ACMSG_AS_QMASK_SET", tostring(nxt)) then return nil end
    AP.autoSwap.sellMask = nxt
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return nxt
end

function AP:SetAutoSellSrcBit(bitVal, on)
    if not (AP.autoSwap and AP.autoSwap.unlocked) then return nil end
    if bitVal ~= 1 and bitVal ~= 2 then return nil end
    local cur = AP.autoSwap.srcMask or 2
    local nxt = ToggleBitVal(cur, bitVal, 4, on)
    if not SendSetting("ACMSG_AS_SRC_SET", tostring(nxt)) then return nil end
    AP.autoSwap.srcMask = nxt
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return nxt
end

function AP:SetAutoSellConfirm(on)
    if not (AP.autoSwap and AP.autoSwap.unlocked) then return false end
    if not SendSetting("ACMSG_AS_CONFIRM_SET", on and "1" or "0") then return false end
    AP.autoSwap.confirm = on and true or false
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return true
end

function AP:PromptUnlockAutoSell()
    local function blocked()
        return AP.autoSwap.unlocked or AP:RecentCommand("ACMSG_AS_UNLOCK", nil, 8)
    end
    if blocked() then return false end
    if StaticPopupDialogs and StaticPopup_Show then
        local consumed = false
        StaticPopupDialogs["ATTUNEPARSER_UNLOCK_AS"] = {
            text = "Разблокировать авторазбор и продажу хлама за 30 донат-монет?\nДействует на весь аккаунт.",
            button1 = YES or "Да",
            button2 = NO or "Нет",
            timeout = 0,
            whileDead = 1,
            hideOnEscape = 1,
            OnAccept = function()
                if consumed then return end
                consumed = true
                if blocked() then return end
                SendSrv("ACMSG_AS_UNLOCK", "1")
            end,
            OnCancel = function() consumed = true end,
        }
        StaticPopup_Show("ATTUNEPARSER_UNLOCK_AS")
        return true
    end
    return false
end

---------------------------------------------------------------------------
-- 3. Wrappers on AttuneParser core (safe, preserves original logic)
---------------------------------------------------------------------------
do
    local function HasParagonServerData()
        if AP.paragon and AP.paragon.isParagonHT and (AP.paragon.maxXP or 0) > 0 then return true end
        local sd = rawget(_G, "serverData")
        if type(sd) == "table" and ((tonumber(sd.level) or 0) > 0 or (tonumber(sd.expMax) or 0) > 0) then
            return true
        end
        local pc = rawget(_G, "ParagonCore")
        return type(pc) == "table" and pc.hasData == true
    end

    local function ScheduleParagonSafeRequest(force, delaySec, attempt)
        attempt = attempt or 1
        local pLvl = (type(UnitLevel) == "function" and tonumber((UnitLevel("player")))) or 0
        if pLvl < 80 then return end
        if not force and HasParagonServerData() then return end
        local afterRead = AP.AfterServerRead or AP.After
        afterRead(delaySec or 4.6, function()
            if not force and HasParagonServerData() then return end
            if RecentRead("ACMSG_PARAGON_DATA_REQUEST", 5) then
                if not force and attempt < 2 then
                    ScheduleParagonSafeRequest(false, 5.1, attempt + 1)
                end
                return
            end
            local pc = rawget(_G, "ParagonCore")
            if type(pc) ~= "table" or type(pc.RequestData) ~= "function" then return end
            local now = (type(GetTime) == "function" and GetTime()) or 0
            if AP.IsValdrisBusy and AP.IsValdrisBusy(false, 0) then
                ScheduleParagonSafeRequest(force, 2.0, attempt)
                return
            end
            local sinceW = now - (AP._lastAddonWhispAt or 0)
            if sinceW < 0.46 then
                -- Hold background queues briefly so Paragon is never starved by srvReqQueue / ibAutoPut
                AP._whisperHoldUntil = math_max(AP._whisperHoldUntil or 0, now + 0.65)
                ScheduleParagonSafeRequest(force, math_max(0.10, 0.48 - sinceW), attempt)
                return
            end
            local ok, sent = pcall(pc.RequestData, true)
            if ok and sent ~= false then
                AP._lastAddonWhispAt = now
                AP._whisperHoldUntil = math_max(AP._whisperHoldUntil or 0, now + 0.50)
                GotRead("ACMSG_PARAGON_DATA_REQUEST")
            end
            if not force and attempt < 2 then
                AP.After(5.0, function()
                    if not HasParagonServerData() then
                        ScheduleParagonSafeRequest(false, 0.1, attempt + 1)
                    end
                end, "ap_para_retry")
            end
        end, "ap_para_sync")
    end

    local hookedParagonFrames = {}
    local function TryHookParagonShow()
        local pf = rawget(_G, "ParagonFrame")
        if type(pf) ~= "table" or hookedParagonFrames[pf] or type(pf.HookScript) ~= "function" then return end
        hookedParagonFrames[pf] = true
        pcall(pf.HookScript, pf, "OnShow", function()
            if type(GetTime) == "function" then
                local now = GetTime()
                local reserveUntil = now + 0.35
                if (AP._lastAddonWhispAt or 0) < reserveUntil then
                    AP._lastAddonWhispAt = reserveUntil
                end
                AP._whisperHoldUntil = math_max(AP._whisperHoldUntil or 0, now + 0.65)
            end
            if not HasParagonServerData() then
                ScheduleParagonSafeRequest(false, 2.5, 2)
            end
        end)
    end
    SS.tryHookParagon = TryHookParagonShow

    local origReqSync = AP.RequestServerSync
    if type(origReqSync) == "function" then
        function AP:RequestServerSync(force, opts)
            local queued, reuseTop = origReqSync(self, force, opts)
            if not queued then return false end
            TryHookParagonShow()
            local isLogin = (type(opts) == "table" and opts.login == true) and not force
            local isUiOpen = (type(opts) == "table" and opts.uiOpen == true) and not force
            -- OpenUI owns tab timers and checks visibility again when they fire.
            if isUiOpen then return true end
            -- Stagger login/manual reads to avoid competing with the Atlas queue.
            local afterRead = AP.AfterServerRead or AP.After
            afterRead(isLogin and 6.0 or 2.0, function()
                if force or not SS.wh.loaded then
                    AP:RequestWhereItemsSync(force, reuseTop and 5 or nil)
                end
            end, force and "ap_manual_wh" or "ap_sync_wh")
            if force and type(opts) == "table" and opts.tab == "top" then return true end
            if not isLogin then
                afterRead(2.6, function()
                    if force or not SS.wb.loaded then
                        AP:RequestWorldBossCD(force)
                    end
                end, force and "ap_manual_wb" or "ap_sync_wb")
            end
            ScheduleParagonSafeRequest(force == true, force and 2.8 or 4.6, 1)
            return true
        end
    end

    local origStock = AP.GetForgeMaterialStock
    if type(origStock) == "function" then
        function AP:GetForgeMaterialStock()
            local st = origStock(self)
            local rb, rbUsed, rbMax = AP:GetResourceBankCounts()
            local ids = AP.FORGE_ITEM_IDS or {}
            -- Resource bank remains visible separately. Bagum never spends from it.
            st.rbDustEpic = rb[ids.dustEpic or 70017] or 0
            st.rbDustLeg = rb[ids.dustLeg or 70018] or 0
            st.rbDustTit = rb[ids.dustTit or 70019] or 0
            st.rbPartEpic, st.rbPartLeg, st.rbPartTit = rb[70021] or 0, rb[70022] or 0, rb[70023] or 0
            st.rbUsed, st.rbMax = rbUsed or 0, rbMax or 0
            st.rbActive = next(rb) ~= nil or st.rbMax > 0
            return st
        end
    end

    function AP:GetCurrencyCountTotal(itemId)
        itemId = tonumber(itemId)
        if not itemId or itemId <= 0 then return 0 end
        local bagBank = (type(GetItemCount) == "function" and tonumber(GetItemCount(itemId, true))) or 0
        local rb = (type(AP.GetResourceBankCounts) == "function") and AP:GetResourceBankCounts() or nil
        return bagBank + (tonumber(rb and rb[itemId]) or 0)
    end

    local origOwned = AP.GetOwnedUpgradeCandidates
    if type(origOwned) == "function" then
        function AP:GetOwnedUpgradeCandidates(zoneIdFilter, includeNeedsForge)
            -- Ensure equipped forge tiers from item bank worn state are reflected before scanning slots
            local pib = rawget(_G, "PRIME_ItemBank")
            local wornTbl = (type(SS.ib.worn) == "table" and next(SS.ib.worn) ~= nil and SS.ib.worn) or nil
            if wornTbl or (type(pib) == "table" and type(pib.worn) == "table") then
                AP.forgeEquip = AP.forgeEquip or {}
                for slot = 1, 18 do
                    if not AP.forgeMapLoaded and AP.forgeEquip[slot] == nil then
                        local wt = (wornTbl and wornTbl[slot]) or (pib and pib.worn and pib.worn[slot - 1])
                        if type(wt) == "number" and wt >= 0 then
                            AP.forgeEquip[slot] = wt
                        end
                    end
                end
            end

            local zonePool = zoneIdFilter and AP.GetZonePoolLookup(zoneIdFilter)
            local out = origOwned(self, zoneIdFilter, includeNeedsForge, zonePool)
            local hasBank = false
            local seenKey = {}
            for _, row in ipairs(out) do
                if row.where == "bank" then hasBank = true end
                if row.where == "itembank" and row.guid then
                    seenKey["itembank:g:" .. row.guid] = true
                else
                    seenKey[(row.where or "") .. ":" .. (row.itemId or 0) .. ":" .. (row.instanceTier or 0)] = true
                end
            end

            local function TryPush(whereLabel, eid, link, pTier, guid, cntVal, dspVal)
                if zonePool and not zonePool[eid] then return end
                if not eid or eid <= 0 then return end
                if not AP:CanHeroAbsorb(eid, link) then return end
                local info = AP:GetItemInfo(eid, link)
                if not info or info.isCompleted then return end
                pTier = tonumber(pTier) or 0
                local doneTier = (info.doneTier ~= nil) and info.doneTier or -1
                if (not includeNeedsForge) and pTier <= doneTier then return end
                local dupK = whereLabel .. ":" .. eid .. ":" .. pTier
                if guid then dupK = whereLabel .. ":g:" .. guid end
                if seenKey[dupK] then return end
                seenKey[dupK] = true

                local gPct = (AP.TIER_PCT and AP.TIER_PCT[pTier]) or 20
                local canNow = pTier > doneTier
                info.where = whereLabel
                info.guid = guid
                info.count = cntVal or 1
                info.dsp = dspVal or 0
                info.link = link
                info.instanceTier = pTier
                info.instanceTierName = (AP.TIER_NAMES and AP.TIER_NAMES[pTier]) or ""
                info.isBlacklisted = AP:IsItemBlacklisted(eid, pTier)
                info.canGainNow = canNow
                info.needsForgeUpgrade = not canNow
                info.gainNowPct = canNow and math_max(0, gPct - (info.curPct or 0)) or 0
                info.gainNowStats = canNow and AP:GainNow(info) or 0
                out[#out + 1] = info
            end

            -- 1) Live PRIME_ItemBank / SS.ib merged with ASMSG_WH_IBG until full IB snapshot loads
            local ibItems = (SS._ibGetItems and SS._ibGetItems()) or SS.ib.items or {}
            for _, it in ipairs(ibItems) do
                if type(it) == "table" and it.entry then
                    local fTier = tonumber(it.forge) or ((not AP.forgeMapLoaded) and AP.forgeByEntry and AP.forgeByEntry[it.entry]) or 0
                    TryPush("itembank", it.entry, it.link, fTier, it.guid, 1, it.dsp)
                end
            end

            -- 2) Fallback bank items from WhereItems if WoW Bank hasn't been opened yet
            if not hasBank then
                local pwh = rawget(_G, "PRIME_WhereItems")
                local bk = (type(pwh) == "table" and type(pwh.bk) == "table" and next(pwh.bk) ~= nil) and pwh.bk or (SS.wh and SS.wh.bk) or {}
                for eid, cnt in pairs(bk) do
                    if (cnt or 0) > 0 then
                        local fTier = ((not AP.forgeMapLoaded) and AP.forgeByEntry and AP.forgeByEntry[eid]) or 0
                        TryPush("bank", eid, "item:" .. eid, fTier, nil, cnt, 0)
                    end
                end
            end

            table.sort(out, function(a, b)
                local ra = a.canGainNow and 1 or 0
                local rb = b.canGainNow and 1 or 0
                if ra ~= rb then return ra > rb end
                if ra == 1 and (a.gainNowStats or 0) ~= (b.gainNowStats or 0) then
                    return (a.gainNowStats or 0) > (b.gainNowStats or 0)
                end
                if (a.remainStats or 0) ~= (b.remainStats or 0) then
                    return (a.remainStats or 0) > (b.remainStats or 0)
                end
                return (a.ilvl or 0) > (b.ilvl or 0)
            end)
            return out
        end
    end

    local origSlash = SlashCmdList and SlashCmdList["ATTUNEPARSER"]
    if type(origSlash) == "function" then
        SlashCmdList["ATTUNEPARSER"] = function(msg)
            local norm = AP.Norm and AP.Norm(msg or "") or string.lower(msg or "")
            if norm == "server" or norm == "wb" or norm == "boss" or norm == "vault" then
                if type(AP.OpenUI) == "function" then
                    AP:OpenUI("server")
                    return
                end
            elseif norm == "stats" or norm == "calc" or norm == "статы" or norm == "stats slots" or norm == "stats perks" then
                if type(AP.ToggleStatsCalc) == "function" then
                    local tabKey = (norm == "stats slots") and "slots" or ((norm == "stats perks") and "perks" or "summary")
                    AP:ToggleStatsCalc(tabKey)
                    return
                end
            elseif norm == "rb" then
                AP:OpenResourceBank()
                return
            elseif norm == "aucscan" then
                AP:StartAuctionScan()
                return
            elseif norm == "aucbuy" then
                AP:StartAuctionAutoBuy()
                return
            elseif norm == "aucstop" then
                AP:StopAuctionEngine("Остановлено командой /ap aucstop")
                return
            elseif norm == "aucrecipes" or norm == "aucrecipes on" or norm == "aucrecipes off" then
                local want
                if norm == "aucrecipes on" then want = true
                elseif norm == "aucrecipes off" then want = false
                else want = not (AP:GetSetting("aucBuyRecipes") == true) end
                AP:SetSetting("aucBuyRecipes", want)
                AP.Chat("|cff38bdf8[AttuneParser Аук]|r Скан и автовыкуп неизученных рецептов: " .. (want and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                return
            elseif norm == "auctitan" or norm == "auctitan on" or norm == "auctitan off" then
                local want
                if norm == "auctitan on" then want = true
                elseif norm == "auctitan off" then want = false
                else want = not (AP:GetSetting("aucBuyToTitan") == true) end
                AP:SetSetting("aucBuyToTitan", want)
                AP.Chat("|cff38bdf8[AttuneParser Аук]|r Автовыкуп вещей без фул Титана (для ковки у Вальдриса): " .. (want and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                return
            elseif norm == "ibauto" or norm == "ibauto on" or norm == "ibauto off" then
                local want
                if norm == "ibauto on" then want = true
                elseif norm == "ibauto off" then want = false
                else want = not (AP:GetSetting("ibAutoEquip") == true) end
                AP:SetItemBankAutoEquip(want)
                local sum = AP:GetItemBankEquipSummary(true)
                AP.Chat(string.format(
                    "|cff38bdf8[AttuneParser]|r Автонадевание из Банка вещей: %s | В банке: %d шт., подходящих сейчас: %d",
                    want and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r",
                    sum.itemCount or 0, sum.eligibleCount or 0
                ))
                return
            elseif norm == "ibequip" then
                local ok, reason, cand = AP:RunItemBankAutoEquip(true)
                if DEFAULT_CHAT_FRAME then
                    if ok and type(cand) == "table" then
                        AP.Chat(string.format(
                            "|cff38bdf8[AttuneParser]|r Надет предмет из Банка вещей: %s (ilvl %d)",
                            cand.link or cand.name or ("#" .. tostring(cand.entry)), cand.ilvl or 0
                        ))
                    else
                        AP.Chat("|cff38bdf8[AttuneParser]|r Автонадевание: " .. tostring(reason or "нет подходящих"))
                    end
                end
                return
            elseif norm == "ibputauto" or norm == "ibputauto on" or norm == "ibputauto off" then
                local want
                if norm == "ibputauto on" then want = true
                elseif norm == "ibputauto off" then want = false
                else want = not (AP:GetSetting("ibAutoPut") == true) end
                AP:SetItemBankAutoPut(want)
                local psum = AP:GetItemBankPutSummary(true)
                AP.Chat(string.format(
                    "|cff38bdf8[AttuneParser]|r Автосклад в Банк вещей: %s | Режим: %s | Готово к переносу: %d",
                    want and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r",
                    tostring(psum.modeLabel or "?"),
                    psum.eligibleCount or 0
                ))
                return
            elseif norm == "ibputmode" then
                local nm, lbl = AP:CycleItemBankPutMode()
                AP.Chat("|cff38bdf8[AttuneParser]|r Режим автосклада в Банк вещей: " .. tostring(lbl or nm))
                return
            elseif norm == "ibput" then
                local ok, reason, cand = AP:RunItemBankAutoPut(true)
                if DEFAULT_CHAT_FRAME then
                    if ok and type(cand) == "table" then
                        AP.Chat("|cff38bdf8[AttuneParser]|r Положено в Банк вещей: " .. tostring(cand.link or cand.name or cand.eid))
                    else
                        AP.Chat("|cff38bdf8[AttuneParser]|r Автосклад: " .. tostring(reason or "нет подходящих"))
                    end
                end
                return
            elseif norm == "ibdebug" then
                if type(AP.DebugItemBankAuto) == "function" then
                    AP:DebugItemBankAuto()
                end
                return
            elseif norm == "ibsplit" or norm == "ibsplit go" or norm == "ibsplit stop" then
                if norm == "ibsplit stop" and type(AP.StopItemBankSplit) == "function" then
                    AP:StopItemBankSplit("user")
                    return
                elseif norm == "ibsplit go" and type(AP.StartItemBankSplit) == "function" then
                    local ok, why = AP:StartItemBankSplit(true)
                    if not ok and why and not SS.ibSplit.running then AP.Chat("|cffffd200[Разбор]|r " .. why) end
                    return
                elseif type(AP.PrintItemBankSplitPlan) == "function" then
                    AP:PrintItemBankSplitPlan(true, 25, true)
                    return
                end
            elseif norm == "vdelay" or norm:sub(1, 7) == "vdelay " then
                local rawMsg = tostring(msg or "")
                local arg = rawMsg:match("^%s*%S+%s+(.-)%s*$")
                if type(AP.SetValdrisDelaySec) == "function" and type(AP.GetValdrisEffectiveDelay) == "function" then
                    if arg and arg ~= "" then
                        local low = (AP.Norm and AP.Norm(arg)) or arg:lower()
                        if low == "auto" or low == "авто" or low == "0" or low == "off" then
                            AP:SetValdrisDelaySec(0)
                        else
                            local nVal = tonumber((arg:gsub(",", ".")))
                            if nVal and nVal > 0 then
                                AP:SetValdrisDelaySec(nVal)
                            else
                                AP.Chat("|cffffd200[AttuneParser]|r Укажите секунды (0.5-10.0) или auto, например: /ap vdelay 2.6")
                                return
                            end
                        end
                    end
                    local eff, isCust, srvBase = AP:GetValdrisEffectiveDelay()
                    AP.Chat(string.format("|cff38bdf8[AttuneParser]|r Интервал автоковки Вальдриса: %s (сервер %.1fс). Задать: /ap vdelay 2.6 | /ap vdelay auto",
                        isCust and string.format("|cff40ff40%.1fс (свой)|r", eff) or string.format("|cff40ff40Авто (%.2fс)|r", eff), srvBase))
                end
                return
            elseif norm == "valdris" or norm == "forge" or norm:sub(1, 8) == "valdris " or norm:sub(1, 6) == "forge " then
                local subCmd = (norm == "valdris" or norm == "forge") and ""
                    or (norm:match("^valdris%s+(.*)$") or norm:match("^forge%s+(.*)$") or "")
                if subCmd == "stop" and type(AP.StopValdrisAutoUpgrade) == "function" then
                    AP:StopValdrisAutoUpgrade("user")
                    return
                elseif subCmd == "go" and type(AP.StartValdrisAutoUpgrade) == "function" then
                    local ok, reason = AP:StartValdrisAutoUpgrade()
                    if not ok and DEFAULT_CHAT_FRAME then
                        AP.Chat("|cff38bdf8[AttuneParser]|r Авто-улучшение ковки: " .. tostring(reason or "недоступно"))
                    end
                    return
                elseif subCmd == "auto" and type(AP.SetValdrisAutoOpen) == "function" then
                    local nv = AP:SetValdrisAutoOpen(not (AP:GetSetting("valdrisAutoOpen") == true))
                    AP.Chat("|cff38bdf8[AttuneParser]|r Авто-старт при открытии окна улучшения: " .. (nv and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                    return
                elseif subCmd == "eq" and type(AP.SetValdrisIncludeEquipped) == "function" then
                    local nv = AP:SetValdrisIncludeEquipped(not (AP:GetSetting("valdrisIncludeEquipped") == true))
                    AP.Chat("|cff38bdf8[AttuneParser]|r Снимать надетые для автоулучшения: " .. (nv and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                    return
                elseif subCmd == "bank" and type(AP.SetValdrisIncludeBank) == "function" then
                    local nv = AP:SetValdrisIncludeBank(not (AP:GetSetting("valdrisIncludeBank") ~= false))
                    AP.Chat("|cff38bdf8[AttuneParser]|r Брать из Банка вещей для автоулучшения: " .. (nv and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                    return
                elseif subCmd:sub(1, 3) == "max" and type(AP.SetValdrisMaxTier) == "function" then
                    local tNum = tonumber(subCmd:match("(%d+)"))
                    if tNum and tNum >= 1 and tNum <= 3 then
                        local nt = AP:SetValdrisMaxTier(tNum)
                        AP.Chat("|cff38bdf8[AttuneParser]|r Макс. ступень улучшения: " .. tostring(nt))
                    end
                    return
                elseif (subCmd == "sort" or subCmd:sub(1, 5) == "sort ") and type(AP.SetValdrisSort) == "function" then
                    local arg = subCmd:match("^sort%s+(.+)$")
                    local nm = arg and AP:SetValdrisSort(arg) or AP:CycleValdrisSort(1)
                    if DEFAULT_CHAT_FRAME then
                        local def = type(AP.GetValdrisSortInfo) == "function" and AP:GetValdrisSortInfo(nm) or nil
                        AP.Chat("|cff38bdf8[AttuneParser]|r Сортировка ковки: |cff40ff40" .. tostring(def and def.menuLabel or nm) .. "|r")
                    end
                    return
                elseif (subCmd == "delay" or subCmd:sub(1, 6) == "delay ") and type(AP.SetValdrisDelaySec) == "function" and type(AP.GetValdrisEffectiveDelay) == "function" then
                    local rawMsg = tostring(msg or "")
                    local arg = rawMsg:match("^%s*%S+%s+%S+%s+(.-)%s*$")
                    if arg and arg ~= "" then
                        local low = (AP.Norm and AP.Norm(arg)) or arg:lower()
                        if low == "auto" or low == "авто" or low == "0" or low == "off" then
                            AP:SetValdrisDelaySec(0)
                        else
                            local nVal = tonumber((arg:gsub(",", ".")))
                            if nVal and nVal > 0 then AP:SetValdrisDelaySec(nVal) end
                        end
                    end
                    local eff, isCust, srvBase = AP:GetValdrisEffectiveDelay()
                    AP.Chat(string.format("|cff38bdf8[AttuneParser]|r Интервал автоковки Вальдриса: %s (сервер %.1fс).",
                        isCust and string.format("|cff40ff40%.1fс (свой)|r", eff) or string.format("|cff40ff40Авто (%.2fс)|r", eff), srvBase))
                    return
                elseif subCmd == "" and type(AP.GetValdrisUpgradeSummary) == "function" then
                    local vs = AP:GetValdrisUpgradeSummary(true)
                    local eff, isCust = 3.15, false
                    if type(AP.GetValdrisEffectiveDelay) == "function" then
                        eff, isCust = AP:GetValdrisEffectiveDelay()
                    end
                    AP.Chat(string.format(
                        "|cff38bdf8[AttuneParser]|r Авто-улучшение ковки: окно=%s | готово=%d | цель<=%d | сорт=%s | пауза=%s | авто=%s | Банк вещей=%s | надетые=%s | /ap forge go | stop | bank | eq | sort | delay",
                        vs.windowOpen and "|cff40ff40откр.|r" or "|cffff6060закр.|r",
                        vs.eligibleCount or 0, vs.maxTier or 3, tostring(vs.sortMode or "default"),
                        isCust and string.format("%.1fс", eff) or string.format("авто(%.2fс)", eff),
                        vs.autoOpen and "ВКЛ" or "ВЫКЛ", vs.includeBank and "ВКЛ" or "ВЫКЛ", vs.includeEquipped and "ВКЛ" or "ВЫКЛ"
                    ))
                    return
                end
            end
            return origSlash(msg)
        end
    end
end
AP._ServerSyncHasBit = HasBit
AP._SendServerWhisp = SendAddonWhisp

---------------------------------------------------------------------------
-- 4. UI Tab: "Server & Bosses" (AutoAbsorb/AutoSell + Vault + WB + RB/Dsp)
---------------------------------------------------------------------------
local SyncTab = {}

function SyncTab.MakeDivider(p, y)
    local d = p:CreateTexture(nil, "ARTWORK")
    d:SetTexture("Interface\\Buttons\\WHITE8X8")
    d:SetVertexColor(0.68, 0.56, 0.28, 0.14)
    d:SetHeight(1)
    d:SetPoint("TOPLEFT", p, "TOPLEFT", 10, y)
    d:SetPoint("TOPRIGHT", p, "TOPRIGHT", -10, y)
    return d
end

function SyncTab.MakeCheck(skin, box, p, x, y, w, label, getFn, onClickFn, tip)
    local row = CreateFrame("Button", nil, p)
    row:SetPoint("TOPLEFT", p, "TOPLEFT", x, y)
    row:SetSize(w, 20)
    local chk = CreateFrame("Frame", nil, row)
    chk:SetPoint("LEFT", row, "LEFT", 0, 0)
    chk:SetSize(16, 16)
    skin.StyleBox(chk, 0.70, false)
    local mk = skin.MakeText(chk, "B", 11, "GameFontNormalSmall")
    mk:SetPoint("CENTER", 0, 0)
    local txt = skin.MakeText(row, "R", 11.5)
    txt:SetPoint("LEFT", chk, "RIGHT", 5, 0)
    txt:SetText(label)
    row:SetScript("OnClick", function()
        onClickFn()
        box.RefreshData()
    end)
    if tip then
        row:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(label)
            GameTooltip:AddLine(tip, 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    return function(enabled)
        local on = getFn()
        if skin.StyleCheck then
            skin.StyleCheck(chk, mk, on)
        elseif on then
            mk:SetText("|cff40ff40V|r")
            skin.StyleBox(chk, 0.75, true)
        else
            mk:SetText("")
            skin.StyleBox(chk, 0.55, false)
        end
        local c = (enabled == false) and 0.5 or 0.92
        txt:SetTextColor(c, c, c)
        row:SetAlpha(enabled == false and 0.48 or 1.0)
    end
end

function SyncTab.RunAutoPutWithReport()
    local ok, reason, cand = AP:RunItemBankAutoPut(true)
    if ok and cand then
        AP.Print("Положено в Банк вещей: " .. tostring(cand.link or cand.name or cand.eid))
    else
        AP.Print("Автосклад: " .. tostring(reason or "нет подходящих вещей"))
    end
end

function SyncTab.BuildLeftCard(skin, box, leftCard)
    local updaters = {}
    local function addCheck(x, y, w, label, getFn, onClickFn, tip, isSell)
        local fn = SyncTab.MakeCheck(skin, box, leftCard, x, y, w, label, getFn, onClickFn, tip)
        updaters[#updaters + 1] = { fn = fn, isSell = isSell }
    end

    local lHdr1 = skin.MakeText(leftCard, "H", 13.5, "GameFontNormal")
    lHdr1:SetPoint("TOPLEFT", 10, -8)
    lHdr1:SetText("|cffffd200Автоматическое поглощение|r")

    addCheck(10, -28, 152, "Автоэкипировка",
        function() return AP:GetAutoSwapSummary().on == true end,
        function() AP:SetAutoAbsorb(not (AP:GetAutoSwapSummary().on == true)) end,
        "Включает или выключает автоматическое надевание подходящих вещей из сумок для их прокачки.")
    addCheck(166, -28, 150, "Разрешить BoE",
        function() return AP:GetAutoSwapSummary().boeAllowed == true end,
        function() AP:SetAutoAbsorbBoE(not (AP:GetAutoSwapSummary().boeAllowed == true)) end,
        "Разрешает автопоглощению надевать не персональные (BoE) вещи, которые можно продать.")
    addCheck(10, -48, 300, "Порядок: от худшего к лучшему (сток)",
        function() return AP:GetAutoSwapSummary().orderWorst == true end,
        function() AP:SetAutoAbsorbOrder(not (AP:GetAutoSwapSummary().orderWorst == true)) end,
        "ВКЛ: от худшего к лучшему (сначала ниже качество и ilvl).\nВЫКЛ: от лучшего к худшему (сначала выше качество и ilvl).")

    local grpLbl = skin.MakeText(leftCard, "B", 11, "GameFontNormalSmall")
    grpLbl:SetPoint("TOPLEFT", 10, -72)
    grpLbl:SetText("|cffb0a080Какие слоты проверять:|r")
    local grps = { {1, 0, "Броня"}, {2, 1, "Украшения"}, {4, 2, "Оружие"}, {8, 3, "Левая рука"}, {16, 4, "Дальний бой"} }
    for i, g in ipairs(grps) do
        local col, row = (i - 1) % 3, math_floor((i - 1) / 3)
        addCheck(10 + col * 102, -88 - row * 20, 100, g[3],
            function() return HasBit(AP:GetAutoSwapSummary().groupMask or 3, g[2]) end,
            function() AP:SetAutoAbsorbGroupBit(g[1]) end)
    end

    local qualLbl = skin.MakeText(leftCard, "B", 11, "GameFontNormalSmall")
    qualLbl:SetPoint("TOPLEFT", 10, -132)
    qualLbl:SetText("|cffb0a080Качество автопоглощения:|r")
    local aaQuals = { {4, "|cff1eff00Зеленые|r"}, {8, "|cff0070ddСиние|r"}, {16, "|cffa335eeЭпик|r"}, {32, "|cffff8000Легенд.|r"} }
    for i, qd in ipairs(aaQuals) do
        addCheck(10 + (i - 1) * 76, -148, 74, qd[2],
            function() return AP.HasBitMask(AP:GetAutoSwapSummary().qualMask or 60, qd[1]) end,
            function() AP:SetAutoAbsorbQualBit(qd[1]) end)
    end

    SyncTab.MakeDivider(leftCard, -168)

    local lHdr2 = skin.MakeText(leftCard, "H", 13.5, "GameFontNormal")
    lHdr2:SetPoint("TOPLEFT", 10, -172)
    lHdr2:SetText("|cffffd200Авторазбор и продажа хлама|r")

    addCheck(10, -192, 148, "Включить",
        function() return AP:GetAutoSwapSummary().active == true end,
        function() AP:SetAutoSellActive(not (AP:GetAutoSwapSummary().active == true)) end,
        "Серый хлам продаётся. Поглощённые вещи из сумок разбираются на материалы. Можно потерять последнюю копию.", true)
    addCheck(166, -192, 150, "Спросить при входе",
        function() return AP:GetAutoSwapSummary().confirm == true end,
        function() AP:SetAutoSellConfirm(not (AP:GetAutoSwapSummary().confirm == true)) end,
        "Запрашивать подтверждение при входе в игру.", true)

    local asQualLbl = skin.MakeText(leftCard, "B", 11, "GameFontNormalSmall")
    asQualLbl:SetPoint("TOPLEFT", 10, -214)
    asQualLbl:SetText("|cffb0a080Без ковки по цвету, с ковкой по ступени|r")
    local asQuals = {
        {1, "|cff9d9d9dСерый|r"}, {4, "|cff1eff00Зелёный|r"},
        {8, "|cff0070ddСиний|r"}, {16, "|cffa335eeЭпик|r"},
        {64, "Ковка I"}, {128, "Ковка II"}, {256, "Ковка III"},
    }
    for i, qd in ipairs(asQuals) do
        local forged = i > 4
        local x = forged and (i - 5) * 102 or (i - 1) * 76
        local tip = forged and "Разбор из сумок только после поглощения Титана с тем же суффиксом. Последняя копия тоже может исчезнуть."
            or (i == 1 and "Продажа серого хлама, даже если его не поглощали."
            or "Разбор поглощённых вещей без ковки из сумок. Последняя копия тоже может исчезнуть.")
        addCheck(10 + x, forged and -250 or -230, forged and 100 or 74, qd[2],
            function() return AP.HasBitMask(AP:GetAutoSwapSummary().sellMask or 0, qd[1]) end,
            function() AP:SetAutoSellQualBit(qd[1]) end, tip, true)
    end

    local asSrcLbl = skin.MakeText(leftCard, "B", 11, "GameFontNormalSmall")
    asSrcLbl:SetPoint("TOPLEFT", 10, -274)
    asSrcLbl:SetText("|cffb0a080Откуда брать вещи|r")
    addCheck(10, -290, 148, "Надетый хлам",
        function() return AP.HasBitMask(AP:GetAutoSwapSummary().srcMask or 0, 1) end,
        function() AP:SetAutoSellSrcBit(1) end, "На персонаже продаются только серые вещи при полном проходе.", true)
    addCheck(166, -290, 150, "Из сумок",
        function() return AP.HasBitMask(AP:GetAutoSwapSummary().srcMask or 0, 2) end,
        function() AP:SetAutoSellSrcBit(2) end, "Продажа хлама и разбор вещей по выбранным фильтрам.", true)

    SyncTab.MakeDivider(leftCard, -311)

    addCheck(10, -314, 122, "Автонадевание",
        function() return AP:GetSetting("ibAutoEquip") == true end,
        function() AP:SetItemBankAutoEquip(not (AP:GetSetting("ibAutoEquip") == true)) end,
        "Надевает непоглощенные вещи из Банка вещей и сумок (если слоты свободны или уже освоены), с паузой 15 сек после ручной замены.")
    addCheck(134, -314, 68, "В бою",
        function() return AP:GetSetting("ibEquipInCombat") == true end,
        function() AP:SetSetting("ibEquipInCombat", not (AP:GetSetting("ibEquipInCombat") == true)) end,
        "Меняет вещи из Банка вещей и сумок прямо во время боя по мере поглощения. Если ВЫКЛ - ждет выхода из боя и сразу переодевает.")
    addCheck(204, -314, 114, "Фильтр слотов",
        function() return AP:GetSetting("ibUseAAMask") == true end,
        function()
            AP:SetSetting("ibUseAAMask", not (AP:GetSetting("ibUseAAMask") == true))
            if AP:GetSetting("ibAutoEquip") == true then AP:ScheduleItemBankAutoEquip(0.15) end
        end,
        "ВЫКЛ (по умолчанию): автонадевание проверяет все слоты экипировки. ВКЛ: только отмеченные выше слоты.")

    local ibOrderBtn = skin.MakeBtn(leftCard, 198, 19, "Порядок: Лучш. -> Худш.", "dark")
    ibOrderBtn:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 10, -336)
    ibOrderBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibOrderBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then AP:SetItemBankEquipOrder("sync") else AP:CycleItemBankEquipOrder() end
        AP.After(0.08, function() box.RefreshData() end, "ap_ib_ord_ref")
    end)
    ibOrderBtn:SetScript("OnEnter", function(self)
        local _, mode, _, longLbl = AP:GetItemBankEquipOrder()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Порядок автонадевания (Банк вещей + сумки)")
        GameTooltip:AddLine("Сейчас: " .. tostring(longLbl or "?"), 1, 0.85, 0.2, true)
        GameTooltip:AddLine("ЛКМ: переключить «От лучшего к худшему» / «От худшего к лучшему».", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("ПКМ: вернуть синхронизацию со стоковым автопоглощением (" .. (mode == "sync" and "активно" or "выкл.") .. ").", 0.4, 1.0, 0.4, true)
        GameTooltip:Show()
    end)
    ibOrderBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    addCheck(214, -336, 108, "Из сумок",
        function() return AP:GetSetting("ibEquipFromBags") ~= false end,
        function()
            AP:SetSetting("ibEquipFromBags", not (AP:GetSetting("ibEquipFromBags") ~= false))
            if AP:GetSetting("ibAutoEquip") == true then AP:ScheduleItemBankAutoEquip(0.12) end
        end,
        "ВКЛ (по умолчанию): автонадевание также мгновенно надевает подходящие вещи прямо из сумок (включая сразу после выхода из боя) с учетом выбранного порядка.")
    addCheck(10, -360, 132, "Автосклад",
        function() return AP:GetSetting("ibAutoPut") == true end,
        function() AP:SetItemBankAutoPut(not (AP:GetSetting("ibAutoPut") == true)) end,
        "Автоматически переносит непоглощенные вещи и поглощенные нераспыляемые сеты в Банк вещей, оставляя поглощенную экипировку под ковку.")

    local ibPutModeBtn = skin.MakeBtn(leftCard, 170, 19, "Режим: Неосвоенные", "dark")
    ibPutModeBtn:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 146, -360)
    ibPutModeBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibPutModeBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then SyncTab.RunAutoPutWithReport() else AP:CycleItemBankPutMode() end
        AP.After(0.15, function() box.RefreshData() end, "ap_ib_put_ref")
    end)
    ibPutModeBtn:SetScript("OnEnter", function(self)
        local ps = AP:GetItemBankPutSummary(true)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Режим автосклада в Банк вещей")
        GameTooltip:AddLine("ЛКМ: сменить режим (" .. tostring(ps.modeLabel or "?") .. ").", 1, 0.85, 0.2, true)
        GameTooltip:AddLine(tostring(ps.modeDesc or ""), 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine(string.format("Готово к переносу: %d | Оставлено под ковку/торговца: %d", ps.eligibleCount or 0, ps.keptUpgrade or 0), 0.7, 0.85, 1.0, true)
        GameTooltip:AddLine("ПКМ: положить 1 подходящую вещь прямо сейчас.", 0.4, 1.0, 0.4, true)
        GameTooltip:Show()
    end)
    ibPutModeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local sweepNowBtn = skin.MakeBtn(leftCard, 150, 24, "Разобрать и продать", "green")
    sweepNowBtn:SetPoint("BOTTOMLEFT", leftCard, "BOTTOMLEFT", 10, 10)
    sweepNowBtn:SetScript("OnClick", function() AP:PromptSweepAbsorbed() end)

    local unlockBtn = skin.MakeBtn(leftCard, 148, 24, "Разблокировать", "dark")
    unlockBtn:SetPoint("BOTTOMRIGHT", leftCard, "BOTTOMRIGHT", -10, 10)
    unlockBtn:SetScript("OnClick", function()
        if AP:GetAutoSwapSummary().unlocked then AP:RequestFilterSync() else AP:PromptUnlockAutoSell() end
    end)

    return {
        updaters = updaters,
        ibOrderBtn = ibOrderBtn,
        ibPutModeBtn = ibPutModeBtn,
        sweepNowBtn = sweepNowBtn,
        unlockBtn = unlockBtn,
    }
end

function SyncTab.BuildRightStorage(skin, box, rightCard)
    local rHdr1 = skin.MakeText(rightCard, "H", 13.5, "GameFontNormal")
    rHdr1:SetPoint("TOPLEFT", 10, -8)
    rHdr1:SetText("|cffffd200Хранилища, Расщепление и Ключи M+|r")

    local statusTxt = skin.MakeText(rightCard, "R", 11.5)
    if statusTxt.SetSpacing then statusTxt:SetSpacing(2) end
    statusTxt:SetPoint("TOPLEFT", 10, -28)
    statusTxt:SetSize(348, 102)
    statusTxt:SetJustifyH("LEFT")
    statusTxt:SetJustifyV("TOP")

    local openIbBtn = skin.MakeBtn(rightCard, 84, 22, "Банк вещей", "dark")
    openIbBtn:SetPoint("TOPLEFT", 10, -134)
    openIbBtn:SetScript("OnClick", function() AP:OpenItemBank() end)

    local ibEquipNowBtn = skin.MakeBtn(rightCard, 100, 22, "Надеть / Склад", "dark")
    ibEquipNowBtn:SetPoint("LEFT", openIbBtn, "RIGHT", 3, 0)
    ibEquipNowBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibEquipNowBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            SyncTab.RunAutoPutWithReport()
        else
            local ok, reason, cand = AP:RunItemBankAutoEquip(true)
            if ok and cand then
                AP.Print("Надето из Банка вещей: " .. tostring(cand.link or cand.name or cand.entry))
            else
                AP.Print("Автонадевание: " .. tostring(reason or "нет подходящих вещей"))
            end
        end
        AP.After(0.25, function() box.RefreshData() end, "ap_ib_now_ref")
    end)
    ibEquipNowBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Банк вещей: Надеть или Сложить")
        GameTooltip:AddLine("ЛКМ: надеть 1 подходящую вещь в свободный или уже освоенный слот.", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("ПКМ: положить 1 подходящую вещь из сумки в Банк вещей.", 0.4, 1.0, 0.4, true)
        GameTooltip:Show()
    end)
    ibEquipNowBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local depRbBtn = skin.MakeBtn(rightCard, 78, 22, "Ресурсы", "green")
    depRbBtn:SetPoint("LEFT", ibEquipNowBtn, "RIGHT", 3, 0)
    depRbBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    depRbBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then AP:OpenResourceBank() else AP:DepositAllResources(0) end
    end)
    depRbBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Банк ресурсов")
        GameTooltip:AddLine("ЛКМ: сдать все подходящие ресурсы из сумок в Банк ресурсов (ПКМ: открыть окно).", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    depRbBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local vaultBtn = skin.MakeBtn(rightCard, 77, 22, "Ключи M+", "dark")
    vaultBtn:SetPoint("LEFT", depRbBtn, "RIGHT", 3, 0)
    vaultBtn:SetScript("OnClick", function() AP:RequestMPlusVault() end)

    local dspAlertBtn = skin.MakeBtn(rightCard, 168, 22, "Осколки: ?", "dark")
    dspAlertBtn:SetPoint("TOPLEFT", 10, -162)
    dspAlertBtn:SetScript("OnClick", function()
        AP:ToggleDisperseAlert()
        AP.After(0.15, function() box.RefreshData() end, "ap_dsp_pref_ref")
    end)

    local ibSplitBtn = skin.MakeBtn(rightCard, 177, 22, "Разбор дублей", "dark")
    ibSplitBtn:SetPoint("LEFT", dspAlertBtn, "RIGHT", 3, 0)
    ibSplitBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibSplitBtn:SetScript("OnClick", function(_, mBtn)
        if SS.ibSplit and SS.ibSplit.running and type(AP.StopItemBankSplit) == "function" then
            AP:StopItemBankSplit("user")
        elseif mBtn == "RightButton" and type(AP.PrintItemBankSplitPlan) == "function" then
            AP:PrintItemBankSplitPlan(true, 25, false)
        elseif type(AP.PromptItemBankSplit) == "function" then
            AP:PromptItemBankSplit(true)
        end
        AP.After(0.20, function() box.RefreshData() end, "ap_ib_split_ref")
    end)
    ibSplitBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Расщепление освоенных дубликатов")
        GameTooltip:AddLine("ЛКМ: расщепить полностью освоенные копии из Банка вещей (сохраняет 1 копию под ковку и черный список).", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("ПКМ: вывести список вещей к разбору в чат.", 0.4, 1.0, 0.4, true)
        if type(AP.GetItemBankSplitPlan) == "function" then
            local sp = AP:GetItemBankSplitPlan(true)
            if sp.available then
                GameTooltip:AddLine(string.format("К расщеплению: %d шт. (%d групп) | Оставлено под ковку: %d",
                    sp.totalCount or 0, sp.groupCount or 0, sp.keptForge or 0), 0.7, 0.85, 1.0, true)
            else
                GameTooltip:AddLine(tostring(sp.reason or "Недоступно"), 1, 0.5, 0.5, true)
            end
        end
        GameTooltip:Show()
    end)
    ibSplitBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local wbSyncBtn = skin.MakeBtn(rightCard, 72, 18, "Обновить", "dark")
    wbSyncBtn:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -10, -192)
    wbSyncBtn:SetScript("OnClick", function()
        AP:RequestWorldBossCD(true)
        AP.After(0.38, function()
            AP:RequestWhereItemsSync()
        end, "ap_wb_wh_sync")
        AP.After(0.75, function() box.RefreshData() end, "ap_wb_ref")
    end)
    wbSyncBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Обновить таймеры и хранилища")
        GameTooltip:AddLine("Принудительно запрашивает с сервера актуальные КД мировых боссов и синхронизацию хранилищ.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    wbSyncBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local rDiv = SyncTab.MakeDivider(rightCard, -189)

    local wbHdr = skin.MakeText(rightCard, "H", 13, "GameFontNormal")
    wbHdr:SetPoint("TOPLEFT", 10, -194)
    wbHdr:SetPoint("RIGHT", wbSyncBtn, "LEFT", -6, 0)
    wbHdr:SetJustifyH("LEFT")
    if wbHdr.SetWordWrap then wbHdr:SetWordWrap(false) end
    wbHdr:SetText("|cffffd200Мировые боссы|r")

    local wbListBox = CreateFrame("Frame", nil, rightCard)
    wbListBox:SetPoint("TOPLEFT", 10, -214)
    wbListBox:SetSize(348, 204)
    skin.StyleBox(wbListBox, 0.34, false)
    wbListBox:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

    return {
        rightTopWidgets = { rHdr1, statusTxt, openIbBtn, ibEquipNowBtn, depRbBtn, vaultBtn, dspAlertBtn, ibSplitBtn },
        statusTxt = statusTxt,
        ibEquipNowBtn = ibEquipNowBtn,
        vaultBtn = vaultBtn,
        dspAlertBtn = dspAlertBtn,
        ibSplitBtn = ibSplitBtn,
        wbSyncBtn = wbSyncBtn,
        rDiv = rDiv,
        wbHdr = wbHdr,
        wbListBox = wbListBox,
    }
end

function SyncTab.BuildWorldBossList(skin, box, wbListBox, wbHdr)
    box.wbRows = {}
    local WB_VIS, WB_H = 6, 32

    local function renderWBRows()
        local off = (wbListBox.sf and wbListBox.sf.offset) or 0
        local list = box.wbData or {}
        for i = 1, WB_VIS do
            local r = box.wbRows[i]
            local b = list[off + i]
            if not b then
                r._boss = nil
                r:Hide()
            else
                r._boss = b
                r:Show()
                if r.por then
                    AP:SetWorldBossPortrait(r.por, b.entry, b.icon)
                    if r.por.SetDesaturated then r.por:SetDesaturated(not b.ready) end
                end
                if r.porFrame and r.porFrame.SetBackdropBorderColor then
                    if b.ready then
                        r.porFrame:SetBackdropBorderColor(0.72, 0.58, 0.26, 0.55)
                    else
                        r.porFrame:SetBackdropBorderColor(0.36, 0.36, 0.40, 0.32)
                    end
                end
                local nPrefix = b.idx and ("|cff94a3b8" .. tostring(b.idx) .. ".|r ") or ""
                if b.ready then
                    r.nm:SetText(nPrefix .. "|cffffdf85" .. tostring(b.name or "?") .. "|r")
                    r.cd:SetText("|cff40ff40Готов|r")
                else
                    r.nm:SetText(nPrefix .. "|cff94a3b8" .. tostring(b.name or "?") .. "|r")
                    r.cd:SetText("|cffff9040" .. tostring(b.remText or "") .. "|r")
                end
            end
        end
    end
    box.RenderWBRows = renderWBRows

    local sf = skin.AttachScroll(wbListBox, WB_VIS * WB_H, WB_H, WB_VIS, renderWBRows)
    wbListBox.sf = sf
    sf:SetPoint("TOPLEFT", wbListBox, "TOPLEFT", 4, -4)
    sf:SetPoint("BOTTOMRIGHT", wbListBox, "BOTTOMRIGHT", -4, 4)
    if wbListBox.EnableMouseWheel then
        wbListBox:EnableMouseWheel(true)
        wbListBox:SetScript("OnMouseWheel", function(_, d) if sf._OnWheel then sf:_OnWheel(d) end end)
    end

    for i = 1, WB_VIS do
        local r = CreateFrame("Button", nil, sf)
        r:SetHeight(WB_H - 2)
        r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * WB_H)
        r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", -16, -(i - 1) * WB_H)
        skin.StyleScrollRow(r, i % 2 == 1)

        local pf = CreateFrame("Frame", nil, r)
        pf:SetSize(52, 26)
        pf:SetPoint("LEFT", r, "LEFT", 4, 0)
        pf:SetBackdrop(skin.BD_SOLID_1)
        pf:SetBackdropColor(0.04, 0.045, 0.06, 0.90)
        pf:SetBackdropBorderColor(0.68, 0.56, 0.28, 0.45)
        r.porFrame = pf

        r.por = pf:CreateTexture(nil, "ARTWORK")
        r.por:SetPoint("TOPLEFT", pf, "TOPLEFT", 1, -1)
        r.por:SetPoint("BOTTOMRIGHT", pf, "BOTTOMRIGHT", -1, 1)

        r.cd = skin.MakeText(r, "B", 11.5)
        r.cd:SetPoint("RIGHT", r, "RIGHT", -6, 0)
        r.cd:SetSize(66, 16)
        r.cd:SetJustifyH("RIGHT")

        r.nm = skin.MakeText(r, "R", 11.5)
        r.nm:SetPoint("LEFT", pf, "RIGHT", 7, 0)
        r.nm:SetPoint("RIGHT", r.cd, "LEFT", -6, 0)
        r.nm:SetHeight(18)
        r.nm:SetJustifyH("LEFT")
        if r.nm.SetWordWrap then r.nm:SetWordWrap(false) end

        r:SetScript("OnEnter", function(self)
            local b = self._boss
            if not b then return end
            skin.AnchorSideTooltip(GameTooltip, self, _G.AttuneParserFrame)
            local idxTag = b.idx and (" |cff94a3b8(#" .. b.idx .. ")|r") or ""
            GameTooltip:SetText("|cffffd200" .. tostring(b.name or "?") .. "|r" .. idxTag)
            if b.ready then
                GameTooltip:AddLine("Статус: |cff40ff40Готов к вызову|r", 1, 1, 1)
            else
                GameTooltip:AddLine("Откат: |cffff9040" .. tostring(b.remText or "?") .. "|r (8 ч. на весь аккаунт)", 1, 1, 1)
            end
            if b.desc and b.desc ~= "" then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine(b.desc, 0.86, 0.88, 0.92, true)
            end
            GameTooltip:AddLine(" ")
            local hasWt = (rawget(_G, "WaveTrial") ~= nil) or (rawget(_G, "PrimeWaves") ~= nil)
            GameTooltip:AddLine(hasWt and "|cff94a3b8ЛКМ: открыть «Испытание волн» (Мировые боссы)|r" or "|cff94a3b8ЛКМ: обновить таймеры с сервера|r", 1, 1, 1)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        r:SetScript("OnClick", function(self)
            local b = self._boss
            local wt = rawget(_G, "WaveTrial")
            if wt and type(wt.Open) == "function" then
                pcall(wt.Open, 2)
                if b and b.idx and wt.UI and type(wt.UI.SelectBoss) == "function" then
                    pcall(wt.UI.SelectBoss, b.idx)
                end
            elseif wt and type(wt.Toggle) == "function" then
                pcall(wt.Toggle)
            elseif rawget(_G, "PrimeWaves") and type(_G.PrimeWaves.Open) == "function" then
                pcall(_G.PrimeWaves.Open, 3)
            else
                AP:RequestWorldBossCD(true)
            end
        end)

        r:Hide()
        box.wbRows[i] = r
    end

    local elapsedCD = 0
    local refreshWBBosses
    local function TickCooldowns(_, elapsed)
        elapsedCD = elapsedCD + elapsed
        if elapsedCD >= 1 then refreshWBBosses() end
    end
    refreshWBBosses = function()
        box.wbData = AP:GetWorldBossList({ includeAll = true })
        local rdyCnt, totCnt = 0, 0
        local hasActiveCD = false
        for _, b in ipairs(box.wbData) do
            if not b.ready then hasActiveCD = true end
            if not b.isMarathon then
                totCnt = totCnt + 1
                if b.ready then rdyCnt = rdyCnt + 1 end
            end
        end
        if totCnt > 0 then
            local col = (rdyCnt == totCnt) and "|cff40ff40" or "|cffffd200"
            wbHdr:SetText(string.format("|cffffd200Мировые боссы|r %s(готовы: %d/%d)|r", col, rdyCnt, totCnt))
        else
            wbHdr:SetText("|cffffd200Мировые боссы|r")
        end
        wbListBox.sf:SetTotal(#box.wbData, true)
        elapsedCD = 0
        wbListBox:SetScript("OnUpdate", hasActiveCD and TickCooldowns or nil)
    end
    return refreshWBBosses
end

function SyncTab.RelayoutColumns(box, ui)
    local autoOn = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkSrvAuto")
    local banksOn = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkSrvBanks")
    local bossOn = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkSrvBosses")
    local rightHasAny = banksOn or bossOn
    local leftCard, rightCard = ui.leftCard, ui.rightCard

    if autoOn then
        leftCard:Show()
        leftCard:ClearAllPoints()
        leftCard:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
        leftCard:SetSize(rightHasAny and 368 or 744, 428)
    else
        leftCard:Hide()
    end

    if rightHasAny then
        rightCard:Show()
        rightCard:ClearAllPoints()
        if autoOn then
            rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 8, 0)
            rightCard:SetSize(368, 428)
        else
            rightCard:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
            rightCard:SetSize(744, 428)
        end
        for _, w in ipairs(ui.right.rightTopWidgets) do
            if banksOn then w:Show() else w:Hide() end
        end
        if bossOn then
            ui.right.wbHdr:Show()
            ui.right.wbListBox:Show()
            ui.right.wbSyncBtn:Show()
            ui.right.wbHdr:ClearAllPoints()
            ui.right.wbListBox:ClearAllPoints()
            ui.right.wbSyncBtn:ClearAllPoints()
            if banksOn then
                ui.right.rDiv:Show()
                ui.right.wbSyncBtn:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -10, -192)
                ui.right.wbHdr:SetPoint("TOPLEFT", 10, -194)
                ui.right.wbHdr:SetPoint("RIGHT", ui.right.wbSyncBtn, "LEFT", -6, 0)
                ui.right.wbListBox:SetPoint("TOPLEFT", 10, -214)
                ui.right.wbListBox:SetPoint("BOTTOMRIGHT", rightCard, "BOTTOMRIGHT", -10, 10)
            else
                ui.right.rDiv:Hide()
                ui.right.wbSyncBtn:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -10, -8)
                ui.right.wbHdr:SetPoint("TOPLEFT", 10, -10)
                ui.right.wbHdr:SetPoint("RIGHT", ui.right.wbSyncBtn, "LEFT", -6, 0)
                ui.right.wbListBox:SetPoint("TOPLEFT", 10, -30)
                ui.right.wbListBox:SetPoint("BOTTOMRIGHT", rightCard, "BOTTOMRIGHT", -10, 10)
            end
        else
            ui.right.rDiv:Hide()
            ui.right.wbHdr:Hide()
            ui.right.wbListBox:Hide()
            ui.right.wbSyncBtn:Hide()
        end
        ui.right.statusTxt:SetSize(autoOn and 348 or 724, 102)
    else
        rightCard:Hide()
    end

    if not autoOn and not rightHasAny then
        ui.srvEmptyTxt:Show()
    else
        ui.srvEmptyTxt:Hide()
    end
end

function AP.FormatKeySlot(mk, short)
    local label
    if (mk.level or 0) > 0 then
        local name = not short and mk.dungeon and mk.dungeon ~= "" and (" " .. mk.dungeon) or ""
        label = string.format("ключ |cff38bdf8+%d|r%s", mk.level, name)
    elseif (mk.choice or 0) > 0 then
        label = string.format("выбор подземелья +%d", mk.choice)
    else
        return nil
    end
    return label .. (mk.where == 2 and " (банк)" or mk.where == 3 and " (почта)" or "")
end

function SyncTab.FormatVaultAndKeyText(vt, mk)
    local vtStr = "|cff94a3b8нет данных|r"
    if vt.quick == 1 then
        vtStr = "|cff40ff40Награда ждет выбора!|r"
    elseif vt.quick == 2 then
        vtStr = "|cff94a3b8Получена на этой неделе|r"
    elseif vt.loaded then
        vtStr = string.format("Лучший: |cff38bdf8+%d|r (ilvl %d)", vt.curBest or 0, vt.curIlvl or 0)
    end
    if mk.loaded then
        local kParts = { AP.FormatKeySlot(mk) }
        if not kParts[1] and (mk.best or 0) > 0 then
            kParts[1] = string.format("лучший |cff38bdf8+%d|r", mk.best)
        end
        if mk.chest then
            kParts[#kParts + 1] = "|cff40ff40Сундук за забег!|r"
        end
        if #kParts > 0 then
            vtStr = ((vt.loaded or vt.quick == 1 or vt.quick == 2) and (vtStr .. " | ") or "") .. table.concat(kParts, " | ")
        end
    end
    return vtStr
end

function SyncTab.RefreshData(skin, box, ui)
    if box.RelayoutColumns then box.RelayoutColumns() end
    local as = AP:GetAutoSwapSummary()
    local L, R = ui.left, ui.right
    for _, u in ipairs(L.updaters) do
        u.fn(not u.isSell or as.unlocked)
    end
    skin.PaintBtn(L.sweepNowBtn, as.unlocked and "green" or "gray")
    L.unlockBtn.label:SetText(as.unlocked and "Обновить фильтры" or "Разблокировать")
    skin.PaintBtn(L.unlockBtn, "dark")

    local st = AP:GetForgeMaterialStock()
    local dsp = AP:GetDisperseSummary()
    local vt = AP:GetMPlusVaultSummary()
    local mk = (type(AP.GetMKeySummary) == "function") and AP:GetMKeySummary() or { loaded = false }
    local ibSum = AP:GetItemBankEquipSummary(true)
    local ibPutSum = AP:GetItemBankPutSummary(true)
    skin.PaintBtn(R.ibEquipNowBtn, ((ibSum.eligibleCount or 0) > 0 or (ibPutSum.eligibleCount or 0) > 0) and "green" or "dark")
    if L.ibOrderBtn and L.ibOrderBtn.label then
        L.ibOrderBtn.label:SetText("Порядок: " .. tostring(ibSum.orderShort or "Лучш. -> Худш."))
        skin.PaintBtn(L.ibOrderBtn, ibSum.on and "green" or "dark")
    end
    L.ibPutModeBtn.label:SetText("Режим: " .. tostring(ibPutSum.modeLabel or "Неосвоенные"))
    skin.PaintBtn(L.ibPutModeBtn, ibPutSum.on and "green" or "dark")

    local shardStr = (dsp.activeShards > 0)
        and string.format("|cff40ff40%d рядом|r (Ф:%d / О:%d / С:%d)", dsp.activeShards, dsp.violetShards, dsp.orangeShards, dsp.radiantShards)
        or "|cff94a3b80|r"
    local ibAutoStr = ibSum.on
        and ((ibSum.graceRemain or 0) > 0 and string.format("|cffffd200пауза %dс|r", ibSum.graceRemain) or "|cff40ff40ВКЛ|r")
        or "|cff94a3b8ВЫКЛ|r"
    local ibPutStr = ibPutSum.on
        and ((ibPutSum.pauseRemain or 0) > 0 and string.format("|cffffd200пауза %dс|r", ibPutSum.pauseRemain) or "|cff40ff40ВКЛ|r")
        or "|cff94a3b8ВЫКЛ|r"
    local pibRef = rawget(_G, "PRIME_ItemBank")
    local ibCap = (type(pibRef) == "table" and tonumber(pibRef.cap) and tonumber(pibRef.cap) > 0 and tonumber(pibRef.cap)) or SS.ib.cap or 0

    R.statusTxt:SetText(string.format(
        "Банк вещей: |cffffffff%s / %d|r | Автонадевание: %s (%d) | Склад: %s (%d)\nБанк ресурсов: |cffffffff%d / %d|r | Пыль: %d Мерц. / %d Пыл. / %d Астр.\nРасщепление: навык |cff38bdf8%d / %d|r (ранг %d) | Осколки: %s\nДобыто за сессию: +%d пыли (+%d навык)\nСундук и ключ M+: %s",
        SS.bankIncomplete() and "?" or tostring(ibSum.itemCount or 0), ibCap, ibAutoStr, ibSum.eligibleCount or 0, ibPutStr, ibPutSum.eligibleCount or 0,
        st.rbUsed or 0, st.rbMax or 0, st.rbDustEpic or 0, st.rbDustLeg or 0, st.rbDustTit or 0,
        dsp.skill or 0, dsp.maxSkill or 0, dsp.rank or 0, shardStr,
        dsp.sessionDust or 0, dsp.sessionGained or 0,
        SyncTab.FormatVaultAndKeyText(vt, mk)
    ))

    skin.PaintBtn(R.vaultBtn, (vt.quick == 1 or mk.chest) and "green" or "dark")
    skin.PaintBtn(R.dspAlertBtn, dsp.alertOn and "green" or "dark")
    R.dspAlertBtn.label:SetText("Осколки: " .. (dsp.alertOn and "ВКЛ" or "ВЫКЛ"))
    if SS.ibSplit and SS.ibSplit.running then
        skin.PaintBtn(R.ibSplitBtn, "red")
        R.ibSplitBtn.label:SetText("Стоп разбор")
    elseif SS.ibSplit and SS.ibSplit.inFlightKind then
        skin.PaintBtn(R.ibSplitBtn, "dark")
        R.ibSplitBtn.label:SetText("Ждём итог")
    else
        local sp = (type(AP.GetItemBankSplitPlan) == "function") and AP:GetItemBankSplitPlan(true) or nil
        local sc = (sp and sp.totalCount) or 0
        skin.PaintBtn(R.ibSplitBtn, sc > 0 and "green" or "dark")
        R.ibSplitBtn.label:SetText("Разбор (" .. sc .. ")")
    end

    ui.refreshWBBosses()
end

function AP.BuildServerSyncTab(parent)
    local skin = AP.Skin
    local box = CreateFrame("Frame", nil, parent)
    box:SetAllPoints(parent)

    local leftCard = CreateFrame("Frame", nil, box)
    leftCard:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    leftCard:SetSize(368, 428)
    skin.StyleBox(leftCard, 0.46, false)
    leftCard:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

    local rightCard = CreateFrame("Frame", nil, box)
    rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 8, 0)
    rightCard:SetSize(368, 428)
    skin.StyleBox(rightCard, 0.46, false)
    rightCard:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

    local srvEmptyTxt = skin.MakeText(box, "R", 12)
    if srvEmptyTxt.SetSpacing then srvEmptyTxt:SetSpacing(3) end
    srvEmptyTxt:SetPoint("CENTER", box, "CENTER", 0, 10)
    srvEmptyTxt:SetText("|cff94a3b8Все блоки вкладки «События и Боссы» скрыты.\nВключить их можно в Настройках или командой /ap blocks.|r")
    srvEmptyTxt:Hide()

    local ui = {
        leftCard = leftCard,
        rightCard = rightCard,
        srvEmptyTxt = srvEmptyTxt,
        left = SyncTab.BuildLeftCard(skin, box, leftCard),
        right = SyncTab.BuildRightStorage(skin, box, rightCard),
    }
    ui.refreshWBBosses = SyncTab.BuildWorldBossList(skin, box, ui.right.wbListBox, ui.right.wbHdr)

    function box.RelayoutColumns()
        SyncTab.RelayoutColumns(box, ui)
    end
    function box.RefreshData()
        SyncTab.RefreshData(skin, box, ui)
    end

    box:SetScript("OnShow", function()
        if box.RefreshData then box.RefreshData() end
    end)
    return box
end
end

AP.ModuleLoaded("ServerSync", 2)
