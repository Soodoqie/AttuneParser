-- AttuneParser_ItemBank.lua - Автонадевание (ACMSG_IB_EQUIP), автоскладирование (ACMSG_IB_PUT) и разбор дублей ItemBank
local AP = rawget(_G, "AttuneParser")
if not AP or not AP.ModuleLoaded or not AP.serverSync or not AP.serverSync.bankIncomplete then return end

local SS = AP.serverSync

-- The three actions keep independent deadlines and share one wake-up.
local itemDriver = CreateFrame("Frame")
itemDriver:Hide()

local function WakeItemDriver()
    itemDriver.remaining = 0
    itemDriver:Show()
end

local function ScheduleItemAction(state, targetAt, earliest)
    if state.pending then targetAt = math.min(state.scheduledAt, targetAt) end
    if earliest then targetAt = math.max(earliest, targetAt) end
    if state.pending and state.scheduledAt == targetAt then return end
    state.scheduledAt, state.pending = targetAt, true
    WakeItemDriver()
end

local function DispatchItemAction(state, now, run)
    if not state.pending or now < state.scheduledAt then return end
    state.pending = false
    run(AP, false)
end

itemDriver:SetScript("OnUpdate", function(self, elapsed)
    local equip, put, split = SS.ibEq, SS.ibPut, SS.ibSplit
    if not equip.pending and not put.pending and not split.pending then
        self:Hide()
        return
    end
    self.remaining = self.remaining - elapsed
    if self.remaining > 0 then return end

    local now = GetTime()
    DispatchItemAction(equip, now, AP.RunItemBankAutoEquip)
    DispatchItemAction(put, now, AP.RunItemBankAutoPut)
    DispatchItemAction(split, now, AP.RunItemBankSplitStep)

    local nextAt = math.min(equip.pending and equip.scheduledAt or math.huge,
        put.pending and put.scheduledAt or math.huge,
        split.pending and split.scheduledAt or math.huge)
    if nextAt == math.huge then
        self:Hide()
    else
        self.remaining = nextAt - now
    end
end)

local HasBit = AP._ServerSyncHasBit
local SendAddonWhisp = AP._SendServerWhisp
local math_floor, math_max, math_min = math.floor, math.max, math.min
local tonumber, tostring, pairs, ipairs = tonumber, tostring, pairs, ipairs

---------------------------------------------------------------------------
-- 3b. Auto-Equip from ItemBank (ACMSG_IB_EQUIP)
---------------------------------------------------------------------------
do
    local ibEq = SS.ibEq
    local SLOT_FALLBACK = {
        HeadSlot = 1, NeckSlot = 2, ShoulderSlot = 3, BackSlot = 15, ChestSlot = 5,
        WristSlot = 9, HandsSlot = 10, WaistSlot = 6, LegsSlot = 7, FeetSlot = 8,
        Finger0Slot = 11, Finger1Slot = 12, Trinket0Slot = 13, Trinket1Slot = 14,
        MainHandSlot = 16, SecondaryHandSlot = 17, RangedSlot = 18,
    }
    local IB_SLOT_DEFS = {
        { inv = "HeadSlot",          grp = 1,  loc = { INVTYPE_HEAD = true } },
        { inv = "NeckSlot",          grp = 2,  loc = { INVTYPE_NECK = true } },
        { inv = "ShoulderSlot",      grp = 1,  loc = { INVTYPE_SHOULDER = true } },
        { inv = "BackSlot",          grp = 1,  loc = { INVTYPE_CLOAK = true } },
        { inv = "ChestSlot",         grp = 1,  loc = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
        { inv = "WristSlot",         grp = 1,  loc = { INVTYPE_WRIST = true } },
        { inv = "HandsSlot",         grp = 1,  loc = { INVTYPE_HAND = true } },
        { inv = "WaistSlot",         grp = 1,  loc = { INVTYPE_WAIST = true } },
        { inv = "LegsSlot",          grp = 1,  loc = { INVTYPE_LEGS = true } },
        { inv = "FeetSlot",          grp = 1,  loc = { INVTYPE_FEET = true } },
        { inv = "Finger0Slot",       grp = 2,  loc = { INVTYPE_FINGER = true } },
        { inv = "Finger1Slot",       grp = 2,  loc = { INVTYPE_FINGER = true } },
        { inv = "Trinket0Slot",      grp = 2,  loc = { INVTYPE_TRINKET = true } },
        { inv = "Trinket1Slot",      grp = 2,  loc = { INVTYPE_TRINKET = true } },
        { inv = "MainHandSlot",      grp = 4,  loc = { INVTYPE_WEAPON = true, INVTYPE_2HWEAPON = true, INVTYPE_WEAPONMAINHAND = true } },
        { inv = "SecondaryHandSlot", grp = 8,  loc = { INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true, INVTYPE_WEAPON = true } },
        { inv = "RangedSlot",        grp = 16, loc = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true, INVTYPE_THROWN = true, INVTYPE_RELIC = true } },
    }
    for _, d in ipairs(IB_SLOT_DEFS) do
        local sid = (type(GetInventorySlotInfo) == "function") and select(1, GetInventorySlotInfo(d.inv))
        d.id = sid or SLOT_FALLBACK[d.inv]
    end

    local SLOT_ID_BY_INV = {}
    for _, d in ipairs(IB_SLOT_DEFS) do
        SLOT_ID_BY_INV[d.inv] = d.id
    end

    local scanTip
    local function EnsureScanTip()
        if not scanTip and type(CreateFrame) == "function" then
            scanTip = CreateFrame("GameTooltip", "AP_IBAutoScanTip", UIParent, "GameTooltipTemplate")
            if scanTip and scanTip.SetOwner then
                scanTip:SetOwner(UIParent, "ANCHOR_NONE")
            end
        end
        return scanTip
    end

    local IB_SLOT_LOCS = {}
    for _, d in ipairs(IB_SLOT_DEFS) do
        for loc in pairs(d.loc) do IB_SLOT_LOCS[loc] = true end
    end
    SS._ibSlotLocs = IB_SLOT_LOCS

    local function WarmItemCache(link)
        local t = EnsureScanTip()
        if not t or type(t.SetHyperlink) ~= "function" then return end
        t:SetOwner(UIParent, "ANCHOR_NONE")
        if t.ClearLines then t:ClearLines() end
        pcall(t.SetHyperlink, t, link)
        if t.Hide then t:Hide() end
    end
    SS._ibWarmCache = WarmItemCache
    SS._ibEnsureScanTip = EnsureScanTip

    local boeCache = {}
    local canEquipCache = {}
    local bagBindCache = {}
    local recentEquipTier = {}
    local lastCacheCharSig = nil

    local function ScanBindFromTip(t)
        local n = (t.NumLines and t:NumLines()) or 0
        if n > 7 then n = 7 end
        local boeGlobal = rawget(_G, "ITEM_BIND_ON_EQUIP")
        local sbGlobal = rawget(_G, "ITEM_SOULBOUND")
        local bopGlobal = rawget(_G, "ITEM_BIND_ON_PICKUP")
        for i = 2, n do
            local fs = rawget(_G, "AP_IBAutoScanTipTextLeft" .. i)
            local txt = fs and fs.GetText and fs:GetText()
            if txt then
                if (boeGlobal and txt == boeGlobal)
                   or txt == "Становится персональным при надевании"
                   or txt == "Binds when equipped" then
                    return true, n
                end
                if (sbGlobal and txt == sbGlobal)
                   or txt == "Персональный предмет" then
                    return false, n, false
                end
                if (bopGlobal and txt == bopGlobal)
                   or txt == "Становится персональным при получении" then
                    return false, n, true
                end
            end
        end
        return false, n, false
    end

    local function IsTipLineRed(fs)
        if not fs or not fs.GetTextColor then return false end
        if type(fs.IsShown) == "function" and not fs:IsShown() then return false end
        local txt = fs.GetText and fs:GetText()
        if not txt or txt == "" then return false end
        if (txt:find(" со стороны ", 1, true) and txt:find("^Требуется")) or txt:find("^Requires .+ %- ") then
            return false
        end
        local r, g, b = fs:GetTextColor()
        return r and r > 0.8 and (g or 1) < 0.3 and (b or 1) < 0.3
    end

    local function IsEquipProficiencyError(msg)
        if not msg or msg == "" then return false end
        local errProf = rawget(_G, "ERR_PROFICIENCY_NEEDED")
        local errEver = rawget(_G, "ERR_CANT_EQUIP_EVER")
        local errSkill = rawget(_G, "ERR_CANT_EQUIP_SKILL")
        local errTalent = rawget(_G, "ERR_CANT_EQUIP_NEED_TALENT")
        if (errProf and msg == errProf) or (errEver and msg == errEver)
           or (errSkill and msg == errSkill) or (errTalent and msg == errTalent) then
            return true
        end
        local low = (AP.Norm and AP.Norm(msg)) or msg:lower()
        return low:find("обращаться", 1, true) ~= nil
            or low:find("никогда не сможете", 1, true) ~= nil
            or low:find("недостаточно навыка", 1, true) ~= nil
            or low:find("proficiency", 1, true) ~= nil
            or low:find("never use that item", 1, true) ~= nil
            or low:find("skilled enough", 1, true) ~= nil
    end

    -- Unified single-pass tooltip scanner: populates BOTH canEquipCache[eid] and boeCache/bagBindCache in 1 SetBagItem/SetHyperlink!
    local function ScanItemEquipAndBindTip(eid, link, bag, slot, needBoE, tipBudget)
        local canEq = eid and canEquipCache[eid]
        local isBoE = nil
        local bagKey = (bag ~= nil and slot ~= nil) and (bag * 100 + slot) or nil
        if not needBoE then
            isBoE = false
        elseif eid and boeCache[eid] == false then
            isBoE = false
        elseif bagKey and link then
            local bc = bagBindCache[bagKey]
            if bc and bc.link == link then
                isBoE = bc.isBoE
            end
        elseif eid and boeCache[eid] ~= nil then
            isBoE = boeCache[eid]
        end

        if canEq ~= nil and isBoE ~= nil then
            return canEq, isBoE, nil
        end

        local t = EnsureScanTip()
        if not t then
            return (canEq ~= nil) and canEq or true, (isBoE == true), nil
        end
        local hasBagApi = (bag ~= nil and slot ~= nil and type(t.SetBagItem) == "function")
        local hasLinkApi = (link and type(t.SetHyperlink) == "function")
        if not hasBagApi and not hasLinkApi then
            return (canEq ~= nil) and canEq or true, (isBoE == true), nil
        end

        if tipBudget and tipBudget.max and (tipBudget.n or 0) >= tipBudget.max then
            return nil, nil, "budget"
        end
        if tipBudget then
            tipBudget.n = (tipBudget.n or 0) + 1
        end

        t:SetOwner(UIParent, "ANCHOR_NONE")
        if t.ClearLines then t:ClearLines() end
        local ok, usedBag = false, false
        if hasBagApi then
            ok = pcall(t.SetBagItem, t, bag, slot)
            usedBag = ok and ((t.NumLines and t:NumLines()) or 0) >= 2
        end
        if not usedBag and hasLinkApi then
            if t.ClearLines then t:ClearLines() end
            ok = pcall(t.SetHyperlink, t, link)
        end
        if not ok then
            if t.Hide then t:Hide() end
            if canEq == nil then return nil, false, "warm" end
            return canEq, (isBoE == true), nil
        end
        local n = (t.NumLines and t:NumLines()) or 0
        if n < 2 then
            if t.Hide then t:Hide() end
            if canEq == nil then return nil, false, "warm" end
            return canEq, (isBoE == true), nil
        end

        if canEq == nil then
            local res = true
            for i = 2, n do
                if IsTipLineRed(rawget(_G, "AP_IBAutoScanTipTextLeft" .. i))
                   or IsTipLineRed(rawget(_G, "AP_IBAutoScanTipTextRight" .. i)) then
                    res = false
                    break
                end
            end
            canEq = res
            if eid then canEquipCache[eid] = res end
        end

        local isB, _, isBoP = ScanBindFromTip(t)
        if t.Hide then t:Hide() end
        if usedBag then
            if eid and isBoP then boeCache[eid] = false end
            if bagKey and link then bagBindCache[bagKey] = { link = link, isBoE = isB } end
            isBoE = isB
        else
            if eid then boeCache[eid] = isB end
            isBoE = isB
        end
        return canEq, (isBoE == true), nil
    end

    local function CanPlayerEquipTip(eid, link, bag, slot)
        if not link and bag == nil then return true end
        local canEq, _, st = ScanItemEquipAndBindTip(eid, link, bag, slot, false, nil)
        if st == "warm" then return nil, "warm" end
        return canEq
    end

    local function IsItemBoE(link, bag, slot, eid)
        if not link and not bag then return false end
        if eid and boeCache[eid] == false then return false end
        local bagKey = (bag ~= nil and slot ~= nil) and (bag * 100 + slot) or nil
        if bagKey and link then
            local bc = bagBindCache[bagKey]
            if bc and bc.link == link then return bc.isBoE end
        end
        if (not bagKey) and eid and boeCache[eid] ~= nil then
            return boeCache[eid]
        end
        local _, isB = ScanItemEquipAndBindTip(eid, link, bag, slot, true, nil)
        return isB == true
    end
    SS._ibIsBoE = IsItemBoE
    SS._ibCanEquip = CanPlayerEquipTip

    local function CanPlayerDW()
        local cdw = rawget(_G, "CanDualWield")
        if type(cdw) == "function" then
            local ok, res = pcall(cdw)
            if ok then return res and true or false end
        end
        if type(IsSpellKnown) == "function" and (IsSpellKnown(674) or IsSpellKnown(30798) or IsSpellKnown(46917)) then
            return true
        end
        if type(UnitClass) == "function" then
            local _, cls = UnitClass("player")
            if cls == "WARRIOR" or cls == "ROGUE" or cls == "HUNTER" or cls == "DEATHKNIGHT" or cls == "DEMONHUNTER" then
                return true
            end
        end
        local ohId = SLOT_ID_BY_INV.SecondaryHandSlot
        local oh = ohId and type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", ohId)
        if oh and type(GetItemInfo) == "function" then
            local _, _, _, _, _, _, _, _, el = GetItemInfo(oh)
            if el == "INVTYPE_WEAPON" then return true end
        end
        return false
    end

    local function CanPlayerTG()
        if type(IsSpellKnown) == "function" and IsSpellKnown(46917) then
            return true
        end
        if type(IsPlayerSpell) == "function" and IsPlayerSpell(46917) then
            return true
        end
        local ohId = SLOT_ID_BY_INV.SecondaryHandSlot
        local oh = ohId and type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", ohId)
        if oh and type(GetItemInfo) == "function" then
            local _, _, _, _, _, _, _, _, el = GetItemInfo(oh)
            if el == "INVTYPE_2HWEAPON" then return true end
        end
        return false
    end

    local function IsTGTwoHandSubType(st)
        if not st or st == "" then return true end
        return st ~= "Посохи" and st ~= "Staves"
            and st ~= "Древковое" and st ~= "Polearms"
            and st ~= "Удочки" and st ~= "Fishing Poles"
    end
    SS._ibCanDW = CanPlayerDW
    SS._ibCanTG = CanPlayerTG

    local function GetIBItems()
        if SS.bankIncomplete() then return {}, false end
        if SS.ib.fullLoaded then return SS.ib.items, true end
        local pib = rawget(_G, "PRIME_ItemBank")
        if type(pib) == "table" and type(pib.items) == "table" and #pib.items > 0 then
            return pib.items, true
        end
        local pwh = rawget(_G, "PRIME_WhereItems")
        local ibg = (type(pwh) == "table" and type(pwh.ibg) == "table" and next(pwh.ibg) ~= nil) and pwh.ibg or SS.wh.ibg
        if (type(ibg) == "table" and next(ibg) ~= nil) or #SS.ib.items > 0 then
            local merged = {}
            local seen = {}
            for _, it in ipairs(SS.ib.items or {}) do
                if it and it.guid then
                    seen[it.guid] = true
                    merged[#merged + 1] = it
                end
            end
            if type(ibg) == "table" then
                for guid, eid in pairs(ibg) do
                    local g = tonumber(guid)
                    local e = tonumber(eid)
                    if g and e and e > 0 and not seen[g] then
                        seen[g] = true
                        local pibIt = (type(pib) == "table" and type(pib.byGuid) == "table") and pib.byGuid[g] or nil
                        merged[#merged + 1] = {
                            guid = g,
                            entry = e,
                            suffix = (pibIt and tonumber(pibIt.suffix)) or 0,
                            forge = (pibIt and tonumber(pibIt.forge)) or 0,
                            link = (pibIt and pibIt.link) or ("item:" .. e),
                            _unknownSuffix = (pibIt == nil) or nil,
                        }
                    end
                end
            end
            return merged, true
        end
        return SS.ib.items or {}, (SS.wh and SS.wh.loaded == true) or false
    end
    SS._ibGetItems = GetIBItems

    local function IsEquippedSlotReplaceable(curLink, slotId)
        if not curLink then return true end
        local eid = AP.ExtractItemId and AP.ExtractItemId(curLink)
        if not eid then return false end
        local curSfx = AP.ExtractSuffix and AP.ExtractSuffix(curLink) or 0
        local pib = rawget(_G, "PRIME_ItemBank")
        local eqEid = (slotId and AP.forgeEquipEid) and AP.forgeEquipEid[slotId] or nil
        local forgeEquipOk = (eqEid == nil) or (eqEid == eid)
        local curForge = (forgeEquipOk and AP.forgeEquip and AP.forgeEquip[slotId])
            or (SS.ib.worn and SS.ib.worn[slotId])
            or (type(pib) == "table" and type(pib.worn) == "table" and slotId and pib.worn[slotId - 1])
            or 0
        local rec = slotId and recentEquipTier[slotId]
        if rec and rec.eid == eid and GetTime() < (rec.untilAt or 0) and (rec.forge or 0) > curForge then
            curForge = rec.forge
        end
        local fnSrv = rawget(_G, "CustomAttuneItemStatus")
        if type(fnSrv) == "function" then
            local ok, done = pcall(fnSrv, eid, curForge, curSfx)
            if ok then return done == true end
        end
        if type(AP.CanHeroAbsorb) == "function" then
            local usable = AP:CanHeroAbsorb(eid, curLink)
            if not usable then return false end
        end
        if type(AP.GetItemServerStatus) == "function" then
            local st = AP:GetItemServerStatus(eid, curLink)
            if st then
                return (st.isCompleted == true) or ((st.doneTier or -1) >= curForge)
            end
        end
        return false
    end

    local function GetIBCandidateMeta(it, now, plvl, qualMask, boeAllowed, usedKeys, seenWarm, openLocs, tipBudget, allowWarm)
        local guid = tonumber(it and it.guid)
        local eid = tonumber(it and it.entry)
        if not guid or not eid or eid <= 0 then return nil end
        if eid >= 1702000 and eid <= 1702999 then return nil end
        if (ibEq.failUntil[guid] or 0) > now then return nil end

        if it.flags ~= nil then
            if not HasBit(it.flags, 0) or not HasBit(it.flags, 4) then
                return nil, "not_usable"
            end
        end

        local forge = tonumber(it.forge) or 0
        local sfx = tonumber(it.suffix) or 0
        local link = it.link or ("item:" .. eid)
        local fnNoAtt = rawget(_G, "ATC_NoAttune")
        if type(fnNoAtt) == "function" then
            local okNo, isNo = pcall(fnNoAtt, link, eid)
            if okNo and isNo then return nil, "not_usable" end
        end
        local key = eid .. ":" .. sfx
        if usedKeys[key] then return nil, "dup_equipped" end
        if type(AP.IsItemBlacklisted) == "function" and AP:IsItemBlacklisted(eid, forge) then
            return nil, "blacklist"
        end

        -- Fast-path slot/level/quality filter BEFORE server status & tooltip scans when openLocs is active
        local name, fullLink, q, ilvl, minLevel, _, subType, _, equipLoc
        if type(GetItemInfo) == "function" then
            name, fullLink, q, ilvl, minLevel, _, subType, _, equipLoc = GetItemInfo(link)
            if not equipLoc or equipLoc == "" then
                name, fullLink, q, ilvl, minLevel, _, subType, _, equipLoc = GetItemInfo(eid)
            end
        end
        if openLocs then
            if not equipLoc or equipLoc == "" then
                if allowWarm ~= false and seenWarm.n < 3 then
                    seenWarm.n = seenWarm.n + 1
                    WarmItemCache("item:" .. eid)
                end
                return "warm"
            end
            if not openLocs[equipLoc] then return nil, "closed_slot" end
            if (minLevel or 0) > plvl then return nil, "level" end
            q = tonumber(q) or tonumber(it.q) or 0
            if not HasBit(qualMask, q) then return nil, "quality" end
        end

        local fnSrv = rawget(_G, "CustomAttuneItemStatus")
        local srvChecked = false
        if type(fnSrv) == "function" then
            local ok, done, cant, _, attun = pcall(fnSrv, eid, forge, sfx)
            if ok and attun ~= nil then
                srvChecked = true
                if attun == false or cant then
                    return nil, "not_usable"
                end
                if done then
                    return nil, "absorbed"
                end
            end
        end
        if not srvChecked then
            if type(AP.CanHeroAbsorb) == "function" then
                local usable = AP:CanHeroAbsorb(eid, link)
                if not usable then return nil, "not_usable" end
            end
            if type(AP.GetItemServerStatus) == "function" then
                local st = AP:GetItemServerStatus(eid, link)
                if st and (st.isCompleted or (st.doneTier or -1) >= forge) then
                    return nil, "absorbed"
                end
            end
        end

        if not openLocs then
            if not equipLoc or equipLoc == "" then
                if allowWarm ~= false and seenWarm.n < 5 then
                    seenWarm.n = seenWarm.n + 1
                    WarmItemCache("item:" .. eid)
                end
                return "warm"
            end
            if (minLevel or 0) > plvl then return nil, "level" end
            q = tonumber(q) or tonumber(it.q) or 0
            if not HasBit(qualMask, q) then return nil, "quality" end
        end

        local canEq, isBoE, tipSt = ScanItemEquipAndBindTip(eid, fullLink or link, it.bag, it.slot, not boeAllowed, tipBudget)
        if tipSt == "budget" then
            return "budget"
        elseif tipSt == "warm" then
            if allowWarm ~= false and seenWarm.n < 3 then
                seenWarm.n = seenWarm.n + 1
                WarmItemCache(fullLink or link)
            end
            return "warm"
        end
        if not canEq then
            return nil, "not_usable"
        end
        if not boeAllowed and isBoE then return nil, "boe" end

        return {
            guid = guid,
            entry = eid,
            forge = forge,
            suffix = sfx,
            key = key,
            q = q,
            ilvl = tonumber(ilvl) or tonumber(it.ilvl) or 0,
            loc = equipLoc,
            subType = subType,
            name = name or it.name or ("#" .. eid),
            link = fullLink or link,
        }
    end

    local function IsBetterCandidate(a, b, orderWorst)
        if not b then return true end
        if orderWorst then
            if a.q ~= b.q then return a.q < b.q end
            if a.ilvl ~= b.ilvl then return a.ilvl < b.ilvl end
            return a.forge < b.forge
        end
        if a.q ~= b.q then return a.q > b.q end
        if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
        return a.forge > b.forge
    end

    local function IsBagPreferredOverIB(bagCand, ibCand, orderWorst)
        if not bagCand then return false end
        if not ibCand then return true end
        if orderWorst then
            if bagCand.q ~= ibCand.q then return bagCand.q < ibCand.q end
            if bagCand.ilvl ~= ibCand.ilvl then return bagCand.ilvl < ibCand.ilvl end
            if bagCand.forge ~= ibCand.forge then return bagCand.forge < ibCand.forge end
        else
            if bagCand.q ~= ibCand.q then return bagCand.q > ibCand.q end
            if bagCand.ilvl ~= ibCand.ilvl then return bagCand.ilvl > ibCand.ilvl end
            if bagCand.forge ~= ibCand.forge then return bagCand.forge > ibCand.forge end
        end
        -- Equal quality/ilvl/forge: prefer Bag (instant local swap, frees bag space, avoids IB server RTT)
        return true
    end

    function AP:GetItemBankEquipOrder()
        local mode = AP:GetSetting("ibEquipOrder")
        if mode ~= "worst" and mode ~= "best" then
            mode = "sync"
        end
        local as = (type(AP.GetAutoSwapSummary) == "function" and AP:GetAutoSwapSummary()) or {}
        local orderWorst
        if mode == "worst" then
            orderWorst = true
        elseif mode == "best" then
            orderWorst = false
        else
            orderWorst = (as.orderWorst == true)
        end
        local shortLbl, longLbl
        if mode == "worst" then
            shortLbl = "Худш. -> Лучш."
            longLbl = "От худшего к лучшему (сначала ниже качество/ilvl/ковка)"
        elseif mode == "best" then
            shortLbl = "Лучш. -> Худш."
            longLbl = "От лучшего к худшему (сначала выше качество/ilvl/ковка)"
        else
            shortLbl = orderWorst and "Худш.->Лучш. (сток)" or "Лучш.->Худш. (сток)"
            longLbl = "Как в стоковом автопоглощении (" .. (orderWorst and "от худшего к лучшему" or "от лучшего к худшему") .. ")"
        end
        return orderWorst, mode, shortLbl, longLbl
    end

    function AP:SetItemBankEquipOrder(mode)
        if mode ~= "worst" and mode ~= "best" and mode ~= "sync" then
            mode = "sync"
        end
        AP:SetSetting("ibEquipOrder", mode)
        if AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.10)
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_EQUIP_ORDER")
        return AP:GetItemBankEquipOrder()
    end

    function AP:CycleItemBankEquipOrder()
        local curWorst, curMode = AP:GetItemBankEquipOrder()
        local nextMode
        if curMode == "worst" then
            nextMode = "best"
        elseif curMode == "best" then
            nextMode = "worst"
        else
            -- From "sync", flip directly to the opposite order so 1 click always reverses direction
            nextMode = curWorst and "best" or "worst"
        end
        return AP:SetItemBankEquipOrder(nextMode)
    end

    local function PairedSlotSafe(invName, candLoc, replaceableById, canTG, isDirectBag, candSubType)
        if invName == "MainHandSlot" and candLoc == "INVTYPE_2HWEAPON"
           and not (canTG and IsTGTwoHandSubType(candSubType)) then
            local ohId = SLOT_ID_BY_INV.SecondaryHandSlot
            if ohId and type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", ohId) then
                return replaceableById[ohId] == true
            end
            return true
        end
        if isDirectBag then return true end
        local pairInv
        if invName == "Finger1Slot" then
            pairInv = "Finger0Slot"
        elseif invName == "Trinket1Slot" then
            pairInv = "Trinket0Slot"
        elseif invName == "SecondaryHandSlot" and (candLoc == "INVTYPE_WEAPON" or candLoc == "INVTYPE_2HWEAPON") then
            pairInv = "MainHandSlot"
        end
        if not pairInv then return true end
        local curId = SLOT_ID_BY_INV[invName]
        local curLink = curId and type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", curId)
        if not curLink then return true end
        local pairId = SLOT_ID_BY_INV[pairInv]
        return pairId and (replaceableById[pairId] == true)
    end

    local function EvaluateIBPlan(wantFullStats, inCombat)
        local now = GetTime()
        local items, loaded = GetIBItems()
        local as = (type(AP.GetAutoSwapSummary) == "function" and AP:GetAutoSwapSummary()) or {}
        local useAAMask = (AP:GetSetting("ibUseAAMask") == true)
        local groupMask = useAAMask and (tonumber(as.groupMask) or 3) or 31
        local qualMask = tonumber(as.qualMask) or 60
        local orderWorst = AP:GetItemBankEquipOrder()
        local boeAllowed = (as.boeAllowed == true)
        local plvl = (type(UnitLevel) == "function" and UnitLevel("player")) or 80

        local mhLink = SLOT_ID_BY_INV.MainHandSlot and type(GetInventoryItemLink) == "function"
            and GetInventoryItemLink("player", SLOT_ID_BY_INV.MainHandSlot)
        local mh2h, mhSub = false, nil
        if mhLink and type(GetItemInfo) == "function" then
            local _, _, _, _, _, _, sType, _, el = GetItemInfo(mhLink)
            mh2h = (el == "INVTYPE_2HWEAPON")
            mhSub = sType
        end

        local replaceableById = {}
        local usedKeys = {}
        local equippedEntryBySlot = {}
        for _, d in ipairs(IB_SLOT_DEFS) do
            local cur = (d.id and type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", d.id) or nil
            local rep = IsEquippedSlotReplaceable(cur, d.id)
            replaceableById[d.id] = rep
            if cur then
                local ceid = AP.ExtractItemId and AP.ExtractItemId(cur)
                if ceid then
                    equippedEntryBySlot[d.id] = ceid
                    if not rep then
                        local csfx = AP.ExtractSuffix and AP.ExtractSuffix(cur) or 0
                        usedKeys[ceid .. ":" .. csfx] = true
                    end
                end
            end
        end

        local canDW = CanPlayerDW()
        local canTG = CanPlayerTG()
        local blockOH2H = mh2h and (not replaceableById[SLOT_ID_BY_INV.MainHandSlot]) and not (canTG and IsTGTwoHandSubType(mhSub))

        local openLocs = {}
        local hasAnyOpenSlot = false
        for _, d in ipairs(IB_SLOT_DEFS) do
            local grpOk = ((math_floor(groupMask / d.grp) % 2) == 1)
            local handOk = not (d.inv == "SecondaryHandSlot" and blockOH2H)
            if grpOk and handOk and replaceableById[d.id] then
                hasAnyOpenSlot = true
                for loc in pairs(d.loc) do openLocs[loc] = true end
                if d.inv == "SecondaryHandSlot" and canTG then
                    openLocs["INVTYPE_2HWEAPON"] = true
                end
            end
        end

        -- O(17) fast-exit when all enabled slots hold unabsorbed items (zero IB/bag/tooltip scan during combat & looting!)
        if not hasAnyOpenSlot and not wantFullStats then
            return {
                loaded = loaded,
                itemCount = #items,
                eligibleCount = 0,
                needsWarm = false,
                budgetHit = false,
                cand = nil,
                slotDef = nil,
                bestBySlot = {},
                stats = { qual = 0, boe = 0, absorbed = 0, blockedSlot = 0, busySlot = 0 },
                openLocs = openLocs,
                hasAnyOpenSlot = false,
                replaceableById = replaceableById,
                equippedEntryBySlot = equippedEntryBySlot,
                usedKeys = usedKeys,
                groupMask = groupMask,
                qualMask = qualMask,
                orderWorst = orderWorst,
                boeAllowed = boeAllowed,
                mh2h = mh2h,
                canDW = canDW,
                canTG = canTG,
                blockOH2H = blockOH2H,
            }
        end

        local PAIR_INV_MAP = {
            Finger0Slot = "Finger1Slot", Finger1Slot = "Finger0Slot",
            Trinket0Slot = "Trinket1Slot", Trinket1Slot = "Trinket0Slot",
            MainHandSlot = "SecondaryHandSlot", SecondaryHandSlot = "MainHandSlot",
        }
        local function HasPairedEntryConflict(slotDef, candEntry)
            local pInv = slotDef and PAIR_INV_MAP[slotDef.inv]
            if not pInv or not candEntry then return false end
            local pId = SLOT_ID_BY_INV[pInv]
            return pId and equippedEntryBySlot[pId] == candEntry and equippedEntryBySlot[slotDef.id] ~= candEntry
        end

        local cands = {}
        local seenWarm = { n = 0 }
        local tipBudget = (not wantFullStats) and { n = 0, max = inCombat and 6 or 16 } or nil
        local needsWarm, budgetHit = false, false
        local stats = { qual = 0, boe = 0, absorbed = 0, blockedSlot = 0, busySlot = 0 }
        local filterLocs = (not wantFullStats) and openLocs or nil
        local allowWarm = (not inCombat)
        for _, it in ipairs(items) do
            local meta, skipWhy = GetIBCandidateMeta(it, now, plvl, qualMask, boeAllowed, usedKeys, seenWarm, filterLocs, tipBudget, allowWarm)
            if meta == "warm" then
                needsWarm = true
            elseif meta == "budget" then
                budgetHit = true
            elseif type(meta) == "table" then
                cands[#cands + 1] = meta
            elseif skipWhy == "quality" then
                stats.qual = stats.qual + 1
            elseif skipWhy == "boe" then
                stats.boe = stats.boe + 1
            elseif skipWhy == "absorbed" then
                stats.absorbed = stats.absorbed + 1
            end
        end

        local firstCand, firstSlot = nil, nil
        local bestBySlot = {}
        local eligibleCands = {}
        local blockedMaskCands, busyCands = {}, {}
        for _, d in ipairs(IB_SLOT_DEFS) do
            local grpOk = ((math_floor(groupMask / d.grp) % 2) == 1)
            local handOk = not (d.inv == "SecondaryHandSlot" and blockOH2H)
            if grpOk and handOk and replaceableById[d.id] then
                local best = nil
                for _, c in ipairs(cands) do
                    local locOk = d.loc[c.loc] or (d.inv == "SecondaryHandSlot" and canTG and c.loc == "INVTYPE_2HWEAPON" and IsTGTwoHandSubType(c.subType))
                    if locOk
                       and not (d.inv == "SecondaryHandSlot" and c.loc == "INVTYPE_WEAPON" and not canDW)
                       and not HasPairedEntryConflict(d, c.entry)
                       and PairedSlotSafe(d.inv, c.loc, replaceableById, canTG, false, c.subType) then
                        eligibleCands[c.guid] = true
                        if IsBetterCandidate(c, best, orderWorst) then
                            best = c
                        end
                    end
                end
                if best then
                    bestBySlot[d.id] = best
                    if not firstCand then
                        firstCand, firstSlot = best, d
                    end
                end
            elseif handOk and wantFullStats then
                for _, c in ipairs(cands) do
                    local locOk = d.loc[c.loc] or (d.inv == "SecondaryHandSlot" and canTG and c.loc == "INVTYPE_2HWEAPON" and IsTGTwoHandSubType(c.subType))
                    if locOk and not (d.inv == "SecondaryHandSlot" and c.loc == "INVTYPE_WEAPON" and not canDW) then
                        if not grpOk then
                            blockedMaskCands[c.guid] = true
                        elseif not replaceableById[d.id] then
                            busyCands[c.guid] = true
                        end
                    end
                end
            end
        end

        local eligibleCount = 0
        for _ in pairs(eligibleCands) do eligibleCount = eligibleCount + 1 end
        if wantFullStats then
            for g in pairs(blockedMaskCands) do
                if not eligibleCands[g] then stats.blockedSlot = stats.blockedSlot + 1 end
            end
            for g in pairs(busyCands) do
                if not eligibleCands[g] and not blockedMaskCands[g] then stats.busySlot = stats.busySlot + 1 end
            end
        end
        return {
            loaded = loaded,
            itemCount = #items,
            eligibleCount = eligibleCount,
            needsWarm = needsWarm,
            budgetHit = budgetHit,
            cand = firstCand,
            slotDef = firstSlot,
            bestBySlot = bestBySlot,
            stats = stats,
            openLocs = openLocs,
            hasAnyOpenSlot = hasAnyOpenSlot,
            replaceableById = replaceableById,
            equippedEntryBySlot = equippedEntryBySlot,
            usedKeys = usedKeys,
            groupMask = groupMask,
            qualMask = qualMask,
            orderWorst = orderWorst,
            boeAllowed = boeAllowed,
            mh2h = mh2h,
            canDW = canDW,
            canTG = canTG,
            blockOH2H = blockOH2H,
        }
    end

    local function ScanBagCandidatesPlan(basePlan, inCombat, manual)
        if not manual and basePlan.hasAnyOpenSlot == false then
            return { eligibleCount = 0, needsWarm = false, budgetHit = false, cand = nil, slotDef = nil, bestBySlot = {} }
        end
        local now = GetTime()
        local plvl = (type(UnitLevel) == "function" and UnitLevel("player")) or 80
        local replaceableById = basePlan.replaceableById or {}
        local equippedEntryBySlot = basePlan.equippedEntryBySlot or {}
        local usedKeys = basePlan.usedKeys or {}
        local groupMask = basePlan.groupMask or 31
        local qualMask = basePlan.qualMask or 60
        local orderWorst = (basePlan.orderWorst == true)
        local boeAllowed = (basePlan.boeAllowed == true)
        local mh2h = (basePlan.mh2h == true)
        local canDW = (basePlan.canDW == true)
        local canTG = (basePlan.canTG == true)
        local openLocs = basePlan.openLocs
        local blockOH2H
        if basePlan.blockOH2H ~= nil then
            blockOH2H = basePlan.blockOH2H
        else
            blockOH2H = mh2h and (not replaceableById[SLOT_ID_BY_INV.MainHandSlot]) and not canTG
        end
        local PAIR_INV_MAP = {
            Finger0Slot = "Finger1Slot", Finger1Slot = "Finger0Slot",
            Trinket0Slot = "Trinket1Slot", Trinket1Slot = "Trinket0Slot",
            MainHandSlot = "SecondaryHandSlot", SecondaryHandSlot = "MainHandSlot",
        }
        local cands = {}
        local seenWarm = { n = 0 }
        local tipBudget = (not manual) and { n = 0, max = inCombat and 6 or 16 } or nil
        local needsWarm, budgetHit = false, false
        local allowWarm = (not inCombat)

        for bag = 0, 4 do
            local nSlots = (type(GetContainerNumSlots) == "function" and GetContainerNumSlots(bag)) or 0
            for slot = 1, nSlots do
                local link = (type(GetContainerItemLink) == "function") and GetContainerItemLink(bag, slot)
                if link then
                    local locked = false
                    if type(GetContainerItemInfo) == "function" then
                        local _, _, lck = GetContainerItemInfo(bag, slot)
                        locked = (lck == true or lck == 1)
                    end
                    if not locked then
                        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
                        local sfx = AP.ExtractSuffix and AP.ExtractSuffix(link) or 0
                        local key = eid and (eid .. ":" .. sfx) or nil
                        if eid and key and (ibEq.bagFailUntil[key] or 0) <= now then
                            local forgeEid = (AP.forgeBagEid and AP.forgeBagEid[bag] and AP.forgeBagEid[bag][slot]) or nil
                            local bagForge = (forgeEid and forgeEid ~= eid) and 0
                                or ((AP.forgeBag and AP.forgeBag[bag] and AP.forgeBag[bag][slot]) or 0)
                            local meta = GetIBCandidateMeta({
                                guid = -(bag * 100 + slot + 1),
                                entry = eid,
                                forge = bagForge,
                                suffix = sfx,
                                link = link,
                                bag = bag,
                                slot = slot,
                            }, now, plvl, qualMask, boeAllowed, usedKeys, seenWarm, openLocs, tipBudget, allowWarm)
                            if meta == "warm" then
                                needsWarm = true
                            elseif meta == "budget" then
                                budgetHit = true
                            elseif type(meta) == "table" then
                                -- Check timed refund/trade lock ONLY on actual qualifying bag candidates (never on all 120 bag slots!)
                                local isTimedLocked = (not manual) and (type(AP.GetItemBankLockRemaining) == "function")
                                    and AP:GetItemBankLockRemaining(bag, slot, link, eid)
                                if not isTimedLocked then
                                    meta.bag = bag
                                    meta.slot = slot
                                    meta.fromBag = true
                                    cands[#cands + 1] = meta
                                end
                            end
                        end
                    end
                end
            end
        end

        local firstCand, firstSlot = nil, nil
        local bestBySlot = {}
        local eligibleCands = {}
        for _, d in ipairs(IB_SLOT_DEFS) do
            local combatAllowSlot = (not inCombat) or (not ibEq.bagAllCombatBlocked and (d.grp >= 4 or not ibEq.bagNonWeaponCombatBlocked))
            if combatAllowSlot and ((math_floor(groupMask / d.grp) % 2) == 1)
               and not (d.inv == "SecondaryHandSlot" and blockOH2H)
               and replaceableById[d.id] then
                local pInv = PAIR_INV_MAP[d.inv]
                local pId = pInv and SLOT_ID_BY_INV[pInv] or nil
                local best = nil
                for _, c in ipairs(cands) do
                    local locOk = d.loc[c.loc] or (d.inv == "SecondaryHandSlot" and canTG and c.loc == "INVTYPE_2HWEAPON" and IsTGTwoHandSubType(c.subType))
                    local pairConflict = pId and equippedEntryBySlot[pId] == c.entry and equippedEntryBySlot[d.id] ~= c.entry
                    if locOk
                       and not pairConflict
                       and not (d.inv == "SecondaryHandSlot" and c.loc == "INVTYPE_WEAPON" and not canDW)
                       and PairedSlotSafe(d.inv, c.loc, replaceableById, canTG, true, c.subType) then
                        eligibleCands[c.key] = true
                        if IsBetterCandidate(c, best, orderWorst) then
                            best = c
                        end
                    end
                end
                if best then
                    bestBySlot[d.id] = best
                    if not firstCand then
                        firstCand, firstSlot = best, d
                    end
                end
            end
        end
        local cnt = 0
        for _ in pairs(eligibleCands) do cnt = cnt + 1 end
        return {
            eligibleCount = cnt,
            needsWarm = needsWarm,
            budgetHit = budgetHit,
            cand = firstCand,
            slotDef = firstSlot,
            bestBySlot = bestBySlot,
        }
    end

    local function EquipCandidateFromBag(cand, slotDef, boeAllowed)
        if not cand or not slotDef or not slotDef.id then return false end
        if type(AP.IsCombatLocked) == "function" and AP.IsCombatLocked() then
            ibEq.combatWaitRegen = true
            return false
        end
        if type(PickupContainerItem) ~= "function" or type(EquipCursorItem) ~= "function" then
            return false
        end
        if type(GetContainerItemLink) == "function" then
            local liveLk = GetContainerItemLink(cand.bag, cand.slot)
            if not liveLk or (AP.ExtractItemId and AP.ExtractItemId(liveLk) ~= cand.entry) then
                return false
            end
        end
        local prevEqLink = (type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", slotDef.id) or nil
        local prevEqEid = prevEqLink and AP.ExtractItemId and AP.ExtractItemId(prevEqLink) or nil
        local prevEqForge = (AP.forgeEquip and AP.forgeEquip[slotDef.id])
            or (SS.ib and SS.ib.worn and SS.ib.worn[slotDef.id])
            or nil
        if type(ClearCursor) == "function" then ClearCursor() end
        PickupContainerItem(cand.bag, cand.slot)
        if type(CursorHasItem) == "function" and not CursorHasItem() then
            return false
        end
        local now = GetTime()
        ibEq.lastSwapAt = now
        ibEq.lastTryAt = now
        ibEq.lastBagTryAt = now
        ibEq.lastBagSwapAt = now
        ibEq.lastBagSwapGrp = slotDef.grp
        ibEq.lastBagSwapKey = cand.key
        ibEq.lastBagSwapEntry = cand.entry
        ibEq.lastBagSwapSlotId = slotDef.id
        ibEq.prevBagForgeEquip = (AP.forgeEquip and AP.forgeEquip[slotDef.id]) or nil
        ibEq.prevBagForgeEquipEid = (AP.forgeEquipEid and AP.forgeEquipEid[slotDef.id]) or nil
        ibEq.prevBagIBWorn = (SS.ib and SS.ib.worn and SS.ib.worn[slotDef.id]) or nil
        ibEq.lastEquipped = cand.name
        ibEq.countSession = (ibEq.countSession or 0) + 1
        recentEquipTier[slotDef.id] = { eid = cand.entry, forge = cand.forge or 0, untilAt = now + 2.5 }
        AP.forgeEquip = AP.forgeEquip or {}
        AP.forgeEquip[slotDef.id] = cand.forge or 0
        AP.forgeEquipEid = AP.forgeEquipEid or {}
        AP.forgeEquipEid[slotDef.id] = cand.entry
        if SS.ib and SS.ib.worn then SS.ib.worn[slotDef.id] = cand.forge or 0 end
        ibEq.lastBindConfirmSlot = nil
        ibEq.lastBindConfirmAt = 0
        EquipCursorItem(slotDef.id)
        if boeAllowed then
            if _G.StaticPopupDialogs then
                for i = 1, (_G.STATICPOPUP_NUMDIALOGS or 4) do
                    local d = _G["StaticPopup" .. i]
                    if d and d:IsShown() and (d.which == "AUTOEQUIP_BIND" or d.which == "EQUIP_BIND") then
                        local okb = _G["StaticPopup" .. i .. "Button1"]
                        if okb and okb.Click then pcall(okb.Click, okb) end
                    end
                end
            end
            if type(CursorHasItem) == "function" and CursorHasItem()
               and ibEq.lastBindConfirmSlot ~= nil and type(_G.EquipPendingItem) == "function" then
                pcall(_G.EquipPendingItem, ibEq.lastBindConfirmSlot)
                if type(_G.StaticPopup_Hide) == "function" then
                    pcall(_G.StaticPopup_Hide, "EQUIP_BIND")
                    pcall(_G.StaticPopup_Hide, "AUTOEQUIP_BIND")
                end
            end
        end
        ibEq.lastBindConfirmSlot = nil
        if type(CursorHasItem) == "function" and CursorHasItem() then
            if type(ClearCursor) == "function" then ClearCursor() end
            if cand.key then ibEq.bagFailUntil[cand.key] = now + 15 end
            return false
        end
        if type(ClearCursor) == "function" then ClearCursor() end
        -- Preserve displaced equipped item's forge tier into its new bag slot so Valdris & Auto-Put stay accurate!
        if prevEqEid and cand.bag ~= nil and cand.slot ~= nil then
            AP.forgeBag = AP.forgeBag or {}
            AP.forgeBag[cand.bag] = AP.forgeBag[cand.bag] or {}
            AP.forgeBag[cand.bag][cand.slot] = tonumber(prevEqForge) or 0
            AP.forgeBagEid = AP.forgeBagEid or {}
            AP.forgeBagEid[cand.bag] = AP.forgeBagEid[cand.bag] or {}
            AP.forgeBagEid[cand.bag][cand.slot] = prevEqEid
        end
        return true
    end

    local IsPlayerInCombat = AP.IsInCombat

    local function IsAutoEquipBlockedWindowOpen()
        local function FShown(nm)
            local f = rawget(_G, nm)
            return type(f) == "table" and type(f.IsShown) == "function" and f:IsShown()
        end
        local pah = rawget(_G, "PrimeAH")
        if type(pah) == "table" and type(pah.frame) == "table" and type(pah.frame.IsShown) == "function" and pah.frame:IsShown() then
            return true
        end
        return FShown("MerchantFrame") or FShown("BankFrame") or FShown("TradeFrame")
            or FShown("MailFrame") or FShown("SendMailFrame") or FShown("AuctionFrame")
            or FShown("GuildBankFrame") or false
    end

    function AP:CanItemBankAutoEquipNow(ignoreAutoSetting)
        if SS.bankIncomplete() then return false, "bank_incomplete" end
        if not ignoreAutoSetting and not (AP:GetSetting("ibAutoEquip") == true) then
            return false, "disabled"
        end
        local inCombat = IsPlayerInCombat()
        if inCombat and not (AP:GetSetting("ibEquipInCombat") == true) then
            return false, "combat"
        end
        if type(UnitIsDeadOrGhost) == "function" and UnitIsDeadOrGhost("player") then
            return false, "dead"
        end
        if type(UnitOnTaxi) == "function" and UnitOnTaxi("player") then
            return false, "taxi"
        end
        if (type(UnitCastingInfo) == "function" and UnitCastingInfo("player"))
           or (type(UnitChannelInfo) == "function" and UnitChannelInfo("player"))
           or (type(SpellIsTargeting) == "function" and SpellIsTargeting()) then
            return false, "casting"
        end
        if type(CursorHasItem) == "function" and CursorHasItem() then
            return false, "cursor"
        end
        if AP.BankActionBusy("equip") then return false, "bank_busy" end
        if AP.IsValdrisBusy(not ignoreAutoSetting, 0) then
            return false, "valdris"
        end
        if not ignoreAutoSetting and IsAutoEquipBlockedWindowOpen() then
            return false, "window_open"
        end
        if not ignoreAutoSetting and GetTime() < (ibEq.loginGraceUntil or 0) then
            return false, "login_grace"
        end
        if not ignoreAutoSetting and GetTime() < (ibEq.graceUntil or 0) then
            return false, "grace"
        end
        return true, "ok"
    end

    function AP:ScheduleItemBankAutoEquip(delay)
        if not (AP:GetSetting("ibAutoEquip") == true) then
            ibEq.pending = false
            return false
        end
        local now = GetTime()
        local earliest = (ibEq.loginGraceUntil or 0) > now and ibEq.loginGraceUntil + 0.10
        ScheduleItemAction(ibEq, now + (delay or 0.15), earliest)
        return true
    end

    function AP:GetItemBankEquipSummary(withCounts)
        local now = GetTime()
        local items, loaded = GetIBItems()
        local ok, reason = AP:CanItemBankAutoEquipNow(false)
        local graceRem = math_max(0, math_floor((ibEq.graceUntil or 0) - now + 0.5))
        local orderWorst, orderMode, orderShort, orderLong = AP:GetItemBankEquipOrder()
        local fromBags = (AP:GetSetting("ibEquipFromBags") ~= false)
        local eligible, eligibleBag = 0, 0
        if withCounts then
            local inC = IsPlayerInCombat()
            local p = EvaluateIBPlan(true, inC)
            eligible = p.eligibleCount or 0
            if fromBags then
                local bp = ScanBagCandidatesPlan(p, inC, true)
                eligibleBag = bp.eligibleCount or 0
            end
        end
        return {
            on = (AP:GetSetting("ibAutoEquip") == true),
            available = ok,
            reason = reason,
            loaded = loaded,
            itemCount = #items,
            eligibleCount = eligible + eligibleBag,
            eligibleIB = eligible,
            eligibleBag = eligibleBag,
            orderWorst = orderWorst,
            orderMode = orderMode,
            orderShort = orderShort,
            orderLong = orderLong,
            fromBags = fromBags,
            inFlight = (ibEq.inFlightGuid ~= nil) and ((now - (ibEq.inFlightAt or 0)) < 3.0),
            inFlightGuid = ibEq.inFlightGuid,
            lastEquipped = ibEq.lastEquipped,
            lastError = ibEq.lastError,
            graceRemain = graceRem,
            countSession = ibEq.countSession or 0,
        }
    end

    function AP:RunItemBankAutoEquip(manual)
        local now = GetTime()
        local canGo, reason = AP:CanItemBankAutoEquipNow(manual == true)
        ibEq.lastReason = reason
        if not canGo then
            if AP:GetSetting("ibAutoEquip") == true then
                if reason == "combat" then
                    if (now - (ibEq.regenLeftAt or 0)) < 2.5 then
                        -- Just received PLAYER_REGEN_ENABLED while UnitAffectingCombat is settling: quick retry
                        ibEq.pending = true
                        ibEq.scheduledAt = now + 0.22
                        WakeItemDriver()
                    else
                        -- Mid-combat with ibEquipInCombat=false: sleep until PLAYER_REGEN_ENABLED (zero CPU polling)
                        ibEq.combatWaitRegen = true
                        ibEq.pending = false
                    end
                elseif reason == "casting" then
                    ibEq.pending = true
                    ibEq.scheduledAt = now + 0.30
                    WakeItemDriver()
                elseif reason == "bank_busy" or reason == "dead" or reason == "cursor" or reason == "taxi" or reason == "grace" or reason == "login_grace" or reason == "valdris" or reason == "window_open" then
                    ibEq.pending = true
                    if reason == "grace" then
                        ibEq.scheduledAt = (ibEq.graceUntil or now) + 0.20
                    elseif reason == "login_grace" then
                        ibEq.scheduledAt = (ibEq.loginGraceUntil or now) + 0.10
                    elseif reason == "valdris" then
                        local vUntil = (SS.valdris and SS.valdris.pauseEquipUntil) or 0
                        ibEq.scheduledAt = (vUntil > now) and (vUntil + 0.20) or (now + 1.2)
                    else
                        ibEq.scheduledAt = now + 1.0
                    end
                    WakeItemDriver()
                end
            end
            return false, reason
        end

        if ibEq.inFlightGuid then
            if (now - (ibEq.inFlightAt or 0)) < 3.0 then
                if not manual and AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.20)
                end
                return false, "in_flight"
            end
            ibEq.failUntil[ibEq.inFlightGuid] = now + 15
            ibEq.inFlightGuid = nil
            ibEq.inFlightEntry = nil
        end

        local inCombat = IsPlayerInCombat()
        local combatLocked = (type(AP.IsCombatLocked) == "function" and AP.IsCombatLocked()) or false
        -- EquipCursorItem() is a protected Blizzard API under InCombatLockdown() (calling it
        -- from bags in combat triggers [ADDON_ACTION_BLOCKED] taint!). In combat, only use
        -- server-side ItemBank ACMSG_IB_EQUIP; defer bag swaps cleanly until PLAYER_REGEN_ENABLED.
        local fromBags = (not combatLocked) and (AP:GetSetting("ibEquipFromBags") ~= false)
        local plan = EvaluateIBPlan(manual == true, inCombat)
        local canUseIB = (not inCombat) or (not ibEq.ibCombatBlocked)
        local bagPlan = fromBags and ScanBagCandidatesPlan(plan, inCombat, manual == true) or { eligibleCount = 0, needsWarm = false, budgetHit = false, cand = nil, slotDef = nil, bestBySlot = {} }
        if combatLocked and (AP:GetSetting("ibEquipFromBags") ~= false) then
            ibEq.combatWaitRegen = true
        end

        -- Pick the first open slot with a Bag and/or ItemBank candidate and compare strictly within that same slot.
        -- In combat with IB enabled, prefer a slot that has an IB candidate first (server-side IB equip vs combat bag fallback).
        local selSlot, selIB, selBag = nil, nil, nil
        if inCombat and canUseIB and plan.bestBySlot then
            for _, d in ipairs(IB_SLOT_DEFS) do
                local ibC = plan.bestBySlot[d.id]
                if ibC then
                    selSlot, selIB, selBag = d, ibC, bagPlan.bestBySlot and bagPlan.bestBySlot[d.id] or nil
                    break
                end
            end
        end
        if not selSlot then
            for _, d in ipairs(IB_SLOT_DEFS) do
                local ibC = canUseIB and plan.bestBySlot and plan.bestBySlot[d.id] or nil
                local bgC = bagPlan.bestBySlot and bagPlan.bestBySlot[d.id] or nil
                if ibC or bgC then
                    selSlot, selIB, selBag = d, ibC, bgC
                    break
                end
            end
        end
        local tryIB = (selIB ~= nil)
        local pickBagFirst = false
        if selBag then
            if not tryIB then
                pickBagFirst = true
            elseif not inCombat then
                pickBagFirst = IsBagPreferredOverIB(selBag, selIB, plan.orderWorst)
            end
        end

        local function DoBagEquip()
            if not selBag or not selSlot then return nil end
            if not manual and (now - (ibEq.lastBagTryAt or 0)) < 0.10 then
                AP:ScheduleItemBankAutoEquip(0.12 - (now - (ibEq.lastBagTryAt or 0)))
                return false, "rate_limit"
            end
            local did = EquipCandidateFromBag(selBag, selSlot, plan.boeAllowed)
            if did then
                ibEq.warmRetries = 0
                ibEq.lastError = nil
                if AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.12)
                end
                AP:Fire("SERVER_SYNC_UPDATED", "IB_AUTO_EQUIP")
                return true, "equipped_bag", selBag
            end
            return nil
        end

        local function DoIBEquip()
            if not selIB then return nil end
            if not manual then
                if now < (AP._whisperHoldUntil or 0) then
                    AP:ScheduleItemBankAutoEquip(math_max(0.08, (AP._whisperHoldUntil or 0) - now + 0.04))
                    return false, "whisper_hold"
                end
                local lastWhisp = math_max(ibEq.lastIBTryAt or 0, ibEq.lastTryAt or 0, AP._lastAddonWhispAt or 0)
                if (now - lastWhisp) < 0.34 then
                    AP:ScheduleItemBankAutoEquip(math_max(0.05, 0.36 - (now - lastWhisp)))
                    return false, "rate_limit"
                end
            end
            local cand = selIB
            local sent = SendAddonWhisp("ACMSG_IB_EQUIP", tostring(cand.guid))
            if sent then
                ibEq.warmRetries = 0
                ibEq.inFlightGuid = cand.guid
                ibEq.inFlightEntry = cand.entry
                ibEq.inFlightAt = now
                ibEq.inFlightSlot = selSlot and selSlot.inv or nil
                ibEq.inFlightSlotId = selSlot and selSlot.id or nil
                ibEq.lastTryAt = now
                ibEq.lastIBTryAt = now
                ibEq.lastSwapAt = now
                ibEq.lastError = nil
                ibEq.lastEquipped = cand.name
                ibEq.countSession = (ibEq.countSession or 0) + 1
                if selSlot and selSlot.id then
                    local sid = selSlot.id
                    ibEq.prevForgeEquip = (AP.forgeEquip and AP.forgeEquip[sid]) or nil
                    ibEq.prevForgeEquipEid = (AP.forgeEquipEid and AP.forgeEquipEid[sid]) or nil
                    ibEq.prevIBWorn = (SS.ib and SS.ib.worn and SS.ib.worn[sid]) or nil
                    recentEquipTier[sid] = { eid = cand.entry, forge = cand.forge or 0, untilAt = now + 2.5 }
                    AP.forgeEquip = AP.forgeEquip or {}
                    AP.forgeEquip[sid] = cand.forge or 0
                    AP.forgeEquipEid = AP.forgeEquipEid or {}
                    AP.forgeEquipEid[sid] = cand.entry
                    if SS.ib and SS.ib.worn then SS.ib.worn[sid] = cand.forge or 0 end
                else
                    ibEq.prevForgeEquip = nil
                    ibEq.prevForgeEquipEid = nil
                    ibEq.prevIBWorn = nil
                end
                if AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.35)
                end
                AP:Fire("SERVER_SYNC_UPDATED", "IB_AUTO_EQUIP")
                return true, "equipped", cand
            end
            return nil
        end

        if pickBagFirst then
            local okB, rB, cB = DoBagEquip()
            if okB ~= nil then return okB, rB, cB end
            if tryIB then
                local okI, rI, cI = DoIBEquip()
                if okI ~= nil then return okI, rI, cI end
            end
        else
            if tryIB then
                local okI, rI, cI = DoIBEquip()
                if okI ~= nil then return okI, rI, cI end
            end
            if selBag then
                local okB, rB, cB = DoBagEquip()
                if okB ~= nil then return okB, rB, cB end
            end
        end

        if (plan.budgetHit or bagPlan.budgetHit) and (ibEq.budgetRetries or 0) < 16 and AP:GetSetting("ibAutoEquip") == true then
            ibEq.budgetRetries = (ibEq.budgetRetries or 0) + 1
            AP:ScheduleItemBankAutoEquip(inCombat and 0.45 or 0.16)
        elseif (plan.needsWarm or bagPlan.needsWarm) and (ibEq.warmRetries or 0) < 3 and AP:GetSetting("ibAutoEquip") == true then
            ibEq.budgetRetries = 0
            ibEq.warmRetries = (ibEq.warmRetries or 0) + 1
            AP:ScheduleItemBankAutoEquip(0.8)
        elseif inCombat and AP:GetSetting("ibAutoEquip") == true and AP:GetSetting("ibEquipInCombat") == true
               and (not ibEq.ibCombatBlocked or (fromBags and not ibEq.bagAllCombatBlocked)) then
            ibEq.budgetRetries = 0
            -- Keep periodic light scan alive during combat so any attunement completion flips immediately
            AP:ScheduleItemBankAutoEquip(1.2)
        else
            ibEq.budgetRetries = 0
        end

        if inCombat and ibEq.ibCombatBlocked and not bagPlan.cand then
            if combatLocked then ibEq.combatWaitRegen = true end
            return false, "combat"
        end
        if combatLocked and not selIB and AP:GetSetting("ibEquipFromBags") ~= false and (not plan.loaded or plan.itemCount == 0) then
            ibEq.combatWaitRegen = true
            return false, "combat"
        end
        if (not plan.loaded or plan.itemCount == 0) and bagPlan.eligibleCount == 0 then
            return false, "ib_empty"
        end
        if manual then
            local st = plan.stats or {}
            local parts = {}
            if (st.busySlot or 0) > 0 then parts[#parts + 1] = "слоты заняты непоглощенными вещами (" .. st.busySlot .. ")" end
            if (st.blockedSlot or 0) > 0 then parts[#parts + 1] = "отключено фильтром слотов (" .. st.blockedSlot .. ")" end
            if (st.boe or 0) > 0 then parts[#parts + 1] = "скрыто BoE (" .. st.boe .. ")" end
            if (st.qual or 0) > 0 then parts[#parts + 1] = "фильтр качества (" .. st.qual .. ")" end
            if #parts > 0 then
                return false, table.concat(parts, ", ")
            end
        end
        return false, "no_candidates"
    end

    SS._ibClearCaches = function(keepStatic)
        bagBindCache = {}
        if not keepStatic then
            boeCache = {}
            canEquipCache = {}
        end
    end
    SS._ibClearCanEquipCache = function(onlyFalse)
        if onlyFalse then
            for k, v in pairs(canEquipCache) do
                if v == false then canEquipCache[k] = nil end
            end
            ibEq.failUntil = {}
            ibEq.bagFailUntil = {}
        else
            canEquipCache = {}
            ibEq.failUntil = {}
            ibEq.bagFailUntil = {}
        end
    end
    SS._ibClearRecentTier = function(slotId, prevForge, prevWorn, prevEid)
        if not slotId then return end
        recentEquipTier[slotId] = nil
        if AP.forgeEquip then AP.forgeEquip[slotId] = prevForge end
        if AP.forgeEquipEid then AP.forgeEquipEid[slotId] = prevEid end
        if SS.ib and SS.ib.worn then SS.ib.worn[slotId] = prevWorn end
    end

    local function NeedsWornRead()
        return AP:GetSetting("ibAutoEquip") == true
            and not AP.forgeMapLoaded
            and (type(AP.forgeEquip) ~= "table" or next(AP.forgeEquip) == nil)
    end

    local function RequestWornIfNeeded()
        if not NeedsWornRead() then return end
        if type(AP.QueueServerRequest) == "function" then
            return AP:QueueServerRequest("ACMSG_IB_WORN", "", nil, NeedsWornRead)
        end
        return SendAddonWhisp("ACMSG_IB_WORN", "")
    end

    function AP:SetItemBankAutoEquip(on)
        local val = (on == true)
        AP:SetSetting("ibAutoEquip", val)
        if val then
            bagBindCache = {}
            ibEq.warmRetries = 0
            ibEq.budgetRetries = 0
            ibEq.graceUntil = 0
            ibEq.loginGraceUntil = 0
            ibEq.combatWaitRegen = false
            ibEq.ibCombatBlocked = false
            ibEq.bagNonWeaponCombatBlocked = false
            ibEq.bagAllCombatBlocked = false
            ibEq.lastError = nil
            local needWh = not SS.wh.loaded and type(AP.RequestWhereItemsSync) == "function"
            if needWh then
                AP:RequestWhereItemsSync()
            end
            if NeedsWornRead() then
                local wornDelay = needWh and 0.38 or 0.0
                if wornDelay > 0 then
                    AP.After(wornDelay, RequestWornIfNeeded, "ap_ib_toggle_worn")
                else
                    RequestWornIfNeeded()
                end
                if AP.QueueServerRequest then AP:QueueServerRequest("ACMSG_FORGE_SYNC", nil, nil, NeedsWornRead) end
            end
            AP:ScheduleItemBankAutoEquip(0.10)
        else
            ibEq.pending = false
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_AUTO_TOGGLE")
        return val
    end

    function AP:DebugItemBankAuto()
        if not DEFAULT_CHAT_FRAME then return end
        local sum = AP:GetItemBankEquipSummary(true)
        local inC = AP.IsInCombat()
        local plan = EvaluateIBPlan(true, inC)
        local bp = ScanBagCandidatesPlan(plan, inC, true)
        local sp = (type(AP.GetItemBankSplitPlan) == "function") and AP:GetItemBankSplitPlan(true) or nil
        AP.Chat(string.format(
            "|cff38bdf8[IB-Debug]|r Auto=%s CombatOpt=%s InCombat=%s DW=%s TG=%s | IB=%d(подх:%d, blk:%s) Bag(подх:%d, nWBlk:%s, allBlk:%s) Split=%d Grace=%dс Err=%s",
            tostring(sum.on), tostring(AP:GetSetting("ibEquipInCombat")), tostring(inC == true),
            tostring(plan.canDW == true), tostring(plan.canTG == true),
            sum.itemCount or 0, sum.eligibleIB or 0, tostring(ibEq.ibCombatBlocked),
            bp.eligibleCount or 0, tostring(ibEq.bagNonWeaponCombatBlocked), tostring(ibEq.bagAllCombatBlocked),
            (sp and sp.totalCount) or 0, sum.graceRemain or 0, tostring(ibEq.lastError)
        ))
        local openSlots, busySlots = {}, {}
        for _, d in ipairs(IB_SLOT_DEFS) do
            if plan.replaceableById and plan.replaceableById[d.id] then
                openSlots[#openSlots + 1] = d.inv:gsub("Slot", "")
            else
                busySlots[#busySlots + 1] = d.inv:gsub("Slot", "")
            end
        end
        AP.Chat("  Открытые/погл. слоты: " .. (#openSlots > 0 and table.concat(openSlots, ", ") or "нет"))
        AP.Chat("  Занятые (качаются/защищ.): " .. (#busySlots > 0 and table.concat(busySlots, ", ") or "нет"))
    end

    function SS.onIBUpdate()
        if AP:GetSetting("ibAutoEquip") == true and not AP.IsValdrisBusy(false, 0) then
            AP:ScheduleItemBankAutoEquip(0.10)
        end
        if SS.valdris and not SS.valdris.running then
            if type(SS.valdrisRequestUiRefresh) == "function" then
                SS.valdrisRequestUiRefresh()
            else
                if type(SS.valdrisRefreshPicker) == "function" then SS.valdrisRefreshPicker() end
                if type(SS.valdrisRefreshBar) == "function" then SS.valdrisRefreshBar() end
            end
        end
    end

    function SS.onIBDel(guid)
        local sp = SS.ibSplit
        if sp.inFlightKind and sp.expected and sp.expected[guid] then
            sp.expected[guid] = nil
            sp.removed = sp.removed + 1
            sp.inFlightAt = GetTime()
            local approved = sp.approved
            -- Only our own expected removal may advance the approved bank
            -- revision. An intervening ADD/DEL must survive until revalidation.
            if approved and approved.byGuid[guid] and SS.ib.revision == approved.revision + 1 then
                approved.byGuid[guid] = nil
                approved.remaining = approved.remaining - 1
                approved.revision = SS.ib.revision
            end
        end
        if guid and SS.wh and SS.wh.ibg then
            local delEid = SS.wh.ibg[guid]
            SS.wh.ibg[guid] = nil
            if delEid and SS.wh.ib and SS.wh.ib[delEid] then
                local rem = SS.wh.ib[delEid] - 1
                SS.wh.ib[delEid] = (rem > 0) and rem or nil
            end
        end
        if SS.valdris and not SS.valdris.running then
            if type(SS.valdrisRequestUiRefresh) == "function" then
                SS.valdrisRequestUiRefresh()
            else
                if type(SS.valdrisRefreshPicker) == "function" then SS.valdrisRefreshPicker() end
                if type(SS.valdrisRefreshBar) == "function" then SS.valdrisRefreshBar() end
            end
        end
        if guid and ibEq.inFlightGuid == guid then
            ibEq.inFlightGuid = nil
            ibEq.inFlightEntry = nil
            ibEq.inFlightAt = 0
            ibEq.lastError = nil
            if AP:GetSetting("ibAutoEquip") == true and not AP.IsValdrisBusy(false, 0) then
                local nowD = GetTime()
                local lastW = math_max(ibEq.lastIBTryAt or 0, AP._lastAddonWhispAt or 0)
                local holdD = math_max(0, (AP._whisperHoldUntil or 0) - nowD + 0.04)
                local remD = math_max(0.08, holdD, 0.36 - (nowD - lastW))
                AP:ScheduleItemBankAutoEquip(remD)
            end
        end
    end

    local function IsIBThrottleText(text)
        local low = (type(text) == "string") and (AP.Norm and AP.Norm(text) or text:lower()) or ""
        return (low ~= "") and (low:find("част", 1, true) or low:find("подожд", 1, true) or low:find("throttl", 1, true) or low:find("busy", 1, true))
    end

    local function RouteNonEquipIBRes(code, text)
        local putAt = (SS.ibPut and SS.ibPut.inFlightKey and (SS.ibPut.inFlightAt or 0)) or 0
        local splitAt = (SS.ibSplit and SS.ibSplit.inFlightKind and (SS.ibSplit.inFlightAt or 0)) or 0
        local eqAt = (ibEq.inFlightGuid and (ibEq.inFlightAt or 0)) or 0
        if splitAt > putAt and splitAt > eqAt and type(SS.onIBSplitRes) == "function" then
            SS.onIBSplitRes(code, text)
            return true
        end
        if putAt > eqAt and type(SS.onIBPutRes) == "function" then
            SS.onIBPutRes(code, text)
            return true
        end
        return false
    end

    local function FinishValdrisIBStep(delaySec, refreshBar)
        if refreshBar and type(SS.valdrisRefreshBar) == "function" then SS.valdrisRefreshBar() end
        if SS.valdris and SS.valdris.running and type(AP.ScheduleValdrisStep) == "function" then
            AP:ScheduleValdrisStep(delaySec)
        end
        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
    end

    function SS.onIBRes(code, text)
        local now = GetTime()
        local isPutAck = (text == "put" or text == "putall")
        local pr = SS.valdris and SS.valdris.pendingBankReturn
        if pr and (now - (pr.at or 0)) < 3.5 then
            local putAtCheck = (SS.ibPut and SS.ibPut.inFlightKey and (SS.ibPut.inFlightAt or 0)) or 0
            local splitAtCheck = (SS.ibSplit and SS.ibSplit.inFlightKind and (SS.ibSplit.inFlightAt or 0)) or 0
            local eqAtCheck = (ibEq.inFlightGuid and (ibEq.inFlightAt or 0)) or 0
            local prAt = pr.at or 0
            local prIsNewest = (prAt >= putAtCheck and prAt >= splitAtCheck and prAt >= eqAtCheck)
            if (isPutAck and (not SS.ibPut or not SS.ibPut.inFlightKey or prAt >= putAtCheck))
               or (code and code ~= 0 and text ~= "split" and text ~= "splitn" and text ~= "take" and prIsNewest) then
                SS.valdris.pendingBankReturn = nil
                if code and code ~= 0 then
                    if IsIBThrottleText(text) and (pr.retries or 0) < 2 then
                        SS.valdris.activeBankReturn = { entry = pr.entry, sfx = pr.sfx or 0, bag = pr.bag, slot = pr.slot, link = pr.link, retries = (pr.retries or 0) + 1 }
                        SS.valdris.lastIbSendAt = now
                        FinishValdrisIBStep(0.22, false)
                        return
                    end
                    SS.valdris.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
                    AP.Chat("|cffff8040[Прогрессия]|r Не удалось вернуть в Банк вещей: " .. tostring(text or code))
                end
                FinishValdrisIBStep(0.01, true)
                return
            end
        end
        if isPutAck and type(SS.onIBPutRes) == "function" then
            SS.onIBPutRes(code, text)
            return
        end
        if (text == "split" or text == "splitn") and type(SS.onIBSplitRes) == "function" then
            SS.onIBSplitRes(code, text)
            return
        end
        if text == "capbuy" then
            AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
            return
        end
        if code == 0 and text == "take" then
            local vpActive = SS.valdris and (
                SS.valdris.running == true
                or (SS.valdris.pendingBankTake and (now - (SS.valdris.pendingBankTake.at or 0)) < 3.5)
            )
            if (not vpActive) and type(SS.onIBManualTake) == "function" then
                SS.onIBManualTake()
            end
            AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
            return
        end
        if code and code ~= 0 then
            if SS.valdris and SS.valdris.pendingBankTake then
                local bt = SS.valdris.pendingBankTake
                if (now - (bt.at or 0)) < 3.5 then
                    SS.valdris.pendingBankTake = nil
                    SS.valdris.bankTakeRetries = SS.valdris.bankTakeRetries or {}
                    local retryKey = bt.guid or bt.entry or 0
                    local tries = SS.valdris.bankTakeRetries[retryKey] or 0
                    if IsIBThrottleText(text) and tries < 2 then
                        SS.valdris.bankTakeRetries[retryKey] = tries + 1
                        SS.valdris.lastIbSendAt = now
                        FinishValdrisIBStep(0.22, false)
                        return
                    end
                    SS.valdris.bankTakeRetries[retryKey] = nil
                    if bt.guid and SS.valdris.skip then
                        SS.valdris.skip["ib:" .. bt.guid .. ":" .. (tonumber(bt.forge) or 0)] = code
                    end
                    SS.valdris.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
                    AP.Chat("|cffff8040[Прогрессия]|r Не удалось забрать из Банка вещей: " .. tostring(text or code))
                    FinishValdrisIBStep(0.01, true)
                    return
                end
            end
            if RouteNonEquipIBRes(code, text) then return end
            if ibEq.inFlightSlotId and type(SS._ibClearRecentTier) == "function" then
                SS._ibClearRecentTier(ibEq.inFlightSlotId, ibEq.prevForgeEquip, ibEq.prevIBWorn, ibEq.prevForgeEquipEid)
            end
            ibEq.inFlightSlotId = nil
            if AP.IsInCombat() and ibEq.inFlightGuid then
                ibEq.ibCombatBlocked = true
                ibEq.inFlightGuid = nil
                ibEq.inFlightEntry = nil
                if DEFAULT_CHAT_FRAME and not ibEq.combatNotified then
                    ibEq.combatNotified = true
                    AP.Chat("|cffffd200[AttuneParser]|r Банк вещей в бою отклонен (" .. tostring(text or code) .. ") - пробую надевать из сумок / до конца боя.")
                end
            elseif ibEq.inFlightGuid then
                if IsEquipProficiencyError(text) then
                    if ibEq.inFlightEntry then
                        canEquipCache[ibEq.inFlightEntry] = false
                    else
                        ibEq.failUntil[ibEq.inFlightGuid] = now + 300
                    end
                elseif not IsIBThrottleText(text) then
                    ibEq.failUntil[ibEq.inFlightGuid] = now + 30
                end
                ibEq.inFlightGuid = nil
                ibEq.inFlightEntry = nil
            end
            ibEq.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.25)
            end
        else
            local isEqAck = (text == "equip" or text == "" or text == nil)
            if (text == "" or text == nil) and RouteNonEquipIBRes(code, text) then return end
            if isEqAck then
                if ibEq.inFlightGuid and SS.wh and SS.wh.ibg then
                    local delEid = SS.wh.ibg[ibEq.inFlightGuid]
                    SS.wh.ibg[ibEq.inFlightGuid] = nil
                    if delEid and SS.wh.ib and SS.wh.ib[delEid] then
                        local rem = SS.wh.ib[delEid] - 1
                        SS.wh.ib[delEid] = (rem > 0) and rem or nil
                    end
                end
                ibEq.inFlightGuid = nil
                ibEq.inFlightEntry = nil
                ibEq.inFlightSlotId = nil
                ibEq.combatWaitRegen = false
                ibEq.ibCombatBlocked = false
                ibEq.lastError = nil
                if AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.06)
                end
            end
        end
        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
    end

    function SS.onWoWEvent(event, a1)
        if event == "PLAYER_REGEN_DISABLED" then
            ibEq.combatNotified = false
            ibEq.regenLeftAt = 0
            if SS.ibSplit and SS.ibSplit.running and type(AP.StopItemBankSplit) == "function" then
                AP:StopItemBankSplit("combat")
            end
            if SS.valdris and SS.valdris.running and type(AP.StopValdrisAutoUpgrade) == "function" then
                AP:StopValdrisAutoUpgrade("combat")
            end
            if AP:GetSetting("ibAutoEquip") == true and AP:GetSetting("ibEquipInCombat") == true then
                AP:ScheduleItemBankAutoEquip(0.35)
            end
        elseif event == "PLAYER_REGEN_ENABLED" then
            local now = GetTime()
            ibEq.regenLeftAt = now
            ibEq.combatWaitRegen = false
            ibEq.ibCombatBlocked = false
            ibEq.bagNonWeaponCombatBlocked = false
            ibEq.bagAllCombatBlocked = false
            ibEq.combatNotified = false
            if SS.ibPut then SS.ibPut.combatBlocked = false end
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.15)
            end
            if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
                AP:ScheduleItemBankAutoPut(0.30)
            end
        elseif event == "AUCTION_HOUSE_CLOSED" or event == "MERCHANT_CLOSED" or event == "MAIL_CLOSED"
            or event == "BANKFRAME_CLOSED" or event == "GUILDBANKFRAME_CLOSED" or event == "TRADE_CLOSED" then
            if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
                AP:ScheduleItemBankAutoPut(0.30)
            end
        elseif event == "UNIT_SPELLCAST_STOP" or event == "UNIT_SPELLCAST_CHANNEL_STOP" then
            if a1 == "player" then
                if ibEq.lastReason == "casting" and AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.10)
                end
                if SS.ibPut and SS.ibPut.lastReason == "casting" and AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
                    AP:ScheduleItemBankAutoPut(0.15)
                end
            end
        elseif event == "PLAYER_LEVEL_UP" or event == "SKILL_LINES_CHANGED" or event == "LEARNED_SPELL_IN_TAB" or event == "ACTIVE_TALENT_GROUP_CHANGED" then
            if event == "SKILL_LINES_CHANGED" then
                -- Weapon skill ticks / gear swaps fire SKILL_LINES_CHANGED frequently; never wipe boeCache or already-equippable items!
                -- Only clear negative canEquipCache[eid]==false entries out of combat (when visiting a weapon trainer).
                if not AP.IsInCombat() and type(SS._ibClearCanEquipCache) == "function" then
                    SS._ibClearCanEquipCache(true)
                end
            else
                if type(SS._ibClearCanEquipCache) == "function" then
                    SS._ibClearCanEquipCache(false)
                end
                if type(AP.InvalidateCaches) == "function" then
                    AP:InvalidateCaches(false)
                end
            end
            ibEq.bagNonWeaponCombatBlocked = false
            ibEq.bagAllCombatBlocked = false
            if AP:GetSetting("ibAutoEquip") == true and not (event == "SKILL_LINES_CHANGED" and AP.IsInCombat()) then
                AP:ScheduleItemBankAutoEquip(0.25)
            end
        elseif event == "PLAYER_EQUIPMENT_CHANGED" then
            local now = GetTime()
            local slotId = tonumber(a1)
            local vpBusy = AP.IsValdrisBusy(false, 1.5)
            local recentAutoSwap = ((now - (ibEq.lastSwapAt or 0)) < 2.5)
            if slotId and not recentAutoSwap and not vpBusy then
                local curLkChk = (type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", slotId) or nil
                local curEidChk = curLkChk and AP.ExtractItemId and AP.ExtractItemId(curLkChk) or nil
                local prevEqEid = AP.forgeEquipEid and AP.forgeEquipEid[slotId] or nil
                if (not curEidChk) or (prevEqEid and prevEqEid ~= curEidChk) then
                    if AP.forgeEquip then AP.forgeEquip[slotId] = nil end
                    if AP.forgeEquipEid then AP.forgeEquipEid[slotId] = curEidChk end
                    if SS.ib and SS.ib.worn then SS.ib.worn[slotId] = nil end
                end
            end
            -- A previous auto-equip can still be within its grace interval
            -- when a mass forge starts. Never lose a manual replacement.
            local forge = SS.valdris
            if (vpBusy or (forge and (forge.batch or forge.nativeClick))) and SS.onValdrisEquipChanged then
                SS.onValdrisEquipChanged(slotId)
            end
            if recentAutoSwap then
                if (not ibEq.inFlightSlotId) or (slotId == ibEq.inFlightSlotId) then
                    ibEq.inFlightGuid = nil
                    ibEq.inFlightEntry = nil
                    ibEq.inFlightSlotId = nil
                end
                if AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.10)
                end
            elseif not vpBusy then
                -- If the changed slot now holds an UNABSORBED item (e.g. stock AutoSwap after combat or player equipping a leveling item),
                -- do not freeze auto-equip for the other 16 slots for 15 seconds; only grace-pause when empty or absorbed gear was equipped.
                local curLk = (slotId and type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", slotId) or nil
                local equippedUnabsorbed = (curLk ~= nil and not IsEquippedSlotReplaceable(curLk, slotId))
                if equippedUnabsorbed then
                    if AP:GetSetting("ibAutoEquip") == true then
                        AP:ScheduleItemBankAutoEquip(0.18)
                    end
                else
                    ibEq.graceUntil = now + 15.0
                    if AP:GetSetting("ibAutoEquip") == true then
                        AP:ScheduleItemBankAutoEquip(15.2)
                    end
                end
            end
            -- Picking up worn gear can change a slot without a BAG_UPDATE.
            if SS.valdrisRequestUiRefresh then SS.valdrisRequestUiRefresh() end
        elseif event == "EQUIP_BIND_CONFIRM" or event == "AUTOEQUIP_BIND_CONFIRM" then
            local bindSlot = tonumber(a1)
            ibEq.lastBindConfirmSlot = bindSlot
            ibEq.lastBindConfirmAt = GetTime()
            if type(SS.onValdrisBindConfirm) == "function" then
                SS.onValdrisBindConfirm(bindSlot)
            end
        elseif event == "UI_ERROR_MESSAGE" then
            local now = GetTime()
            local msg = tostring(a1 or "")
            local isProfErr = IsEquipProficiencyError(msg)
            if type(SS.onValdrisUiError) == "function" then
                SS.onValdrisUiError(msg, isProfErr)
            end
            if (now - (ibEq.lastBagSwapAt or 0)) < 0.6 then
                if ibEq.lastBagSwapSlotId and type(SS._ibClearRecentTier) == "function" then
                    SS._ibClearRecentTier(ibEq.lastBagSwapSlotId, ibEq.prevBagForgeEquip, ibEq.prevBagIBWorn, ibEq.prevBagForgeEquipEid)
                    ibEq.lastBagSwapSlotId = nil
                end
                local msgLow = (AP.Norm and AP.Norm(msg)) or msg:lower()
                if AP.IsInCombat() and (msgLow:find("бою", 1, true) or msgLow:find("боя", 1, true) or msgLow:find("combat", 1, true)) then
                    if (ibEq.lastBagSwapGrp or 0) < 4 then
                        ibEq.bagNonWeaponCombatBlocked = true
                    else
                        ibEq.bagAllCombatBlocked = true
                    end
                    if DEFAULT_CHAT_FRAME and not ibEq.combatNotified then
                        ibEq.combatNotified = true
                        AP.Chat("|cffffd200[AttuneParser]|r Клиент/сервер не дал сменить этот слот из сумки в бою (" .. msg .. ").")
                    end
                elseif isProfErr then
                    if ibEq.lastBagSwapEntry then
                        canEquipCache[ibEq.lastBagSwapEntry] = false
                    elseif ibEq.lastBagSwapKey then
                        ibEq.bagFailUntil[ibEq.lastBagSwapKey] = now + 300
                    end
                elseif ibEq.lastBagSwapKey then
                    ibEq.bagFailUntil[ibEq.lastBagSwapKey] = now + 15
                end
                if type(ClearCursor) == "function" then ClearCursor() end
            elseif isProfErr and ibEq.inFlightGuid and (now - (ibEq.inFlightAt or 0)) < 1.8 then
                if ibEq.inFlightSlotId and type(SS._ibClearRecentTier) == "function" then
                    SS._ibClearRecentTier(ibEq.inFlightSlotId, ibEq.prevForgeEquip, ibEq.prevIBWorn, ibEq.prevForgeEquipEid)
                end
                if ibEq.inFlightEntry then
                    canEquipCache[ibEq.inFlightEntry] = false
                else
                    ibEq.failUntil[ibEq.inFlightGuid] = now + 300
                end
                ibEq.inFlightGuid = nil
                ibEq.inFlightEntry = nil
                ibEq.inFlightSlotId = nil
            end
        elseif event == "BAG_UPDATE" then
            local vpBusy = AP.IsValdrisBusy(false, 0)
            local ibInFlight = (ibEq.inFlightGuid ~= nil) and ((GetTime() - (ibEq.inFlightAt or 0)) < 3.0)
            if AP:GetSetting("ibAutoEquip") == true and not vpBusy and not ibInFlight then
                AP:ScheduleItemBankAutoEquip(0.18)
            end
            if type(SS.onIBBagUpdate) == "function" then
                SS.onIBBagUpdate(a1)
            end
            if type(SS.onValdrisBagUpdate) == "function" then
                SS.onValdrisBagUpdate()
            end
        elseif event == "PLAYER_ENTERING_WORLD" then
            -- GetTime can advance while loading screens suspend OnUpdate.
            if ibEq.pending or SS.ibPut.pending or SS.ibSplit.pending then WakeItemDriver() end
            if type(SS.tryHookValdris) == "function" then SS.tryHookValdris() end
            local pNm = (type(UnitName) == "function" and UnitName("player")) or ""
            local _, pCls = (type(UnitClass) == "function") and UnitClass("player") or nil, nil
            local pLvl = (type(UnitLevel) == "function" and UnitLevel("player")) or 0
            local cSig = tostring(pNm) .. ":" .. tostring(pCls) .. ":" .. tostring(pLvl)
            local sameChar = (lastCacheCharSig == cSig)
            lastCacheCharSig = cSig
            if type(SS._ibClearCaches) == "function" then SS._ibClearCaches(sameChar) end
            ibEq.loginGraceUntil = GetTime() + 2.5
            ibEq.warmRetries = 0
            ibEq.budgetRetries = 0
            if AP:GetSetting("ibAutoEquip") == true then
                if NeedsWornRead() then
                    local afterRead = AP.AfterServerRead or AP.After
                    afterRead(5.5, RequestWornIfNeeded, "ap_ib_worn_sync")
                end
                AP:ScheduleItemBankAutoEquip(2.6)
            end
            if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
                AP:ScheduleItemBankAutoPut(2.8)
            end
        end
    end

    AP:RegisterCallback("ATTUNE_UPDATED", function(_, prefix)
        local vpBusy = AP.IsValdrisBusy(false, 0)
        if not vpBusy and AP:GetSetting("ibAutoEquip") == true and prefix ~= "ASMSG_IB_ADD" and prefix ~= "ASMSG_IB_DEL" then
            AP:ScheduleItemBankAutoEquip(0.12)
        end
        if not vpBusy and AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function"
           and prefix ~= "ASMSG_IB_ADD" and prefix ~= "ASMSG_IB_DEL" and prefix ~= "ASMSG_WH_IBG" then
            AP:ScheduleItemBankAutoPut(0.30)
        end
    end)
    AP:RegisterCallback("AUTOSWAP_UPDATED", function()
        if AP:GetSetting("ibAutoEquip") == true and not AP.IsValdrisBusy(false, 0) then
            AP:ScheduleItemBankAutoEquip(0.25)
        end
    end)
    AP:RegisterCallback("FORGE_UPDATED", function()
        if not AP.IsValdrisBusy(false, 0) then
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.25)
            end
            if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
                AP:ScheduleItemBankAutoPut(0.30)
            end
        end
    end)
    AP:RegisterCallback("SETTINGS_UPDATED", function(_, key, val)
        if key == "ibAutoEquip" and val == true then
            AP:ScheduleItemBankAutoEquip(0.10)
        elseif key == "ibEquipInCombat" and val == true then
            ibEq.combatWaitRegen = false
            ibEq.ibCombatBlocked = false
            ibEq.bagNonWeaponCombatBlocked = false
            ibEq.bagAllCombatBlocked = false
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.10)
            end
        elseif (key == "ibEquipOrder" or key == "ibEquipFromBags") and AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.10)
        end
    end)
end

---------------------------------------------------------------------------
-- 3c. Auto-Put to ItemBank (ACMSG_IB_PUT)
---------------------------------------------------------------------------
do
    local ibPut = SS.ibPut
    local PUT_MODE_ORDER = { "unabsorbed", "unabsorbed_other", "all_except_upgrade" }
    local PUT_MODE_SHORT = {
        unabsorbed = "Непогл.",
        unabsorbed_other = "Непогл.+Чужое",
        all_except_upgrade = "Всё (кр.погл.)",
    }
    local PUT_MODE_LONG = {
        unabsorbed = "Непоглощенные вещи и поглощенные нераспыляемые сеты (остальные поглощенные остаются под ковку)",
        unabsorbed_other = "Непоглощенные + чужое + поглощенные нераспыляемые сеты (остальные поглощенные остаются под ковку)",
        all_except_upgrade = "Вся экипировка, кроме поглощенных предметов (кроме нераспыляемых сетов), серого/белого и наборов",
    }

    local function IsFrameShown(name)
        local f = rawget(_G, name)
        return (type(f) == "table" and type(f.IsShown) == "function" and f:IsShown()) and true or false
    end

    local hookedHideFrames = {}
    local function HookCloseResume(frame)
        if type(frame) == "table" and not hookedHideFrames[frame] and type(frame.HookScript) == "function" then
            hookedHideFrames[frame] = true
            pcall(frame.HookScript, frame, "OnHide", function()
                if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
                    AP:ScheduleItemBankAutoPut(0.30)
                end
            end)
        end
    end

    local function IsBlockedPutWindowOpen()
        local pib = rawget(_G, "PRIME_ItemBank")
        if type(pib) == "table" and type(pib.F) == "table" and type(pib.F.IsShown) == "function" then
            HookCloseResume(pib.F)
            if pib.F:IsShown() then return true end
        end
        local pah = rawget(_G, "PrimeAH")
        if type(pah) == "table" and type(pah.frame) == "table" and type(pah.frame.IsShown) == "function" then
            HookCloseResume(pah.frame)
            if pah.frame:IsShown() then return true end
        end
        local pm = rawget(_G, "PRIME_Morkel")
        if type(pm) == "table" and type(pm.F) == "table" and type(pm.F.IsShown) == "function" then
            HookCloseResume(pm.F)
            if pm.F:IsShown() then return true end
        end
        if IsFrameShown("MerchantFrame") or IsFrameShown("BankFrame") or IsFrameShown("TradeFrame")
           or IsFrameShown("MailFrame") or IsFrameShown("SendMailFrame") or IsFrameShown("AuctionFrame")
           or IsFrameShown("PrimeAuctionFrame") or IsFrameShown("PrimeAuctionHouseFrame") or IsFrameShown("ItemProgressFrame")
           or IsFrameShown("CustomItemProgressFrame") or IsFrameShown("GuildBankFrame")
           or IsFrameShown("MorkelFrame") or IsFrameShown("CustomMorkelFrame") then
            return true
        end
        return false
    end

    local function GetEquipmentSetBagSlots()
        local out = {}
        if type(GetNumEquipmentSets) ~= "function" or type(GetEquipmentSetInfo) ~= "function"
           or type(GetEquipmentSetLocations) ~= "function" then
            return out
        end
        local okN, num = pcall(GetNumEquipmentSets)
        if not okN or not num or num <= 0 then return out end
        for i = 1, num do
            local okI, name = pcall(GetEquipmentSetInfo, i)
            if okI and name then
                local okL, locs = pcall(GetEquipmentSetLocations, name)
                if okL and type(locs) == "table" then
                    for _, loc in pairs(locs) do
                        if type(loc) == "number" and loc > 0 and type(EquipmentManager_UnpackLocation) == "function" then
                            local okU, _, bank, bags, slot, bag = pcall(EquipmentManager_UnpackLocation, loc)
                            if okU and not bank and bags and bag and slot and bag >= 0 and bag <= 4 then
                                out[bag * 100 + slot] = true
                            end
                        end
                    end
                end
            end
        end
        return out
    end

    local nonDeSetCache = {}
    local function IsNonDisenchantableSetItem(eid, link, bag, slot)
        if not eid or eid <= 0 then return false end
        if (AP.IsMorKelItem and AP:IsMorKelItem(eid)) or (AP.MORKEL_ITEMS and AP.MORKEL_ITEMS[eid]) then
            return true
        end
        if nonDeSetCache[eid] ~= nil then
            return nonDeSetCache[eid]
        end
        local t = SS._ibEnsureScanTip and SS._ibEnsureScanTip()
        if not t then return false end
        t:SetOwner(UIParent, "ANCHOR_NONE")
        if t.ClearLines then t:ClearLines() end
        local ok = false
        if bag ~= nil and slot ~= nil and type(t.SetBagItem) == "function" then
            ok = pcall(t.SetBagItem, t, bag, slot)
        end
        if (not ok or ((t.NumLines and t:NumLines()) or 0) == 0) and link and type(t.SetHyperlink) == "function" then
            if t.ClearLines then t:ClearLines() end
            ok = pcall(t.SetHyperlink, t, link)
        end
        if not ok then
            if t.Hide then t:Hide() end
            return false
        end
        local n = (t.NumLines and t:NumLines()) or 0
        if n < 2 then
            if t.Hide then t:Hide() end
            return false
        end
        local noDeGlob = rawget(_G, "ITEM_DISENCHANT_NOT_DISENCHANTABLE")
        local noDeLow = (type(noDeGlob) == "string" and noDeGlob ~= "")
            and ((AP.Norm and AP.Norm(noDeGlob)) or noDeGlob:lower()) or nil
        local hasNoDe, hasSet = false, false
        for i = 1, n do
            local fs = rawget(_G, "AP_IBAutoScanTipTextLeft" .. i)
            local txt = fs and fs.GetText and fs:GetText()
            if txt and txt ~= "" then
                local clean = txt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
                local low = (AP.Norm and AP.Norm(clean)) or clean:lower()
                if (noDeLow and low:find(noDeLow, 1, true))
                   or low:find("распыление невозможно", 1, true)
                   or low:find("нельзя распыл", 1, true)
                   or low:find("cannot be disenchanted", 1, true) then
                    hasNoDe = true
                end
                if clean:find("%(%d+%s*/%s*%d+%)")
                   and not low:find("прочност", 1, true)
                   and not low:find("durability", 1, true) then
                    hasSet = true
                elseif low:find("^комплект%s+%d+") or low:find("^set%s") or clean:lower():find("^set:") then
                    hasSet = true
                end
            end
        end
        if t.Hide then t:Hide() end
        local res = (hasNoDe and hasSet) and true or false
        nonDeSetCache[eid] = res
        return res
    end

    local function ClassifyBagItem(eid, bagForge, sfx, link)
        if eid >= 1702000 and eid <= 1702999 then
            return "cant", false
        end
        local fnNoAtt = rawget(_G, "ATC_NoAttune")
        if type(fnNoAtt) == "function" then
            local okNo, isNo = pcall(fnNoAtt, link or ("item:" .. eid), eid)
            if okNo and isNo then
                return "cant", false
            end
        end
        local fnSrv = rawget(_G, "CustomAttuneItemStatus")
        if type(fnSrv) == "function" then
            local ok, done, cant, _, attun = pcall(fnSrv, eid, bagForge, sfx)
            if ok and attun ~= nil then
                if done then
                    local isUpgrade = (bagForge < 3)
                    if isUpgrade then
                        local ok3, done3 = pcall(fnSrv, eid, 3, sfx)
                        if ok3 and done3 == true then
                            isUpgrade = false
                        else
                            local fnAT = rawget(_G, "CustomAttuneAbsorbedTier")
                            if type(fnAT) == "function" then
                                local okAT, at = pcall(fnAT, eid, sfx)
                                if okAT and type(at) == "number" and at >= 3 then
                                    isUpgrade = false
                                end
                            elseif type(AP.GetItemServerStatus) == "function" then
                                local st = AP:GetItemServerStatus(eid, link)
                                if st and st.isCompleted == true then
                                    isUpgrade = false
                                end
                            end
                        end
                    end
                    return "done", isUpgrade
                end
                if attun == false or cant then
                    return "cant", false
                end
                -- CustomAttuneItemStatus is authoritative; only allow suffix-exact CustomAttuneProgress /
                -- CustomAttuneAbsorbedTier cross-check (NEVER entry-only absSet / serverAbsorbedItems!).
                local fnProg = rawget(_G, "CustomAttuneProgress")
                if type(fnProg) == "function" then
                    local okP, dt = pcall(fnProg, eid, sfx)
                    if okP and type(dt) == "number" and dt >= bagForge then
                        return "done", (dt < 3)
                    end
                end
                local fnAT = rawget(_G, "CustomAttuneAbsorbedTier")
                if type(fnAT) == "function" then
                    local okAT, at = pcall(fnAT, eid, sfx)
                    if okAT and type(at) == "number" and at >= bagForge then
                        return "done", (at < 3)
                    end
                end
                return "need", false
            end
        end
        if type(AP.CanHeroAbsorb) == "function" then
            local usable = AP:CanHeroAbsorb(eid, link)
            if not usable then
                return "cant", false
            end
        end
        if type(AP.GetItemServerStatus) == "function" then
            local st = AP:GetItemServerStatus(eid, link)
            if st and (st.isCompleted or (st.doneTier or -1) >= bagForge) then
                return "done", ((st.doneTier or bagForge) < 3 and not st.isCompleted)
            end
        end
        local srvLoaded = (rawget(_G, "CustomAttuneAbsorbedSet") ~= nil) or (AP.serverAttuneLoaded == true) or (SS.wh and SS.wh.loaded == true)
        if srvLoaded then
            return "need", false
        end
        return "unknown", false
    end

    local function EvaluateIBPutPlan(firstOnly)
        local now = GetTime()
        local ibItems, ibLoaded = {}, false
        if SS._ibGetItems then
            ibItems, ibLoaded = SS._ibGetItems()
            ibItems = ibItems or {}
        end
        local pib = rawget(_G, "PRIME_ItemBank")
        local cap = (type(pib) == "table" and tonumber(pib.cap)) or SS.ib.cap or 0
        if cap > 0 and #ibItems >= cap then
            return { isFull = true, itemCount = #ibItems, cap = cap, eligibleCount = 0, keptUpgrade = 0, stats = {} }
        end

        local mode = AP:GetSetting("ibAutoPutMode") or "unabsorbed"
        local keepSets = (AP:GetSetting("ibPutKeepSets") ~= false)
        local eqSetSlots = keepSets and GetEquipmentSetBagSlots() or {}
        local slotLocs = SS._ibSlotLocs or {}

        local ibExistingKeys = {}
        local ibUnknownSfxEids = {}
        local function MarkIBExisting(list)
            if type(list) ~= "table" then return end
            for _, it in ipairs(list) do
                local ieid = tonumber(it and it.entry)
                if ieid and ieid > 0 then
                    if it._unknownSuffix then
                        ibUnknownSfxEids[ieid] = true
                    else
                        ibExistingKeys[ieid .. ":" .. (tonumber(it.suffix) or 0)] = true
                    end
                end
            end
        end
        MarkIBExisting(ibItems)
        if SS.ib and SS.ib.items and SS.ib.items ~= ibItems then
            MarkIBExisting(SS.ib.items)
        end
        ibPut.recentPutKeys = ibPut.recentPutKeys or {}
        for rk, expAt in pairs(ibPut.recentPutKeys) do
            if (expAt or 0) <= now then
                ibPut.recentPutKeys[rk] = nil
            end
        end
        local seenPutKeys = {}

        local candidates = {}
        local seenWarm = 0
        local needsWarm = false
        local keptUpgrade, keptSets, keptDoneOrCant, keptTimed, keptDup = 0, 0, 0, 0, 0
        for bag = 0, 4 do
            local nSlots = (type(GetContainerNumSlots) == "function" and GetContainerNumSlots(bag)) or 0
            for slot = 1, nSlots do
                local link = (type(GetContainerItemLink) == "function") and GetContainerItemLink(bag, slot)
                if link then
                    local locked = false
                    if type(GetContainerItemInfo) == "function" then
                        local _, _, lck = GetContainerItemInfo(bag, slot)
                        locked = (lck == true or lck == 1)
                    end
                    if not locked then
                        if keepSets and eqSetSlots[bag * 100 + slot] then
                            keptSets = keptSets + 1
                        else
                            local eid = AP.ExtractItemId and AP.ExtractItemId(link)
                            if eid then
                                local name, fullLink, q, ilvl, _, _, _, _, equipLoc
                                if type(GetItemInfo) == "function" then
                                    name, fullLink, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(link)
                                    if not name then
                                        name, fullLink, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(eid)
                                    end
                                end
                                if not name then
                                    if seenWarm < 3 and SS._ibWarmCache then
                                        seenWarm = seenWarm + 1
                                        SS._ibWarmCache("item:" .. eid)
                                    end
                                    needsWarm = true
                                elseif equipLoc and equipLoc ~= "" and slotLocs[equipLoc] then
                                    local sfx = AP.ExtractSuffix and AP.ExtractSuffix(link) or 0
                                    local key = eid .. ":" .. sfx
                                    local slotFailKey = key .. "@" .. bag .. ":" .. slot
                                    if (ibPut.failUntil[key] or 0) <= now and (ibPut.failUntil[slotFailKey] or 0) <= now then
                                        q = tonumber(q) or 0
                                        local bagForge = 0
                                        if q >= 2 then
                                            if type(AP.ResolveBagForgeTier) == "function" then
                                                bagForge = AP:ResolveBagForgeTier(bag, slot, fullLink or link, eid)
                                            else
                                                local forgeEid = (AP.forgeBagEid and AP.forgeBagEid[bag] and AP.forgeBagEid[bag][slot]) or nil
                                                bagForge = (forgeEid and forgeEid ~= eid) and 0
                                                    or ((AP.forgeBag and AP.forgeBag[bag] and AP.forgeBag[bag][slot]) or 0)
                                            end
                                        end
                                        local kind, isUpgrade = ClassifyBagItem(eid, bagForge, sfx, fullLink or link)
                                        local isNonDeSet = (kind == "done")
                                            and IsNonDisenchantableSetItem(eid, fullLink or link, bag, slot) or false
                                        if kind == "done" and not isNonDeSet then
                                            keptUpgrade = keptUpgrade + 1
                                        end

                                        -- Putting BoE items into ItemBank does NOT bind them; absorbed non-set/disenchantable
                                        -- items ALWAYS stay in bags so they remain available for Valdris forge upgrades.
                                        local putOk = false
                                        if q >= 2 and kind ~= "unknown" then
                                            if mode == "unabsorbed" then
                                                putOk = (kind == "need") or (kind == "done" and isNonDeSet)
                                            elseif mode == "unabsorbed_other" then
                                                putOk = (kind == "need") or (kind == "cant") or (kind == "done" and isNonDeSet)
                                            elseif mode == "all_except_upgrade" then
                                                putOk = (kind ~= "done") or isNonDeSet
                                            end
                                        end

                                        if putOk then
                                            if ibExistingKeys[key] or seenPutKeys[key]
                                               or ((ibPut.recentPutKeys[key] or 0) > now)
                                               or ibUnknownSfxEids[eid] then
                                                putOk = false
                                                keptDup = keptDup + 1
                                            end
                                        end

                                        if putOk then
                                            -- Server rejects putting vendor-refundable or raid-tradeable items into ItemBank:
                                            -- check timed lock ONLY on items that actually qualify for transfer!
                                            local isTimedLock = (type(AP.GetItemBankLockRemaining) == "function")
                                                and AP:GetItemBankLockRemaining(bag, slot, fullLink or link, eid)
                                            if isTimedLock then
                                                keptTimed = keptTimed + 1
                                            else
                                                seenPutKeys[key] = true
                                                local candObj = {
                                                    bag = bag,
                                                    slot = slot,
                                                    srvBag = (bag == 0) and 255 or (18 + bag),
                                                    srvSlot = (bag == 0) and (22 + slot) or (slot - 1),
                                                    eid = eid,
                                                    forge = bagForge,
                                                    key = key,
                                                    name = name or ("#" .. eid),
                                                    link = fullLink or link,
                                                }
                                                candidates[#candidates + 1] = candObj
                                                if firstOnly then
                                                    return {
                                                        loaded = ibLoaded,
                                                        isFull = false,
                                                        itemCount = #ibItems,
                                                        cap = cap,
                                                        eligibleCount = 1,
                                                        keptUpgrade = keptUpgrade,
                                                        keptSets = keptSets,
                                                        keptTimed = keptTimed,
                                                        keptDup = keptDup,
                                                        keptOther = keptDoneOrCant,
                                                        needsWarm = needsWarm,
                                                        cand = candObj,
                                                    }
                                                end
                                            end
                                        else
                                            keptDoneOrCant = keptDoneOrCant + 1
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        return {
            loaded = ibLoaded,
            isFull = false,
            itemCount = #ibItems,
            cap = cap,
            eligibleCount = #candidates,
            keptUpgrade = keptUpgrade,
            keptSets = keptSets,
            keptTimed = keptTimed,
            keptDup = keptDup,
            keptOther = keptDoneOrCant,
            needsWarm = needsWarm,
            cand = candidates[1],
        }
    end

    function AP:CanItemBankAutoPutNow(ignoreAutoSetting)
        if SS.bankIncomplete() then return false, "bank_incomplete" end
        if AP.IsValdrisBusy(false, 0) then return false, "valdris" end
        if AP.BankActionBusy("put") then return false, "bank_busy" end
        local now = GetTime()
        if not ignoreAutoSetting then
            if not (AP:GetSetting("ibAutoPut") == true) then
                return false, "disabled"
            end
            if now < (ibPut.manualPauseUntil or 0) then
                return false, "manual_pause"
            end
            if now < (ibPut.fullUntil or 0) then
                return false, "ib_full"
            end
            if AP.IsInCombat() and ibPut.combatBlocked then
                return false, "combat"
            end
            if IsBlockedPutWindowOpen() or (AP.aucEngine and AP.aucEngine.state ~= "IDLE") then
                return false, "window_open"
            end
            if now < (ibPut.cooldownUntil or 0) then
                return false, "cooldown"
            end
        end
        if type(UnitIsDeadOrGhost) == "function" and UnitIsDeadOrGhost("player") then
            return false, "dead"
        end
        if (type(UnitCastingInfo) == "function" and UnitCastingInfo("player"))
           or (type(UnitChannelInfo) == "function" and UnitChannelInfo("player")) then
            return false, "casting"
        end
        if type(CursorHasItem) == "function" and CursorHasItem() then
            return false, "cursor"
        end
        return true, "ok"
    end

    function AP:ScheduleItemBankAutoPut(delay)
        if not (AP:GetSetting("ibAutoPut") == true) then
            ibPut.pending = false
            return false
        end
        ScheduleItemAction(ibPut, GetTime() + (delay or 0.20))
        return true
    end

    function AP:GetItemBankPutSummary(withCounts)
        local now = GetTime()
        local mode = AP:GetSetting("ibAutoPutMode") or "unabsorbed"
        local eligible, keptUpgrade, keptDup = 0, 0, 0
        if withCounts then
            local p = EvaluateIBPutPlan()
            eligible = p.eligibleCount or 0
            keptUpgrade = p.keptUpgrade or 0
            keptDup = p.keptDup or 0
        end
        local ok, reason = AP:CanItemBankAutoPutNow(false)
        return {
            on = (AP:GetSetting("ibAutoPut") == true),
            available = ok,
            reason = reason,
            mode = mode,
            modeLabel = PUT_MODE_SHORT[mode] or mode,
            modeDesc = PUT_MODE_LONG[mode] or "",
            eligibleCount = eligible,
            keptUpgrade = keptUpgrade,
            keptDup = keptDup,
            pauseRemain = math_max(0, math_floor((ibPut.manualPauseUntil or 0) - now + 0.5)),
            countSession = ibPut.countSession or 0,
            lastPutName = ibPut.lastPutName,
            lastError = ibPut.lastError,
        }
    end

    function AP:RunItemBankAutoPut(manual)
        local now = GetTime()
        local canGo, reason = AP:CanItemBankAutoPutNow(manual == true)
        ibPut.lastReason = reason
        if not canGo then
            if AP:GetSetting("ibAutoPut") == true and (reason == "bank_busy" or reason == "manual_pause" or reason == "window_open" or reason == "valdris" or reason == "cursor" or reason == "dead" or reason == "casting" or reason == "cooldown") then
                local d = (reason == "manual_pause") and math_max(0.35, (ibPut.manualPauseUntil or now) - now + 0.15)
                    or ((reason == "cooldown") and math_max(0.35, (ibPut.cooldownUntil or now) - now + 0.10))
                    or ((reason == "casting") and 0.30 or 0.60)
                AP:ScheduleItemBankAutoPut(d)
            end
            return false, reason
        end

        if ibPut.inFlightKey then
            if (now - (ibPut.inFlightAt or 0)) < 2.5 then
                if not manual and AP:GetSetting("ibAutoPut") == true then
                    AP:ScheduleItemBankAutoPut(0.25)
                end
                return false, "in_flight"
            end
            if ibPut.inFlightBag ~= nil and ibPut.inFlightSlot ~= nil then
                ibPut.failUntil[ibPut.inFlightKey .. "@" .. ibPut.inFlightBag .. ":" .. ibPut.inFlightSlot] = now + 10
            else
                ibPut.failUntil[ibPut.inFlightKey] = now + 10
            end
            ibPut.inFlightKey = nil
            ibPut.inFlightBag = nil
            ibPut.inFlightSlot = nil
            -- Server may be cooling down whispers: pause briefly instead of immediately firing another packet
            ibPut.cooldownUntil = now + 2.0
            if not manual and AP:GetSetting("ibAutoPut") == true then
                AP:ScheduleItemBankAutoPut(2.1)
            end
            return false, "timeout"
        end

        -- Respect the server's 250ms global WHISPER addon anti-flood limit across all modules
        if not manual and now < (AP._whisperHoldUntil or 0) then
            AP:ScheduleItemBankAutoPut(math_max(0.08, (AP._whisperHoldUntil or 0) - now + 0.04))
            return false, "whisper_hold"
        end
        local minGap = tonumber(ibPut.minInterval) or 0.28
        if minGap < 0.28 then minGap = 0.28 end
        local lastWhisp = math_max(ibPut.lastTryAt or 0, AP._lastAddonWhispAt or 0)
        if not manual and (now - lastWhisp) < minGap then
            AP:ScheduleItemBankAutoPut(math_max(0.05, minGap - (now - lastWhisp) + 0.01))
            return false, "rate_limit"
        end

        local plan = EvaluateIBPutPlan(true)
        if plan.isFull then
            ibPut.fullUntil = now + 15
            return false, "Банк предметов заполнен (" .. tostring(plan.itemCount) .. "/" .. tostring(plan.cap) .. ")"
        end
        if not plan.cand then
            if plan.needsWarm and (ibPut.warmRetries or 0) < 3 and AP:GetSetting("ibAutoPut") == true then
                ibPut.warmRetries = (ibPut.warmRetries or 0) + 1
                AP:ScheduleItemBankAutoPut(0.60)
            end
            if manual then
                local extraT = ((plan.keptTimed or 0) > 0) and string.format(", возврат/обмен: %d", plan.keptTimed) or ""
                local extraD = ((plan.keptDup or 0) > 0) and string.format(", дубли: %d", plan.keptDup) or ""
                return false, string.format("нет вещей для переноса (оставлено под ковку/вендора: %d, комплекты: %d%s%s)", plan.keptUpgrade or 0, plan.keptSets or 0, extraT, extraD)
            end
            return false, "no_candidates"
        end

        local cand = plan.cand
        local body = cand.srvBag .. ":" .. cand.srvSlot
        local sent = SendAddonWhisp("ACMSG_IB_PUT", body)
        if not sent then
            return false, "send_failed"
        end

        ibPut.warmRetries = 0
        ibPut.inFlightBag = cand.bag
        ibPut.inFlightSlot = cand.slot
        ibPut.inFlightKey = cand.key
        ibPut.inFlightLink = cand.link
        ibPut.inFlightEid = cand.eid
        ibPut.inFlightAt = now
        ibPut.lastTryAt = now
        ibPut.lastError = nil
        ibPut.lastPutName = cand.name
        ibPut.countSession = (ibPut.countSession or 0) + 1

        if AP:GetSetting("ibAutoPut") == true then
            AP:ScheduleItemBankAutoPut(math_max(0.34, (tonumber(ibPut.minInterval) or 0.28) + 0.06))
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_AUTO_PUT")
        return true, "put", cand
    end

    function AP:SetItemBankAutoPut(on)
        local val = (on == true)
        AP:SetSetting("ibAutoPut", val)
        if val then
            ibPut.warmRetries = 0
            ibPut.manualPauseUntil = 0
            ibPut.fullUntil = 0
            ibPut.cooldownUntil = 0
            ibPut.lastError = nil
            ibPut.minInterval = 0.28
            AP:ScheduleItemBankAutoPut(0.20)
        else
            ibPut.pending = false
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_PUT_TOGGLE")
        return val
    end

    function AP:CycleItemBankPutMode()
        local cur = AP:GetSetting("ibAutoPutMode") or "unabsorbed"
        local nxt = PUT_MODE_ORDER[1]
        for i, m in ipairs(PUT_MODE_ORDER) do
            if m == cur then
                nxt = PUT_MODE_ORDER[(i % #PUT_MODE_ORDER) + 1]
                break
            end
        end
        AP:SetSetting("ibAutoPutMode", nxt)
        if AP:GetSetting("ibAutoPut") == true then
            AP:ScheduleItemBankAutoPut(0.10)
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_PUT_MODE")
        return nxt, PUT_MODE_SHORT[nxt], PUT_MODE_LONG[nxt]
    end

    function SS.onIBManualTake()
        ibPut.manualPauseUntil = GetTime() + 15.0
        ibPut.recentPutKeys = {}
    end

    function SS.onIBPutRes(code, text)
        local now = GetTime()
        if code and code ~= 0 then
            local fKey = ibPut.inFlightKey
            local fBag, fSlot, fLink, fEid = ibPut.inFlightBag, ibPut.inFlightSlot, ibPut.inFlightLink, ibPut.inFlightEid
            ibPut.inFlightKey = nil
            ibPut.inFlightBag = nil
            ibPut.inFlightSlot = nil
            ibPut.inFlightLink = nil
            ibPut.inFlightEid = nil
            ibPut.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
            local lowTxt = (type(text) == "string") and (AP.Norm and AP.Norm(text) or text:lower()) or ""
            local isThrErr = (lowTxt ~= "") and (
                lowTxt:find("част", 1, true) or lowTxt:find("подожд", 1, true)
                or lowTxt:find("throttl", 1, true) or lowTxt:find("busy", 1, true)
            )
            if isThrErr and (ibPut.thrRetries or 0) < 4 then
                ibPut.thrRetries = (ibPut.thrRetries or 0) + 1
                ibPut.minInterval = math_min(0.65, math_max((ibPut.minInterval or 0.28) + 0.10, 0.40))
                ibPut.lastTryAt = now
                local waitThr = (ibPut.thrRetries == 1) and 0.65 or ((ibPut.thrRetries == 2) and 1.25 or 2.20)
                ibPut.cooldownUntil = now + waitThr
                if AP:GetSetting("ibAutoPut") == true then
                    AP:ScheduleItemBankAutoPut(waitThr + 0.05)
                end
                AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
                return
            end
            ibPut.thrRetries = 0
            local isTimedErr = (lowTxt ~= "") and (
                lowTxt:find("возврат", 1, true) or lowTxt:find("вернуть", 1, true)
                or lowTxt:find("торговц", 1, true) or lowTxt:find("передать", 1, true)
                or lowTxt:find("refund", 1, true) or lowTxt:find("trade", 1, true)
            )
            if fKey then
                if isTimedErr then
                    local kind = (lowTxt:find("передать", 1, true) or lowTxt:find("trade", 1, true)) and "trade" or "refund"
                    local remSec = 180
                    if type(AP.MarkItemBankLockBlocked) == "function" then
                        remSec = AP:MarkItemBankLockBlocked(fBag, fSlot, fLink, fEid, kind) or 180
                    end
                    local blockSec = math_max(remSec, 180)
                    if fBag ~= nil and fSlot ~= nil then
                        ibPut.failUntil[fKey .. "@" .. fBag .. ":" .. fSlot] = now + blockSec
                    else
                        ibPut.failUntil[fKey] = now + blockSec
                    end
                else
                    ibPut.failStrikes = ibPut.failStrikes or {}
                    local strikes = (ibPut.failStrikes[fKey] or 0) + 1
                    ibPut.failStrikes[fKey] = strikes
                    local backoff = (strikes == 1) and 60 or ((strikes == 2) and 180 or 600)
                    ibPut.failUntil[fKey] = now + backoff
                end
            end
            if lowTxt ~= "" and (lowTxt:find("полн", 1, true) or lowTxt:find("мест", 1, true) or lowTxt:find("full", 1, true)) then
                ibPut.fullUntil = now + 15
            elseif AP.IsInCombat()
                   and lowTxt ~= "" and (lowTxt:find("бою", 1, true) or lowTxt:find("боя", 1, true) or lowTxt:find("combat", 1, true)) then
                ibPut.combatBlocked = true
            elseif AP:GetSetting("ibAutoPut") == true then
                AP:ScheduleItemBankAutoPut(0.18)
            end
        else
            ibPut.thrRetries = 0
            if ibPut.inFlightKey then
                ibPut.recentPutKeys = ibPut.recentPutKeys or {}
                ibPut.recentPutKeys[ibPut.inFlightKey] = now + 8.0
                if ibPut.failStrikes then
                    ibPut.failStrikes[ibPut.inFlightKey] = nil
                end
            end
            ibPut.inFlightKey = nil
            ibPut.inFlightBag = nil
            ibPut.inFlightSlot = nil
            ibPut.inFlightLink = nil
            ibPut.inFlightEid = nil
            ibPut.lastError = nil
            if AP:GetSetting("ibAutoPut") == true then
                local minGap = math_max(0.28, tonumber(ibPut.minInterval) or 0.28)
                local rem = math_max(0.05, minGap - (now - math_max(ibPut.lastTryAt or 0, AP._lastAddonWhispAt or 0)) + 0.01)
                AP:ScheduleItemBankAutoPut(rem)
            end
        end
        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
    end

    function SS.onIBBagUpdate(bagArg)
        if AP.forgeBag and type(GetContainerNumSlots) == "function" and type(GetContainerItemLink) == "function" and AP.ExtractItemId then
            local bMin, bMax = 0, 4
            local bNum = tonumber(bagArg)
            if bNum and bNum >= 0 and bNum <= 4 then
                bMin, bMax = bNum, bNum
            end
            local recentUp = SS.valdris and SS.valdris.recentUpgradedSlot or nil
            local nowT = GetTime()
            for bg = bMin, bMax do
                local fb = AP.forgeBag[bg]
                local fe = AP.forgeBagEid and AP.forgeBagEid[bg]
                if fb or fe then
                    local n = GetContainerNumSlots(bg) or 0
                    for sl = 1, n do
                        if (fb and fb[sl] ~= nil) or (fe and fe[sl] ~= nil) then
                            local lk = GetContainerItemLink(bg, sl)
                            local curEid = lk and AP.ExtractItemId(lk)
                            if (not curEid) or (fe and fe[sl] and fe[sl] ~= curEid) then
                                local ru = recentUp and recentUp[bg .. ":" .. sl] or nil
                                if not (ru and (ru.untilAt or 0) > nowT and ((not curEid) or curEid == ru.eid)) then
                                    if fb then fb[sl] = nil end
                                    if fe then fe[sl] = nil end
                                end
                            end
                        end
                    end
                end
            end
        end
        local clearedInFlight = false
        if ibPut.inFlightKey and ibPut.inFlightBag ~= nil and ibPut.inFlightSlot ~= nil and type(GetContainerItemLink) == "function" then
            local curLk = GetContainerItemLink(ibPut.inFlightBag, ibPut.inFlightSlot)
            if not curLk then
                if ibPut.failStrikes then ibPut.failStrikes[ibPut.inFlightKey] = nil end
                ibPut.inFlightKey = nil
                ibPut.inFlightBag = nil
                ibPut.inFlightSlot = nil
                ibPut.inFlightLink = nil
                ibPut.inFlightEid = nil
                clearedInFlight = true
            end
        end
        if AP:GetSetting("ibAutoPut") == true and not AP.IsValdrisBusy(false, 0) then
            local delay = 0.30
            if clearedInFlight then
                local minGap = math_max(0.28, tonumber(ibPut.minInterval) or 0.28)
                delay = math_max(0.08, minGap - (GetTime() - math_max(ibPut.lastTryAt or 0, AP._lastAddonWhispAt or 0)) + 0.01)
            end
            AP:ScheduleItemBankAutoPut(delay)
        end
    end

    AP:RegisterCallback("SETTINGS_UPDATED", function(_, key, val)
        if key == "ibAutoPut" and val == true then
            AP:ScheduleItemBankAutoPut(0.10)
        end
    end)
end

---------------------------------------------------------------------------
-- 5. Safe ItemBank Duplicate Splitter (ACMSG_IB_SPLIT / ACMSG_IB_SPLITN)
---------------------------------------------------------------------------
do
    local SS = AP.serverSync
    local ibSplit = SS.ibSplit
    local SendSplitWhisp = AP.SendServerWhisp

    local function ResolveIBSplitSkill(pib)
        local sk = (SS.ib and SS.ib.dspSkill) or 0
        if type(pib) == "table" and tonumber(pib.dspSkill) and tonumber(pib.dspSkill) > sk then
            sk = tonumber(pib.dspSkill)
        end
        if SS.dsp and tonumber(SS.dsp.skill) and tonumber(SS.dsp.skill) > sk then
            sk = tonumber(SS.dsp.skill)
        end
        return sk
    end

    local function CheckIBCopyStatus(eid, forge, sfx)
        local fnNoAtt = rawget(_G, "ATC_NoAttune")
        if type(fnNoAtt) == "function" then
            local okNo, isNo = pcall(fnNoAtt, "item:" .. tostring(eid), eid)
            if okNo and isNo then return false, false end
        end
        local fnSrv = rawget(_G, "CustomAttuneItemStatus")
        if type(fnSrv) == "function" then
            local ok, done, cant, _, attun = pcall(fnSrv, eid, forge, sfx)
            if ok and attun ~= nil then
                if cant or attun == false then
                    return false, false
                end
                local isDone = (done == true)
                local isCompleted = isDone and (forge >= 3)
                if isDone and not isCompleted then
                    local ok3, done3 = pcall(fnSrv, eid, 3, sfx)
                    if ok3 and done3 == true then
                        isCompleted = true
                    else
                        local fnAbsT = rawget(_G, "CustomAttuneAbsorbedTier")
                        if type(fnAbsT) == "function" then
                            local okT, tVal = pcall(fnAbsT, eid, sfx)
                            if okT and tonumber(tVal) and tonumber(tVal) >= 3 then
                                isCompleted = true
                            end
                        elseif type(AP.GetItemServerStatus) == "function" then
                            local st = AP:GetItemServerStatus(eid, sfx)
                            if st and st.isCompleted == true then
                                isCompleted = true
                            end
                        end
                    end
                end
                return isDone, isCompleted
            end
        end
        if type(AP.GetItemServerStatus) == "function" then
            local st = AP:GetItemServerStatus(eid, sfx)
            if st then
                local isDone = (st.isCompleted == true) or ((st.doneTier or -1) >= forge)
                local isCompleted = (st.isCompleted == true) or (forge >= 3)
                return isDone, isCompleted
            end
        end
        return false, false
    end

    function AP:GetItemBankSplitPlan(keepForgeCopy)
        if SS.bankIncomplete() then
            return { available = false, reason = "Дождитесь полного списка банка", totalCount = 0, groupCount = 0, keptForge = 0, groups = {} }
        end
        local keep = (keepForgeCopy ~= false)
        local now = GetTime()
        local pib = not SS.ib.fullLoaded and rawget(_G, "PRIME_ItemBank")
        local ibItems = SS.ib.fullLoaded and SS.ib.items
            or (type(pib) == "table" and type(pib.items) == "table" and #pib.items > 0 and pib.items)
        if not ibItems then
            return {
                available = false,
                reason = "Сначала открой Банк предметов (/ibank)",
                totalCount = 0,
                groupCount = 0,
                keptForge = 0,
                groups = {},
            }
        end

        local dspSkill = ResolveIBSplitSkill(pib)
        if dspSkill <= 0 then
            return {
                available = false,
                reason = "Нет навыка «Расщепление эссенций»",
                totalCount = 0,
                groupCount = 0,
                keptForge = 0,
                groups = {},
            }
        end

        local dspBatch = ((type(pib) == "table" and pib.dspBatch == true) or (SS.ib and SS.ib.dspBatch == true)) == true
        local sfxBatch = ((type(pib) == "table" and pib.sfxBatch == true) or (SS.ib and SS.ib.sfxBatch == true)) == true

        local evalList = {}
        local bucketUnsafe = {}
        local bucketKept = {}
        local bucketHasEnchant = {}
        local keepPickByEid = {}

        for _, it in ipairs(ibItems) do
            local eid = tonumber(it and it.entry)
            local guid = tonumber(it and it.guid)
            if eid and guid and eid > 0 and (eid < 1702000 or eid > 1702999) then
                local sfx = tonumber(it.suffix) or 0
                local forge = tonumber(it.forge) or 0
                local dsp = tonumber(it.dsp) or 0
                local bKey = sfxBatch and (eid .. ":" .. sfx) or tostring(eid)
                if (tonumber(it.perm) or 0) > 0 or (tonumber(it.g1) or 0) > 0 or (tonumber(it.g2) or 0) > 0 or (tonumber(it.g3) or 0) > 0 then
                    bucketHasEnchant[bKey] = true
                end
                local isDone, isCompleted = CheckIBCopyStatus(eid, forge, sfx)
                local bl = (type(AP.IsItemBlacklisted) == "function") and AP:IsItemBlacklisted(eid, forge)
                local failed = ((ibSplit.failUntil[guid] or 0) > now)
                if not isDone or bl or failed or dsp <= 0 or dspSkill < dsp then
                    bucketUnsafe[bKey] = true
                else
                    local needKeep = keep and (not isCompleted) and (forge < 3)
                    if needKeep then
                        local keepKey = eid .. ":" .. sfx
                        local cur = keepPickByEid[keepKey]
                        if not cur or forge > cur.forge or (forge == cur.forge and guid < cur.guid) then
                            keepPickByEid[keepKey] = { guid = guid, forge = forge, bKey = bKey }
                        end
                    end
                    evalList[#evalList + 1] = {
                        guid = guid,
                        entry = eid,
                        sfx = sfx,
                        forge = forge,
                        dsp = dsp,
                        bKey = bKey,
                        link = it.link or ("item:" .. eid),
                    }
                end
            end
        end

        local keptGuids = {}
        local keptForge = 0
        for _, kp in pairs(keepPickByEid) do
            keptGuids[kp.guid] = true
            bucketKept[kp.bKey] = (bucketKept[kp.bKey] or 0) + 1
            keptForge = keptForge + 1
        end

        local groupsByKey = {}
        local bucketGroupCount = {}
        local groups = {}
        local totalCount = 0
        for _, rec in ipairs(evalList) do
            if not keptGuids[rec.guid] then
                totalCount = totalCount + 1
                local gKey = rec.entry .. ":" .. rec.sfx .. ":" .. rec.forge
                local g = groupsByKey[gKey]
                if not g then
                    local nm = (type(GetItemInfo) == "function" and GetItemInfo(rec.link)) or ("#" .. rec.entry)
                    g = {
                        entry = rec.entry,
                        sfx = rec.sfx,
                        forge = rec.forge,
                        dsp = rec.dsp,
                        bKey = rec.bKey,
                        name = nm,
                        link = rec.link,
                        guids = {},
                    }
                    groupsByKey[gKey] = g
                    bucketGroupCount[rec.bKey] = (bucketGroupCount[rec.bKey] or 0) + 1
                    groups[#groups + 1] = g
                end
                g.guids[#g.guids + 1] = rec.guid
            end
        end

        for _, g in ipairs(groups) do
            local canBatch = dspBatch and (#g.guids >= 2) and (g.sfx == 0 or sfxBatch)
                and (not bucketUnsafe[g.bKey]) and ((bucketKept[g.bKey] or 0) == 0)
                and (not bucketHasEnchant[g.bKey]) and ((bucketGroupCount[g.bKey] or 0) == 1)
            g.canBatch = canBatch
            if canBatch then
                local cnt = math.min(#g.guids, 250)
                g.batchCount = cnt
                g.sendOp = "ACMSG_IB_SPLITN"
                g.sendBody = sfxBatch
                    and string.format("%d:%d:%d", g.entry, cnt, g.sfx)
                    or string.format("%d:%d", g.entry, cnt)
            else
                g.batchCount = 1
                g.sendOp = "ACMSG_IB_SPLIT"
                g.sendBody = tostring(g.guids[1])
            end
        end

        table.sort(groups, function(a, b)
            if a.canBatch ~= b.canBatch then return a.canBatch end
            if #a.guids ~= #b.guids then return #a.guids > #b.guids end
            return a.entry < b.entry
        end)

        return {
            available = true,
            dspSkill = dspSkill,
            dspBatch = dspBatch,
            sfxBatch = sfxBatch,
            totalCount = totalCount,
            groupCount = #groups,
            keptForge = keptForge,
            groups = groups,
            first = groups[1],
        }
    end

    local SPLIT_FORGE_TAG = {
        [1] = " |cffa335ee[Эпик]|r",
        [2] = " |cffff8000[Легенд.]|r",
        [3] = " |cff00ffcc[Титан]|r",
    }

    function AP:PrintItemBankSplitPlan(keepForgeCopy, maxShow, showCmdHint)
        local sp = self:GetItemBankSplitPlan(keepForgeCopy)
        if not sp.available then
            AP.Print("Разбор дублей: " .. tostring(sp.reason or "?"))
            return sp
        end
        if (sp.totalCount or 0) == 0 then
            AP.Print(string.format("В Банке вещей нет лишних освоенных копий для разбора (под ковку оставлено: %d).", sp.keptForge or 0))
            return sp
        end
        local hint = showCmdHint and " Запуск: /ap ibsplit go | стоп: /ap ibsplit stop" or ""
        AP.Print(string.format("К разбору готово: %d шт. (%d групп; оставлено под ковку: %d).%s",
            sp.totalCount or 0, sp.groupCount or 0, sp.keptForge or 0, hint))
        local limit = tonumber(maxShow) or 25
        local shown = 0
        for i, g in ipairs(sp.groups or {}) do
            if i > limit then break end
            shown = i
            local fullLink
            if type(GetItemInfo) == "function" then
                local _, lk = GetItemInfo(g.link)
                if not lk and g.entry then _, lk = GetItemInfo(g.entry) end
                fullLink = lk
            end
            local disp = fullLink or g.name or g.link or ("#" .. tostring(g.entry))
            local fTag = SPLIT_FORGE_TAG[g.forge or 0] or ""
            local cnt = (type(g.guids) == "table" and #g.guids) or 1
            local cTag = (cnt > 1) and (" |cffffd200x" .. cnt .. "|r") or ""
            AP.Chat(string.format("  %d. %s%s%s", i, disp, fTag, cTag))
        end
        local remGroups = #(sp.groups or {}) - shown
        if remGroups > 0 then
            AP.Chat(string.format("  |cff94a3b8... и еще %d групп (всего %d шт.)|r", remGroups, sp.totalCount or 0))
        end
        return sp
    end

    -- SPLITN addresses an entire variant, so counting groups is insufficient.
    -- Freeze the precise GUIDs shown to the player and compare the unprocessed
    -- remainder after every delay, including throttling and previous receipts.
    local function SplitSelection(plan)
        local approved = {
            snapshotId = SS.ib.snapshotId, revision = SS.ib.revision or 0,
            remaining = plan.totalCount, byGuid = {},
        }
        for _, group in ipairs(plan.groups) do
            local variant = group.entry .. ":" .. group.sfx .. ":" .. group.forge
            for _, guid in ipairs(group.guids) do approved.byGuid[guid] = variant end
        end
        return approved
    end

    local function MatchesSelection(approved, plan)
        if not approved or not plan.available or not SS.ib.fullLoaded or SS.bankIncomplete()
            or approved.snapshotId ~= SS.ib.snapshotId or approved.revision ~= (SS.ib.revision or 0)
            or approved.remaining ~= plan.totalCount then return false end
        for _, group in ipairs(plan.groups) do
            local variant = group.entry .. ":" .. group.sfx .. ":" .. group.forge
            for _, guid in ipairs(group.guids) do
                if approved.byGuid[guid] ~= variant then return false end
            end
        end
        return true
    end

    function AP:StopItemBankSplit(why, waitForResult)
        ibSplit.running = false
        ibSplit.approved = nil
        -- The server cannot cancel an accepted job. Drain it before another bank action.
        if ibSplit.inFlightKind and (waitForResult or why == "user" or why == "combat" or why == "мертв") then
            ibSplit.pending, ibSplit.scheduledAt = true, ibSplit.inFlightAt + 8
            WakeItemDriver()
            AP.Chat("|cff38bdf8[AttuneParser]|r Разбор остановлен. Ждём итог уже отправленной партии.")
            AP:Fire("SERVER_SYNC_UPDATED", "IB_SPLIT_STOP")
            return
        end
        ibSplit.pending = false
        ibSplit.inFlightKind = nil
        ibSplit.inFlightGuid = nil
        ibSplit.inFlightGuids, ibSplit.expected = nil, nil
        ibSplit.inFlightCount = 0
        if why and DEFAULT_CHAT_FRAME then
            local msg = (why == "combat") and "остановлено (бой)"
                or ((why == "user") and "остановлено пользователем" or tostring(why))
            AP.Chat("|cff38bdf8[AttuneParser]|r Расщепление дублей " .. msg .. ".")
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_SPLIT_STOP")
    end

    function AP:RunItemBankSplitStep()
        if not ibSplit.running and not ibSplit.inFlightKind then
            return false, "stopped"
        end
        local now = GetTime()
        if ibSplit.running and AP.IsInCombat() then
            AP:StopItemBankSplit("combat")
            return false, "combat"
        end
        if ibSplit.running and type(UnitIsDeadOrGhost) == "function" and UnitIsDeadOrGhost("player") then
            AP:StopItemBankSplit("мертв")
            return false, "dead"
        end
        if ibSplit.inFlightKind then
            -- IB_DEL is progress, never proof of a successful disenchant.
            -- One cast per item without the perk. Wait for DSP_RES or DSP_MASS.
            local deadline = (ibSplit.inFlightAt or now) + 8
            if now >= deadline then
                AP:StopItemBankSplit("нет подтверждения, проверьте банк и сумки")
                return false, "timeout"
            end
            ibSplit.pending, ibSplit.scheduledAt = true, deadline
            WakeItemDriver()
            return false, "in_flight"
        end
        if (type(UnitCastingInfo) == "function" and UnitCastingInfo("player"))
           or (type(UnitChannelInfo) == "function" and UnitChannelInfo("player")) then
            ibSplit.pending = true
            ibSplit.scheduledAt = now + 0.30
            WakeItemDriver()
            return false, "casting"
        end
        if now < (AP._whisperHoldUntil or 0) then
            ibSplit.pending = true
            ibSplit.scheduledAt = math.max(now + 0.08, (AP._whisperHoldUntil or 0) + 0.04)
            WakeItemDriver()
            return false, "whisper_hold"
        end
        local lastWhisp = math.max(ibSplit.lastTryAt or 0, AP._lastAddonWhispAt or 0)
        if (now - lastWhisp) < 0.34 then
            ibSplit.pending = true
            ibSplit.scheduledAt = lastWhisp + 0.36
            WakeItemDriver()
            return false, "rate_limit"
        end

        if AP.IsValdrisBusy(false, 0) or AP.BankActionBusy("split") then
            AP:StopItemBankSplit("начата другая операция")
            return false, "busy"
        end

        local sp = AP:GetItemBankSplitPlan(ibSplit.keepForgeCopy ~= false)
        if not MatchesSelection(ibSplit.approved, sp) then
            AP:StopItemBankSplit("остановлено. Состав банка или список доступных вещей изменился.")
            return false, "bank_changed"
        end
        if not sp.available or not sp.first then
            local cnt = ibSplit.doneCount or 0
            AP:StopItemBankSplit(cnt > 0 and ("завершено (расщеплено: " .. cnt .. ")") or (sp.reason or "готово"))
            return false, sp.reason or "done"
        end

        local g = sp.first
        local sent = SendSplitWhisp(g.sendOp, g.sendBody)
        if not sent then
            AP:StopItemBankSplit("ошибка отправки")
            return false, "send_failed"
        end

        local sendCnt = g.canBatch and (g.batchCount or #g.guids) or 1
        local flightGuids = {}
        if g.canBatch then
            for i = 1, sendCnt do
                if g.guids[i] then flightGuids[#flightGuids + 1] = g.guids[i] end
            end
        elseif g.guids[1] then
            flightGuids[1] = g.guids[1]
        end
        ibSplit.inFlightKind = g.canBatch and "splitn" or "split"
        ibSplit.inFlightGuid = (not g.canBatch) and g.guids[1] or nil
        ibSplit.expected, ibSplit.removed, ibSplit.withdrawn = {}, 0, false
        for _, guid in ipairs(flightGuids) do ibSplit.expected[guid] = true end
        ibSplit.inFlightGuids = flightGuids
        ibSplit.inFlightCount = sendCnt
        ibSplit.inFlightAt = now
        ibSplit.lastTryAt = now
        ibSplit.pending = true
        ibSplit.scheduledAt = now + (sp.dspBatch and 0.30 or 1.60)
        WakeItemDriver()
        AP:Fire("SERVER_SYNC_UPDATED", "IB_SPLIT_STEP")
        return true, g.canBatch and "splitn" or "split", g
    end

    function AP:StartItemBankSplit(keepForgeCopy, approved)
        if SS.bankIncomplete() or not SS.ib.fullLoaded then
            return false, "Откройте Банк вещей и дождитесь полного списка."
        end
        if AP.BankActionBusy() then return false, "bank_busy" end
        if AP.IsValdrisBusy(false, 0) then return false, "valdris" end
        if AP.IsInCombat() then
            return false, "combat"
        end
        local sp = AP:GetItemBankSplitPlan(keepForgeCopy)
        if not sp.available or (sp.totalCount or 0) == 0 then
            return false, sp.reason or "no_candidates"
        end
        ibSplit.approved = approved or SplitSelection(sp)
        ibSplit.running = true
        ibSplit.keepForgeCopy = (keepForgeCopy ~= false)
        ibSplit.doneCount = 0
        ibSplit.lastError = nil
        ibSplit.inFlightKind = nil
        ibSplit.inFlightGuid = nil
        ibSplit.inFlightGuids, ibSplit.expected = nil, nil
        ibSplit.inFlightCount = 0
        return AP:RunItemBankSplitStep()
    end

    function AP:PromptItemBankSplit(keepForgeCopy)
        if SS.bankIncomplete() or not SS.ib.fullLoaded then
            AP.Chat("|cffffd200[Разбор]|r Откройте Банк вещей и дождитесь полного списка.")
            return false, "bank_incomplete"
        end
        local sp = AP:GetItemBankSplitPlan(keepForgeCopy)
        if not sp.available or (sp.totalCount or 0) == 0 then
            AP.Chat("|cff38bdf8[AttuneParser]|r Расщепление дублей: " .. tostring(sp.reason or ("нет лишних поглощенных копий (под ковку оставлено: " .. tostring(sp.keptForge or 0) .. ")")))
            return false, sp.reason or "no_candidates"
        end
        if _G.StaticPopupDialogs and _G.StaticPopup_Show then
            local approved = SplitSelection(sp)
            local consumed = false
            _G.StaticPopupDialogs["ATTUNEPARSER_IB_SPLIT"] = {
                text = string.format(
                    "Расщепить из Банка вещей: %d шт. (%d групп)?\n\nЗатрагиваются только полностью поглощенные дубли (сохранено копий под ковку до Титанического: %d; ЧС не трогается).",
                    sp.totalCount or 0, sp.groupCount or 0, sp.keptForge or 0
                ),
                button1 = YES or "Расщепить",
                button2 = NO or "Отмена",
                timeout = 0, whileDead = 1, hideOnEscape = 1, showAlert = 1,
                OnAccept = function()
                    if consumed then return end
                    consumed = true
                    if not MatchesSelection(approved, AP:GetItemBankSplitPlan(keepForgeCopy)) then
                        AP.Chat("|cffffd200[AttuneParser]|r Список банка изменился. Проверьте разбор заново.")
                        return
                    end
                    AP:StartItemBankSplit(keepForgeCopy, approved)
                end,
                OnCancel = function() consumed = true end,
            }
            _G.StaticPopup_Show("ATTUNEPARSER_IB_SPLIT")
            return true, "prompt"
        end
        return false, "Не удалось показать подтверждение расщепления."
    end

    function SS.onDisperseResult(kind, done, asked, reason)
        if not ibSplit.inFlightKind or not ibSplit.expected then return end
        if kind ~= ibSplit.inFlightKind then
            -- A refused batch can report a single profession error.
            if done == 0 and kind == "split" then AP:StopItemBankSplit("сервер отклонил расщепление") end
            return
        end
        if kind == "split" and not ibSplit.withdrawn and done > 0 then return end
        if asked ~= ibSplit.inFlightCount or done > ibSplit.removed then
            AP:StopItemBankSplit("результат не совпал с изменениями банка")
            return
        end
        if done ~= asked or reason ~= "" then
            ibSplit.doneCount = (ibSplit.doneCount or 0) + done
            AP:StopItemBankSplit("сервер остановил операцию, расщеплено " .. done .. " из " .. asked)
            return
        end
        local now = GetTime()
        ibSplit.pending = false
        local ackCnt = tonumber(ibSplit.inFlightCount) or 1
        ibSplit.doneCount = (ibSplit.doneCount or 0) + ackCnt
        ibSplit.thrRetries = 0
        ibSplit.inFlightKind = nil
        ibSplit.inFlightGuid = nil
        ibSplit.inFlightGuids, ibSplit.expected = nil, nil
        ibSplit.inFlightCount = 0
        ibSplit.lastError = nil
        if ibSplit.running then
            ibSplit.pending = true
            ibSplit.scheduledAt = now + ((SS.ib and SS.ib.dspBatch) and 0.34 or 1.40)
            WakeItemDriver()
        end
        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
    end

    function SS.onIBSplitRes(code, text)
        if not ibSplit.inFlightKind then return end
        if code == 0 then
            if text == "split" and ibSplit.inFlightKind == "split" then ibSplit.withdrawn = true end
            return
        end
        local now = GetTime()
        if code and code ~= 0 then
            local fGuid = ibSplit.inFlightGuid
            local fGuids = ibSplit.inFlightGuids
            local lowS = (type(text) == "string") and (AP.Norm and AP.Norm(text) or text:lower()) or ""
            local isThrS = (lowS ~= "") and (lowS:find("част", 1, true) or lowS:find("подожд", 1, true) or lowS:find("throttl", 1, true) or lowS:find("busy", 1, true))
            ibSplit.inFlightKind = nil
            ibSplit.inFlightGuid = nil
            ibSplit.inFlightGuids = nil
            ibSplit.inFlightCount = 0
            if isThrS and ibSplit.running and (ibSplit.thrRetries or 0) < 3 then
                ibSplit.thrRetries = (ibSplit.thrRetries or 0) + 1
                ibSplit.pending = true
                ibSplit.scheduledAt = now + 0.55
                WakeItemDriver()
                AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
                return
            end
            ibSplit.thrRetries = 0
            if fGuid then
                ibSplit.failUntil[fGuid] = now + 30
            end
            if type(fGuids) == "table" then
                for _, fg in ipairs(fGuids) do
                    ibSplit.failUntil[fg] = now + 30
                end
            end
            ibSplit.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
            AP:StopItemBankSplit("отклонен: " .. ibSplit.lastError)
            return
        end
    end

end

AP.ModuleLoaded("ItemBank", 2)
