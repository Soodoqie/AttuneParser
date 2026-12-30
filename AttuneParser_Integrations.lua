-- AttuneParser_Integrations.lua - Тесная интеграция с Путеводителем по приключениям (EJ),
-- самодостаточный помощник аукциона (PrimeAH + 3.3.5) и оповещения обмена (Trade).
local AP = rawget(_G, "AttuneParser")
if not AP then return end

AP._hasStandaloneUI = true
AP._hasStandaloneAuctionUI = true
AP._hasStandaloneTradeAlert = true

local PS = AP.Skin
local QUAL_HEX = AP.QUAL_HEX

local function ItemColorName(it)
    local qCol = QUAL_HEX[(it and it.quality) or 2] or "|cffffffff"
    return qCol .. tostring((it and it.name) or ("Предмет #" .. tostring(it and it.itemId or "?"))) .. "|r"
end
AP.ItemColorName = ItemColorName

---------------------------------------------------------------------------
-- 1. Путеводитель по приключениям (EncounterJournal): API, оверлей, метки лута
---------------------------------------------------------------------------
do
    local ejCache = { built = false, byZoneId = {}, byEjId = {}, entries = {} }
    local ejOverlay
    local pendingOpen = nil
    local hookInstalled = false
    local watcher
    local AfterOnce = AP.AfterOnce or AP.After
    local function RefreshJournal()
        AP:RefreshEJOverlay()
    end
    local function QueueJournalRefresh(delay)
        local ej = rawget(_G, "EncounterJournal")
        if ej and ej:IsShown() then AfterOnce(delay, RefreshJournal, "ap_ej_live") end
    end
    local UpdateEJLootBadges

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

        if (wantPlayers or wantHeroic ~= nil) and not AP.IsCombatLocked() then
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
            if AP.IsCombatLocked() then return end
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
            AP.Chat("|cff38bdf8[AttuneParser]|r Инст не найден в Путеводителе: " .. tostring(p.zoneName))
        end
        QueueJournalRefresh(0.18)
    end

    function AP:OpenEncounterJournal(zoneIdOrName, itemId, diffMask)
        local zid, zName = self:ResolveZoneReference(zoneIdOrName)

        if zid and zid > 0 and type(AP.IsZoneInstance) == "function" and not AP:IsZoneInstance(zid) then
            AP.Print(tostring(zName or zid) .. " - открытая локация (не инст Путеводителя).")
            return false
        end

        pendingOpen = (zid or zName or itemId) and { zoneId = zid, zoneName = zName, itemId = itemId, diffMask = diffMask } or nil

        local ej = rawget(_G, "EncounterJournal")
        if (not ej or not ej:IsShown()) and AP.IsInCombat() then
            AP.Print("Открытие Путеводителя недоступно в бою.")
            pendingOpen = nil
            return false
        end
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
                AP.Print("Путеводитель по приключениям недоступен на этом клиенте.")
            end
            return false
        end

        if not ej:IsShown() then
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
            QueueJournalRefresh(0.08)
        end
        return true
    end

    function AP:ToggleEncounterJournal()
        local ej = rawget(_G, "EncounterJournal")
        if ej and ej:IsShown() then
            if AP.IsInCombat() then
                AP.Print("Закрытие Путеводителя недоступно в бою.")
                return true
            end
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
        AP.Chat(string.format("|cff38bdf8[EJ Debug]|r frame=%s shown=%s ejId=%s zone=%s entries=%d",
            tostring(ej ~= nil), tostring(ej and ej:IsShown()), tostring(ctx.ejId), tostring(ctx.zoneId), #ejCache.entries))
        local fns = {}
        for _, fn in ipairs({ "EJ_SetDifficulty", "EJ_GetDifficulty", "EJ_IsValidInstanceDifficulty", "EJ_GetEncounterInfoByIndex", "EJ_SelectEncounter", "EJ_GetNumLoot", "EJ_GetLootInfoByIndex", "EncounterJournal_DisplayEncounter", "EncounterJournal_OpenJournal", "EncounterJournal_SelectDifficulty", "EncounterJournal_ShowLootTab", "EncounterJournal_SetTab" }) do
            if type(rawget(_G, fn)) == "function" then table.insert(fns, fn) end
        end
        AP.Chat("  APIs: " .. (#fns > 0 and table.concat(fns, ", ") or "none"))
        local dbList = FindEJDifficultyButtons(ej)
        local dbParts = {}
        for _, db in ipairs(dbList) do
            table.insert(dbParts, tostring(db:GetName() or "anon") .. "=" .. tostring(ExtractButtonText(db)))
        end
        AP.Chat("  DiffBtns(" .. #dbParts .. "): " .. table.concat(dbParts, " | "))
        local vDiffs = GetValidEJDiffIDs()
        local gdi = rawget(_G, "GetDifficultyInfo")
        local vdParts = {}
        for _, did in ipairs(vDiffs) do
            local dNm = gdi and select(2, pcall(gdi, did)) or "?"
            table.insert(vdParts, did .. "(" .. tostring(dNm) .. ")")
        end
        AP.Chat("  ValidDiffs: " .. table.concat(vdParts, ", ") .. " cur=" .. tostring(_G.EJ_GetDifficulty and select(2, pcall(_G.EJ_GetDifficulty))))
        local c1, c2 = nil, nil
        if _G.EJ_GetLootFilter then
            local okF, f1, f2 = pcall(_G.EJ_GetLootFilter)
            if okF then c1, c2 = f1, f2 end
        end
        AP.Chat("  LootFilter: cls=" .. tostring(c1) .. " spec=" .. tostring(c2) .. " clearBtn=" .. tostring(rawget(_G, "EncounterJournalEncounterFrameInfoLootScrollFrameClassFilterClearFrame") ~= nil))
        local gEnc = rawget(_G, "EJ_GetEncounterInfoByIndex")
        if gEnc then
            local eId, eNm = ExtractEncounterEntry(gEnc, 1, ctx.ejId)
            AP.Chat("  Boss#1: id=" .. tostring(eId) .. " name=" .. tostring(eNm))
        end
    end

    local function UpdateSingleLootButton(btn)
        if not btn or not btn:IsShown() then return end
        if AP:GetSetting("showEJBadges") == false then
            if btn._apBadge then btn._apBadge:Hide() end
            btn._apBadgeSig = nil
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
            btn._apBadgeSig = nil
            return
        end
        local link = btn.link or btn.itemLink
        local bl = AP:IsItemBlacklisted(itemId, nil) and 1 or 0
        local isCached = (type(GetItemInfo) == "function" and GetItemInfo(itemId) ~= nil) and 1 or 0
        local sig = tostring(itemId) .. ":" .. tostring(link or "") .. ":" .. tostring(AP._dataEpoch or 0) .. ":" .. bl .. ":" .. isCached
        if btn._apBadge and btn._apBadgeSig == sig then
            if btn._apBadgeTxt and btn._apBadgeTxt ~= "" then
                btn._apBadge:Show()
            else
                btn._apBadge:Hide()
            end
            return
        end
        if not btn._apBadge then
            local fs = PS.MakeText(btn, "B", 10.5)
            fs:SetPoint("TOPRIGHT", btn, "TOPRIGHT", -6, -4)
            fs:SetJustifyH("RIGHT")
            btn._apBadge = fs
        end
        local usable, accOk = AP:CanHeroAbsorb(itemId, link)
        local info = AP:GetItemInfo(itemId, link)
        if not info or info.noAttune then
            btn._apBadgeSig = sig
            btn._apBadgeTxt = ""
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
            if bl == 1 then
                txt = txt .. " |cffff5050[ЧС]|r"
            end
        elseif accOk then
            txt = "|cff38bdf8Твин|r"
        end
        btn._apBadgeSig = sig
        btn._apBadgeTxt = txt
        if txt ~= "" then
            btn._apBadge:SetText(txt)
            btn._apBadge:Show()
        else
            btn._apBadge:Hide()
        end
    end

    local function UpdateLootChildren(...)
        for i = 1, select("#", ...) do
            pcall(UpdateSingleLootButton, select(i, ...))
        end
    end

    UpdateEJLootBadges = function()
        local ej = rawget(_G, "EncounterJournal")
        if not ej or not ej:IsShown() then return end
        if ej.encounter and ej.encounter.IsShown and not ej.encounter:IsShown() then
            return
        end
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
            UpdateLootChildren(scrollChild:GetChildren())
        end
    end

    -- A clamped sidecar moves over the journal when its edge hits the
    -- screen. Fit the pair in FrameXML's left slot, preserving its anchor.
    local originalScale, fittedScale, pendingFit
    local function SetJournalScale(ej, scale)
        if not ej then return end
        local current = ej:GetScale()
        if current ~= fittedScale then originalScale = nil end
        local base = originalScale or current
        local target = scale or base
        if math.abs(current - target) > 0.0001 then
            if InCombatLockdown() and ej:IsProtected() then return false end
            ej:SetScale(target)
        end
        if target < base then
            originalScale, fittedScale = base, ej:GetScale()
        else
            originalScale, fittedScale = nil, nil
        end
        return true
    end

    local journalSlots = { "left", "doublewide", "center", "right" }
    local journalGap = 4

    local journalRow, aurasChanged
    local function ClearRow()
        if journalRow and watcher then watcher:UnregisterEvent("UNIT_AURA") end
        journalRow, aurasChanged = nil, nil
    end

    -- Measure the two candidate columns from the original journal top. A
    -- debuff may push one candidate down into the damage meter below it.
    local function ColumnTops(panel)
        local left, right = journalRow.left - journalGap, journalRow.right + journalGap
        local width, height = panel:GetWidth(), panel:GetHeight()
        local leftTop, rightTop = journalRow.top, journalRow.top
        local uiScale = UIParent:GetEffectiveScale()
        for i = 1, DEBUFF_MAX_DISPLAY or 16 do
            local icon = _G["DebuffButton" .. i]
            if icon and icon:IsVisible() and icon:GetLeft() and icon:GetBottom() then
                local ratio = icon:GetEffectiveScale() / uiScale
                local below = icon:GetBottom() * ratio - journalGap
                if below >= height and icon:GetTop() * ratio > journalRow.top - height then
                    local l, r = icon:GetLeft() * ratio, icon:GetRight() * ratio
                    if r > left - width and l < left then leftTop = math.min(leftTop, below) end
                    if r > right and l < right + width then rightTop = math.min(rightTop, below) end
                end
            end
        end
        return leftTop, rightTop
    end

    local function PlaceRow(panel)
        aurasChanged = nil
        local leftTop, rightTop = ColumnTops(panel)
        if journalRow.leftTop == leftTop and journalRow.rightTop == rightTop then return not pendingFit end
        journalRow.leftTop, journalRow.rightTop = leftTop, rightTop
        local width, height = panel:GetWidth(), panel:GetHeight()
        local left, right = journalRow.left - journalGap, journalRow.right + journalGap
        local uiScale = UIParent:GetEffectiveScale()
        local before = math.min(1, left / width, leftTop / height)
        local after = math.min(1, (UIParent:GetWidth() - right) / width, rightTop / height)
        -- The panel fits if it ends either above the obstacle or beside it.
        local function Reserve(frame)
            if not (frame and frame.GetLeft and frame:IsVisible()) then return end
            local l, r, t, d = frame:GetLeft(), frame:GetRight(), frame:GetTop(), frame:GetBottom()
            if not (l and r and t and d) then return end
            local ratio = frame:GetEffectiveScale() / uiScale
            local above = t * ratio + journalGap
            if r * ratio <= journalRow.left and d * ratio < leftTop then
                local beside = left - r * ratio - journalGap
                before = math.min(before, math.max(beside / width, (leftTop - above) / height))
            end
            if l * ratio >= journalRow.right and d * ratio < rightTop then
                local beside = l * ratio - right - journalGap
                after = math.min(after, math.max(beside / width, (rightTop - above) / height))
            end
        end
        Reserve(Minimap)
        local meter = PrimeSkada or Skada
        if meter and meter.GetWindows then
            for _, window in ipairs(meter:GetWindows() or {}) do Reserve(window.bargroup) end
        end
        local scale = math.max(before, after)
        if scale < .8 then return false end
        local onLeft = before > after or (before == after and journalRow.preferLeft)
        local x = onLeft and left - width * scale or right
        local top = onLeft and leftTop or rightTop
        panel:SetScale(scale)
        panel:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x / scale, (top - UIParent:GetHeight()) / scale)
        return true
    end

    -- The panel manager can leave another window beside the journal. Measure
    -- the occupied row in UIParent units, without anchoring to protected peers.
    local function DockBesideRow(ej, panel, preferLeft, sw)
        if not GetUIPanel then return end
        local left, right
        local uiScale = UIParent:GetEffectiveScale()
        for _, slot in ipairs(journalSlots) do
            local other = GetUIPanel(slot)
            if other and other ~= ej and other:IsShown() then
                local l, r = other:GetLeft(), other:GetRight()
                if not l or not r then return false end
                local ratio = other:GetEffectiveScale() / uiScale
                left = math.min(left or sw, l * ratio)
                right = math.max(right or 0, r * ratio)
            end
        end
        if not left then return end
        if not SetJournalScale(ej) then return false end
        local l, r, top = ej:GetLeft(), ej:GetRight(), ej:GetTop()
        if not l or not r or not top then return false end
        local ratio = ej:GetEffectiveScale() / uiScale
        journalRow = {
            left = math.min(left, l * ratio), right = math.max(right, r * ratio),
            top = top * ratio, preferLeft = preferLeft,
        }
        if watcher then watcher:RegisterEvent("UNIT_AURA") end
        return PlaceRow(panel)
    end

    local function DockJournal(ej, panel, preferLeft)
        local gap = journalGap
        local sw, sh = UIParent:GetWidth(), UIParent:GetHeight()
        local anchor, parent, rel, x, y = ej:GetPoint()
        local w = panel:GetWidth() + gap
        local scale = 1
        if sw <= 0 or sh <= 0 then return false end
        local besideRow = DockBesideRow(ej, panel, preferLeft, sw)
        if besideRow ~= nil then return besideRow end
        if parent == UIParent and ej:GetParent() == UIParent and anchor == rel
            and (anchor == "TOPLEFT" or anchor == "CENTER") then
            local current = ej:GetScale()
            local base = current == fittedScale and originalScale or current
            local width, height
            if anchor == "TOPLEFT" then
                if x * base < w then preferLeft = false end
                width = (x + ej:GetWidth()) * base + (preferLeft and 0 or w)
                height = math.max(ej:GetHeight() * base, panel:GetHeight()) - y * base
            else
                local half = ej:GetWidth() * base / 2
                if sw / 2 - half - math.abs(x) * base < w then preferLeft = x > 0 end
                width = 2 * (half + math.max(math.abs(x) * base, w - math.abs(x) * base))
                height = math.max(ej:GetHeight() * base, panel:GetHeight()) + 2 * math.abs(y) * base
            end
            scale = math.min(1, sw / width, sh / height)
            -- The client can reject a protected resize during combat. Do not
            -- let clamping cover the journal while waiting for a safe refit.
            if not SetJournalScale(ej, base * scale) then return false end
        else
            SetJournalScale(ej)
            local ratio = ej:GetEffectiveScale() / UIParent:GetEffectiveScale()
            local left = (ej:GetLeft() or 0) * ratio
            local right = sw - (ej:GetRight() or 0) * ratio
            if (preferLeft and left or right) < w then preferLeft = left > right end
            scale = math.min(1, math.max(left, right) / w, sh / panel:GetHeight())
        end
        if scale <= 0 then return false end
        if math.abs(panel:GetScale() - scale) > 0.0001 then panel:SetScale(scale) end
        if preferLeft then
            panel:SetPoint("TOPRIGHT", ej, "TOPLEFT", -gap, 0)
        else
            panel:SetPoint("TOPLEFT", ej, "TOPRIGHT", gap, 0)
        end
        return true
    end

    local function SetDockVisible(fits)
        if fits then
            pendingFit = nil
            if not ejOverlay:IsShown() then ejOverlay:Show() end
        else
            pendingFit = true
            if ejOverlay:IsShown() then ejOverlay:Hide() end
        end
    end

    local function AnchorEJOverlay()
        if not ejOverlay then return end
        if ejOverlay._dragging then return end
        local ej = rawget(_G, "EncounterJournal")
        local docked = AP:GetSetting("ejDocked") ~= false
        if ejOverlay.dockBtn and ejOverlay.dockBtn.label then
            ejOverlay.dockBtn.label:SetText(docked and "Открепить" or "Прикрепить")
        end
        pendingFit = nil
        ClearRow()
        ejOverlay:ClearAllPoints()
        if docked and ej then
            SetDockVisible(DockJournal(ej, ejOverlay, AP:GetSetting("ejOverlaySide") == "LEFT"))
            return
        end
        SetJournalScale(ej)
        ejOverlay:SetScale(1)
        ejOverlay:Show()
        if not docked then
            local pos = AP:GetSetting("ejFramePos")
            if type(pos) == "table" and pos.point and pos.x and pos.y then
                ejOverlay:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x, pos.y)
                return
            end
        end
        ejOverlay:SetPoint("RIGHT", UIParent, "RIGHT", -24, 0)
    end

    local function DetachJournal(panel)
        local ratio = panel:GetEffectiveScale() / UIParent:GetEffectiveScale()
        local x, y = panel:GetLeft() * ratio, panel:GetTop() * ratio - UIParent:GetHeight()
        AP:SetSetting("ejFramePos", { point = "TOPLEFT", relPoint = "TOPLEFT", x = x, y = y })
        AP:SetSetting("ejDocked", false)
        AnchorEJOverlay()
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
        local function stopDrag(self)
            if not self._dragging then return end
            self._dragging = nil
            self:StopMovingOrSizing()
            return true
        end
        -- Closing the journal cancels the drag. A late mouse release
        -- must not detach or reopen the now hidden overlay.
        f:SetScript("OnHide", stopDrag)
        f:SetScript("OnDragStop", function(self)
            if stopDrag(self) then DetachJournal(self) end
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
                DetachJournal(f)
                return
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

        f.hdr = PS.MakeText(f, "H", 13.5, "GameFontNormal")
        f.hdr:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 38 or 14, -12)
        f.hdr:SetSize(156, 16)
        f.hdr:SetJustifyH("LEFT")
        if f.hdr.SetWordWrap then f.hdr:SetWordWrap(false) end

        f.sub = PS.MakeText(f, "R", 11.5)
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

        f.statsTxt = PS.MakeText(f.statsBox, "R", 11.5)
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

            r.right = PS.MakeText(r, "B", 11.5)
            r.right:SetPoint("RIGHT", r, "RIGHT", -6, 0)
            r.right:SetSize(60, 16)
            r.right:SetJustifyH("RIGHT")
            if r.right.SetWordWrap then r.right:SetWordWrap(false) end

            r.left = PS.MakeText(r, "R", 11.5)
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
                    GameTooltip:AddLine(string.format("Новых: |cff40ff40%d|r (+%s стат макс) | Ковка: |cffffd200%d|r (+%s стат ост.)",
                        z.newCount or 0, AP.GainText(z.newMaxStats, z.newHigh), z.forgeCount or 0, AP.GainText(z.forgeRemainStats, z.forgeHigh)), 1, 1, 1)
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
        local visible = ej and ej:IsShown()
        local overlay = AP:GetSetting("showEJOverlay") ~= false
        if watcher then
            watcher.elapsed = 0
            if visible and (overlay or AP:GetSetting("showEJBadges") ~= false) then watcher:Show()
            else watcher:Hide() end
        end
        if not visible or not overlay then
            ClearRow()
            pendingFit = nil
            if ejOverlay then ejOverlay:Hide() end
            if fittedScale then SetJournalScale(ej) end
            if visible then UpdateEJLootBadges() end
            return
        end
        local ov = EnsureEJOverlay()
        AnchorEJOverlay()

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
                    "Новых: |cff40ff40%d|r (сразу +%s, макс +%s стат)\nКовка 90%%: |cffffd200%d|r (Обычный:%d Эпический:%d Легендарный:%d, +%s стат)\nБез уровня (1 ур.): %d%s",
                    za.newCount or 0, AP.GainText(za.newImmediateStats, za.immediateHigh), AP.GainText(za.newMaxStats, za.newHigh),
                    za.forgeCount or 0, fb[0] or 0, fb[1] or 0, fb[2] or 0, AP.GainText(za.forgeRemainStats, za.forgeHigh),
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
                    table.insert(merged, { id = ni.id, sfx = ni.sfx, gain = ni.gainMax or 0, high = ni.high, diffMask = ni.diffMask, isNew = true })
                end
                for _, fi in ipairs(za.forgeItems or {}) do
                    table.insert(merged, { id = fi.id, sfx = fi.sfx, gain = fi.gainRem or 0, high = fi.high, tier = fi.tier, diffMask = fi.diffMask, isNew = false })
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
                            rightTxt = "|cffffd200+" .. AP.GainText(mi.gain, mi.high) .. "|r",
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

    local function RefitJournal()
        if pendingFit or (ejOverlay and ejOverlay:IsShown()) then
            AnchorEJOverlay()
        elseif fittedScale then
            SetJournalScale(rawget(_G, "EncounterJournal"))
        end
    end

    local function QueueRowRefit()
        if ejOverlay and (pendingFit or ejOverlay:IsShown()) and AP:GetSetting("ejDocked") ~= false then
            AfterOnce(0, RefitJournal, "ap_ej_layout")
        end
    end

    local function TryHookEJ()
        if hookInstalled then return end
        local ej = rawget(_G, "EncounterJournal")
        if not ej then return end
        hookInstalled = true

        if type(UpdateUIPanelPositions) == "function" and type(hooksecurefunc) == "function" then
            hooksecurefunc("UpdateUIPanelPositions", QueueRowRefit)
        end

        ej:HookScript("OnShow", function()
            QueueJournalRefresh(0.05)
        end)
        ej:HookScript("OnHide", function()
            ClearRow()
            pendingFit = nil
            if AP.Cancel then AP.Cancel("ap_ej_live") end
            watcher:Hide()
            if ejOverlay then ejOverlay:Hide() end
            if fittedScale then SetJournalScale(ej) end
        end)

        for _, fnName in ipairs({
            "EncounterJournal_DisplayInstance",
            "EncounterJournal_DisplayEncounter",
            "EncounterJournal_ListInstances",
            "EncounterJournal_LootUpdate",
        }) do
            if type(rawget(_G, fnName)) == "function" and type(hooksecurefunc) == "function" then
                pcall(hooksecurefunc, fnName, function()
                    QueueJournalRefresh(0.05)
                end)
            end
        end

        watcher = CreateFrame("Frame", nil, ej)
        watcher.elapsed = 0
        watcher:Hide()
        watcher:SetScript("OnEvent", function(_, _, unit)
            if unit == "player" then aurasChanged = true end
        end)
        watcher:SetScript("OnUpdate", function(self, elapsed)
            self.elapsed = self.elapsed + elapsed
            if self.elapsed < 0.35 then return end
            self.elapsed = 0
            if not self:IsShown() then return end
            if aurasChanged and journalRow and not ejOverlay._dragging then
                SetDockVisible(PlaceRow(ejOverlay))
            end
            if ejOverlay and (pendingFit or ejOverlay:IsShown()) and AP:GetCurrentEJContext().zoneId ~= ejOverlay._curZoneId then
                RefreshJournal()
            elseif AP:GetSetting("showEJBadges") ~= false then
                UpdateEJLootBadges()
            end
        end)
        QueueJournalRefresh(0.05)
    end

    AP:RegisterCallback("ATTUNE_UPDATED", function() QueueJournalRefresh(0.12) end)
    AP:RegisterCallback("SETTINGS_UPDATED", function(_, k)
        if k == "showEJOverlay" or k == "ejOverlaySide" or k == "ejDocked" or k == "showEJBadges" or k == "scope" or k == "excludeHeavyQuests" or k == "excludeGreen" or k == "talorianMode" then
            AP:RefreshEJOverlay()
        end
    end)
    AP:RegisterCallback("TALORIAN_BRIDGE_UPDATED", function() QueueJournalRefresh(0.08) end)

    local ejEv = CreateFrame("Frame")
    ejEv:RegisterEvent("PLAYER_LOGIN")
    ejEv:RegisterEvent("ADDON_LOADED")
    ejEv:RegisterEvent("DISPLAY_SIZE_CHANGED")
    ejEv:RegisterEvent("UI_SCALE_CHANGED")
    ejEv:RegisterEvent("PLAYER_REGEN_DISABLED")
    ejEv:RegisterEvent("PLAYER_REGEN_ENABLED")
    ejEv:SetScript("OnEvent", function(_, event, a1)
        if event == "PLAYER_LOGIN" or (event == "ADDON_LOADED" and a1 == "Blizzard_EncounterJournal") then
            TryHookEJ()
        elseif event == "PLAYER_REGEN_DISABLED" then
            -- Damage meters can appear as combat starts.
            QueueRowRefit()
        elseif event ~= "ADDON_LOADED" and (pendingFit or fittedScale or (ejOverlay and ejOverlay:IsShown())) then
            AfterOnce(0, RefitJournal, "ap_ej_layout")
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
                sigParts[#sigParts + 1] = tostring(it.itemId or 0) .. ":" .. tostring(it.sfx or 0) .. ":" .. tostring(it.instanceTier or it.lotTier or 0)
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
                AP.Chat(string.format("|cff38bdf8[AttuneParser Обмен]|r Полезно к поглощению (|cff40ff40+%d стат|r): %s%s", totalGain, table.concat(parts, "; "), tail))
            end
        end
    end)
end
