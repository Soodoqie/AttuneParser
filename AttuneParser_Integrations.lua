-- AttuneParser_Integrations.lua - Тесная интеграция с Путеводителем по приключениям (EJ),
-- самодостаточный помощник аукциона (PrimeAH + 3.3.5) и оповещения обмена (Trade).
local AP = rawget(_G, "AttuneParser")
if not AP then return end

AP._hasStandaloneUI = true
AP._hasStandaloneAuctionUI = true
AP._hasStandaloneTradeAlert = true

local PS = AP.Skin

local QUAL_HEX = {
    [0] = "|cff9d9d9d",
    [1] = "|cffffffff",
    [2] = "|cff1eff00",
    [3] = "|cff0070dd",
    [4] = "|cffa335ee",
    [5] = "|cffff8000",
}

local function ItemColorName(it)
    local qCol = QUAL_HEX[(it and it.quality) or 2] or "|cffffffff"
    return qCol .. tostring((it and it.name) or ("Предмет #" .. tostring(it and it.itemId or "?"))) .. "|r"
end

---------------------------------------------------------------------------
-- 1. Путеводитель по приключениям (EncounterJournal): API, оверлей, метки лута
---------------------------------------------------------------------------
do
    local ejCache = { built = false, byZoneId = {}, byEjId = {}, entries = {} }
    local ejOverlay
    local pendingOpen = nil
    local hookInstalled = false
    local badgeTimer = 0
    local UpdateEJLootBadges

    local function SafeCall(fn, ...)
        if type(fn) ~= "function" then return false end
        return pcall(fn, ...)
    end

    local function BuildEJIndex(force)
        if ejCache.built and not force then return #ejCache.entries > 0 end
        local getNumTiers = rawget(_G, "EJ_GetNumTiers")
        local selTier = rawget(_G, "EJ_SelectTier")
        local curTierFn = rawget(_G, "EJ_GetCurrentTier")
        local getInstByIdx = rawget(_G, "EJ_GetInstanceByIndex")
        if type(getInstByIdx) ~= "function" then return false end

        local prevTier = nil
        if type(curTierFn) == "function" then
            local ok, t = pcall(curTierFn)
            if ok and t then prevTier = t end
        end

        ejCache.byZoneId = {}
        ejCache.byEjId = {}
        ejCache.entries = {}

        local numTiers = 3
        if type(getNumTiers) == "function" then
            local ok, nt = pcall(getNumTiers)
            if ok and nt and nt > 0 then numTiers = nt end
        end

        for tier = 1, numTiers do
            if type(selTier) == "function" then pcall(selTier, tier) end
            for _, isRaid in ipairs({ false, true }) do
                for idx = 1, 60 do
                    local ok, ejId, name, _, _, _, _, areaMapId = pcall(getInstByIdx, idx, isRaid)
                    if not ok or not ejId then break end
                    local zid = AP:FindZoneByName(name, isRaid)
                    local rec = {
                        ejId = ejId,
                        name = name,
                        isRaid = isRaid,
                        tier = tier,
                        areaMapId = areaMapId,
                        zoneId = zid,
                    }
                    table.insert(ejCache.entries, rec)
                    ejCache.byEjId[ejId] = rec
                    if zid and not ejCache.byZoneId[zid] then
                        ejCache.byZoneId[zid] = rec
                    end
                end
            end
        end

        if prevTier and type(selTier) == "function" then
            pcall(selTier, prevTier)
        end
        if #ejCache.entries > 0 then
            ejCache.built = true
        end
        return ejCache.built
    end

    local function ExtractEJText(obj)
        if not obj or type(obj) ~= "table" then return nil end
        if type(obj.GetText) == "function" then
            local ok, txt = pcall(obj.GetText, obj)
            if ok and type(txt) == "string" and txt ~= "" then return txt end
        end
        return nil
    end

    function AP:GetCurrentEJContext()
        local ej = rawget(_G, "EncounterJournal")
        if not ej or not ej:IsShown() then
            return { open = false }
        end
        if (ej.instanceSelect and ej.instanceSelect.IsShown and ej.instanceSelect:IsShown())
            or (ej.encounter and ej.encounter.IsShown and not ej.encounter:IsShown()) then
            return { open = true }
        end
        BuildEJIndex(false)

        local ejId = tonumber(ej.instanceID)
        if (not ejId) and ej.encounter then
            ejId = tonumber(ej.encounter.instanceID)
        end
        if (not ejId) and type(ej.instance) == "table" then
            ejId = tonumber(ej.instance.instanceID)
        end

        local rec = ejId and ejCache.byEjId[ejId] or nil
        local zid = rec and rec.zoneId or nil
        local zName = rec and rec.name or nil

        if not zid then
            local titleCandidates = {}
            if ej.encounter and ej.encounter.instance then
                table.insert(titleCandidates, ExtractEJText(ej.encounter.instance.title))
                table.insert(titleCandidates, ExtractEJText(ej.encounter.instance.Title))
            end
            if ej.encounter and ej.encounter.info then
                table.insert(titleCandidates, ExtractEJText(ej.encounter.info.instanceTitle))
            end
            if ej.instanceSelect and ej.instanceSelect.bg and ej.instanceSelect.title then
                table.insert(titleCandidates, ExtractEJText(ej.instanceSelect.title))
            end
            local navBar = rawget(_G, "EncounterJournalNavBar")
            if navBar and navBar.navList and type(navBar.navList) == "table" and navBar.navList[2] then
                table.insert(titleCandidates, ExtractEJText(navBar.navList[2]))
            end
            for _, cand in ipairs(titleCandidates) do
                if cand and cand ~= "" then
                    local fz, zMeta = AP:FindZoneByName(cand)
                    if fz then
                        zid = fz
                        zName = (zMeta and zMeta.name) or cand
                        break
                    end
                end
            end
        end

        if zid and not zName then
            local zMeta = AP.Data and AP.Data.Zones and AP.Data.Zones[zid]
            zName = zMeta and zMeta.name or ("Зона " .. zid)
        end

        return {
            open = true,
            ejId = ejId,
            zoneId = zid,
            zoneName = zName,
            rec = rec,
        }
    end

    local function WalkEJWidgets(root, fn, depth, seen)
        if not root then return end
        seen = seen or {}
        if seen[root] then return end
        seen[root] = true
        depth = depth or 0
        if depth > 10 then return end
        local okVis, vis = pcall(root.IsVisible, root)
        if not okVis or not vis then return end
        if fn(root) == true then return true end
        local okC, kids = pcall(function() return { root:GetChildren() } end)
        if okC and type(kids) == "table" then
            for _, ch in ipairs(kids) do
                if WalkEJWidgets(ch, fn, depth + 1, seen) then return true end
            end
        end
        return false
    end

    local function ExtractButtonText(btn)
        if not btn then return "" end
        local parts = {}
        if type(btn.GetText) == "function" then
            local ok, t = pcall(btn.GetText, btn)
            if ok and type(t) == "string" and t ~= "" then table.insert(parts, t) end
        end
        if type(btn.GetRegions) == "function" then
            local okR, regs = pcall(function() return { btn:GetRegions() } end)
            if okR and type(regs) == "table" then
                for _, rg in ipairs(regs) do
                    if rg and type(rg.GetObjectType) == "function" and rg:GetObjectType() == "FontString" and type(rg.GetText) == "function" then
                        local okT, rt = pcall(rg.GetText, rg)
                        if okT and type(rt) == "string" and rt ~= "" then table.insert(parts, rt) end
                    end
                end
            end
        end
        if type(btn.Text) == "table" and type(btn.Text.GetText) == "function" then
            local okT, rt = pcall(btn.Text.GetText, btn.Text)
            if okT and type(rt) == "string" and rt ~= "" then table.insert(parts, rt) end
        end
        if type(btn.text) == "table" and type(btn.text.GetText) == "function" then
            local okT, rt = pcall(btn.text.GetText, btn.text)
            if okT and type(rt) == "string" and rt ~= "" then table.insert(parts, rt) end
        end
        local bNm = type(btn.GetName) == "function" and btn:GetName() or nil
        if bNm then
            local txObj = rawget(_G, bNm .. "Text")
            if txObj and type(txObj.GetText) == "function" then
                local okT, rt = pcall(txObj.GetText, txObj)
                if okT and type(rt) == "string" and rt ~= "" then table.insert(parts, rt) end
            end
        end
        if type(btn.title) == "table" and type(btn.title.GetText) == "function" then
            local okT, rt = pcall(btn.title.GetText, btn.title)
            if okT and type(rt) == "string" and rt ~= "" then table.insert(parts, rt) end
        end
        if type(btn.name) == "table" and type(btn.name.GetText) == "function" then
            local okT, rt = pcall(btn.name.GetText, btn.name)
            if okT and type(rt) == "string" and rt ~= "" then table.insert(parts, rt) end
        end
        return table.concat(parts, " ")
    end

    local function DiffTextMatches(txt, wantPlayers, wantHeroic)
        local n = AP.Norm(txt or "")
        if n == "" then return false end
        if wantPlayers and not n:find(tostring(wantPlayers), 1, true) then
            return false
        end
        local looksHeroic = (n:find("гер", 1, true) ~= nil) or (n:find("hero", 1, true) ~= nil)
        if wantHeroic == true then
            return looksHeroic
        elseif wantHeroic == false then
            return not looksHeroic
        end
        return true
    end

    local function FindEJDifficultyButtons(ej)
        local list, seen = {}, {}
        local function AddBtn(b)
            if b and not seen[b] and b.IsVisible and b:IsVisible() then
                seen[b] = true
                table.insert(list, b)
            end
        end
        AddBtn(rawget(_G, "EncounterJournalEncounterFrameInfoDifficulty"))
        AddBtn(rawget(_G, "EncounterJournalEncounterFrameInstanceDifficulty"))
        if ej and ej.encounter and ej.encounter.info then AddBtn(ej.encounter.info.difficulty) end
        if ej and ej.encounter and ej.encounter.instance then AddBtn(ej.encounter.instance.difficulty) end
        WalkEJWidgets(ej, function(w)
            if w and type(w.GetObjectType) == "function" and w:GetObjectType() == "Button" then
                local nm = (type(w.GetName) == "function" and w:GetName()) or ""
                local low = AP.Norm(ExtractButtonText(w))
                if nm:find("Difficulty", 1, true) or low:find("обыч", 1, true) or low:find("героич", 1, true) or low:find("игрок", 1, true) then
                    AddBtn(w)
                end
            end
        end)
        return list
    end

    local function FindEJDifficultyButton(ej)
        return FindEJDifficultyButtons(ej)[1]
    end

    local function GetValidEJDiffIDs()
        local isValidFn = rawget(_G, "EJ_IsValidInstanceDifficulty")
        local out = {}
        for _, did in ipairs({ 6, 5, 4, 3, 2, 1, 16, 15, 14 }) do
            if type(isValidFn) == "function" then
                local ok, valid = pcall(isValidFn, did)
                if ok and valid then table.insert(out, did) end
            end
        end
        if #out == 0 then
            out = { 6, 5, 4, 3, 2, 1 }
        end
        return out
    end

    local function ResolveTargetDiffIntent(zoneId, itemId, diffMask)
        if not itemId then return nil, nil, nil end
        local dTag = AP.GetItemDiffTag and AP:GetItemDiffTag(itemId, zoneId, diffMask, true) or ""
        if dTag == "" then return nil, nil, nil end
        local wantPlayers = dTag:find("25", 1, true) and 25 or (dTag:find("10", 1, true) and 10 or nil)
        local wantHeroic = nil
        if dTag:find("гер", 1, true) ~= nil or dTag:find("Героич", 1, true) ~= nil then
            wantHeroic = true
        elseif dTag:find("об", 1, true) ~= nil or dTag:find("Обыч", 1, true) ~= nil then
            wantHeroic = false
        end

        local isValidFn = rawget(_G, "EJ_IsValidInstanceDifficulty")
        local getDiffInfoFn = rawget(_G, "GetDifficultyInfo")
        local ejGetDiffInfoFn = rawget(_G, "EJ_GetDifficultyInfo")
        local targetId = nil

        if type(ejGetDiffInfoFn) == "function" or type(getDiffInfoFn) == "function" then
            local isRaidHint = (wantPlayers == 10 or wantPlayers == 25) and true or false
            for _, did in ipairs(GetValidEJDiffIDs()) do
                local ok, dName, _, isH
                if type(ejGetDiffInfoFn) == "function" then
                    ok, dName, isH = pcall(ejGetDiffInfoFn, did, isRaidHint)
                    if ok and type(dName) == "table" then
                        isH = dName.isHeroic
                        dName = dName.name
                    end
                end
                if (not ok or type(dName) ~= "string" or dName == "") and type(getDiffInfoFn) == "function" then
                    ok, dName, _, isH = pcall(getDiffInfoFn, did)
                end
                if ok and type(dName) == "string" and dName ~= "" then
                    local nmMatch = DiffTextMatches(dName, wantPlayers, wantHeroic)
                    if nmMatch and (wantHeroic == nil or isH == wantHeroic or (dName:find("гер", 1, true) ~= nil) == wantHeroic) then
                        targetId = did
                        break
                    end
                end
            end
        end

        if not targetId then
            -- Prime 3.3.5 uses raid difficulties 1=10N, 2=25N, 3=10H, 4=25H (never 5/6); retail uses 3=10N, 4=25N, 5=10H, 6=25H.
            local isRetailRaid = (type(isValidFn) == "function") and (
                select(2, pcall(isValidFn, 5)) == true
                or select(2, pcall(isValidFn, 6)) == true
            )
            if wantPlayers == 25 and wantHeroic == true then
                targetId = isRetailRaid and 6 or 4
            elseif wantPlayers == 10 and wantHeroic == true then
                targetId = isRetailRaid and 5 or 3
            elseif wantPlayers == 25 and wantHeroic == false then
                targetId = isRetailRaid and 4 or 2
            elseif wantPlayers == 10 and wantHeroic == false then
                targetId = isRetailRaid and 3 or 1
            elseif wantHeroic == true then
                targetId = 2
            elseif wantHeroic == false then
                targetId = 1
            end
        end
        return targetId, wantPlayers, wantHeroic
    end

    local function TriggerButtonMenu(btn)
        if not btn then return false end
        if type(btn.Click) == "function" then pcall(btn.Click, btn) end
        local dd1 = rawget(_G, "DropDownList1")
        if dd1 and dd1:IsShown() then return true end
        local bName = (type(btn.GetName) == "function") and btn:GetName() or nil
        local subBtn = btn.Button or (bName and rawget(_G, bName .. "Button"))
        if subBtn and type(subBtn.Click) == "function" then
            pcall(subBtn.Click, subBtn)
            dd1 = rawget(_G, "DropDownList1")
            if dd1 and dd1:IsShown() then return true end
        end
        local onMD = btn.GetScript and btn:GetScript("OnMouseDown")
        if type(onMD) == "function" then pcall(onMD, btn, "LeftButton") end
        dd1 = rawget(_G, "DropDownList1")
        return (dd1 and dd1:IsShown()) and true or false
    end

    local function ApplyEJDifficultyID(ej, diffId, wantPlayers, wantHeroic)
        if diffId then
            local setDiff = rawget(_G, "EJ_SetDifficulty")
            local ejSetDiff = rawget(_G, "EncounterJournal_SetDifficulty")
            local selDiff = rawget(_G, "EncounterJournal_SelectDifficulty")
            local updDiff = rawget(_G, "EncounterJournal_UpdateDifficulty")
            local lootUpd = rawget(_G, "EncounterJournal_LootUpdate")
            if type(setDiff) == "function" then pcall(setDiff, diffId) end
            if type(ejSetDiff) == "function" then pcall(ejSetDiff, diffId) end
            if type(selDiff) == "function" then
                pcall(selDiff, nil, diffId)
                local getDiff = rawget(_G, "EJ_GetDifficulty")
                local curD = nil
                if type(getDiff) == "function" then
                    local okG, dVal = pcall(getDiff)
                    if okG then curD = dVal end
                end
                if curD ~= diffId then
                    pcall(selDiff, diffId)
                end
            end
            if type(updDiff) == "function" then pcall(updDiff, diffId) end
            if type(lootUpd) == "function" then pcall(lootUpd) end
        end

        if (wantPlayers or wantHeroic ~= nil) and not (InCombatLockdown and InCombatLockdown()) then
            for _, dbBtn in ipairs(FindEJDifficultyButtons(ej)) do
                local curTxt = ExtractButtonText(dbBtn)
                if not DiffTextMatches(curTxt, wantPlayers, wantHeroic) then
                    if TriggerButtonMenu(dbBtn) then
                        for listIdx = 1, 2 do
                            local dd = rawget(_G, "DropDownList" .. listIdx)
                            if dd and dd:IsShown() then
                                for bi = 1, 16 do
                                    local itemBtn = rawget(_G, "DropDownList" .. listIdx .. "Button" .. bi)
                                    if itemBtn and itemBtn:IsShown() then
                                        local bTxt = ExtractButtonText(itemBtn)
                                        if DiffTextMatches(bTxt, wantPlayers, wantHeroic) then
                                            if type(itemBtn.Click) == "function" then pcall(itemBtn.Click, itemBtn) end
                                            break
                                        end
                                    end
                                end
                            end
                        end
                        if type(_G.CloseDropDownMenus) == "function" then
                            pcall(_G.CloseDropDownMenus)
                        end
                    end
                    if DiffTextMatches(ExtractButtonText(dbBtn), wantPlayers, wantHeroic) then
                        break
                    end
                end
            end
        end
    end

    local function ClearEJClassFilter(ej)
        local setFilter = rawget(_G, "EJ_SetLootFilter")
        local resetFilter = rawget(_G, "EJ_ResetLootFilter")
        -- On Prime 3.3.5, EJ_ResetLootFilter re-applies the player's own class filter; EJ_SetLootFilter(0) clears it.
        if type(setFilter) == "function" then
            pcall(setFilter, 0, 0)
        elseif type(resetFilter) == "function" then
            pcall(resetFilter)
        end

        local clearFrame = rawget(_G, "EncounterJournalEncounterFrameInfoLootScrollFrameClassFilterClearFrame")
            or (ej and ej.encounter and ej.encounter.info and ej.encounter.info.lootScroll and ej.encounter.info.lootScroll.classClearFilter)
        local function ClickBtnOrMouse(b)
            if not b then return false end
            if type(b.Click) == "function" then pcall(b.Click, b); return true end
            local onUp = b.GetScript and b:GetScript("OnMouseUp")
            if type(onUp) == "function" then pcall(onUp, b, "LeftButton"); return true end
            return false
        end

        local function ClickClearChildren(frm)
            if not frm or (frm.IsVisible and not frm:IsVisible()) then return false end
            if frm.GetObjectType and frm:GetObjectType() == "Button" then
                return ClickBtnOrMouse(frm)
            end
            for _, fn in ipairs({ frm.exitButton, frm.clearButton, frm.ExitButton, frm.ClearButton, frm.close, frm.CloseButton }) do
                if ClickBtnOrMouse(fn) then return true end
            end
            local okC, kids = pcall(function() return { frm:GetChildren() } end)
            if okC and type(kids) == "table" then
                for _, ch in ipairs(kids) do
                    if ch and ch.GetObjectType and ch:GetObjectType() == "Button" then
                        if ClickBtnOrMouse(ch) then return true end
                    end
                end
            end
            return false
        end

        if not ClickClearChildren(clearFrame) and ej then
            WalkEJWidgets(ej, function(w)
                local txt = AP.Norm(ExtractButtonText(w))
                local nm = (type(w.GetName) == "function" and w:GetName()) or ""
                if nm:find("ClassFilter", 1, true) or txt:find("фильтр по классу", 1, true) or txt:find("class filter", 1, true) then
                    if ClickClearChildren(w) then return true end
                end
            end)
        end
        if type(_G.EncounterJournal_LootUpdate) == "function" then
            pcall(_G.EncounterJournal_LootUpdate)
        end
    end

    local function ExtractEncounterEntry(getNumEnc, eIdx, ejId)
        local r = { pcall(getNumEnc, eIdx) }
        if (not r[1]) or (#r < 2) then
            r = { pcall(getNumEnc, eIdx, ejId) }
        end
        if not r[1] or not r[2] then return nil, nil end
        local eName, eId = nil, nil
        for k = 2, 7 do
            local v = r[k]
            if (not eName) and type(v) == "string" and v ~= "" and not v:find("^|H") and not v:find("^Interface\\") then
                eName = v
            elseif (not eId) and type(v) == "number" and v > 0 then
                eId = v
            end
        end
        return eId, eName
    end

    local function CheckLootMatchesItem(getLoot, lIdx, itemId)
        local r = { pcall(getLoot, lIdx) }
        if not r[1] then return false end
        if type(r[2]) == "table" then
            local t = r[2]
            local lid = tonumber(t.itemID or t.itemId) or (t.link and AP.ExtractItemId(t.link))
            return lid == itemId
        end
        for k = 2, 8 do
            local v = r[k]
            if type(v) == "number" and v == itemId then
                return true
            elseif type(v) == "string" and v:find("item:" .. itemId, 1, true) then
                if AP.ExtractItemId(v) == itemId then return true end
            end
        end
        return false
    end

    local function ScanEncountersForItem(itemId, ejId)
        local getNumEnc = rawget(_G, "EJ_GetEncounterInfoByIndex")
        local selEnc = rawget(_G, "EJ_SelectEncounter")
        local getNumLoot = rawget(_G, "EJ_GetNumLoot")
        local getLoot = rawget(_G, "EJ_GetLootInfoByIndex")
        if type(getNumEnc) ~= "function" then return nil, nil end

        local list = {}
        local nameByEncId = {}
        for eIdx = 1, 35 do
            local encId, encName = ExtractEncounterEntry(getNumEnc, eIdx, ejId)
            if not encId then break end
            list[#list + 1] = { encId = encId, encName = encName }
            nameByEncId[encId] = encName
            if type(selEnc) == "function" and type(getNumLoot) == "function" and type(getLoot) == "function" then
                pcall(selEnc, encId)
                local okN, nLoot = pcall(getNumLoot)
                if okN and nLoot and nLoot > 0 then
                    for lIdx = 1, nLoot do
                        if CheckLootMatchesItem(getLoot, lIdx, itemId) then
                            return encId, encName
                        end
                    end
                end
            end
        end
        -- Prime 3.3.5 EJ has no EJ_SelectEncounter; EJ_GetLootInfoByIndex returns (itemID, encounterID, name, ...) across the selected instance.
        if type(selEnc) ~= "function" and type(getNumLoot) == "function" and type(getLoot) == "function" then
            local okN, nLoot = pcall(getNumLoot)
            if okN and nLoot and nLoot > 0 then
                for lIdx = 1, nLoot do
                    if CheckLootMatchesItem(getLoot, lIdx, itemId) then
                        local r = { pcall(getLoot, lIdx) }
                        local foundEncId = nil
                        if r[1] then
                            if type(r[2]) == "table" then
                                foundEncId = tonumber(r[2].encounterID or r[2].encounterId)
                            else
                                foundEncId = tonumber(r[3])
                            end
                        end
                        if foundEncId and foundEncId > 0 then
                            return foundEncId, nameByEncId[foundEncId], list
                        end
                    end
                end
            end
        end
        return nil, nil, list
    end

    local function OpenLootTabInEJ(ej)
        if type(_G.EncounterJournal_ShowLootTab) == "function" then
            pcall(_G.EncounterJournal_ShowLootTab)
        end
        if type(_G.EncounterJournal_SetTab) == "function" then
            pcall(_G.EncounterJournal_SetTab, 2)
        end
        local lt = rawget(_G, "EncounterJournalEncounterFrameInfoLootTab")
            or (ej and ej.encounter and ej.encounter.info and ej.encounter.info.lootTab)
        if lt and type(lt.Click) == "function" then
            pcall(lt.Click, lt)
            return true
        end
        WalkEJWidgets(ej, function(w)
            if w and type(w.GetObjectType) == "function" and w:GetObjectType() == "Button" then
                local nm = (type(w.GetName) == "function" and w:GetName()) or ""
                local txt = AP.Norm(ExtractButtonText(w))
                if nm:find("LootTab", 1, true) or txt == "добыча" or txt == "loot" then
                    if type(w.Click) == "function" then pcall(w.Click, w) end
                    return true
                end
            end
        end)
        return false
    end

    local function ClickBossButtonInEJ(ej, bossNameNorm)
        if not ej or not bossNameNorm or bossNameNorm == "" then return false end
        local clicked = false
        WalkEJWidgets(ej, function(w)
            if w and type(w.GetObjectType) == "function" and w:GetObjectType() == "Button" then
                local nm = (type(w.GetName) == "function" and w:GetName()) or ""
                if not nm:find("Tab", 1, true) and not nm:find("Difficulty", 1, true) and not nm:find("Close", 1, true) then
                    local txt = AP.Norm(ExtractButtonText(w))
                    if txt ~= "" and (txt == bossNameNorm or txt:find(bossNameNorm, 1, true) or bossNameNorm:find(txt, 1, true)) then
                        if type(w.Click) == "function" then
                            pcall(w.Click, w)
                            clicked = true
                            return true
                        end
                    end
                end
            end
        end)
        return clicked
    end

    local function FindAndFocusBossForItem(ej, rec, zoneId, itemId, diffMask)
        local targetDiffId, wantPlayers, wantHeroic = ResolveTargetDiffIntent(zoneId, itemId, diffMask)
        ApplyEJDifficultyID(ej, targetDiffId, wantPlayers, wantHeroic)
        ClearEJClassFilter(ej)

        local encId, encName, encList = ScanEncountersForItem(itemId, rec and rec.ejId)
        local usedDiffId = targetDiffId

        if not encId then
            local setDiff = rawget(_G, "EJ_SetDifficulty")
            for _, altId in ipairs(GetValidEJDiffIDs()) do
                if altId ~= targetDiffId and type(setDiff) == "function" then
                    pcall(setDiff, altId)
                    local e2, n2 = ScanEncountersForItem(itemId, rec and rec.ejId)
                    if e2 then
                        encId, encName, usedDiffId = e2, n2, altId
                        break
                    end
                end
            end
            if not encId and targetDiffId then
                ApplyEJDifficultyID(ej, targetDiffId, wantPlayers, wantHeroic)
            end
        end

        if (not encId) and type(rawget(_G, "EJ_SetSearch")) == "function" and type(rawget(_G, "EJ_GetNumSearchResults")) == "function" and type(rawget(_G, "EJ_GetSearchResult")) == "function" then
            local info = AP:GetItemInfo(itemId)
            local qName = info and info.name
            if qName and qName ~= "" then
                pcall(_G.EJ_SetSearch, qName)
                local okS, cnt = pcall(_G.EJ_GetNumSearchResults)
                if okS and cnt and cnt > 0 then
                    for si = 1, math.min(20, cnt) do
                        local r = { pcall(_G.EJ_GetSearchResult, si) }
                        if r[1] then
                            local sType = tonumber(r[3])
                            local sInst = tonumber(r[5])
                            local matchedItem = false
                            if sType == nil or sType == 0 then
                                for k = 2, 8 do
                                    if r[k] == itemId or (type(r[k]) == "string" and AP.ExtractItemId(r[k]) == itemId) then
                                        matchedItem = true
                                        break
                                    end
                                end
                            end
                            if matchedItem and (not rec or not rec.ejId or not sInst or sInst == rec.ejId) then
                                local sEnc = tonumber(r[6])
                                if sEnc and sEnc > 0 then
                                    encId = sEnc
                                    break
                                end
                            end
                        end
                    end
                end
                if type(_G.EJ_ClearSearch) == "function" then pcall(_G.EJ_ClearSearch) end
            end
        end

        if (not encId) and type(AP.GetItemSources) == "function" then
            local src = AP:GetItemSources(itemId)
            for _, sc in ipairs((src and src.list) or {}) do
                if sc.st == 1 and sc.name and sc.name ~= "" then
                    local q = AP.Norm(sc.name)
                    if encList then
                        for _, ec in ipairs(encList) do
                            local en = AP.Norm(ec.encName or "")
                            if en ~= "" and (en == q or en:find(q, 1, true) or q:find(en, 1, true)) then
                                encId, encName = ec.encId, ec.encName
                                break
                            end
                        end
                    end
                    if not encId then
                        encName = sc.name
                    end
                    if encId then break end
                end
            end
        end

        if usedDiffId then
            ApplyEJDifficultyID(ej, usedDiffId, wantPlayers, wantHeroic)
        end

        local openedBoss = false
        if encId then
            local selEnc = rawget(_G, "EJ_SelectEncounter")
            local dispEnc = rawget(_G, "EncounterJournal_DisplayEncounter")
            local openFn = rawget(_G, "EncounterJournal_OpenJournal")
            if type(selEnc) == "function" then pcall(selEnc, encId) end
            if type(dispEnc) == "function" then
                pcall(dispEnc, encId)
                openedBoss = true
            elseif type(openFn) == "function" then
                pcall(openFn, usedDiffId or -1, rec and rec.ejId, encId, nil, nil, itemId, rec and rec.tier)
                openedBoss = true
            end
        end

        local infoShown = ej and ej.encounter and ej.encounter.info and ej.encounter.info:IsShown()
        if (not openedBoss or not infoShown) and encName then
            ClickBossButtonInEJ(ej, AP.Norm(encName))
        end

        ClearEJClassFilter(ej)
        OpenLootTabInEJ(ej)
        AP.After(0.12, function()
            local tDiff, wPl, wHr = usedDiffId or targetDiffId, wantPlayers, wantHeroic
            if tDiff or wPl or wHr ~= nil then
                ApplyEJDifficultyID(ej, tDiff, wPl, wHr)
            end
            ClearEJClassFilter(ej)
            OpenLootTabInEJ(ej)
            UpdateEJLootBadges()
        end, "ap_ej_boss_loot")
    end

    local function ApplyPendingEJTarget()
        if not pendingOpen then return end
        local p = pendingOpen
        pendingOpen = nil
        local ej = rawget(_G, "EncounterJournal")
        if not ej then return end
        if not ej:IsShown() then
            if InCombatLockdown and InCombatLockdown() then return end
            if type(_G.ShowUIPanel) == "function" then
                pcall(_G.ShowUIPanel, ej)
            else
                ej:Show()
            end
        end
        BuildEJIndex(false)
        local curCtx = AP:GetCurrentEJContext()
        local rec = (p.zoneId and ejCache.byZoneId[p.zoneId]) or curCtx.rec
        if not rec and p.zoneName then
            local fz = AP:FindZoneByName(p.zoneName)
            if fz then rec = ejCache.byZoneId[fz] end
        end
        if not rec and p.zoneName then
            local q = AP.Norm(p.zoneName)
            for _, cand in ipairs(ejCache.entries) do
                if cand.name and (AP.Norm(cand.name) == q or AP.Norm(cand.name):find(q, 1, true)) then
                    rec = cand
                    break
                end
            end
        end
        if rec or (p.zoneId and curCtx.zoneId == p.zoneId) then
            local sameInst = rec and (curCtx.ejId == rec.ejId or curCtx.zoneId == rec.zoneId)
            if rec and not sameInst then
                local selTier = rawget(_G, "EJ_SelectTier")
                if selTier and rec.tier then pcall(selTier, rec.tier) end
                local dispInst = rawget(_G, "EncounterJournal_DisplayInstance")
                local selInst = rawget(_G, "EJ_SelectInstance")
                local openFn = rawget(_G, "EncounterJournal_OpenJournal")
                if type(dispInst) == "function" then
                    pcall(dispInst, rec.ejId)
                elseif type(openFn) == "function" then
                    pcall(openFn, -1, rec.ejId, nil, nil, nil, nil, rec.tier)
                elseif type(selInst) == "function" then
                    pcall(selInst, rec.ejId)
                end
            end
            if p.itemId then
                FindAndFocusBossForItem(ej, rec, p.zoneId or (rec and rec.zoneId), p.itemId, p.diffMask)
            end
        elseif p.zoneName then
            DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Инст не найден в Путеводителе: " .. tostring(p.zoneName))
        end
        AP.After(0.18, function()
            if AP.RefreshEJOverlay then AP:RefreshEJOverlay() end
        end, "ap_ej_post_open")
    end

    function AP:OpenEncounterJournal(zoneIdOrName, itemId, diffMask)
        local zid, zName = nil, nil
        if type(zoneIdOrName) == "number" then
            zid = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneIdOrName]) or zoneIdOrName
            local zm = AP.Data and AP.Data.Zones and AP.Data.Zones[zid]
            zName = zm and zm.name or nil
        elseif type(zoneIdOrName) == "string" and zoneIdOrName ~= "" then
            zid = AP:FindZoneByName(zoneIdOrName)
            local zm = zid and AP.Data and AP.Data.Zones and AP.Data.Zones[zid]
            zName = (zm and zm.name) or zoneIdOrName
        end

        if zid and zid > 0 and type(AP.IsZoneInstance) == "function" and not AP:IsZoneInstance(zid) then
            DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r " .. tostring(zName or zid) .. " - открытая локация (не инст Путеводителя).")
            return false
        end

        pendingOpen = (zid or zName or itemId) and { zoneId = zid, zoneName = zName, itemId = itemId, diffMask = diffMask } or nil

        local ej = rawget(_G, "EncounterJournal")
        if not ej then
            if type(_G.EncounterJournal_LoadUI) == "function" then
                pcall(_G.EncounterJournal_LoadUI)
            elseif type(_G.UIParentLoadAddOn) == "function" then
                pcall(_G.UIParentLoadAddOn, "Blizzard_EncounterJournal")
            end
            ej = rawget(_G, "EncounterJournal")
            if not ej then
                local mb = rawget(_G, "EncounterJournalMicroButton")
                if mb and type(mb.Click) == "function" then
                    pcall(mb.Click, mb)
                end
            end
        end

        ej = rawget(_G, "EncounterJournal")
        if not ej then
            if pendingOpen then
                AP.After(0.25, ApplyPendingEJTarget, "ap_ej_wait_load")
            else
                DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Путеводитель по приключениям недоступен на этом клиенте.")
            end
            return false
        end

        if not ej:IsShown() then
            if InCombatLockdown and InCombatLockdown() then
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Открытие Путеводителя недоступно в бою.")
                end
                return false
            end
            local toggleFn = rawget(_G, "ToggleEncounterJournal")
            if type(toggleFn) == "function" then
                pcall(toggleFn)
            elseif _G.EncounterJournalMicroButton and type(_G.EncounterJournalMicroButton.Click) == "function" then
                pcall(_G.EncounterJournalMicroButton.Click, _G.EncounterJournalMicroButton)
            elseif type(_G.ShowUIPanel) == "function" then
                pcall(_G.ShowUIPanel, ej)
            else
                ej:Show()
            end
        end

        if pendingOpen then
            AP.After(0.06, ApplyPendingEJTarget, "ap_ej_apply")
        else
            AP.After(0.08, function()
                if AP.RefreshEJOverlay then AP:RefreshEJOverlay() end
            end, "ap_ej_refresh")
        end
        return true
    end

    function AP:ToggleEncounterJournal()
        local ej = rawget(_G, "EncounterJournal")
        if ej and ej:IsShown() then
            local toggleFn = rawget(_G, "ToggleEncounterJournal")
            if type(toggleFn) == "function" then
                pcall(toggleFn)
            elseif type(_G.HideUIPanel) == "function" then
                pcall(_G.HideUIPanel, ej)
                if ej:IsShown() then ej:Hide() end
            else
                ej:Hide()
            end
            return false
        end
        return AP:OpenEncounterJournal()
    end

    function AP:DebugEJ()
        local ej = rawget(_G, "EncounterJournal")
        local ctx = AP:GetCurrentEJContext()
        DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[EJ Debug]|r frame=%s shown=%s ejId=%s zone=%s entries=%d",
            tostring(ej ~= nil), tostring(ej and ej:IsShown()), tostring(ctx.ejId), tostring(ctx.zoneId), #ejCache.entries))
        local fns = {}
        for _, fn in ipairs({ "EJ_SetDifficulty", "EJ_GetDifficulty", "EJ_IsValidInstanceDifficulty", "EJ_GetEncounterInfoByIndex", "EJ_SelectEncounter", "EJ_GetNumLoot", "EJ_GetLootInfoByIndex", "EncounterJournal_DisplayEncounter", "EncounterJournal_OpenJournal", "EncounterJournal_SelectDifficulty", "EncounterJournal_ShowLootTab", "EncounterJournal_SetTab" }) do
            if type(rawget(_G, fn)) == "function" then table.insert(fns, fn) end
        end
        DEFAULT_CHAT_FRAME:AddMessage("  APIs: " .. (#fns > 0 and table.concat(fns, ", ") or "none"))
        local dbList = FindEJDifficultyButtons(ej)
        local dbParts = {}
        for _, db in ipairs(dbList) do
            table.insert(dbParts, tostring(db:GetName() or "anon") .. "=" .. tostring(ExtractButtonText(db)))
        end
        DEFAULT_CHAT_FRAME:AddMessage("  DiffBtns(" .. #dbParts .. "): " .. table.concat(dbParts, " | "))
        local vDiffs = GetValidEJDiffIDs()
        local gdi = rawget(_G, "GetDifficultyInfo")
        local vdParts = {}
        for _, did in ipairs(vDiffs) do
            local dNm = gdi and select(2, pcall(gdi, did)) or "?"
            table.insert(vdParts, did .. "(" .. tostring(dNm) .. ")")
        end
        DEFAULT_CHAT_FRAME:AddMessage("  ValidDiffs: " .. table.concat(vdParts, ", ") .. " cur=" .. tostring(_G.EJ_GetDifficulty and select(2, pcall(_G.EJ_GetDifficulty))))
        local c1, c2 = nil, nil
        if _G.EJ_GetLootFilter then
            local okF, f1, f2 = pcall(_G.EJ_GetLootFilter)
            if okF then c1, c2 = f1, f2 end
        end
        DEFAULT_CHAT_FRAME:AddMessage("  LootFilter: cls=" .. tostring(c1) .. " spec=" .. tostring(c2) .. " clearBtn=" .. tostring(rawget(_G, "EncounterJournalEncounterFrameInfoLootScrollFrameClassFilterClearFrame") ~= nil))
        local gEnc = rawget(_G, "EJ_GetEncounterInfoByIndex")
        if gEnc then
            local eId, eNm = ExtractEncounterEntry(gEnc, 1, ctx.ejId)
            DEFAULT_CHAT_FRAME:AddMessage("  Boss#1: id=" .. tostring(eId) .. " name=" .. tostring(eNm))
        end
    end

    local function UpdateSingleLootButton(btn)
        if not btn or not btn:IsShown() then return end
        if AP:GetSetting("showEJBadges") == false then
            if btn._apBadge then btn._apBadge:Hide() end
            return
        end
        local itemId = tonumber(btn.itemID or btn.itemId)
        if not itemId and type(btn.link) == "string" then
            itemId = AP.ExtractItemId(btn.link)
        end
        if not itemId and btn.itemLink then
            itemId = AP.ExtractItemId(btn.itemLink)
        end
        if not itemId then
            if btn._apBadge then btn._apBadge:Hide() end
            return
        end
        if not btn._apBadge then
            local fs = btn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS and PS.ApplyFont then PS.ApplyFont(fs, "B", 10.5) end
            fs:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -6, -4)
            fs:SetJustifyH("RIGHT")
            btn._apBadge = fs
        end
        local link = btn.link or btn.itemLink
        local usable, accOk = AP:CanHeroAbsorb(itemId, link)
        local info = AP:GetItemInfo(itemId, link)
        if not info or info.noAttune then
            btn._apBadge:Hide()
            return
        end
        local txt = ""
        if info.isCompleted then
            txt = "|cff64748b90%|r"
        elseif usable then
            if info.isNew then
                txt = "|cff40ff40+" .. (info.newBasePct or 20) .. "%|r"
            elseif info.needsForge then
                txt = "|cffffd200Ков " .. (info.curPct or 0) .. "%->90%|r"
            end
            if AP:IsItemBlacklisted(itemId, nil) then
                txt = txt .. " |cffff5050[ЧС]|r"
            end
        elseif accOk then
            txt = "|cff38bdf8Твин|r"
        end
        if txt ~= "" then
            btn._apBadge:SetText(txt)
            btn._apBadge:Show()
        else
            btn._apBadge:Hide()
        end
    end

    UpdateEJLootBadges = function()
        local ej = rawget(_G, "EncounterJournal")
        if not ej or not ej:IsShown() then return end
        local scrollChild = rawget(_G, "EncounterJournalEncounterFrameInfoLootScrollFrameScrollChild")
        if (not scrollChild) and ej.encounter and ej.encounter.info and ej.encounter.info.lootScroll then
            local ls = ej.encounter.info.lootScroll
            if type(ls.buttons) == "table" then
                for _, b in ipairs(ls.buttons) do
                    pcall(UpdateSingleLootButton, b)
                end
                return
            end
            scrollChild = ls.scrollChild
        end
        if scrollChild and scrollChild.GetChildren then
            for _, child in ipairs({ scrollChild:GetChildren() }) do
                pcall(UpdateSingleLootButton, child)
            end
        end
    end

    local function AnchorEJOverlay()
        if not ejOverlay then return end
        local ej = rawget(_G, "EncounterJournal")
        local docked = AP:GetSetting("ejDocked") ~= false
        if ejOverlay.dockBtn and ejOverlay.dockBtn.label then
            ejOverlay.dockBtn.label:SetText(docked and "Открепить" or "Прикрепить")
        end
        ejOverlay:ClearAllPoints()
        if not docked then
            local pos = AP:GetSetting("ejFramePos")
            if type(pos) == "table" and pos.point and pos.x and pos.y then
                ejOverlay:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x, pos.y)
                return
            end
        end
        if not ej then
            ejOverlay:SetPoint("RIGHT", UIParent, "RIGHT", -24, 0)
            return
        end
        local side = AP:GetSetting("ejOverlaySide")
        if side == "LEFT" then
            ejOverlay:SetPoint("TOPRIGHT", ej, "TOPLEFT", -4, 0)
        else
            ejOverlay:SetPoint("TOPLEFT", ej, "TOPRIGHT", 4, 0)
        end
    end

    local function EnsureEJOverlay()
        if ejOverlay then return ejOverlay end
        local f = CreateFrame("Frame", "AttuneParserEJOverlay", UIParent)
        f:SetSize(318, 480)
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
                AP:SetSetting("ejFramePos", { point = pt, relPoint = rpt or pt, x = math.floor(x + 0.5), y = math.floor(y + 0.5) })
            end
            AP:SetSetting("ejDocked", false)
            AnchorEJOverlay()
        end)
        f:SetClampedToScreen(true)
        f:Hide()
        PS.ApplyWindow(f)

        local closeBtn = CreateFrame("Button", nil, f)
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -10)
        PS.StyleClose(closeBtn, 22)
        closeBtn:SetScript("OnClick", function()
            AP:SetSetting("showEJOverlay", false)
            f:Hide()
        end)

        f.dockBtn = PS.MakeBtn(f, 84, 20, "Открепить", "dark")
        f.dockBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -38, -10)
        f.dockBtn:SetScript("OnClick", function()
            if AP:GetSetting("ejDocked") == false then
                AP:SetSetting("ejFramePos", nil)
                AP:SetSetting("ejDocked", true)
            else
                local pt, _, rpt, x, y = f:GetPoint(1)
                if pt then
                    AP:SetSetting("ejFramePos", { point = pt, relPoint = rpt or pt, x = math.floor(x + 0.5), y = math.floor(y + 0.5) })
                end
                AP:SetSetting("ejDocked", false)
            end
            AnchorEJOverlay()
        end)
        f.dockBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
            GameTooltip:SetText("|cffffd200Закрепление панели|r")
            GameTooltip:AddLine("Прикреплено: панель следует за Путеводителем.", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("Откреплено: можно свободно перетаскивать окно.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        f.dockBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        if PS.MakeMedallion then
            local ejEmblem = PS.MakeMedallion(f, 22, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", false)
            ejEmblem:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -10)
            f._emblem = ejEmblem
        end

        f.hdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        if PS.ApplyFont then PS.ApplyFont(f.hdr, "H", 13.5) end
        f.hdr:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 38 or 14, -12)
        f.hdr:SetSize(156, 16)
        f.hdr:SetJustifyH("LEFT")
        if f.hdr.SetWordWrap then f.hdr:SetWordWrap(false) end

        f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(f.sub, "R", 11.5) end
        f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 38 or 14, -31)
        f.sub:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -31)
        f.sub:SetHeight(15)
        f.sub:SetJustifyH("LEFT")
        if f.sub.SetWordWrap then f.sub:SetWordWrap(false) end

        f.statsBox = CreateFrame("Frame", nil, f)
        f.statsBox:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -50)
        f.statsBox:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -50)
        f.statsBox:SetHeight(106)
        PS.StyleBox(f.statsBox, 0.46, false)
        f.statsBox:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

        f.statsTxt = f.statsBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(f.statsTxt, "R", 11.5) end
        if f.statsTxt.SetSpacing then f.statsTxt:SetSpacing(3) end
        f.statsTxt:SetPoint("TOPLEFT", f.statsBox, "TOPLEFT", 8, -7)
        f.statsTxt:SetPoint("BOTTOMRIGHT", f.statsBox, "BOTTOMRIGHT", -8, 7)
        f.statsTxt:SetJustifyH("LEFT")
        f.statsTxt:SetJustifyV("TOP")

        f.listBox = CreateFrame("Frame", nil, f)
        f.listBox:SetPoint("TOPLEFT", f.statsBox, "BOTTOMLEFT", 0, -6)
        f.listBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 42)
        PS.StyleBox(f.listBox, 0.34, false)
        f.listBox:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

        f.rows = {}
        local RVIS = 9
        for i = 1, RVIS do
            local r = CreateFrame("Button", nil, f.listBox)
            r:SetHeight(27)
            r:SetPoint("TOPLEFT", f.listBox, "TOPLEFT", 4, -5 - (i - 1) * 29)
            r:SetPoint("TOPRIGHT", f.listBox, "TOPRIGHT", -4, -5 - (i - 1) * 29)
            PS.StyleScrollRow(r, (i % 2) == 1)

            r.icBox = CreateFrame("Frame", nil, r)
            r.icBox:SetSize(20, 20)
            r.icBox:SetPoint("LEFT", r, "LEFT", 5, 0)
            PS.StyleBox(r.icBox, 0.72, false)
            r.ic = r.icBox:CreateTexture(nil, "ARTWORK")
            r.ic:SetPoint("TOPLEFT", 1, -1)
            r.ic:SetPoint("BOTTOMRIGHT", -1, 1)
            r.ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r.ic:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")

            r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS.ApplyFont then PS.ApplyFont(r.right, "B", 11.5) end
            r.right:SetPoint("RIGHT", r, "RIGHT", -6, 0)
            r.right:SetSize(60, 16)
            r.right:SetJustifyH("RIGHT")
            if r.right.SetWordWrap then r.right:SetWordWrap(false) end

            r.left = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS.ApplyFont then PS.ApplyFont(r.left, "R", 11.5) end
            r.left:SetPoint("LEFT", r.icBox, "RIGHT", 6, 0)
            r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
            r.left:SetHeight(16)
            r.left:SetJustifyH("LEFT")
            if r.left.SetWordWrap then r.left:SetWordWrap(false) end

            r:SetScript("OnClick", function(self)
                local d = self._d
                if not d then return end
                if d.kind == "zone" then
                    AP:OpenEncounterJournal(d.zone.zoneId)
                elseif d.kind == "item" and d.itemId then
                    if IsShiftKeyDown() or IsControlKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK")) then
                        AP:InsertItemLink(d.itemId, d.link or d.sfx, d.info and d.info.name, d.info and d.info.quality)
                    elseif f._curZoneId then
                        AP:OpenEncounterJournal(f._curZoneId, d.itemId, d.diffMask)
                    end
                end
            end)

            r:SetScript("OnEnter", function(self)
                local d = self._d
                if not d then return end
                if PS.AnchorSideTooltip then
                    PS.AnchorSideTooltip(GameTooltip, self, ejOverlay)
                else
                    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                end
                if d.kind == "zone" then
                    local z = d.zone
                    GameTooltip:SetText((z.isRaid and "|cffff8000" or "|cff38bdf8") .. (z.zoneName or "?") .. "|r")
                    GameTooltip:AddLine(string.format("%s | id:%s | %s",
                        z.isRaid and "Рейд" or "Подземелье",
                        tostring(z.zoneId or "?"),
                        z.isLocked and "|cffff5050Есть КД|r" or "|cff40ff40Свободно (без КД)|r"), 0.9, 0.9, 0.9)
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine(string.format("Новых: |cff40ff40%d|r (+%d стат макс) | Ковка: |cffffd200%d|r (+%d стат ост.)",
                        z.newCount or 0, z.newMaxStats or 0, z.forgeCount or 0, z.forgeRemainStats or 0), 1, 1, 1)
                    if z.byDiff then
                        local parts = {}
                        local maxD = z.maxDiffs or 4
                        local dn4 = { "10об", "25об", "10гер", "25гер" }
                        for did = 1, maxD do
                            local df = z.byDiff[did]
                            if df and ((df.newCount or 0) + (df.forgeCount or 0)) > 0 then
                                local lbl = (maxD == 4 and dn4[did]) or ((not z.isRaid) and (did == 1 and "Об" or "Гер")) or dn4[did]
                                table.insert(parts, string.format("%s: %d+%d", lbl, df.newCount or 0, df.forgeCount or 0))
                            end
                        end
                        if #parts > 0 then
                            GameTooltip:AddLine("По сложностям: " .. table.concat(parts, ", "), 0.85, 0.85, 0.85, true)
                        end
                    end
                    GameTooltip:AddLine(" ")
                    GameTooltip:AddLine("|cff94a3b8ЛКМ: Открыть в Путеводителе|r", 1, 1, 1)
                elseif d.kind == "item" then
                    AP:BuildItemTooltip(GameTooltip, d.itemId, {
                        sfx = d.sfx,
                        link = d.link,
                        name = d.info and d.info.name,
                        quality = d.info and d.info.quality,
                        zoneId = f._curZoneId,
                        diffMask = d.diffMask,
                        tier = d.tier,
                        extraLine = d.extraLine,
                        hint = "|cff94a3b8ЛКМ: к боссу в Путеводителе | Shift+ЛКМ: ссылка в чат | Ctrl+ЛКМ: примерить|r",
                    })
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            f.rows[i] = r
        end

        f.openApBtn = PS.MakeBtn(f, 138, 24, "AttuneParser", "dark")
        if PS.AttachBtnIcon then PS.AttachBtnIcon(f.openApBtn, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", 13) end
        f.openApBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 12, 10)
        f.openApBtn:SetScript("OnClick", function() AP:OpenUI("top") end)

        f.talBtn = PS.MakeBtn(f, 138, 24, "Цель Талориана", "green")
        if PS.AttachBtnIcon then PS.AttachBtnIcon(f.talBtn, "hi_qnav_s", "Interface\\Icons\\Spell_Arcane_TeleportMoonglade", 13) end
        f.talBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 10)
        f.talBtn:SetScript("OnClick", function()
            if f._curZoneId then
                AP:SelectZoneInTalorian(f._curZoneId, f._curZoneName)
                AP:OpenTalorianUI()
            end
        end)

        ejOverlay = f
        return f
    end

    function AP:RefreshEJOverlay()
        local ej = rawget(_G, "EncounterJournal")
        if not ej or not ej:IsShown() or AP:GetSetting("showEJOverlay") == false then
            if ejOverlay then ejOverlay:Hide() end
            return
        end
        local ov = EnsureEJOverlay()
        AnchorEJOverlay()
        ov:Show()

        local ctx = AP:GetCurrentEJContext()
        local scope = AP:GetSetting("scope")
        local exclHeavy = AP:GetSetting("excludeHeavyQuests") ~= false
        local gift = AP:GetActiveDailyGift(false)

        ov._curZoneId = ctx.zoneId
        ov._curZoneName = ctx.zoneName

        if ctx.zoneId then
            local za = AP:GetZoneAnalysis(ctx.zoneId, {
                scope = scope,
                excludeHeavyQuests = exclHeavy,
                includeItems = true,
            })
            local locked = AP:IsZoneLocked(ctx.zoneId, ctx.zoneName)
            ov.hdr:SetText("|cffffd200" .. tostring(ctx.zoneName or (za and za.zoneName) or "Инст") .. "|r")
            local giftStr = gift.isWednesday and "|cffa855f7[Дар Среды]|r  " or ""
            ov.sub:SetText(giftStr .. (locked and "|cffff5050Есть КД|r" or "|cff40ff40Свободно (без КД)|r") .. "  |  Режим: " .. ((scope == "account") and "Аккаунт" or "Перс"))

            if za then
                local fb = za.forgeByTier or {}
                local diffLine = ""
                if za.byDiff then
                    local parts = {}
                    local dLbls = { "10о", "25о", "10г", "25г" }
                    for d = 1, (za.maxDiffs or 4) do
                        local df = za.byDiff[d]
                        if df and ((df.newCount or 0) + (df.forgeCount or 0)) > 0 then
                            local nm = (za.maxDiffs == 4 and dLbls[d]) or ((not za.isRaid) and (d == 1 and "Об" or "Гер")) or dLbls[d]
                            table.insert(parts, string.format("%s:%d+%d", nm, df.newCount or 0, df.forgeCount or 0))
                        end
                    end
                    if #parts > 0 then diffLine = "\nРежимы: " .. table.concat(parts, " | ") end
                end
                ov.statsTxt:SetText(string.format(
                    "Новых: |cff40ff40%d|r (сразу +%d, макс +%d стат)\nКовка 90%%: |cffffd200%d|r (Обычный:%d Эпический:%d Легендарный:%d, +%d стат)\nБез уровня (1 ур.): %d%s",
                    za.newCount or 0, za.newImmediateStats or 0, za.newMaxStats or 0,
                    za.forgeCount or 0, fb[0] or 0, fb[1] or 0, fb[2] or 0, za.forgeRemainStats or 0,
                    za.noReqCount or 0, diffLine
                ))

                local function FormatDiffPrefix(eid, zId, dMask)
                    local dt = AP.GetItemDiffTag and AP:GetItemDiffTag(eid, zId, dMask, false) or ""
                    if dt == "" then return "" end
                    local c = (dt:find("25г", 1, true) and "|cffff8000")
                        or (dt:find("10г", 1, true) and "|cffffb040")
                        or ((dt:find("25о", 1, true) or dt:find("Гер", 1, true)) and "|cff38bdf8")
                        or "|cff94a3b8"
                    return c .. "[" .. dt .. "]|r "
                end

                local rowData = {}
                local EJ_WHERE_TAG = {
                    petloot = "|cffff80ff[Сборщик]|r ",
                    itembank = "|cff38bdf8[Банк вещ.]|r ",
                    bank = "|cffffd200[Банк]|r ",
                    guild = "|cffa335ee[Гильдбанк]|r ",
                    equip = "|cffffffff[Надетые]|r ",
                }
                local owned = AP:GetOwnedUpgradeCandidates(ctx.zoneId)
                for _, oit in ipairs(owned) do
                    if #rowData >= 9 then break end
                    local dPre = FormatDiffPrefix(oit.itemId, ctx.zoneId, oit.diffMask)
                    local wTag = EJ_WHERE_TAG[oit.where or ""] or "|cff40ff40[Сумки]|r "
                    table.insert(rowData, {
                        kind = "item",
                        itemId = oit.itemId,
                        sfx = oit.sfx,
                        link = oit.link,
                        diffMask = oit.diffMask,
                        tier = oit.instanceTier,
                        info = oit,
                        leftTxt = wTag .. dPre .. ItemColorName(oit),
                        rightTxt = "|cff40ff40+" .. (oit.gainNowStats or 0) .. "|r",
                        extraLine = string.format("Уже у вас (%s): тир %s -> +%d%% (+%d стат)", oit.where or "bag", oit.instanceTierName or "?", oit.gainNowPct or 0, oit.gainNowStats or 0),
                    })
                end

                local merged = {}
                for _, ni in ipairs(za.newItems or {}) do
                    table.insert(merged, { id = ni.id, sfx = ni.sfx, gain = ni.gainMax or 0, diffMask = ni.diffMask, isNew = true })
                end
                for _, fi in ipairs(za.forgeItems or {}) do
                    table.insert(merged, { id = fi.id, sfx = fi.sfx, gain = fi.gainRem or 0, tier = fi.tier, diffMask = fi.diffMask, isNew = false })
                end
                table.sort(merged, function(a, b) return (a.gain or 0) > (b.gain or 0) end)

                for _, mi in ipairs(merged) do
                    if #rowData >= 9 then break end
                    local info = AP:GetItemInfo(mi.id, mi.sfx)
                    if info then
                        local tag = mi.isNew and "|cff40ff40[Н]|r" or ("|cffffd200[" .. (info.curPct or 0) .. "%]|r")
                        local dPre = FormatDiffPrefix(mi.id, ctx.zoneId, mi.diffMask)
                        table.insert(rowData, {
                            kind = "item",
                            itemId = mi.id,
                            sfx = mi.sfx,
                            diffMask = mi.diffMask,
                            tier = mi.tier,
                            info = info,
                            leftTxt = tag .. (dPre ~= "" and dPre or " ") .. ItemColorName(info),
                            rightTxt = "|cffffd200+" .. (mi.gain or 0) .. "|r",
                        })
                    end
                end

                for i = 1, 9 do
                    local r = ov.rows[i]
                    local d = rowData[i]
                    if d then
                        r._d = d
                        if r.ic then
                            local tx = (d.itemId and type(GetItemIcon) == "function" and GetItemIcon(d.itemId))
                                or (d.itemId and type(GetItemInfo) == "function" and select(10, GetItemInfo(d.link or d.itemId)))
                                or "Interface\\Icons\\INV_Misc_QuestionMark"
                            r.ic:SetTexture(tx)
                        end
                        if r.icBox and ITEM_QUALITY_COLORS then
                            local qc = ITEM_QUALITY_COLORS[(d.info and d.info.quality) or 4]
                            if qc then r.icBox:SetBackdropBorderColor(qc.r, qc.g, qc.b, 0.50) end
                        end
                        r.left:SetText(d.leftTxt)
                        r.right:SetText(d.rightTxt)
                        r:Show()
                    else
                        r._d = nil
                        r:Hide()
                    end
                end
            else
                ov.statsTxt:SetText("|cff94a3b8Нет данных AttuneParser для этой зоны.|r")
                for i = 1, 9 do ov.rows[i]:Hide() end
            end

            if AP:IsTalorianBridgeActive() then
                ov.talBtn:Show()
            else
                ov.talBtn:Hide()
            end
        else
            ov.hdr:SetText("|cffffd200Топ инстов (Путеводитель)|r")
            local useWed = (AP:GetSetting("wedAuto") ~= false and gift.isWednesday)
            ov.sub:SetText(useWed and "|cffa855f7Режим: Дар Среды (Ковка)|r" or "|cffb0a080Выберите инст для фарма или оценки|r")
            local cat = AP:GetAccountCatalogSummary()
            local ms = AP:GetMilestonesSummary()
            ov.statsTxt:SetText(string.format(
                "Каталог: |cffffffff%d / %d|r (%d%%)\nВехи: %d (наград: |cff40ff40%d|r)\nДар: %s\nТалориан: %s",
                cat.doneBase or 0, cat.totalBase or 0, cat.pctBase or 0,
                ms.done or 0, ms.claimable or 0,
                gift.active and (gift.name or "?") or "нет",
                AP:IsTalorianBridgeActive() and "|cff40ff40Подключен|r" or "|cff94a3b8Автономный|r"
            ))

            local list = AP:GetRecommendations({
                mode = useWed and "wednesday" or AP:GetSetting("topMode"),
                scope = scope,
                onlyInstances = true,
                lockedZones = AP:GetLockedZonesMap(),
                unlockedOnly = AP:GetSetting("onlyUnlocked") == true,
                excludeHeavyQuests = exclHeavy,
                limit = 9,
            })
            if #list == 0 then
                list = AP:GetRecommendations({ mode = "new", scope = scope, onlyInstances = true, limit = 9 })
            end
            for i = 1, 9 do
                local r = ov.rows[i]
                local z = list[i]
                if z then
                    r._d = { kind = "zone", zone = z }
                    if r.ic then
                        local zTx = (type(AP.GetZoneIcon) == "function" and AP:GetZoneIcon(z.zoneId, z.isRaid, true)) or "Interface\\Icons\\INV_Misc_Map_01"
                        r.ic:SetTexture(zTx)
                    end
                    if r.icBox then
                        if z.isLocked then
                            r.icBox:SetBackdropBorderColor(0.85, 0.30, 0.30, 0.48)
                        elseif z.isRaid then
                            r.icBox:SetBackdropBorderColor(0.90, 0.52, 0.20, 0.45)
                        else
                            r.icBox:SetBackdropBorderColor(0.28, 0.68, 0.90, 0.45)
                        end
                    end
                    local kCol = z.isRaid and "|cffff8000[Р]|r " or "|cff38bdf8[П]|r "
                    local cdStr = z.isLocked and " |cffff5050КД|r" or ""
                    r.left:SetText(kCol .. (z.zoneName or "?") .. cdStr)
                    r.right:SetText(string.format("|cff40ff40%d|r/|cffffd200%d|r", z.newCount or 0, z.forgeCount or 0))
                    r:Show()
                else
                    r._d = nil
                    r:Hide()
                end
            end
            ov.talBtn:Hide()
        end

        UpdateEJLootBadges()
    end

    local function TryHookEJ()
        if hookInstalled then return end
        local ej = rawget(_G, "EncounterJournal")
        if not ej then return end
        hookInstalled = true

        ej:HookScript("OnShow", function()
            AP.After(0.05, function() AP:RefreshEJOverlay() end, "ap_ej_onshow")
        end)
        ej:HookScript("OnHide", function()
            if ejOverlay then ejOverlay:Hide() end
        end)

        for _, fnName in ipairs({
            "EncounterJournal_DisplayInstance",
            "EncounterJournal_DisplayEncounter",
            "EncounterJournal_ListInstances",
            "EncounterJournal_LootUpdate",
        }) do
            if type(rawget(_G, fnName)) == "function" and type(hooksecurefunc) == "function" then
                pcall(hooksecurefunc, fnName, function()
                    AP.After(0.05, function() AP:RefreshEJOverlay() end, "ap_ej_hook")
                end)
            end
        end

        local watcher = CreateFrame("Frame", nil, ej)
        watcher:SetScript("OnUpdate", function(_, elapsed)
            if AP:GetSetting("showEJOverlay") == false and AP:GetSetting("showEJBadges") == false then
                return
            end
            badgeTimer = badgeTimer + elapsed
            if badgeTimer >= 0.35 then
                badgeTimer = 0
                local ctx = AP:GetCurrentEJContext()
                if ejOverlay and (ctx.zoneId ~= ejOverlay._curZoneId) then
                    AP:RefreshEJOverlay()
                else
                    UpdateEJLootBadges()
                end
            end
        end)
    end

    AP:RegisterCallback("ATTUNE_UPDATED", function() AP:RefreshEJOverlay() end)
    AP:RegisterCallback("SETTINGS_UPDATED", function(_, k)
        if k == "showEJOverlay" or k == "ejOverlaySide" or k == "ejDocked" or k == "showEJBadges" or k == "scope" or k == "excludeHeavyQuests" or k == "talorianMode" then
            AP:RefreshEJOverlay()
        end
    end)
    AP:RegisterCallback("TALORIAN_BRIDGE_UPDATED", function() AP:RefreshEJOverlay() end)

    local ejEv = CreateFrame("Frame")
    ejEv:RegisterEvent("PLAYER_LOGIN")
    ejEv:RegisterEvent("ADDON_LOADED")
    ejEv:SetScript("OnEvent", function(_, event, a1)
        if event == "PLAYER_LOGIN" or (event == "ADDON_LOADED" and a1 == "Blizzard_EncounterJournal") then
            TryHookEJ()
        end
    end)
end

---------------------------------------------------------------------------
-- 2A. Серверный сканер аукциона и безопасный автовыкуп (PrimeAH + 3.3.5)
---------------------------------------------------------------------------
do
    local math_floor = math.floor
    local math_max = math.max
    local AH_GAP = 0.27
    local AH_BUSY_RETRY = 0.35
    local AH_TIMEOUT = 4.0
    local QMASK_ATTUNE = 124 -- q=2..6 (Необычное..Артефакт; серые и белые не поглощаются)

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

        -- Session accounting & anti-dup
        sessionBought = {},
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

    local function SendAH(op, ...)
        if type(SendAddonMessage) ~= "function" then return false end
        local me = type(UnitName) == "function" and UnitName("player")
        if not me or me == "" then return false end
        local args = { ... }
        for i = 1, #args do args[i] = tostring(args[i] or "") end
        local body = table.concat(args, "\t")
        eng.lastSendAt = GetTime()
        local ok = pcall(SendAddonMessage, "ACMSG_AH_" .. op, body, "WHISPER", me)
        return ok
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
            skipOwned = AP:GetSetting("aucSkipOwned") ~= false,
            money = moneyOverride,
            sessionBought = eng.sessionBought,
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
        local passes = {
            { label = "Оружие (1H)", filter = (cls and CLASS_WEP_PASS1[cls]) or "2:0:-1,2:4:-1,2:7:-1,2:13:-1,2:15:-1,2:19:-1" },
            { label = "Оружие (2H/Дальн.)", filter = (cls and CLASS_WEP_PASS2[cls]) or "2:1:-1,2:5:-1,2:6:-1,2:8:-1,2:10:-1,2:2:-1,2:3:-1,2:16:-1,2:18:-1" },
        }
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
        return passes
    end

    local aucWarmTip = nil
    local function WarmAHItemEntry(entry)
        if not entry or entry <= 0 then return false end
        if type(GetItemInfo) == "function" and GetItemInfo(entry) then return false end
        if (type(InCombatLockdown) == "function" and InCombatLockdown())
           or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player")) then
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
                    local rp = tonumber(it.randProp) or 0
                    local owned, ownedWhere = AP:GetItemOwnedWhere(it.itemId, rp, ownedIdx)
                    it.isOwned = owned
                    it.ownedWhere = ownedWhere
                    it.isBlacklisted = AP:IsItemBlacklisted(it.itemId, it.lotTier)
                    if rp ~= 0 and (it.coreStatsSum or 0) <= 0 and type(AP.GetItemStats) == "function" then
                        local _, cs = AP:GetItemStats(it.itemId, it.link or rp, { ilvl = it.ilvl, quality = it.quality })
                        if cs and cs > 0 then
                            it.coreStatsSum = cs
                            it.statsKnown = true
                            local pct = tonumber(it.gainNowPct) or 0
                            it.gainNowStats = math_floor(cs * (pct / 100) + 0.5)
                            it.immediateNewStats = math_floor(cs * ((it.newBasePct or 20) / 100) + 0.5)
                            if (it.buyout or 0) > 0 and (it.gainNowStats or 0) > 0 then
                                it.goldPerStat = (it.buyout / 10000) / it.gainNowStats
                            end
                        end
                    end
                    -- Re-check if item was absorbed or tier advanced since scan
                    local st = AP:GetItemServerStatus(it.itemId, it.sfx or rp)
                    if st and st.isCompleted then
                        it.isCompleted = true
                    elseif st and it.lotTier ~= nil and (st.doneTier or -1) >= it.lotTier then
                        -- Absorbed this tier since scan; lot no longer gives an upgrade
                    else
                        if st then
                            local newDone = st.doneTier or -1
                            if newDone ~= it.doneTier then
                                it.doneTier = newDone
                                it.curPct = st.curPct or 0
                                it.isNew = (newDone < 0)
                                local targetPct = (it.lotTier ~= nil and AP.TIER_PCT and AP.TIER_PCT[it.lotTier]) or (it.isNew and (it.newBasePct or 20) or 100)
                                it.gainNowPct = math_max(0, targetPct - (it.curPct or 0))
                                it.gainNowStats = math_floor((it.coreStatsSum or 0) * ((it.gainNowPct or 0) / 100) + 0.5)
                                if (it.buyout or 0) > 0 and (it.gainNowStats or 0) > 0 then
                                    it.goldPerStat = (it.buyout / 10000) / it.gainNowStats
                                else
                                    it.goldPerStat = nil
                                end
                            end
                        end
                        out[#out + 1] = it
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
        local eligible, estCopper, estStats = {}, 0, 0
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
                    simMoney = simMoney - (it.buyout or 0)
                end
            end
        end
        return eligible, estCopper, estStats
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

    function AP:StopAuctionEngine(reason, silent)
        local wasBusy = (eng.state ~= "IDLE")
        local wasBuying = (eng.state == "BUY_FETCH_LOTS" or eng.state == "BUY_SEND_BID" or eng.state == "BUY_WAIT_RESULT" or eng.state == "BLIZZ_BUY")
        eng.state = "IDLE"
        eng.curSeq = nil
        eng.waitUntil = 0
        eng.timeoutAt = 0
        eng.waitHelloGoal = nil
        eng.curItem = nil
        eng.fetchedLots = nil
        eng.pendingBid = nil
        eng.pendingSpentCopper = 0
        eng.buyQueue = {}
        eng.buyIdx = 0
        eng.buyTotal = 0
        eng.singleMode = false
        eng.singleTargetMax = nil
        driver:Hide()
        if reason and reason ~= "" then
            eng.statusText = reason
        elseif wasBusy then
            eng.statusText = "Остановлено"
        end
        if wasBuying and not silent and DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage(string.format(
                "|cff38bdf8[AttuneParser Аук]|r %s (куплено за сессию: |cff40ff40%d|r, потрачено: %s, +%d стат).",
                reason or "Автовыкуп остановлен", eng.boughtCount, FormatCoinsPlain(eng.spentCopper), eng.gainedStats
            ))
        end
        FireEngineUpdate()
    end

    function AP:ResetAuctionSession()
        eng.sessionBought = {}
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
        eng.state = "IDLE"
        eng.curSeq = nil
        eng.curItem = nil
        eng.fetchedLots = nil
        eng.pendingBid = nil
        eng.pendingSpentCopper = 0
        eng.buyQueue = {}
        eng.buyIdx = 0
        eng.buyTotal = 0
        eng.singleMode = false
        eng.singleTargetMax = nil
        driver:Hide()
        eng.statusText = note or (wasSingle and "Готово" or string.format("Готово: куплено %d (+%d стат)", bought, stats))
        if not wasSingle and DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage(string.format(
                "|cff38bdf8[AttuneParser Аук]|r Автовыкуп завершен: куплено |cff40ff40%d|r шт. (|cff40ff40+%d стат|r), потрачено %s%s. Заберите лоты на почте.",
                bought, stats, FormatCoinsPlain(spent),
                skipped > 0 and string.format(", пропущено: %d", skipped) or ""
            ))
        end
        FireEngineUpdate()
    end

    local function AdvanceBuyQueue()
        if eng.state == "IDLE" then return end
        if InCombatLockdown and InCombatLockdown() then
            AP:StopAuctionEngine("Остановлено: вход в бой")
            return
        end
        local kind = GetOpenAuctionKind()
        if not kind then
            AP:StopAuctionEngine("Аукцион закрыт")
            return
        end

        while eng.buyIdx < #eng.buyQueue do
            eng.buyIdx = eng.buyIdx + 1
            local it = eng.buyQueue[eng.buyIdx]
            if it and it.itemId then
                local opts = GetAutoBuyOpts(EffectiveMoneyCopper())
                if eng.singleMode then
                    opts.maxPriceCopper = 0
                    opts.maxPerStatCopper = 0
                    opts.buyNew = true
                    opts.buyForge = true
                    opts.skipOwned = false
                end
                local ok, code, rtxt = AP:EvaluateAuctionAutoBuy(it, opts)
                if not ok then
                    if code == "reserve" or code == "no_money" then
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
                        eng.waitUntil = eng.lastSendAt + AH_GAP
                        eng.timeoutAt = 0
                        eng.statusText = string.format("Проверка %d/%d: %s", eng.buyIdx, eng.buyTotal, tostring(it.name or "?"))
                        driver:Show()
                        FireEngineUpdate()
                        return
                    else
                        eng.state = "BLIZZ_BUY"
                        eng.waitUntil = eng.lastSendAt + AH_GAP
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
            eng.statusText = string.format("Скан готов: %d лотов (под выкуп: %d, ~%s, +%d стат)%s",
                #res, #elig, FormatCoinsPlain(estC), estS,
                (uncached and #uncached > 0) and (" | кэш: " .. #uncached) or "")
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
        eng.waitUntil = eng.lastSendAt + AH_GAP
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
            eng.state = "WAIT_HELLO"
            eng.waitHelloGoal = "SCAN"
            eng.timeoutAt = GetTime() + 2.5
            eng.statusText = "Ожидание ответа аукциона..."
            driver:Show()
            FireEngineUpdate()
            return true
        end

        eng.state = "SCANNING"
        eng.scanPasses = BuildScanPasses()
        eng.scanPassIdx = 0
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
        if InCombatLockdown and InCombatLockdown() then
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
        if kind == "prime" then
            local pah = rawget(_G, "PrimeAH")
            if pah and pah.serverOk == false then
                eng.statusText = "Сервер не видит аукциониста"
                FireEngineUpdate()
                return false
            end
            if pah and pah.serverOk == nil then
                eng.state = "WAIT_HELLO"
                eng.waitHelloGoal = { kind = "BUY", queue = queue, single = isSingle, singleMax = singleMaxCopper }
                eng.timeoutAt = GetTime() + 2.5
                eng.statusText = "Ожидание ответа аукциона..."
                driver:Show()
                FireEngineUpdate()
                return true
            end
            -- Prevent PrimeAH Buy.lua OnResult.BID from firing colliding ib:Load() packets during multi-buy
            if not isSingle and pah and pah.panels and pah.panels.itemBuy and pah.panels.itemBuy:IsShown()
                and type(pah.ShowBrowse) == "function" then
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
        eng.retries = 0
        eng.state = "BUY_FETCH_LOTS"
        AdvanceBuyQueue()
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
        if eng.state ~= "IDLE" then return false end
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
            opts.buyNew = true
            opts.buyForge = true
            opts.skipOwned = false
        end

        local lastCode, lastReason = "no_buyout", "Нет подходящего лота"
        local lowestNonOwnBuyout = nil
        for _, lot in ipairs(lots) do
            if lot.id and lot.id > 0 and not lot.own and not eng.failedLotIds[lot.id] and (lot.buyout or 0) > 0 then
                if lowestNonOwnBuyout == nil or lot.buyout < lowestNonOwnBuyout then
                    lowestNonOwnBuyout = lot.buyout
                end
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
                local gainStats = (liveCore > 0 and gainPct > 0) and math_floor(liveCore * (gainPct / 100) + 0.5) or (cur.gainNowStats or 0)
                if liveTier ~= nil then
                    if liveTier > (cur.doneTier or -1) then
                        lotTier = liveTier
                        needsCheck = false
                        local lp = (AP.TIER_PCT and AP.TIER_PCT[liveTier]) or 20
                        gainPct = math_max(0, lp - (cur.curPct or 0))
                        gainStats = math_floor(liveCore * (gainPct / 100) + 0.5)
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

                local probe = {
                    itemId = cur.itemId,
                    dedupKey = cur.dedupKey,
                    isCompleted = cur.isCompleted,
                    own = lot.own,
                    commodity = cur.commodity,
                    isBlacklisted = cur.isBlacklisted,
                    ownedWhere = cur.ownedWhere,
                    isNew = cur.isNew,
                    doneTier = cur.doneTier,
                    lotTier = lotTier,
                    needsForgeCheck = needsCheck,
                    gainNowPct = gainPct,
                    gainNowStats = gainStats,
                    buyout = lot.buyout,
                }
                local ok, code, rtxt = AP:EvaluateAuctionAutoBuy(probe, opts)
                if ok then
                    if exactCoreFound then cur.coreStatsSum = exactCoreFound end
                    if gainStats > 0 then cur.gainNowStats = gainStats end
                    return lot, "ok", "ok", gainStats, lowestNonOwnBuyout
                else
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
        if InCombatLockdown and InCombatLockdown() then
            AP:StopAuctionEngine("Остановлено: вход в бой")
            return
        end
        local kind = GetOpenAuctionKind()
        if not kind then
            AP:StopAuctionEngine("Аукцион закрыт")
            return
        end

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
                AP:StopAuctionEngine("Таймаут подключения к аукциону")
            end
            return
        end

        if eng.state == "SCANNING" then
            if eng.curSeq == nil then
                if now >= eng.waitUntil then
                    local pass = eng.scanPasses[eng.scanPassIdx]
                    if not pass then
                        SendNextScanPass()
                        return
                    end
                    local seq = NextSeq()
                    eng.curSeq = seq
                    eng.timeoutAt = now + AH_TIMEOUT
                    SendAH("SEARCH", seq, -1, -1, pass.qmask or QMASK_ATTUNE, 0, pass.filter, "")
                end
            elseif eng.timeoutAt > 0 and now >= eng.timeoutAt then
                eng.curSeq = nil
                SendNextScanPass()
            end
            return
        end

        if eng.state == "BUY_FETCH_LOTS" then
            if eng.curSeq == nil then
                if now >= eng.waitUntil then
                    local cur = eng.curItem
                    if not cur then AdvanceBuyQueue(); return end
                    local seq = NextSeq()
                    eng.curSeq = seq
                    eng.fetchedLots = {}
                    eng.timeoutAt = now + AH_TIMEOUT
                    SendAH("ITEMS", seq, cur.itemId, cur.randProp or 0)
                end
            elseif eng.timeoutAt > 0 and now >= eng.timeoutAt then
                eng.curSeq = nil
                eng.skippedCount = eng.skippedCount + 1
                AdvanceBuyQueue()
            end
            return
        end

        if eng.state == "BUY_SEND_BID" then
            if now >= eng.waitUntil then
                local pb = eng.pendingBid
                if not pb or not pb.lot then
                    AdvanceBuyQueue()
                    return
                end
                eng.state = "BUY_WAIT_RESULT"
                eng.timeoutAt = now + AH_TIMEOUT
                pb.sentAt = now
                eng.statusText = string.format("Выкуп %d/%d: %s (%s)",
                    eng.buyIdx, eng.buyTotal, tostring(pb.item.name or "?"), FormatCoinsPlain(pb.lot.buyout))
                SendAH("BID", pb.lot.id, pb.lot.buyout)
                FireEngineUpdate()
            end
            return
        end

        if eng.state == "BUY_WAIT_RESULT" then
            if eng.timeoutAt > 0 and now >= eng.timeoutAt then
                if eng.pendingBid and eng.pendingBid.lot then
                    eng.failedLotIds[eng.pendingBid.lot.id] = true
                end
                eng.failedCount = eng.failedCount + 1
                eng.pendingBid = nil
                AdvanceBuyQueue()
            end
            return
        end

        if eng.state == "BLIZZ_BUY" then
            if now >= eng.waitUntil then
                local cur = eng.curItem
                if not cur or not cur.auctionIndex or type(PlaceAuctionBid) ~= "function" or type(GetAuctionItemInfo) ~= "function" then
                    eng.skippedCount = eng.skippedCount + 1
                    AdvanceBuyQueue()
                    return
                end
                local nm, _, count, _, _, _, _, _, bo9, bo10, _, _, _, _, _, _, id17 = GetAuctionItemInfo("list", cur.auctionIndex)
                local lnk = type(GetAuctionItemLink) == "function" and GetAuctionItemLink("list", cur.auctionIndex) or nil
                local liveId = id17 or (lnk and AP.ExtractItemId(lnk))
                local liveBo = (id17 and bo10) or bo9 or 0
                local maxAllow = eng.singleMode and (eng.singleTargetMax or cur.buyout or 0) or (GetAutoBuyOpts().maxPriceCopper or 0)
                local resAllow = (not eng.singleMode) and (GetAutoBuyOpts().reserveCopper or 0) or 0
                local availMoney = EffectiveMoneyCopper()
                if nm and liveId == cur.itemId and liveBo > 0 and (maxAllow <= 0 or liveBo <= maxAllow) and liveBo <= availMoney and (availMoney - liveBo) >= resAllow then
                    eng.lastSendAt = now
                    local okCall = pcall(PlaceAuctionBid, "list", cur.auctionIndex, liveBo)
                    if okCall then
                        eng.sessionBought[cur.dedupKey or tostring(cur.itemId)] = true
                        eng.boughtCount = eng.boughtCount + 1
                        eng.spentCopper = eng.spentCopper + liveBo
                        eng.pendingSpentCopper = (eng.pendingSpentCopper or 0) + liveBo
                        eng.gainedStats = eng.gainedStats + (cur.gainNowStats or 0)
                        if DEFAULT_CHAT_FRAME then
                            DEFAULT_CHAT_FRAME:AddMessage(string.format(
                                "|cff38bdf8[AttuneParser Аук]|r |cff40ff40Куплено:|r %s (|cff40ff40+%d стат|r) за %s",
                                ItemColorName(cur), cur.gainNowStats or 0, FormatCoinsPlain(liveBo)
                            ))
                        end
                    else
                        eng.failedCount = eng.failedCount + 1
                    end
                else
                    eng.skippedCount = eng.skippedCount + 1
                end
                AdvanceBuyQueue()
            end
        end
    end)

    local function OnAHAddonMessage(prefix, msg)
        if type(prefix) ~= "string" or string.sub(prefix, 1, 9) ~= "ASMSG_AH_" then return end
        local op = string.sub(prefix, 10)
        local t = SplitTab(msg or "")

        if op == "SR" and eng.state == "SCANNING" and eng.curSeq and tonumber(t[1]) == eng.curSeq then
            local entry = tonumber(t[2])
            if entry then
                local rp = tonumber(t[3]) or 0
                local minBuy = tonumber(t[4]) or 0
                local qty = tonumber(t[5]) or 0
                local flags = tonumber(t[6]) or 0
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
                    class = tonumber(t[10]) or 0,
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
            if t[4] == "busy" and eng.retries < 3 then
                eng.retries = eng.retries + 1
                eng.waitUntil = GetTime() + AH_BUSY_RETRY
                eng.timeoutAt = 0
                return
            end
            -- If a combined q=2..6 search pass hit a server cap (truncated / >=200 rows), enqueue a dedicated green-only pass (qmask=4)
            local curPass = eng.scanPasses[eng.scanPassIdx]
            local totSrv = tonumber(t[2]) or 0
            local shownSrv = tonumber(t[3]) or 0
            local maybeTrunc = (totSrv > shownSrv and shownSrv > 0) or ((eng.passRowCount or 0) >= 200)
            if curPass and not curPass.qmask and maybeTrunc and #eng.scanPasses < 10 then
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
            if (t[3] == "busy" or t[4] == "busy") and eng.retries < 2 then
                eng.retries = eng.retries + 1
                eng.fetchedLots = nil
                eng.waitUntil = GetTime() + AH_BUSY_RETRY
                eng.timeoutAt = 0
                return
            end
            eng.retries = 0
            local cur = eng.curItem
            local bestLot, code, rtxt, liveStats, liveLowest = PickBestLiveLot(cur, eng.fetchedLots)
            eng.fetchedLots = nil
            if bestLot then
                eng.pendingBid = { item = cur, lot = bestLot, liveStats = liveStats or cur.gainNowStats or 0 }
                eng.state = "BUY_SEND_BID"
                eng.waitUntil = eng.lastSendAt + AH_GAP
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
                if code == "reserve" or code == "no_money" then
                    FinishAutoBuy("Стоп: " .. (rtxt or "лимит золота"))
                    return
                end
                eng.skippedCount = eng.skippedCount + 1
                if eng.singleMode and DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser Аук]|r |cffffb040Пропуск:|r " .. tostring(cur and cur.name or "?") .. " - " .. tostring(rtxt or code))
                end
                AdvanceBuyQueue()
            end
        elseif op == "R" and eng.state == "BUY_WAIT_RESULT" and eng.pendingBid then
            local what, ok, srvMsg = t[1], (t[2] == "1"), t[3] or ""
            if what == "BID" then
                local pb = eng.pendingBid
                eng.pendingBid = nil
                -- If PrimeAH itemBuy panel is open, its OnResult.BID fires ib:Load() immediately:
                -- advance lastSendAt so our next packet respects the server 250ms anti-flood gap.
                local pah = rawget(_G, "PrimeAH")
                if ok and pah and pah.panels and pah.panels.itemBuy and pah.panels.itemBuy:IsShown() then
                    eng.lastSendAt = GetTime() + 0.10
                end
                if ok then
                    local dkey = pb.item.dedupKey or tostring(pb.item.itemId)
                    eng.sessionBought[dkey] = true
                    eng.boughtCount = eng.boughtCount + 1
                    eng.spentCopper = eng.spentCopper + (pb.lot.buyout or 0)
                    eng.pendingSpentCopper = (eng.pendingSpentCopper or 0) + (pb.lot.buyout or 0)
                    local stGain = pb.liveStats or pb.item.gainNowStats or 0
                    eng.gainedStats = eng.gainedStats + stGain
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage(string.format(
                            "|cff38bdf8[AttuneParser Аук]|r |cff40ff40Куплено:|r %s (|cff40ff40+%d стат|r) за %s",
                            ItemColorName(pb.item), stGain, FormatCoinsPlain(pb.lot.buyout)
                        ))
                    end
                else
                    if pb.lot and pb.lot.id then eng.failedLotIds[pb.lot.id] = true end
                    eng.failedCount = eng.failedCount + 1
                    eng.lastErr = srvMsg
                    if DEFAULT_CHAT_FRAME and srvMsg ~= "" then
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser Аук]|r |cffff7070Отказ:|r " .. tostring(pb.item.name or "?") .. " - " .. srvMsg)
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

    local AH_PLAYER_DIST = { WHISPER = true, PARTY = true, RAID = true, GUILD = true, BATTLEGROUND = true }
    local function IsServerAHMsg(dist, sender)
        if dist and AH_PLAYER_DIST[dist] and sender and sender ~= "" and type(UnitName) == "function" then
            local me = UnitName("player")
            local bare = tostring(sender):match("^([^%-]+)") or sender
            if me and me ~= "" and bare ~= me then
                return false
            end
        end
        return true
    end

    local engEv = CreateFrame("Frame")
    engEv:RegisterEvent("CHAT_MSG_ADDON")
    engEv:RegisterEvent("AUCTION_HOUSE_CLOSED")
    engEv:RegisterEvent("PLAYER_REGEN_DISABLED")
    engEv:RegisterEvent("PLAYER_MONEY")
    engEv:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
        if event == "CHAT_MSG_ADDON" then
            if IsServerAHMsg(a3, a4) then
                OnAHAddonMessage(a1, a2)
            end
        elseif event == "PLAYER_MONEY" then
            eng.pendingSpentCopper = 0
        elseif event == "AUCTION_HOUSE_CLOSED" then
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

        local fs = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if PS.ApplyFont then PS.ApplyFont(fs, "B", 11.5) end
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

    local function FormatCoinsFull(c)
        c = tonumber(c) or 0
        if c <= 0 then return "-" end
        local g = math_floor(c / 10000)
        local s = math_floor((c % 10000) / 100)
        if g > 0 then
            return string.format("%d зол. %d сер.", g, s)
        end
        return string.format("%d сер. %d мед.", s, c % 100)
    end

    local lastAucErr = nil
    local function ReportAucErr(where, err)
        local msg = tostring(where) .. ": " .. tostring(err)
        if lastAucErr ~= msg then
            lastAucErr = msg
            DEFAULT_CHAT_FRAME:AddMessage("|cffff4040[AttuneParser AucErr]|r " .. msg)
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
        local lbl = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(lbl, "R", 11) end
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
                return string.format("%.2g", v)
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

        local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(fs, "R", 11) end
        fs:SetPoint("LEFT", chk, "RIGHT", 5, 0)
        fs:SetText(labelText)
        b.label = fs

        function b:Sync()
            local on = AP:GetSetting(settingKey) ~= false
            PS.StyleCheck(self.chk, self.mark, on)
            self.label:SetTextColor(on and 0.94 or 0.56, on and 0.96 or 0.60, on and 0.98 or 0.68)
        end
        b:SetScript("OnClick", function(self)
            AP:SetSetting(settingKey, AP:GetSetting(settingKey) == false)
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

        local hdr = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        if PS.ApplyFont then PS.ApplyFont(hdr, "H", 13.5) end
        hdr:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 38 or 14, -12)
        hdr:SetSize(290, 16)
        hdr:SetJustifyH("LEFT")
        if hdr.SetWordWrap then hdr:SetWordWrap(false) end
        hdr:SetText("|cffffd200AttuneParser - Аукцион и Автовыкуп|r")

        f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(f.sub, "R", 11.2) end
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

        -- Row 3: Quick toggles
        f.chkNew = MakeCompactToggle(ctrl, 8, -54, 88, "Новые", "aucBuyNew",
            "Автовыкуп новых вещей", "Выкупать непоглощенные предметы (дадут минимум +20% статов).")
        f.chkForge = MakeCompactToggle(ctrl, 102, -54, 118, "Ковка (подтв.)", "aucBuyForge",
            "Автовыкуп подтвержденной ковки", "Выкупать вещи с тиром ковки выше текущего. Лоты [Пров.] без подтверждения сервера НИКОГДА не автовыкупаются.")
        f.chkSkipOwned = MakeCompactToggle(ctrl, 232, -54, 150, "Без дублей (сумки/банк)", "aucSkipOwned",
            "Пропускать уже имеющиеся", "Не покупать вещь, если она уже лежит в сумках, надета, в банке, Банке вещей или у сборщика.")

        local listBox = CreateFrame("Frame", nil, f)
        listBox:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -133)
        listBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 36)
        PS.StyleBox(listBox, 0.38, false)
        listBox:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.11)

        f.emptyTxt = listBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(f.emptyTxt, "R", 12) end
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
                        elseif it.isNew then
                            tg = "|cff40ff40[Нов]|r "
                        elseif it.needsForgeCheck then
                            tg = "|cffffd200[Пров.]|r "
                        else
                            tg = "|cffffd200[Ков]|r "
                        end
                        r.nameTxt:SetText(tg .. ItemColorName(it))
                        local statStr
                        if (it.gainNowStats or 0) > 0 then
                            if it.goldPerStat then
                                statStr = string.format("|cff40ff40+%d|r |cff94a3b8(%.1fз)|r", it.gainNowStats, it.goldPerStat)
                            else
                                statStr = "|cff40ff40+" .. it.gainNowStats .. " ст.|r"
                            end
                        else
                            statStr = "|cff94a3b8" .. (it.lotTierName or "?") .. "|r"
                        end
                        r.tierTxt:SetText(statStr)
                        local pCol = elig and "|cfffbbf24" or ((code == "over_max_price" or code == "over_gps" or code == "reserve" or code == "no_money") and "|cffff7878" or "|cff94a3b8")
                        r.priceTxt:SetText(pCol .. FormatCoins(it.buyout) .. "|r")

                        if r.buyBtn then
                            local canSingle = (not engineBusy) and (not it.own) and (not it.commodity) and ((it.buyout or 0) > 0) and code ~= "bought" and code ~= "unverified_forge"
                            if code == "bought" then
                                r.buyBtn.label:SetText("|cff34d399ОК|r")
                                r.buyBtn:Disable()
                                r.buyBtn:SetAlpha(0.65)
                            elseif canSingle then
                                r.buyBtn.label:SetText(elig and "|cff86efacКуп.|r" or "Куп.")
                                r.buyBtn:Enable()
                                r.buyBtn:SetAlpha(elig and 1.0 or 0.72)
                            else
                                r.buyBtn.label:SetText("-")
                                r.buyBtn:Disable()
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

            r.buyBtn = PS.MakeBtn(r, 42, 20, "Куп.", "dark")
            r.buyBtn:SetPoint("RIGHT", r, "RIGHT", -4, 0)
            r.buyBtn:SetScript("OnClick", function()
                if r._it then AP:BuySingleAuctionCandidate(r._it) end
            end)
            r.buyBtn:SetScript("OnEnter", function(self)
                local it = r._it
                if not it then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("|cffffd200Мгновенный выкуп 1 шт.|r")
                GameTooltip:AddLine("Предмет: " .. ItemColorName(it), 1, 1, 1)
                GameTooltip:AddLine("Макс. цена выкупа: " .. FormatCoinsFull(it.buyout), 1, 0.85, 0.35)
                GameTooltip:AddLine("Перед покупкой перепроверяется живой лот (цена не может вырасти выше указанной).", 0.8, 0.85, 0.9, true)
                GameTooltip:Show()
            end)
            r.buyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

            r.priceTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS.ApplyFont then PS.ApplyFont(r.priceTxt, "B", 11) end
            r.priceTxt:SetPoint("RIGHT", r.buyBtn, "LEFT", -5, 0)
            r.priceTxt:SetSize(64, 16)
            r.priceTxt:SetJustifyH("RIGHT")
            if r.priceTxt.SetWordWrap then r.priceTxt:SetWordWrap(false) end

            r.tierTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS.ApplyFont then PS.ApplyFont(r.tierTxt, "R", 10.8) end
            r.tierTxt:SetPoint("RIGHT", r.priceTxt, "LEFT", -4, 0)
            r.tierTxt:SetSize(78, 16)
            r.tierTxt:SetJustifyH("RIGHT")
            if r.tierTxt.SetWordWrap then r.tierTxt:SetWordWrap(false) end

            r.nameTxt = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS.ApplyFont then PS.ApplyFont(r.nameTxt, "R", 11.2) end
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
                    local engBusy = AP.aucEngine and AP.aucEngine.state ~= "IDLE"
                    local canSingle = (not engBusy) and (not it.own) and (not it.commodity) and ((it.buyout or 0) > 0)
                        and self._eligCode ~= "bought" and self._eligCode ~= "unverified_forge"
                    if canSingle then
                        AP:BuySingleAuctionCandidate(it)
                    end
                    return
                end
                if mBtn == "RightButton" then
                    AP:ToggleAuctionSessionSkip(it)
                    return
                end
                local pah = rawget(_G, "PrimeAH")
                if pah then
                    if pah.panels and pah.panels.itemBuy and pah.panels.itemBuy:IsShown() and it.primeLot and type(pah.panels.itemBuy.Select) == "function" then
                        pcall(pah.panels.itemBuy.Select, pah.panels.itemBuy, it.primeLot)
                        return
                    end
                    if it.primeRow then
                        if it.commodity and type(pah.ShowCommodityBuy) == "function" then
                            pcall(pah.ShowCommodityBuy, it.primeRow)
                            return
                        elseif type(pah.ShowItemBuy) == "function" then
                            pcall(pah.ShowItemBuy, it.primeRow)
                            return
                        end
                    end
                    if type(pah.SearchByName) == "function" and it.name then
                        pcall(pah.SearchByName, it.name)
                    end
                elseif _G.BrowseName and it.name then
                    _G.BrowseName:SetText(it.name)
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
                local gpsPart = it.goldPerStat and string.format(" | %.1f зол./стат", it.goldPerStat) or ""
                local abLine = self._elig
                    and "|cff40ff40Автовыкуп: Подходит|r"
                    or ("|cffffa040Автовыкуп: Пропуск - " .. tostring(self._eligReason or "?") .. "|r")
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
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)

            aucRows[i] = r
        end
        f.rows = aucRows

        f.footTxt = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(f.footTxt, "R", 11) end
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
                local metaH = { ilvl = row.data.ilvl, quality = row.data.quality, class = row.data.class }
                local uidP = (sfx < 0 and AP.EstimateRandomSuffixFactor) and AP.EstimateRandomSuffixFactor(row.data.ilvl, row.data.quality, nil) or 0
                local link = "item:" .. eid .. ":0:0:0:0:0:" .. sfx .. ":" .. uidP
                local host = (row.cells and row.cells[2]) or row
                if not row._apTag then
                    local holder = CreateFrame("Frame", nil, host)
                    holder:SetSize(44, 16)
                    holder:SetFrameLevel((host:GetFrameLevel() or 1) + 6)
                    holder:SetBackdrop({
                        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                        tile = true, tileSize = 8, edgeSize = 8,
                        insets = { left = 2, right = 2, top = 2, bottom = 2 },
                    })
                    holder:SetBackdropColor(0.05, 0.08, 0.12, 0.88)
                    holder:SetBackdropBorderColor(0.25, 0.55, 0.45, 0.7)
                    if host ~= row then
                        holder:SetPoint("RIGHT", host, "RIGHT", -6, 0)
                    else
                        holder:SetPoint("RIGHT", row, "RIGHT", -156, 0)
                    end
                    local fs = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                    if PS and PS.ApplyFont then PS.ApplyFont(fs, "B", 10.5) end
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
        local elig, estCopper, estStats = AP:GetAuctionAutoBuyPreview(cands)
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
            local isBuying = eng and (eng.state == "BUY_FETCH_LOTS" or eng.state == "BUY_SEND_BID" or eng.state == "BUY_WAIT_RESULT" or eng.state == "BLIZZ_BUY" or (eng.state == "WAIT_HELLO" and type(eng.waitHelloGoal) == "table"))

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
            if aucFrame.chkSkipOwned then aucFrame.chkSkipOwned:Sync() end

            if isScanning or isBuying then
                aucFrame.sub:SetText("|cff38bdf8" .. tostring(eng.statusText or "Выполнение...") .. "|r")
            elseif #elig > 0 then
                aucFrame.sub:SetText(string.format("Лотов: %d | Под выкуп: |cff40ff40%d|r (~%s, |cff40ff40+%d стат|r)",
                    #cands, #elig, FormatCoins(estCopper), estStats))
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
        DEFAULT_CHAT_FRAME:AddMessage(string.format(
            "|cff38bdf8[AP AucDebug]|r open=%s (%s) srvOk=%s state=%s scan=%s rows=%d cands=%d elig=%d bought=%d err=%s",
            tostring(isOpen), tostring(kind), tostring(pah and pah.serverOk),
            tostring(eng and eng.state), tostring(eng and eng.hasScan),
            brCnt, cCnt, eCnt, tonumber(eng and eng.boughtCount) or 0, tostring(lastAucErr)
        ))
    end

    local function TryHookAuctionFrames()
        local pf = rawget(_G, "PrimeAuctionHouseFrame")
        if pf and not hookState.prime then
            hookState.prime = true
            pf:HookScript("OnShow", function() AP.After(0.08, function() AP:RefreshAuctionHelper() end, "ap_auc_show") end)
            pf:HookScript("OnHide", function()
                if AP.aucEngine and AP.aucEngine.state ~= "IDLE" then
                    AP:StopAuctionEngine("Аукцион закрыт")
                end
                AP:RefreshAuctionHelper()
            end)
            local pah = rawget(_G, "PrimeAH")
            if pah and type(hooksecurefunc) == "function" then
                if type(pah.SetTab) == "function" then
                    pcall(hooksecurefunc, pah, "SetTab", function()
                        AP.After(0.05, function() AP:RefreshAuctionHelper() end, "ap_auc_tab")
                    end)
                end
                if pah.browse and pah.browse.list then
                    pcall(hooksecurefunc, pah.browse.list, "Refresh", function()
                        AP.After(0.05, function() AP:RefreshAuctionHelper() end, "ap_auc_list")
                    end)
                end
                if pah.panels and pah.panels.itemBuy and pah.panels.itemBuy.ItemList then
                    pcall(hooksecurefunc, pah.panels.itemBuy.ItemList, "Refresh", function()
                        AP.After(0.05, function() AP:RefreshAuctionHelper() end, "ap_auc_ib")
                    end)
                end
            end
        end
        local af = rawget(_G, "AuctionFrame")
        if af and not hookState.blizz then
            hookState.blizz = true
            af:HookScript("OnShow", function() AP.After(0.08, function() AP:RefreshAuctionHelper() end, "ap_blizz_auc_show") end)
            af:HookScript("OnHide", function()
                if AP.aucEngine and AP.aucEngine.state ~= "IDLE" then
                    AP:StopAuctionEngine("Аукцион закрыт")
                end
                AP:RefreshAuctionHelper()
            end)
            if type(rawget(_G, "AuctionFrameBrowse_Update")) == "function" and type(hooksecurefunc) == "function" then
                pcall(hooksecurefunc, "AuctionFrameBrowse_Update", function()
                    AP.After(0.05, function() AP:RefreshAuctionHelper() end, "ap_blizz_auc_upd")
                end)
            end
        end
    end

    AP:RegisterCallback("AUCTION_FORGE_UPDATED", function()
        AP.After(0.06, function() AP:RefreshAuctionHelper() end, "ap_auc_forge")
    end)
    AP:RegisterCallback("AUCTION_ENGINE_UPDATED", function()
        AP.After(0.03, function() AP:RefreshAuctionHelper() end, "ap_auc_eng")
    end)
    AP:RegisterCallback("ATTUNE_UPDATED", function()
        if IsAnyAuctionOpen() then
            AP.After(0.12, function() AP:RefreshAuctionHelper() end, "ap_auc_attune")
        end
    end)
    AP:RegisterCallback("FORGE_UPDATED", function()
        if IsAnyAuctionOpen() then
            AP.After(0.12, function() AP:RefreshAuctionHelper() end, "ap_auc_attune")
        end
    end)
    AP:RegisterCallback("PETLOOT_UPDATED", function()
        if IsAnyAuctionOpen() then
            AP.After(0.15, function() AP:RefreshAuctionHelper() end, "ap_auc_inv")
        end
    end)
    AP:RegisterCallback("SERVER_SYNC_UPDATED", function(_, tag)
        if IsAnyAuctionOpen() and (tag == "ASMSG_WH_SET" or tag == "ASMSG_IB_RES") then
            AP.After(0.15, function() AP:RefreshAuctionHelper() end, "ap_auc_inv")
        end
    end)
    AP:RegisterCallback("SETTINGS_UPDATED", function(_, k)
        if k == "showAuctionUI" or k == "aucBtnPos" or k == "aucDocked" or k == "aucFramePos"
            or k == "aucMaxPriceGold" or k == "aucMaxPerStatGold" or k == "aucReserveGold"
            or k == "aucBuyNew" or k == "aucBuyForge" or k == "aucSkipOwned" or k == "aucSortBy" then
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
    aucEv:SetScript("OnEvent", function(_, event, a1)
        if event == "PLAYER_LOGIN" or (event == "ADDON_LOADED" and (a1 == "PrimeAuctionHouse" or a1 == "Blizzard_AuctionUI")) then
            TryHookAuctionFrames()
        elseif event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_ITEM_LIST_UPDATE" or event == "PLAYER_MONEY" then
            TryHookAuctionFrames()
            AP.After(0.10, function() AP:RefreshAuctionHelper() end, "ap_auc_ev")
        elseif event == "BAG_UPDATE" or event == "PLAYER_EQUIPMENT_CHANGED" then
            if IsAnyAuctionOpen() then
                AP.After(0.15, function() AP:RefreshAuctionHelper() end, "ap_auc_inv")
            end
        elseif event == "AUCTION_HOUSE_CLOSED" then
            AP:RefreshAuctionHelper()
        end
    end)
end

---------------------------------------------------------------------------
-- 3. Оповещение в чате для окна обмена (Trade / Inspect FORGE_VIEW_UPDATED)
---------------------------------------------------------------------------
do
    local lastTradeSig = ""
    local trEv = CreateFrame("Frame")
    trEv:RegisterEvent("TRADE_CLOSED")
    trEv:SetScript("OnEvent", function() lastTradeSig = "" end)
    AP:RegisterCallback("FORGE_VIEW_UPDATED", function(_, ctx)
        if ctx ~= "TRADE" then return end
        if AP:GetSetting("tradeAlert") == false then return end
        if not (_G.TradeFrame and _G.TradeFrame:IsShown()) then return end
        local list = AP:GetInspectTradeCandidates("TRADE")
        if not list or #list == 0 then return end

        local parts, sigParts = {}, {}
        local totalGain = 0
        local extraCnt = 0
        for i = 1, #list do
            local it = list[i]
            if it.canGainNow or it.isNew then
                totalGain = totalGain + (it.gainNowStats or 0)
                sigParts[#sigParts + 1] = tostring(it.itemId or 0) .. ":" .. tostring(it.sfx or 0) .. ":" .. tostring(it.lotTier or 0)
                if #parts < 4 then
                    parts[#parts + 1] = string.format("%s (+%d%%, +%d стат)", ItemColorName(it), it.gainNowPct or 0, it.gainNowStats or 0)
                else
                    extraCnt = extraCnt + 1
                end
            end
        end
        if #parts > 0 then
            local sig = table.concat(sigParts, ",") .. "|" .. tostring(totalGain)
            if sig ~= lastTradeSig then
                lastTradeSig = sig
                local tail = (extraCnt > 0) and (" и еще " .. extraCnt) or ""
                DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[AttuneParser Обмен]|r Полезно к поглощению (|cff40ff40+%d стат|r): %s%s", totalGain, table.concat(parts, "; "), tail))
            end
        end
    end)
end

---------------------------------------------------------------------------
-- 4. ServerSync (встроено в Integrations для мгновенной работы по /reload)
---------------------------------------------------------------------------
do
local math_floor, math_max, math_min = math.floor, math.max, math.min
local tonumber, tostring, pairs, ipairs = tonumber, tostring, pairs, ipairs

local PLAYER_DIST = { WHISPER = true, PARTY = true, RAID = true, GUILD = true, BATTLEGROUND = true }

local function IsServerAddonMsg(dist, sender)
    if dist and PLAYER_DIST[dist] and sender and sender ~= "" and type(UnitName) == "function" then
        local me = UnitName("player")
        local bare = tostring(sender):match("^([^%-]+)") or sender
        if me and me ~= "" and bare ~= me then
            return false
        end
    end
    return true
end

local function HasBit(mask, bitIdx)
    mask = tonumber(mask) or 0
    local p = 2 ^ bitIdx
    return math_floor(mask / p) % 2 == 1
end

local function ToggleBitVal(mask, bitVal, maxMask, on)
    mask = tonumber(mask) or 0
    local cur = (bit and bit.band) and (bit.band(mask, bitVal) ~= 0) or (math_floor(mask / bitVal) % 2 == 1)
    local want = (on == nil) and (not cur) or (on and true or false)
    if want == cur then return mask % maxMask end
    if want then
        return (mask + bitVal) % maxMask
    else
        return (mask - bitVal) % maxMask
    end
end

local function SendAddonWhisp(prefix, body)
    if type(SendAddonMessage) ~= "function" then return false end
    local me = type(UnitName) == "function" and UnitName("player")
    if not me or me == "" then return false end
    return pcall(SendAddonMessage, prefix, body or "", "WHISPER", me)
end

local function SendSrv(prefix, body)
    if type(SendServerMessage) == "function" then
        if body ~= nil then
            return pcall(SendServerMessage, prefix, tostring(body))
        end
        return pcall(SendServerMessage, prefix)
    end
    return SendAddonWhisp(prefix, body and tostring(body) or "")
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
    vault = { state = 0, quick = 0, curBest = 0, curMap = "", curStage = 0, curIlvl = 0, best = 0, mapName = "", stage = 0, ilvl = 0, claimed = 0, resetIn = 0, resetAt = 0, opts = {}, pending = nil, loaded = false },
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
    if #f < 11 then return nil end
    local guid = tonumber(f[1])
    local entry = tonumber(f[2])
    if not guid or not entry then return nil end
    local suffix = tonumber(f[3]) or 0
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

local function HandleServerAddon(prefix, msg)
    msg = tostring(msg or "")
    if prefix == "ASMSG_IB_RESET" then
        local a = { strsplit("\t", msg) }
        SS.ib.byGuid = {}
        SS.ib.items = {}
        SS.ib.cap = tonumber(a[2]) or SS.ib.cap
        SS.ib.dspSkill = tonumber(a[5]) or SS.ib.dspSkill
        SS.ib.dspBatch = (tonumber(a[6]) == 1)
        SS.ib.capLvl = tonumber(a[7]) or SS.ib.capLvl
        SS.ib.capMax = tonumber(a[8]) or SS.ib.capMax
        SS.ib.sfxBatch = (tonumber(a[9]) == 1)
        SS.ib.loaded = true
        SS.ib.fullLoaded = ((tonumber(a[1]) or 0) == 0)
    elseif prefix == "ASMSG_IB_ITEM" then
        for tok in msg:gmatch("[^;]+") do
            local it = ParseIBToken(tok)
            if it then
                if SS.ib.byGuid[it.guid] then
                    for i = #SS.ib.items, 1, -1 do
                        if SS.ib.items[i].guid == it.guid then table.remove(SS.ib.items, i) end
                    end
                end
                SS.ib.items[#SS.ib.items + 1] = it
                SS.ib.byGuid[it.guid] = it
            end
        end
        SS.ib.loaded = true
    elseif prefix == "ASMSG_IB_ADD" then
        local it = ParseIBToken(msg)
        if it then
            if SS.ib.byGuid[it.guid] then
                for i = #SS.ib.items, 1, -1 do
                    if SS.ib.items[i].guid == it.guid then table.remove(SS.ib.items, i) end
                end
            end
            SS.ib.items[#SS.ib.items + 1] = it
            SS.ib.byGuid[it.guid] = it
            SS.ib.loaded = true
            if type(SS.onIBUpdate) == "function" then SS.onIBUpdate(prefix) end
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
            AP:Fire("ATTUNE_UPDATED", prefix)
        end
    elseif prefix == "ASMSG_IB_DEL" then
        local guid = tonumber(msg:match("^(%d+)"))
        local removedIb = false
        if guid and SS.ib.byGuid[guid] then
            SS.ib.byGuid[guid] = nil
            for i = #SS.ib.items, 1, -1 do
                if SS.ib.items[i].guid == guid then table.remove(SS.ib.items, i) end
            end
            removedIb = true
        end
        local hadWh = guid and SS.wh and SS.wh.ibg and (SS.wh.ibg[guid] ~= nil) or false
        if SS.ibPut then SS.ibPut.fullUntil = 0 end
        if guid and type(SS.onIBDel) == "function" then SS.onIBDel(guid) end
        if removedIb or hadWh then
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
            AP:Fire("ATTUNE_UPDATED", prefix)
        end
    elseif prefix == "ASMSG_IB_DONE" or prefix == "ASMSG_IB_CAP" then
        if prefix == "ASMSG_IB_CAP" then
            local a = { strsplit("\t", msg) }
            SS.ib.capLvl = tonumber(a[1]) or SS.ib.capLvl
            SS.ib.capMax = tonumber(a[2]) or SS.ib.capMax
            SS.ib.cap = tonumber(a[3]) or SS.ib.cap
            if SS.ibPut then SS.ibPut.fullUntil = 0 end
        end
        SS.ib.loaded = true
        if prefix == "ASMSG_IB_DONE" then
            SS.ib.fullLoaded = true
            if type(SS.onIBUpdate) == "function" then SS.onIBUpdate(prefix) end
        end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
        AP:Fire("ATTUNE_UPDATED", prefix)
    elseif prefix == "ASMSG_IB_RES" then
        local cStr, rTxt, nStr = strsplit("\t", msg)
        if type(SS.onIBRes) == "function" then
            SS.onIBRes(tonumber(cStr) or 0, rTxt or "", tonumber(nStr))
        end
    elseif prefix == "ASMSG_IB_WORN" then
        SS.ib.worn = SS.ib.worn or {}
        for k in pairs(SS.ib.worn) do SS.ib.worn[k] = nil end
        for sl, t in msg:gmatch("(%d+):(%d+)") do
            local sid = tonumber(sl)
            if sid then SS.ib.worn[sid + 1] = tonumber(t) or 0 end
        end
    elseif prefix == "ASMSG_WH_RESET" then
        local src = msg:match("^(%S+)")
        src = src and src:lower() or nil
        if src == "bk" then SS.wh.bk = {}
        elseif src == "pl" then SS.wh.pl = {}
        elseif src == "ib" then SS.wh.ib = {}; SS.wh.ibg = {} end
        SS.wh.loaded = true
    elseif prefix == "ASMSG_WH_SET" then
        local src, body = msg:match("^(%S+)\t(.*)$")
        src = src and src:lower() or nil
        local dst = (src == "bk" and SS.wh.bk) or (src == "pl" and SS.wh.pl) or (src == "ib" and SS.wh.ib)
        if dst then
            for e, c in (body or ""):gmatch("(%d+):(%d+)") do
                local eid, cnt = tonumber(e), tonumber(c)
                if eid then dst[eid] = (cnt and cnt > 0) and cnt or nil end
            end
            SS.wh.loaded = true
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
        end
    elseif prefix == "ASMSG_WH_IBG" then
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
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
        AP:Fire("ATTUNE_UPDATED", prefix)
    elseif prefix == "ASMSG_RB_RESET" then
        local used, mx = msg:match("^%s*(%d+)%s*:%s*(%d+)%s*$")
        SS.rb.contents = {}
        SS.rb.used = tonumber(used) or 0
        SS.rb.max = tonumber(mx) or 0
        SS.rb.loaded = true
    elseif prefix == "ASMSG_RB_LIST" then
        for id, cnt in msg:gmatch("(%d+):(%d+)") do
            local iid, c = tonumber(id), tonumber(cnt)
            if iid then SS.rb.contents[iid] = (c and c > 0) and c or nil end
        end
        SS.rb.loaded = true
    elseif prefix == "ASMSG_RB_UPDATE" then
        local id, cnt = msg:match("(%d+):(%d+)")
        local iid, c = tonumber(id), tonumber(cnt)
        if iid then
            local prev = SS.rb.contents[iid]
            SS.rb.contents[iid] = (c and c > 0) and c or nil
            if (prev == nil) and (c and c > 0) then SS.rb.used = (SS.rb.used or 0) + 1
            elseif prev and (not c or c == 0) then SS.rb.used = math_max(0, (SS.rb.used or 0) - 1) end
            SS.rb.loaded = true
            SaveRBCacheToDB()
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
            AP:Fire("ATTUNE_UPDATED", prefix)
        end
    elseif prefix == "ASMSG_RB_OPEN" or prefix == "ASMSG_RB_RESULT" then
        if prefix == "ASMSG_RB_OPEN" then
            SaveRBCacheToDB()
            AP:Fire("ATTUNE_UPDATED", prefix)
        end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_DSP_END" then
        local sk, mx, rk = strsplit("\t", msg)
        if tonumber(sk) then SS.dsp.skill = tonumber(sk) end
        if tonumber(mx) then SS.dsp.maxSkill = tonumber(mx) end
        if tonumber(rk) then SS.dsp.rank = tonumber(rk) end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_DSP_RANK" then
        local code, nr = strsplit("\t", msg)
        if code == "ok" and tonumber(nr) then SS.dsp.rank = tonumber(nr) end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_DSP_PREF" then
        SS.dsp.alertOn = (msg:match("^([^\t]*)") ~= "0")
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_DSP_RES" then
        local code, _, qty, _, bQty, gained, newSkill = strsplit("\t", msg)
        if code == "ok" then
            SS.dsp.sessionDust = (SS.dsp.sessionDust or 0) + (tonumber(qty) or 0) + (tonumber(bQty) or 0)
            SS.dsp.sessionGained = (SS.dsp.sessionGained or 0) + (tonumber(gained) or 0)
        end
        local nsk = tonumber(newSkill)
        if nsk and nsk > 0 then
            SS.dsp.skill = nsk
            SS.ib.dspSkill = math_max(SS.ib.dspSkill or 0, nsk)
        end
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_DSP_SHARD" then
        local g, k = strsplit("\t", msg)
        g = tostring(g or ""):gsub("%s+", "")
        if g ~= "" then
            if not g:find("^0[xX]") then g = "0x" .. g end
            SS.dsp.shards[g:lower()] = { kind = tonumber(k) or 1, expiresAt = GetTime() + 95 }
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
        end
    elseif prefix == "ASMSG_DSP_SHARDX" then
        local g = (strsplit("\t", msg) or ""):gsub("%s+", "")
        if g ~= "" then
            if not g:find("^0[xX]") then g = "0x" .. g end
            SS.dsp.shards[g:lower()] = nil
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
        end
    elseif prefix == "ASMSG_WB_CD" then
        local now, first, chunk = strsplit("\t", msg)
        SS.wb.srvNow = tonumber(now)
        SS.wb.locSnap = GetTime()
        if first == "1" then
            SS.wb.cd = {}
            SS.wb.marathonDone = 0
            SS.wb.marathonFail = 0
        end
        if chunk and chunk ~= "" then
            for pr in chunk:gmatch("[^;]+") do
                local e, r = strsplit(":", pr)
                local eid, rdy = tonumber(e), tonumber(r)
                if eid == 909998 then
                    SS.wb.marathonDone = rdy or 0
                elseif eid == 909997 then
                    SS.wb.marathonFail = rdy or 0
                elseif eid and rdy then
                    SS.wb.cd[eid] = rdy
                end
            end
        end
        SS.wb.loaded = true
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_WV2_WEEK" then
        local a = { strsplit("\t", msg) }
        local srvNow = tonumber(a[3])
        if srvNow and srvNow > 0 then
            SS.wb.srvNow = srvNow
            SS.wb.locSnap = GetTime()
        end
    elseif prefix == "ASMSG_WV2_WBOSS" then
        local a = { strsplit("\t", msg) }
        local wIdx = tonumber(a[2])
        local entry = tonumber(a[4])
        local readyU = tonumber(a[6])
        local iconPath = (a[7] and a[7] ~= "" and a[7] ~= "0") and a[7] or nil
        if entry then
            if wIdx and wIdx > 0 then SS.wb.idx[entry] = wIdx end
            if iconPath then SS.wb.icons[entry] = iconPath end
            if readyU and readyU > 0 then
                SS.wb.cd[entry] = readyU
            elseif readyU == 0 then
                SS.wb.cd[entry] = nil
            end
            if a[8] and a[8] ~= "" then
                SS.wb.names[entry] = a[8]
                if entry >= 90060 and entry <= 90099 then
                    local realE = 910059 + (entry - 90059)
                    if not SS.wb.names[realE] then SS.wb.names[realE] = a[8] end
                    if iconPath and not SS.wb.icons[realE] then SS.wb.icons[realE] = iconPath end
                elseif entry >= 910060 and entry <= 910099 then
                    local offE = 90059 + (entry - 910059)
                    if not SS.wb.names[offE] then SS.wb.names[offE] = a[8] end
                    if iconPath and not SS.wb.icons[offE] then SS.wb.icons[offE] = iconPath end
                end
            end
            AP:Fire("SERVER_SYNC_UPDATED", prefix)
        end
    elseif prefix == "ASMSG_WV2_INFO_END" then
        SS.wb.loaded = true
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_MPLUS_M_VAULT" then
        SS.vault.quick = tonumber(msg) or 0
        SS.vault.loaded = true
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_MPLUS_VAULT" then
        local a = { strsplit("\t", msg) }
        SS.vault.pending = {
            state = tonumber(a[1]) or 0,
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
    elseif prefix == "ASMSG_MPLUS_VAULT_OPT" and SS.vault.pending then
        local idx, entry = strsplit("\t", msg)
        local i, e = tonumber(idx), tonumber(entry)
        if i and e and i >= 0 and i < 3 then
            SS.vault.pending.opts[i + 1] = e
        end
    elseif prefix == "ASMSG_MPLUS_VAULT_END" and SS.vault.pending then
        local p = SS.vault.pending
        SS.vault.pending = nil
        for k, v in pairs(p) do SS.vault[k] = v end
        SS.vault.resetAt = GetTime() + (p.resetIn or 0)
        SS.vault.quick = (p.state == 1) and 1 or ((p.state == 2) and 2 or 0)
        SS.vault.loaded = true
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    elseif prefix == "ASMSG_MKEY_STATE" then
        local a = { strsplit("\t", msg) }
        SS.mkey.level = tonumber(a[1]) or 0
        SS.mkey.best = tonumber(a[2]) or 0
        SS.mkey.prevBest = tonumber(a[3]) or 0
        SS.mkey.chest = (tonumber(a[4]) or 0) == 1
        SS.mkey.runs = tonumber(a[5]) or 0
        SS.mkey.dungeon = a[6] or ""
        SS.mkey.loaded = true
        AP:Fire("SERVER_SYNC_UPDATED", prefix)
    end
end

local evFrame = CreateFrame("Frame")
evFrame:RegisterEvent("ADDON_LOADED")
evFrame:RegisterEvent("PLAYER_LOGIN")
evFrame:RegisterEvent("CHAT_MSG_ADDON")
evFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
evFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
evFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
evFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
evFrame:RegisterEvent("BAG_UPDATE")
evFrame:RegisterEvent("UI_ERROR_MESSAGE")
evFrame:RegisterEvent("PLAYER_LEVEL_UP")
evFrame:RegisterEvent("SKILL_LINES_CHANGED")
evFrame:RegisterEvent("LEARNED_SPELL_IN_TAB")
evFrame:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
evFrame:RegisterEvent("UNIT_SPELLCAST_STOP")
evFrame:RegisterEvent("UNIT_SPELLCAST_CHANNEL_STOP")
evFrame:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
    if event == "ADDON_LOADED" and a1 == "AttuneParser" then
        LoadRBCacheFromDB()
    elseif event == "PLAYER_LOGIN" then
        LoadRBCacheFromDB()
        if type(SS.tryHookValdris) == "function" then SS.tryHookValdris() end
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
            local p4 = a1:sub(1, 9)
            local p2 = a1:sub(1, 10)
            if p4 == "ASMSG_IB_" or p4 == "ASMSG_WH_" or p4 == "ASMSG_RB_"
               or p2 == "ASMSG_DSP_" or a1 == "ASMSG_WB_CD" or a1 == "ASMSG_WV2_WBOSS"
               or a1 == "ASMSG_WV2_WEEK" or a1 == "ASMSG_WV2_INFO_END"
               or a1:sub(1, 17) == "ASMSG_MPLUS_VAULT" or a1 == "ASMSG_MPLUS_M_VAULT"
               or a1 == "ASMSG_MKEY_STATE" then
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
function AP:RequestWhereItemsSync()
    return SendAddonWhisp("ACMSG_WH_SYNC", "")
end

function AP:RequestWorldBossCD(force)
    local now = GetTime()
    local wt = rawget(_G, "WaveTrial")
    if wt and wt.enabled and type(wt.RequestBosses) == "function" then
        local needWv = force or not (wt.D and wt.D.bosses and wt.D.bosses.list and #wt.D.bosses.list > 0)
        if needWv and (now - (SS.wb.wvReqAt or 0)) >= 4 then
            SS.wb.wvReqAt = now
            pcall(wt.RequestBosses)
        end
    end
    if not force and (now - (SS.wb.lastReq or 0)) < 2 then return false end
    SS.wb.lastReq = now
    return SendSrv("ACMSG_WB_CD")
end

function AP:OpenItemBank()
    return SendAddonWhisp("ACMSG_IB_OPEN", "")
end

function AP:TakeItemBankItem(guid)
    guid = tonumber(guid)
    if not guid then return false end
    return SendAddonWhisp("ACMSG_IB_TAKE", tostring(guid))
end

function AP:SplitItemBankItem(guid)
    guid = tonumber(guid)
    if not guid then return false end
    return SendAddonWhisp("ACMSG_IB_SPLIT", tostring(guid))
end

function AP:PutAllToItemBank(tabMode)
    return SendAddonWhisp("ACMSG_IB_PUTALL", tostring(tonumber(tabMode) or 1))
end

function AP:OpenResourceBank()
    return SendSrv("ACMSG_RB_OPEN", "")
end

function AP:DepositAllResources(catId)
    local arg = (catId and tonumber(catId) and tonumber(catId) > 0) and tostring(tonumber(catId)) or ""
    return SendSrv("ACMSG_RB_DEPOSIT_ALL", arg)
end

function AP:ToggleDisperseAlert()
    local d = AP:GetDisperseSummary()
    local newVal = not d.alertOn
    local pd = rawget(_G, "PRIME_Disperse")
    if pd then pd.alertOn = newVal end
    SS.dsp.alertOn = newVal
    return SendSrv("ACMSG_DSP_PREF", newVal and "1" or "0")
end

function AP:RequestMPlusVault()
    return SendSrv("ACMSG_MPLUS_VAULT", "")
end

function AP:GetMPlusVaultSummary()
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
    if type(pd) == "table" and pd.alertOn ~= nil then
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
    if entry >= 910060 and entry <= 910099 then return entry - 910059 end
    if entry >= 90060 and entry <= 90099 then return entry - 90059 end
    if entry >= 911000 and entry <= 911039 then return entry - 910999 end
    if entry >= 170100 and entry <= 170139 then return entry - 170099 end
    if entry >= 900060 and entry <= 900099 then return entry - 900059 end
    return nil
end

local function GetWorldBossBuiltinName(entry)
    local idx = GetWorldBossIndex(entry)
    return idx and WB_NAMES_40[idx] or nil
end

do
    local function ProbeWorldBossTooltipName(entry)
        if not entry or entry <= 0 then return nil end
        if type(InCombatLockdown) == "function" and InCombatLockdown() then return nil end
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
            if not entry then return end
            local idx = (recMeta and recMeta.idx) or SS.wb.idx[entry] or GetWorldBossIndex(entry)
            local existing = (idx and byIdx[idx]) or seen[entry]
            local readyUnix = SS.wb.cd[entry] or (recMeta and recMeta.readyUnix) or 0
            local rem = 0
            if recMeta and recMeta.readyAt and recMeta.readyAt > nowLoc then
                rem = recMeta.readyAt - nowLoc
            elseif nowOffset > 0 and readyUnix > nowOffset then
                rem = readyUnix - nowOffset
            elseif recMeta and recMeta.remSec and recMeta.remSec > 0 then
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
                if rem > existing.remSec then
                    existing.remSec = math_floor(rem)
                    existing.ready = (rem <= 0)
                    existing.remText = (rem > 0) and FormatDuration(rem) or "Готов"
                end
                if iconHint and iconHint ~= "" and iconHint ~= "0" then existing.icon = iconHint end
                if descTxt and descTxt ~= "" then existing.desc = descTxt end
                if recMeta and recMeta.name and recMeta.name ~= "" then existing.name = recMeta.name end
                seen[entry] = existing
                return
            end

            local row = {
                entry = entry,
                idx = idx,
                name = ResolveWorldBossName(entry),
                icon = iconHint,
                portrait = AP:GetWorldBossPortrait(entry, iconHint),
                desc = descTxt,
                ready = (rem <= 0),
                remSec = math_floor(rem),
                remText = (rem > 0) and FormatDuration(rem) or "Готов",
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
                    if type(row) == "table" and row[1] then
                        local entry = row[1] - 80040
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
function AP:SetAutoAbsorbGroupBit(bitVal, on)
    local cur = (AP.autoSwap and AP.autoSwap.groupMask) or 3
    local nxt = ToggleBitVal(cur, bitVal, 32, on)
    AP.autoSwap.groupMask = nxt
    SendSrv("ACMSG_AAMASK_SET", tostring(nxt))
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return nxt
end

function AP:SetAutoAbsorbQualBit(bitVal, on)
    local cur = (AP.autoSwap and AP.autoSwap.qualMask) or 60
    local nxt = ToggleBitVal(cur, bitVal, 64, on)
    AP.autoSwap.qualMask = nxt
    SendSrv("ACMSG_AAQUAL_SET", tostring(nxt))
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return nxt
end

function AP:SetAutoSellQualBit(bitVal, on)
    if not (AP.autoSwap and AP.autoSwap.unlocked) then return nil end
    local cur = AP.autoSwap.sellMask or 0
    local nxt = ToggleBitVal(cur, bitVal, 64, on)
    AP.autoSwap.sellMask = nxt
    SendSrv("ACMSG_AS_QMASK_SET", tostring(nxt))
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return nxt
end

function AP:SetAutoSellSrcBit(bitVal, on)
    if not (AP.autoSwap and AP.autoSwap.unlocked) then return nil end
    local cur = AP.autoSwap.srcMask or 2
    local nxt = ToggleBitVal(cur, bitVal, 4, on)
    AP.autoSwap.srcMask = nxt
    SendSrv("ACMSG_AS_SRC_SET", tostring(nxt))
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return nxt
end

function AP:SetAutoSellConfirm(on)
    if not (AP.autoSwap and AP.autoSwap.unlocked) then return false end
    AP.autoSwap.confirm = on and true or false
    SendSrv("ACMSG_AS_CONFIRM_SET", AP.autoSwap.confirm and "1" or "0")
    AP:Fire("AUTOSWAP_UPDATED", "LOCAL")
    return true
end

function AP:PromptUnlockAutoSell()
    if StaticPopupDialogs and StaticPopup_Show then
        StaticPopupDialogs["ATTUNEPARSER_UNLOCK_AS"] = {
            text = "Разблокировать авто-продажу поглощенных за 30 Донат монет?\nДействует на весь аккаунт.",
            button1 = YES or "Да",
            button2 = NO or "Нет",
            timeout = 0,
            whileDead = 1,
            hideOnEscape = 1,
            OnAccept = function()
                SendSrv("ACMSG_AS_UNLOCK", "1")
            end,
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
    local origReqSync = AP.RequestServerSync
    if type(origReqSync) == "function" then
        function AP:RequestServerSync(force)
            origReqSync(self, force)
            AP:RequestWhereItemsSync()
            AP:RequestWorldBossCD()
            local pc = rawget(_G, "ParagonCore")
            local sd = rawget(_G, "serverData")
            if type(pc) == "table" and type(pc.RequestData) == "function"
               and (force or not (type(sd) == "table" and (tonumber(sd.level) or 0) > 0)) then
                pcall(pc.RequestData, force)
            end
        end
    end

    local origStock = AP.GetForgeMaterialStock
    if type(origStock) == "function" then
        function AP:GetForgeMaterialStock()
            local st = origStock(self)
            local rb, rbUsed, rbMax = AP:GetResourceBankCounts()
            local ids = AP.FORGE_ITEM_IDS or {}
            local r1 = (st.rate1 and st.rate1 > 0) and st.rate1 or 3
            local r2 = (st.rate2 and st.rate2 > 0) and st.rate2 or 3
            local fee = st.bagumFeeCopper or 1000000

            local rbEp = rb[ids.dustEpic or 70017] or 0
            local rbLg = rb[ids.dustLeg or 70018] or 0
            local rbTi = rb[ids.dustTit or 70019] or 0
            local rbFr = rb[ids.frostEmblem or 49426] or 0
            local rbTr = rb[ids.triumphEmblem or 47241] or 0
            local rbTok = rb[ids.masteryToken or 70000] or 0

            st.rbDustEpic = rbEp
            st.rbDustLeg = rbLg
            st.rbDustTit = rbTi
            st.rbPartEpic = rb[70021] or 0
            st.rbPartLeg = rb[70022] or 0
            st.rbPartTit = rb[70023] or 0
            st.rbUsed = rbUsed or 0
            st.rbMax = rbMax or 0
            st.rbActive = (next(rb) ~= nil) or (rbMax > 0)

            st.dustEpic = (st.dustEpic or 0) + rbEp
            st.dustLeg = (st.dustLeg or 0) + rbLg
            st.dustTit = (st.dustTit or 0) + rbTi
            st.totalTitanInstant = (st.totalTitanInstant or 0) + rbTi

            st.epicToLeg = math_floor(st.dustEpic / r1)
            st.epicRem = st.dustEpic % r1
            st.legAfterCraft = st.dustLeg + st.epicToLeg
            st.legToTit = math_floor(st.legAfterCraft / r2)
            st.legDirectToTit = math_floor(st.dustLeg / r2)
            st.legRem = st.legAfterCraft % r2
            st.craftableTit = st.legToTit
            st.totalTitPotential = st.dustTit + (st.titanBoxes or 0) + st.legToTit
            st.bagumTitCostCopper = (st.epicToLeg + st.legToTit) * fee

            st.frostEmblem = (st.frostEmblem or 0) + rbFr
            st.triumphEmblem = (st.triumphEmblem or 0) + rbTr
            st.masteryToken = (st.masteryToken or 0) + rbTok
            st.triToFrost = math_floor(st.triumphEmblem / 2)
            st.frostFromLowerEmblems = st.triToFrost
                + math_floor(((rb[45624] or 0) + ((type(GetItemCount) == "function" and tonumber(GetItemCount(45624, true))) or 0)) / 3)
                + math_floor(((rb[40753] or 0) + ((type(GetItemCount) == "function" and tonumber(GetItemCount(40753, true))) or 0)) / 3)
                + math_floor(((rb[40752] or 0) + ((type(GetItemCount) == "function" and tonumber(GetItemCount(40752, true))) or 0)) / 3)
            st.totalFrostPotential = st.frostEmblem + st.frostFromLowerEmblems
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
                    if AP.forgeEquip[slot] == nil then
                        local wt = (wornTbl and wornTbl[slot]) or (pib and pib.worn and pib.worn[slot - 1])
                        if type(wt) == "number" and wt >= 0 then
                            AP.forgeEquip[slot] = wt
                        end
                    end
                end
            end

            local out = origOwned(self, zoneIdFilter, includeNeedsForge)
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

            local topFilter = (zoneIdFilter and AP.Data and AP.Data.TopMap and AP.Data.TopMap[zoneIdFilter]) or zoneIdFilter
            local zonePool = nil
            if topFilter then
                zonePool = {}
                local zStatic = AP.Data and AP.Data.ZoneItems and AP.Data.ZoneItems[topFilter]
                if zStatic then
                    for _, ze in ipairs(zStatic) do zonePool[ze] = true end
                end
                local zSrv = AP.serverZoneItems and AP.serverZoneItems[topFilter]
                if zSrv then
                    for ze in pairs(zSrv) do zonePool[ze] = true end
                end
            end
            local function TryPush(whereLabel, eid, link, pTier, guid, cntVal, dspVal)
                if not eid or eid <= 0 then return end
                if not AP:CanHeroAbsorb(eid, link) then return end
                local info = AP:GetItemInfo(eid, link)
                if not info or info.isCompleted then return end
                pTier = tonumber(pTier) or 0
                local doneTier = (info.doneTier ~= nil) and info.doneTier or -1
                if (not includeNeedsForge) and pTier <= doneTier then return end
                if zoneIdFilter and info.primaryZone ~= topFilter and info.primaryZone ~= zoneIdFilter and not (zonePool and zonePool[eid]) then return end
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
                info.gainNowStats = canNow and math_floor((info.coreStatsSum or 0) * (info.gainNowPct / 100) + 0.5) or 0
                out[#out + 1] = info
            end

            -- 1) Live PRIME_ItemBank / SS.ib merged with ASMSG_WH_IBG until full IB snapshot loads
            local ibItems = (SS._ibGetItems and SS._ibGetItems()) or SS.ib.items or {}
            for _, it in ipairs(ibItems) do
                if type(it) == "table" and it.entry then
                    local fTier = it.forge or (AP.forgeByEntry and AP.forgeByEntry[it.entry]) or 0
                    TryPush("itembank", it.entry, it.link, fTier, it.guid, 1, it.dsp)
                end
            end

            -- 2) Fallback bank items from WhereItems if WoW Bank hasn't been opened yet
            if not hasBank then
                local pwh = rawget(_G, "PRIME_WhereItems")
                local bk = (type(pwh) == "table" and type(pwh.bk) == "table" and next(pwh.bk) ~= nil) and pwh.bk or SS.wh.bk
                for eid, cnt in pairs(bk) do
                    if (cnt or 0) > 0 then
                        local fTier = (AP.forgeByEntry and AP.forgeByEntry[eid]) or 0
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
            elseif norm == "ibauto" or norm == "ibauto on" or norm == "ibauto off" then
                local want
                if norm == "ibauto on" then want = true
                elseif norm == "ibauto off" then want = false
                else want = not (AP:GetSetting("ibAutoEquip") == true) end
                AP:SetItemBankAutoEquip(want)
                local sum = AP:GetItemBankEquipSummary(true)
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage(string.format(
                        "|cff38bdf8[AttuneParser]|r Автонадевание из Банка вещей: %s | В банке: %d шт., подходящих сейчас: %d",
                        want and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r",
                        sum.itemCount or 0, sum.eligibleCount or 0
                    ))
                end
                return
            elseif norm == "ibequip" then
                local ok, reason, cand = AP:RunItemBankAutoEquip(true)
                if DEFAULT_CHAT_FRAME then
                    if ok and type(cand) == "table" then
                        DEFAULT_CHAT_FRAME:AddMessage(string.format(
                            "|cff38bdf8[AttuneParser]|r Надет предмет из Банка вещей: %s (ilvl %d)",
                            cand.link or cand.name or ("#" .. tostring(cand.entry)), cand.ilvl or 0
                        ))
                    else
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Автонадевание: " .. tostring(reason or "нет подходящих"))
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
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage(string.format(
                        "|cff38bdf8[AttuneParser]|r Автосклад в Банк вещей: %s | Режим: %s | Готово к переносу: %d",
                        want and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r",
                        tostring(psum.modeLabel or "?"),
                        psum.eligibleCount or 0
                    ))
                end
                return
            elseif norm == "ibputmode" then
                local nm, lbl = AP:CycleItemBankPutMode()
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Режим автосклада в Банк вещей: " .. tostring(lbl or nm))
                end
                return
            elseif norm == "ibput" then
                local ok, reason, cand = AP:RunItemBankAutoPut(true)
                if DEFAULT_CHAT_FRAME then
                    if ok and type(cand) == "table" then
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Положено в Банк вещей: " .. tostring(cand.link or cand.name or cand.eid))
                    else
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Автосклад: " .. tostring(reason or "нет подходящих"))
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
                    AP:StartItemBankSplit(true)
                    return
                elseif type(AP.GetItemBankSplitPlan) == "function" then
                    local sp = AP:GetItemBankSplitPlan(true)
                    if DEFAULT_CHAT_FRAME then
                        if not sp.available then
                            DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Расщепление дублей недоступно: " .. tostring(sp.reason or "?"))
                        elseif (sp.totalCount or 0) == 0 then
                            DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[AttuneParser]|r В Банке вещей нет лишних поглощенных вещей для расщепления (оставлено под ковку: %d).", sp.keptForge or 0))
                        else
                            DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[AttuneParser]|r К расщеплению в Банке вещей: %d шт. (%d групп, пакетно=%s; под ковку оставлено: %d). Запуск: /ap ibsplit go | стоп: /ap ibsplit stop",
                                sp.totalCount or 0, sp.groupCount or 0, sp.dspBatch and "да" or "нет", sp.keptForge or 0))
                        end
                    end
                    return
                end
            elseif norm == "valdris" or norm == "forge" or norm:sub(1, 8) == "valdris " or norm:sub(1, 6) == "forge " then
                local subCmd = (norm == "valdris" or norm == "forge") and ""
                    or (norm:match("^valdris%s+(.*)$") or norm:match("^forge%s+(.*)$") or "")
                if subCmd == "stop" and type(AP.StopValdrisAutoUpgrade) == "function" then
                    AP:StopValdrisAutoUpgrade("user")
                    return
                elseif subCmd == "go" and type(AP.StartValdrisAutoUpgrade) == "function" then
                    local ok, reason = AP:StartValdrisAutoUpgrade()
                    if not ok and DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Авто-улучшение ковки: " .. tostring(reason or "недоступно"))
                    end
                    return
                elseif subCmd == "auto" and type(AP.SetValdrisAutoOpen) == "function" then
                    local nv = AP:SetValdrisAutoOpen(not (AP:GetSetting("valdrisAutoOpen") == true))
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Авто-старт при открытии окна улучшения: " .. (nv and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                    end
                    return
                elseif subCmd == "eq" and type(AP.SetValdrisIncludeEquipped) == "function" then
                    local nv = AP:SetValdrisIncludeEquipped(not (AP:GetSetting("valdrisIncludeEquipped") == true))
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Снимать надетые для автоулучшения: " .. (nv and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                    end
                    return
                elseif subCmd == "bank" and type(AP.SetValdrisIncludeBank) == "function" then
                    local nv = AP:SetValdrisIncludeBank(not (AP:GetSetting("valdrisIncludeBank") ~= false))
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Брать из Банка вещей для автоулучшения: " .. (nv and "|cff40ff40ВКЛ|r" or "|cffff6060ВЫКЛ|r"))
                    end
                    return
                elseif subCmd:sub(1, 3) == "max" and type(AP.SetValdrisMaxTier) == "function" then
                    local tNum = tonumber(subCmd:match("(%d+)"))
                    if tNum and tNum >= 1 and tNum <= 3 then
                        local nt = AP:SetValdrisMaxTier(tNum)
                        if DEFAULT_CHAT_FRAME then
                            DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Макс. ступень улучшения: " .. tostring(nt))
                        end
                    end
                    return
                elseif (subCmd == "sort" or subCmd:sub(1, 5) == "sort ") and type(AP.SetValdrisSort) == "function" then
                    local arg = subCmd:match("^sort%s+(.+)$")
                    local nm = arg and AP:SetValdrisSort(arg) or AP:CycleValdrisSort(1)
                    if DEFAULT_CHAT_FRAME then
                        local def = type(AP.GetValdrisSortInfo) == "function" and AP:GetValdrisSortInfo(nm) or nil
                        DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Сортировка ковки: |cff40ff40" .. tostring(def and def.menuLabel or nm) .. "|r")
                    end
                    return
                elseif subCmd == "" and type(AP.GetValdrisUpgradeSummary) == "function" then
                    local vs = AP:GetValdrisUpgradeSummary(true)
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage(string.format(
                            "|cff38bdf8[AttuneParser]|r Авто-улучшение ковки: окно=%s | готово=%d | цель<=%d | сорт=%s | авто=%s | Банк вещей=%s | надетые=%s | /ap forge go | stop | bank | eq | sort",
                            vs.windowOpen and "|cff40ff40откр.|r" or "|cffff6060закр.|r",
                            vs.eligibleCount or 0, vs.maxTier or 3, tostring(vs.sortMode or "default"), vs.autoOpen and "ВКЛ" or "ВЫКЛ", vs.includeBank and "ВКЛ" or "ВЫКЛ", vs.includeEquipped and "ВКЛ" or "ВЫКЛ"
                        ))
                    end
                    return
                end
            end
            return origSlash(msg)
        end
    end
end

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
    local recentEquipTier = {}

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
        local txt = fs.GetText and fs:GetText()
        if txt and ((txt:find(" со стороны ", 1, true) and txt:find("^Требуется")) or txt:find("^Requires .+ %- ")) then
            return false
        end
        local r, g, b = fs:GetTextColor()
        return r and r > 0.8 and (g or 1) < 0.3 and (b or 1) < 0.3
    end

    local function CanPlayerEquipTip(eid, link, bag, slot)
        if not link and not bag then return true end
        if eid and canEquipCache[eid] ~= nil then
            return canEquipCache[eid]
        end
        local t = EnsureScanTip()
        if not t then return true end
        t:SetOwner(UIParent, "ANCHOR_NONE")
        if t.ClearLines then t:ClearLines() end
        local ok = false
        if bag and slot and type(t.SetBagItem) == "function" then
            ok = pcall(t.SetBagItem, t, bag, slot)
        end
        if (not ok or ((t.NumLines and t:NumLines()) or 0) == 0) and link and type(t.SetHyperlink) == "function" then
            if t.ClearLines then t:ClearLines() end
            ok = pcall(t.SetHyperlink, t, link)
        end
        if not ok then
            if t.Hide then t:Hide() end
            return true
        end
        local n = (t.NumLines and t:NumLines()) or 0
        if n < 2 then
            if t.Hide then t:Hide() end
            return true
        end
        local res = true
        for i = 2, n do
            if IsTipLineRed(rawget(_G, "AP_IBAutoScanTipTextLeft" .. i))
               or IsTipLineRed(rawget(_G, "AP_IBAutoScanTipTextRight" .. i)) then
                res = false
                break
            end
        end
        if eid then canEquipCache[eid] = res end
        if t.Hide then t:Hide() end
        return res
    end

    local function IsItemBoE(link, bag, slot, eid)
        if not link and not bag then return false end
        -- Verified BoP / non-BoE base template never becomes BoE in bags: skip SetBagItem scan
        if eid and boeCache[eid] == false then
            return false
        end
        local t = EnsureScanTip()
        if not t then return false end
        if bag and slot and type(t.SetBagItem) == "function" then
            t:SetOwner(UIParent, "ANCHOR_NONE")
            if t.ClearLines then t:ClearLines() end
            local ok = pcall(t.SetBagItem, t, bag, slot)
            if ok then
                local isB, n, isBoP = ScanBindFromTip(t)
                if n >= 2 then
                    if eid and isBoP then boeCache[eid] = false end
                    if t.Hide then t:Hide() end
                    return isB
                end
            end
        end
        if eid and boeCache[eid] ~= nil then
            return boeCache[eid]
        end
        if type(t.SetHyperlink) ~= "function" or not link then return false end
        t:SetOwner(UIParent, "ANCHOR_NONE")
        if t.ClearLines then t:ClearLines() end
        local ok = pcall(t.SetHyperlink, t, link)
        if not ok then return false end
        local isB, n = ScanBindFromTip(t)
        if t.Hide then t:Hide() end
        if eid and n >= 2 then boeCache[eid] = isB end
        return isB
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
        local pib = rawget(_G, "PRIME_ItemBank")
        if type(pib) == "table" and type(pib.items) == "table" and #pib.items > 0 then
            return pib.items, true
        end
        if SS.ib.fullLoaded then
            return SS.ib.items, true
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
                        }
                    end
                end
            end
            return merged, true
        end
        return SS.ib.items or {}, false
    end
    SS._ibGetItems = GetIBItems

    local function IsEquippedSlotReplaceable(curLink, slotId)
        if not curLink then return true end
        local eid = AP.ExtractItemId and AP.ExtractItemId(curLink)
        if not eid then return false end
        local curSfx = AP.ExtractSuffix and AP.ExtractSuffix(curLink) or 0
        local pib = rawget(_G, "PRIME_ItemBank")
        local curForge = (AP.forgeEquip and AP.forgeEquip[slotId])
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

    local function GetIBCandidateMeta(it, now, plvl, qualMask, boeAllowed, usedKeys, seenWarm)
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
        if type(AP.IsItemBlacklisted) == "function" and AP:IsItemBlacklisted(eid, forge) then
            return nil, "blacklist"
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

        local key = eid .. ":" .. sfx
        if usedKeys[key] then return nil, "dup_equipped" end

        local name, fullLink, q, ilvl, minLevel, _, subType, _, equipLoc
        if type(GetItemInfo) == "function" then
            name, fullLink, q, ilvl, minLevel, _, subType, _, equipLoc = GetItemInfo(link)
            if not equipLoc or equipLoc == "" then
                name, fullLink, q, ilvl, minLevel, _, subType, _, equipLoc = GetItemInfo(eid)
            end
        end
        if not equipLoc or equipLoc == "" then
            if seenWarm.n < 5 then
                seenWarm.n = seenWarm.n + 1
                WarmItemCache("item:" .. eid)
            end
            return "warm"
        end
        if (minLevel or 0) > plvl then return nil, "level" end

        q = tonumber(q) or tonumber(it.q) or 0
        if not HasBit(qualMask, q) then return nil, "quality" end
        if it.flags == nil and not CanPlayerEquipTip(eid, fullLink or link, it.bag, it.slot) then
            return nil, "not_usable"
        end
        if not boeAllowed and IsItemBoE(fullLink or link, it.bag, it.slot, eid) then return nil, "boe" end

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
        if bagCand.q ~= ibCand.q then
            return orderWorst and (bagCand.q < ibCand.q) or (bagCand.q > ibCand.q)
        end
        if bagCand.ilvl ~= ibCand.ilvl then
            return orderWorst and (bagCand.ilvl < ibCand.ilvl) or (bagCand.ilvl > ibCand.ilvl)
        end
        if bagCand.forge ~= ibCand.forge then
            return orderWorst and (bagCand.forge < ibCand.forge) or (bagCand.forge > ibCand.forge)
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

    local function EvaluateIBPlan()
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
        for _, d in ipairs(IB_SLOT_DEFS) do
            local cur = (d.id and type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", d.id) or nil
            local rep = IsEquippedSlotReplaceable(cur, d.id)
            replaceableById[d.id] = rep
            if cur and not rep then
                local ceid = AP.ExtractItemId and AP.ExtractItemId(cur)
                if ceid then
                    local csfx = AP.ExtractSuffix and AP.ExtractSuffix(cur) or 0
                    usedKeys[ceid .. ":" .. csfx] = true
                end
            end
        end

        local cands = {}
        local seenWarm = { n = 0 }
        local needsWarm = false
        local stats = { qual = 0, boe = 0, absorbed = 0, blockedSlot = 0, busySlot = 0 }
        for _, it in ipairs(items) do
            local meta, skipWhy = GetIBCandidateMeta(it, now, plvl, qualMask, boeAllowed, usedKeys, seenWarm)
            if meta == "warm" then
                needsWarm = true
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

        local canDW = CanPlayerDW()
        local canTG = CanPlayerTG()
        local blockOH2H = mh2h and not (canTG and IsTGTwoHandSubType(mhSub))
        local firstCand, firstSlot = nil, nil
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
                       and PairedSlotSafe(d.inv, c.loc, replaceableById, canTG, false, c.subType) then
                        eligibleCands[c.guid] = true
                        if IsBetterCandidate(c, best, orderWorst) then
                            best = c
                        end
                    end
                end
                if best and not firstCand then
                    firstCand, firstSlot = best, d
                end
            elseif handOk then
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
        for g in pairs(blockedMaskCands) do
            if not eligibleCands[g] then stats.blockedSlot = stats.blockedSlot + 1 end
        end
        for g in pairs(busyCands) do
            if not eligibleCands[g] and not blockedMaskCands[g] then stats.busySlot = stats.busySlot + 1 end
        end
        return {
            loaded = loaded,
            itemCount = #items,
            eligibleCount = eligibleCount,
            needsWarm = needsWarm,
            cand = firstCand,
            slotDef = firstSlot,
            stats = stats,
            replaceableById = replaceableById,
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
        local now = GetTime()
        local plvl = (type(UnitLevel) == "function" and UnitLevel("player")) or 80
        local replaceableById = basePlan.replaceableById or {}
        local usedKeys = basePlan.usedKeys or {}
        local groupMask = basePlan.groupMask or 31
        local qualMask = basePlan.qualMask or 60
        local orderWorst = (basePlan.orderWorst == true)
        local boeAllowed = (basePlan.boeAllowed == true)
        local mh2h = (basePlan.mh2h == true)
        local canDW = (basePlan.canDW == true)
        local canTG = (basePlan.canTG == true)
        local blockOH2H = (basePlan.blockOH2H ~= nil) and basePlan.blockOH2H or (mh2h and not canTG)
        local cands = {}
        local seenWarm = { n = 0 }
        local needsWarm = false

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
                        local bagForge = (AP.forgeBag and AP.forgeBag[bag] and AP.forgeBag[bag][slot]) or 0
                        local key = eid and (eid .. ":" .. sfx) or nil
                        if eid and key and (ibEq.bagFailUntil[key] or 0) <= now then
                            local meta = GetIBCandidateMeta({
                                guid = -(bag * 100 + slot + 1),
                                entry = eid,
                                forge = bagForge,
                                suffix = sfx,
                                link = link,
                                bag = bag,
                                slot = slot,
                            }, now, plvl, qualMask, boeAllowed, usedKeys, seenWarm)
                            if meta == "warm" then
                                needsWarm = true
                            elseif type(meta) == "table" then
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

        local firstCand, firstSlot = nil, nil
        local eligibleCands = {}
        for _, d in ipairs(IB_SLOT_DEFS) do
            local combatAllowSlot = (not inCombat) or (not ibEq.bagAllCombatBlocked and (d.grp >= 4 or not ibEq.bagNonWeaponCombatBlocked))
            if combatAllowSlot and ((math_floor(groupMask / d.grp) % 2) == 1)
               and not (d.inv == "SecondaryHandSlot" and blockOH2H)
               and replaceableById[d.id] then
                local best = nil
                for _, c in ipairs(cands) do
                    local locOk = d.loc[c.loc] or (d.inv == "SecondaryHandSlot" and canTG and c.loc == "INVTYPE_2HWEAPON" and IsTGTwoHandSubType(c.subType))
                    if locOk
                       and not (d.inv == "SecondaryHandSlot" and c.loc == "INVTYPE_WEAPON" and not canDW)
                       and PairedSlotSafe(d.inv, c.loc, replaceableById, canTG, true, c.subType) then
                        eligibleCands[c.key] = true
                        if IsBetterCandidate(c, best, orderWorst) then
                            best = c
                        end
                    end
                end
                if best and not firstCand then
                    firstCand, firstSlot = best, d
                end
            end
        end
        local cnt = 0
        for _ in pairs(eligibleCands) do cnt = cnt + 1 end
        return {
            eligibleCount = cnt,
            needsWarm = needsWarm,
            cand = firstCand,
            slotDef = firstSlot,
        }
    end

    local function EquipCandidateFromBag(cand, slotDef, boeAllowed)
        if not cand or not slotDef or not slotDef.id then return false end
        if type(PickupContainerItem) ~= "function" or type(EquipCursorItem) ~= "function" then
            return false
        end
        if type(GetContainerItemLink) == "function" then
            local liveLk = GetContainerItemLink(cand.bag, cand.slot)
            if not liveLk or (AP.ExtractItemId and AP.ExtractItemId(liveLk) ~= cand.entry) then
                return false
            end
        end
        local now = GetTime()
        ibEq.lastSwapAt = now
        ibEq.lastTryAt = now
        ibEq.lastBagTryAt = now
        ibEq.lastBagSwapAt = now
        ibEq.lastBagSwapGrp = slotDef.grp
        ibEq.lastBagSwapKey = cand.key
        ibEq.lastBagSwapSlotId = slotDef.id
        ibEq.prevBagForgeEquip = (AP.forgeEquip and AP.forgeEquip[slotDef.id]) or nil
        ibEq.prevBagIBWorn = (SS.ib and SS.ib.worn and SS.ib.worn[slotDef.id]) or nil
        ibEq.lastEquipped = cand.name
        ibEq.countSession = (ibEq.countSession or 0) + 1
        recentEquipTier[slotDef.id] = { eid = cand.entry, forge = cand.forge or 0, untilAt = now + 2.5 }
        AP.forgeEquip = AP.forgeEquip or {}
        AP.forgeEquip[slotDef.id] = cand.forge or 0
        if SS.ib and SS.ib.worn then SS.ib.worn[slotDef.id] = cand.forge or 0 end
        if type(ClearCursor) == "function" then ClearCursor() end
        PickupContainerItem(cand.bag, cand.slot)
        if type(CursorHasItem) ~= "function" or CursorHasItem() then
            EquipCursorItem(slotDef.id)
        end
        if boeAllowed and _G.StaticPopupDialogs then
            for i = 1, (_G.STATICPOPUP_NUMDIALOGS or 4) do
                local d = _G["StaticPopup" .. i]
                if d and d:IsShown() and (d.which == "AUTOEQUIP_BIND" or d.which == "EQUIP_BIND") then
                    local okb = _G["StaticPopup" .. i .. "Button1"]
                    if okb and okb.Click then okb:Click() end
                end
            end
        end
        if type(ClearCursor) == "function" then ClearCursor() end
        return true
    end

    local function IsPlayerInCombat()
        return ((type(InCombatLockdown) == "function" and InCombatLockdown())
            or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))) and true or false
    end

    function AP:CanItemBankAutoEquipNow(ignoreAutoSetting)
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
        local vp = SS.valdris
        local ipf = rawget(_G, "ItemProgressFrame")
        local ipfOpen = type(ipf) == "table" and type(ipf.IsShown) == "function" and ipf:IsShown()
        if not ignoreAutoSetting and vp and (vp.running or vp.pendingBankTake or vp.pendingBankReturn or vp.pendingUnequip or vp.pendingRelocate or ipfOpen or GetTime() < (vp.pauseEquipUntil or 0)) then
            return false, "valdris"
        end
        if not ignoreAutoSetting and GetTime() < (ibEq.graceUntil or 0) then
            return false, "grace"
        end
        return true, "ok"
    end

    local ibDrv = CreateFrame("Frame")
    ibDrv:Hide()
    ibDrv._acc = 0

    function AP:ScheduleItemBankAutoEquip(delay)
        if not (AP:GetSetting("ibAutoEquip") == true) then
            ibEq.pending = false
            ibDrv:Hide()
            return false
        end
        local targetAt = GetTime() + (delay or 0.15)
        if not ibEq.pending or targetAt < (ibEq.scheduledAt or 0) or (ibEq.scheduledAt or 0) <= GetTime() then
            ibEq.scheduledAt = targetAt
        end
        ibEq.pending = true
        ibDrv:Show()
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
            local p = EvaluateIBPlan()
            eligible = p.eligibleCount or 0
            if fromBags then
                local inC = IsPlayerInCombat()
                local bp = ScanBagCandidatesPlan(p, inC, false)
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
                        ibDrv:Show()
                    else
                        -- Mid-combat with ibEquipInCombat=false: sleep until PLAYER_REGEN_ENABLED (zero CPU polling)
                        ibEq.combatWaitRegen = true
                        ibEq.pending = false
                        ibDrv:Hide()
                    end
                elseif reason == "casting" then
                    ibEq.pending = true
                    ibEq.scheduledAt = now + 0.30
                    ibDrv:Show()
                elseif reason == "dead" or reason == "cursor" or reason == "taxi" or reason == "grace" or reason == "valdris" then
                    ibEq.pending = true
                    if reason == "grace" then
                        ibEq.scheduledAt = (ibEq.graceUntil or now) + 0.20
                    elseif reason == "valdris" then
                        local vUntil = (SS.valdris and SS.valdris.pauseEquipUntil) or 0
                        ibEq.scheduledAt = (vUntil > now) and (vUntil + 0.20) or (now + 1.2)
                    else
                        ibEq.scheduledAt = now + 1.0
                    end
                    ibDrv:Show()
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
        end

        local inCombat = IsPlayerInCombat()
        local fromBags = (AP:GetSetting("ibEquipFromBags") ~= false)
        local plan = EvaluateIBPlan()
        local tryIB = plan.cand and (not inCombat or not ibEq.ibCombatBlocked)
        local bagPlan = fromBags and ScanBagCandidatesPlan(plan, inCombat, manual == true) or { eligibleCount = 0, needsWarm = false, cand = nil, slotDef = nil }

        -- Out of combat: compare Bag vs ItemBank fairly by selected order (worst/best); prefer Bag on tie (instant & frees bag slot)
        -- In combat: try IB first while allowed, fall back to bags when IB is combat-blocked or empty
        local pickBagFirst = false
        if bagPlan.cand then
            if not tryIB then
                pickBagFirst = true
            elseif not inCombat then
                pickBagFirst = IsBagPreferredOverIB(bagPlan.cand, plan.cand, plan.orderWorst)
            end
        end

        local function DoBagEquip()
            if not manual and (now - (ibEq.lastBagTryAt or 0)) < 0.10 then
                AP:ScheduleItemBankAutoEquip(0.12 - (now - (ibEq.lastBagTryAt or 0)))
                return false, "rate_limit"
            end
            local did = EquipCandidateFromBag(bagPlan.cand, bagPlan.slotDef, plan.boeAllowed)
            if did then
                ibEq.warmRetries = 0
                ibEq.lastError = nil
                if AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.12)
                end
                AP:Fire("SERVER_SYNC_UPDATED", "IB_AUTO_EQUIP")
                return true, "equipped_bag", bagPlan.cand
            end
            return nil
        end

        local function DoIBEquip()
            if not manual and (now - (ibEq.lastIBTryAt or ibEq.lastTryAt or 0)) < 0.20 then
                AP:ScheduleItemBankAutoEquip(0.22 - (now - (ibEq.lastIBTryAt or ibEq.lastTryAt or 0)))
                return false, "rate_limit"
            end
            local cand = plan.cand
            local sent = SendAddonWhisp("ACMSG_IB_EQUIP", tostring(cand.guid))
            if sent then
                ibEq.warmRetries = 0
                ibEq.inFlightGuid = cand.guid
                ibEq.inFlightAt = now
                ibEq.inFlightSlot = plan.slotDef and plan.slotDef.inv or nil
                ibEq.inFlightSlotId = plan.slotDef and plan.slotDef.id or nil
                ibEq.lastTryAt = now
                ibEq.lastIBTryAt = now
                ibEq.lastSwapAt = now
                ibEq.lastError = nil
                ibEq.lastEquipped = cand.name
                ibEq.countSession = (ibEq.countSession or 0) + 1
                if plan.slotDef and plan.slotDef.id then
                    local sid = plan.slotDef.id
                    ibEq.prevForgeEquip = (AP.forgeEquip and AP.forgeEquip[sid]) or nil
                    ibEq.prevIBWorn = (SS.ib and SS.ib.worn and SS.ib.worn[sid]) or nil
                    recentEquipTier[sid] = { eid = cand.entry, forge = cand.forge or 0, untilAt = now + 2.5 }
                    AP.forgeEquip = AP.forgeEquip or {}
                    AP.forgeEquip[sid] = cand.forge or 0
                    if SS.ib and SS.ib.worn then SS.ib.worn[sid] = cand.forge or 0 end
                else
                    ibEq.prevForgeEquip = nil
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
            if bagPlan.cand then
                local okB, rB, cB = DoBagEquip()
                if okB ~= nil then return okB, rB, cB end
            end
        end

        if (plan.needsWarm or bagPlan.needsWarm) and (ibEq.warmRetries or 0) < 3 and AP:GetSetting("ibAutoEquip") == true then
            ibEq.warmRetries = (ibEq.warmRetries or 0) + 1
            AP:ScheduleItemBankAutoEquip(0.8)
        elseif inCombat and AP:GetSetting("ibAutoEquip") == true and AP:GetSetting("ibEquipInCombat") == true
               and (not ibEq.ibCombatBlocked or (fromBags and not ibEq.bagAllCombatBlocked)) then
            -- Keep periodic light scan alive during combat so any attunement completion flips immediately
            AP:ScheduleItemBankAutoEquip(1.2)
        end

        if inCombat and ibEq.ibCombatBlocked and not bagPlan.cand then
            return false, (manual and "в бою Банк вещей отклонен сервером, подходящих в сумках нет" or "combat")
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

    SS._ibClearCaches = function()
        boeCache = {}
        canEquipCache = {}
    end
    SS._ibClearRecentTier = function(slotId, prevForge, prevWorn)
        if not slotId then return end
        recentEquipTier[slotId] = nil
        if AP.forgeEquip then AP.forgeEquip[slotId] = prevForge end
        if SS.ib and SS.ib.worn then SS.ib.worn[slotId] = prevWorn end
    end

    function AP:SetItemBankAutoEquip(on)
        local val = (on == true)
        AP:SetSetting("ibAutoEquip", val)
        if val then
            boeCache = {}
            canEquipCache = {}
            ibEq.warmRetries = 0
            ibEq.graceUntil = 0
            ibEq.combatWaitRegen = false
            ibEq.ibCombatBlocked = false
            ibEq.bagNonWeaponCombatBlocked = false
            ibEq.bagAllCombatBlocked = false
            ibEq.lastError = nil
            if not SS.wh.loaded and type(AP.RequestWhereItemsSync) == "function" then
                AP:RequestWhereItemsSync()
            end
            if type(AP.forgeEquip) ~= "table" or next(AP.forgeEquip) == nil then
                SendAddonWhisp("ACMSG_IB_WORN", "")
                if type(SendServerMessage) == "function" then
                    pcall(SendServerMessage, "ACMSG_FORGE_SYNC")
                end
            end
            AP:ScheduleItemBankAutoEquip(0.10)
        else
            ibEq.pending = false
            ibDrv:Hide()
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_AUTO_TOGGLE")
        return val
    end

    function AP:DebugItemBankAuto()
        if not DEFAULT_CHAT_FRAME then return end
        local sum = AP:GetItemBankEquipSummary(true)
        local plan = EvaluateIBPlan()
        local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
            or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
        local bp = ScanBagCandidatesPlan(plan, inC, true)
        local sp = (type(AP.GetItemBankSplitPlan) == "function") and AP:GetItemBankSplitPlan(true) or nil
        DEFAULT_CHAT_FRAME:AddMessage(string.format(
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
        DEFAULT_CHAT_FRAME:AddMessage("  Открытые/погл. слоты: " .. (#openSlots > 0 and table.concat(openSlots, ", ") or "нет"))
        DEFAULT_CHAT_FRAME:AddMessage("  Занятые (качаются/защищ.): " .. (#busySlots > 0 and table.concat(busySlots, ", ") or "нет"))
    end

    ibDrv:SetScript("OnUpdate", function(self, elapsed)
        self._acc = (self._acc or 0) + (elapsed or 0)
        if self._acc < 0.05 then return end
        self._acc = 0
        if not ibEq.pending then
            self:Hide()
            return
        end
        if GetTime() < (ibEq.scheduledAt or 0) then
            return
        end
        ibEq.pending = false
        local ok = AP:RunItemBankAutoEquip(false)
        if not ok and not ibEq.pending then
            self:Hide()
        end
    end)

    function SS.onIBUpdate()
        if AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.10)
        end
        if SS.valdris then
            if type(SS.valdrisRefreshPicker) == "function" then SS.valdrisRefreshPicker() end
            if type(SS.valdrisRefreshBar) == "function" then SS.valdrisRefreshBar() end
        end
    end

    function SS.onIBDel(guid)
        if guid and SS.wh and SS.wh.ibg then
            local delEid = SS.wh.ibg[guid]
            SS.wh.ibg[guid] = nil
            if delEid and SS.wh.ib and SS.wh.ib[delEid] then
                local rem = SS.wh.ib[delEid] - 1
                SS.wh.ib[delEid] = (rem > 0) and rem or nil
            end
        end
        if SS.valdris then
            if type(SS.valdrisRefreshPicker) == "function" then SS.valdrisRefreshPicker() end
            if type(SS.valdrisRefreshBar) == "function" then SS.valdrisRefreshBar() end
        end
        if guid and ibEq.inFlightGuid == guid then
            ibEq.inFlightGuid = nil
            ibEq.inFlightAt = 0
            ibEq.lastError = nil
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.06)
            end
        end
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
                    local lowR = (type(text) == "string") and (AP.Norm and AP.Norm(text) or text:lower()) or ""
                    local isThrR = (lowR ~= "") and (lowR:find("част", 1, true) or lowR:find("подожд", 1, true) or lowR:find("throttl", 1, true) or lowR:find("busy", 1, true))
                    if isThrR and (pr.retries or 0) < 2 then
                        SS.valdris.activeBankReturn = { entry = pr.entry, sfx = pr.sfx or 0, bag = pr.bag, slot = pr.slot, link = pr.link, retries = (pr.retries or 0) + 1 }
                        SS.valdris.lastIbSendAt = now
                        if SS.valdris.running and type(AP.ScheduleValdrisStep) == "function" then
                            AP:ScheduleValdrisStep(0.22)
                        end
                        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
                        return
                    end
                    SS.valdris.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cffff8040[Прогрессия]|r Не удалось вернуть в Банк вещей: " .. tostring(text or code))
                    end
                end
                if type(SS.valdrisRefreshBar) == "function" then SS.valdrisRefreshBar() end
                if SS.valdris.running and type(AP.ScheduleValdrisStep) == "function" then
                    AP:ScheduleValdrisStep(0.01)
                end
                AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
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
            if type(SS.onIBManualTake) == "function" then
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
                    local lowT = (type(text) == "string") and (AP.Norm and AP.Norm(text) or text:lower()) or ""
                    local isThrT = (lowT ~= "") and (lowT:find("част", 1, true) or lowT:find("подожд", 1, true) or lowT:find("throttl", 1, true) or lowT:find("busy", 1, true))
                    if isThrT and (bt.retries or 0) < 2 then
                        SS.valdris.lastIbSendAt = now
                        if SS.valdris.running and type(AP.ScheduleValdrisStep) == "function" then
                            AP:ScheduleValdrisStep(0.22)
                        end
                        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
                        return
                    end
                    if bt.guid and SS.valdris.skip then
                        SS.valdris.skip["ib:" .. bt.guid .. ":" .. (tonumber(bt.forge) or 0)] = code
                    end
                    SS.valdris.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cffff8040[Прогрессия]|r Не удалось забрать из Банка вещей: " .. tostring(text or code))
                    end
                    if type(SS.valdrisRefreshBar) == "function" then SS.valdrisRefreshBar() end
                    if SS.valdris.running and type(AP.ScheduleValdrisStep) == "function" then
                        AP:ScheduleValdrisStep(0.01)
                    end
                    AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
                    return
                end
            end
            local putAt = (SS.ibPut and SS.ibPut.inFlightKey and (SS.ibPut.inFlightAt or 0)) or 0
            local splitAt = (SS.ibSplit and SS.ibSplit.inFlightKind and (SS.ibSplit.inFlightAt or 0)) or 0
            local eqAt = (ibEq.inFlightGuid and (ibEq.inFlightAt or 0)) or 0
            if splitAt > putAt and splitAt > eqAt and type(SS.onIBSplitRes) == "function" then
                SS.onIBSplitRes(code, text)
                return
            end
            if putAt > eqAt and type(SS.onIBPutRes) == "function" then
                SS.onIBPutRes(code, text)
                return
            end
            if ibEq.inFlightSlotId and type(SS._ibClearRecentTier) == "function" then
                SS._ibClearRecentTier(ibEq.inFlightSlotId, ibEq.prevForgeEquip, ibEq.prevIBWorn)
            end
            ibEq.inFlightSlotId = nil
            local inCombat = (type(InCombatLockdown) == "function" and InCombatLockdown())
                or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
            if inCombat and ibEq.inFlightGuid then
                ibEq.ibCombatBlocked = true
                ibEq.inFlightGuid = nil
                if DEFAULT_CHAT_FRAME and not ibEq.combatNotified then
                    ibEq.combatNotified = true
                    DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[AttuneParser]|r Банк вещей в бою отклонен (" .. tostring(text or code) .. ") - пробую надевать из сумок / до конца боя.")
                end
            elseif ibEq.inFlightGuid then
                local lowEq = (type(text) == "string") and (AP.Norm and AP.Norm(text) or text:lower()) or ""
                local isThrEq = (lowEq ~= "") and (lowEq:find("част", 1, true) or lowEq:find("подожд", 1, true) or lowEq:find("throttl", 1, true) or lowEq:find("busy", 1, true))
                if not isThrEq then
                    ibEq.failUntil[ibEq.inFlightGuid] = now + 30
                end
                ibEq.inFlightGuid = nil
            end
            ibEq.lastError = (text and text ~= "") and text or ("Код " .. tostring(code))
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.25)
            end
        else
            local isEqAck = (text == "equip" or text == "" or text == nil)
            if text == "" or text == nil then
                local putAt = (SS.ibPut and SS.ibPut.inFlightKey and (SS.ibPut.inFlightAt or 0)) or 0
                local splitAt = (SS.ibSplit and SS.ibSplit.inFlightKind and (SS.ibSplit.inFlightAt or 0)) or 0
                local eqAt = (ibEq.inFlightGuid and (ibEq.inFlightAt or 0)) or 0
                if splitAt > putAt and splitAt > eqAt and type(SS.onIBSplitRes) == "function" then
                    SS.onIBSplitRes(code, text)
                    return
                elseif putAt > eqAt and type(SS.onIBPutRes) == "function" then
                    SS.onIBPutRes(code, text)
                    return
                end
            end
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
                AP:ScheduleItemBankAutoPut(0.45)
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
            if type(SS._ibClearCaches) == "function" then
                SS._ibClearCaches()
            end
            if event ~= "SKILL_LINES_CHANGED" and type(AP.InvalidateCaches) == "function" then
                AP:InvalidateCaches(false)
            end
            ibEq.bagNonWeaponCombatBlocked = false
            ibEq.bagAllCombatBlocked = false
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.25)
            end
        elseif event == "PLAYER_EQUIPMENT_CHANGED" then
            local now = GetTime()
            local vp = SS.valdris
            local vpBusy = vp and (vp.running or vp.pendingUnequip or vp.pendingRelocate or now < ((vp.pauseEquipUntil or 0) + 1.5))
            if (now - (ibEq.lastSwapAt or 0)) < 2.5 then
                ibEq.inFlightGuid = nil
                if AP:GetSetting("ibAutoEquip") == true then
                    AP:ScheduleItemBankAutoEquip(0.08)
                end
            elseif vpBusy then
                -- Valdris unequip/restore swap: do not trigger 15s manual-swap grace lockout
            else
                -- If the changed slot now holds an UNABSORBED item (e.g. stock AutoSwap after combat or player equipping a leveling item),
                -- do not freeze auto-equip for the other 16 slots for 15 seconds; only grace-pause when empty or absorbed gear was equipped.
                local slotId = tonumber(a1)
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
        elseif event == "UI_ERROR_MESSAGE" then
            local now = GetTime()
            if (now - (ibEq.lastBagSwapAt or 0)) < 0.4 then
                if ibEq.lastBagSwapSlotId and type(SS._ibClearRecentTier) == "function" then
                    SS._ibClearRecentTier(ibEq.lastBagSwapSlotId, ibEq.prevBagForgeEquip, ibEq.prevBagIBWorn)
                    ibEq.lastBagSwapSlotId = nil
                end
                local msg = tostring(a1 or "")
                local msgLow = (AP.Norm and AP.Norm(msg)) or msg:lower()
                local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
                    or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
                if inC and (msgLow:find("бою", 1, true) or msgLow:find("боя", 1, true) or msgLow:find("combat", 1, true)) then
                    if (ibEq.lastBagSwapGrp or 0) < 4 then
                        ibEq.bagNonWeaponCombatBlocked = true
                    else
                        ibEq.bagAllCombatBlocked = true
                    end
                    if DEFAULT_CHAT_FRAME and not ibEq.combatNotified then
                        ibEq.combatNotified = true
                        DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[AttuneParser]|r Клиент/сервер не дал сменить этот слот из сумки в бою (" .. msg .. ").")
                    end
                elseif ibEq.lastBagSwapKey then
                    ibEq.bagFailUntil[ibEq.lastBagSwapKey] = now + 15
                end
                if type(ClearCursor) == "function" then ClearCursor() end
            end
        elseif event == "BAG_UPDATE" then
            if AP:GetSetting("ibAutoEquip") == true then
                AP:ScheduleItemBankAutoEquip(0.15)
            end
            if type(SS.onIBBagUpdate) == "function" then
                SS.onIBBagUpdate()
            end
            if type(SS.onValdrisBagUpdate) == "function" then
                SS.onValdrisBagUpdate()
            end
        elseif event == "PLAYER_ENTERING_WORLD" then
            if type(SS.tryHookValdris) == "function" then SS.tryHookValdris() end
            if not SS.wh.loaded and type(AP.RequestWhereItemsSync) == "function" then
                AP:RequestWhereItemsSync()
            end
            if AP:GetSetting("ibAutoEquip") == true then
                if type(AP.forgeEquip) ~= "table" or next(AP.forgeEquip) == nil then
                    SendAddonWhisp("ACMSG_IB_WORN", "")
                end
                AP:ScheduleItemBankAutoEquip(1.0)
            end
            if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
                AP:ScheduleItemBankAutoPut(1.8)
            end
        end
    end

    AP:RegisterCallback("ATTUNE_UPDATED", function()
        if AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.12)
        end
        if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
            AP:ScheduleItemBankAutoPut(0.85)
        end
    end)
    AP:RegisterCallback("AUTOSWAP_UPDATED", function()
        if AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.25)
        end
    end)
    AP:RegisterCallback("FORGE_UPDATED", function()
        if AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.25)
        end
        if AP:GetSetting("ibAutoPut") == true and type(AP.ScheduleItemBankAutoPut) == "function" then
            AP:ScheduleItemBankAutoPut(0.85)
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
        all_except_upgrade = "Всё (кр.ковки)",
    }
    local PUT_MODE_LONG = {
        unabsorbed = "Только непоглощенные вещи (поглощенные под вендор/ковку и чужие остаются в сумках)",
        unabsorbed_other = "Непоглощенные + чужое оружие/броня (уже поглощенные для ковки и вендора остаются)",
        all_except_upgrade = "Вся экипировка, кроме готовой к апгрейду ковки (< тира 3), серого/белого и комплектов",
    }

    local function IsFrameShown(name)
        local f = rawget(_G, name)
        return (type(f) == "table" and type(f.IsShown) == "function" and f:IsShown()) and true or false
    end

    local function IsBlockedPutWindowOpen()
        local pib = rawget(_G, "PRIME_ItemBank")
        if type(pib) == "table" and type(pib.F) == "table" and type(pib.F.IsShown) == "function" and pib.F:IsShown() then
            return true
        end
        local pah = rawget(_G, "PrimeAH")
        if type(pah) == "table" and type(pah.frame) == "table" and type(pah.frame.IsShown) == "function" and pah.frame:IsShown() then
            return true
        end
        local pm = rawget(_G, "PRIME_Morkel")
        if type(pm) == "table" and type(pm.F) == "table" and type(pm.F.IsShown) == "function" and pm.F:IsShown() then
            return true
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

    local function ClassifyBagItem(eid, bagForge, sfx, link)
        if eid >= 1702000 and eid <= 1702999 then
            return "cant", false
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
                        elseif type(AP.GetItemServerStatus) == "function" then
                            local st = AP:GetItemServerStatus(eid, link)
                            if st and st.isCompleted == true then
                                isUpgrade = false
                            end
                        end
                    end
                    return "done", isUpgrade
                end
                if attun == false or cant then
                    return "cant", false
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
        return "need", false
    end

    local function EvaluateIBPutPlan()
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
        local as = (type(AP.GetAutoSwapSummary) == "function" and AP:GetAutoSwapSummary()) or {}
        local qualMask = tonumber(as.qualMask) or 60
        local boeAllowed = (as.boeAllowed == true)
        local slotLocs = SS._ibSlotLocs or {}

        local candidates = {}
        local seenWarm = 0
        local needsWarm = false
        local keptUpgrade, keptSets, keptDoneOrCant, keptTimed = 0, 0, 0, 0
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
                                    if not equipLoc or equipLoc == "" then
                                        name, fullLink, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(eid)
                                    end
                                end
                                if not equipLoc or equipLoc == "" then
                                    if seenWarm < 3 and SS._ibWarmCache then
                                        seenWarm = seenWarm + 1
                                        SS._ibWarmCache("item:" .. eid)
                                    end
                                    needsWarm = true
                                elseif slotLocs[equipLoc] then
                                    local sfx = AP.ExtractSuffix and AP.ExtractSuffix(link) or 0
                                    local key = eid .. ":" .. sfx
                                    local slotFailKey = key .. "@" .. bag .. ":" .. slot
                                    if (ibPut.failUntil[key] or 0) <= now and (ibPut.failUntil[slotFailKey] or 0) <= now then
                                        -- Server rejects putting vendor-refundable or raid-tradeable items into ItemBank
                                        local isTimedLock = (type(AP.GetItemBankLockRemaining) == "function")
                                            and AP:GetItemBankLockRemaining(bag, slot, fullLink or link, eid)
                                        if isTimedLock then
                                            keptTimed = keptTimed + 1
                                        else
                                            q = tonumber(q) or 0
                                            local bagForge = (AP.forgeBag and AP.forgeBag[bag] and AP.forgeBag[bag][slot]) or 0
                                            local kind, isUpgrade = ClassifyBagItem(eid, bagForge, sfx, fullLink or link)
                                            if kind == "done" and isUpgrade then
                                                keptUpgrade = keptUpgrade + 1
                                            end

                                            local putOk = false
                                            if q >= 2 then
                                                local boeBlock = (not boeAllowed) and SS._ibIsBoE and SS._ibIsBoE(fullLink or link, bag, slot, eid)
                                                if mode == "unabsorbed" then
                                                    putOk = (kind == "need") and HasBit(qualMask, q) and (not boeBlock)
                                                elseif mode == "unabsorbed_other" then
                                                    if kind == "need" then
                                                        putOk = HasBit(qualMask, q) and (not boeBlock)
                                                    elseif kind == "cant" then
                                                        putOk = (not boeBlock)
                                                    end
                                                elseif mode == "all_except_upgrade" then
                                                    putOk = not (kind == "done" and isUpgrade)
                                                end
                                            end

                                            if putOk then
                                                candidates[#candidates + 1] = {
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
            keptOther = keptDoneOrCant,
            needsWarm = needsWarm,
            cand = candidates[1],
        }
    end

    function AP:CanItemBankAutoPutNow(ignoreAutoSetting)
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
            local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
                or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
            if inC and ibPut.combatBlocked then
                return false, "combat"
            end
            if IsBlockedPutWindowOpen() then
                return false, "window_open"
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

    local putDrv = CreateFrame("Frame")
    putDrv:Hide()
    putDrv._acc = 0

    function AP:ScheduleItemBankAutoPut(delay)
        if not (AP:GetSetting("ibAutoPut") == true) then
            ibPut.pending = false
            putDrv:Hide()
            return false
        end
        local targetAt = GetTime() + (delay or 0.5)
        if not ibPut.pending or targetAt < (ibPut.scheduledAt or 0) or (ibPut.scheduledAt or 0) <= GetTime() then
            ibPut.scheduledAt = targetAt
        end
        ibPut.pending = true
        putDrv:Show()
        return true
    end

    function AP:GetItemBankPutSummary(withCounts)
        local now = GetTime()
        local mode = AP:GetSetting("ibAutoPutMode") or "unabsorbed"
        local eligible, keptUpgrade = 0, 0
        if withCounts then
            local p = EvaluateIBPutPlan()
            eligible = p.eligibleCount or 0
            keptUpgrade = p.keptUpgrade or 0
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
            if AP:GetSetting("ibAutoPut") == true and (reason == "manual_pause" or reason == "window_open" or reason == "cursor" or reason == "dead" or reason == "casting") then
                local d = (reason == "manual_pause") and math_max(0.5, (ibPut.manualPauseUntil or now) - now + 0.25)
                    or ((reason == "casting") and 0.35 or 1.5)
                AP:ScheduleItemBankAutoPut(d)
            end
            return false, reason
        end

        if ibPut.inFlightKey then
            if (now - (ibPut.inFlightAt or 0)) < 2.5 then
                if not manual and AP:GetSetting("ibAutoPut") == true then
                    AP:ScheduleItemBankAutoPut(0.22)
                end
                return false, "in_flight"
            end
            ibPut.failUntil[ibPut.inFlightKey] = now + 15
            ibPut.inFlightKey = nil
        end

        if not manual and (now - (ibPut.lastTryAt or 0)) < 0.20 then
            AP:ScheduleItemBankAutoPut(0.22 - (now - (ibPut.lastTryAt or 0)))
            return false, "rate_limit"
        end

        local plan = EvaluateIBPutPlan()
        if plan.isFull then
            ibPut.fullUntil = now + 15
            return false, "Банк предметов заполнен (" .. tostring(plan.itemCount) .. "/" .. tostring(plan.cap) .. ")"
        end
        if not plan.cand then
            if plan.needsWarm and (ibPut.warmRetries or 0) < 3 and AP:GetSetting("ibAutoPut") == true then
                ibPut.warmRetries = (ibPut.warmRetries or 0) + 1
                AP:ScheduleItemBankAutoPut(1.2)
            end
            if manual then
                local extraT = ((plan.keptTimed or 0) > 0) and string.format(", возврат/обмен: %d", plan.keptTimed) or ""
                return false, string.format("нет вещей для переноса (оставлено под ковку/вендора: %d, комплекты: %d%s)", plan.keptUpgrade or 0, plan.keptSets or 0, extraT)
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
            AP:ScheduleItemBankAutoPut(0.30)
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
            ibPut.lastError = nil
            AP:ScheduleItemBankAutoPut(0.25)
        else
            ibPut.pending = false
            putDrv:Hide()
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
            AP:ScheduleItemBankAutoPut(0.25)
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_PUT_MODE")
        return nxt, PUT_MODE_SHORT[nxt], PUT_MODE_LONG[nxt]
    end

    putDrv:SetScript("OnUpdate", function(self, elapsed)
        self._acc = (self._acc or 0) + (elapsed or 0)
        if self._acc < 0.08 then return end
        self._acc = 0
        if not ibPut.pending then
            self:Hide()
            return
        end
        if GetTime() < (ibPut.scheduledAt or 0) then
            return
        end
        ibPut.pending = false
        local ok = AP:RunItemBankAutoPut(false)
        if not ok and not ibPut.pending then
            self:Hide()
        end
    end)

    function SS.onIBManualTake()
        ibPut.manualPauseUntil = GetTime() + 45.0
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
            if isThrErr and (ibPut.thrRetries or 0) < 2 then
                ibPut.thrRetries = (ibPut.thrRetries or 0) + 1
                ibPut.lastTryAt = now
                if AP:GetSetting("ibAutoPut") == true then
                    AP:ScheduleItemBankAutoPut(0.26)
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
            elseif ((type(InCombatLockdown) == "function" and InCombatLockdown()) or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player")))
                   and lowTxt ~= "" and (lowTxt:find("бою", 1, true) or lowTxt:find("боя", 1, true) or lowTxt:find("combat", 1, true)) then
                ibPut.combatBlocked = true
            elseif AP:GetSetting("ibAutoPut") == true then
                AP:ScheduleItemBankAutoPut(0.55)
            end
        else
            ibPut.thrRetries = 0
            if ibPut.inFlightKey and ibPut.failStrikes then
                ibPut.failStrikes[ibPut.inFlightKey] = nil
            end
            ibPut.inFlightKey = nil
            ibPut.inFlightBag = nil
            ibPut.inFlightSlot = nil
            ibPut.inFlightLink = nil
            ibPut.inFlightEid = nil
            ibPut.lastError = nil
            if AP:GetSetting("ibAutoPut") == true then
                AP:ScheduleItemBankAutoPut(0.08)
            end
        end
        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
    end

    function SS.onIBBagUpdate()
        if ibPut.inFlightKey and ibPut.inFlightBag and ibPut.inFlightSlot and type(GetContainerItemLink) == "function" then
            local curLk = GetContainerItemLink(ibPut.inFlightBag, ibPut.inFlightSlot)
            if not curLk then
                if ibPut.failStrikes then ibPut.failStrikes[ibPut.inFlightKey] = nil end
                ibPut.inFlightKey = nil
                ibPut.inFlightBag = nil
                ibPut.inFlightSlot = nil
                ibPut.inFlightLink = nil
                ibPut.inFlightEid = nil
            end
        end
        if AP:GetSetting("ibAutoPut") == true then
            AP:ScheduleItemBankAutoPut(1.6)
        end
    end

    AP:RegisterCallback("SETTINGS_UPDATED", function(_, key, val)
        if key == "ibAutoPut" and val == true then
            AP:ScheduleItemBankAutoPut(0.25)
        end
    end)
end

---------------------------------------------------------------------------
-- 4. UI Tab: "Server & Bosses" (AutoAbsorb/AutoSell + Vault + WB + RB/Dsp)
---------------------------------------------------------------------------
function AP.BuildServerSyncTab(parent)
    local PS = AP.Skin
    local box = CreateFrame("Frame", nil, parent)
    box:SetAllPoints(parent)

    local leftCard = CreateFrame("Frame", nil, box)
    leftCard:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    leftCard:SetSize(368, 428)
    PS.StyleBox(leftCard, 0.46, false)
    leftCard:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

    local rightCard = CreateFrame("Frame", nil, box)
    rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 8, 0)
    rightCard:SetSize(368, 428)
    PS.StyleBox(rightCard, 0.46, false)
    rightCard:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

    local function MakeCheck(p, x, y, w, label, getFn, onClickFn, tip)
        local row = CreateFrame("Button", nil, p)
        row:SetPoint("TOPLEFT", p, "TOPLEFT", x, y)
        row:SetSize(w, 20)
        local chk = CreateFrame("Frame", nil, row)
        chk:SetPoint("LEFT", row, "LEFT", 0, 0)
        chk:SetSize(16, 16)
        PS.StyleBox(chk, 0.70, false)
        local mk = chk:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if PS.ApplyFont then PS.ApplyFont(mk, "B", 11) end
        mk:SetPoint("CENTER", 0, 0)
        local txt = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(txt, "R", 11.5) end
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
            if PS.StyleCheck then
                PS.StyleCheck(chk, mk, on)
            elseif on then
                mk:SetText("|cff40ff40V|r")
                PS.StyleBox(chk, 0.75, true)
            else
                mk:SetText("")
                PS.StyleBox(chk, 0.55, false)
            end
            txt:SetTextColor(enabled == false and 0.5 or 0.92, enabled == false and 0.5 or 0.92, enabled == false and 0.5 or 0.92)
        end
    end

    -- Left Column: AutoAbsorb + AutoSell settings
    local lHdr1 = leftCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if PS.ApplyFont then PS.ApplyFont(lHdr1, "H", 13.5) end
    lHdr1:SetPoint("TOPLEFT", 10, -8)
    lHdr1:SetText("|cffffd200Автоматическое поглощение|r")

    local updaters = {}
    local function AddUpd(fn, isSell)
        updaters[#updaters + 1] = { fn = fn, isSell = isSell }
    end

    AddUpd(MakeCheck(leftCard, 10, -28, 152, "Автоэкипировка", function()
        return AP:GetAutoSwapSummary().on == true
    end, function()
        AP:SetAutoAbsorb(not (AP:GetAutoSwapSummary().on == true))
    end, "Включает или выключает автоматическое надевание подходящих вещей из сумок для их прокачки."))

    AddUpd(MakeCheck(leftCard, 166, -28, 150, "Разрешить BoE", function()
        return AP:GetAutoSwapSummary().boeAllowed == true
    end, function()
        AP:SetAutoAbsorbBoE(not (AP:GetAutoSwapSummary().boeAllowed == true))
    end, "Разрешает автопоглощению надевать не персональные (BoE) вещи, которые можно продать."))

    AddUpd(MakeCheck(leftCard, 10, -48, 300, "Порядок: от худшего к лучшему (сток)", function()
        return AP:GetAutoSwapSummary().orderWorst == true
    end, function()
        AP:SetAutoAbsorbOrder(not (AP:GetAutoSwapSummary().orderWorst == true))
    end, "ВКЛ: от худшего к лучшему (сначала ниже качество и ilvl).\nВЫКЛ: от лучшего к худшему (сначала выше качество и ilvl)."))

    local grpLbl = leftCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    if PS.ApplyFont then PS.ApplyFont(grpLbl, "B", 11) end
    grpLbl:SetPoint("TOPLEFT", 10, -72)
    grpLbl:SetText("|cffb0a080Какие слоты проверять:|r")

    local grps = { {1, 0, "Броня"}, {2, 1, "Украшения"}, {4, 2, "Оружие"}, {8, 3, "Левая рука"}, {16, 4, "Дальний бой"} }
    for i, g in ipairs(grps) do
        local col = ((i - 1) % 3)
        local row = math_floor((i - 1) / 3)
        AddUpd(MakeCheck(leftCard, 10 + col * 102, -88 - row * 20, 100, g[3], function()
            return HasBit(AP:GetAutoSwapSummary().groupMask or 3, g[2])
        end, function()
            AP:SetAutoAbsorbGroupBit(g[1])
        end))
    end

    local qualLbl = leftCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    if PS.ApplyFont then PS.ApplyFont(qualLbl, "B", 11) end
    qualLbl:SetPoint("TOPLEFT", 10, -132)
    qualLbl:SetText("|cffb0a080Качество автопоглощения:|r")

    local aaQuals = { {4, "|cff1eff00Зеленые|r"}, {8, "|cff0070ddСиние|r"}, {16, "|cffa335eeЭпик|r"}, {32, "|cffff8000Легенд.|r"} }
    for i, qd in ipairs(aaQuals) do
        AddUpd(MakeCheck(leftCard, 10 + (i - 1) * 76, -148, 74, qd[2], function()
            local m = AP:GetAutoSwapSummary().qualMask or 60
            return (math_floor(m / qd[1]) % 2) == 1
        end, function()
            AP:SetAutoAbsorbQualBit(qd[1])
        end))
    end

    local lDiv1 = leftCard:CreateTexture(nil, "ARTWORK")
    lDiv1:SetTexture("Interface\\Buttons\\WHITE8X8")
    lDiv1:SetVertexColor(0.68, 0.56, 0.28, 0.14)
    lDiv1:SetHeight(1)
    lDiv1:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 10, -168)
    lDiv1:SetPoint("TOPRIGHT", leftCard, "TOPRIGHT", -10, -168)

    local lHdr2 = leftCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if PS.ApplyFont then PS.ApplyFont(lHdr2, "H", 13.5) end
    lHdr2:SetPoint("TOPLEFT", 10, -172)
    lHdr2:SetText("|cffffd200Автопродажа освоенных дублей|r")

    AddUpd(MakeCheck(leftCard, 10, -192, 148, "Автопродажа", function()
        return AP:GetAutoSwapSummary().active == true
    end, function()
        AP:SetAutoSellActive(not (AP:GetAutoSwapSummary().active == true))
    end, "При открытии торговца автоматически продает уже полностью освоенные лишние вещи выбранного качества (кроме черного списка)."), true)

    AddUpd(MakeCheck(leftCard, 166, -192, 150, "Подтверждать", function()
        return AP:GetAutoSwapSummary().confirm == true
    end, function()
        AP:SetAutoSellConfirm(not (AP:GetAutoSwapSummary().confirm == true))
    end, "Показывать диалог подтверждения перед продажей лишних вещей."), true)

    local asQualLbl = leftCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    if PS.ApplyFont then PS.ApplyFont(asQualLbl, "B", 11) end
    asQualLbl:SetPoint("TOPLEFT", 10, -214)
    asQualLbl:SetText("|cffb0a080Качество для автопродажи:|r")

    local asQuals = {
        {1, "|cff9d9d9dСерый|r"}, {2, "|cffffffffБелый|r"}, {4, "|cff1eff00Зеленый|r"},
        {8, "|cff0070ddСиний|r"}, {16, "|cffa335eeЭпик|r"}, {32, "|cffff8000Легенд.|r"},
    }
    for i, qd in ipairs(asQuals) do
        local col = ((i - 1) % 3)
        local row = math_floor((i - 1) / 3)
        AddUpd(MakeCheck(leftCard, 10 + col * 102, -230 - row * 20, 100, qd[2], function()
            local m = AP:GetAutoSwapSummary().sellMask or 0
            return (math_floor(m / qd[1]) % 2) == 1
        end, function()
            AP:SetAutoSellQualBit(qd[1])
        end), true)
    end

    local asSrcLbl = leftCard:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    if PS.ApplyFont then PS.ApplyFont(asSrcLbl, "B", 11) end
    asSrcLbl:SetPoint("TOPLEFT", 10, -274)
    asSrcLbl:SetText("|cffb0a080Откуда продавать:|r")

    AddUpd(MakeCheck(leftCard, 10, -290, 148, "Только надетые", function()
        return (math_floor((AP:GetAutoSwapSummary().srcMask or 0) / 1) % 2) == 1
    end, function()
        AP:SetAutoSellSrcBit(1)
    end), true)

    AddUpd(MakeCheck(leftCard, 166, -290, 150, "Из сумок", function()
        return (math_floor((AP:GetAutoSwapSummary().srcMask or 0) / 2) % 2) == 1
    end, function()
        AP:SetAutoSellSrcBit(2)
    end), true)

    local lDiv2 = leftCard:CreateTexture(nil, "ARTWORK")
    lDiv2:SetTexture("Interface\\Buttons\\WHITE8X8")
    lDiv2:SetVertexColor(0.68, 0.56, 0.28, 0.14)
    lDiv2:SetHeight(1)
    lDiv2:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 10, -311)
    lDiv2:SetPoint("TOPRIGHT", leftCard, "TOPRIGHT", -10, -311)

    AddUpd(MakeCheck(leftCard, 10, -314, 122, "Автонадевание", function()
        return AP:GetSetting("ibAutoEquip") == true
    end, function()
        AP:SetItemBankAutoEquip(not (AP:GetSetting("ibAutoEquip") == true))
    end, "Надевает непоглощенные вещи из Банка вещей и сумок (если слоты свободны или уже освоены), с паузой 15 сек после ручной замены."))

    AddUpd(MakeCheck(leftCard, 134, -314, 68, "В бою", function()
        return AP:GetSetting("ibEquipInCombat") == true
    end, function()
        AP:SetSetting("ibEquipInCombat", not (AP:GetSetting("ibEquipInCombat") == true))
    end, "Меняет вещи из Банка вещей и сумок прямо во время боя по мере поглощения. Если ВЫКЛ - ждет выхода из боя и сразу переодевает."))

    AddUpd(MakeCheck(leftCard, 204, -314, 114, "Фильтр слотов", function()
        return AP:GetSetting("ibUseAAMask") == true
    end, function()
        local nw = not (AP:GetSetting("ibUseAAMask") == true)
        AP:SetSetting("ibUseAAMask", nw)
        if AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.15)
        end
    end, "ВЫКЛ (по умолчанию): автонадевание проверяет все слоты экипировки. ВКЛ: только отмеченные выше слоты."))

    local ibOrderBtn = PS.MakeBtn(leftCard, 198, 19, "Порядок: Лучш. -> Худш.", "dark")
    ibOrderBtn:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 10, -336)
    ibOrderBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibOrderBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            AP:SetItemBankEquipOrder("sync")
        else
            AP:CycleItemBankEquipOrder()
        end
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

    AddUpd(MakeCheck(leftCard, 214, -336, 108, "Из сумок", function()
        return AP:GetSetting("ibEquipFromBags") ~= false
    end, function()
        local nw = not (AP:GetSetting("ibEquipFromBags") ~= false)
        AP:SetSetting("ibEquipFromBags", nw)
        if AP:GetSetting("ibAutoEquip") == true then
            AP:ScheduleItemBankAutoEquip(0.12)
        end
    end, "ВКЛ (по умолчанию): автонадевание также мгновенно надевает подходящие вещи прямо из сумок (включая сразу после выхода из боя) с учетом выбранного порядка."))

    AddUpd(MakeCheck(leftCard, 10, -360, 132, "Автосклад", function()
        return AP:GetSetting("ibAutoPut") == true
    end, function()
        AP:SetItemBankAutoPut(not (AP:GetSetting("ibAutoPut") == true))
    end, "Автоматически переносит лишние вещи из сумок в Банк вещей, оставляя предметы под ковку, продажу и комплекты."))

    local ibPutModeBtn = PS.MakeBtn(leftCard, 170, 19, "Режим: Неосвоенные", "dark")
    ibPutModeBtn:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 146, -360)
    ibPutModeBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibPutModeBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            local ok, reason, cand = AP:RunItemBankAutoPut(true)
            if DEFAULT_CHAT_FRAME then
                if ok and cand then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Положено в Банк вещей: " .. tostring(cand.link or cand.name or cand.eid))
                else
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Автосклад: " .. tostring(reason or "нет подходящих вещей"))
                end
            end
        else
            AP:CycleItemBankPutMode()
        end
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

    local sweepNowBtn = PS.MakeBtn(leftCard, 150, 24, "Продать сейчас", "green")
    sweepNowBtn:SetPoint("BOTTOMLEFT", leftCard, "BOTTOMLEFT", 10, 10)
    sweepNowBtn:SetScript("OnClick", function()
        if StaticPopupDialogs and StaticPopup_Show then
            StaticPopupDialogs["ATTUNEPARSER_SWEEP_SRV"] = {
                text = "Продать СЕЙЧАС освоенные дубликаты по выбранным фильтрам?",
                button1 = YES or "Да",
                button2 = NO or "Нет",
                timeout = 0, whileDead = 1, hideOnEscape = 1,
                OnAccept = function() AP:SweepAbsorbedNow(true) end,
            }
            StaticPopup_Show("ATTUNEPARSER_SWEEP_SRV")
        else
            AP:SweepAbsorbedNow(true)
        end
    end)

    local unlockBtn = PS.MakeBtn(leftCard, 148, 24, "Разблокировать", "dark")
    unlockBtn:SetPoint("BOTTOMRIGHT", leftCard, "BOTTOMRIGHT", -10, 10)
    unlockBtn:SetScript("OnClick", function()
        if AP:GetAutoSwapSummary().unlocked then
            AP:RequestServerSync(true)
        else
            AP:PromptUnlockAutoSell()
        end
    end)

    -- Right Column: Storage, Disperse, Vault & World Boss Cooldowns
    local rHdr1 = rightCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if PS.ApplyFont then PS.ApplyFont(rHdr1, "H", 13.5) end
    rHdr1:SetPoint("TOPLEFT", 10, -8)
    rHdr1:SetText("|cffffd200Хранилища, Расщепление и Ключи M+|r")

    local statusTxt = rightCard:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if PS.ApplyFont then PS.ApplyFont(statusTxt, "R", 11.5) end
    if statusTxt.SetSpacing then statusTxt:SetSpacing(2) end
    statusTxt:SetPoint("TOPLEFT", 10, -28)
    statusTxt:SetSize(348, 102)
    statusTxt:SetJustifyH("LEFT")
    statusTxt:SetJustifyV("TOP")

    local openIbBtn = PS.MakeBtn(rightCard, 76, 22, "Банк вещей", "dark")
    openIbBtn:SetPoint("TOPLEFT", 10, -134)
    openIbBtn:SetScript("OnClick", function() AP:OpenItemBank() end)

    local ibEquipNowBtn = PS.MakeBtn(rightCard, 90, 22, "Надеть / Склад", "dark")
    ibEquipNowBtn:SetPoint("LEFT", openIbBtn, "RIGHT", 3, 0)
    ibEquipNowBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibEquipNowBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            local ok, reason, cand = AP:RunItemBankAutoPut(true)
            if DEFAULT_CHAT_FRAME then
                if ok and cand then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Положено в Банк вещей: " .. tostring(cand.link or cand.name or cand.eid))
                else
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Автосклад: " .. tostring(reason or "нет подходящих вещей"))
                end
            end
        else
            local ok, reason, cand = AP:RunItemBankAutoEquip(true)
            if DEFAULT_CHAT_FRAME then
                if ok and cand then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Надето из Банка вещей: " .. tostring(cand.link or cand.name or cand.entry))
                else
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Автонадевание: " .. tostring(reason or "нет подходящих вещей"))
                end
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

    local depRbBtn = PS.MakeBtn(rightCard, 68, 22, "Ресурсы", "green")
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

    local vaultBtn = PS.MakeBtn(rightCard, 62, 22, "Ключи M+", "dark")
    vaultBtn:SetPoint("LEFT", depRbBtn, "RIGHT", 3, 0)
    vaultBtn:SetScript("OnClick", function() AP:RequestMPlusVault() end)

    local dspAlertBtn = PS.MakeBtn(rightCard, 96, 22, "Осколки: ?", "dark")
    dspAlertBtn:SetPoint("TOPLEFT", 10, -162)
    dspAlertBtn:SetScript("OnClick", function()
        AP:ToggleDisperseAlert()
        AP.After(0.15, function() box.RefreshData() end, "ap_dsp_pref_ref")
    end)

    local ibSplitBtn = PS.MakeBtn(rightCard, 108, 22, "Разбор дублей", "dark")
    ibSplitBtn:SetPoint("LEFT", dspAlertBtn, "RIGHT", 3, 0)
    ibSplitBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibSplitBtn:SetScript("OnClick", function(_, mBtn)
        if SS.ibSplit and SS.ibSplit.running and type(AP.StopItemBankSplit) == "function" then
            AP:StopItemBankSplit("user")
        elseif mBtn == "RightButton" and type(AP.GetItemBankSplitPlan) == "function" then
            local sp = AP:GetItemBankSplitPlan(true)
            if DEFAULT_CHAT_FRAME then
                if not sp.available then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Разбор дублей: " .. tostring(sp.reason or "?"))
                else
                    DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[AttuneParser]|r К разбору готово: %d шт. (%d групп; оставлено под ковку: %d).", sp.totalCount or 0, sp.groupCount or 0, sp.keptForge or 0))
                end
            end
        elseif type(AP.PromptItemBankSplit) == "function" then
            AP:PromptItemBankSplit(true)
        end
        AP.After(0.20, function() box.RefreshData() end, "ap_ib_split_ref")
    end)
    ibSplitBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Расщепление освоенных дубликатов")
        GameTooltip:AddLine("ЛКМ: расщепить полностью освоенные копии из Банка вещей (сохраняет 1 копию под ковку и черный список).", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("ПКМ: вывести сводку в чат.", 0.4, 1.0, 0.4, true)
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

    local wbSyncBtn = PS.MakeBtn(rightCard, 98, 22, "Таймеры боссов", "dark")
    wbSyncBtn:SetPoint("LEFT", ibSplitBtn, "RIGHT", 3, 0)
    wbSyncBtn:SetScript("OnClick", function()
        AP:RequestWorldBossCD(true)
        AP:RequestWhereItemsSync()
        AP.After(0.35, function() box.RefreshData() end, "ap_wb_ref")
    end)

    local rDiv = rightCard:CreateTexture(nil, "ARTWORK")
    rDiv:SetTexture("Interface\\Buttons\\WHITE8X8")
    rDiv:SetVertexColor(0.68, 0.56, 0.28, 0.14)
    rDiv:SetHeight(1)
    rDiv:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 10, -189)
    rDiv:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -10, -189)

    local wbHdr = rightCard:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if PS.ApplyFont then PS.ApplyFont(wbHdr, "H", 13.5) end
    wbHdr:SetPoint("TOPLEFT", 10, -194)
    wbHdr:SetText("|cffffd200Мировые боссы и таймеры|r")

    local wbListBox = CreateFrame("Frame", nil, rightCard)
    wbListBox:SetPoint("TOPLEFT", 10, -214)
    wbListBox:SetSize(348, 204)
    PS.StyleBox(wbListBox, 0.34, false)
    wbListBox:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

    local srvEmptyTxt = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    if PS.ApplyFont then PS.ApplyFont(srvEmptyTxt, "R", 12) end
    if srvEmptyTxt.SetSpacing then srvEmptyTxt:SetSpacing(3) end
    srvEmptyTxt:SetPoint("CENTER", box, "CENTER", 0, 10)
    srvEmptyTxt:SetText("|cff94a3b8Все блоки вкладки «События и Боссы» скрыты.\nВключить их можно в Настройках или командой /ap blocks.|r")
    srvEmptyTxt:Hide()

    local rightTopWidgets = { rHdr1, statusTxt, openIbBtn, ibEquipNowBtn, depRbBtn, vaultBtn, dspAlertBtn, ibSplitBtn, wbSyncBtn }
    function box.RelayoutColumns()
        local autoOn = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkSrvAuto")
        local banksOn = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkSrvBanks")
        local bossOn = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkSrvBosses")
        local rightHasAny = banksOn or bossOn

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
            for _, w in ipairs(rightTopWidgets) do
                if banksOn then w:Show() else w:Hide() end
            end
            if banksOn then
                wbSyncBtn:ClearAllPoints()
                wbSyncBtn:SetPoint("LEFT", ibSplitBtn, "RIGHT", 3, 0)
            end
            if bossOn then
                wbHdr:Show()
                wbListBox:Show()
                wbHdr:ClearAllPoints()
                wbListBox:ClearAllPoints()
                if banksOn then
                    rDiv:Show()
                    wbHdr:SetPoint("TOPLEFT", 10, -194)
                    wbHdr:SetPoint("RIGHT", rightCard, "RIGHT", -10, 0)
                    wbListBox:SetPoint("TOPLEFT", 10, -214)
                    wbListBox:SetPoint("BOTTOMRIGHT", rightCard, "BOTTOMRIGHT", -10, 10)
                else
                    rDiv:Hide()
                    wbSyncBtn:Show()
                    wbSyncBtn:ClearAllPoints()
                    wbSyncBtn:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -10, -6)
                    wbHdr:SetPoint("TOPLEFT", 10, -10)
                    wbHdr:SetPoint("RIGHT", wbSyncBtn, "LEFT", -6, 0)
                    if wbHdr.SetWordWrap then wbHdr:SetWordWrap(false) end
                    wbListBox:SetPoint("TOPLEFT", 10, -30)
                    wbListBox:SetPoint("BOTTOMRIGHT", rightCard, "BOTTOMRIGHT", -10, 10)
                end
            else
                rDiv:Hide()
                wbHdr:Hide()
                wbListBox:Hide()
            end
            statusTxt:SetSize(autoOn and 348 or 724, 102)
        else
            rightCard:Hide()
        end

        if not autoOn and not rightHasAny then
            srvEmptyTxt:Show()
        else
            srvEmptyTxt:Hide()
        end
    end

    box.wbRows = {}
    local WB_VIS = 6
    local WB_H = 32
    local function RenderWBRows()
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
    box.RenderWBRows = RenderWBRows

    local sf = PS.AttachScroll(wbListBox, WB_VIS * WB_H, WB_H, WB_VIS, RenderWBRows)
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
        PS.StyleScrollRow(r, i % 2 == 1)

        local pf = CreateFrame("Frame", nil, r)
        pf:SetSize(52, 26)
        pf:SetPoint("LEFT", r, "LEFT", 4, 0)
        pf:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        pf:SetBackdropColor(0.04, 0.045, 0.06, 0.90)
        pf:SetBackdropBorderColor(0.68, 0.56, 0.28, 0.45)
        r.porFrame = pf

        r.por = pf:CreateTexture(nil, "ARTWORK")
        r.por:SetPoint("TOPLEFT", pf, "TOPLEFT", 1, -1)
        r.por:SetPoint("BOTTOMRIGHT", pf, "BOTTOMRIGHT", -1, 1)

        r.cd = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(r.cd, "B", 11.5) end
        r.cd:SetPoint("RIGHT", r, "RIGHT", -6, 0)
        r.cd:SetSize(66, 16)
        r.cd:SetJustifyH("RIGHT")

        r.nm = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(r.nm, "R", 11.5) end
        r.nm:SetPoint("LEFT", pf, "RIGHT", 7, 0)
        r.nm:SetPoint("RIGHT", r.cd, "LEFT", -6, 0)
        r.nm:SetHeight(18)
        r.nm:SetJustifyH("LEFT")
        if r.nm.SetWordWrap then r.nm:SetWordWrap(false) end

        r:SetScript("OnEnter", function(self)
            local b = self._boss
            if not b then return end
            PS.AnchorSideTooltip(GameTooltip, self, _G.AttuneParserFrame)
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

    local wbHasActiveCD = false
    local function RefreshWBBosses()
        box.wbData = AP:GetWorldBossList({ includeAll = true })
        local rdyCnt, totCnt = 0, 0
        wbHasActiveCD = false
        for _, b in ipairs(box.wbData) do
            if not b.ready then wbHasActiveCD = true end
            if not b.isMarathon then
                totCnt = totCnt + 1
                if b.ready then rdyCnt = rdyCnt + 1 end
            end
        end
        if totCnt > 0 then
            local col = (rdyCnt == totCnt) and "|cff40ff40" or "|cffffd200"
            wbHdr:SetText(string.format("|cffffd200Мировые боссы и таймеры|r %s(готовы: %d из %d)|r", col, rdyCnt, totCnt))
        else
            wbHdr:SetText("|cffffd200Мировые боссы и таймеры|r")
        end
        wbListBox.sf:SetTotal(#box.wbData, true)
    end

    box:SetScript("OnShow", function()
        AP:RequestWorldBossCD(false)
        if box.RefreshData then box.RefreshData() end
    end)
    local wbAcc = 0
    box:SetScript("OnUpdate", function(_, el)
        wbAcc = wbAcc + (el or 0)
        if wbAcc < 1.0 then return end
        wbAcc = 0
        if not wbListBox:IsShown() or not wbHasActiveCD then return end
        RefreshWBBosses()
    end)

    function box.RefreshData()
        if box.RelayoutColumns then box.RelayoutColumns() end
        local as = AP:GetAutoSwapSummary()
        for _, u in ipairs(updaters) do
            u.fn(not u.isSell or as.unlocked)
        end
        PS.PaintBtn(sweepNowBtn, as.unlocked and "green" or "gray")
        if as.unlocked then
            unlockBtn.label:SetText("Обновить фильтры")
            PS.PaintBtn(unlockBtn, "dark")
        else
            unlockBtn.label:SetText("Разблокировать")
            PS.PaintBtn(unlockBtn, "dark")
        end

        local st = AP:GetForgeMaterialStock()
        local dsp = AP:GetDisperseSummary()
        local vt = AP:GetMPlusVaultSummary()
        local mk = (type(AP.GetMKeySummary) == "function") and AP:GetMKeySummary() or { loaded = false }
        local ibSum = AP:GetItemBankEquipSummary(true)
        local ibPutSum = AP:GetItemBankPutSummary(true)
        local ibCnt = ibSum.itemCount or 0
        PS.PaintBtn(ibEquipNowBtn, ((ibSum.eligibleCount or 0) > 0 or (ibPutSum.eligibleCount or 0) > 0) and "green" or "dark")
        if ibOrderBtn and ibOrderBtn.label then
            ibOrderBtn.label:SetText("Порядок: " .. tostring(ibSum.orderShort or "Лучш. -> Худш."))
            PS.PaintBtn(ibOrderBtn, ibSum.on and "green" or "dark")
        end
        ibPutModeBtn.label:SetText("Режим: " .. tostring(ibPutSum.modeLabel or "Неосвоенные"))
        PS.PaintBtn(ibPutModeBtn, ibPutSum.on and "green" or "dark")

        local vtStr = "|cff94a3b8нет данных|r"
        if vt.quick == 1 then
            vtStr = "|cff40ff40Награда ждет выбора!|r"
        elseif vt.quick == 2 then
            vtStr = "|cff94a3b8Получена на этой неделе|r"
        elseif vt.loaded then
            vtStr = string.format("Лучший: |cff38bdf8+%d|r (ilvl %d)", vt.curBest or 0, vt.curIlvl or 0)
        end
        if mk.loaded then
            local kParts = {}
            if (mk.level or 0) > 0 then
                local dName = (mk.dungeon and mk.dungeon ~= "") and (" " .. mk.dungeon) or ""
                kParts[#kParts + 1] = string.format("|cff38bdf8+%d|r%s", mk.level, dName)
            elseif (mk.best or 0) > 0 then
                kParts[#kParts + 1] = string.format("лучший |cff38bdf8+%d|r", mk.best)
            end
            if mk.chest then
                kParts[#kParts + 1] = "|cff40ff40Ежедн. сундук!|r"
            end
            if #kParts > 0 then
                vtStr = (vt.loaded and (vtStr .. " | ") or "") .. table.concat(kParts, " | ")
            end
        end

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

        statusTxt:SetText(string.format(
            "Банк вещей: |cffffffff%d / %d|r | Автонадевание: %s (%d) | Склад: %s (%d)\nБанк ресурсов: |cffffffff%d / %d|r | Пыль: %d Мерц. / %d Пыл. / %d Астр.\nРасщепление: навык |cff38bdf8%d / %d|r (ранг %d) | Осколки: %s\nДобыто за сессию: +%d пыли (+%d навык)\nСундук и ключ M+: %s",
            ibCnt, ibCap, ibAutoStr, ibSum.eligibleCount or 0, ibPutStr, ibPutSum.eligibleCount or 0,
            st.rbUsed or 0, st.rbMax or 0, st.rbDustEpic or 0, st.rbDustLeg or 0, st.rbDustTit or 0,
            dsp.skill or 0, dsp.maxSkill or 0, dsp.rank or 0, shardStr,
            dsp.sessionDust or 0, dsp.sessionGained or 0,
            vtStr
        ))

        PS.PaintBtn(vaultBtn, (vt.quick == 1 or mk.chest) and "green" or "dark")
        PS.PaintBtn(dspAlertBtn, dsp.alertOn and "green" or "dark")
        dspAlertBtn.label:SetText("Осколки: " .. (dsp.alertOn and "ВКЛ" or "ВЫКЛ"))
        if SS.ibSplit and SS.ibSplit.running then
            PS.PaintBtn(ibSplitBtn, "red")
            ibSplitBtn.label:SetText("Стоп разбор")
        else
            local sp = (type(AP.GetItemBankSplitPlan) == "function") and AP:GetItemBankSplitPlan(true) or nil
            local sc = (sp and sp.totalCount) or 0
            PS.PaintBtn(ibSplitBtn, sc > 0 and "green" or "dark")
            ibSplitBtn.label:SetText("Разбор (" .. sc .. ")")
        end

        RefreshWBBosses()
    end

    return box
end
end

---------------------------------------------------------------------------
-- 5. Safe ItemBank Duplicate Splitter (ACMSG_IB_SPLIT / ACMSG_IB_SPLITN)
---------------------------------------------------------------------------
do
    local SS = AP.serverSync
    local ibSplit = SS.ibSplit
    local splitDrv = CreateFrame("Frame")
    splitDrv:Hide()

    local function SendSplitWhisp(prefix, body)
        if type(SendAddonMessage) ~= "function" or type(UnitName) ~= "function" then return false end
        local me = UnitName("player")
        if not me or me == "" then return false end
        return pcall(SendAddonMessage, prefix, body or "", "WHISPER", me)
    end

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
                    elseif type(AP.GetItemServerStatus) == "function" then
                        local st = AP:GetItemServerStatus(eid, sfx)
                        if st and st.isCompleted == true then
                            isCompleted = true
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
        local keep = (keepForgeCopy ~= false)
        local now = GetTime()
        local pib = rawget(_G, "PRIME_ItemBank")
        local ibItems = (type(pib) == "table" and type(pib.items) == "table" and #pib.items > 0) and pib.items
            or ((SS.ib and SS.ib.fullLoaded) and SS.ib.items or nil)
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
                        if not cur or forge > cur.forge then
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

    function AP:StopItemBankSplit(why)
        ibSplit.running = false
        ibSplit.pending = false
        ibSplit.inFlightKind = nil
        ibSplit.inFlightGuid = nil
        ibSplit.inFlightGuids = nil
        ibSplit.inFlightCount = 0
        splitDrv:Hide()
        if why and DEFAULT_CHAT_FRAME then
            local msg = (why == "combat") and "остановлено (бой)"
                or ((why == "user") and "остановлено пользователем" or tostring(why))
            DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Расщепление дублей " .. msg .. ".")
        end
        AP:Fire("SERVER_SYNC_UPDATED", "IB_SPLIT_STOP")
    end

    function AP:RunItemBankSplitStep()
        if not ibSplit.running then
            return false, "stopped"
        end
        local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
            or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
        if inC then
            AP:StopItemBankSplit("combat")
            return false, "combat"
        end
        if type(UnitIsDeadOrGhost) == "function" and UnitIsDeadOrGhost("player") then
            AP:StopItemBankSplit("мертв")
            return false, "dead"
        end
        local now = GetTime()
        if (type(UnitCastingInfo) == "function" and UnitCastingInfo("player"))
           or (type(UnitChannelInfo) == "function" and UnitChannelInfo("player")) then
            ibSplit.pending = true
            ibSplit.scheduledAt = now + 0.30
            splitDrv:Show()
            return false, "casting"
        end
        if ibSplit.inFlightKind then
            if (now - (ibSplit.inFlightAt or 0)) < 3.5 then
                ibSplit.pending = true
                ibSplit.scheduledAt = now + 0.25
                splitDrv:Show()
                return false, "in_flight"
            end
            if ibSplit.inFlightGuid then
                ibSplit.failUntil[ibSplit.inFlightGuid] = now + 30
            end
            if type(ibSplit.inFlightGuids) == "table" then
                for _, fg in ipairs(ibSplit.inFlightGuids) do
                    ibSplit.failUntil[fg] = now + 30
                end
            end
            ibSplit.inFlightKind = nil
            ibSplit.inFlightGuid = nil
            ibSplit.inFlightGuids = nil
            ibSplit.inFlightCount = 0
        end

        local sp = AP:GetItemBankSplitPlan(ibSplit.keepForgeCopy ~= false)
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
        ibSplit.inFlightGuids = flightGuids
        ibSplit.inFlightCount = sendCnt
        ibSplit.inFlightAt = now
        ibSplit.lastTryAt = now
        ibSplit.pending = true
        ibSplit.scheduledAt = now + (sp.dspBatch and 0.30 or 1.60)
        splitDrv:Show()
        AP:Fire("SERVER_SYNC_UPDATED", "IB_SPLIT_STEP")
        return true, g.canBatch and "splitn" or "split", g
    end

    function AP:StartItemBankSplit(keepForgeCopy)
        local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
            or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
        if inC then
            return false, "combat"
        end
        local sp = AP:GetItemBankSplitPlan(keepForgeCopy)
        if not sp.available or (sp.totalCount or 0) == 0 then
            return false, sp.reason or "no_candidates"
        end
        ibSplit.running = true
        ibSplit.keepForgeCopy = (keepForgeCopy ~= false)
        ibSplit.doneCount = 0
        ibSplit.lastError = nil
        ibSplit.inFlightKind = nil
        ibSplit.inFlightGuid = nil
        ibSplit.inFlightGuids = nil
        ibSplit.inFlightCount = 0
        return AP:RunItemBankSplitStep()
    end

    function AP:PromptItemBankSplit(keepForgeCopy)
        local sp = AP:GetItemBankSplitPlan(keepForgeCopy)
        if not sp.available or (sp.totalCount or 0) == 0 then
            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[AttuneParser]|r Расщепление дублей: " .. tostring(sp.reason or ("нет лишних поглощенных копий (под ковку оставлено: " .. tostring(sp.keptForge or 0) .. ")")))
            end
            return false, sp.reason or "no_candidates"
        end
        if _G.StaticPopupDialogs and _G.StaticPopup_Show then
            _G.StaticPopupDialogs["ATTUNEPARSER_IB_SPLIT"] = {
                text = string.format(
                    "Расщепить из Банка вещей: %d шт. (%d групп)?\n\nЗатрагиваются только полностью поглощенные дубли (сохранено копий под ковку до Титанического: %d; ЧС не трогается).",
                    sp.totalCount or 0, sp.groupCount or 0, sp.keptForge or 0
                ),
                button1 = YES or "Расщепить",
                button2 = NO or "Отмена",
                timeout = 0, whileDead = 1, hideOnEscape = 1, showAlert = 1,
                OnAccept = function() AP:StartItemBankSplit(keepForgeCopy) end,
            }
            _G.StaticPopup_Show("ATTUNEPARSER_IB_SPLIT")
            return true, "prompt"
        end
        return AP:StartItemBankSplit(keepForgeCopy)
    end

    function SS.onIBSplitRes(code, text)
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
                ibSplit.scheduledAt = now + 0.28
                splitDrv:Show()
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
        local ackCnt = tonumber(ibSplit.inFlightCount) or 1
        ibSplit.doneCount = (ibSplit.doneCount or 0) + ackCnt
        ibSplit.thrRetries = 0
        ibSplit.inFlightKind = nil
        ibSplit.inFlightGuid = nil
        ibSplit.inFlightGuids = nil
        ibSplit.inFlightCount = 0
        ibSplit.lastError = nil
        if ibSplit.running then
            ibSplit.pending = true
            ibSplit.scheduledAt = now + ((SS.ib and SS.ib.dspBatch) and 0.18 or 1.40)
            splitDrv:Show()
        end
        AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_IB_RES")
    end

    splitDrv:SetScript("OnUpdate", function(self, elapsed)
        self._acc = (self._acc or 0) + (elapsed or 0)
        if self._acc < 0.06 then return end
        self._acc = 0
        if not ibSplit.running or not ibSplit.pending then
            self:Hide()
            return
        end
        if GetTime() < (ibSplit.scheduledAt or 0) then
            return
        end
        ibSplit.pending = false
        AP:RunItemBankSplitStep()
    end)
end

---------------------------------------------------------------------------
-- 6. Valdris Auto-Upgrader + Item Picker + Alt-Click (Custom_ItemProgress)
---------------------------------------------------------------------------
do
    local math_floor, math_max = math.floor, math.max
    local tonumber, tostring, pairs, ipairs = tonumber, tostring, pairs, ipairs
    local SS = AP.serverSync
    local vp = SS.valdris
    local vpDrv = CreateFrame("Frame")
    vpDrv:Hide()
    local vpBar, vpPicker, vpSortMenu = nil, nil, nil

    local DEFAULT_PICK_ICON = (PS and PS.PrimeTex) and PS.PrimeTex("ii_forge", "Interface\\Icons\\INV_Hammer_20") or "Interface\\Icons\\INV_Hammer_20"
    local TIER_SHORT = {
        [1] = "Эпик (1)",
        [2] = "Легенд. (2)",
        [3] = "Титан (3)",
    }
    local FORGE_VIS = {
        [1] = { name = "Эпический",    short = "Эпик",    r = 0.733, g = 0.475, b = 0.910, hex = "ffbb79e8", blp = "Interface\\FrameXML\\Custom_Attune\\attune_epic" },
        [2] = { name = "Легендарный",  short = "Легенд.", r = 1.000, g = 0.500, b = 0.000, hex = "ffff8000", blp = "Interface\\FrameXML\\Custom_Attune\\attune_legendary" },
        [3] = { name = "Титанический", short = "Титан",   r = 0.000, g = 1.000, b = 0.800, hex = "ff00ffcc", blp = "Interface\\FrameXML\\Custom_Attune\\attune_titanic" },
    }
    local INV_ID_TO_LOC = {
        [1]  = "INVTYPE_HEAD",
        [2]  = "INVTYPE_NECK",
        [3]  = "INVTYPE_SHOULDER",
        [5]  = "INVTYPE_CHEST",
        [6]  = "INVTYPE_WAIST",
        [7]  = "INVTYPE_LEGS",
        [8]  = "INVTYPE_FEET",
        [9]  = "INVTYPE_WRIST",
        [10] = "INVTYPE_HAND",
        [11] = "INVTYPE_FINGER",
        [12] = "INVTYPE_TRINKET",
        [13] = "INVTYPE_WEAPON",
        [14] = "INVTYPE_SHIELD",
        [15] = "INVTYPE_RANGED",
        [16] = "INVTYPE_CLOAK",
        [17] = "INVTYPE_2HWEAPON",
        [20] = "INVTYPE_ROBE",
        [21] = "INVTYPE_WEAPONMAINHAND",
        [22] = "INVTYPE_WEAPONOFFHAND",
        [23] = "INVTYPE_HOLDABLE",
        [25] = "INVTYPE_THROWN",
        [26] = "INVTYPE_RANGEDRIGHT",
        [28] = "INVTYPE_RELIC",
    }
    local function ResolveBagForge(bag, slot, eid)
        local t = (bag and slot and AP.forgeBag and AP.forgeBag[bag]) and AP.forgeBag[bag][slot]
        if t == nil and bag == -1 and slot and AP.forgeEquip then
            t = AP.forgeEquip[38 + slot]
        end
        if t ~= nil then return tonumber(t) or 0 end
        return 0
    end
    local function ResolveEquipForge(invSlot, eid)
        if invSlot and AP.forgeEquip and AP.forgeEquip[invSlot] ~= nil then
            return tonumber(AP.forgeEquip[invSlot]) or 0
        end
        if invSlot and SS.ib and SS.ib.worn and SS.ib.worn[invSlot] ~= nil then
            return tonumber(SS.ib.worn[invSlot]) or 0
        end
        local pib = rawget(_G, "PRIME_ItemBank")
        if invSlot and type(pib) == "table" and type(pib.worn) == "table" and pib.worn[invSlot - 1] ~= nil then
            return tonumber(pib.worn[invSlot - 1]) or 0
        end
        if eid and AP.forgeByEntry and AP.forgeByEntry[eid] ~= nil then
            return tonumber(AP.forgeByEntry[eid]) or 0
        end
        return 0
    end
    local function ApplyForgeIconVisual(iconBox, forgeBadge, absChk, forgeTier, qual, isAbsorbed)
        local fv = forgeTier and FORGE_VIS[forgeTier]
        if iconBox and iconBox.SetBackdropBorderColor then
            if fv then
                iconBox:SetBackdropBorderColor(fv.r, fv.g, fv.b, 1)
            elseif qual and qual >= 2 and type(GetItemQualityColor) == "function" then
                local qr, qg, qb = GetItemQualityColor(qual)
                if qr then
                    iconBox:SetBackdropBorderColor(qr, qg, qb, 0.85)
                else
                    iconBox:SetBackdropBorderColor(0.45, 0.38, 0.22, 0.82)
                end
            else
                iconBox:SetBackdropBorderColor(0.45, 0.38, 0.22, 0.82)
            end
        end
        if forgeBadge then
            if fv and fv.blp then
                forgeBadge:SetTexture(fv.blp)
                forgeBadge:Show()
            else
                forgeBadge:Hide()
            end
        end
        if absChk then
            if isAbsorbed then absChk:Show() else absChk:Hide() end
        end
    end
    local EQUIP_SLOTS = {
        { id = 1,  label = "Голова" },
        { id = 2,  label = "Шея" },
        { id = 3,  label = "Плечи" },
        { id = 15, label = "Спина" },
        { id = 5,  label = "Грудь" },
        { id = 9,  label = "Запястья" },
        { id = 10, label = "Кисти" },
        { id = 6,  label = "Пояс" },
        { id = 7,  label = "Ноги" },
        { id = 8,  label = "Ступни" },
        { id = 11, label = "Кольцо 1" },
        { id = 12, label = "Кольцо 2" },
        { id = 13, label = "Аксессуар 1" },
        { id = 14, label = "Аксессуар 2" },
        { id = 16, label = "Правая рука" },
        { id = 17, label = "Левая рука" },
        { id = 18, label = "Дальний бой" },
    }

    -- Exact 855 Tier-9 / Tier-10 set items upgraded via separate set master (57 sets x 15 items)
    local MORKEL_SET_DEFS = {
        { id=843, cls="MAGE", fac="A", tier="T9", role="Боец", name="Регалии Кадгара", items={47748,47749,47750,47751,47752,47753,47754,47755,47756,47757,47758,47759,47760,47761,47762} },
        { id=844, cls="MAGE", fac="H", tier="T9", role="Боец", name="Регалии Солнечного Скитальца", items={47763,47764,47765,47766,47767,47768,47769,47770,47771,47772,47773,47774,47775,47776,47777} },
        { id=845, cls="WARLOCK", fac="H", tier="T9", role="Боец", name="Регалии Гул'дана", items={47793,47794,47795,47796,47797,47798,47799,47800,47801,47802,47803,47804,47805,47806,47807} },
        { id=846, cls="WARLOCK", fac="A", tier="T9", role="Боец", name="Регалии Кел'Тузада", items={47778,47779,47780,47781,47782,47783,47784,47785,47786,47787,47788,47789,47790,47791,47792} },
        { id=847, cls="PRIEST", fac="A", tier="T9", role="Лекарь", name="Облачение Велена", items={47914,47936,47980,47981,47982,47983,47984,47985,47986,47987,48029,48031,48033,48035,48037} },
        { id=848, cls="PRIEST", fac="H", tier="T9", role="Лекарь", name="Облачение Забры", items={48057,48058,48059,48060,48061,48062,48063,48064,48065,48066,48067,48068,48069,48070,48071} },
        { id=849, cls="PRIEST", fac="A", tier="T9", role="Тьма", name="Регалии Велена", items={48072,48073,48074,48075,48076,48077,48078,48079,48080,48081,48082,48083,48084,48085,48086} },
        { id=850, cls="PRIEST", fac="H", tier="T9", role="Тьма", name="Регалии Забры", items={48087,48088,48089,48090,48091,48092,48093,48094,48095,48096,48097,48098,48099,48100,48101} },
        { id=851, cls="DRUID", fac="A", tier="T9", role="Исцеление", name="Наряд Малфуриона", items={48102,48129,48130,48131,48132,48133,48134,48135,48136,48137,48138,48139,48140,48141,48142} },
        { id=852, cls="DRUID", fac="H", tier="T9", role="Исцеление", name="Наряд Рунического Тотема", items={48143,48144,48145,48146,48147,48148,48149,48150,48151,48152,48153,48154,48155,48156,48157} },
        { id=853, cls="DRUID", fac="A", tier="T9", role="Баланс", name="Регалии Малфуриона", items={48158,48159,48160,48161,48162,48163,48164,48165,48166,48167,48168,48169,48170,48171,48172} },
        { id=854, cls="DRUID", fac="H", tier="T9", role="Баланс", name="Регалии Рунического Тотема", items={48173,48174,48175,48176,48177,48178,48179,48180,48181,48182,48183,48184,48185,48186,48187} },
        { id=855, cls="DRUID", fac="A", tier="T9", role="Сила зверя", name="Броня Малфуриона", items={48203,48204,48205,48206,48207,48208,48209,48210,48211,48212,48213,48214,48215,48216,48217} },
        { id=856, cls="DRUID", fac="H", tier="T9", role="Сила зверя", name="Броня Рунического Тотема", items={48188,48189,48190,48191,48192,48193,48194,48195,48196,48197,48198,48199,48200,48201,48202} },
        { id=857, cls="ROGUE", fac="A", tier="T9", role="Боец", name="Броня ван Клифа", items={48218,48219,48220,48221,48222,48223,48224,48225,48226,48227,48228,48229,48230,48231,48232} },
        { id=858, cls="ROGUE", fac="H", tier="T9", role="Боец", name="Броня Гароны", items={48233,48234,48235,48236,48237,48238,48239,48240,48241,48242,48243,48244,48245,48246,48247} },
        { id=859, cls="HUNTER", fac="A", tier="T9", role="Боец", name="Броня Ветрокрылой", items={48250,48251,48252,48253,48254,48255,48256,48257,48258,48259,48260,48261,48262,48263,48264} },
        { id=860, cls="HUNTER", fac="H", tier="T9", role="Боец", name="Одеяние Ветрокрылой", items={48265,48266,48267,48268,48269,48270,48271,48272,48273,48274,48275,48276,48277,48278,48279} },
        { id=861, cls="SHAMAN", fac="A", tier="T9", role="Исцеление", name="Наряд Нобундо", items={48280,48281,48282,48283,48284,48285,48286,48287,48288,48289,48290,48291,48292,48293,48294} },
        { id=862, cls="SHAMAN", fac="H", tier="T9", role="Исцеление", name="Наряд Тралла", items={48295,48296,48297,48298,48299,48300,48301,48302,48303,48304,48305,48306,48307,48308,48309} },
        { id=863, cls="SHAMAN", fac="H", tier="T9", role="Стихии", name="Регалии Тралла", items={48326,48327,48328,48329,48330,48331,48332,48333,48334,48335,48336,48337,48338,48339,48340} },
        { id=864, cls="SHAMAN", fac="A", tier="T9", role="Стихии", name="Регалии Нобундо", items={48310,48312,48313,48314,48315,48316,48317,48318,48319,48320,48321,48322,48323,48324,48325} },
        { id=865, cls="SHAMAN", fac="A", tier="T9", role="Совершенствование", name="Броня Нобундо", items={48341,48342,48343,48344,48345,48346,48347,48348,48349,48350,48351,48352,48353,48354,48355} },
        { id=866, cls="SHAMAN", fac="H", tier="T9", role="Совершенствование", name="Броня Тралла", items={48356,48357,48358,48359,48360,48361,48362,48363,48364,48365,48366,48367,48368,48369,48370} },
        { id=867, cls="WARRIOR", fac="A", tier="T9", role="Боец", name="Броня Ринна", items={48371,48372,48373,48374,48375,48376,48377,48378,48379,48380,48381,48382,48383,48384,48385} },
        { id=868, cls="WARRIOR", fac="H", tier="T9", role="Боец", name="Броня Адского Крика", items={48386,48387,48388,48389,48390,48391,48392,48393,48394,48395,48396,48397,48398,48399,48400} },
        { id=869, cls="WARRIOR", fac="A", tier="T9", role="Защита", name="Латы Ринна", items={48429,48430,48433,48436,48445,48446,48447,48448,48449,48450,48451,48452,48453,48454,48455} },
        { id=870, cls="WARRIOR", fac="H", tier="T9", role="Защита", name="Латы Адского Крика", items={48456,48457,48458,48459,48460,48461,48462,48463,48464,48465,48466,48467,48468,48469,48470} },
        { id=871, cls="DEATHKNIGHT", fac="A", tier="T9", role="Боец", name="Броня Тассариана", items={48472,48474,48476,48478,48480,48481,48482,48483,48484,48485,48486,48487,48488,48489,48490} },
        { id=872, cls="DEATHKNIGHT", fac="H", tier="T9", role="Боец", name="Броня Кольтиры", items={48491,48492,48493,48494,48495,48496,48497,48498,48499,48500,48501,48502,48503,48504,48505} },
        { id=873, cls="DEATHKNIGHT", fac="A", tier="T9", role="Защита", name="Латы Тассариана", items={48529,48531,48533,48535,48537,48538,48539,48540,48541,48542,48543,48544,48545,48546,48547} },
        { id=874, cls="DEATHKNIGHT", fac="H", tier="T9", role="Защита", name="Латы Кольтиры", items={48548,48549,48550,48551,48552,48553,48554,48555,48556,48557,48558,48559,48560,48561,48562} },
        { id=875, cls="PALADIN", fac="A", tier="T9", role="Свет", name="Наряд Туралиона", items={48564,48566,48568,48572,48574,48575,48576,48577,48578,48579,48580,48581,48582,48583,48584} },
        { id=876, cls="PALADIN", fac="H", tier="T9", role="Свет", name="Наряд Лиадрин", items={48585,48586,48587,48588,48589,48590,48591,48592,48593,48594,48595,48596,48597,48598,48599} },
        { id=877, cls="PALADIN", fac="A", tier="T9", role="Воздаяние", name="Броня Туралиона", items={48602,48603,48604,48605,48606,48607,48608,48609,48610,48611,48612,48613,48614,48615,48616} },
        { id=878, cls="PALADIN", fac="H", tier="T9", role="Воздаяние", name="Броня Лиадрин", items={48617,48618,48619,48620,48621,48622,48623,48624,48625,48626,48627,48628,48629,48630,48631} },
        { id=879, cls="PALADIN", fac="A", tier="T9", role="Защита", name="Латы Туралиона", items={48632,48633,48634,48635,48636,48637,48638,48639,48640,48641,48642,48643,48644,48645,48646} },
        { id=880, cls="PALADIN", fac="H", tier="T9", role="Защита", name="Латы Лиадрин", items={48647,48648,48649,48650,48651,48652,48653,48654,48655,48656,48657,48658,48659,48660,48661} },
        { id=883, cls="MAGE", tier="T10", role="Боец", name="Регалии волшебника крови", items={50275,50276,50277,50278,50279,51155,51156,51157,51158,51159,51280,51281,51282,51283,51284} },
        { id=884, cls="WARLOCK", tier="T10", role="Боец", name="Регалии мрачного шабаша", items={50240,50241,50242,50243,50244,51205,51206,51207,51208,51209,51230,51231,51232,51233,51234} },
        { id=885, cls="PRIEST", tier="T10", role="Лекарь", name="Облачение послушника Багрового Легиона", items={50765,50766,50767,50768,50769,51175,51176,51177,51178,51179,51260,51261,51262,51263,51264} },
        { id=886, cls="PRIEST", tier="T10", role="Тьма", name="Регалии послушника Багрового Легиона", items={50391,50392,50393,50394,50396,51180,51181,51182,51183,51184,51255,51256,51257,51258,51259} },
        { id=887, cls="DRUID", tier="T10", role="Исцеление", name="Плеточные одеяния", items={50106,50107,50108,50109,50113,51135,51136,51137,51138,51139,51300,51301,51302,51303,51304} },
        { id=888, cls="DRUID", tier="T10", role="Баланс", name="Плеточные регалии", items={50819,50820,50821,50822,50823,51145,51146,51147,51148,51149,51290,51291,51292,51293,51294} },
        { id=889, cls="DRUID", tier="T10", role="Сила зверя", name="Плеточная броня", items={50824,50825,50826,50827,50828,51140,51141,51142,51143,51144,51295,51296,51297,51298,51299} },
        { id=890, cls="ROGUE", tier="T10", role="Боец", name="Броня теневого клинка", items={50087,50088,50089,50090,50105,51185,51186,51187,51188,51189,51250,51251,51252,51253,51254} },
        { id=891, cls="HUNTER", tier="T10", role="Боец", name="Броня ан'кахарского охотника", items={50114,50115,50116,50117,50118,51150,51151,51152,51153,51154,51285,51286,51287,51288,51289} },
        { id=892, cls="SHAMAN", tier="T10", role="Исцеление", name="Одеяния ледяной ведьмы", items={50835,50836,50837,50838,50839,51190,51191,51192,51193,51194,51245,51246,51247,51248,51249} },
        { id=893, cls="SHAMAN", tier="T10", role="Стихии", name="Регалии ледяной ведьмы", items={50841,50842,50843,50844,50845,51200,51201,51202,51203,51204,51235,51236,51237,51238,51239} },
        { id=894, cls="SHAMAN", tier="T10", role="Совершенствование", name="Броня ледяной ведьмы", items={50830,50831,50832,50833,50834,51195,51196,51197,51198,51199,51240,51241,51242,51243,51244} },
        { id=895, cls="WARRIOR", tier="T10", role="Боец", name="Броня имирьярского повелителя", items={50078,50079,50080,50081,50082,51210,51211,51212,51213,51214,51225,51226,51227,51228,51229} },
        { id=896, cls="WARRIOR", tier="T10", role="Защита", name="Латы имирьярского повелителя", items={50846,50847,50848,50849,50850,51215,51216,51217,51218,51219,51220,51221,51222,51223,51224} },
        { id=897, cls="DEATHKNIGHT", tier="T10", role="Боец", name="Броня повелителя Плети", items={50094,50095,50096,50097,50098,51125,51126,51127,51128,51129,51310,51311,51312,51313,51314} },
        { id=898, cls="DEATHKNIGHT", tier="T10", role="Защита", name="Латы повелителя Плети", items={50853,50854,50855,50856,50857,51130,51131,51132,51133,51134,51305,51306,51307,51308,51309} },
        { id=899, cls="PALADIN", tier="T10", role="Свет", name="Одеяния клятвы Свету", items={50865,50866,50867,50868,50869,51165,51166,51167,51168,51169,51270,51271,51272,51273,51274} },
        { id=900, cls="PALADIN", tier="T10", role="Воздаяние", name="Броня клятвы Свету", items={50324,50325,50326,50327,50328,51160,51161,51162,51163,51164,51275,51276,51277,51278,51279} },
        { id=901, cls="PALADIN", tier="T10", role="Защита", name="Латы клятвы Свету", items={50860,50861,50862,50863,50864,51170,51171,51172,51173,51174,51265,51266,51267,51268,51269} },
    }
    local MORKEL_ITEMS = {}
    for _, sd in ipairs(MORKEL_SET_DEFS) do
        for _, eid in ipairs(sd.items) do
            MORKEL_ITEMS[eid] = true
        end
    end
    AP.MORKEL_SETS = MORKEL_SET_DEFS
    AP.MORKEL_ITEMS = MORKEL_ITEMS

    function AP:IsMorKelItem(eid)
        eid = AP.ExtractItemId and AP.ExtractItemId(eid) or tonumber(eid)
        if not eid then return false end
        if MORKEL_ITEMS[eid] then return true end
        local db = rawget(_G, "AttuneParserDB")
        local ks = type(db) == "table" and db.valdrisKnownSkip
        return (type(ks) == "table" and ks[eid] == 21) and true or false
    end

    local function GetValdrisKnownSkip(eid)
        if not eid then return nil end
        local db = rawget(_G, "AttuneParserDB")
        local ks = type(db) == "table" and db.valdrisKnownSkip
        return type(ks) == "table" and ks[eid] or nil
    end

    local function SaveValdrisKnownSkip(eid, st)
        if not eid or eid <= 0 or not st then return end
        local db = rawget(_G, "AttuneParserDB")
        if type(db) == "table" then
            db.valdrisKnownSkip = db.valdrisKnownSkip or {}
            db.valdrisKnownSkip[eid] = st
        end
    end

    local function IsMorKelOrNoRuleItem(eid)
        if not eid or eid <= 0 then return true, "no_rule" end
        local ks = GetValdrisKnownSkip(eid)
        if ks == 21 or MORKEL_ITEMS[eid] then return true, "morkel" end
        if ks == 9 or ks == 10 or (eid >= 1702000 and eid <= 1702999) then return true, "no_rule" end
        return false, nil
    end

    local refundScanTip = nil
    local function EnsureRefundScanTip()
        if refundScanTip then return refundScanTip end
        if type(CreateFrame) ~= "function" then return nil end
        refundScanTip = CreateFrame("GameTooltip", "AP_ValdrisRefundScanTip", UIParent, "GameTooltipTemplate")
        return refundScanTip
    end

    local function ParseDurationFromText(low)
        local h = tonumber(low:match("(%d+)%s*ч")) or tonumber(low:match("(%d+)%s*hr")) or tonumber(low:match("(%d+)%s*hour")) or 0
        local m = tonumber(low:match("(%d+)%s*мин")) or tonumber(low:match("(%d+)%s*min")) or 0
        local s = tonumber(low:match("(%d+)%s*сек")) or tonumber(low:match("(%d+)%s*sec")) or 0
        local total = h * 3600 + m * 60 + s
        if total <= 0 then total = 60 end
        return total
    end

    local function ParseRefundDurationSec(txt)
        if type(txt) ~= "string" or txt == "" then return 0 end
        local clean = txt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        local low = AP.Norm and AP.Norm(clean) or clean:lower()
        local isRefund = low:find("вернуть торговц", 1, true)
            or low:find("срок возврата", 1, true)
            or low:find("sell this item to a vendor within", 1, true)
        if not isRefund and type(_G.REFUND_TIME_REMAINING) == "string" and _G.REFUND_TIME_REMAINING ~= "" then
            local pfx = _G.REFUND_TIME_REMAINING:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^(.-)%%s")
            if pfx and #pfx >= 8 then
                local pNorm = AP.Norm and AP.Norm(pfx) or pfx:lower()
                if pNorm ~= "" and low:find(pNorm, 1, true) then isRefund = true end
            end
        end
        if not isRefund then return 0 end
        return ParseDurationFromText(low)
    end

    local function ParseTradeDurationSec(txt)
        if type(txt) ~= "string" or txt == "" then return 0 end
        local clean = txt:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        local low = AP.Norm and AP.Norm(clean) or clean:lower()
        local isTrade = low:find("передать этот предмет", 1, true)
            or low:find("можно передать", 1, true)
            or low:find("trade this item with players", 1, true)
        if not isTrade and type(_G.BIND_TRADE_TIME_REMAINING) == "string" and _G.BIND_TRADE_TIME_REMAINING ~= "" then
            local pfx = _G.BIND_TRADE_TIME_REMAINING:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):match("^(.-)%%s")
            if pfx and #pfx >= 8 then
                local pNorm = AP.Norm and AP.Norm(pfx) or pfx:lower()
                if pNorm ~= "" and low:find(pNorm, 1, true) then isTrade = true end
            end
        end
        if not isTrade then return 0 end
        return ParseDurationFromText(low)
    end

    local function FormatRefundRemShort(sec)
        sec = tonumber(sec) or 0
        if sec <= 0 then return nil end
        if sec >= 3600 then
            local h = math_floor(sec / 3600)
            local m = math_floor((sec % 3600) / 60)
            return (m > 0) and string.format("%dч %dм", h, m) or string.format("%dч", h)
        elseif sec >= 60 then
            return string.format("%dм", math.ceil(sec / 60))
        end
        return "<1м"
    end

    -- Unified single-pass tooltip lock scanner shared by Valdris (refund) and ItemBank Auto-Put (refund + raid trade)
    local function ScanSlotTimedLock(bag, slot, invSlot, link, eid)
        local now = (type(GetTime) == "function" and GetTime()) or 0
        vp.refundBlocked = vp.refundBlocked or {}
        local locKey = invSlot and ("eq:" .. invSlot) or ((bag ~= nil and slot ~= nil) and ("b:" .. bag .. ":" .. slot) or nil)
        local rec = locKey and vp.refundBlocked[locKey] or nil
        if rec then
            if link and rec.link and rec.link ~= link then
                vp.refundBlocked[locKey] = nil
                rec = nil
            elseif now > 0 and (rec.checkAt or 0) > now then
                return rec, now, locKey, true
            end
        end

        local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
            or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
        if locKey and not inC then
            local tip = EnsureRefundScanTip()
            if tip then
                tip:SetOwner(UIParent, "ANCHOR_NONE")
                tip:ClearLines()
                local ok = false
                if invSlot and type(tip.SetInventoryItem) == "function" then
                    ok = pcall(tip.SetInventoryItem, tip, "player", invSlot)
                elseif bag ~= nil and slot ~= nil and type(tip.SetBagItem) == "function" then
                    ok = pcall(tip.SetBagItem, tip, bag, slot)
                end
                local refundSec, tradeSec = 0, 0
                if ok then
                    local nL = (type(tip.NumLines) == "function" and tip:NumLines()) or 0
                    for i = 2, nL do
                        local fs = _G["AP_ValdrisRefundScanTipTextLeft" .. i]
                        local txt = (fs and type(fs.GetText) == "function" and fs:GetText()) or (tip.lines and tip.lines[i]) or nil
                        if txt and txt ~= "" then
                            if refundSec == 0 then
                                local rs = ParseRefundDurationSec(txt)
                                if rs > 0 then refundSec = rs end
                            end
                            if tradeSec == 0 then
                                local ts = ParseTradeDurationSec(txt)
                                if ts > 0 then tradeSec = ts end
                            end
                            if refundSec > 0 and tradeSec > 0 then break end
                        end
                    end
                end
                tip:Hide()
                local maxSec = math_max(refundSec, tradeSec)
                local newRec = {
                    link = link,
                    eid = eid,
                    untilAt = (refundSec > 0) and (now + refundSec) or 0,
                    refundUntil = (refundSec > 0) and (now + refundSec) or 0,
                    tradeUntil = (tradeSec > 0) and (now + tradeSec) or 0,
                    checkAt = now + ((maxSec > 0) and math.min(maxSec, 15) or 3),
                }
                vp.refundBlocked[locKey] = newRec
                if refundSec <= 0 and eid and vp.refundBlockedByEntry then
                    vp.refundBlockedByEntry[eid] = nil
                end
                return newRec, now, locKey, true
            end
        end

        return rec, now, locKey, false
    end

    function AP:GetItemRefundRemaining(bag, slot, invSlot, link, eid)
        local rec, now, locKey, scanned = ScanSlotTimedLock(bag, slot, invSlot, link, eid)
        local rUntil = rec and (rec.refundUntil or rec.untilAt or 0) or 0
        if rUntil > now then
            local rem = math.ceil(rUntil - now)
            return true, rem, FormatRefundRemShort(rem)
        end
        if scanned then
            return false, 0, nil
        end
        if eid and vp.refundBlockedByEntry and vp.refundBlockedByEntry[eid] then
            local be = vp.refundBlockedByEntry[eid]
            if (be.untilAt or 0) > now and (not locKey) then
                local rem = math.ceil(be.untilAt - now)
                return true, rem, FormatRefundRemShort(rem)
            elseif (be.untilAt or 0) <= now then
                vp.refundBlockedByEntry[eid] = nil
            end
        end
        return false, 0, nil
    end

    function AP:GetItemBankLockRemaining(bag, slot, link, eid)
        local rec, now = ScanSlotTimedLock(bag, slot, nil, link, eid)
        if rec then
            local rUntil = rec.refundUntil or rec.untilAt or 0
            local tUntil = rec.tradeUntil or 0
            if rUntil > now and rUntil >= tUntil then
                local rem = math.ceil(rUntil - now)
                return true, rem, FormatRefundRemShort(rem), "refund"
            elseif tUntil > now then
                local rem = math.ceil(tUntil - now)
                return true, rem, FormatRefundRemShort(rem), "trade"
            end
        end
        return false, 0, nil, nil
    end

    function AP:MarkItemBankLockBlocked(bag, slot, link, eid, kind)
        local now = (type(GetTime) == "function" and GetTime()) or 0
        vp.refundBlocked = vp.refundBlocked or {}
        local locKey = (bag ~= nil and slot ~= nil) and ("b:" .. bag .. ":" .. slot) or nil
        if locKey then vp.refundBlocked[locKey] = nil end
        local isLk, remSec = AP:GetItemBankLockRemaining(bag, slot, link, eid)
        if isLk and remSec and remSec > 0 then
            return remSec
        end
        remSec = 180
        if locKey then
            local isTrade = (kind == "trade")
            vp.refundBlocked[locKey] = {
                link = link,
                eid = eid,
                untilAt = isTrade and 0 or (now + remSec),
                refundUntil = isTrade and 0 or (now + remSec),
                tradeUntil = isTrade and (now + remSec) or 0,
                checkAt = now + 20,
            }
        end
        return remSec
    end

    local function MarkValdrisRefundBlocked(bag, slot, invSlot, link, eid)
        local now = (type(GetTime) == "function" and GetTime()) or 0
        vp.refundBlocked = vp.refundBlocked or {}
        vp.refundBlockedByEntry = vp.refundBlockedByEntry or {}
        local locKey = invSlot and ("eq:" .. invSlot) or ((bag ~= nil and slot ~= nil) and ("b:" .. bag .. ":" .. slot) or nil)
        if locKey then vp.refundBlocked[locKey] = nil end
        local isRef, remSec, lbl = AP:GetItemRefundRemaining(bag, slot, invSlot, link, eid)
        if not isRef or remSec <= 0 then
            remSec = 90
            lbl = FormatRefundRemShort(remSec)
            if locKey then
                vp.refundBlocked[locKey] = { link = link, eid = eid, untilAt = now + remSec, refundUntil = now + remSec, tradeUntil = 0, checkAt = now + 15 }
            end
        end
        if eid and eid > 0 then
            vp.refundBlockedByEntry[eid] = { untilAt = now + remSec }
        end
        return remSec, lbl
    end

    local function ParseIProgCostInfo(raw)
        if type(raw) ~= "string" or raw == "" then return nil, false, false end
        local list = {}
        local anyZero = false
        local anyShort = false
        for part in raw:gmatch("[^|]+") do
            local en, need, have = strsplit(",", part)
            en, need, have = tonumber(en), tonumber(need) or 0, tonumber(have) or 0
            if en and need > 0 then
                list[#list + 1] = { entry = en, need = need, have = have }
                if have < need then
                    anyShort = true
                    if have <= 0 then anyZero = true end
                end
            end
        end
        return list, anyShort, anyZero
    end

    local RefreshValdrisBar, RefreshValdrisPicker, RefreshValdrisRunningBtn

    local function SendIProgSrv(prefix, body)
        if type(AP.SendPrimeMessage) == "function" then
            return AP.SendPrimeMessage(prefix, body or "")
        end
        if type(SendServerMessage) == "function" then
            return pcall(SendServerMessage, prefix, body or "")
        end
        return SendAddonWhisp(prefix, body or "")
    end

    local function IsValdrisFrameOpen()
        local f = rawget(_G, "ItemProgressFrame")
        return (type(f) == "table" and type(f.IsShown) == "function" and f:IsShown()) and true or false
    end

    local function IsValdrisDispTabOpen()
        local f = rawget(_G, "ItemProgressFrame")
        local d = f and f.DispLeftInset
        return (type(d) == "table" and type(d.IsShown) == "function" and d:IsShown()) and true or false
    end

    local function IsItemBankOpen()
        local pib = rawget(_G, "PRIME_ItemBank")
        if type(pib) == "table" and type(pib.F) == "table" and type(pib.F.IsShown) == "function" and pib.F:IsShown() then
            return true
        end
        local ibf = rawget(_G, "PrimeItemBankFrame")
        return (type(ibf) == "table" and type(ibf.IsShown) == "function" and ibf:IsShown()) and true or false
    end

    local function IsPlayerBusyCombatOrDead()
        local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
            or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
        if inC then return true, "combat" end
        if type(UnitIsDeadOrGhost) == "function" and UnitIsDeadOrGhost("player") then
            return true, "dead"
        end
        return false, nil
    end

    local function NormalizeIProgBagSlot(bag, slot)
        bag, slot = tonumber(bag), tonumber(slot)
        if not bag or not slot then return nil, nil end
        if bag == 255 then
            return 0, (slot >= 23) and (slot - 22) or slot
        elseif bag >= 19 and bag <= 22 then
            return bag - 18, slot + 1
        end
        return bag, slot
    end

    local function FindFreeNormalBagSlot()
        for bag = 0, 4 do
            local allow = true
            if bag > 0 and type(GetContainerNumFreeSlots) == "function" then
                local free, fam = GetContainerNumFreeSlots(bag)
                if free ~= nil then
                    allow = (free > 0) and ((tonumber(fam) or 0) == 0)
                end
            end
            if allow then
                local nSlots = (type(GetContainerNumSlots) == "function" and GetContainerNumSlots(bag)) or 0
                for slot = 1, nSlots do
                    if not (type(GetContainerItemLink) == "function" and GetContainerItemLink(bag, slot)) then
                        return bag, slot
                    end
                end
            end
        end
        return nil, nil
    end

    local function ClearCursorSafe()
        if type(CursorHasItem) == "function" and CursorHasItem() and type(ClearCursor) == "function" then
            ClearCursor()
        elseif type(ClearCursor) == "function" then
            ClearCursor()
        end
    end

    local function CropText(s, maxChars)
        s = tostring(s or "")
        if s == "" then return "" end
        maxChars = tonumber(maxChars) or 32
        local total, cutByte = 0, #s
        local limit = (maxChars > 3) and (maxChars - 2) or maxChars
        local i, len = 1, #s
        while i <= len do
            local b = s:byte(i)
            local cl = 1
            if b >= 240 then cl = 4
            elseif b >= 224 then cl = 3
            elseif b >= 192 then cl = 2 end
            if i + cl - 1 > len then break end
            total = total + 1
            if total == limit then cutByte = i + cl - 1 end
            i = i + cl
        end
        if total <= maxChars then return s end
        if limit <= 0 then return ".." end
        return s:sub(1, cutByte) .. ".."
    end

    function AP:GetValdrisMaxTier()
        local t = tonumber(AP:GetSetting("valdrisMaxTier")) or 3
        if t < 1 then t = 1 elseif t > 3 then t = 3 end
        return math_floor(t)
    end

    function AP:SetValdrisMaxTier(tier)
        local t = math_floor(tonumber(tier) or 3)
        if t < 1 then t = 1 elseif t > 3 then t = 3 end
        AP:SetSetting("valdrisMaxTier", t)
        vp.skip = {}
        vp.blockedByTier = {}
        vp.blockedRules = {}
        vp.absorbedMaxSession = {}
        vp.readyInfo = {}
        if RefreshValdrisBar then RefreshValdrisBar() end
        if RefreshValdrisPicker then RefreshValdrisPicker() end
        AP:Fire("SERVER_SYNC_UPDATED", "VALDRIS_TIER")
        return t
    end

    function AP:CycleValdrisMaxTier()
        local cur = AP:GetValdrisMaxTier()
        local nxt = (cur >= 3) and 1 or (cur + 1)
        return AP:SetValdrisMaxTier(nxt)
    end

    function AP:SetValdrisAutoOpen(on)
        local val = (on == true)
        AP:SetSetting("valdrisAutoOpen", val)
        if RefreshValdrisBar then RefreshValdrisBar() end
        return val
    end

    function AP:SetValdrisIncludeEquipped(on)
        local val = (on == true)
        AP:SetSetting("valdrisIncludeEquipped", val)
        vp.skip = {}
        vp.blockedByTier = {}
        vp.blockedRules = {}
        if RefreshValdrisBar then RefreshValdrisBar() end
        if RefreshValdrisPicker then RefreshValdrisPicker() end
        AP:Fire("SERVER_SYNC_UPDATED", "VALDRIS_EQUIPPED")
        return val
    end

    function AP:SetValdrisIncludeBank(on)
        local val = (on == true)
        AP:SetSetting("valdrisIncludeBank", val)
        vp.skip = {}
        vp.blockedByTier = {}
        vp.blockedRules = {}
        vp.bankSpaceFull = false
        if RefreshValdrisBar then RefreshValdrisBar() end
        if RefreshValdrisPicker then RefreshValdrisPicker() end
        AP:Fire("SERVER_SYNC_UPDATED", "VALDRIS_BANK")
        return val
    end

    local VALDRIS_SORT_MODES = {
        {
            key = "default",
            btnLabel = "Сорт: По умолч.",
            menuLabel = "По умолчанию (тир -> макс. ilvl)",
            desc = "Сначала меньший тир ковки (0 -> 1 -> 2), внутри тира выше ilvl.",
            spec = { { "forge", true }, { "ilvl", false }, { "qual", false }, { "coreStats", false } },
        },
        {
            key = "worst",
            btnLabel = "Сорт: Худш -> Лучш",
            menuLabel = "Худшие сначала (зел -> синь -> мал. ilvl)",
            desc = "От худшего к лучшему: зелёнка -> синька -> эпик, ниже ilvl и меньше статов. Дешевле ковка и быстрее чистит сумки.",
            spec = { { "qual", true }, { "ilvl", true }, { "coreStats", true }, { "forge", true } },
        },
        {
            key = "ilvl_asc",
            btnLabel = "Сорт: ilvl мин ->+",
            menuLabel = "По ilvl: меньше -> больше",
            desc = "Сначала предметы с самым низким уровнем (ilvl), затем выше.",
            spec = { { "ilvl", true }, { "qual", true }, { "coreStats", true }, { "forge", true } },
        },
        {
            key = "ilvl_desc",
            btnLabel = "Сорт: ilvl макс ->-",
            menuLabel = "По ilvl: больше -> меньше",
            desc = "Сначала предметы с самым высоким уровнем (ilvl), затем ниже.",
            spec = { { "ilvl", false }, { "qual", false }, { "coreStats", false }, { "forge", true } },
        },
        {
            key = "qual_desc",
            btnLabel = "Сорт: Кач. макс ->-",
            menuLabel = "По качеству: эпик/легенд -> зелен",
            desc = "Сначала легендарные и эпические, затем редкие и необычные (зелёные).",
            spec = { { "qual", false }, { "ilvl", false }, { "coreStats", false }, { "forge", true } },
        },
        {
            key = "stats_asc",
            btnLabel = "Сорт: Статы мин ->+",
            menuLabel = "По статам: меньше -> больше",
            desc = "Сначала предметы с наименьшей суммой базовых характеристик.",
            spec = { { "coreStats", true }, { "ilvl", true }, { "qual", true }, { "forge", true } },
        },
        {
            key = "stats_desc",
            btnLabel = "Сорт: Статы макс ->-",
            menuLabel = "По статам: больше -> меньше",
            desc = "Сначала предметы с наибольшей суммой базовых характеристик.",
            spec = { { "coreStats", false }, { "ilvl", false }, { "qual", false }, { "forge", true } },
        },
    }
    local VALDRIS_SORT_MAP = {}
    for idx, sm in ipairs(VALDRIS_SORT_MODES) do
        sm.index = idx
        VALDRIS_SORT_MAP[sm.key] = sm
    end
    local VALDRIS_SORT_ALIASES = {
        def = "default",
        tier = "default",
        bad = "worst",
        cheap = "worst",
        qual_asc = "worst",
        ["qual+"] = "worst",
        ["qual-"] = "qual_desc",
        ["ilvl+"] = "ilvl_asc",
        ["ilvl-"] = "ilvl_desc",
        ["stats+"] = "stats_asc",
        ["stats-"] = "stats_desc",
    }

    local function NormalizeValdrisSortMode(mode)
        if type(mode) ~= "string" then return "default" end
        local low = mode:lower():gsub("^%s+", ""):gsub("%s+$", "")
        if VALDRIS_SORT_MAP[low] then return low end
        return VALDRIS_SORT_ALIASES[low] or "default"
    end

    local function GetValdrisSortDef(mode)
        return VALDRIS_SORT_MAP[NormalizeValdrisSortMode(mode)] or VALDRIS_SORT_MODES[1]
    end

    local function ResolveValdrisSortMeta(eid, sfx, link, qHint, ilvlHint)
        local q = tonumber(qHint)
        local il = tonumber(ilvlHint)
        local cKey = eid and (eid .. ":" .. (tonumber(sfx) or 0)) or nil
        local cached = cKey and vp.sortMetaCache and vp.sortMetaCache[cKey] or nil
        if cached then
            return (q and q > 0) and q or cached.q, (il and il > 0) and il or cached.il, cached.cs
        end
        local rec = (eid and type(AP.ParseItemRecord) == "function") and AP.ParseItemRecord(eid) or nil
        if (not q or q <= 0) and rec and (rec.quality or 0) > 0 then
            q = rec.quality
        end
        if (not il or il <= 0) and rec and (rec.ilvl or 0) > 0 then
            il = rec.ilvl
        end
        local coreSum = 0
        if eid and type(AP.GetItemStats) == "function" then
            local arg = (sfx and sfx ~= 0 and link) and link or (sfx or 0)
            local _, cs = AP:GetItemStats(eid, arg)
            coreSum = tonumber(cs) or 0
        elseif rec and rec.coreSum then
            coreSum = tonumber(rec.coreSum) or 0
        end
        q = q or 0
        il = il or 0
        if cKey and (il > 0 or coreSum > 0) then
            vp.sortMetaCache = vp.sortMetaCache or {}
            vp.sortMetaCache[cKey] = { q = q, il = il, cs = coreSum }
        end
        return q, il, coreSum
    end

    local function CompareValdrisItems(a, b, mode)
        local spec = GetValdrisSortDef(mode).spec
        for i = 1, #spec do
            local k, asc = spec[i][1], spec[i][2]
            local va = tonumber(a[k]) or 0
            local vb = tonumber(b[k]) or 0
            if va ~= vb then
                if asc then return va < vb end
                return va > vb
            end
        end
        return nil
    end

    function AP:GetValdrisSort()
        return NormalizeValdrisSortMode(AP:GetSetting("valdrisSort"))
    end

    function AP:GetValdrisSortInfo(mode)
        return GetValdrisSortDef(mode or AP:GetValdrisSort())
    end

    function AP:GetValdrisSortModes()
        return VALDRIS_SORT_MODES
    end

    function AP:SetValdrisSort(mode)
        local key = NormalizeValdrisSortMode(mode)
        AP:SetSetting("valdrisSort", key)
        if vpPicker then vpPicker.offset = 0 end
        if RefreshValdrisBar then RefreshValdrisBar() end
        if RefreshValdrisPicker then RefreshValdrisPicker() end
        AP:Fire("SERVER_SYNC_UPDATED", "VALDRIS_SORT")
        return key
    end

    function AP:CycleValdrisSort(step)
        local cur = GetValdrisSortDef(AP:GetValdrisSort())
        local n = #VALDRIS_SORT_MODES
        local idx = ((cur.index or 1) - 1 + (tonumber(step) or 1)) % n + 1
        return AP:SetValdrisSort(VALDRIS_SORT_MODES[idx].key)
    end

    local function EvalItemForValdris(eid, sfx, bagForge, wantMax, link, equipLoc, bag, slot, invSlot, isBank)
        if not eid or eid <= 0 or (eid >= 1702000 and eid <= 1702999) then
            return false, "no_rule"
        end
        local skipSet, skipWhy = IsMorKelOrNoRuleItem(eid, link, equipLoc, bag, slot, invSlot)
        if skipSet then
            return false, skipWhy or "morkel"
        end
        if type(AP.IsItemBlacklisted) == "function" and AP:IsItemBlacklisted(eid, bagForge) then
            return false, "blacklist"
        end
        if bagForge >= wantMax then
            return false, "max_tier"
        end
        if vp.absorbedMaxSession and vp.absorbedMaxSession[eid .. ":" .. (tonumber(sfx) or 0)] then
            return false, "max_tier"
        end
        if vp.blockedRules and vp.ruleByItem then
            local knownRule = vp.ruleByItem[eid .. ":" .. bagForge]
            if knownRule and vp.blockedRules[knownRule] then
                return false, "no_res"
            end
        end
        if not isBank then
            local isRef, _, refLbl = AP:GetItemRefundRemaining(bag, slot, invSlot, link, eid)
            if isRef then
                return false, "refund_timer", refLbl
            end
        end
        local fnSrv = rawget(_G, "CustomAttuneItemStatus")
        local curDone, nextOpen = false, true
        if type(fnSrv) == "function" then
            local ok, done, cant, _, attun = pcall(fnSrv, eid, bagForge, sfx)
            if ok and attun == false then
                return false, "no_attune"
            elseif ok and attun ~= nil then
                curDone = (done == true) and (not cant)
                if curDone then
                    local okM, doneM = pcall(fnSrv, eid, wantMax, sfx)
                    if okM and doneM == true then nextOpen = false end
                end
            end
        elseif type(AP.GetItemServerStatus) == "function" then
            local st = AP:GetItemServerStatus(eid, link or ("item:" .. eid))
            if st and (st.doneTier or -1) >= bagForge and not st.isCompleted then
                curDone = true
                if (st.doneTier or -1) >= wantMax then nextOpen = false end
            end
        end
        if not curDone then return false, "unabsorbed" end
        if not nextOpen then return false, "max_tier" end
        return true, "ready"
    end

    local function MakeBagCand(bag, slot, invSlot, link, eid, sfx, bagForge, qHint, ilvlHint, name, ibGuid)
        local qual, ilvl, coreStats = ResolveValdrisSortMeta(eid, sfx, link, qHint, ilvlHint)
        return {
            bag = bag,
            slot = slot,
            invSlot = invSlot,
            ibGuid = ibGuid,
            isEquipped = (invSlot ~= nil),
            isBank = (ibGuid ~= nil),
            link = link,
            eid = eid,
            entry = eid,
            sfx = sfx,
            forge = bagForge,
            qual = qual,
            ilvl = ilvl,
            coreStats = coreStats,
            name = name or ("#" .. eid),
            key = ibGuid and ("ib:" .. ibGuid .. ":" .. bagForge)
                  or (invSlot and ("eq:" .. invSlot .. ":" .. link .. ":" .. bagForge)
                  or (bag .. ":" .. slot .. ":" .. link .. ":" .. bagForge)),
        }
    end

    local function TryWarmValdrisItem(eid, seenWarm, slotLocs)
        if not eid or eid <= 0 then return seenWarm, false end
        if IsMorKelOrNoRuleItem(eid) then return seenWarm, false end
        if type(AP.ParseItemRecord) == "function" then
            local rec = AP.ParseItemRecord(eid)
            if rec and rec.statsKnown then
                local loc = INV_ID_TO_LOC[rec.inv or 0]
                if not loc or not slotLocs[loc] or (tonumber(rec.quality) or 0) < 2 then
                    return seenWarm, false
                end
            end
        end
        vp.warmAttempts = vp.warmAttempts or {}
        local tries = vp.warmAttempts[eid] or 0
        if tries >= 4 then
            return seenWarm, false
        end
        if seenWarm < 40 and SS._ibWarmCache then
            vp.warmAttempts[eid] = tries + 1
            seenWarm = seenWarm + 1
            SS._ibWarmCache("item:" .. eid)
        end
        return seenWarm, true
    end

    function AP:GetValdrisCandidates(maxTierOverride, sortModeOverride)
        local wantMax = maxTierOverride and math_floor(tonumber(maxTierOverride) or 3) or AP:GetValdrisMaxTier()
        if wantMax < 1 then wantMax = 1 elseif wantMax > 3 then wantMax = 3 end
        local sortMode = sortModeOverride and NormalizeValdrisSortMode(sortModeOverride) or AP:GetValdrisSort()
        local incEq = (AP:GetSetting("valdrisIncludeEquipped") == true)
        local incBank = (AP:GetSetting("valdrisIncludeBank") ~= false)
        local slotLocs = SS._ibSlotLocs or {}
        local out, totalEligible = {}, 0
        local seenWarm, needsWarm = 0, false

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
                        if eid and eid > 0 and (eid < 1702000 or eid > 1702999) then
                            local bagForge = ResolveBagForge(bag, slot, eid)
                            if bagForge < wantMax then
                                local name, _, q, ilvl, _, _, _, _, equipLoc
                                if type(GetItemInfo) == "function" then
                                    name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(link)
                                    if not equipLoc or equipLoc == "" then
                                        name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(eid)
                                    end
                                end
                                if not equipLoc or equipLoc == "" then
                                    local didNeed
                                    seenWarm, didNeed = TryWarmValdrisItem(eid, seenWarm, slotLocs)
                                    if didNeed then needsWarm = true end
                                elseif slotLocs[equipLoc] and (tonumber(q) or 0) >= 2 then
                                    local sfx = AP.ExtractSuffix and AP.ExtractSuffix(link) or 0
                                    if EvalItemForValdris(eid, sfx, bagForge, wantMax, link, equipLoc, bag, slot, nil) then
                                        totalEligible = totalEligible + 1
                                        local cand = MakeBagCand(bag, slot, nil, link, eid, sfx, bagForge, q, ilvl, name, nil)
                                        if not vp.skip[cand.key] and not vp.blockedByTier[bagForge + 1] then
                                            out[#out + 1] = cand
                                        end
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if incBank and type(SS._ibGetItems) == "function" then
            local ibItems = SS._ibGetItems()
            for _, it in ipairs(ibItems) do
                if type(it) == "table" and it.guid and (it.entry or it.link) then
                    local eid = tonumber(it.entry) or (AP.ExtractItemId and AP.ExtractItemId(it.link))
                    if eid and eid > 0 and not IsMorKelOrNoRuleItem(eid) then
                        local fTier = tonumber(it.forge) or (AP.forgeByEntry and AP.forgeByEntry[eid]) or 0
                        if fTier < wantMax then
                            local lk = it.link or ("item:" .. eid)
                            local name, _, q, ilvl, _, _, _, _, equipLoc
                            if type(GetItemInfo) == "function" then
                                name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(lk)
                                if not equipLoc or equipLoc == "" then
                                    name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(eid)
                                end
                            end
                            if not equipLoc or equipLoc == "" then
                                local didNeed
                                seenWarm, didNeed = TryWarmValdrisItem(eid, seenWarm, slotLocs)
                                if didNeed then needsWarm = true end
                            elseif slotLocs[equipLoc] and (tonumber(q) or 0) >= 2 then
                                local sfx = tonumber(it.suffix) or (AP.ExtractSuffix and AP.ExtractSuffix(lk)) or 0
                                if EvalItemForValdris(eid, sfx, fTier, wantMax, lk, equipLoc, nil, nil, nil, true) then
                                    totalEligible = totalEligible + 1
                                    local cand = MakeBagCand(nil, nil, nil, lk, eid, sfx, fTier, q, ilvl, name, it.guid)
                                    if not vp.skip[cand.key] and not vp.blockedByTier[fTier + 1] and not vp.bankSpaceFull then
                                        out[#out + 1] = cand
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        if incEq and type(GetInventoryItemLink) == "function" then
            for _, eqDef in ipairs(EQUIP_SLOTS) do
                local link = GetInventoryItemLink("player", eqDef.id)
                if link then
                    local eid = AP.ExtractItemId and AP.ExtractItemId(link)
                    if eid and eid > 0 and (eid < 1702000 or eid > 1702999) then
                        local eqForge = ResolveEquipForge(eqDef.id, eid)
                        if eqForge < wantMax then
                            local name, _, q, ilvl, _, _, _, _, equipLoc
                            if type(GetItemInfo) == "function" then
                                name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(link)
                                if not equipLoc or equipLoc == "" then
                                    name, _, q, ilvl, _, _, _, _, equipLoc = GetItemInfo(eid)
                                end
                            end
                            if equipLoc and slotLocs[equipLoc] and (tonumber(q) or 0) >= 2 then
                                local sfx = AP.ExtractSuffix and AP.ExtractSuffix(link) or 0
                                if EvalItemForValdris(eid, sfx, eqForge, wantMax, link, equipLoc, nil, nil, eqDef.id) then
                                    totalEligible = totalEligible + 1
                                    local cand = MakeBagCand(nil, nil, eqDef.id, link, eid, sfx, eqForge, q, ilvl, name, nil)
                                    if not vp.skip[cand.key] and not vp.blockedByTier[eqForge + 1] then
                                        out[#out + 1] = cand
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end

        table.sort(out, function(a, b)
            local sa = a.isBank and 2 or (a.isEquipped and 3 or 1)
            local sb = b.isBank and 2 or (b.isEquipped and 3 or 1)
            if sa ~= sb then return sa < sb end
            local cr = CompareValdrisItems(a, b, sortMode)
            if cr ~= nil then return cr end
            if (a.bag or 99) ~= (b.bag or 99) then return (a.bag or 99) < (b.bag or 99) end
            return (a.slot or a.invSlot or a.ibGuid or 0) < (b.slot or b.invSlot or b.ibGuid or 0)
        end)

        return out, totalEligible, needsWarm
    end

    function AP:GetValdrisPickerItems(filterKind, searchText, sortModeOverride)
        filterKind = filterKind or "all"
        local sortMode = sortModeOverride and NormalizeValdrisSortMode(sortModeOverride) or AP:GetValdrisSort()
        local qStr = (type(searchText) == "string" and searchText ~= "") and AP.Norm(searchText) or nil
        local wantMax = AP:GetValdrisMaxTier()
        local isDisp = IsValdrisDispTabOpen()
        local slotLocs = SS._ibSlotLocs or {}
        local items = {}
        local warmBank = 0

        local function AddEntry(bag, slot, invSlot, slotLabel, link, forge, ibGuid)
            local eid = AP.ExtractItemId and AP.ExtractItemId(link)
            if not eid or eid <= 0 then return end
            local isBank = (ibGuid ~= nil)
            local name, fullLink, qual, ilvl, _, _, _, _, equipLoc, tex
            if type(GetItemInfo) == "function" then
                name, fullLink, qual, ilvl, _, _, _, _, equipLoc, tex = GetItemInfo(link)
                if not name then
                    name, fullLink, qual, ilvl, _, _, _, _, equipLoc, tex = GetItemInfo(eid)
                end
            end
            if not tex and type(GetItemTexture) == "function" then tex = GetItemTexture(link) end
            if isBank and not name and warmBank < 6 and SS._ibWarmCache then
                warmBank = warmBank + 1
                SS._ibWarmCache("item:" .. eid)
            end
            if not isDisp then
                if isBank then
                    if equipLoc and equipLoc ~= "" and (not slotLocs[equipLoc] or (tonumber(qual) or 0) < 2) then
                        return
                    end
                elseif not equipLoc or not slotLocs[equipLoc] or (tonumber(qual) or 0) < 2 then
                    return
                end
            else
                if forge <= 0 and equipLoc and not slotLocs[equipLoc] then
                    return
                end
            end
            local dName = name or ("Предмет #" .. eid)
            if qStr and not AP.Norm(dName):find(qStr, 1, true) then
                return
            end
            local sfx = AP.ExtractSuffix and AP.ExtractSuffix(link) or 0
            local statusTag, statusOrder, statusKey = "", 4, nil
            if isDisp then
                if forge > 0 then
                    statusTag = "|cff38bdf8Т" .. forge .. " (распыл)|r"
                    statusOrder = 1
                else
                    statusTag = "|cff888888Без ковки|r"
                    statusOrder = 5
                end
            else
                local quickSkip, quickWhy = IsMorKelOrNoRuleItem(eid)
                if quickSkip then
                    if quickWhy == "morkel" then
                        return
                    end
                    statusKey = quickWhy or "no_rule"
                    statusTag = "|cff888888Не улучш.|r"
                    statusOrder = 6
                elseif isBank and not name then
                    statusTag = "|cff888888Загрузка...|r"
                    statusKey = "warming"
                    statusOrder = 5
                else
                    local ready, why, whyExtra = EvalItemForValdris(eid, sfx, forge, wantMax, link, equipLoc, bag, slot, invSlot, isBank)
                    statusKey = why
                    if ready then
                        statusTag = "|cff40ff40-> " .. (TIER_SHORT[forge + 1] or ("Т" .. (forge + 1))) .. "|r"
                        statusOrder = 1
                    elseif why == "unabsorbed" then
                        statusTag = "|cffffb020Не погл.|r"
                        statusOrder = 2
                    elseif why == "refund_timer" then
                        statusTag = "|cffff9f40Возврат" .. (whyExtra and (" (" .. whyExtra .. ")") or "") .. "|r"
                        statusOrder = 3
                    elseif why == "max_tier" then
                        statusTag = "|cff888888Готово (Т" .. forge .. ")|r"
                        statusOrder = 4
                    elseif why == "morkel" then
                        statusTag = "|cffff9f40Другой мастер|r"
                        statusOrder = 5
                    elseif why == "blacklist" then
                        statusTag = "|cffff4040[ЧС]|r"
                        statusOrder = 7
                    else
                        statusTag = "|cff888888Не улучш.|r"
                        statusOrder = 6
                    end
                end
            end
            local mQual, mIlvl, mCore = ResolveValdrisSortMeta(eid, sfx, fullLink or link, qual, ilvl)
            items[#items + 1] = {
                bag = bag,
                slot = slot,
                invSlot = invSlot,
                ibGuid = ibGuid,
                isEquipped = (invSlot ~= nil),
                isBank = isBank,
                slotLabel = slotLabel,
                link = fullLink or link,
                eid = eid,
                sfx = sfx,
                forge = forge,
                qual = (mQual and mQual > 0 and mQual) or (isBank and 4 or 1),
                ilvl = mIlvl or 0,
                coreStats = mCore or 0,
                name = dName,
                tex = tex or DEFAULT_PICK_ICON,
                statusTag = statusTag,
                statusKey = statusKey,
                statusOrder = statusOrder,
            }
        end

        if filterKind == "all" or filterKind == "equipped" then
            if type(GetInventoryItemLink) == "function" then
                for _, eqDef in ipairs(EQUIP_SLOTS) do
                    local link = GetInventoryItemLink("player", eqDef.id)
                    if link then
                        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
                        local eqForge = ResolveEquipForge(eqDef.id, eid)
                        AddEntry(nil, nil, eqDef.id, eqDef.label, link, eqForge, nil)
                    end
                end
            end
        end

        if filterKind == "all" or filterKind == "bags" then
            for bag = 0, 4 do
                local nSlots = (type(GetContainerNumSlots) == "function" and GetContainerNumSlots(bag)) or 0
                for slot = 1, nSlots do
                    local link = (type(GetContainerItemLink) == "function") and GetContainerItemLink(bag, slot)
                    if link then
                        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
                        local bagForge = ResolveBagForge(bag, slot, eid)
                        AddEntry(bag, slot, nil, "Сумка", link, bagForge, nil)
                    end
                end
            end
        end

        if filterKind == "all" or filterKind == "bank" then
            local ibItems = (type(SS._ibGetItems) == "function") and SS._ibGetItems() or (SS.ib and SS.ib.items) or {}
            for _, it in ipairs(ibItems) do
                if type(it) == "table" and it.guid and (it.entry or it.link) then
                    local eid = tonumber(it.entry) or (AP.ExtractItemId and AP.ExtractItemId(it.link))
                    if eid and eid > 0 then
                        local lk = it.link or ("item:" .. eid)
                        local fTier = tonumber(it.forge) or (AP.forgeByEntry and AP.forgeByEntry[eid]) or 0
                        AddEntry(nil, nil, nil, "Банк вещей", lk, fTier, it.guid)
                    end
                end
            end
        end

        table.sort(items, function(a, b)
            if a.statusOrder ~= b.statusOrder then return a.statusOrder < b.statusOrder end
            local ka = a.isEquipped and 1 or (a.isBank and 3 or 2)
            local kb = b.isEquipped and 1 or (b.isBank and 3 or 2)
            if sortMode == "default" and ka ~= kb then return ka < kb end
            local cr = CompareValdrisItems(a, b, sortMode)
            if cr ~= nil then return cr end
            if ka ~= kb then return ka < kb end
            return tostring(a.name) < tostring(b.name)
        end)
        if warmBank > 0 and AP.After and SS.valdrisRefreshPicker then
            AP.After(0.65, SS.valdrisRefreshPicker, "ap_vp_warm_refresh")
        end
        return items
    end

    local function RecordSelectedVisual(bag, slot, link)
        if not bag or not slot or not link then
            vp.lastPicked = nil
            if RefreshValdrisBar then RefreshValdrisBar() end
            return
        end
        local name, _, q, _, _, _, _, _, _, tex
        if type(GetItemInfo) == "function" then
            name, _, q, _, _, _, _, _, _, tex = GetItemInfo(link)
        end
        if not tex and type(GetContainerItemInfo) == "function" then
            tex = GetContainerItemInfo(bag, slot)
        end
        vp.lastPicked = {
            bag = bag,
            slot = slot,
            link = link,
            name = name,
            q = tonumber(q) or 1,
            tex = tex or DEFAULT_PICK_ICON,
        }
        if RefreshValdrisBar then RefreshValdrisBar() end
    end

    local function SelectBagSlotInValdris(bag, slot)
        if not IsValdrisFrameOpen() then
            return false, "Окно улучшения предметов закрыто"
        end
        local link = (type(GetContainerItemLink) == "function") and GetContainerItemLink(bag, slot)
        if not link then
            return false, "В этой ячейке нет предмета"
        end
        ClearCursorSafe()

        local ipf = rawget(_G, "ItemProgressFrame")
        if ipf and ipf.DustLeftInset and type(ipf.DustLeftInset.IsShown) == "function" and ipf.DustLeftInset:IsShown()
           and type(_G.ItemProgress_SetTab) == "function" then
            _G.ItemProgress_SetTab(1)
        end

        RecordSelectedVisual(bag, slot, link)

        local didUI = false
        if IsValdrisDispTabOpen() and rawget(_G, "ItemProgressDispSlot") and type(_G.ItemProgressDispSlot_OnReceiveDrag) == "function" then
            if type(PickupContainerItem) == "function" then PickupContainerItem(bag, slot) end
            pcall(_G.ItemProgressDispSlot_OnReceiveDrag, _G.ItemProgressDispSlot)
            didUI = true
        elseif rawget(_G, "ItemProgressItemSlot") and type(_G.ItemProgressSlot_OnReceiveDrag) == "function" then
            if type(PickupContainerItem) == "function" then PickupContainerItem(bag, slot) end
            pcall(_G.ItemProgressSlot_OnReceiveDrag, _G.ItemProgressItemSlot)
            didUI = true
        end
        ClearCursorSafe()

        if not didUI then
            if IsValdrisDispTabOpen() then
                SendIProgSrv("ACMSG_IPROG_DQ", bag .. ":" .. slot)
            else
                SendIProgSrv("ACMSG_IPROG_QUERY", bag .. ":" .. slot)
            end
        end
        return true, "selected"
    end

    function AP:PickBagItemForValdris(bag, slot)
        if type(SpellIsTargeting) == "function" and SpellIsTargeting() then
            return false, "Курсор занят заклинанием"
        end
        if not IsValdrisDispTabOpen() and type(GetContainerItemLink) == "function" then
            local link = GetContainerItemLink(bag, slot)
            local eid = link and AP.ExtractItemId and AP.ExtractItemId(link)
            if eid then
                local skip, skipWhy = IsMorKelOrNoRuleItem(eid)
                if skip then
                    return false, (skipWhy == "morkel") and "Эту вещь улучшает другой мастер (не Прогрессия)" or "Этот предмет не улучшается в Прогрессии"
                end
                local isRef, _, refLbl = AP:GetItemRefundRemaining(bag, slot, nil, link, eid)
                if isRef then
                    return false, "Идет срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "") .. " - улучшение доступно после окончания таймера"
                end
            end
        end
        local ok, err = SelectBagSlotInValdris(bag, slot)
        if vpPicker and vpPicker:IsShown() then vpPicker:Hide() end
        return ok, err
    end

    function AP:PickEquippedItemForValdris(invSlot, opts)
        if not IsValdrisFrameOpen() then
            return false, "Откройте окно улучшения (Прогрессия предметов)"
        end
        local busy, why = IsPlayerBusyCombatOrDead()
        if busy then return false, (why == "combat") and "В бою нельзя снимать вещи" or "Персонаж мертв" end
        if type(SpellIsTargeting) == "function" and SpellIsTargeting() then
            return false, "Курсор занят заклинанием"
        end
        if type(CursorHasItem) == "function" and CursorHasItem() then
            return false, "Освободите курсор"
        end
        local link = (type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", invSlot)
        if not link then
            return false, "Слот пуст"
        end
        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
        if not IsValdrisDispTabOpen() and eid then
            local skip, skipWhy = IsMorKelOrNoRuleItem(eid)
            if skip then
                return false, (skipWhy == "morkel") and "Эту вещь улучшает другой мастер (не Прогрессия)" or "Этот предмет не улучшается в Прогрессии"
            end
            local isRef, _, refLbl = AP:GetItemRefundRemaining(nil, nil, invSlot, link, eid)
            if isRef then
                return false, "Идет срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "") .. " - улучшение доступно после окончания таймера"
            end
        end
        if type(PickupInventoryItem) ~= "function" or type(PickupContainerItem) ~= "function" then
            return false, "API недоступен"
        end
        local fb, fs = FindFreeNormalBagSlot()
        if not fb or not fs then
            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r Нет свободного места в обычных сумках, чтобы снять " .. tostring(link))
            end
            return false, "bag_full"
        end

        local now = GetTime()
        local eqForge = ResolveEquipForge(invSlot, eid)
        vp.pauseEquipUntil = now + 12.0
        PickupInventoryItem(invSlot)
        if type(CursorHasItem) == "function" and not CursorHasItem() then
            vp.pauseEquipUntil = 0
            return false, "unequip_failed"
        end
        PickupContainerItem(fb, fs)
        if type(CursorHasItem) == "function" and CursorHasItem() then
            if type(EquipCursorItem) == "function" then pcall(EquipCursorItem, invSlot) end
            ClearCursorSafe()
            vp.pauseEquipUntil = 0
            return false, "unequip_failed"
        end

        if vpPicker and vpPicker:IsShown() and not (opts and opts.keepPicker) then
            vpPicker:Hide()
        end

        local silent = opts and opts.silent
        local onReady = opts and opts.onReady

        local curLk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(fb, fs)
        if curLk == link or (curLk and eid and AP.ExtractItemId and AP.ExtractItemId(curLk) == eid) then
            vp.pendingUnequip = nil
            AP.forgeBag = AP.forgeBag or {}
            AP.forgeBag[fb] = AP.forgeBag[fb] or {}
            AP.forgeBag[fb][fs] = eqForge
            if not vp.running then
                SelectBagSlotInValdris(fb, fs)
            end
            if not silent and DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[Прогрессия]|r Снято в сумку и выбрано: " .. tostring(link))
            end
            if onReady then pcall(onReady, fb, fs, invSlot) end
            return true, "picked", fb, fs
        end

        vp.pendingUnequip = {
            bag = fb,
            slot = fs,
            invSlot = invSlot,
            link = link,
            eid = eid,
            forge = eqForge,
            at = now,
            silent = silent,
            onReady = onReady,
        }
        vpDrv:Show()
        return true, "waiting_bag", fb, fs
    end

    local function RestoreActiveEquippedItem()
        local r = vp.activeEquippedRestore
        if not r then return false end
        local busy = IsPlayerBusyCombatOrDead()
        if busy or (type(CursorHasItem) == "function" and CursorHasItem()) then return false end
        if type(GetInventoryItemLink) == "function" and GetInventoryItemLink("player", r.invSlot) then
            vp.activeEquippedRestore = nil
            return false
        end
        if type(PickupContainerItem) ~= "function" or type(EquipCursorItem) ~= "function" then return false end

        local wantSfx = tonumber(r.sfx)
        local bestB, bestS, bestF, bestExact = nil, nil, -1, false
        for b = 0, 4 do
            local nS = (type(GetContainerNumSlots) == "function" and GetContainerNumSlots(b)) or 0
            for s = 1, nS do
                local lk = GetContainerItemLink(b, s)
                local e = lk and AP.ExtractItemId and AP.ExtractItemId(lk)
                if e and e == r.entry then
                    local sfxNow = (AP.ExtractSuffix and AP.ExtractSuffix(lk)) or 0
                    local exactSfx = (wantSfx == nil) or (sfxNow == wantSfx)
                    local f = ResolveBagForge(b, s, e)
                    if b == r.bag and s == r.slot and exactSfx then
                        bestB, bestS, bestF, bestExact = b, s, f, true
                        break
                    elseif (exactSfx and not bestExact) or (exactSfx == bestExact and f > bestF) then
                        bestB, bestS, bestF, bestExact = b, s, f, exactSfx
                    end
                end
            end
            if bestB == r.bag and bestS == r.slot and bestExact then break end
        end
        if bestB and bestS then
            vp.pauseEquipUntil = GetTime() + 4.0
            PickupContainerItem(bestB, bestS)
            if type(CursorHasItem) ~= "function" or CursorHasItem() then
                EquipCursorItem(r.invSlot)
                ClearCursorSafe()
                vp.activeEquippedRestore = nil
                if bestF >= 0 then
                    AP.forgeEquip = AP.forgeEquip or {}
                    AP.forgeEquip[r.invSlot] = bestF
                end
                return true
            end
            ClearCursorSafe()
            return false
        end
        vp.activeEquippedRestore = nil
        return false
    end

    local function CheckPendingUnequip()
        local u = vp.pendingUnequip
        if not u then return false end
        local now = GetTime()
        if (now - (u.at or 0)) > 2.2 then
            vp.pendingUnequip = nil
            if vp.running then AP:ScheduleValdrisStep(0.01) end
            return false
        end
        local ab, as
        local lk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(u.bag, u.slot)
        if lk and (lk == u.link or (u.eid and AP.ExtractItemId and AP.ExtractItemId(lk) == u.eid)) then
            ab, as = u.bag, u.slot
        elseif u.link and type(GetContainerItemLink) == "function" then
            for b = 0, 4 do
                local nS = (type(GetContainerNumSlots) == "function" and GetContainerNumSlots(b)) or 0
                for s = 1, nS do
                    local cl = GetContainerItemLink(b, s)
                    if cl == u.link then
                        ab, as = b, s
                        break
                    end
                end
                if ab then break end
            end
        end
        if ab and as then
            vp.pendingUnequip = nil
            if u.forge ~= nil then
                AP.forgeBag = AP.forgeBag or {}
                AP.forgeBag[ab] = AP.forgeBag[ab] or {}
                AP.forgeBag[ab][as] = u.forge
            end
            if not vp.running then
                SelectBagSlotInValdris(ab, as)
            end
            if not u.silent and DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[Прогрессия]|r Снято в сумку и выбрано: " .. tostring(u.link))
            end
            if u.onReady then pcall(u.onReady, ab, as, u.invSlot) end
            return true
        end
        return false
    end

    local function CheckPendingBankTake()
        local bt = vp.pendingBankTake
        if not bt then return false end
        local now = GetTime()
        if (now - (bt.at or 0)) > 3.2 then
            vp.pendingBankTake = nil
            if vp.running then AP:ScheduleValdrisStep(0.10) end
            return false
        end
        if type(GetContainerNumSlots) ~= "function" or type(GetContainerItemLink) ~= "function" then return false end
        local ab, as, alk
        for b = 0, 4 do
            local nS = GetContainerNumSlots(b) or 0
            for s = 1, nS do
                local lk = GetContainerItemLink(b, s)
                if lk and lk ~= (bt.beforeLinks and bt.beforeLinks[b * 100 + s]) then
                    local eid = AP.ExtractItemId and AP.ExtractItemId(lk)
                    if (bt.entry and eid == bt.entry) or (bt.link and lk == bt.link) then
                        ab, as, alk = b, s, lk
                        break
                    end
                end
            end
            if ab then break end
        end
        if ab and as then
            vp.pendingBankTake = nil
            AP.forgeBag = AP.forgeBag or {}
            AP.forgeBag[ab] = AP.forgeBag[ab] or {}
            if bt.forge and bt.forge >= 0 then
                AP.forgeBag[ab][as] = bt.forge
            end
            if not vp.running then
                SelectBagSlotInValdris(ab, as)
            end
            if not bt.silent and DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[Прогрессия]|r Забрано из Банка вещей и выбрано: " .. tostring(alk or bt.link))
            end
            if bt.onReady then pcall(bt.onReady, ab, as, bt.entry, alk or bt.link) end
            return true
        end
        return false
    end

    local function ReturnActiveBankItem()
        local br = vp.activeBankReturn
        if not br then return false end
        local busy = IsPlayerBusyCombatOrDead()
        if busy or type(SS._ibSendAddon) ~= "function" then return false end
        if type(GetContainerNumSlots) ~= "function" or type(GetContainerItemLink) ~= "function" then return false end
        local b, s, lk
        local wantSfx = tonumber(br.sfx)
        if br.bag and br.slot then
            local cl = GetContainerItemLink(br.bag, br.slot)
            if cl and AP.ExtractItemId and AP.ExtractItemId(cl) == br.entry then
                local sfxNow = (AP.ExtractSuffix and AP.ExtractSuffix(cl)) or 0
                if wantSfx == nil or sfxNow == wantSfx then
                    b, s, lk = br.bag, br.slot, cl
                end
            end
        end
        if not b then
            for cb = 0, 4 do
                local nS = GetContainerNumSlots(cb) or 0
                for cs = 1, nS do
                    local cl = GetContainerItemLink(cb, cs)
                    if cl and AP.ExtractItemId and AP.ExtractItemId(cl) == br.entry then
                        local sfxNow = (AP.ExtractSuffix and AP.ExtractSuffix(cl)) or 0
                        if wantSfx == nil or sfxNow == wantSfx then
                            b, s, lk = cb, cs, cl
                            break
                        elseif not b then
                            b, s, lk = cb, cs, cl
                        end
                    end
                end
                if b and (wantSfx == nil or ((AP.ExtractSuffix and AP.ExtractSuffix(lk)) or 0) == wantSfx) then break end
            end
        end
        if not b or not s then
            vp.activeBankReturn = nil
            return false
        end
        local srvBag = (b == 0) and 255 or (18 + b)
        local srvSlot = (b == 0) and (22 + s) or (s - 1)
        if SS._ibSendAddon("ACMSG_IB_PUT", srvBag .. ":" .. srvSlot) then
            local nowT = GetTime()
            vp.lastIbSendAt = nowT
            vp.activeBankReturn = nil
            vp.pendingBankReturn = { bag = b, slot = s, entry = br.entry, sfx = br.sfx, link = lk, retries = br.retries or 0, at = nowT }
            return true
        end
        return false
    end

    local function CheckPendingBankReturn()
        local pr = vp.pendingBankReturn
        if not pr then return false end
        local now = GetTime()
        if (now - (pr.at or 0)) > 1.4 then
            vp.pendingBankReturn = nil
            return false
        end
        local lk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(pr.bag, pr.slot)
        if not lk or (pr.entry and AP.ExtractItemId and AP.ExtractItemId(lk) ~= pr.entry) then
            vp.pendingBankReturn = nil
            return true
        end
        return false
    end

    function AP:PickBankItemForValdris(guid, link, forge, opts)
        if not IsValdrisFrameOpen() then
            return false, "Откройте окно улучшения (Прогрессия предметов)"
        end
        local busy, why = IsPlayerBusyCombatOrDead()
        if busy then return false, (why == "combat") and "В бою недоступно" or "Персонаж мертв" end
        if type(CursorHasItem) == "function" and CursorHasItem() then
            return false, "Освободите курсор"
        end
        guid = tonumber(guid)
        if not guid or guid <= 0 then return false, "Некорректный предмет" end
        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
        if not IsValdrisDispTabOpen() and eid then
            local skip, skipWhy = IsMorKelOrNoRuleItem(eid)
            if skip then
                return false, (skipWhy == "morkel") and "Эту вещь улучшает другой мастер (не Прогрессия)" or "Этот предмет не улучшается в Прогрессии"
            end
            local isRef, _, refLbl = AP:GetItemRefundRemaining(nil, nil, nil, link, eid)
            if isRef then
                return false, "Идет срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "") .. " - улучшение доступно после окончания таймера"
            end
        end
        if vp.pendingBankTake and (GetTime() - (vp.pendingBankTake.at or 0)) <= 3.2 then
            return false, "Ожидается забор вещи из Банка вещей"
        end
        local fb, fs = FindFreeNormalBagSlot()
        if not fb or not fs then
            if DEFAULT_CHAT_FRAME then
                DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r Нет свободного места в обычных сумках, чтобы забрать вещь из Банка вещей.")
            end
            return false, "bag_full"
        end
        local beforeLinks = {}
        if type(GetContainerNumSlots) == "function" and type(GetContainerItemLink) == "function" then
            for b = 0, 4 do
                local nS = GetContainerNumSlots(b) or 0
                for s = 1, nS do
                    local lk = GetContainerItemLink(b, s)
                    if lk then beforeLinks[b * 100 + s] = lk end
                end
            end
        end
        local eid = AP.ExtractItemId and AP.ExtractItemId(link)
        vp.pauseEquipUntil = GetTime() + 12.0
        vp.pendingBankTake = {
            guid = guid,
            entry = eid,
            forge = tonumber(forge) or 0,
            link = link,
            beforeLinks = beforeLinks,
            at = GetTime(),
            silent = opts and opts.silent,
            onReady = opts and opts.onReady,
        }
        if not AP:TakeItemBankItem(guid) then
            vp.pendingBankTake = nil
            return false, "Ошибка запроса предмета из Банка вещей"
        end
        vp.lastIbSendAt = GetTime()
        if vpPicker and vpPicker:IsShown() and not (opts and opts.keepPicker) then vpPicker:Hide() end
        if CheckPendingBankTake() then
            return true, "picked"
        end
        vpDrv:Show()
        return true, "waiting_bag"
    end

    local function ResolvePendingRelocate()
        local pr = vp.pendingRelocate
        if not pr then return false end
        local now = GetTime()
        if (now - (pr.at or 0)) > 2.5 then
            vp.pendingRelocate = nil
            return false
        end
        if type(GetContainerItemLink) ~= "function" then return false end
        local wantSfx = tonumber(pr.sfx)
        local fb, fs, flk = nil, nil, nil
        -- 1) Direct slot from ASMSG_IPROG_RESULT
        if pr.rBag and pr.rSlot then
            local lkR = GetContainerItemLink(pr.rBag, pr.rSlot)
            if lkR and AP.ExtractItemId and AP.ExtractItemId(lkR) == pr.entry then
                local sfxR = (AP.ExtractSuffix and AP.ExtractSuffix(lkR)) or 0
                if wantSfx == nil or sfxR == wantSfx then
                    fb, fs, flk = pr.rBag, pr.rSlot, lkR
                end
            end
        end
        -- 2) Full bag scan for relocated recreated item (preferring newly-changed slots)
        if not fb and type(GetContainerNumSlots) == "function" then
            local fallbackB, fallbackS, fallbackLk = nil, nil, nil
            for b = 0, 4 do
                local nS = GetContainerNumSlots(b) or 0
                for s = 1, nS do
                    local lk = GetContainerItemLink(b, s)
                    if lk and AP.ExtractItemId and AP.ExtractItemId(lk) == pr.entry then
                        local sfxNow = (AP.ExtractSuffix and AP.ExtractSuffix(lk)) or 0
                        if wantSfx == nil or sfxNow == wantSfx then
                            local prevLk = pr.beforeLinks and pr.beforeLinks[b * 100 + s] or nil
                            if prevLk ~= lk then
                                fb, fs, flk = b, s, lk
                                break
                            elseif not fallbackB and (b ~= pr.fromBag or s ~= pr.fromSlot) then
                                fallbackB, fallbackS, fallbackLk = b, s, lk
                            end
                        end
                    end
                end
                if fb then break end
            end
            if not fb and fallbackB then
                fb, fs, flk = fallbackB, fallbackS, fallbackLk
            end
        end
        if fb and fs and flk then
            AP.forgeBag = AP.forgeBag or {}
            AP.forgeBag[fb] = AP.forgeBag[fb] or {}
            AP.forgeBag[fb][fs] = pr.to
            if vp.activeEquippedRestore and vp.activeEquippedRestore.entry == pr.entry then
                vp.activeEquippedRestore.bag = fb
                vp.activeEquippedRestore.slot = fs
            end
            if vp.activeBankReturn and vp.activeBankReturn.entry == pr.entry then
                vp.activeBankReturn.bag = fb
                vp.activeBankReturn.slot = fs
                vp.activeBankReturn.link = flk
            end
            vp.pendingRelocate = nil
            return true
        end
        return false
    end

    function AP:GetValdrisUpgradeSummary(fastOnly)
        local cands, totalEligible, needsWarm = AP:GetValdrisCandidates()
        return {
            running = vp.running == true,
            windowOpen = IsValdrisFrameOpen(),
            maxTier = AP:GetValdrisMaxTier(),
            sortMode = AP:GetValdrisSort(),
            autoOpen = (AP:GetSetting("valdrisAutoOpen") == true),
            includeEquipped = (AP:GetSetting("valdrisIncludeEquipped") == true),
            includeBank = (AP:GetSetting("valdrisIncludeBank") ~= false),
            eligibleCount = #cands,
            totalEligible = totalEligible or 0,
            needsWarm = needsWarm == true,
            doneCount = vp.doneCount or 0,
            lastName = vp.lastName,
            lastError = vp.lastError,
            nextCand = cands[1],
        }
    end

    local function RefreshValdrisSortButton(btn)
        if not (btn and btn.label) then return end
        local def = GetValdrisSortDef(AP:GetValdrisSort())
        if def.key ~= "default" then
            btn.label:SetText("|cff40ff40" .. def.btnLabel .. "|r")
        else
            btn.label:SetText(def.btnLabel)
        end
    end

    RefreshValdrisRunningBtn = function()
        if not (vpBar and vpBar.goBtn and vpBar.goBtn.label) then return end
        vp.lastBarUiAt = GetTime()
        if not vp.running then return end
        PS.PaintBtn(vpBar.goBtn, "red")
        local wait = (vp.nextDoAt or 0) - vp.lastBarUiAt
        if wait > 0.2 then
            vpBar.goBtn.label:SetText(string.format("Стоп %dс (%d)", math.ceil(wait), vp.doneCount or 0))
        elseif (vp.warmRetries or 0) > 0 and not vp.inFlightQuery and not vp.inFlightDo then
            vpBar.goBtn.label:SetText("Кэш (" .. (vp.doneCount or 0) .. ")...")
        else
            vpBar.goBtn.label:SetText("Стоп (" .. (vp.doneCount or 0) .. ")")
        end
    end

    RefreshValdrisBar = function()
        if not vpBar then return end
        local open = IsValdrisFrameOpen()
        if not open or AP:GetSetting("showValdrisBar") == false then
            vpBar:Hide()
            if vpPicker then vpPicker:Hide() end
            if vpSortMenu then vpSortMenu:Hide() end
            return
        end
        vp.lastBarUiAt = GetTime()
        vpBar:Show()
        -- Skip expensive full bag+ItemBank candidate scan while auto-upgrade is actively running
        local sum = (not vp.running) and AP:GetValdrisUpgradeSummary(false) or nil
        local maxT = (sum and sum.maxTier) or AP:GetValdrisMaxTier() or 3
        if vpBar.pickBtn then
            local lp = vp.lastPicked
            local curLk = (lp and lp.bag and lp.slot and type(GetContainerItemLink) == "function")
                and GetContainerItemLink(lp.bag, lp.slot) or nil
            if lp and curLk == lp.link then
                local lpEid = AP.ExtractItemId and AP.ExtractItemId(curLk)
                local lpForge = ResolveBagForge(lp.bag, lp.slot, lpEid)
                if vpBar.pickBtn.icon then
                    local tx = lp.tex or DEFAULT_PICK_ICON
                    vpBar.pickBtn.icon:SetTexture(tx)
                    if type(tx) == "string" and tx:find("PrimeHub\\tex\\", 1, true) then
                        vpBar.pickBtn.icon:SetTexCoord(0, 1, 0, 1)
                    else
                        vpBar.pickBtn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    end
                end
                ApplyForgeIconVisual(vpBar.pickBtn.iconBox, vpBar.pickBtn.forgeBadge, nil, lpForge, lp.q, false)
                if vpBar.pickBtn.label then vpBar.pickBtn.label:SetText(CropText(lp.name or "Выбрано", 15)) end
            else
                if vpBar.pickBtn.icon then
                    vpBar.pickBtn.icon:SetTexture(DEFAULT_PICK_ICON)
                    if type(DEFAULT_PICK_ICON) == "string" and DEFAULT_PICK_ICON:find("PrimeHub\\tex\\", 1, true) then
                        vpBar.pickBtn.icon:SetTexCoord(0, 1, 0, 1)
                    else
                        vpBar.pickBtn.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                    end
                end
                ApplyForgeIconVisual(vpBar.pickBtn.iconBox, vpBar.pickBtn.forgeBadge, nil, 0, nil, false)
                if vpBar.pickBtn.label then vpBar.pickBtn.label:SetText("Выбрать вещь") end
            end
        end
        if vpBar.tierBtn and vpBar.tierBtn.label then
            vpBar.tierBtn.label:SetText("Цель: " .. (TIER_SHORT[maxT] or tostring(maxT)))
        end
        RefreshValdrisSortButton(vpBar.sortBtn)
        if vpSortMenu and vpSortMenu:IsShown() and vpSortMenu.UpdateActive then vpSortMenu.UpdateActive() end
        if vpBar.incBkChk then
            local bkOn = (AP:GetSetting("valdrisIncludeBank") ~= false)
            if PS and PS.StyleCheck then
                PS.StyleCheck(vpBar.incBkChk._box, vpBar.incBkChk._mk, bkOn)
            else
                vpBar.incBkChk._mk:SetText(bkOn and "|cff40ff40V|r" or "")
                PS.StyleBox(vpBar.incBkChk._box, bkOn and 0.75 or 0.55, bkOn)
            end
        end
        if vpBar.incEqChk then
            local eqOn = (AP:GetSetting("valdrisIncludeEquipped") == true)
            if PS and PS.StyleCheck then
                PS.StyleCheck(vpBar.incEqChk._box, vpBar.incEqChk._mk, eqOn)
            else
                vpBar.incEqChk._mk:SetText(eqOn and "|cff40ff40V|r" or "")
                PS.StyleBox(vpBar.incEqChk._box, eqOn and 0.75 or 0.55, eqOn)
            end
        end
        if vpBar.autoChk then
            local on = (AP:GetSetting("valdrisAutoOpen") == true)
            if PS and PS.StyleCheck then
                PS.StyleCheck(vpBar.autoChk._box, vpBar.autoChk._mk, on)
            else
                vpBar.autoChk._mk:SetText(on and "|cff40ff40V|r" or "")
                PS.StyleBox(vpBar.autoChk._box, on and 0.75 or 0.55, on)
            end
        end
        if vpBar.goBtn and vpBar.goBtn.label then
            if vp.running then
                RefreshValdrisRunningBtn()
            else
                local cnt = (sum and sum.totalEligible) or 0
                PS.PaintBtn(vpBar.goBtn, cnt > 0 and "green" or "dark")
                vpBar.goBtn.label:SetText("Улучшать (" .. cnt .. ")")
            end
        end
        if sum and sum.needsWarm and not vp.running and AP.After and not vp.barWarmScheduled and (vp.barWarmCount or 0) < 3 then
            vp.barWarmScheduled = true
            vp.barWarmCount = (vp.barWarmCount or 0) + 1
            AP.After(0.55, function()
                vp.barWarmScheduled = false
                if IsValdrisFrameOpen() and not vp.running then RefreshValdrisBar() end
            end, "ap_vp_bar_warm")
        end
    end

    function AP:StopValdrisAutoUpgrade(why)
        local wasRunning = vp.running == true
        vp.running = false
        vp.pending = false
        vp.inFlightQuery = nil
        vp.inFlightDo = nil
        local hasDeferredRestore = (vp.activeEquippedRestore ~= nil) or (vp.activeBankReturn ~= nil)
        if not hasDeferredRestore then
            vp.pendingRelocate = nil
        elseif vp.pendingRelocate then
            ResolvePendingRelocate()
        end
        if why ~= "combat" and why ~= "dead" and not vp.pendingRelocate then
            RestoreActiveEquippedItem()
            ReturnActiveBankItem()
        end
        local stillNeedsDrv = (vp.pendingUnequip ~= nil) or (vp.pendingBankTake ~= nil)
            or (vp.pendingBankReturn ~= nil) or (vp.pendingRelocate ~= nil)
            or (vp.activeEquippedRestore ~= nil) or (vp.activeBankReturn ~= nil)
        if stillNeedsDrv then
            vpDrv:Show()
        else
            vpDrv:Hide()
        end
        RefreshValdrisBar()
        if wasRunning and DEFAULT_CHAT_FRAME and why then
            if why == "done" then
                DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff40ff40[Прогрессия]|r Готово! Улучшено предметов: %d.", vp.doneCount or 0))
            elseif why == "combat" then
                DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r Автоулучшение остановлено (вход в бой).")
            elseif why == "user" then
                DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[Прогрессия]|r Автоулучшение остановлено (улучшено: %d).", vp.doneCount or 0))
            elseif why ~= "closed" then
                DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r Остановлено: " .. tostring(why))
            end
        end
        if AP:GetSetting("ibAutoEquip") == true and type(AP.ScheduleItemBankAutoEquip) == "function" then
            AP:ScheduleItemBankAutoEquip(0.35)
        end
        AP:Fire("SERVER_SYNC_UPDATED", "VALDRIS_STOP")
    end

    function AP:ScheduleValdrisStep(delay)
        if not vp.running then
            vp.pending = false
            if not vp.pendingUnequip and not vp.pendingBankTake and not vp.pendingBankReturn then vpDrv:Hide() end
            return false
        end
        local now = GetTime()
        local targetAt = now + (delay or 0.15)
        if not vp.pending or targetAt < (vp.scheduledAt or 0) or (vp.scheduledAt or 0) <= now then
            vp.scheduledAt = targetAt
        end
        vp.pending = true
        vpDrv:Show()
        return true
    end

    function AP:RunValdrisStep()
        if not vp.running then return false, "stopped" end
        if not IsValdrisFrameOpen() then
            AP:StopValdrisAutoUpgrade("closed")
            return false, "closed"
        end
        if vp.hello and vp.hello.enabled == false then
            AP:StopValdrisAutoUpgrade("Ковка выключена сервером")
            return false, "disabled"
        end
        local busy, why = IsPlayerBusyCombatOrDead()
        if busy then
            AP:StopValdrisAutoUpgrade(why == "combat" and "combat" or "Персонаж мертв")
            return false, why
        end

        if vp.pendingUnequip then
            if CheckPendingUnequip() then
                AP:ScheduleValdrisStep(0.01)
            else
                AP:ScheduleValdrisStep(0.04)
            end
            return false, "unequipping"
        end
        if vp.pendingBankTake then
            if CheckPendingBankTake() then
                AP:ScheduleValdrisStep(0.01)
            else
                AP:ScheduleValdrisStep(0.04)
            end
            return false, "bank_taking"
        end
        if vp.pendingBankReturn then
            if not CheckPendingBankReturn() then
                AP:ScheduleValdrisStep(0.04)
                return false, "bank_returning"
            end
        end
        if vp.pendingRelocate then
            if ResolvePendingRelocate() then
                AP:ScheduleValdrisStep(0.01)
            else
                AP:ScheduleValdrisStep(0.04)
            end
            return false, "relocating"
        end

        local now = GetTime()
        if vp.inFlightDo then
            if (now - (vp.inFlightDo.at or 0)) < 5.0 then
                AP:ScheduleValdrisStep(0.15)
                return false, "in_flight_do"
            end
            vp.skip[vp.inFlightDo.key] = "timeout"
            vp.inFlightDo = nil
        end
        if vp.inFlightQuery then
            if (now - (vp.inFlightQuery.at or 0)) < 2.2 then
                AP:ScheduleValdrisStep(0.12)
                return false, "in_flight_query"
            end
            vp.skip[vp.inFlightQuery.key] = "q_timeout"
            vp.inFlightQuery = nil
        end

        local cands, _, needsWarm = AP:GetValdrisCandidates()
        local cand = cands[1]
        -- Finish remaining tiers on the currently active unequipped/bank-taken item before switching to another item
        if vp.activeEquippedRestore then
            local ar = vp.activeEquippedRestore
            local activeCand = nil
            for _, c in ipairs(cands) do
                if not c.isEquipped and not c.isBank and c.eid == ar.entry and (ar.sfx == nil or (c.sfx or 0) == ar.sfx) then
                    activeCand = c
                    break
                end
            end
            if activeCand then
                cand = activeCand
            else
                RestoreActiveEquippedItem()
                cands, _, needsWarm = AP:GetValdrisCandidates()
                cand = cands[1]
            end
        end
        if vp.activeBankReturn then
            local br = vp.activeBankReturn
            local activeCand = nil
            for _, c in ipairs(cands) do
                if not c.isBank and not c.isEquipped and c.eid == br.entry and (br.sfx == nil or (c.sfx or 0) == br.sfx) then
                    activeCand = c
                    break
                end
            end
            if activeCand then
                cand = activeCand
            else
                local ibGap = (vp.lastIbSendAt or 0) + 0.16 - now
                if ibGap > 0 then
                    AP:ScheduleValdrisStep(ibGap)
                    return false, "ib_throttle"
                end
                if ReturnActiveBankItem() then
                    AP:ScheduleValdrisStep(0.04)
                    return false, "bank_returning"
                end
                cands, _, needsWarm = AP:GetValdrisCandidates()
                cand = cands[1]
            end
        end

        if not cand then
            if needsWarm and (vp.warmRetries or 0) < 6 then
                vp.warmRetries = (vp.warmRetries or 0) + 1
                if vp.warmRetries == 1 and DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cff38bdf8[Прогрессия]|r Загрузка кэша предметов...")
                end
                AP:ScheduleValdrisStep(0.35)
                RefreshValdrisRunningBtn()
                return true, "warming"
            end
            AP:StopValdrisAutoUpgrade((vp.doneCount or 0) > 0 and "done" or "Нет вещей, готовых к улучшению")
            return false, "done"
        end
        vp.warmRetries = 0

        if cand.isBank then
            local ibGap = (vp.lastIbSendAt or 0) + 0.16 - now
            if ibGap > 0 then
                AP:ScheduleValdrisStep(ibGap)
                return false, "ib_throttle"
            end
            local okBk, resBk = AP:PickBankItemForValdris(cand.ibGuid, cand.link, cand.forge, {
                silent = true,
                keepPicker = true,
                onReady = function(ab, as, eid)
                    vp.activeBankReturn = { entry = eid, sfx = cand.sfx or 0, bag = ab, slot = as, link = cand.link }
                    if vp.running then AP:ScheduleValdrisStep(0.01) end
                end,
            })
            if not okBk then
                if resBk == "bag_full" then
                    vp.bankSpaceFull = true
                else
                    vp.skip[cand.key] = resBk or "bank_take_err"
                end
                AP:ScheduleValdrisStep(0.01)
                return false, resBk
            end
            AP:ScheduleValdrisStep((resBk == "picked") and 0.01 or 0.04)
            return true, "bank_take", cand
        end

        if cand.isEquipped then
            local okEq, resEq = AP:PickEquippedItemForValdris(cand.invSlot, {
                silent = true,
                keepPicker = true,
                onReady = function(fb, fs, origInv)
                    vp.activeEquippedRestore = { invSlot = origInv, entry = cand.eid, sfx = cand.sfx or 0, bag = fb, slot = fs }
                    if vp.running then AP:ScheduleValdrisStep(0.01) end
                end,
            })
            if not okEq then
                vp.skip[cand.key] = resEq or "unequip_err"
                AP:ScheduleValdrisStep(0.01)
                return false, resEq
            end
            AP:ScheduleValdrisStep((resEq == "picked") and 0.01 or 0.04)
            return true, "unequip", cand
        end

        local rec = vp.readyInfo[cand.key]
        if not rec then
            local sent = SendIProgSrv("ACMSG_IPROG_QUERY", cand.bag .. ":" .. cand.slot)
            if not sent then
                AP:StopValdrisAutoUpgrade("Ошибка отправки запроса")
                return false, "send_failed"
            end
            vp.inFlightQuery = { key = cand.key, bag = cand.bag, slot = cand.slot, link = cand.link, at = now }
            AP:ScheduleValdrisStep(0.20)
            RefreshValdrisRunningBtn()
            return true, "query", cand
        end

        local curLk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(cand.bag, cand.slot)
        if curLk ~= cand.link or not rec.guid or rec.guid <= 0 then
            vp.readyInfo[cand.key] = nil
            AP:ScheduleValdrisStep(0.01)
            return false, "stale_slot"
        end

        if now < (vp.nextDoAt or 0) then
            AP:ScheduleValdrisStep(math_max(0.01, (vp.nextDoAt or now) - now))
            RefreshValdrisRunningBtn()
            return false, "throttle_wait"
        end

        -- Snapshot occupied bag slots so relocation to another bag/slot resolves in 0ms instead of timing out 2.5s
        local beforeLinks = {}
        if type(GetContainerNumSlots) == "function" and type(GetContainerItemLink) == "function" then
            for b = 0, 4 do
                local nS = GetContainerNumSlots(b) or 0
                for s = 1, nS do
                    local lk = GetContainerItemLink(b, s)
                    if lk then beforeLinks[b * 100 + s] = lk end
                end
            end
        end

        local sent = SendIProgSrv("ACMSG_IPROG_DO", rec.bag .. ":" .. rec.slot .. ":" .. rec.guid)
        if not sent then
            AP:StopValdrisAutoUpgrade("Ошибка отправки улучшения")
            return false, "send_failed"
        end
        vp.lastDoSentAt = now
        vp.inFlightDo = {
            key = cand.key,
            bag = rec.bag,
            slot = rec.slot,
            guid = rec.guid,
            entry = rec.entry,
            sfx = rec.suffix or cand.sfx or 0,
            rule = rec.rule or 0,
            from = rec.cur,
            to = rec.next,
            name = cand.name,
            link = cand.link,
            beforeLinks = beforeLinks,
            at = now,
        }
        vp.lastName = cand.name
        AP:ScheduleValdrisStep(0.25)
        RefreshValdrisRunningBtn()
        return true, "do", cand
    end

    function AP:StartValdrisAutoUpgrade()
        if not IsValdrisFrameOpen() then
            return false, "Откройте окно улучшения (Прогрессия предметов)"
        end
        local busy = IsPlayerBusyCombatOrDead()
        if busy then return false, "В бою недоступно" end
        local ipf = rawget(_G, "ItemProgressFrame")
        if IsValdrisDispTabOpen() and type(_G.ItemProgress_SetTab) == "function" then
            pcall(_G.ItemProgress_SetTab, 1)
        elseif ipf and ipf.DustLeftInset and type(ipf.DustLeftInset.IsShown) == "function" and ipf.DustLeftInset:IsShown()
           and type(_G.ItemProgress_SetTab) == "function" then
            pcall(_G.ItemProgress_SetTab, 1)
        end
        if not vp.hello and (GetTime() - (vp.lastSyncAt or 0)) >= 2.0 then
            vp.lastSyncAt = GetTime()
            SendIProgSrv("ACMSG_IPROG_SYNC", "")
        end
        vp.running = true
        vp.skip = {}
        vp.blockedByTier = {}
        vp.blockedRules = {}
        vp.absorbedMaxSession = {}
        vp.sortMetaCache = {}
        vp.readyInfo = {}
        if type(vp.passiveInfo) == "table" and type(GetContainerItemLink) == "function" then
            local now = GetTime()
            local maxT = AP:GetValdrisMaxTier()
            for slotKey, p in pairs(vp.passiveInfo) do
                local lkNow = GetContainerItemLink(p.bag, p.slot)
                if lkNow and lkNow == p.link and (now - (p.at or 0)) < 25 and (p.cur or 0) < maxT and (p.nxt or 0) <= maxT then
                    vp.readyInfo[p.bag .. ":" .. p.slot .. ":" .. lkNow .. ":" .. (p.cur or 0)] = {
                        bag = p.bag,
                        slot = p.slot,
                        guid = p.guid,
                        entry = p.entry,
                        suffix = p.suffix,
                        rule = p.rule or 0,
                        cur = p.cur,
                        next = p.nxt,
                    }
                else
                    vp.passiveInfo[slotKey] = nil
                end
            end
        end
        vp.doneCount = 0
        vp.cleanStreak = 0
        vp.warmRetries = 0
        vp.warmAttempts = {}
        vp.lastError = nil
        vp.inFlightQuery = nil
        vp.inFlightDo = nil
        vp.activeEquippedRestore = nil
        vp.activeBankReturn = nil
        vp.pendingBankReturn = nil
        vp.bankSpaceFull = false
        if vpPicker and vpPicker:IsShown() then vpPicker:Hide() end
        RefreshValdrisBar()
        return AP:RunValdrisStep()
    end

    function SS.onIProgMsg(prefix, msg)
        SS.tryHookValdris()
        msg = tostring(msg or "")
        local now = GetTime()
        if prefix == "ASMSG_IPROG_OPEN" then
            local mode, preSlot = strsplit("\t", msg)
            if tonumber(mode) == 0 then
                AP:StopValdrisAutoUpgrade("closed")
                return
            end
            if type(preSlot) == "string" and preSlot:find(":", 1, true) then
                local pb, ps = strsplit(":", preSlot)
                pb, ps = NormalizeIProgBagSlot(pb, ps)
                if pb and ps then
                    local lk = (type(GetContainerItemLink) == "function") and GetContainerItemLink(pb, ps)
                    if lk then RecordSelectedVisual(pb, ps, lk) end
                end
            end
            AP.After(0.05, function()
                SS.tryHookValdris()
                RefreshValdrisBar()
                if AP:GetSetting("valdrisAutoOpen") == true and IsValdrisFrameOpen() and not vp.running then
                    AP.After(0.08, function()
                        if IsValdrisFrameOpen() and not vp.running and AP:GetSetting("valdrisAutoOpen") == true then
                            AP:StartValdrisAutoUpgrade()
                        end
                    end, "ap_valdris_autoopen")
                end
            end, "ap_valdris_open")
        elseif prefix == "ASMSG_IPROG_HELLO" then
            local proto, maxT, thrMs, rules, en = strsplit(":", msg)
            local thr = tonumber(thrMs) or 3000
            vp.hello = {
                proto = tonumber(proto) or 0,
                maxTier = tonumber(maxT) or 3,
                throttleMs = thr,
                rules = tonumber(rules) or 0,
                enabled = (tonumber(en) or 0) ~= 0,
            }
            vp.throttleMargin = vp.throttleMargin or 0.02
            vp.throttleSec = (thr > 0) and (thr / 1000 + vp.throttleMargin) or 0.02
            RefreshValdrisBar()
        elseif prefix == "ASMSG_IPROG_INFO" then
            local head, costRaw = strsplit("\t", msg)
            if not head then return end
            local bag, slot, guid, entry, sfx, cur, nxt, ruleId, st = strsplit(":", head)
            bag, slot, st = tonumber(bag), tonumber(slot), tonumber(st)
            if not bag or not slot or not st then return end
            local curN, nxtN = tonumber(cur) or 0, tonumber(nxt) or 0
            local guidN = tonumber(guid) or 0
            local ruleN = tonumber(ruleId) or 0
            local sfxN = tonumber(sfx) or 0
            local rBag, rSlot = NormalizeIProgBagSlot(bag, slot)
            local linkHere = (rBag and rSlot and type(GetContainerItemLink) == "function") and GetContainerItemLink(rBag, rSlot) or nil
            local entryNum = tonumber(entry) or 0
            if entryNum > 0 and ruleN > 0 then
                vp.ruleByItem = vp.ruleByItem or {}
                vp.ruleByItem[entryNum .. ":" .. curN] = ruleN
            end
            if (st == 21 or st == 9 or st == 10) and entryNum > 0 then
                SaveValdrisKnownSkip(entryNum, st)
            elseif st == 25 and entryNum > 0 then
                vp.absorbedMaxSession = vp.absorbedMaxSession or {}
                vp.absorbedMaxSession[entryNum .. ":" .. sfxN] = true
            elseif st == 26 then
                MarkValdrisRefundBlocked(rBag, rSlot, nil, linkHere, entryNum)
                if vp.passiveInfo and rBag and rSlot then
                    vp.passiveInfo[rBag .. ":" .. rSlot] = nil
                end
            end
            if linkHere and entryNum > 0 and AP.ExtractItemId and AP.ExtractItemId(linkHere) == entryNum and st ~= 9 and st ~= 10 and st ~= 21 then
                AP.forgeBag = AP.forgeBag or {}
                AP.forgeBag[rBag] = AP.forgeBag[rBag] or {}
                AP.forgeBag[rBag][rSlot] = curN
                if st == 0 and guidN > 0 then
                    vp.passiveInfo = vp.passiveInfo or {}
                    vp.passiveInfo[rBag .. ":" .. rSlot] = {
                        bag = rBag,
                        slot = rSlot,
                        guid = guidN,
                        entry = entryNum,
                        suffix = sfxN,
                        rule = ruleN,
                        cur = curN,
                        nxt = nxtN,
                        link = linkHere,
                        at = now,
                    }
                end
            end
            local q = vp.inFlightQuery
            if not vp.running or not q or q.bag ~= rBag or q.slot ~= rSlot then
                if not vp.running then RefreshValdrisBar() end
                return
            end
            vp.inFlightQuery = nil
            local maxT = AP:GetValdrisMaxTier()
            if st == 0 then
                if curN < maxT and nxtN <= maxT then
                    vp.readyInfo[q.key] = {
                        bag = rBag,
                        slot = rSlot,
                        guid = guidN,
                        entry = entryNum,
                        suffix = sfxN,
                        rule = ruleN,
                        cur = curN,
                        next = nxtN,
                    }
                    if now >= (vp.nextDoAt or 0) then
                        AP:RunValdrisStep()
                    else
                        AP:ScheduleValdrisStep(math_max(0.01, (vp.nextDoAt or now) - now))
                    end
                else
                    vp.skip[q.key] = "max_tier"
                    AP:ScheduleValdrisStep(0.01)
                end
            elseif st == 2 then
                local thr = (vp.hello and vp.hello.throttleMs) or 3000
                vp.cleanStreak = 0
                vp.throttleMargin = math.min(0.20, (vp.throttleMargin or 0.02) + 0.05)
                vp.throttleSec = (thr > 0) and (thr / 1000 + vp.throttleMargin) or 0.02
                vp.nextDoAt = math_max(vp.nextDoAt or 0, now + 0.25)
                AP:ScheduleValdrisStep(0.25)
            elseif st == 3 then
                vp.nextDoAt = math_max(vp.nextDoAt or 0, now + 0.20)
                AP:ScheduleValdrisStep(0.20)
            elseif st == 13 then
                local needTier = (nxtN > 0) and nxtN or (curN + 1)
                local costList, _, anyZero = ParseIProgCostInfo(costRaw)
                if (not costList) or #costList == 0 or anyZero then
                    -- Either 0 of a required resource or no cost breakdown -> block whole tier
                    vp.blockedByTier[needTier] = true
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage(string.format("|cffffd200[Прогрессия]|r Не хватает ресурсов для ступени %d - пропускаю.", needTier))
                    end
                else
                    -- Player still has >0 dust/currency: only block this rule & item so cheaper items still upgrade!
                    if ruleN > 0 then
                        vp.blockedRules = vp.blockedRules or {}
                        vp.blockedRules[ruleN] = true
                    end
                    if DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage(string.format("|cffffd200[Прогрессия]|r Не хватает ресурсов на %s - ищу более дешевые вещи.", tostring(linkHere or entryNum)))
                    end
                end
                vp.skip[q.key] = 13
                AP:ScheduleValdrisStep(0.01)
            elseif st == 25 then
                vp.skip[q.key] = 25
                AP:ScheduleValdrisStep(0.01)
            elseif st == 26 then
                local _, refLbl = MarkValdrisRefundBlocked(rBag, rSlot, nil, linkHere, entryNum)
                vp.skip[q.key] = 26
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cffffb020[Прогрессия]|r Пропуск " .. tostring(linkHere or entryNum) .. ": идет срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "") .. ".")
                end
                AP:ScheduleValdrisStep(0.01)
            else
                vp.skip[q.key] = st
                AP:ScheduleValdrisStep(0.01)
            end
        elseif prefix == "ASMSG_IPROG_RESULT" then
            local head, text = strsplit("\t", msg)
            local st, bag, slot, entry, from, to, newGuid = strsplit(":", head or "")
            st = tonumber(st)
            bag, slot = tonumber(bag), tonumber(slot)
            entry = tonumber(entry) or 0
            from, to = tonumber(from) or 0, tonumber(to) or 0
            local newGuidN = tonumber(newGuid) or 0
            local d = vp.inFlightDo
            if not d then
                if st == 0 then
                    local rBag, rSlot = NormalizeIProgBagSlot(bag, slot)
                    if vp.passiveInfo and rBag and rSlot then
                        vp.passiveInfo[rBag .. ":" .. rSlot] = nil
                    end
                    local newLk = (rBag and rSlot and type(GetContainerItemLink) == "function") and GetContainerItemLink(rBag, rSlot) or nil
                    if rBag and rSlot and newLk and (entry == 0 or not AP.ExtractItemId or AP.ExtractItemId(newLk) == entry) then
                        AP.forgeBag = AP.forgeBag or {}
                        AP.forgeBag[rBag] = AP.forgeBag[rBag] or {}
                        AP.forgeBag[rBag][rSlot] = to
                    end
                    if entry > 0 then
                        if AP.InvalidateItemStatus then AP:InvalidateItemStatus(entry) end
                        if AP.InvalidateZoneCache then AP:InvalidateZoneCache(nil) end
                    end
                    RefreshValdrisBar()
                    if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
                end
                return
            end
            vp.inFlightDo = nil
            if st == 0 then
                vp.doneCount = (vp.doneCount or 0) + 1
                vp.cleanStreak = (vp.cleanStreak or 0) + 1
                -- Slowly recover margin back to 0.02 after 3 clean upgrades so a single lag spike never slows the whole session
                if vp.cleanStreak >= 3 and (vp.throttleMargin or 0.02) > 0.02 then
                    vp.cleanStreak = 0
                    local thrM = (vp.hello and vp.hello.throttleMs) or 3000
                    vp.throttleMargin = math_max(0.02, (vp.throttleMargin or 0.02) - 0.01)
                    vp.throttleSec = (thrM > 0) and (thrM / 1000 + vp.throttleMargin) or 0.02
                end
                local thrSec = vp.throttleSec or 3.02
                local refAt = (d and d.at) or vp.lastDoSentAt or now
                local rtt = math_max(0, math.min(0.6, now - refAt))
                if not vp.minRtt or rtt < vp.minRtt then vp.minRtt = rtt end
                local spikePad = math.min(0.12, math_max(0, rtt - (vp.minRtt or rtt)) * 0.5)
                vp.nextDoAt = math_max(now, refAt + thrSec + spikePad)
                vp.readyInfo = {}
                local rBag, rSlot = NormalizeIProgBagSlot(bag, slot)
                rBag = rBag or d.bag
                rSlot = rSlot or d.slot
                if vp.passiveInfo then
                    if d.bag and d.slot then vp.passiveInfo[d.bag .. ":" .. d.slot] = nil end
                    if rBag and rSlot then vp.passiveInfo[rBag .. ":" .. rSlot] = nil end
                end
                AP.forgeBag = AP.forgeBag or {}
                -- Clear stale tier if recreated item moved out of old slot
                local oldLk = (d.bag and d.slot and type(GetContainerItemLink) == "function") and GetContainerItemLink(d.bag, d.slot) or nil
                if d.bag and d.slot and (not oldLk or (entry > 0 and AP.ExtractItemId and AP.ExtractItemId(oldLk) ~= entry)) then
                    if AP.forgeBag[d.bag] then AP.forgeBag[d.bag][d.slot] = nil end
                end
                local newLk = (rBag and rSlot and type(GetContainerItemLink) == "function") and GetContainerItemLink(rBag, rSlot) or nil
                if rBag and rSlot and newLk and (entry == 0 or not AP.ExtractItemId or AP.ExtractItemId(newLk) == entry) then
                    AP.forgeBag[rBag] = AP.forgeBag[rBag] or {}
                    AP.forgeBag[rBag][rSlot] = to
                    vp.pendingRelocate = nil
                    if vp.activeEquippedRestore and vp.activeEquippedRestore.entry == entry then
                        vp.activeEquippedRestore.bag = rBag
                        vp.activeEquippedRestore.slot = rSlot
                    end
                    if vp.activeBankReturn and vp.activeBankReturn.entry == entry then
                        vp.activeBankReturn.bag = rBag
                        vp.activeBankReturn.slot = rSlot
                        vp.activeBankReturn.link = newLk or vp.activeBankReturn.link
                    end
                elseif entry > 0 then
                    vp.pendingRelocate = {
                        entry = entry,
                        sfx = d.sfx,
                        newGuid = newGuidN,
                        fromBag = d.bag,
                        fromSlot = d.slot,
                        rBag = rBag,
                        rSlot = rSlot,
                        to = to,
                        beforeLinks = d.beforeLinks,
                        at = now,
                    }
                    -- Try immediate full-bag scan in case BAG_UPDATE already landed before ASMSG_IPROG_RESULT!
                    ResolvePendingRelocate()
                end
                local slotPfx = (d.bag or 0) .. ":" .. (d.slot or 0) .. ":"
                for k in pairs(vp.skip) do
                    if k:sub(1, #slotPfx) == slotPfx then vp.skip[k] = nil end
                end
                if entry > 0 then
                    if AP.InvalidateItemStatus then AP:InvalidateItemStatus(entry) end
                    if AP.InvalidateZoneCache then AP:InvalidateZoneCache(nil) end
                end
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff40ff40[Прогрессия]|r +%d: %s (%d -> %d)", vp.doneCount, tostring(d.link or d.name or entry), from, to))
                end
                RefreshValdrisRunningBtn()
                if vp.running then
                    AP:ScheduleValdrisStep(vp.pendingRelocate and 0.03 or 0.01)
                end
            elseif st == 2 then
                local thr = (vp.hello and vp.hello.throttleMs) or 3000
                vp.cleanStreak = 0
                vp.throttleMargin = math.min(0.20, (vp.throttleMargin or 0.02) + 0.05)
                vp.throttleSec = (thr > 0) and (thr / 1000 + vp.throttleMargin) or 0.02
                vp.nextDoAt = now + 0.25
                if vp.running then AP:ScheduleValdrisStep(0.25) end
            elseif st == 13 then
                local needTier = (to > 0) and to or ((from or 0) + 1)
                if (d.rule or 0) > 0 then
                    vp.blockedRules = vp.blockedRules or {}
                    vp.blockedRules[d.rule] = true
                else
                    vp.blockedByTier[needTier] = true
                end
                vp.skip[d.key] = 13
                vp.lastError = (text and text ~= "") and text or "Не хватает ресурсов"
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. vp.lastError .. " (пропускаю ступень " .. needTier .. ").")
                end
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            elseif st == 25 then
                if entry > 0 then
                    vp.absorbedMaxSession = vp.absorbedMaxSession or {}
                    vp.absorbedMaxSession[entry .. ":" .. (d.sfx or 0)] = true
                end
                vp.skip[d.key] = 25
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            elseif st == 26 then
                local rBag, rSlot = NormalizeIProgBagSlot(bag, slot)
                local lkNow = (rBag and rSlot and type(GetContainerItemLink) == "function") and GetContainerItemLink(rBag, rSlot) or (d and d.link)
                local _, refLbl = MarkValdrisRefundBlocked(rBag or (d and d.bag), rSlot or (d and d.slot), nil, lkNow, entry)
                vp.skip[d.key] = 26
                vp.lastError = "Срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "")
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cffffb020[Прогрессия]|r Пропуск " .. tostring(d.name or entry) .. ": идет срок возврата торговцу" .. (refLbl and (" (" .. refLbl .. ")") or "") .. ".")
                end
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            else
                vp.skip[d.key] = st or "err"
                vp.lastError = (text and text ~= "") and text or ("Код " .. tostring(st))
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cffff8040[Прогрессия]|r Пропуск " .. tostring(d.name or entry) .. ": " .. vp.lastError)
                end
                if vp.running then AP:ScheduleValdrisStep(0.01) end
            end
        end
    end

    function SS.onValdrisBagUpdate()
        local hasPendingOps = (vp.pendingRelocate ~= nil) or (vp.pendingUnequip ~= nil)
            or (vp.pendingBankTake ~= nil) or (vp.pendingBankReturn ~= nil)
            or (vp.activeEquippedRestore ~= nil) or (vp.activeBankReturn ~= nil)
        local isOpen = IsValdrisFrameOpen()
        if not isOpen and not hasPendingOps then return end
        local anyResolved = false
        if ResolvePendingRelocate() then anyResolved = true end
        if CheckPendingUnequip() then anyResolved = true end
        if CheckPendingBankTake() then anyResolved = true end
        if CheckPendingBankReturn() then anyResolved = true end
        if not vp.running and not vp.pendingRelocate then
            if vp.activeEquippedRestore then RestoreActiveEquippedItem() end
            if vp.activeBankReturn and GetTime() >= ((vp.lastIbSendAt or 0) + 0.16) then ReturnActiveBankItem() end
        end
        if not isOpen then return end
        if vp.running then
            RefreshValdrisRunningBtn()
            if anyResolved or (not vp.inFlightDo and not vp.inFlightQuery and GetTime() >= (vp.nextDoAt or 0)) then
                AP:ScheduleValdrisStep(0.01)
            end
        else
            RefreshValdrisBar()
            if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
        end
    end

    local function RefreshValdrisSortMenu()
        if not vpSortMenu then return end
        local curKey = AP:GetValdrisSort()
        for _, r in ipairs(vpSortMenu.rows or {}) do
            local active = (r.sortKey == curKey)
            PS.PaintBtn(r, active and "green" or "dark")
            if r.label then
                r.label:SetText((active and "|cff40ff40[V]|r " or "    ") .. (r.sortDef and r.sortDef.menuLabel or ""))
            end
        end
    end

    local function EnsureValdrisSortMenu(ownerParent)
        if vpSortMenu then return vpSortMenu end
        local menuHost = rawget(_G, "ItemProgressFrame") or rawget(_G, "UIParent") or ownerParent
        local dismissHost = rawget(_G, "UIParent") or menuHost
        local bgDismiss = CreateFrame("Button", "AP_ValdrisSortDismiss", dismissHost)
        bgDismiss:SetAllPoints(dismissHost)
        bgDismiss:SetFrameStrata("FULLSCREEN_DIALOG")
        bgDismiss:SetFrameLevel(18)
        bgDismiss:EnableMouse(true)
        bgDismiss:Hide()

        local m = CreateFrame("Frame", "AP_ValdrisSortMenu", menuHost)
        local rowH = 22
        m:SetSize(272, #VALDRIS_SORT_MODES * rowH + 30)
        m:SetFrameStrata("FULLSCREEN_DIALOG")
        m:SetFrameLevel(20)
        m:EnableMouse(true)
        m:SetClampedToScreen(true)
        m:Hide()
        PS.StyleBox(m, 0.94, true)
        m:SetBackdropBorderColor(0.78, 0.64, 0.32, 0.24)
        bgDismiss:SetScript("OnClick", function() m:Hide() end)
        m.dismissOverlay = bgDismiss

        local hdr = m:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if PS.ApplyFont then PS.ApplyFont(hdr, "H", 12) end
        hdr:SetPoint("TOPLEFT", 8, -7)
        hdr:SetText("|cffffd200Порядок ковки и списка|r")

        local xBtn = CreateFrame("Button", nil, m)
        xBtn:SetPoint("TOPRIGHT", -5, -5)
        PS.StyleClose(xBtn, 16)
        xBtn:SetFrameStrata("FULLSCREEN_DIALOG")
        xBtn:SetFrameLevel(25)
        xBtn:SetScript("OnClick", function() m:Hide() end)
        m.closeBtn = xBtn

        m.rows = {}
        for i, sm in ipairs(VALDRIS_SORT_MODES) do
            local rb = PS.MakeBtn(m, 256, 20, sm.menuLabel, "dark")
            rb:SetFrameStrata("FULLSCREEN_DIALOG")
            rb:SetFrameLevel(25)
            rb:SetPoint("TOPLEFT", m, "TOPLEFT", 8, -(24 + (i - 1) * rowH))
            if rb.label then
                rb.label:ClearAllPoints()
                rb.label:SetPoint("LEFT", rb, "LEFT", 6, 0)
                rb.label:SetPoint("RIGHT", rb, "RIGHT", -6, 0)
                rb.label:SetJustifyH("LEFT")
                if rb.label.SetWordWrap then rb.label:SetWordWrap(false) end
            end
            rb.sortKey = sm.key
            rb.sortDef = sm
            rb:SetScript("OnClick", function(self)
                AP:SetValdrisSort(self.sortKey)
                m:Hide()
            end)
            rb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("|cffffd200" .. self.sortDef.menuLabel .. "|r")
                GameTooltip:AddLine(self.sortDef.desc, 0.9, 0.9, 0.9, true)
                GameTooltip:Show()
            end)
            rb:SetScript("OnLeave", function() GameTooltip:Hide() end)
            m.rows[#m.rows + 1] = rb
        end
        m:SetScript("OnShow", function()
            if bgDismiss then bgDismiss:Show() end
        end)
        m:SetScript("OnHide", function()
            if bgDismiss then bgDismiss:Hide() end
            if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
        end)

        vpSortMenu = m
        m.UpdateActive = RefreshValdrisSortMenu
        RefreshValdrisSortMenu()
        return m
    end

    local function ToggleValdrisSortMenu(anchorBtn)
        local m = EnsureValdrisSortMenu(anchorBtn)
        if m:IsShown() and m.anchorBtn == anchorBtn then
            m:Hide()
            return
        end
        RefreshValdrisSortMenu()
        m:SetFrameStrata("FULLSCREEN_DIALOG")
        m:SetFrameLevel(20)
        if m.dismissOverlay then
            m.dismissOverlay:SetFrameStrata("FULLSCREEN_DIALOG")
            m.dismissOverlay:SetFrameLevel(18)
        end
        if m.closeBtn then
            m.closeBtn:SetFrameStrata("FULLSCREEN_DIALOG")
            m.closeBtn:SetFrameLevel(25)
        end
        for _, rb in ipairs(m.rows or {}) do
            rb:SetFrameStrata("FULLSCREEN_DIALOG")
            rb:SetFrameLevel(25)
        end
        m.anchorBtn = anchorBtn
        m:ClearAllPoints()
        m:SetPoint("TOPLEFT", anchorBtn, "BOTTOMLEFT", 0, -3)
        m:Show()
    end

    local function CreateValdrisSortButton(parent, width, height, ttAnchor)
        local btn = PS.MakeBtn(parent, width, height or 20, "Сорт: По умолч.", "dark")
        btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        if btn.label then
            btn.label:ClearAllPoints()
            btn.label:SetPoint("LEFT", btn, "LEFT", 5, 0)
            btn.label:SetPoint("RIGHT", btn, "RIGHT", -5, 0)
            btn.label:SetJustifyH("CENTER")
            if btn.label.SetWordWrap then btn.label:SetWordWrap(false) end
        end
        RefreshValdrisSortButton(btn)
        btn:SetScript("OnClick", function(self, mBtn)
            if mBtn == "RightButton" then
                AP:CycleValdrisSort(1)
                if vpSortMenu and vpSortMenu:IsShown() then RefreshValdrisSortMenu() end
            else
                ToggleValdrisSortMenu(self)
            end
        end)
        btn:SetScript("OnEnter", function(self)
            local def = GetValdrisSortDef(AP:GetValdrisSort())
            GameTooltip:SetOwner(self, ttAnchor or "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Сортировка ковки у Вальдриса|r")
            GameTooltip:AddLine("Сейчас: |cff40ff40" .. def.menuLabel .. "|r", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine(def.desc, 0.85, 0.9, 1.0, true)
            GameTooltip:AddLine("ЛКМ: выбрать режим сортировки | ПКМ: переключить дальше.", 0.4, 1.0, 0.4, true)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return btn
    end

    local function EnsureValdrisPicker(ipf, anchorBtn)
        if vpPicker then return vpPicker end
        local pf = CreateFrame("Frame", "AP_ValdrisPickerFrame", ipf)
        pf:SetSize(486, 352)
        pf:SetPoint("TOPLEFT", anchorBtn, "BOTTOMLEFT", 0, -4)
        pf:SetFrameStrata("DIALOG")
        pf:SetFrameLevel((ipf.GetFrameLevel and ipf:GetFrameLevel() or 1) + 30)
        pf:EnableMouse(true)
        pf:SetClampedToScreen(true)
        pf:Hide()
        PS.StyleBox(pf, 0.94, true)
        pf:SetBackdropBorderColor(0.78, 0.64, 0.32, 0.24)

        if PS and PS.MakeMedallion then
            local vpEmb = PS.MakeMedallion(pf, 20, "ii_forge", DEFAULT_PICK_ICON, false)
            vpEmb:SetPoint("TOPLEFT", 10, -7)
            pf._emblem = vpEmb
        end

        local title = pf:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        if PS.ApplyFont then PS.ApplyFont(title, "H", 13.5) end
        title:SetPoint("TOPLEFT", (PS and PS.MakeMedallion) and 35 or 10, -8)
        title:SetText("|cffffd200Выбор предмета для улучшения|r")

        local closeBtn = CreateFrame("Button", nil, pf)
        closeBtn:SetPoint("TOPRIGHT", -6, -6)
        PS.StyleClose(closeBtn, 20)
        closeBtn:SetScript("OnClick", function() pf:Hide() end)

        local pSortBtn = CreateValdrisSortButton(pf, 148, 18, "ANCHOR_TOP")
        pSortBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
        pf.sortBtn = pSortBtn
        pf:SetScript("OnHide", function()
            if vpSortMenu and vpSortMenu:IsShown() and vpSortMenu.anchorBtn == pSortBtn then
                vpSortMenu:Hide()
            end
        end)

        pf.filterKind = "all"
        pf.offset = 0
        pf.listData = {}

        local fBtns = {}
        local tabs = {
            { k = "all", txt = "Все", w = 42 },
            { k = "bags", txt = "Сумки", w = 56 },
            { k = "equipped", txt = "Надетые", w = 64 },
            { k = "bank", txt = "Банк вещей", w = 82 },
        }
        local prevTab = nil
        for _, td in ipairs(tabs) do
            local b = PS.MakeBtn(pf, td.w, 20, td.txt, "dark")
            if prevTab then
                b:SetPoint("LEFT", prevTab, "RIGHT", 3, 0)
            else
                b:SetPoint("TOPLEFT", 10, -30)
            end
            b.key = td.k
            b:SetScript("OnClick", function(self)
                pf.filterKind = self.key
                pf.offset = 0
                RefreshValdrisPicker()
            end)
            fBtns[#fBtns + 1] = b
            prevTab = b
        end
        pf.filterBtns = fBtns

        local srchBg = CreateFrame("Frame", nil, pf)
        srchBg:SetPoint("LEFT", prevTab, "RIGHT", 6, 0)
        srchBg:SetPoint("RIGHT", pf, "RIGHT", -10, 0)
        srchBg:SetHeight(20)
        if PS.StyleInput then PS.StyleInput(srchBg) else PS.StyleBox(srchBg, 0.75, false) end
        local srch = CreateFrame("EditBox", nil, srchBg)
        srch:SetAllPoints(srchBg)
        if srch.SetTextInsets then srch:SetTextInsets(6, 6, 0, 0) end
        if PS.WireEditBox then
            PS.WireEditBox(srch, srchBg)
        else
            if srchBg.EnableMouse then srchBg:EnableMouse(true) end
            if srch.EnableMouse then srch:EnableMouse(true) end
            if srch.SetAutoFocus then srch:SetAutoFocus(false) end
            if srch.SetFontObject and GameFontHighlightSmall then srch:SetFontObject(GameFontHighlightSmall) end
            if srch.SetTextColor then srch:SetTextColor(0.95, 0.96, 0.98, 1) end
            srchBg:SetScript("OnMouseDown", function() if srch.SetFocus then srch:SetFocus() end end)
            srch:SetScript("OnMouseDown", function(self) if self.SetFocus then self:SetFocus() end end)
        end
        if PS.ApplyFont then PS.ApplyFont(srch, "R", 11.5) end
        if srch.SetFrameLevel and srchBg.GetFrameLevel then
            srch:SetFrameLevel((srchBg:GetFrameLevel() or 1) + 2)
        end
        local srchPh = srchBg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        if PS.ApplyFont then PS.ApplyFont(srchPh, "R", 11.5) end
        srchPh:SetPoint("LEFT", srchBg, "LEFT", 7, 0)
        srchPh:SetText("|cff64748bПоиск предмета...|r")
        local function UpdateSrchPh()
            local t = srch.GetText and srch:GetText() or ""
            local focused = (type(GetCurrentKeyBoardFocus) == "function" and GetCurrentKeyBoardFocus() == srch)
                or (srch.HasFocus and srch:HasFocus())
            if t ~= "" or focused then srchPh:Hide() else srchPh:Show() end
        end
        if srch.HookScript then
            srch:HookScript("OnEditFocusGained", UpdateSrchPh)
            srch:HookScript("OnEditFocusLost", UpdateSrchPh)
        end
        srch:SetScript("OnEscapePressed", function(self) self:ClearFocus(); pf:Hide() end)
        srch:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
        srch:SetScript("OnTextChanged", function()
            UpdateSrchPh()
            pf.offset = 0
            RefreshValdrisPicker()
        end)
        pf.searchBox = srch

        local emptyFs = pf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        if PS.ApplyFont then PS.ApplyFont(emptyFs, "R", 12) end
        emptyFs:SetPoint("CENTER", 0, -10)
        emptyFs:SetText("Нет подходящих вещей")
        emptyFs:Hide()
        pf.emptyFs = emptyFs

        local ROWS = 8
        local RenderValdrisRows
        local sf = PS.AttachScroll(pf, ROWS * 33, 33, ROWS, function(offArg)
            pf.offset = offArg or 0
            if RenderValdrisRows then RenderValdrisRows() end
        end)
        sf:SetPoint("TOPLEFT", pf, "TOPLEFT", 10, -56)
        sf:SetPoint("BOTTOMRIGHT", pf, "BOTTOMRIGHT", -8, 28)
        pf.sf = sf

        local rows = {}
        for i = 1, ROWS do
            local r = CreateFrame("Button", nil, sf)
            r:SetSize(446, 32)
            r:SetPoint("TOPLEFT", 0, -(i - 1) * 33)
            PS.StyleScrollRow(r, (i % 2) == 1)

            local icBox = CreateFrame("Frame", nil, r)
            icBox:SetSize(28, 28)
            icBox:SetPoint("LEFT", 4, 0)
            PS.StyleBox(icBox, 0.78, false)
            r.iconBox = icBox

            local ic = icBox:CreateTexture(nil, "ARTWORK")
            ic:SetPoint("TOPLEFT", 1, -1)
            ic:SetPoint("BOTTOMRIGHT", -1, 1)
            ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r.icon = ic

            local icOv = CreateFrame("Frame", nil, icBox)
            icOv:SetAllPoints(icBox)
            icOv:SetFrameLevel((icBox.GetFrameLevel and icBox:GetFrameLevel() or 1) + 3)
            r.iconOv = icOv

            local fb = icOv:CreateTexture(nil, "OVERLAY")
            fb:SetSize(13, 13)
            fb:SetPoint("BOTTOMRIGHT", icBox, "BOTTOMRIGHT", 2, -2)
            fb:Hide()
            r.forgeBadge = fb

            local ac = icOv:CreateTexture(nil, "OVERLAY")
            ac:SetSize(11, 11)
            ac:SetPoint("TOPRIGHT", icBox, "TOPRIGHT", 1, 1)
            ac:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
            ac:Hide()
            r.absChk = ac

            local nm = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS.ApplyFont then PS.ApplyFont(nm, "B", 11.5) end
            nm:SetPoint("TOPLEFT", icBox, "TOPRIGHT", 6, -1)
            nm:SetSize(294, 14)
            nm:SetJustifyH("LEFT")
            if nm.SetWordWrap then nm:SetWordWrap(false) end
            r.nameFs = nm

            local sub = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            if PS.ApplyFont then PS.ApplyFont(sub, "R", 10.5) end
            sub:SetPoint("BOTTOMLEFT", icBox, "BOTTOMRIGHT", 6, 1)
            sub:SetSize(294, 12)
            sub:SetJustifyH("LEFT")
            if sub.SetWordWrap then sub:SetWordWrap(false) end
            r.subFs = sub

            local st = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            if PS.ApplyFont then PS.ApplyFont(st, "B", 11) end
            st:SetPoint("RIGHT", r, "RIGHT", -6, 0)
            st:SetSize(104, 26)
            st:SetJustifyH("RIGHT")
            r.statusFs = st

            r:SetScript("OnEnter", function(self)
                local d = self.itemData
                if not d or not GameTooltip then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                if d.isEquipped then
                    pcall(GameTooltip.SetInventoryItem, GameTooltip, "player", d.invSlot)
                elseif d.isBank then
                    if d.link then pcall(GameTooltip.SetHyperlink, GameTooltip, d.link) end
                else
                    pcall(GameTooltip.SetBagItem, GameTooltip, d.bag, d.slot)
                end
                GameTooltip:AddLine(" ")
                if d.statusKey == "morkel" then
                    GameTooltip:AddLine("Эту сетовую вещь улучшает другой мастер (не Прогрессия).", 1.0, 0.62, 0.25, true)
                elseif d.statusKey == "warming" then
                    GameTooltip:AddLine("Загрузка информации о предмете с сервера...", 0.75, 0.75, 0.75, true)
                elseif d.statusKey == "no_rule" then
                    GameTooltip:AddLine("Этот предмет не улучшается в Прогрессии.", 0.75, 0.75, 0.75, true)
                elseif d.isEquipped then
                    GameTooltip:AddLine("Клик: снять в сумку и выбрать для улучшения.", 0.4, 1.0, 0.4, true)
                elseif d.isBank then
                    GameTooltip:AddLine("Клик: забрать из Банка вещей и выбрать для улучшения.", 0.65, 0.55, 1.0, true)
                else
                    GameTooltip:AddLine("Клик: выбрать для улучшения.", 0.4, 1.0, 0.4, true)
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function()
                if GameTooltip then GameTooltip:Hide() end
            end)
            r:SetScript("OnClick", function(self)
                local d = self.itemData
                if not d then return end
                if not IsValdrisDispTabOpen() and (d.statusKey == "morkel" or d.statusKey == "no_rule") then
                    if DEFAULT_CHAT_FRAME then
                        local msg = (d.statusKey == "morkel") and "Эту сетовую вещь улучшает другой мастер (не Прогрессия)." or "Этот предмет не улучшается в Прогрессии."
                        DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. msg)
                    end
                    return
                end
                if d.isEquipped then
                    local ok, reason = AP:PickEquippedItemForValdris(d.invSlot)
                    if not ok and DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. tostring(reason))
                    end
                elseif d.isBank then
                    local ok, reason = AP:PickBankItemForValdris(d.ibGuid, d.link, d.forge)
                    if not ok and DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. tostring(reason))
                    end
                else
                    local ok, reason = AP:PickBagItemForValdris(d.bag, d.slot)
                    if not ok and reason and DEFAULT_CHAT_FRAME then
                        DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. tostring(reason))
                    end
                end
            end)
            rows[i] = r
        end
        pf.rows = rows

        local footFs = pf:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        if PS.ApplyFont then PS.ApplyFont(footFs, "R", 11) end
        footFs:SetPoint("BOTTOMLEFT", 10, 8)
        footFs:SetText("Колесо / ползунок: прокрутка | Alt+ЛКМ: сумка или слот")
        pf.footFs = footFs

        local pageFs = pf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(pageFs, "B", 11) end
        pageFs:SetPoint("BOTTOMRIGHT", -10, 8)
        pf.pageFs = pageFs

        pf:EnableMouseWheel(true)
        pf:SetScript("OnMouseWheel", function(_, delta)
            if sf and sf._OnWheel then sf:_OnWheel(delta) end
        end)

        RenderValdrisRows = function()
            if not vpPicker then return end
            local data = vpPicker.listData or {}
            local total = #data
            local off = vpPicker.offset or 0
            if total == 0 then vpPicker.emptyFs:Show() else vpPicker.emptyFs:Hide() end
            for i = 1, ROWS do
                local r = vpPicker.rows[i]
                local d = data[off + i]
                if d then
                    r.itemData = d
                    r.icon:SetTexture(d.tex or DEFAULT_PICK_ICON)
                    local fTier = d.forge or 0
                    local fv = FORGE_VIS[fTier]
                    ApplyForgeIconVisual(r.iconBox, r.forgeBadge, r.absChk, fTier, d.qual, (d.statusKey == "ready" or d.statusKey == "max_tier"))
                    local qr, qg, qb = 1, 1, 1
                    if type(GetItemQualityColor) == "function" then
                        local r1, g1, b1 = GetItemQualityColor(d.qual or 1)
                        if r1 then qr, qg, qb = r1, g1, b1 end
                    end
                    r.nameFs:SetText(CropText(d.name, 42))
                    r.nameFs:SetTextColor(qr, qg, qb)
                    local forgeLbl = fv and string.format("  |c%s[%s]|r", fv.hex, fv.name) or ""
                    local statStr = (d.coreStats and d.coreStats > 0) and ("  |cff98c8ff" .. d.coreStats .. " ст.|r") or ""
                    if d.isEquipped then
                        r.subFs:SetText("|cffffd200[Надето: " .. tostring(d.slotLabel) .. "]|r  ilvl " .. (d.ilvl or 0) .. statStr .. forgeLbl)
                    elseif d.isBank then
                        r.subFs:SetText("|cffa78bfa[Банк вещей]|r  ilvl " .. (d.ilvl or 0) .. statStr .. forgeLbl)
                    else
                        r.subFs:SetText("|cff38bdf8[Сумка " .. d.bag .. ":" .. d.slot .. "]|r  ilvl " .. (d.ilvl or 0) .. statStr .. forgeLbl)
                    end
                    r.statusFs:SetText(d.statusTag or "")
                    r:Show()
                else
                    r.itemData = nil
                    ApplyForgeIconVisual(r.iconBox, r.forgeBadge, r.absChk, 0, nil, false)
                    r:Hide()
                end
            end
            vpPicker.pageFs:SetText(string.format("%d/%d", total > 0 and (off + 1) or 0, total))
        end

        RefreshValdrisPicker = function()
            if not vpPicker then return end
            for _, b in ipairs(vpPicker.filterBtns or {}) do
                PS.PaintBtn(b, b.key == vpPicker.filterKind and "green" or "dark")
            end
            RefreshValdrisSortButton(vpPicker.sortBtn)
            if vpSortMenu and vpSortMenu:IsShown() then RefreshValdrisSortMenu() end
            local txt = vpPicker.searchBox and vpPicker.searchBox:GetText() or ""
            local data = AP:GetValdrisPickerItems(vpPicker.filterKind, txt)
            vpPicker.listData = data
            local total = #data
            if vpPicker.sf then
                vpPicker.sf.offset = vpPicker.offset or 0
                vpPicker.sf:SetTotal(total, true)
            else
                RenderValdrisRows()
            end
        end
        SS.valdrisRefreshPicker = function()
            if vpPicker and vpPicker:IsShown() then RefreshValdrisPicker() end
        end
        SS.valdrisRefreshBar = RefreshValdrisBar

        vpPicker = pf
        return pf
    end

    local function EnsureValdrisBar(ipf)
        if vpBar then return vpBar end
        local f = CreateFrame("Frame", "AP_ValdrisAutoBar", ipf)
        f:SetSize(674, 26)
        f:SetPoint("TOPLEFT", ipf, "TOPLEFT", 14, -45)
        f:SetFrameStrata("HIGH")
        f:SetFrameLevel((ipf.GetFrameLevel and ipf:GetFrameLevel() or 1) + 12)
        PS.StyleBox(f, 0.90, true)
        f:SetBackdropBorderColor(0.78, 0.64, 0.32, 0.24)

        local pickBtn = PS.MakeBtn(f, 138, 20, "", "dark")
        pickBtn:SetPoint("LEFT", f, "LEFT", 5, 0)
        pickBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        local pBox = CreateFrame("Frame", nil, pickBtn)
        pBox:SetSize(18, 18)
        pBox:SetPoint("LEFT", pickBtn, "LEFT", 4, 0)
        PS.StyleBox(pBox, 0.85, false)
        pickBtn.iconBox = pBox
        local pIc = pBox:CreateTexture(nil, "ARTWORK")
        pIc:SetPoint("TOPLEFT", 1, -1)
        pIc:SetPoint("BOTTOMRIGHT", -1, 1)
        pIc:SetTexture(DEFAULT_PICK_ICON)
        if type(DEFAULT_PICK_ICON) == "string" and DEFAULT_PICK_ICON:find("PrimeHub\\tex\\", 1, true) then
            pIc:SetTexCoord(0, 1, 0, 1)
        else
            pIc:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
        pickBtn.icon = pIc
        local pOv = CreateFrame("Frame", nil, pBox)
        pOv:SetAllPoints(pBox)
        pOv:SetFrameLevel((pBox.GetFrameLevel and pBox:GetFrameLevel() or 1) + 3)
        local pBadge = pOv:CreateTexture(nil, "OVERLAY")
        pBadge:SetSize(10, 10)
        pBadge:SetPoint("BOTTOMRIGHT", pBox, "BOTTOMRIGHT", 2, -2)
        pBadge:Hide()
        pickBtn.forgeBadge = pBadge
        if pickBtn.label then
            pickBtn.label:ClearAllPoints()
            pickBtn.label:SetPoint("LEFT", pBox, "RIGHT", 5, 0)
            pickBtn.label:SetPoint("RIGHT", pickBtn, "RIGHT", -5, 0)
            pickBtn.label:SetJustifyH("LEFT")
            if pickBtn.label.SetWordWrap then pickBtn.label:SetWordWrap(false) end
            pickBtn.label:SetText("Выбрать вещь")
        end
        EnsureValdrisPicker(ipf, pickBtn)
        pickBtn:SetScript("OnClick", function(_, mBtn)
            if vpSortMenu then vpSortMenu:Hide() end
            if mBtn == "RightButton" then
                vp.lastPicked = nil
                RefreshValdrisBar()
                if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
                return
            end
            local pf = EnsureValdrisPicker(ipf, pickBtn)
            if pf:IsShown() then
                pf:Hide()
            else
                if RefreshValdrisPicker then RefreshValdrisPicker() end
                pf:Show()
            end
        end)
        pickBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Выбор предмета для улучшения|r")
            GameTooltip:AddLine("ЛКМ: открыть список вещей с иконками (включая надетые на персонаже).", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("ALT + ЛКМ: по любой вещи в сумке или в окне персонажа -> сразу снять в сумку и выбрать!", 0.4, 1.0, 0.4, true)
            GameTooltip:AddLine("ПКМ: сбросить иконку выбора.", 0.7, 0.8, 0.9, true)
            GameTooltip:Show()
        end)
        pickBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.pickBtn = pickBtn

        local goBtn = PS.MakeBtn(f, 92, 20, "Улучшать (0)", "dark")
        goBtn:SetPoint("LEFT", pickBtn, "RIGHT", 3, 0)
        goBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        goBtn:SetScript("OnClick", function(_, mBtn)
            if vpSortMenu then vpSortMenu:Hide() end
            if vp.running then
                AP:StopValdrisAutoUpgrade("user")
            elseif mBtn == "RightButton" then
                vp.skip = {}
                vp.blockedByTier = {}
                vp.blockedRules = {}
                vp.absorbedMaxSession = {}
                vp.sortMetaCache = {}
                vp.readyInfo = {}
                vp.bankSpaceFull = false
                local sum = AP:GetValdrisUpgradeSummary(false)
                if DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage(string.format("|cff38bdf8[Прогрессия]|r Найдено к улучшению: %d (цель<=%d, сорт=%s, Банк вещей=%s, надетые=%s).",
                        sum.totalEligible or 0, sum.maxTier or 3, tostring(sum.sortMode or "default"), sum.includeBank and "да" or "нет", sum.includeEquipped and "да" or "нет"))
                end
                RefreshValdrisBar()
            else
                local ok, reason = AP:StartValdrisAutoUpgrade()
                if not ok and reason ~= "done" and reason ~= "closed" and reason ~= "warming" and reason ~= "stopped" and DEFAULT_CHAT_FRAME then
                    DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. tostring(reason or "нет подходящих вещей"))
                end
            end
        end)
        goBtn:SetScript("OnEnter", function(self)
            local sum = AP:GetValdrisUpgradeSummary(false)
            local sDef = GetValdrisSortDef(sum.sortMode)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Автоулучшение вещей (AttuneParser)|r")
            GameTooltip:AddLine("ЛКМ: старт/стоп авто-повышения ковки для поглощенных несетовых вещей (сумки + Банк вещей).", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("ПКМ: пересканировать.", 0.4, 1.0, 0.4, true)
            GameTooltip:AddLine("Порядок ковки: " .. sDef.menuLabel, 0.95, 0.85, 0.4, true)
            GameTooltip:AddLine(string.format("Готово к улучшению: %d | Улучшено за сессию: %d", sum.totalEligible or 0, sum.doneCount or 0), 0.7, 0.85, 1.0, true)
            GameTooltip:Show()
        end)
        goBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.goBtn = goBtn

        local tierBtn = PS.MakeBtn(f, 102, 20, "Цель: Титан (3)", "dark")
        tierBtn:SetPoint("LEFT", goBtn, "RIGHT", 3, 0)
        tierBtn:SetScript("OnClick", function()
            if vpSortMenu then vpSortMenu:Hide() end
            AP:CycleValdrisMaxTier()
        end)
        tierBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Потолок автоулучшения")
            GameTooltip:AddLine("ЛКМ: переключить максимальную ступень (1 - Эпический / 2 - Легендарный / 3 - Титанический).", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        tierBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.tierBtn = tierBtn

        local sortBtn = CreateValdrisSortButton(f, 132, 20, "ANCHOR_TOP")
        sortBtn:SetPoint("LEFT", tierBtn, "RIGHT", 3, 0)
        f.sortBtn = sortBtn

        local incBkChk = CreateFrame("Button", nil, f)
        incBkChk:SetPoint("LEFT", sortBtn, "RIGHT", 5, 0)
        incBkChk:SetSize(54, 20)
        local bBox = CreateFrame("Frame", nil, incBkChk)
        bBox:SetPoint("LEFT", incBkChk, "LEFT", 0, 0)
        bBox:SetSize(15, 15)
        PS.StyleBox(bBox, 0.55, false)
        local bmk = bBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if PS.ApplyFont then PS.ApplyFont(bmk, "B", 10.5) end
        bmk:SetPoint("CENTER", 0, 0)
        local blbl = incBkChk:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(blbl, "R", 11) end
        blbl:SetPoint("LEFT", bBox, "RIGHT", 4, 0)
        blbl:SetText("Банк")
        incBkChk._box = bBox
        incBkChk._mk = bmk
        incBkChk:SetScript("OnClick", function()
            AP:SetValdrisIncludeBank(not (AP:GetSetting("valdrisIncludeBank") ~= false))
        end)
        incBkChk:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Брать вещи из Банка вещей")
            GameTooltip:AddLine("Если включено, автоулучшение забирает подходящие вещи из Банка вещей, улучшает и возвращает их обратно.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        incBkChk:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.incBkChk = incBkChk

        local incEqChk = CreateFrame("Button", nil, f)
        incEqChk:SetPoint("LEFT", incBkChk, "RIGHT", 3, 0)
        incEqChk:SetSize(72, 20)
        local eBox = CreateFrame("Frame", nil, incEqChk)
        eBox:SetPoint("LEFT", incEqChk, "LEFT", 0, 0)
        eBox:SetSize(15, 15)
        PS.StyleBox(eBox, 0.55, false)
        local emk = eBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if PS.ApplyFont then PS.ApplyFont(emk, "B", 10.5) end
        emk:SetPoint("CENTER", 0, 0)
        local elbl = incEqChk:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(elbl, "R", 11) end
        elbl:SetPoint("LEFT", eBox, "RIGHT", 4, 0)
        elbl:SetText("Надетые")
        incEqChk._box = eBox
        incEqChk._mk = emk
        incEqChk:SetScript("OnClick", function()
            AP:SetValdrisIncludeEquipped(not (AP:GetSetting("valdrisIncludeEquipped") == true))
        end)
        incEqChk:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Автоснятие надетых вещей для улучшения")
            GameTooltip:AddLine("Если включено, автоулучшение снимает подходящие надетые вещи в сумку, улучшает их и надевает обратно.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        incEqChk:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.incEqChk = incEqChk

        local autoChk = CreateFrame("Button", nil, f)
        autoChk:SetPoint("LEFT", incEqChk, "RIGHT", 3, 0)
        autoChk:SetSize(54, 20)
        local cBox = CreateFrame("Frame", nil, autoChk)
        cBox:SetPoint("LEFT", autoChk, "LEFT", 0, 0)
        cBox:SetSize(15, 15)
        PS.StyleBox(cBox, 0.55, false)
        local mk = cBox:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        if PS.ApplyFont then PS.ApplyFont(mk, "B", 10.5) end
        mk:SetPoint("CENTER", 0, 0)
        local lbl = autoChk:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        if PS.ApplyFont then PS.ApplyFont(lbl, "R", 11) end
        lbl:SetPoint("LEFT", cBox, "RIGHT", 4, 0)
        lbl:SetText("Авто")
        autoChk._box = cBox
        autoChk._mk = mk
        autoChk:SetScript("OnClick", function()
            AP:SetValdrisAutoOpen(not (AP:GetSetting("valdrisAutoOpen") == true))
        end)
        autoChk:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("Авто-старт улучшения")
            GameTooltip:AddLine("При включении автоматически запускает улучшение сразу при открытии окна Прогрессии.", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        autoChk:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.autoChk = autoChk

        vpBar = f
        return f
    end

    local function TryValdrisBagAltClick(self, button)
        if not IsValdrisFrameOpen() or button ~= "LeftButton" or IsItemBankOpen() then return false end
        if not (type(IsAltKeyDown) == "function" and IsAltKeyDown()) then return false end
        if (type(IsControlKeyDown) == "function" and IsControlKeyDown()) or (type(IsShiftKeyDown) == "function" and IsShiftKeyDown()) then
            return false
        end
        if type(SpellIsTargeting) == "function" and SpellIsTargeting() then return false end
        if type(CursorHasItem) == "function" and CursorHasItem() then return false end
        if (_G.MerchantFrame and _G.MerchantFrame:IsShown())
           or (_G.SendMailFrame and _G.SendMailFrame:IsShown())
           or (_G.TradeFrame and _G.TradeFrame:IsShown())
           or (_G.AuctionFrame and _G.AuctionFrame:IsShown())
           or (_G.ResourceBankFrame and _G.ResourceBankFrame:IsShown()) then
            return false
        end
        if type(self) ~= "table" or (type(self.IsCached) == "function" and self:IsCached()) then return false end
        local parent = self.GetParent and self:GetParent()
        local bag = (type(self.GetBag) == "function" and self:GetBag()) or (parent and parent.GetID and parent:GetID())
        local slot = self.GetID and self:GetID()
        if type(bag) ~= "number" or type(slot) ~= "number" or bag < 0 or bag > 4 or slot < 1 then return false end
        local link = (type(GetContainerItemLink) == "function") and GetContainerItemLink(bag, slot)
        if not link then return false end
        local ok, reason = AP:PickBagItemForValdris(bag, slot)
        if not ok and reason and DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. tostring(reason))
        end
        return true
    end

    local function TryValdrisPaperDollAltClick(self, button)
        if not IsValdrisFrameOpen() or button ~= "LeftButton" or IsItemBankOpen() then return false end
        if not (type(IsAltKeyDown) == "function" and IsAltKeyDown()) then return false end
        if (type(IsControlKeyDown) == "function" and IsControlKeyDown()) or (type(IsShiftKeyDown) == "function" and IsShiftKeyDown()) then
            return false
        end
        if type(SpellIsTargeting) == "function" and SpellIsTargeting() then return false end
        if type(CursorHasItem) == "function" and CursorHasItem() then return false end
        if type(self) ~= "table" then return false end
        local fn = self.GetName and self:GetName()
        if type(fn) == "string" and fn:find("^Inspect") then return false end
        local p = self.GetParent and self:GetParent()
        local pn = p and p.GetName and p:GetName()
        if type(pn) == "string" and pn:find("^Inspect") then return false end
        local invId = self.GetID and self:GetID()
        if type(invId) ~= "number" or invId < 1 or invId > 18 or invId == 4 then return false end
        local link = (type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", invId)
        if not link then return false end
        local ok, reason = AP:PickEquippedItemForValdris(invId)
        if not ok and DEFAULT_CHAT_FRAME then
            DEFAULT_CHAT_FRAME:AddMessage("|cffffd200[Прогрессия]|r " .. tostring(reason))
        end
        return true
    end

    local function SetupValdrisAltHooks()
        if type(hooksecurefunc) ~= "function" then return end
        if not vp.hookedModClick and type(_G.ContainerFrameItemButton_OnModifiedClick) == "function" then
            vp.hookedModClick = true
            hooksecurefunc("ContainerFrameItemButton_OnModifiedClick", function(self, button)
                TryValdrisBagAltClick(self, button)
            end)
        end
        if not vp.hookedPdMod and type(_G.PaperDollItemSlotButton_OnModifiedClick) == "function" then
            vp.hookedPdMod = true
            hooksecurefunc("PaperDollItemSlotButton_OnModifiedClick", function(self, button)
                TryValdrisPaperDollAltClick(self, button)
            end)
        end
        if not vp.slotHookDone then
            local anySlot = false
            for _, fnName in ipairs({ "ItemProgressSlot_OnClick", "ItemProgressDispSlot_OnClick" }) do
                if type(_G[fnName]) == "function" then
                    anySlot = true
                    hooksecurefunc(fnName, function(_, button)
                        if button == "RightButton" then
                            vp.lastPicked = nil
                            RefreshValdrisBar()
                        end
                    end)
                end
            end
            if anySlot then vp.slotHookDone = true end
        end
        if not vp.tabHookDone and type(_G.ItemProgress_SetTab) == "function" then
            vp.tabHookDone = true
            hooksecurefunc("ItemProgress_SetTab", function()
                if vpSortMenu then vpSortMenu:Hide() end
                RefreshValdrisBar()
                if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
            end)
        end
    end

    function SS.tryHookValdris()
        SetupValdrisAltHooks()
        local ipf = rawget(_G, "ItemProgressFrame")
        if not ipf then return false end
        if vp.hookedFrame ~= ipf then
            vp.hookDone = true
            vp.hookedFrame = ipf
            EnsureValdrisBar(ipf)
            if vpBar and vpBar.SetParent then
                vpBar:SetParent(ipf)
                vpBar:ClearAllPoints()
                vpBar:SetPoint("TOPLEFT", ipf, "TOPLEFT", 14, -45)
                if vpBar.SetFrameLevel and ipf.GetFrameLevel then
                    vpBar:SetFrameLevel((ipf:GetFrameLevel() or 1) + 12)
                end
            end
            if type(ipf.HookScript) == "function" then
                ipf:HookScript("OnShow", function()
                    vp.skip = {}
                    vp.blockedByTier = {}
                    vp.blockedRules = {}
                    vp.absorbedMaxSession = {}
                    vp.sortMetaCache = {}
                    vp.readyInfo = {}
                    vp.doneCount = 0
                    vp.warmRetries = 0
                    vp.warmAttempts = {}
                    vp.barWarmCount = 0
                    vp.barWarmScheduled = false
                    vp.lastError = nil
                    vp.pendingUnequip = nil
                    vp.pendingBankTake = nil
                    local now = GetTime()
                    if type(SendServerMessage) == "function" and (now - (vp.lastForgeSyncAt or 0)) >= 1.5 then
                        vp.lastForgeSyncAt = now
                        pcall(SendServerMessage, "ACMSG_FORGE_SYNC")
                    end
                    if not vp.hello and (now - (vp.lastSyncAt or 0)) >= 2.0 then
                        vp.lastSyncAt = now
                        SendIProgSrv("ACMSG_IPROG_SYNC", "")
                    end
                    RefreshValdrisBar()
                    if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
                end)
                ipf:HookScript("OnHide", function()
                    vp.lastPicked = nil
                    vp.pendingUnequip = nil
                    vp.pendingBankTake = nil
                    if vpPicker then vpPicker:Hide() end
                    if vpSortMenu then vpSortMenu:Hide() end
                    AP:StopValdrisAutoUpgrade("closed")
                    if not vp.pendingRelocate and not vp.activeEquippedRestore and not vp.activeBankReturn and not vp.pendingBankReturn then
                        vp.pauseEquipUntil = 0
                    end
                    RefreshValdrisBar()
                end)
            end
            local dispInset = ipf.DispLeftInset
            if dispInset and type(dispInset.HookScript) == "function" and not vp.dispHooked then
                vp.dispHooked = true
                local function OnValdrisSubTab()
                    if vpSortMenu then vpSortMenu:Hide() end
                    RefreshValdrisBar()
                    if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
                end
                dispInset:HookScript("OnShow", OnValdrisSubTab)
                dispInset:HookScript("OnHide", OnValdrisSubTab)
            end
        end
        RefreshValdrisBar()
        return true
    end

    local function RefreshValdrisLive(_, tag)
        if type(tag) == "string" and tag:sub(1, 8) == "VALDRIS_" then return end
        if not IsValdrisFrameOpen() then return end
        if vp.running then
            RefreshValdrisRunningBtn()
            return
        end
        RefreshValdrisBar()
        if vpPicker and vpPicker:IsShown() and RefreshValdrisPicker then RefreshValdrisPicker() end
    end
    AP:RegisterCallback("FORGE_UPDATED", RefreshValdrisLive)
    AP:RegisterCallback("ATTUNE_UPDATED", RefreshValdrisLive)
    AP:RegisterCallback("SERVER_SYNC_UPDATED", RefreshValdrisLive)
    AP:RegisterCallback("SETTINGS_UPDATED", function(_, k)
        if k == "showValdrisBar" then
            RefreshValdrisBar()
        end
    end)

    vpDrv:SetScript("OnUpdate", function(self, elapsed)
        if vp.running and vp.pending and GetTime() >= (vp.scheduledAt or 0) then
            vp.pending = false
            AP:RunValdrisStep()
        end
        self._acc = (self._acc or 0) + (elapsed or 0)
        if self._acc < 0.03 then return end
        self._acc = 0
        if vp.pendingRelocate then
            if ResolvePendingRelocate() and vp.running then
                AP:ScheduleValdrisStep(0.01)
            end
        end
        if vp.pendingUnequip then
            CheckPendingUnequip()
        end
        if vp.pendingBankTake then
            CheckPendingBankTake()
        end
        if vp.pendingBankReturn then
            CheckPendingBankReturn()
        end
        if not vp.running and not vp.pendingRelocate then
            if vp.activeEquippedRestore then RestoreActiveEquippedItem() end
            if vp.activeBankReturn and GetTime() >= ((vp.lastIbSendAt or 0) + 0.16) then ReturnActiveBankItem() end
        end
        if vp.running then
            local now = GetTime()
            if (now - (vp.lastBarUiAt or 0)) >= 0.20 then
                RefreshValdrisRunningBtn()
            end
        elseif not vp.pendingUnequip and not vp.pendingBankTake and not vp.pendingBankReturn and not vp.pendingRelocate and not vp.activeEquippedRestore and not vp.activeBankReturn then
            if not IsValdrisFrameOpen() then vp.pauseEquipUntil = 0 end
            self:Hide()
        end
    end)

    SS.tryHookValdris()

    -- Mor'Kel / Class Tier Set Progress Tracker (T9 / T10)
    do
        local SLOT_ORDER = { [1]=1, [3]=2, [5]=3, [20]=3, [10]=4, [7]=5 }
        local SLOT_LABEL = { [1]="Голова", [3]="Плечи", [5]="Грудь", [20]="Грудь", [10]="Кисти рук", [7]="Ноги" }
        local EQUIP_INV_SLOTS = { 1, 3, 5, 10, 7 }
        local LOC_PRIO = { equip = 5, bag = 4, itembank = 3, bank = 2, petloot = 1 }
        local CLASS_RUS = {
            WARRIOR = "Воин", PALADIN = "Паладин", HUNTER = "Охотник", ROGUE = "Разбойник",
            PRIEST = "Жрец", DEATHKNIGHT = "Рыцарь смерти", SHAMAN = "Шаман",
            MAGE = "Маг", WARLOCK = "Чернокнижник", DRUID = "Друид",
        }
        local MORKEL_META = {}
        do
            local rawMeta = [[
47748:232|1|Капюшон завоеваний Кадгара
47749:232|20|Одеяние завоеваний Кадгара
47750:232|7|Поножи завоеваний Кадгара
47751:232|3|Наплечные пластины завоеваний Кадгара
47752:232|10|Рукавицы завоеваний Кадгара
47753:245|10|Рукавицы триумфа Кадгара
47754:245|1|Капюшон триумфа Кадгара
47755:245|7|Поножи триумфа Кадгара
47756:245|20|Одеяние триумфа Кадгара
47757:245|3|Наплечные пластины триумфа Кадгара
47758:258|3|Наплечные пластины триумфа Кадгара
47759:258|20|Одеяние триумфа Кадгара
47760:258|7|Поножи триумфа Кадгара
47761:258|1|Капюшон триумфа Кадгара
47762:258|10|Рукавицы триумфа Кадгара
47763:258|10|Рукавицы триумфа Солнечного Скитальца
47764:258|1|Капюшон триумфа Солнечного Скитальца
47765:258|7|Поножи триумфа Солнечного Скитальца
47766:258|20|Одеяние триумфа Солнечного Скитальца
47767:258|3|Наплечные пластины триумфа Солнечного Скитальца
47768:245|3|Наплечные пластины триумфа Солнечного Скитальца
47769:245|20|Одеяние триумфа Солнечного Скитальца
47770:245|7|Поножи триумфа Солнечного Скитальца
47771:245|1|Капюшон триумфа Солнечного Скитальца
47772:245|10|Рукавицы триумфа Солнечного Скитальца
47773:232|10|Рукавицы завоеваний Солнечного Скитальца
47774:232|1|Капюшон завоеваний Солнечного Скитальца
47775:232|7|Поножи завоеваний Солнечного Скитальца
47776:232|20|Одеяние завоеваний Солнечного Скитальца
47777:232|3|Наплечные пластины завоевания Солнечного Скитальца
47778:245|1|Капюшон триумфа Кел'Тузада
47779:245|20|Одеяние триумфа Кел'Тузада
47780:245|7|Поножи триумфа Кел'Тузада
47781:245|3|Наплечные пластины триумфа Кел'Тузада
47782:245|10|Перчатки триумфа Кел'Тузада
47783:232|10|Перчатки завоеваний Кел'Тузада
47784:232|1|Капюшон завоеваний Кел'Тузада
47785:232|7|Поножи завоеваний Кел'Тузада
47786:232|20|Одеяние завоеваний Кел'Тузада
47787:232|3|Наплечные пластины завоеваний Кел'Тузада
47788:258|10|Перчатки триумфа Кел'Тузада
47789:258|1|Капюшон триумфа Кел'Тузада
47790:258|7|Поножи триумфа Кел'Тузада
47791:258|20|Одеяние триумфа Кел'Тузада
47792:258|3|Наплечные пластины триумфа Кел'Тузада
47793:258|3|Наплечные пластины триумфа Гул'дана
47794:258|20|Одеяние триумфа Гул'дана
47795:258|7|Поножи триумфа Гул'дана
47796:258|1|Капюшон триумфа Гул'дана
47797:258|10|Перчатки триумфа Гул'дана
47798:232|3|Наплечные пластины завоеваний Гул'дана
47799:232|20|Одеяние завоеваний Гул'дана
47800:232|7|Поножи завоеваний Гул'дана
47801:232|1|Капюшон завоеваний Гул'дана
47802:232|10|Перчатки завоеваний Гул'дана
47803:245|10|Перчатки триумфа Гул'дана
47804:245|1|Капюшон триумфа Гул'дана
47805:245|7|Поножи триумфа Гул'дана
47806:245|20|Одеяние триумфа Гул'дана
47807:245|3|Наплечные пластины триумфа Гул'дана
47914:232|1|Клобук завоеваний Велена
47936:232|20|Одеяние завоеваний Велена
47980:232|7|Поножи завоеваний Велена
47981:232|3|Наплечные пластины завоеваний Велена
47982:232|10|Перчатки завоеваний Велена
47983:245|10|Перчатки триумфа Велена
47984:245|1|Клобук триумфа Велена
47985:245|7|Поножи триумфа Велена
47986:245|20|Одеяние триумфа Велена
47987:245|3|Наплечные пластины триумфа Велена
48029:258|3|Наплечные пластины триумфа Велена
48031:258|20|Одеяние триумфа Велена
48033:258|7|Поножи триумфа Велена
48035:258|1|Клобук триумфа Велена
48037:258|10|Перчатки триумфа Велена
48057:258|10|Перчатки триумфа Забры
48058:258|1|Клобук триумфа Забры
48059:258|7|Поножи триумфа Забры
48060:258|20|Одеяние триумфа Забры
48061:258|3|Наплечные пластины триумфа Забры
48062:245|3|Наплечные пластины триумфа Забры
48063:245|20|Одеяние триумфа Забры
48064:245|7|Поножи триумфа Забры
48065:245|1|Клобук триумфа Забры
48066:245|10|Перчатки триумфа Забры
48067:232|10|Перчатки завоеваний Забры
48068:232|1|Клобук завоеваний Забры
48069:232|7|Поножи завоеваний Забры
48070:232|20|Одеяние завоеваний Забры
48071:232|3|Наплечные пластины завоеваний Забры
48072:232|10|Повязки завоеваний Велена
48073:232|1|Венец завоеваний Велена
48074:232|7|Штаны завоеваний Велена
48075:232|20|Облачение завоеваний Велена
48076:232|3|Мантия завоеваний Велена
48077:245|10|Повязки триумфа Велена
48078:245|1|Венец триумфа Велена
48079:245|7|Штаны триумфа Велена
48080:245|20|Облачение триумфа Велена
48081:245|3|Мантия триумфа Велена
48082:258|3|Мантия триумфа Велена
48083:258|20|Облачение триумфа Велена
48084:258|7|Штаны триумфа Велена
48085:258|1|Венец триумфа Велена
48086:258|10|Повязки триумфа Велена
48087:258|10|Повязки триумфа Забры
48088:258|1|Венец триумфа Забры
48089:258|7|Штаны триумфа Забры
48090:258|20|Облачение триумфа Забры
48091:258|3|Мантия триумфа Забры
48092:245|3|Мантия триумфа Забры
48093:245|20|Облачение триумфа Забры
48094:245|7|Штаны триумфа Забры
48095:245|1|Венец триумфа Забры
48096:245|10|Повязки триумфа Забры
48097:232|10|Повязки завоеваний Забры
48098:232|1|Венец завоеваний Забры
48099:232|7|Штаны завоеваний Забры
48100:232|20|Облачение завоеваний Забры
48101:232|3|Мантия завоеваний Забры
48102:232|1|Головной убор завоеваний Малфуриона
48129:232|20|Одеяние завоеваний Малфуриона
48130:232|7|Поножи завоеваний Малфуриона
48131:232|3|Наплеч завоеваний Малфуриона
48132:232|10|Боевые рукавицы завоеваний Малфуриона
48133:245|10|Боевые рукавицы триумфа Малфуриона
48134:245|1|Головной убор триумфа Малфуриона
48135:245|7|Поножи триумфа Малфуриона
48136:245|20|Одеяние триумфа Малфуриона
48137:245|3|Наплеч триумфа Малфуриона
48138:258|3|Наплеч триумфа Малфуриона
48139:258|20|Одеяние триумфа Малфуриона
48140:258|7|Поножи триумфа Малфуриона
48141:258|1|Головной убор триумфа Малфуриона
48142:258|10|Боевые рукавицы триумфа Малфуриона
48143:258|10|Боевые рукавицы триумфа Рунического Тотема
48144:258|1|Головной убор триумфа Рунического Тотема
48145:258|7|Поножи триумфа Рунического Тотема
48146:258|20|Одеяние триумфа Рунического Тотема
48147:258|3|Наплеч триумфа Рунического Тотема
48148:245|3|Наплеч триумфа Рунического Тотема
48149:245|20|Одеяние триумфа Рунического Тотема
48150:245|7|Поножи триумфа Рунического Тотема
48151:245|1|Головной убор триумфа Рунического Тотема
48152:245|10|Боевые рукавицы триумфа Рунического Тотема
48153:232|10|Боевые рукавицы завоеваний Рунического Тотема
48154:232|1|Головной убор завоеваний Рунического Тотема
48155:232|7|Поножи завоеваний Рунического Тотема
48156:232|20|Одеяние завоеваний Рунического Тотема
48157:232|3|Наплеч завоеваний Рунического Тотема
48158:232|1|Убор завоеваний Малфуриона
48159:232|20|Одежды завоеваний Малфуриона
48160:232|7|Брюки завоеваний Малфуриона
48161:232|3|Мантия завоеваний Малфуриона
48162:232|10|Перчатки завоеваний Малфуриона
48163:245|10|Перчатки триумфа Малфуриона
48164:245|1|Убор триумфа Малфуриона
48165:245|7|Брюки триумфа Малфуриона
48166:245|20|Одежды триумфа Малфуриона
48167:245|3|Мантия триумфа Малфуриона
48168:258|3|Мантия триумфа Малфуриона
48169:258|20|Одежды триумфа Малфуриона
48170:258|7|Брюки триумфа Малфуриона
48171:258|1|Убор триумфа Малфуриона
48172:258|10|Перчатки триумфа Малфуриона
48173:258|10|Перчатки триумфа Рунического Тотема
48174:258|1|Убор триумфа Рунического Тотема
48175:258|7|Брюки триумфа Рунического Тотема
48176:258|20|Одежды триумфа Рунического Тотема
48177:258|3|Мантия триумфа Рунического Тотема
48178:245|3|Мантия триумфа Рунического Тотема
48179:245|20|Одежды триумфа Рунического Тотема
48180:245|7|Брюки триумфа Рунического Тотема
48181:245|1|Убор триумфа Рунического Тотема
48182:245|10|Перчатки триумфа Рунического Тотема
48183:232|10|Перчатки завоеваний Рунического Тотема
48184:232|1|Убор завоеваний Рунического Тотема
48185:232|7|Брюки завоеваний Рунического Тотема
48186:232|20|Одежды завоеваний Рунического Тотема
48187:232|3|Мантия завоеваний Рунического Тотема
48188:232|1|Наголовник завоеваний Рунического Тотема
48189:232|20|Облачение завоеваний Рунического Тотема
48190:232|7|Набедренники завоеваний Рунического Тотема
48191:232|3|Наплечные пластины завоеваний Рунического Тотема
48192:232|10|Боевые перчатки завоеваний Рунического Тотема
48193:245|10|Боевые перчатки триумфа Рунического Тотема
48194:245|1|Наголовник триумфа Рунического Тотема
48195:245|7|Набедренники триумфа Рунического Тотема
48196:245|20|Облачение триумфа Рунического Тотема
48197:245|3|Наплечные пластины триумфа Рунического Тотема
48198:258|3|Наплечные пластины триумфа Рунического Тотема
48199:258|20|Облачение триумфа Рунического Тотема
48200:258|7|Набедренники триумфа Рунического Тотема
48201:258|1|Наголовник триумфа Рунического Тотема
48202:258|10|Боевые перчатки триумфа Рунического Тотема
48203:258|10|Боевые перчатки триумфа Малфуриона
48204:258|1|Наголовник триумфа Малфуриона
48205:258|7|Набедренники триумфа Малфуриона
48206:258|20|Облачение триумфа Малфуриона
48207:258|3|Наплечные пластины триумфа Малфуриона
48208:245|3|Наплечные пластины триумфа Малфуриона
48209:245|20|Облачение триумфа Малфуриона
48210:245|7|Набедренники триумфа Малфуриона
48211:245|1|Наголовник триумфа Малфуриона
48212:245|10|Боевые перчатки триумфа Малфуриона
48213:232|10|Боевые перчатки завоеваний Малфуриона
48214:232|1|Наголовник завоеваний Малфуриона
48215:232|7|Набедренники завоеваний Малфуриона
48216:232|20|Облачение завоеваний Малфуриона
48217:232|3|Наплечные пластины завоеваний Малфуриона
48218:232|1|Полный шлем завоеваний ван Клифа
48219:232|5|Кираса завоеваний ван Клифа
48220:232|7|Ножные латы завоеваний ван Клифа
48221:232|3|Наплечье завоеваний ван Клифа
48222:232|10|Рукавицы завоеваний ван Клифа
48223:245|5|Кираса триумфа ван Клифа
48224:245|10|Рукавицы триумфа ван Клифа
48225:245|1|Полный шлем триумфа ван Клифа
48226:245|7|Ножные латы триумфа ван Клифа
48227:245|3|Наплечье триумфа ван Клифа
48228:258|3|Наплечье триумфа ван Клифа
48229:258|7|Ножные латы триумфа ван Клифа
48230:258|1|Полный шлем триумфа ван Клифа
48231:258|10|Рукавицы триумфа ван Клифа
48232:258|5|Кираса триумфа ван Клифа
48233:258|5|Кираса триумфа Гароны
48234:258|10|Рукавицы триумфа Гароны
48235:258|1|Полный шлем триумфа Гароны
48236:258|7|Ножные латы триумфа Гароны
48237:258|3|Наплечье триумфа Гароны
48238:245|3|Наплечье триумфа Гароны
48239:245|7|Ножные латы триумфа Гароны
48240:245|1|Полный шлем триумфа Гароны
48241:245|10|Рукавицы триумфа Гароны
48242:245|5|Кираса триумфа Гароны
48243:232|5|Кираса завоеваний Гароны
48244:232|10|Рукавицы завоеваний Гароны
48245:232|1|Полный шлем завоеваний Гароны
48246:232|7|Ножные латы завоеваний Гароны
48247:232|3|Наплечье завоеваний Гароны
48250:232|1|Головной убор завоеваний Ветрокрылых
48251:232|5|Мундир завоеваний Ветрокрылых
48252:232|7|Набедренники завоеваний Ветрокрылых
48253:232|3|Наплеч завоеваний Ветрокрылых
48254:232|10|Боевые рукавицы завоеваний Ветрокрылых
48255:245|5|Мундир триумфа Ветрокрылых
48256:245|10|Боевые рукавицы триумфа Ветрокрылых
48257:245|1|Головной убор триумфа Ветрокрылых
48258:245|7|Набедренники триумфа Ветрокрылых
48259:245|3|Наплеч триумфа Ветрокрылых
48260:258|3|Наплеч триумфа Ветрокрылых
48261:258|7|Набедренники триумфа Ветрокрылых
48262:258|1|Головной убор триумфа Ветрокрылых
48263:258|10|Боевые рукавицы триумфа Ветрокрылых
48264:258|5|Мундир триумфа Ветрокрылых
48265:258|5|Мундир триумфа Ветрокрылых
48266:258|10|Боевые рукавицы триумфа Ветрокрылых
48267:258|1|Головной убор триумфа Ветрокрылых
48268:258|7|Набедренники триумфа Ветрокрылых
48269:258|3|Наплеч триумфа Ветрокрылых
48270:245|3|Наплеч триумфа Ветрокрылых
48271:245|7|Набедренники триумфа Ветрокрылых
48272:245|1|Головной убор триумфа Ветрокрылых
48273:245|10|Боевые рукавицы триумфа Ветрокрылых
48274:245|5|Мундир триумфа Ветрокрылых
48275:232|5|Мундир завоеваний Ветрокрылых
48276:232|10|Боевые рукавицы завоеваний Ветрокрылых
48277:232|1|Головной убор завоеваний Ветрокрылых
48278:232|7|Набедренники завоеваний Ветрокрылых
48279:232|3|Наплеч завоеваний Ветрокрылых
48280:232|1|Головной убор завоеваний Нобундо
48281:232|5|Мундир завоеваний Нобундо
48282:232|7|Набедренники завоеваний Нобундо
48283:232|3|Наплеч завоеваний Нобундо
48284:232|10|Боевые рукавицы завоеваний Нобундо
48285:245|5|Мундир триумфа Нобундо
48286:245|10|Боевые рукавицы триумфа Нобундо
48287:245|1|Головной убор триумфа Нобундо
48288:245|7|Набедренники триумфа Нобундо
48289:245|3|Наплеч триумфа Нобундо
48290:258|3|Наплеч триумфа Нобундо
48291:258|7|Набедренники триумфа Нобундо
48292:258|1|Головной убор триумфа Нобундо
48293:258|10|Боевые рукавицы триумфа Нобундо
48294:258|5|Мундир триумфа Нобундо
48295:232|5|Мундир завоеваний Тралла
48296:232|10|Боевые рукавицы завоеваний Тралла
48297:232|1|Головной убор завоеваний Тралла
48298:232|7|Набедренники завоеваний Тралла
48299:232|3|Наплеч завоеваний Тралла
48300:245|5|Мундир триумфа Тралла
48301:245|10|Боевые рукавицы триумфа Тралла
48302:245|1|Головной убор триумфа Тралла
48303:245|7|Набедренники триумфа Тралла
48304:245|3|Наплеч триумфа Тралла
48305:258|5|Мундир триумфа Тралла
48306:258|10|Боевые рукавицы триумфа Тралла
48307:258|1|Головной убор триумфа Тралла
48308:258|7|Набедренники триумфа Тралла
48309:258|3|Наплеч триумфа Тралла
48310:232|5|Хауберк завоеваний Нобундо
48312:232|10|Перчатки завоеваний Нобундо
48313:232|1|Шлем завоеваний Нобундо
48314:232|7|Килт завоеваний Нобундо
48315:232|3|Наплечные пластины завоеваний Нобундо
48316:245|5|Хауберк триумфа Нобундо
48317:245|10|Перчатки триумфа Нобундо
48318:245|1|Шлем триумфа Нобундо
48319:245|7|Килт триумфа Нобундо
48320:245|3|Наплечные пластины триумфа Нобундо
48321:258|3|Наплечные пластины триумфа Нобундо
48322:258|7|Килт триумфа Нобундо
48323:258|1|Шлем триумфа Нобундо
48324:258|10|Перчатки триумфа Нобундо
48325:258|5|Хауберк триумфа Нобундо
48326:258|5|Хауберк триумфа Тралла
48327:258|10|Перчатки триумфа Тралла
48328:258|1|Шлем триумфа Тралла
48329:258|7|Килт триумфа Тралла
48330:258|3|Наплечные пластины триумфа Тралла
48331:245|3|Наплечные пластины триумфа Тралла
48332:245|7|Килт триумфа Тралла
48333:245|1|Шлем триумфа Тралла
48334:245|10|Перчатки триумфа Тралла
48335:245|5|Хауберк триумфа Тралла
48336:232|5|Хауберк завоеваний Тралла
48337:232|10|Перчатки завоеваний Тралла
48338:232|1|Шлем завоеваний Тралла
48339:232|7|Килт завоеваний Тралла
48340:232|3|Наплечные пластины завоеваний Тралла
48341:232|5|Нагрудный доспех завоеваний Нобундо
48342:232|10|Захваты завоеваний Нобундо
48343:232|1|Большой шлем завоеваний Нобундо
48344:232|7|Боевой килт завоеваний Нобундо
48345:232|3|Наплечные щитки завоеваний Нобундо
48346:245|5|Нагрудный доспех триумфа Нобундо
48347:245|10|Захваты триумфа Нобундо
48348:245|1|Большой шлем триумфа Нобундо
48349:245|7|Боевой килт триумфа Нобундо
48350:245|3|Наплечные щитки триумфа Нобундо
48351:258|3|Наплечные щитки триумфа Нобундо
48352:258|7|Боевой килт триумфа Нобундо
48353:258|1|Большой шлем триумфа Нобундо
48354:258|10|Захваты триумфа Нобундо
48355:258|5|Нагрудный доспех триумфа Нобундо
48356:258|5|Нагрудный доспех триумфа Тралла
48357:258|10|Захваты триумфа Тралла
48358:258|1|Большой шлем триумфа Тралла
48359:258|7|Боевой килт триумфа Тралла
48360:258|3|Наплечные щитки триумфа Тралла
48361:245|3|Наплечные щитки триумфа Тралла
48362:245|7|Боевой килт триумфа Тралла
48363:245|1|Большой шлем триумфа Тралла
48364:245|10|Захваты триумфа Тралла
48365:245|5|Нагрудный доспех триумфа Тралла
48366:232|5|Нагрудный доспех завоеваний Тралла
48367:232|10|Захваты завоеваний Тралла
48368:232|1|Большой шлем завоеваний Тралла
48369:232|7|Боевой килт завоеваний Тралла
48370:232|3|Наплечные щитки завоеваний Тралла
48371:232|1|Полный шлем завоеваний Ринна
48372:232|5|Боевой доспех завоеваний Ринна
48373:232|7|Ножные латы завоеваний Ринна
48374:232|3|Латные наплечники завоеваний Ринна
48375:232|10|Рукавицы завоеваний Ринна
48376:245|5|Боевой доспех триумфа Ринна
48377:245|10|Рукавицы триумфа Ринна
48378:245|1|Полный шлем триумфа Ринна
48379:245|7|Ножные латы триумфа Ринна
48380:245|3|Латные наплечники триумфа Ринна
48381:258|3|Латные наплечники триумфа Ринна
48382:258|7|Ножные латы триумфа Ринна
48383:258|1|Полный шлем триумфа Ринна
48384:258|10|Рукавицы триумфа Ринна
48385:258|5|Боевой доспех триумфа Ринна
48386:232|5|Боевой доспех завоеваний Адского Крика
48387:232|10|Рукавицы завоеваний Адского Крика
48388:232|1|Полный шлем завоеваний Адского Крика
48389:232|7|Ножные латы завоеваний Адского Крика
48390:232|3|Латные наплечники завоеваний Адского Крика
48391:245|5|Боевой доспех триумфа Адского Крика
48392:245|10|Рукавицы триумфа Адского Крика
48393:245|1|Полный шлем триумфа Адского Крика
48394:245|7|Ножные латы триумфа Адского Крика
48395:245|3|Латные наплечники триумфа Адского Крика
48396:258|5|Боевой доспех триумфа Адского Крика
48397:258|10|Рукавицы триумфа Адского Крика
48398:258|1|Полный шлем триумфа Адского Крика
48399:258|7|Ножные латы триумфа Адского Крика
48400:258|3|Латные наплечники триумфа Адского Крика
48429:232|1|Великий шлем завоеваний Ринна
48430:245|1|Великий шлем триумфа Ринна
48433:258|1|Великий шлем триумфа Ринна
48436:232|5|Кираса завоеваний Ринна
48445:232|7|Набедренники завоеваний Ринна
48446:245|7|Набедренники триумфа Ринна
48447:258|7|Набедренники триумфа Ринна
48448:232|3|Наплечье завоеваний Ринна
48449:232|10|Боевые рукавицы завоеваний Ринна
48450:245|5|Кираса триумфа Ринна
48451:258|5|Кираса триумфа Ринна
48452:245|10|Боевые рукавицы триумфа Ринна
48453:258|10|Боевые рукавицы триумфа Ринна
48454:245|3|Наплечье триумфа Ринна
48455:258|3|Наплечье триумфа Ринна
48456:232|5|Кираса завоеваний Адского Крика
48457:232|10|Боевые рукавицы завоеваний Адского Крика
48458:232|1|Великий шлем завоеваний Адского Крика
48459:232|7|Набедренники завоеваний Адского Крика
48460:232|3|Наплечье завоеваний Адского Крика
48461:245|5|Кираса триумфа Адского Крика
48462:245|10|Боевые рукавицы триумфа Адского Крика
48463:245|1|Великий шлем триумфа Адского Крика
48464:245|7|Набедренники триумфа Адского Крика
48465:245|3|Наплечье триумфа Адского Крика
48466:258|5|Кираса триумфа Адского Крика
48467:258|10|Боевые рукавицы триумфа Адского Крика
48468:258|1|Великий шлем триумфа Адского Крика
48469:258|7|Набедренники триумфа Адского Крика
48470:258|3|Наплечье триумфа Адского Крика
48472:232|1|Полный шлем завоеваний Тассариана
48474:232|5|Боевой доспех завоеваний Тассариана
48476:232|7|Ножные латы завоеваний Тассариана
48478:232|3|Латные наплечники завоеваний Тассариана
48480:232|10|Рукавицы завоеваний Тассариана
48481:245|5|Боевой доспех триумфа Тассариана
48482:245|10|Рукавицы триумфа Тассариана
48483:245|1|Полный шлем триумфа Тассариана
48484:245|7|Ножные латы триумфа Тассариана
48485:245|3|Латные наплечники триумфа Тассариана
48486:258|3|Латные наплечники триумфа Тассариана
48487:258|7|Ножные латы триумфа Тассариана
48488:258|1|Полный шлем триумфа Тассариана
48489:258|10|Рукавицы триумфа Тассариана
48490:258|5|Боевой доспех триумфа Тассариана
48491:258|5|Боевой доспех триумфа Кольтиры
48492:258|10|Рукавицы триумфа Кольтиры
48493:258|1|Полный шлем триумфа Кольтиры
48494:258|7|Ножные латы триумфа Кольтиры
48495:258|3|Латные наплечники триумфа Кольтиры
48496:245|3|Латные наплечники триумфа Кольтиры
48497:245|7|Ножные латы триумфа Кольтиры
48498:245|1|Полный шлем триумфа Кольтиры
48499:245|10|Рукавицы триумфа Кольтиры
48500:245|5|Боевой доспех триумфа Кольтиры
48501:232|5|Боевой доспех завоеваний Кольтиры
48502:232|10|Рукавицы завоеваний Кольтиры
48503:232|1|Полный шлем завоеваний Кольтиры
48504:232|7|Ножные латы завоеваний Кольтиры
48505:232|3|Латные наплечники завоеваний Кольтиры
48529:232|1|Большой шлем завоевания Тассариана
48531:232|5|Нагрудный доспех завоеваний Тассариана
48533:232|7|Набедренники завоевания Тассариана
48535:232|3|Наплечье завоевания Тассариана
48537:232|10|Боевые рукавицы завоеваний Тассариана
48538:245|5|Нагрудный доспех триумфа Тассариана
48539:245|10|Боевые рукавицы триумфа Тассариана
48540:245|1|Большой шлем триумфа Тассариана
48541:245|7|Набедренники триумфа Тассариана
48542:245|3|Наплечье триумфа Тассариана
48543:258|3|Наплечье триумфа Тассариана
48544:258|7|Набедренники триумфа Тассариана
48545:258|1|Большой шлем триумфа Тассариана
48546:258|10|Боевые рукавицы триумфа Тассариана
48547:258|5|Нагрудный доспех триумфа Тассариана
48548:258|5|Нагрудный доспех триумфа Кольтиры
48549:258|10|Боевые рукавицы триумфа Кольтиры
48550:258|1|Большой шлем триумфа Кольтиры
48551:258|7|Набедренники триумфа Кольтиры
48552:258|3|Наплечье триумфа Кольтиры
48553:245|3|Наплечье триумфа Кольтиры
48554:245|7|Набедренники триумфа Кольтиры
48555:245|1|Большой шлем триумфа Кольтиры
48556:245|10|Боевые рукавицы триумфа Кольтиры
48557:245|5|Нагрудный доспех триумфа Кольтиры
48558:232|5|Нагрудный доспех завоевания Кольтиры
48559:232|10|Боевые рукавицы завоевания Кольтиры
48560:232|1|Большой шлем завоевания Кольтиры
48561:232|7|Набедренники завоевания Кольтиры
48562:232|3|Наплечье завоевания Кольтиры
48564:232|1|Головной убор завоеваний Туралиона
48566:232|5|Мундир завоеваний Туралиона
48568:232|7|Наголенники завоеваний Туралиона
48572:232|3|Наплеч завоеваний Туралиона
48574:232|10|Перчатки завоеваний Туралиона
48575:245|5|Мундир триумфа Туралиона
48576:245|10|Перчатки триумфа Туралиона
48577:245|1|Головной убор триумфа Туралиона
48578:245|7|Наголенники триумфа Туралиона
48579:245|3|Наплеч триумфа Туралиона
48580:258|3|Наплеч триумфа Туралиона
48581:258|7|Наголенники триумфа Туралиона
48582:258|1|Головной убор триумфа Туралиона
48583:258|10|Перчатки триумфа Туралиона
48584:258|5|Мундир триумфа Туралиона
48585:258|3|Наплеч триумфа Лиадрин
48586:258|7|Наголенники триумфа Лиадрин
48587:258|1|Головной убор триумфа Лиадрин
48588:258|10|Перчатки триумфа Лиадрин
48589:258|5|Мундир триумфа Лиадрин
48590:245|3|Наплеч триумфа Лиадрин
48591:245|7|Наголенники триумфа Лиадрин
48592:245|1|Головной убор триумфа Лиадрин
48593:245|10|Перчатки триумфа Лиадрин
48594:245|5|Мундир триумфа Лиадрин
48595:232|3|Наплеч завоеваний Лиадрин
48596:232|7|Наголенники завоеваний Лиадрин
48597:232|1|Головной убор завоеваний Лиадрин
48598:232|10|Перчатки завоеваний Лиадрин
48599:232|5|Мундир завоеваний Лиадрин
48602:232|5|Боевой доспех завоеваний Туралиона
48603:232|10|Рукавицы завоеваний Туралиона
48604:232|1|Шлем завоеваний Туралиона
48605:232|7|Ножные латы завоеваний Туралиона
48606:232|3|Латные наплечники завоеваний Туралиона
48607:245|5|Боевой доспех триумфа Туралиона
48608:245|10|Рукавицы триумфа Туралиона
48609:245|1|Шлем триумфа Туралиона
48610:245|7|Ножные латы триумфа Туралиона
48611:245|3|Латные наплечники триумфа Туралиона
48612:258|3|Латные наплечники триумфа Туралиона
48613:258|7|Ножные латы триумфа Туралиона
48614:258|1|Шлем триумфа Туралиона
48615:258|10|Рукавицы триумфа Туралиона
48616:258|5|Боевой доспех триумфа Туралиона
48617:258|5|Боевой доспех триумфа Лиадрин
48618:258|10|Рукавицы триумфа Лиадрин
48619:258|1|Шлем триумфа Лиадрин
48620:258|7|Ножные латы триумфа Лиадрин
48621:258|3|Латные наплечники триумфа Лиадрин
48622:245|3|Латные наплечники триумфа Лиадрин
48623:245|7|Ножные латы триумфа Лиадрин
48624:245|1|Шлем триумфа Лиадрин
48625:245|10|Рукавицы триумфа Лиадрин
48626:245|5|Боевой доспех триумфа Лиадрин
48627:232|3|Латные наплечники завоеваний Лиадрин
48628:232|7|Ножные латы завоеваний Лиадрин
48629:232|1|Шлем завоеваний Лиадрин
48630:232|10|Рукавицы завоеваний Лиадрин
48631:232|5|Боевой доспех завоеваний Лиадрин
48632:232|5|Кираса завоеваний Туралиона
48633:232|10|Боевые рукавицы завоеваний Туралиона
48634:232|1|Большой шлем завоеваний Туралиона
48635:232|7|Набедренники завоеваний Туралиона
48636:232|3|Наплечные щитки завоеваний Туралиона
48637:245|3|Наплечные щитки триумфа Туралиона
48638:245|7|Набедренники триумфа Туралиона
48639:245|1|Большой шлем триумфа Туралиона
48640:245|10|Боевые рукавицы триумфа Туралиона
48641:245|5|Кираса триумфа Туралиона
48642:258|5|Кираса триумфа Туралиона
48643:258|10|Боевые рукавицы триумфа Туралиона
48644:258|1|Большой шлем триумфа Туралиона
48645:258|7|Набедренники триумфа Туралиона
48646:258|3|Наплечные щитки триумфа Туралиона
48647:258|3|Наплечные щитки триумфа Лиадрин
48648:258|7|Набедренники триумфа Лиадрин
48649:258|1|Большой шлем триумфа Лиадрин
48650:258|10|Боевые рукавицы триумфа Лиадрин
48651:258|5|Кираса триумфа Лиадрин
48652:232|5|Кираса завоеваний Лиадрин
48653:232|10|Боевые рукавицы завоеваний Лиадрин
48654:232|1|Большой шлем завоеваний Лиадрин
48655:232|7|Набедренники завоеваний Лиадрин
48656:232|3|Наплечные щитки завоеваний Лиадрин
48657:245|5|Кираса триумфа Лиадрин
48658:245|10|Боевые рукавицы триумфа Лиадрин
48659:245|1|Большой шлем триумфа Лиадрин
48660:245|7|Набедренники триумфа Лиадрин
48661:245|3|Наплечные щитки триумфа Лиадрин
50078:251|5|Боевой доспех имирьярского повелителя
50079:251|10|Рукавицы имирьярского повелителя
50080:251|1|Полный шлем имирьярского повелителя
50081:251|7|Ножные латы имирьярского повелителя
50082:251|3|Латные наплечники имирьярского повелителя
50087:251|5|Кираса теневого клинка
50088:251|10|Рукавицы теневого клинка
50089:251|1|Полный шлем теневого клинка
50090:251|7|Ножные латы теневого клинка
50094:251|5|Боевой доспех повелителя Плети
50095:251|10|Рукавицы повелителя Плети
50096:251|1|Полный шлем повелителя Плети
50097:251|7|Ножные латы повелителя Плети
50098:251|3|Латные наплечники повелителя Плети
50105:251|3|Наплечье теневого клинка
50106:251|20|Плеточные одеяния
50107:251|10|Плеточные рукавицы
50108:251|1|Плеточный полный шлем
50109:251|7|Плеточные ножные латы
50113:251|3|Плеточное наплечье
50114:251|10|Боевые рукавицы ан'кахарского охотника за кровью
50115:251|1|Головной убор ан'кахарского охотника за кровью
50116:251|7|Набедренники ан'кахарского охотника за кровью
50117:251|3|Наплеч ан'кахарского охотника за кровью
50118:251|5|Мундир ан'кахарского охотника за кровью
50240:251|10|Перчатки мрачного шабаша
50241:251|1|Капюшон мрачного шабаша
50242:251|7|Поножи мрачного шабаша
50243:251|20|Одеяние мрачного шабаша
50244:251|3|Наплечные пластины мрачного шабаша
50275:251|10|Перчатки волшебника крови
50276:251|1|Капюшон волшебника крови
50277:251|7|Поножи волшебника крови
50278:251|20|Одеяние волшебника крови
50279:251|3|Наплечные пластины волшебника крови
50324:251|3|Латные наплечники клятвы Свету
50325:251|7|Ножные латы клятвы Свету
50326:251|1|Полный шлем клятвы Свету
50327:251|10|Рукавицы клятвы Свету
50328:251|5|Боевой доспех клятвы Свету
50391:251|10|Повязки послушника из Багрового Легиона
50392:251|1|Клобук послушника из Багрового Легиона
50393:251|7|Штаны послушника из Багрового Легиона
50394:251|20|Облачение послушника из Багрового Легиона
50396:251|3|Мантия послушника из Багрового Легиона
50765:251|1|Капюшон послушника из Багрового Легиона
50766:251|10|Перчатки послушника из Багрового Легиона
50767:251|3|Наплечные пластины послушника из Багрового Легиона
50768:251|20|Одеяние послушника из Багрового Легиона
50769:251|7|Поножи послушника из Багрового Легиона
50819:251|3|Плеточное оплечье
50820:251|7|Плеточные брюки
50821:251|1|Плеточный убор
50822:251|10|Плеточные перчатки
50823:251|20|Плеточные одежды
50824:251|3|Плеточные наплечные пластины
50825:251|7|Плеточные набедренники
50826:251|1|Плеточный наголовник
50827:251|10|Плеточные боевые перчатки
50828:251|20|Плеточное облачение
50830:251|5|Нагрудный доспех ледяной ведьмы
50831:251|10|Захваты ледяной ведьмы
50832:251|1|Большой шлем ледяной ведьмы
50833:251|7|Боевой килт ледяной ведьмы
50834:251|3|Наплечные щитки ледяной ведьмы
50835:251|5|Мундир ледяной ведьмы
50836:251|10|Боевые рукавицы ледяной ведьмы
50837:251|1|Головной убор ледяной ведьмы
50838:251|7|Набедренники ледяной ведьмы
50839:251|3|Наплеч ледяной ведьмы
50841:251|5|Хауберк ледяной ведьмы
50842:251|10|Перчатки ледяной ведьмы
50843:251|1|Шлем ледяной ведьмы
50844:251|7|Килт ледяной ведьмы
50845:251|3|Наплечные пластины ледяной ведьмы
50846:251|3|Наплечье имирьярского повелителя
50847:251|7|Набедренники имирьярского повелителя
50848:251|1|Великий шлем имирьярского повелителя
50849:251|10|Боевые рукавицы имирьярского повелителя
50850:251|5|Кираса имирьярского повелителя
50853:251|3|Наплечье повелителя Плети
50854:251|7|Набедренники повелителя Плети
50855:251|1|Большой шлем повелителя Плети
50856:251|10|Боевые рукавицы повелителя Плети
50857:251|5|Нагрудный доспех повелителя Плети
50860:251|3|Наплечные щитки клятвы Свету
50861:251|7|Набедренники клятвы Свету
50862:251|1|Большой шлем клятвы Свету
50863:251|10|Боевые рукавицы клятвы Свету
50864:251|5|Нагрудный доспех клятвы Свету
50865:251|3|Наплеч клятвы Свету
50866:251|7|Наголенники клятвы Свету
50867:251|1|Головной убор клятвы Свету
50868:251|10|Перчатки клятвы Свету
50869:251|5|Мундир клятвы Свету
51125:264|3|Освященные латные наплечники повелителя Плети
51126:264|7|Освященные ножные латы повелителя Плети
51127:264|1|Освященный полный шлем повелителя Плети
51128:264|10|Освященные рукавицы повелителя Плети
51129:264|5|Освященный боевой доспех повелителя Плети
51130:264|3|Освященное наплечье повелителя Плети
51131:264|7|Освященные набедренники повелителя Плети
51132:264|10|Освященные боевые рукавицы повелителя Плети
51133:264|1|Освященный большой шлем повелителя Плети
51134:264|5|Освященный нагрудный доспех повелителя Плети
51135:264|3|Освященное плеточное наплечье
51136:264|7|Освященные плеточные ножные латы
51137:264|1|Освященный плеточный полный шлем
51138:264|10|Освященные плеточные рукавицы
51139:264|20|Освященные плеточные одеяния
51140:264|3|Освященные плеточные наплечные пластины
51141:264|20|Освященное плеточное облачение
51142:264|7|Освященные плеточные набедренники
51143:264|1|Освященный плеточный наголовник
51144:264|10|Освященные плеточные боевые перчатки
51145:264|20|Освященные плеточные одежды
51146:264|7|Освященные плеточные брюки
51147:264|3|Освященное плеточное оплечье
51148:264|10|Освященные плеточные перчатки
51149:264|1|Освященный плеточный убор
51150:264|5|Освященный мундир ан'кахарского охотника за кровью
51151:264|3|Освященный наплеч ан'кахарского охотника за кровью
51152:264|7|Освященные набедренники ан'кахарского охотника за кровью
51153:264|1|Освященный головной убор ан'кахарского охотника за кровью
51154:264|10|Освященные боевые рукавицы ан'кахарского охотника за кровью
51155:264|3|Освященные наплечные пластины волшебника крови
51156:264|20|Освященное одеяние волшебника крови
51157:264|7|Освященные поножи волшебника крови
51158:264|1|Освященный капюшон волшебника крови
51159:264|10|Освященные перчатки волшебника крови
51160:264|3|Освященные латные наплечники клятвы Свету
51161:264|7|Освященные ножные латы клятвы Свету
51162:264|1|Освященный полный шлем клятвы Свету
51163:264|10|Освященные рукавицы клятвы Свету
51164:264|5|Освященный боевой доспех клятвы Свету
51165:264|5|Освященный мундир клятвы Свету
51166:264|3|Освященный наплеч клятвы Свету
51167:264|1|Освященный головной убор клятвы Свету
51168:264|7|Освященные наголенники клятвы Свету
51169:264|10|Освященные перчатки клятвы Свету
51170:264|3|Освященные наплечные щитки клятвы Свету
51171:264|7|Освященные набедренники клятвы Свету
51172:264|10|Освященные боевые рукавицы клятвы Свету
51173:264|1|Освященный большой шлем клятвы Свету
51174:264|5|Освященный нагрудный доспех клятвы Свету
51175:264|3|Освященные наплечные пластины послушника из Багрового Легиона
51176:264|20|Освященное одеяние послушника из Багрового Легиона
51177:264|7|Освященные поножи послушника из Багрового Легиона
51178:264|1|Освященный капюшон послушника из Багрового Легиона
51179:264|10|Освященные перчатки послушника из Багрового Легиона
51180:264|20|Освященное облачение послушника из Багрового Легиона
51181:264|7|Освященные штаны послушника из Багрового Легиона
51182:264|3|Освященное оплечье послушника из Багрового Легиона
51183:264|10|Освященные повязки послушника из Багрового Легиона
51184:264|1|Освященный клобук послушника из Багрового Легиона
51185:264|3|Освященное наплечье теневого клинка
51186:264|7|Освященные ножные латы теневого клинка
51187:264|1|Освященный полный шлем теневого клинка
51188:264|10|Освященные рукавицы теневого клинка
51189:264|5|Освященная кираса теневого клинка
51190:264|5|Освященный мундир ледяной ведьмы
51191:264|10|Освященные боевые рукавицы ледяной ведьмы
51192:264|1|Освященный головной убор ледяной ведьмы
51193:264|7|Освященные набедренники ледяной ведьмы
51194:264|3|Освященный наплеч ледяной ведьмы
51195:264|5|Освященный нагрудный доспех ледяной ведьмы
51196:264|10|Освященные захваты ледяной ведьмы
51197:264|1|Освященный большой шлем ледяной ведьмы
51198:264|7|Освященный боевой килт ледяной ведьмы
51199:264|3|Освященные наплечные щитки ледяной ведьмы
51200:264|5|Освященный хауберк ледяной ведьмы
51201:264|10|Освященные перчатки ледяной ведьмы
51202:264|1|Освященный шлем ледяной ведьмы
51203:264|7|Освященный килт ледяной ведьмы
51204:264|3|Освященные наплечные пластины ледяной ведьмы
51205:264|3|Освященные наплечные пластины мрачного шабаша
51206:264|20|Освященное одеяние мрачного шабаша
51207:264|7|Освященные поножи мрачного шабаша
51208:264|1|Освященный капюшон мрачного шабаша
51209:264|10|Освященные перчатки мрачного шабаша
51210:264|3|Освященные латные наплечники имирьярского повелителя
51211:264|7|Освященные ножные латы имирьярского повелителя
51212:264|1|Освященный полный шлем имирьярского повелителя
51213:264|10|Освященные рукавицы имирьярского повелителя
51214:264|5|Освященный боевой доспех имирьярского повелителя
51215:264|3|Освященное наплечье имирьярского повелителя
51216:264|7|Освященные набедренники имирьярского повелителя
51217:264|10|Освященные боевые рукавицы имирьярского повелителя
51218:264|1|Освященный великий шлем имирьярского повелителя
51219:264|5|Освященная кираса имирьярского повелителя
51220:277|5|Освященная кираса имирьярского повелителя
51221:277|1|Освященный великий шлем имирьярского повелителя
51222:277|10|Освященные боевые рукавицы имирьярского повелителя
51223:277|7|Освященные набедренники имирьярского повелителя
51224:277|3|Освященное наплечье имирьярского повелителя
51225:277|5|Освященный боевой доспех имирьярского повелителя
51226:277|10|Освященные рукавицы имирьярского повелителя
51227:277|1|Освященный полный шлем имирьярского повелителя
51228:277|7|Освященные ножные латы имирьярского повелителя
51229:277|3|Освященные латные наплечники имирьярского повелителя
51230:277|10|Освященные перчатки мрачного шабаша
51231:277|1|Освященный капюшон мрачного шабаша
51232:277|7|Освященные поножи мрачного шабаша
51233:277|20|Освященное одеяние мрачного шабаша
51234:277|3|Освященные наплечные пластины мрачного шабаша
51235:277|3|Освященные наплечные пластины ледяной ведьмы
51236:277|7|Освященный килт ледяной ведьмы
51237:277|1|Освященный шлем ледяной ведьмы
51238:277|10|Освященные перчатки ледяной ведьмы
51239:277|5|Освященный хауберк ледяной ведьмы
51240:277|3|Освященные наплечные щитки ледяной ведьмы
51241:277|7|Освященный боевой килт ледяной ведьмы
51242:277|1|Освященный большой шлем ледяной ведьмы
51243:277|10|Освященные захваты ледяной ведьмы
51244:277|5|Освященный нагрудный доспех ледяной ведьмы
51245:277|3|Освященный наплеч ледяной ведьмы
51246:277|7|Освященные набедренники ледяной ведьмы
51247:277|1|Освященный головной убор ледяной ведьмы
51248:277|10|Освященные боевые рукавицы ледяной ведьмы
51249:277|5|Освященный мундир ледяной ведьмы
51250:277|5|Освященная кираса теневого клинка
51251:277|10|Освященные рукавицы теневого клинка
51252:277|1|Освященный полный шлем теневого клинка
51253:277|7|Освященные ножные латы теневого клинка
51254:277|3|Освященное наплечье теневого клинка
51255:277|1|Освященный клобук послушника из Багрового Легиона
51256:277|10|Освященные повязки послушника из Багрового Легиона
51257:277|3|Освященное оплечье послушника из Багрового Легиона
51258:277|7|Освященные штаны послушника из Багрового Легиона
51259:277|20|Освященное облачение послушника из Багрового Легиона
51260:277|10|Освященные перчатки послушника из Багрового Легиона
51261:277|1|Освященный капюшон послушника из Багрового Легиона
51262:277|7|Освященные поножи послушника из Багрового Легиона
51263:277|20|Освященное одеяние послушника из Багрового Легиона
51264:277|3|Освященные наплечные пластины послушника из Багрового Легиона
51265:277|5|Освященный нагрудный доспех клятвы Свету
51266:277|1|Освященный большой шлем клятвы Свету
51267:277|10|Освященные боевые рукавицы клятвы Свету
51268:277|7|Освященные набедренники клятвы Свету
51269:277|3|Освященные наплечные щитки клятвы Свету
51270:277|10|Освященные перчатки клятвы Свету
51271:277|7|Освященные наголенники клятвы Свету
51272:277|1|Освященный головной убор клятвы Свету
51273:277|3|Освященный наплеч клятвы Свету
51274:277|5|Освященный мундир клятвы Свету
51275:277|5|Освященный боевой доспех клятвы Свету
51276:277|10|Освященные рукавицы клятвы Свету
51277:277|1|Освященный полный шлем клятвы Свету
51278:277|7|Освященные ножные латы клятвы Свету
51279:277|3|Освященные латные наплечники клятвы Свету
51280:277|10|Освященные перчатки волшебника крови
51281:277|1|Освященный капюшон волшебника крови
51282:277|7|Освященные поножи волшебника крови
51283:277|20|Освященное одеяние волшебника крови
51284:277|3|Освященные наплечные пластины волшебника крови
51285:277|10|Освященные боевые рукавицы ан'кахарского охотника за кровью
51286:277|1|Освященный головной убор ан'кахарского охотника за кровью
51287:277|7|Освященные набедренники ан'кахарского охотника за кровью
51288:277|3|Освященный наплеч ан'кахарского охотника за кровью
51289:277|5|Освященный мундир ан'кахарского охотника за кровью
51290:277|1|Освященный плеточный убор
51291:277|10|Освященные плеточные перчатки
51292:277|3|Освященное плеточное оплечье
51293:277|7|Освященные плеточные брюки
51294:277|20|Освященные плеточные одежды
51295:277|10|Освященные плеточные боевые перчатки
51296:277|1|Освященный плеточный наголовник
51297:277|7|Освященные плеточные набедренники
51298:277|20|Освященное плеточное облачение
51299:277|3|Освященные плеточные наплечные пластины
51300:277|20|Освященные плеточные одеяния
51301:277|10|Освященные плеточные рукавицы
51302:277|1|Освященный плеточный полный шлем
51303:277|7|Освященные плеточные ножные латы
51304:277|3|Освященное плеточное наплечье
51305:277|5|Освященный нагрудный доспех повелителя Плети
51306:277|1|Освященный большой шлем повелителя Плети
51307:277|10|Освященные боевые рукавицы повелителя Плети
51308:277|7|Освященные набедренники повелителя Плети
51309:277|3|Освященное наплечье повелителя Плети
51310:277|5|Освященный боевой доспех повелителя Плети
51311:277|10|Освященные рукавицы повелителя Плети
51312:277|1|Освященный полный шлем повелителя Плети
51313:277|7|Освященные ножные латы повелителя Плети
51314:277|3|Освященные латные наплечники повелителя Плети
]]
            for eidS, ilvS, invS, nmS in rawMeta:gmatch("(%d+):(%d+)|(%d+)|([^\n]+)") do
                MORKEL_META[tonumber(eidS)] = { ilvl = tonumber(ilvS), inv = tonumber(invS), name = nmS }
            end
        end
        local warmQueue = {}
        local warmDrv = CreateFrame("Frame")
        warmDrv:Hide()
        local warmRunning, warmAcc = false, 0

        local function DetectSubGrade(tierTag, ilvl)
            ilvl = tonumber(ilvl) or 0
            if ilvl <= 0 then return 0, 0 end
            if tierTag == "T9" then
                if ilvl < 239 then return 1, 232 end
                if ilvl < 252 then return 2, 245 end
                return 3, 258
            end
            if ilvl < 258 then return 1, 251 end
            if ilvl < 271 then return 2, 264 end
            return 3, 277
        end

        local function PushOwned(map, eid, where, forge, link)
            if not eid or eid <= 0 or not MORKEL_ITEMS[eid] then return end
            forge = tonumber(forge) or 0
            local cur = map[eid]
            local pNew = LOC_PRIO[where] or 0
            local pCur = cur and (LOC_PRIO[cur.where] or 0) or -1
            if (not cur) or forge > (cur.forge or -1) or (forge == cur.forge and pNew > pCur) then
                map[eid] = { where = where, forge = forge, link = link }
            end
        end

        local function BuildMorKelOwnedMap()
            local map = {}
            if type(GetInventoryItemLink) == "function" then
                for _, eqSlot in ipairs(EQUIP_INV_SLOTS) do
                    local lk = GetInventoryItemLink("player", eqSlot)
                    local eid = lk and AP.ExtractItemId and AP.ExtractItemId(lk)
                    if eid then PushOwned(map, eid, "equip", ResolveEquipForge(eqSlot, eid), lk) end
                end
            end
            if type(GetContainerNumSlots) == "function" and type(GetContainerItemLink) == "function" then
                for b = 0, 4 do
                    local nS = GetContainerNumSlots(b) or 0
                    for s = 1, nS do
                        local lk = GetContainerItemLink(b, s)
                        local eid = lk and AP.ExtractItemId and AP.ExtractItemId(lk)
                        if eid then PushOwned(map, eid, "bag", ResolveBagForge(b, s, eid), lk) end
                    end
                end
                if _G.BankFrame and _G.BankFrame:IsShown() then
                    for _, b in ipairs({ -1, 5, 6, 7, 8, 9, 10, 11 }) do
                        local nS = GetContainerNumSlots(b) or 0
                        for s = 1, nS do
                            local lk = GetContainerItemLink(b, s)
                            local eid = lk and AP.ExtractItemId and AP.ExtractItemId(lk)
                            if eid then PushOwned(map, eid, "bank", ResolveBagForge(b, s, eid), lk) end
                        end
                    end
                end
            end
            local ibItems = (type(SS._ibGetItems) == "function") and SS._ibGetItems() or (SS.ib and SS.ib.items) or {}
            for _, it in ipairs(ibItems) do
                if type(it) == "table" and (it.entry or it.link) then
                    local eid = tonumber(it.entry) or (AP.ExtractItemId and AP.ExtractItemId(it.link))
                    PushOwned(map, eid, "itembank", tonumber(it.forge) or 0, it.link)
                end
            end
            if not (_G.BankFrame and _G.BankFrame:IsShown()) then
                local pwh = rawget(_G, "PRIME_WhereItems")
                local bk = (type(pwh) == "table" and type(pwh.bk) == "table" and next(pwh.bk) ~= nil) and pwh.bk or (SS.wh and SS.wh.bk) or {}
                for eid, cnt in pairs(bk) do
                    if (tonumber(cnt) or 0) > 0 then
                        PushOwned(map, eid, "bank", 0, "item:" .. eid)
                    end
                end
            end
            for _, it in pairs(AP.petLootItems or {}) do
                if type(it) == "table" and it.itemId then
                    PushOwned(map, it.itemId, "petloot", tonumber(it.forgeTier) or 0, "item:" .. it.itemId)
                end
            end
            local ppl = rawget(_G, "PRIME_PetLoot")
            if type(ppl) == "table" and type(ppl.items) == "table" then
                for _, it in pairs(ppl.items) do
                    if type(it) == "table" then
                        local peid = tonumber(it.entry or it.itemId or it.id)
                        if peid then
                            PushOwned(map, peid, "petloot", tonumber(it.forge or it.forgeTier) or 0, "item:" .. peid)
                        end
                    end
                end
            end
            return map
        end

        local INV_TO_MORKEL_SLOT = { [1] = 1, [3] = 3, [5] = 5, [20] = 5, [7] = 7, [10] = 10 }
        local MORKEL_ITEM_TO_TIER = {}
        for _, sDef in ipairs(AP.MORKEL_SETS or {}) do
            for _, eid in ipairs(sDef.items or {}) do
                MORKEL_ITEM_TO_TIER[eid] = sDef.tier
            end
        end

        local MORKEL_CUR_ORDER = { 47241, 49426, 70000, 70017, 70018, 70019, 70020 }
        local MORKEL_CUR_RANK = {}
        for idx, cid in ipairs(MORKEL_CUR_ORDER) do MORKEL_CUR_RANK[cid] = idx end
        local MORKEL_CUR_SHORT = {
            [47241] = "Триумф",
            [49426] = "Лед",
            [70000] = "Токен",
            [70017] = "Мерц. пыль",
            [70018] = "Пыл. пыль",
            [70019] = "Астр. пыль",
            [70020] = "Эсс. эпох",
        }
        local MORKEL_CUR_FULL = {
            [47241] = "Эмблема триумфа",
            [49426] = "Эмблема льда",
            [70000] = "Токен мастерства",
            [70017] = "Мерцающая пыль",
            [70018] = "Пылающая пыль",
            [70019] = "Астральная пыль",
            [70020] = "Эссенция эпох",
        }

        SS.morkelLive = SS.morkelLive or { expected = 0, byEntry = {}, updatedAt = 0 }

        local function EnsureMorKelCostDB()
            AttuneParserDB = AttuneParserDB or {}
            local c = AttuneParserDB.morkelCostCache
            if type(c) ~= "table" then
                c = { byItem = {}, byGradeSlot = {}, byGrade = {} }
                AttuneParserDB.morkelCostCache = c
            end
            c.byItem = c.byItem or {}
            c.byGradeSlot = c.byGradeSlot or {}
            c.byGrade = c.byGrade or {}
            return c
        end

        local function CloneCostList(list)
            local out = {}
            for _, comp in ipairs(list or {}) do
                local ci, cn = tonumber(comp.item), tonumber(comp.count)
                if ci and ci > 0 and cn and cn > 0 then
                    out[#out + 1] = { item = ci, count = cn }
                end
            end
            return out
        end

        local function ResolveMorKelGradeKey(eid, fallbackTier)
            local tier = MORKEL_ITEM_TO_TIER[eid]
            if not tier and type(fallbackTier) == "string" then
                if fallbackTier:find("T10", 1, true) then tier = "T10"
                elseif fallbackTier:find("T9", 1, true) then tier = "T9" end
            end
            local meta = MORKEL_META[eid]
            local ilvl = tonumber(meta and meta.ilvl) or 0
            if ilvl <= 0 and type(GetItemInfo) == "function" then
                ilvl = tonumber(select(4, GetItemInfo(eid))) or 0
            end
            if tier and ilvl > 0 then
                local gr = DetectSubGrade(tier, ilvl)
                if gr and gr > 0 then return tier .. "." .. gr end
            end
            if type(fallbackTier) == "string" and fallbackTier ~= "" and fallbackTier ~= "DONE" then
                return fallbackTier
            end
            return tier or "T9"
        end

        local function RecordMorKelStepCost(eid, gradeKey, slotCode, step, costList)
            if not costList or #costList == 0 or step == nil then return end
            local db = EnsureMorKelCostDB()
            local sKey = tostring(step)
            if eid and eid > 0 then
                db.byItem[eid] = db.byItem[eid] or {}
                db.byItem[eid][sKey] = CloneCostList(costList)
            end
            if gradeKey and gradeKey ~= "" then
                if slotCode and slotCode > 0 then
                    db.byGradeSlot[gradeKey] = db.byGradeSlot[gradeKey] or {}
                    db.byGradeSlot[gradeKey][slotCode] = db.byGradeSlot[gradeKey][slotCode] or {}
                    db.byGradeSlot[gradeKey][slotCode][sKey] = CloneCostList(costList)
                end
                db.byGrade[gradeKey] = db.byGrade[gradeKey] or {}
                db.byGrade[gradeKey][sKey] = CloneCostList(costList)
            end
        end

        local function LookupMorKelStepCost(eid, gradeKey, slotCode, step)
            local sKey = tostring(step)
            local live = SS.morkelLive and SS.morkelLive.byEntry and SS.morkelLive.byEntry[eid]
            if live and live.cost and #live.cost > 0 then
                local liveStep = (live.status == 0) and 0 or live.next
                if liveStep == step then
                    return live.cost, "live"
                end
            end
            local db = EnsureMorKelCostDB()
            local bi = db.byItem[eid]
            if bi and bi[sKey] and #bi[sKey] > 0 then
                return bi[sKey], "item"
            end
            if gradeKey and gradeKey ~= "" then
                local gs = db.byGradeSlot[gradeKey]
                if gs and slotCode and gs[slotCode] and gs[slotCode][sKey] and #gs[slotCode][sKey] > 0 then
                    return gs[slotCode][sKey], "slot"
                end
                local bg = db.byGrade[gradeKey]
                if bg and bg[sKey] and #bg[sKey] > 0 then
                    return bg[sKey], "grade"
                end
            end
            return nil, nil
        end

        local function AddCostIntoTotals(totals, costList)
            for _, comp in ipairs(costList or {}) do
                local ci, cn = tonumber(comp.item), tonumber(comp.count)
                if ci and ci > 0 and cn and cn > 0 then
                    totals[ci] = (totals[ci] or 0) + cn
                end
            end
        end

        local function MergeTotals(dst, src)
            for ci, cn in pairs(src or {}) do
                if (tonumber(cn) or 0) > 0 then
                    dst[ci] = (dst[ci] or 0) + cn
                end
            end
        end

        local function SortedCurrencyIds(totals)
            local ids = {}
            for ci, cn in pairs(totals or {}) do
                if (tonumber(cn) or 0) > 0 then ids[#ids + 1] = ci end
            end
            table.sort(ids, function(a, b)
                local ra, rb = MORKEL_CUR_RANK[a] or 999, MORKEL_CUR_RANK[b] or 999
                if ra ~= rb then return ra < rb end
                return a < b
            end)
            return ids
        end

        local function ComputeMorKelPieceCost(eid, gradeKey, invId, doneTier, isCompleted, owned, ownedForge)
            local out = {
                totals = {},
                steps = {},
                totalSteps = 0,
                knownSteps = 0,
                unknownSteps = 0,
                complete = true,
                nextStep = nil,
                nextCost = nil,
            }
            if isCompleted or (doneTier and doneTier >= 3) then
                return out
            end
            local slotCode = INV_TO_MORKEL_SLOT[invId] or 0
            local live = SS.morkelLive and SS.morkelLive.byEntry and SS.morkelLive.byEntry[eid]
            local steps = {}
            if owned then
                local startF = math_max(tonumber(ownedForge) or 0, math_max(0, doneTier or -1))
                for s = startF + 1, 3 do
                    steps[#steps + 1] = s
                end
            elseif (doneTier or -1) <= 0 then
                -- У Мор'Кела покупка базы (step=0, BUYBASE) выдает вещь сразу Эпической (тир 1), далее 2 (Лег.) и 3 (Титан).
                -- Если вещи нет на руках (даже при поглощенной базе T0), приходится покупать базу у Мор'Кела заново ({0, 2, 3}).
                local hasBuy = (live and live.status == 0) or (LookupMorKelStepCost(eid, gradeKey, slotCode, 0) ~= nil)
                local hasStep1 = (LookupMorKelStepCost(eid, gradeKey, slotCode, 1) ~= nil)
                if hasBuy or not hasStep1 then
                    steps = { 0, 2, 3 }
                else
                    steps = { 1, 2, 3 }
                end
            else
                for s = doneTier + 1, 3 do
                    steps[#steps + 1] = s
                end
            end

            out.steps = steps
            out.totalSteps = #steps
            out.nextStep = steps[1]
            for idx, s in ipairs(steps) do
                local cList = LookupMorKelStepCost(eid, gradeKey, slotCode, s)
                if cList and #cList > 0 then
                    out.knownSteps = out.knownSteps + 1
                    AddCostIntoTotals(out.totals, cList)
                    if idx == 1 then out.nextCost = cList end
                else
                    out.unknownSteps = out.unknownSteps + 1
                end
            end
            out.complete = (out.unknownSteps == 0)
            return out
        end

        function SS.onMorKelMsg(prefix, message)
            message = tostring(message or "")
            if prefix == "ASMSG_MORKEL_OPEN" then
                SS.morkelLive.expected = tonumber(message) or 0
                SS.morkelLive.byEntry = {}
                SS.morkelLive.updatedAt = (type(GetTime) == "function" and GetTime()) or 0
            elseif prefix == "ASMSG_MORKEL_SET" then
                local _, isetS, _, tierS, slotsS = strsplit("\t", message, 5)
                local iset = tonumber(isetS) or 0
                local changed = false
                if slotsS and slotsS ~= "" then
                    for part in slotsS:gmatch("[^;]+") do
                        local scS, eS, curS, nxS, stS, costS = strsplit(":", part)
                        local sc = tonumber(scS) or 0
                        local eid = tonumber(eS) or 0
                        local cur = tonumber(curS) or -1
                        local nx = tonumber(nxS) or 0
                        local st = tonumber(stS) or 0
                        if eid > 0 then
                            local costList = {}
                            if costS and costS ~= "" then
                                for comp in costS:gmatch("[^|]+") do
                                    local ciS, cnS = strsplit(",", comp)
                                    local ci, cn = tonumber(ciS), tonumber(cnS)
                                    if ci and ci > 0 and cn and cn > 0 then
                                        costList[#costList + 1] = { item = ci, count = cn }
                                    end
                                end
                            end
                            local gradeKey = ResolveMorKelGradeKey(eid, tierS)
                            SS.morkelLive.byEntry[eid] = {
                                iset = iset,
                                tier = tierS or "",
                                gradeKey = gradeKey,
                                slotCode = sc,
                                cur = cur,
                                next = nx,
                                status = st,
                                cost = costList,
                            }
                            if #costList > 0 then
                                local step = (st == 0) and 0 or ((nx >= 1 and nx <= 3) and nx or nil)
                                if step ~= nil then
                                    RecordMorKelStepCost(eid, gradeKey, sc, step, costList)
                                end
                            end
                            changed = true
                        end
                    end
                end
                SS.morkelLive.updatedAt = (type(GetTime) == "function" and GetTime()) or 0
                if changed then
                    AP:Fire("SERVER_SYNC_UPDATED", "ASMSG_MORKEL_SET")
                end
            end
        end

        function AP:FormatMorKelCost(totals, opts)
            opts = opts or {}
            local ids = SortedCurrencyIds(totals)
            if #ids == 0 then return "" end
            local sep = opts.sep or ", "
            local parts = {}
            for _, cid in ipairs(ids) do
                local need = totals[cid] or 0
                local have = AP.GetCurrencyCountTotal and AP:GetCurrencyCountTotal(cid) or 0
                local col = (have >= need) and "|cff40ff40" or "|cffff9f43"
                local nm = (opts.fullNames and MORKEL_CUR_FULL[cid]) or MORKEL_CUR_SHORT[cid]
                if not nm then
                    local gi = (type(GetItemInfo) == "function") and GetItemInfo(cid) or nil
                    nm = gi or ("#" .. cid)
                end
                local icStr = ""
                if opts.withIcons and type(GetItemIcon) == "function" then
                    local ic = GetItemIcon(cid)
                    if ic then icStr = "|T" .. ic .. ":13:13:0:0|t " end
                end
                parts[#parts + 1] = string.format("%s%s%d|r %s", icStr, col, need, nm)
            end
            return table.concat(parts, sep)
        end

        function AP:GetMorKelCostBreakdownLines(costObj)
            local lines = {}
            if not costObj or not costObj.totals then return lines end
            local ids = SortedCurrencyIds(costObj.totals)
            for _, cid in ipairs(ids) do
                local need = costObj.totals[cid] or 0
                local have = AP.GetCurrencyCountTotal and AP:GetCurrencyCountTotal(cid) or 0
                local nm = MORKEL_CUR_FULL[cid] or ((type(GetItemInfo) == "function") and GetItemInfo(cid)) or ("Предмет #" .. cid)
                local shortDef = math_max(0, need - have)
                lines[#lines + 1] = {
                    itemId = cid,
                    name = nm,
                    need = need,
                    have = have,
                    deficit = shortDef,
                    enough = (have >= need),
                }
            end
            return lines
        end

        function AP:GetMorKelSetsProgress(opts)
            opts = opts or {}
            local tierFilter = opts.tierFilter or "ALL"
            local classFilter = opts.classFilter or "HERO"
            local onlyIncomplete = opts.onlyIncomplete == true
            local pClass = (type(UnitClass) == "function") and select(2, UnitClass("player")) or nil
            local pFacRaw = (type(UnitFactionGroup) == "function") and UnitFactionGroup("player") or nil
            local pFac = (pFacRaw == "Alliance" and "A") or (pFacRaw == "Horde" and "H") or nil

            local ownedMap = BuildMorKelOwnedMap()
            local groups = {}
            local totTit, totPieces, totInProg, totOwned, totRemStats, totUncached = 0, 0, 0, 0, 0, 0
            local grandCost = { totals = {}, totalSteps = 0, knownSteps = 0, unknownSteps = 0, complete = true }

            for _, sDef in ipairs(AP.MORKEL_SETS or {}) do
                local tOk = (tierFilter == "ALL") or (sDef.tier == tierFilter)
                local hasOwnedInSet = false
                for _, eid in ipairs(sDef.items) do
                    if ownedMap[eid] then hasOwnedInSet = true; break end
                end
                local cOk = (classFilter == "ALL")
                    or ((not pClass or sDef.cls == pClass) and (not sDef.fac or not pFac or sDef.fac == pFac or hasOwnedInSet))

                if tOk and cOk then
                    local buckets = {}
                    for _, eid in ipairs(sDef.items) do
                        local info = AP.GetItemInfo and AP:GetItemInfo(eid) or nil
                        local meta = MORKEL_META[eid]
                        local giName, _, giQual, giIlvl, _, _, _, _, giEquipLoc, giTex = nil, nil, nil, 0, nil, nil, nil, nil, nil, nil
                        if type(GetItemInfo) == "function" then
                            giName, _, giQual, giIlvl, _, _, _, _, giEquipLoc, giTex = GetItemInfo(eid)
                        end
                        local ilvl = tonumber((meta and meta.ilvl and meta.ilvl > 0 and meta.ilvl) or (giIlvl and giIlvl > 0 and giIlvl) or (info and info.ilvl)) or 0
                        local grade, gradeIlvl = DetectSubGrade(sDef.tier, ilvl)
                        local invId = (meta and meta.inv and meta.inv > 0 and meta.inv) or (info and info.invType and info.invType > 0 and info.invType) or 0
                        if invId == 0 and giEquipLoc then
                            for kId, locStr in pairs(INV_ID_TO_LOC) do
                                if locStr == giEquipLoc then invId = kId; break end
                            end
                        end
                        local ow = ownedMap[eid]
                        local doneTier = (info and info.doneTier ~= nil) and info.doneTier or -1
                        local curPct = (info and info.curPct) or 0
                        local remStats = (info and info.remainStats) or 0
                        local isComp = (info and info.isCompleted) == true
                        local owForge = ow and (tonumber(ow.forge) or 0) or nil
                        local gradeKey = (grade > 0) and (sDef.tier .. "." .. grade) or sDef.tier
                        local pieceCost = ComputeMorKelPieceCost(eid, gradeKey, invId, doneTier, isComp, ow, owForge)
                        local rec = {
                            eid = eid,
                            name = (giName and giName ~= "" and giName) or (meta and meta.name) or (info and info.name) or ("Предмет #" .. eid),
                            quality = tonumber(giQual or (info and info.quality)) or 4,
                            ilvl = ilvl,
                            inv = invId,
                            slotLabel = SLOT_LABEL[invId] or "Слот",
                            slotOrder = SLOT_ORDER[invId] or 9,
                            tex = giTex or (type(GetItemIcon) == "function" and GetItemIcon(eid)) or DEFAULT_PICK_ICON,
                            doneTier = doneTier,
                            doneTierName = (doneTier >= 0 and AP.TIER_NAMES and AP.TIER_NAMES[doneTier]) or nil,
                            curPct = curPct,
                            isNew = (doneTier < 0),
                            isCompleted = isComp,
                            coreStatsSum = (info and info.coreStatsSum) or 0,
                            statsKnown = (info and info.statsKnown) == true,
                            remainStats = isComp and 0 or remStats,
                            apsLeft = pieceCost.totalSteps,
                            morkelCost = pieceCost,
                            owned = ow,
                            ownedForge = owForge,
                            readyToAbsorb = (ow ~= nil and not isComp and owForge > doneTier),
                            uncached = ((tonumber(giIlvl) or 0) <= 0),
                        }
                        if rec.uncached then totUncached = totUncached + 1 end
                        local bkKey = grade
                        if not buckets[bkKey] then
                            buckets[bkKey] = {
                                key = sDef.id .. ":" .. grade,
                                setId = sDef.id,
                                tier = sDef.tier,
                                grade = grade,
                                gradeIlvl = gradeIlvl,
                                gradeLabel = (grade > 0) and (sDef.tier .. "." .. grade) or (sDef.tier .. " (без кэша)"),
                                name = sDef.name,
                                role = sDef.role,
                                cls = sDef.cls,
                                className = CLASS_RUS[sDef.cls] or sDef.cls,
                                fac = sDef.fac,
                                items = {},
                                doneTit = 0,
                                inProg = 0,
                                unabsorbed = 0,
                                ownedCount = 0,
                                remainStats = 0,
                                apsLeft = 0,
                                morkelCost = { totals = {}, totalSteps = 0, knownSteps = 0, unknownSteps = 0, complete = true },
                            }
                        end
                        local grp = buckets[bkKey]
                        grp.items[#grp.items + 1] = rec
                        if rec.isCompleted then
                            grp.doneTit = grp.doneTit + 1
                        elseif rec.doneTier >= 0 then
                            grp.inProg = grp.inProg + 1
                        else
                            grp.unabsorbed = grp.unabsorbed + 1
                        end
                        if rec.owned then grp.ownedCount = grp.ownedCount + 1 end
                        grp.remainStats = grp.remainStats + (rec.remainStats or 0)
                        grp.apsLeft = grp.apsLeft + (pieceCost.totalSteps or 0)
                        MergeTotals(grp.morkelCost.totals, pieceCost.totals)
                        grp.morkelCost.totalSteps = grp.morkelCost.totalSteps + (pieceCost.totalSteps or 0)
                        grp.morkelCost.knownSteps = grp.morkelCost.knownSteps + (pieceCost.knownSteps or 0)
                        grp.morkelCost.unknownSteps = grp.morkelCost.unknownSteps + (pieceCost.unknownSteps or 0)
                        grp.morkelCost.complete = (grp.morkelCost.unknownSteps == 0)
                    end

                    for _, g in pairs(buckets) do
                        table.sort(g.items, function(a, b)
                            if a.slotOrder ~= b.slotOrder then return a.slotOrder < b.slotOrder end
                            return a.eid < b.eid
                        end)
                        if (not onlyIncomplete) or (g.doneTit < #g.items) then
                            groups[#groups + 1] = g
                            MergeTotals(grandCost.totals, g.morkelCost.totals)
                            grandCost.totalSteps = grandCost.totalSteps + (g.morkelCost.totalSteps or 0)
                            grandCost.knownSteps = grandCost.knownSteps + (g.morkelCost.knownSteps or 0)
                            grandCost.unknownSteps = grandCost.unknownSteps + (g.morkelCost.unknownSteps or 0)
                        end
                        totTit = totTit + g.doneTit
                        totPieces = totPieces + #g.items
                        totInProg = totInProg + g.inProg
                        totOwned = totOwned + g.ownedCount
                        totRemStats = totRemStats + g.remainStats
                    end
                end
            end

            grandCost.complete = (grandCost.unknownSteps == 0)

            table.sort(groups, function(a, b)
                if a.cls ~= b.cls then return (a.className or "") < (b.className or "") end
                if a.tier ~= b.tier then return (a.tier == "T9") end
                local ga = (a.grade == 0) and 99 or a.grade
                local gb = (b.grade == 0) and 99 or b.grade
                if a.role ~= b.role then return a.role < b.role end
                if ga ~= gb then return ga < gb end
                return a.setId < b.setId
            end)

            return {
                groups = groups,
                totalTit = totTit,
                totalPieces = totPieces,
                totalInProg = totInProg,
                totalOwned = totOwned,
                totalRemainStats = totRemStats,
                morkelCost = grandCost,
                uncachedCount = totUncached,
                warming = warmRunning == true,
                warmRemaining = #warmQueue,
            }
        end

        local warmRetry = {}
        local warmPassChanged = false
        local warmPass = 0
        local MAX_WARM_PASSES = 3
        warmDrv:SetScript("OnUpdate", function(self, elapsed)
            if not warmRunning then self:Hide(); return end
            warmAcc = warmAcc + (elapsed or 0)
            if warmAcc < 0.14 then return end
            warmAcc = 0
            local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
                or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
            if inC then return end
            if type(IsInInstance) == "function" and select(1, IsInInstance()) then return end
            if type(AP.IsStoreCacheBusy) == "function" and AP:IsStoreCacheBusy() then return end
            local nextEid = table.remove(warmQueue, 1)
            if not nextEid and #warmRetry > 0 and warmPass < MAX_WARM_PASSES then
                warmPass = warmPass + 1
                warmQueue = warmRetry
                warmRetry = {}
                nextEid = table.remove(warmQueue, 1)
                warmAcc = -0.30
            end
            if not nextEid then
                warmRunning = false
                warmRetry = {}
                self:Hide()
                if warmPassChanged and type(AP.InvalidateCaches) == "function" then
                    warmPassChanged = false
                    AP:InvalidateCaches(true)
                end
                AP:Fire("SERVER_SYNC_UPDATED", "MORKEL_WARM")
                return
            end
            if type(GetItemInfo) == "function" and GetItemInfo(nextEid) then
                if type(AP.WarmItemStatsFromCache) == "function" and AP:WarmItemStatsFromCache(nextEid) then
                    warmPassChanged = true
                end
            else
                if type(SS._ibWarmCache) == "function" then
                    SS._ibWarmCache("item:" .. nextEid)
                end
                if warmPass < MAX_WARM_PASSES then
                    warmRetry[#warmRetry + 1] = nextEid
                end
            end
            if (#warmQueue % 10) == 0 then
                if warmPassChanged and type(AP.InvalidateCaches) == "function" then
                    warmPassChanged = false
                    AP:InvalidateCaches(true)
                end
                AP:Fire("SERVER_SYNC_UPDATED", "MORKEL_WARM")
            end
        end)

        function AP:WarmMorKelSetsCache(opts)
            local inC = (type(InCombatLockdown) == "function" and InCombatLockdown())
                or (type(UnitAffectingCombat) == "function" and UnitAffectingCombat("player"))
            if inC or (type(IsInInstance) == "function" and select(1, IsInInstance())) then
                warmRunning = false
                warmDrv:Hide()
                return 0
            end
            local res = AP:GetMorKelSetsProgress(opts)
            warmQueue = {}
            warmRetry = {}
            warmPass = 0
            warmPassChanged = false
            local seen = {}
            for _, g in ipairs(res.groups or {}) do
                for _, it in ipairs(g.items or {}) do
                    if (it.uncached or not it.statsKnown) and not seen[it.eid] then
                        seen[it.eid] = true
                        warmQueue[#warmQueue + 1] = it.eid
                    end
                end
            end
            if #warmQueue == 0 then
                warmRunning = false
                warmDrv:Hide()
                return 0
            end
            warmRunning = true
            warmAcc = 0.2
            warmDrv:Show()
            return #warmQueue
        end
    end
end

do
    local pf = rawget(_G, "AttuneParserFrame")
    if pf and pf.tabPanels and pf.content and type(AP.BuildServerSyncTab) == "function" then
        if pf.tabPanels.server and pf.tabPanels.server.Hide then pf.tabPanels.server:Hide() end
        pf.tabPanels.server = AP.BuildServerSyncTab(pf.content)
        if pf.activeTab ~= "server" then pf.tabPanels.server:Hide() end
    end
end
