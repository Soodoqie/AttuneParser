-- AttuneParser_UI.lua - Самодостаточный интерфейс AttuneParser в стиле WoW Prime,
-- кнопка миникарты, интеграция с PrimeHub и окно настроек.
local AP = rawget(_G, "AttuneParser")
if not AP or not AP.ModuleLoaded then return end

local PS = AP.Skin
local BD_SOLID_1 = PS.BD_SOLID_1
local BD_FILL = PS.BD_FILL
local RaiseFrameFront = AP.RaiseFrameFront or function(fr)
    if fr and type(fr.Raise) == "function" then pcall(fr.Raise, fr) end
end

local function CreateTabTopBar(box, h)
    local topBar = CreateFrame("Frame", nil, box)
    topBar:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
    topBar:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, 0)
    topBar:SetHeight(h or 32)
    topBar:SetBackdrop(BD_FILL)
    topBar:SetBackdropColor(0.032, 0.036, 0.048, 0.42)
    local tbLine = topBar:CreateTexture(nil, "BORDER")
    tbLine:SetHeight(1)
    tbLine:SetPoint("BOTTOMLEFT", 6, 0)
    tbLine:SetPoint("BOTTOMRIGHT", -6, 0)
    tbLine:SetTexture(PS.WHITE or "Interface\\Buttons\\WHITE8X8")
    tbLine:SetVertexColor(0.62, 0.52, 0.28, 0.16)
    return topBar
end

---------------------------------------------------------------------------
-- 2. Общие помощники данных и качества
---------------------------------------------------------------------------
local UI_ROOT = {}
AP._ui = UI_ROOT

local function KeepAttuneMinimapInPrimeHub()
    local db = rawget(_G, "PrimeHubDB")
    if type(db) == "table" then
        db.keep = db.keep or {}
        db.keep["AttuneParserMinimapButton"] = true
        local ph = rawget(_G, "PrimeHub")
        if ph and ph.Shelf and type(ph.Shelf.Rescan) == "function" then pcall(ph.Shelf.Rescan) end
    end
end

local QUAL_HEX = AP.QUAL_HEX or {
    [0] = "|cff9d9d9d",
    [1] = "|cffffffff",
    [2] = "|cff1eff00",
    [3] = "|cff0070dd",
    [4] = "|cffa335ee",
    [5] = "|cffff8000",
}

local ERA_LABELS = {
    All = "Все",
    WotLK = "WotLK",
    TBC = "TBC",
    MoP = "MoP", Cata = "Cata", WoD = "WoD",
    Classic = "Classic",
}
local ERA_EXP = AP.Rules.EraID

local STAT_NAMES = {
    [3] = "Ловкость", [4] = "Сила", [5] = "Интеллект", [6] = "Дух", [7] = "Выносливость",
    [12] = "Защита", [13] = "Уклонение", [14] = "Парирование", [15] = "Блок щитом",
    [31] = "Меткость", [32] = "Крит. удар", [35] = "Устойчивость", [36] = "Скорость",
    [37] = "Мастерство", [38] = "Сила атаки", [43] = "Восстановление маны", [44] = "Пробивание брони", [45] = "Сила заклинаний",
    [46] = "Восполнение здоровья", [47] = "Проник. заклинаний", [48] = "Показатель блока",
}

local function FormatLocation(w)
    if w == "petloot" then return "|cffff80ffСборщик|r" end
    if w == "itembank" then return "|cff60a5faБанк вещей|r" end
    if w == "guild" then return "|cff40ff80Гильдбанк|r" end
    if w == "bank" then return "|cff38bdf8Банк|r" end
    if w == "equip" then return "|cffffd200Надетые|r" end
    return "|cffffffffСумка|r"
end

local function ShortItemLink(itemId, name, quality, sfx)
    local qCol = QUAL_HEX[quality or 2] or "|cffffffff"
    if not itemId then return qCol .. tostring(name or "?") .. "|r" end
    return qCol .. tostring(name or ("Предмет #" .. itemId)) .. "|r"
end

---------------------------------------------------------------------------
-- 3. Главное окно AttuneParser (4 вкладки: Топ инстов, Обзор и Дары, Сумки и Ковка, Настройки)
---------------------------------------------------------------------------
local mainFrame

local function RefreshHeaderAndFooter()
    if not mainFrame or not mainFrame:IsShown() then return end
    local bi = AP.Data and AP.Data.BuildInfo or {}
    local gift = AP:GetActiveDailyGift(false)
    local ms = AP:GetMilestonesSummary()
    local talLoaded, talTtpOn, talActive, talOff = false, true, AP:IsTalorianBridgeActive(), (AP:GetSetting("talorianMode") == "off")
    if type(AP.GetTalorianStatus) == "function" then
        talLoaded, talTtpOn, talActive, talOff = AP:GetTalorianStatus()
    else
        talLoaded = (AP._talorianBridge ~= nil) or (type(rawget(_G, "TalorianTP")) == "table")
        talTtpOn = not (type(_G.TalorianTP_DB) == "table" and _G.TalorianTP_DB.enabled == false)
    end
    local talStr = talActive and "|cff4ade80Талориан: подключен|r"
        or (talOff and "|cff64748bТалориан: Выкл|r"
        or ((talLoaded and not talTtpOn) and "|cfffbbf24Талориан: Выкл (/ttp)|r" or "|cff64748bАвтономный режим|r"))

    local gStr = gift.active and ("|cffa855f7" .. (gift.name or "Дар") .. "|r |cff94a3b8(до смены дня " .. (gift.remText or "?") .. ")|r") or "|cff64748bБез дара дня|r"
    mainFrame.subText:SetText(string.format("%s  |cff475569-|r  %s  |cff475569-|r  |cff64748b%d предм.|r", gStr, talStr, tonumber(bi.items) or 0))

    local showHeaderLinks = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkHeaderLinks")
    if showHeaderLinks then
        if (ms.batchCount or 0) > 0 then
            mainFrame.claimBtn:SetWidth(104)
            mainFrame.claimBtn.label:SetText("Вехи (+" .. ms.batchCount .. ")")
            PS.PaintBtn(mainFrame.claimBtn, "green")
        else
            mainFrame.claimBtn:SetWidth(80)
            mainFrame.claimBtn.label:SetText("Вехи")
            PS.PaintBtn(mainFrame.claimBtn, "dark")
        end
        mainFrame.claimBtn:Show()
        mainFrame.ejBtn:Show()
        mainFrame.atlasBtn:Show()
        if talActive or talLoaded then
            mainFrame.talBtn:Show()
        else
            mainFrame.talBtn:Hide()
        end
        if rawget(_G, "AttuneAtlas_Toggle") then
            PS.PaintBtn(mainFrame.atlasBtn, "dark")
        else
            PS.PaintBtn(mainFrame.atlasBtn, "gray")
        end
    else
        mainFrame.claimBtn:Hide()
        mainFrame.ejBtn:Hide()
        mainFrame.atlasBtn:Hide()
        mainFrame.talBtn:Hide()
    end

    if mainFrame.RelayoutTabs then
        mainFrame.RelayoutTabs()
    end

    for key, btn in pairs(mainFrame.tabBtns) do
        PS.PaintBtn(btn, (mainFrame.activeTab == key) and "gold" or "dark")
    end
end

local function CreateLocationDropdown(parentBox, anchorBtn, onSelectFn)
    local pop = CreateFrame("Frame", nil, parentBox)
    pop:SetSize(256, 236)
    pop:SetPoint("TOPLEFT", anchorBtn, "BOTTOMLEFT", 0, -2)
    pop:SetFrameStrata("DIALOG")
    pop:EnableMouse(true)
    pop:Hide()
    PS.StyleBox(pop, 0.96, true)

    local rows = {}
    local entries = {}
    local VIS = 10
    local RH = 22
    local sf
    sf = PS.AttachScroll(pop, VIS * RH, RH, VIS, function(offArg)
        local off = offArg or (sf and sf.offset) or 0
        for i = 1, VIS do
            local r = rows[i]
            local ent = entries[off + i]
            if ent then
                r._ent = ent
                r.txt:SetText(ent.label)
                r:Show()
            else
                r._ent = nil
                r:Hide()
            end
        end
    end)
    sf:SetPoint("TOPLEFT", pop, "TOPLEFT", 4, -6)
    sf:SetPoint("BOTTOMRIGHT", pop, "BOTTOMRIGHT", -4, 6)

    for i = 1, VIS do
        local r = CreateFrame("Button", nil, sf)
        r:SetHeight(RH - 1)
        r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * RH)
        r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", -16, -(i - 1) * RH)
        PS.StyleScrollRow(r, (i % 2) == 1)

        r.txt = PS.MakeText(r, "R", 11.5)
        r.txt:SetPoint("LEFT", r, "LEFT", 6, 0)
        r.txt:SetPoint("RIGHT", r, "RIGHT", -6, 0)
        r.txt:SetHeight(16)
        r.txt:SetJustifyH("LEFT")
        if r.txt.SetWordWrap then r.txt:SetWordWrap(false) end

        r:SetScript("OnClick", function(self)
            local ent = self._ent
            pop:Hide()
            if ent and onSelectFn then onSelectFn(ent) end
        end)
        rows[i] = r
    end

    function pop:OpenEntries(newEntries)
        entries = newEntries or {}
        sf:SetTotal(#entries, false)
        pop:Show()
    end

    return pop
end

-- Вкладка 1: Топ инстов / Без ур. (1-lvl)
local function FormatShortStat(v)
    v = math.floor(tonumber(v) or 0)
    if v >= 100000 then
        return tostring(math.floor(v / 1000 + 0.5)) .. "к"
    elseif v >= 1000 then
        local s = string.format("%.1f", v / 1000):gsub("%.0$", "")
        return s .. "к"
    end
    return tostring(v)
end

local DIFF_NAMES_4 = { [1] = "10 об", [2] = "25 об", [3] = "10 гер", [4] = "25 гер" }
local DIFF_NAMES_2R = { [1] = "10 об", [2] = "25 об" }
local DIFF_NAMES_2D = { [1] = "Об", [2] = "Гер" }

local function IsHeroicDiff(d, maxD, isRaid)
    return (d >= 3) or (maxD == 2 and not isRaid and d == 2)
end

local function FormatTopDiffLabel(diffF, kindF)
    if not diffF or diffF <= 0 then return "Все" end
    if kindF == "Dungeon" then
        return DIFF_NAMES_2D[diffF] or DIFF_NAMES_4[diffF] or "Все"
    end
    return DIFF_NAMES_4[diffF] or "Все"
end

local function FormatZoneSubline(z, diffF)
    local kindTxt = z.isRaid and "|cffff8000Рейд|r" or "|cff38bdf8Данж|r"
    local eraTxt = AP.Rules.Eras[z.exp] or ""
    local prefix = (eraTxt ~= "") and (kindTxt .. " |cff64748b- " .. eraTxt .. "|r") or kindTxt
    if diffF and diffF > 0 then
        local maxD = z.maxDiffs or 4
        local dLbl = (maxD == 4 and DIFF_NAMES_4[diffF]) or (z.isRaid and DIFF_NAMES_2R[diffF]) or DIFF_NAMES_2D[diffF] or DIFF_NAMES_4[diffF] or "?"
        local col = IsHeroicDiff(diffF, maxD, z.isRaid) and "|cfffbbf24" or "|cff7dd3fc"
        return prefix .. " |cff475569-|r " .. col .. dLbl .. "|r"
    end
    if z.isSingleDiff or not z.byDiff then
        return prefix
    end
    local maxD = z.maxDiffs or 4
    local parts = {}
    for d = 1, maxD do
        local bd = z.byDiff[d]
        local rem = bd and ((bd.newCount or 0) + (bd.forgeCount or 0)) or 0
        if rem > 0 then
            local lbl = (maxD == 4 and DIFF_NAMES_4[d]) or (z.isRaid and DIFF_NAMES_2R[d]) or DIFF_NAMES_2D[d] or tostring(d)
            local col = IsHeroicDiff(d, maxD, z.isRaid) and "|cfffbbf24" or "|cff7dd3fc"
            table.insert(parts, col .. lbl .. "|r |cffcbd5e1" .. rem .. "|r")
        end
    end
    if #parts == 0 then return prefix end
    return prefix .. "  " .. table.concat(parts, "  ")
end

local function UpdateRowProgressBar(r, done, total)
    done = tonumber(done) or 0
    total = tonumber(total) or 0
    if total <= 0 then
        r.progBg:Hide()
        return
    end
    r.progBg:Show()
    local pct = AP.Rules.Progress(done, total)
    if pct <= 0 then
        r.progFill:Hide()
    else
        r.progFill:Show()
        r.progFill:SetWidth(math.max(2, math.floor(170 * pct / 100 + 0.5)))
        if pct >= 75 then
            r.progFill:SetVertexColor(0.20, 0.78, 0.35, 0.85)
        elseif pct >= 35 then
            r.progFill:SetVertexColor(0.16, 0.66, 0.88, 0.85)
        else
            r.progFill:SetVertexColor(0.86, 0.58, 0.16, 0.85)
        end
    end
    r.progTxt:SetText(string.format("%d%% (%d/%d)", pct, done, total))
end

local function CreateTopRow(sf, i)
    local r = CreateFrame("Button", nil, sf)
    r:SetHeight(35)
    r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * 38)
    r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", -16, -(i - 1) * 38)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    PS.StyleScrollRow(r, (i % 2) == 1)

    r.idxTxt = PS.MakeText(r, "R", 11)
    r.idxTxt:SetPoint("LEFT", r, "LEFT", 6, 0)
    r.idxTxt:SetSize(24, 16)
    r.idxTxt:SetJustifyH("LEFT")
    if r.idxTxt.SetWordWrap then r.idxTxt:SetWordWrap(false) end

    r.icBox = CreateFrame("Frame", nil, r)
    r.icBox:SetSize(28, 28)
    r.icBox:SetPoint("LEFT", r.idxTxt, "RIGHT", 4, 0)
    r.icBox:SetBackdrop(BD_SOLID_1)
    r.icBox:SetBackdropColor(0.02, 0.025, 0.035, 0.85)
    r.icBox:SetBackdropBorderColor(0.45, 0.48, 0.56, 0.24)
    r.ic = r.icBox:CreateTexture(nil, "ARTWORK")
    r.ic:SetPoint("TOPLEFT", 2, -2)
    r.ic:SetPoint("BOTTOMRIGHT", -2, 2)
    r.ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)

    r.nameTxt = PS.MakeText(r, "B", 12.5)
    r.nameTxt:SetPoint("TOPLEFT", r.icBox, "TOPRIGHT", 8, -1)
    r.nameTxt:SetSize(296, 15)
    r.nameTxt:SetJustifyH("LEFT")
    if r.nameTxt.SetWordWrap then r.nameTxt:SetWordWrap(false) end

    r.subTxt = PS.MakeText(r, "R", 11)
    r.subTxt:SetPoint("BOTTOMLEFT", r.icBox, "BOTTOMRIGHT", 8, 0)
    r.subTxt:SetSize(296, 13)
    r.subTxt:SetJustifyH("LEFT")
    if r.subTxt.SetWordWrap then r.subTxt:SetWordWrap(false) end

    r.cntTxt = PS.MakeText(r, "R", 11.5)
    r.cntTxt:SetPoint("TOPLEFT", r.nameTxt, "TOPRIGHT", 8, 0)
    r.cntTxt:SetSize(174, 14)
    r.cntTxt:SetJustifyH("LEFT")
    if r.cntTxt.SetWordWrap then r.cntTxt:SetWordWrap(false) end

    r.progBg = CreateFrame("Frame", nil, r)
    r.progBg:SetPoint("TOPLEFT", r.cntTxt, "BOTTOMLEFT", 0, -3)
    r.progBg:SetSize(172, 11)
    r.progBg:SetBackdrop(BD_SOLID_1)
    r.progBg:SetBackdropColor(0.02, 0.025, 0.035, 0.86)
    r.progBg:SetBackdropBorderColor(0.32, 0.35, 0.44, 0.22)

    r.progFill = r.progBg:CreateTexture(nil, "ARTWORK")
    r.progFill:SetPoint("TOPLEFT", r.progBg, "TOPLEFT", 1, -1)
    r.progFill:SetPoint("BOTTOMLEFT", r.progBg, "BOTTOMLEFT", 1, 1)
    r.progFill:SetTexture("Interface\\TargetingFrame\\UI-StatusBar")
    r.progFill:SetWidth(1)

    r.progTxt = PS.MakeText(r.progBg, "B", 11)
    r.progTxt:SetAllPoints(r.progBg)
    r.progTxt:SetJustifyH("CENTER")
    r.progTxt:SetJustifyV("MIDDLE")

    r.tpBtn = PS.MakeBtn(r, 34, 22, "ТП", "green")
    r.tpBtn:SetPoint("RIGHT", r, "RIGHT", -5, 0)

    r.ejBtn = PS.MakeBtn(r, 50, 22, "Вещи", "dark")
    r.ejBtn:SetPoint("RIGHT", r.tpBtn, "LEFT", -4, 0)

    r.statTxt = PS.MakeText(r, "B", 12)
    r.statTxt:SetPoint("RIGHT", r.ejBtn, "LEFT", -8, 0)
    r.statTxt:SetSize(76, 30)
    r.statTxt:SetJustifyH("RIGHT")
    -- The 3.3.5 client clips even explicit line breaks when wrapping is disabled.
    if r.statTxt.SetWordWrap then r.statTxt:SetWordWrap(true) end

    return r
end

local function FindZoneMatchingItems(zone, qNorm)
    if not qNorm or qNorm == "" then return nil end
    local count, firstId, firstName = 0, nil, nil
    for _, member in ipairs(zone.run and zone.run.members or zone.members or {}) do
        local eid = member.id
        local rec = AP.ParseItemRecord(eid)
        local nm = rec.name
        local label = AP.ZoneItemName(member, nm)
        if AP.Norm(label or ""):find(qNorm, 1, true) or AP.Norm(nm or ""):find(qNorm, 1, true) then
            count = count + 1
            if not firstId or eid < firstId then firstId, firstName = eid, label end
        end
    end
    if count > 0 then
        return { count = count, firstId = firstId, firstName = firstName }
    end
    return nil
end

local function TopGainText(n, high)
    if high and high ~= n then return tostring(n) .. " -\n" .. tostring(high) end
    return tostring(n or 0)
end

local function RenderTopRow(r, rankIdx, d, topMode, diffF, talActive)
    if not d then
        r._rowData = nil
        r:Hide()
        return
    end
    r._rowData = d
    r:Show()
    r.idxTxt:SetText(string.format("|cffb0a080#%d|r", rankIdx))
    if d.kind == "zone" then
        local z = d.zone
        if r.ic then
            local icPath = (type(AP.GetZoneIcon) == "function") and AP:GetZoneIcon(z.zoneId, z.isRaid, true) or "Interface\\Icons\\INV_Misc_Map_01"
            r.ic:SetTexture(icPath)
        end
        if z.isLocked then
            r.icBox:SetBackdropBorderColor(0.85, 0.30, 0.30, 0.42)
        elseif z.isRaid then
            r.icBox:SetBackdropBorderColor(0.90, 0.52, 0.20, 0.30)
        else
            r.icBox:SetBackdropBorderColor(0.28, 0.68, 0.90, 0.30)
        end

        local nameCol = z.isRaid and "|cffff9030" or "|cff60c8fa"
        local cdTag = z.isLocked and " |cffff5050[КД]|r" or ""
        local ownTag = (d.ownedCount and d.ownedCount > 0) and (" |cff4ade80[Есть " .. d.ownedCount .. "]|r") or ""
        r.nameTxt:SetText(nameCol .. (z.zoneName or "?") .. "|r" .. cdTag .. ownTag)
        local matchSuffix = (d.matchCount and d.matchCount > 0)
            and string.format(" |cff475569-|r |cff38bdf8Совп: %d (%s)|r", d.matchCount, tostring(d.matchItemName or "?"))
            or ""
        r.subTxt:SetText(FormatZoneSubline(z, diffF) .. matchSuffix)

        if z.run then
            r.subTxt:SetText(AP.Run.Mode(z) .. "  |  Источников: " .. z.run.sources .. matchSuffix)
            r.cntTxt:SetText("|cffe2e8f0Вещей: " .. AP.Run.Drops(z.run) .. "|r")
            r.statTxt:SetText("|cff4ade80" .. AP.Run.Gain(z.run, true) .. "|r")
        elseif topMode == "forge" then
            local fb = z.forgeByTier or {}
            local tParts = {}
            if (fb[0] or 0) > 0 then table.insert(tParts, "|cffffffffОб " .. fb[0] .. "|r") end
            if (fb[1] or 0) > 0 then table.insert(tParts, "|cffa335eeЭп " .. fb[1] .. "|r") end
            if (fb[2] or 0) > 0 then table.insert(tParts, "|cffff8000Лг " .. fb[2] .. "|r") end
            local tStr = (#tParts > 0) and ("  " .. table.concat(tParts, " ")) or ""
            r.cntTxt:SetText(string.format("|cfffbbf24Ковка %d|r%s", z.forgeCount or 0, tStr))
            r.statTxt:SetText("|cfffbbf24+" .. TopGainText(z.forgeRemainStats, z.forgeHigh) .. "|r")
        elseif topMode == "wednesday" then
            local fb = z.forgeByTier or {}
            local tParts = {}
            if (fb[0] or 0) > 0 then table.insert(tParts, "|cffffffffОб " .. fb[0] .. "|r") end
            if (fb[1] or 0) > 0 then table.insert(tParts, "|cffa335eeЭп " .. fb[1] .. "|r") end
            if (fb[2] or 0) > 0 then table.insert(tParts, "|cffff8000Лг " .. fb[2] .. "|r") end
            local tStr = (#tParts > 0) and (" " .. table.concat(tParts, " ")) or ""
            r.cntTxt:SetText(string.format("|cff4ade80Нов. %d|r  |cfffbbf24Ков. %d|r%s",
                z.newCount or 0, z.forgeCount or 0, tStr))
            r.statTxt:SetText("|cfffbbf24+" .. TopGainText(z.totalRemainStats, z.totalHigh) .. "|r")
        else
            local nrNote = ((z.noReqCount or 0) > 0) and ("  |cff94a3b81у:" .. z.noReqCount .. "|r") or ""
            r.cntTxt:SetText(string.format("|cff4ade80Нов. %d|r  |cfffbbf24Ков. %d|r%s",
                z.newCount or 0, z.forgeCount or 0, nrNote))
            r.statTxt:SetText("|cff4ade80+" .. TopGainText(z.newMaxStats, z.newHigh) .. "|r")
        end
        UpdateRowProgressBar(r, z.completedCount, z.totalPool)

        r.ejBtn:Show()
        if talActive and AP:HasTalorianDestination(z.zoneId) then
            r.tpBtn:Show()
            r.ejBtn:ClearAllPoints()
            r.ejBtn:SetPoint("RIGHT", r.tpBtn, "LEFT", -4, 0)
        else
            r.tpBtn:Hide()
            r.ejBtn:ClearAllPoints()
            r.ejBtn:SetPoint("RIGHT", r, "RIGHT", -5, 0)
        end
        r.statTxt:ClearAllPoints()
        r.statTxt:SetPoint("RIGHT", r.ejBtn, "LEFT", -8, 0)
    elseif d.kind == "noreq" then
        local it = d.item
        local tz = it.resolvedZone or it.primaryZone
        if r.ic then
            local iTex = (type(GetItemIcon) == "function" and it.itemId and GetItemIcon(it.itemId)) or select(10, GetItemInfo(it.link or it.itemId))
            r.ic:SetTexture(iTex or "Interface\\Icons\\INV_Misc_QuestionMark")
        end
        r.icBox:SetBackdropBorderColor(0.32, 0.75, 0.45, 0.45)
        local stateTag = it.isNew and "|cff40ff40[Нов]|r " or ("|cffffd200[" .. (it.curPct or 0) .. "%]|r ")
        local dTag = (it.isInstanceZone and AP.GetItemDiffTag and tz) and AP:GetItemDiffTag(it.itemId, tz, it.diffMask, false) or ""
        local dStr = (dTag ~= "") and ("|cff94a3b8[" .. dTag .. "]|r ") or ""
        r.nameTxt:SetText(stateTag .. dStr .. ShortItemLink(it.itemId, it.name, it.quality))
        r.subTxt:SetText(string.format("|cff94a3b8%s|r | ilvl %d | ур. %d",
            tostring(it.zoneName or "Мир / Квест"), it.ilvl or 0, it.reqLvl or 0))
        r.cntTxt:SetText(it.isNew and "|cff40ff40Не поглощен|r" or string.format("|cffffd200Поглощено %d%% -> 90%%|r", it.curPct or 0))
        UpdateRowProgressBar(r, it.curPct or 0, 90)
        r.statTxt:SetText("|cff40ff40+" .. FormatShortStat(it.totalRemainStats or 0) .. "|r")
        r.tpBtn:Hide()
        if it.isInstanceZone and tz and tz > 0 then
            r.ejBtn:Show()
            r.ejBtn:ClearAllPoints()
            r.ejBtn:SetPoint("RIGHT", r, "RIGHT", -5, 0)
            r.statTxt:ClearAllPoints()
            r.statTxt:SetPoint("RIGHT", r.ejBtn, "LEFT", -8, 0)
        else
            r.ejBtn:Hide()
            r.statTxt:ClearAllPoints()
            r.statTxt:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        end
    end
end

local TOP_KIND_LABELS = { All = "Все", Raid = "Рейды", Dungeon = "Данжи", World = "Мир/Кв" }

local TopTab = {}

function TopTab.OpenRowItems(rowData)
    if type(AP.OpenInstanceItems) ~= "function" then return end
    local diffF = tonumber(AP:GetSetting("diffFilter")) or 0
    if rowData.kind == "zone" then
        AP:OpenInstanceItems(rowData.zone.zoneId or rowData.zone.zoneName, {
            diffId = rowData.zone.run and rowData.zone.run.mode or (diffF > 0) and diffF or nil,
            query = rowData.matchedByItem and rowData.searchRaw or nil,
            itemId = rowData.matchItemId,
            scope = rowData.zone.scope, runLoot = rowData.zone.run ~= nil,
            status = rowData.matchedByItem and "all" or rowData.status,
        })
    elseif rowData.kind == "noreq" and rowData.item and rowData.item.isInstanceZone then
        local tz = rowData.item.resolvedZone or rowData.item.primaryZone
        if tz and tz > 0 then
            AP:OpenInstanceItems(tz, rowData.item.zoneName, {
                itemId = rowData.item.itemId,
                itemName = rowData.item.name,
                status = "all",
            })
        end
    end
end

function TopTab.ShowRowTooltip(self)
    local d = self._rowData
    if not d then return end
    PS.AnchorSideTooltip(GameTooltip, self, mainFrame)
    if d.kind == "zone" then
        local z = d.zone
        local zCol = z.isRaid and "|cffff8000" or "|cff38bdf8"
        local eraTxt = AP.Rules.Eras[z.exp] or ""
        local pct = (z.totalPool and z.totalPool > 0) and AP.Rules.Progress(z.completedCount, z.totalPool) or 0
        GameTooltip:SetText(zCol .. (z.zoneName or "?") .. "|r")
        local metaLeft = (z.isRaid and "Рейд" or "Подземелье")
            .. (eraTxt ~= "" and (" - " .. eraTxt) or "")
            .. string.format("  |cffe2e8f0%d%%|r |cff94a3b8(%d/%d)|r", pct, z.completedCount or 0, z.totalPool or 0)
        local cdRight = z.isLocked and "|cfff87171Есть КД|r" or "|cff4ade80Свободно (без КД)|r"
        GameTooltip:AddDoubleLine(metaLeft, cdRight, 0.78, 0.83, 0.90, 1, 1, 1)
        if z.run then
            AP.Run.Tooltip(GameTooltip, z)
            GameTooltip:Show()
            return
        end
        local meta = AP.Data.Zones[z.zoneId]
        if meta and meta.mapId and AP.GetAttuneInstanceXP then
            local base = AP:GetAttuneInstanceXP(1, meta.mapId)
            if base.mobMult then
                GameTooltip:AddLine("Базовый опыт поглощения за убийства на карте x" .. AP.FormatMult(base.mobMult), 0.4, 1, 0.6)
            end
            if meta.gate then GameTooltip:AddLine("Вход через NPC " .. meta.gate .. " (80 ур., 64 бита)", 1, 0.8, 0.3) end
        end

        GameTooltip:AddLine(" ")
        GameTooltip:AddDoubleLine("Новых вещей", string.format("|cff4ade80%d|r  |cff94a3b8(сразу +%s, до Титана +%s стат)|r",
            z.newCount or 0, AP.GainText(z.newImmediateStats, z.immediateHigh), AP.GainText(z.newMaxStats, z.newHigh)), 0.78, 0.82, 0.88, 1, 1, 1)
        GameTooltip:AddDoubleLine("До Титана 90%", string.format("|cfffbbf24%d ковка|r  |cff94a3b8(ост. +%s стат)|r",
            z.forgeCount or 0, AP.GainText(z.forgeRemainStats, z.forgeHigh)), 0.78, 0.82, 0.88, 1, 1, 1)
        local rand = (z.randomSuffixNew or 0) + (z.randomSuffixForge or 0)
        if rand > 0 then
            GameTooltip:AddLine("Включено вещей с меткой - " .. rand .. ". Диапазон учитывает одну метку на вещь. Сортировка по нижней границе.", 0.78, 0.82, 0.88)
        end

        GameTooltip:AddLine("Броня и прямое здоровье считаются отдельно. Все остальные статы имеют равный вес.", 0.78, 0.82, 0.88, true)
        if (z.unlistedCount or 0) > 0 then GameTooltip:AddLine("Нет подтверждения в каталоге добычи для " .. z.unlistedCount .. " вещей.", 1, 0.75, 0.2) end
        if (z.legacyCount or 0) > 0 or (rand > 0 and z.zoneId == 6125) then GameTooltip:AddLine("Для старых меток Могу'шана бонус может отличаться. Расчёт по текущим шаблонам.", 1, 0.75, 0.2, true) end
        if (z.unknownStatsCount or 0) > 0 then GameTooltip:AddLine("Неполные данные по вещам: " .. z.unknownStatsCount, 1, 0.75, 0.2) end
        if (z.armorGain or 0) > 0 then GameTooltip:AddDoubleLine("Броня до Титана", "+" .. z.armorGain) end
        if (z.healthGain or 0) > 0 then GameTooltip:AddDoubleLine("Здоровье до Титана", "+" .. z.healthGain) end
        local fb = z.forgeByTier or {}
        if (fb[0] or 0) + (fb[1] or 0) + (fb[2] or 0) > 0 then
            local fParts = {}
            if (fb[0] or 0) > 0 then table.insert(fParts, "|cffffffffОбыч. " .. fb[0] .. "|r") end
            if (fb[1] or 0) > 0 then table.insert(fParts, "|cffc084fcЭпик " .. fb[1] .. "|r") end
            if (fb[2] or 0) > 0 then table.insert(fParts, "|cfffbbf24Лег. " .. fb[2] .. "|r") end
            GameTooltip:AddDoubleLine("Тиры ковки", table.concat(fParts, ", "), 0.65, 0.70, 0.78, 1, 1, 1)
        end

        if z.byDiff and type(z.byDiff) == "table" and not z.isSingleDiff then
            local maxD = z.maxDiffs or 4
            local hasDiff = false
            for dId = 1, maxD do
                local df = z.byDiff[dId]
                if df and ((df.newCount or 0) + (df.forgeCount or 0) > 0) then
                    if not hasDiff then
                        GameTooltip:AddLine(" ")
                        GameTooltip:AddLine("|cff94a3b8Сложности (|cff7dd3fcоб|r |cff94a3b8/|r |cfffbbf24гер|r|cff94a3b8):|r", 1, 1, 1)
                        hasDiff = true
                    end
                    local dLbl = (maxD == 4 and DIFF_NAMES_4[dId]) or (z.isRaid and DIFF_NAMES_2R[dId]) or (dId == 2 and "Героич." or "Обыч.")
                    local dCol = IsHeroicDiff(dId, maxD, z.isRaid) and "|cfffbbf24" or "|cff7dd3fc"
                    local statS = "+" .. AP.GainText(df.remainStats, df.remainHigh)
                    local rightS = string.format("|cff4ade80%d нов.|r  |cfffbbf24%d ков.|r  |cff38bdf8%s|r",
                        df.newCount or 0, df.forgeCount or 0, statS)
                    GameTooltip:AddDoubleLine("  " .. dCol .. dLbl .. "|r", rightS, 1, 1, 1, 1, 1, 1)
                end
            end
        end
        if d.ownedCount and d.ownedCount > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("|cff4ade80Уже есть у вас (сумки, банк или сборщик): " .. d.ownedCount .. " шт.|r", 1, 1, 1)
            for oi = 1, math.min(4, #d.ownedList) do
                local oit = d.ownedList[oi]
                GameTooltip:AddDoubleLine("  [" .. FormatLocation(oit.where) .. "] " .. ShortItemLink(oit.itemId, oit.name, oit.quality),
                    "|cff38bdf8+" .. (oit.gainNowStats or 0) .. " стат|r", 1, 1, 1, 1, 1, 1)
            end
        end
        if d.matchCount and d.matchCount > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine(string.format("|cff38bdf8Найдено по запросу: %d|r (напр. %s)",
                d.matchCount, tostring(d.matchItemName or "?")), 1, 1, 1)
        end
        GameTooltip:AddLine(" ")
        local hint = "|cff64748bЛКМ / Вещи: список вещей"
        if AP:IsTalorianBridgeActive() and AP:HasTalorianDestination(z.zoneId) then
            hint = hint .. "  |  ПКМ / ТП: в Талориан"
        end
        GameTooltip:AddLine(hint .. "|r", 1, 1, 1)
    elseif d.kind == "noreq" then
        local it = d.item
        local tz = it.resolvedZone or it.primaryZone
        local isInst = it.isInstanceZone == true
        AP:BuildItemTooltip(GameTooltip, it.itemId, {
            sfx = it.sfx, link = it.link, name = it.name, quality = it.quality,
            zoneId = tz, diffMask = it.diffMask, maxSources = 6,
            hint = isInst
                and "|cff94a3b8Shift+ЛКМ: ссылка в чат | Ctrl+ЛКМ: примерить | ЛКМ: Вещи инста|r"
                or "|cff94a3b8Shift+ЛКМ: ссылка в чат | Ctrl+ЛКМ: примерить|r",
        })
    end
    GameTooltip:Show()
end

function TopTab.WireRow(r)
    r.tpBtn:SetScript("OnClick", function(btn)
        local d = btn:GetParent()._rowData
        if d and d.kind == "zone" and AP:SelectZoneInTalorian(d.zone.zoneId, d.zone.zoneName) then
            AP:OpenTalorianUI()
        end
    end)
    if r.ejBtn and r.ejBtn.RegisterForClicks then
        r.ejBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    end
    r.ejBtn:SetScript("OnClick", function(btn, mouseBtn)
        local d = btn:GetParent()._rowData
        if not d then return end
        if mouseBtn == "RightButton" and type(AP.OpenEncounterJournal) == "function" then
            if d.kind == "zone" then
                AP:OpenEncounterJournal(d.zone.zoneId or d.zone.zoneName)
            elseif d.kind == "noreq" and d.item and d.item.isInstanceZone then
                local tz = d.item.resolvedZone or d.item.primaryZone
                if tz and tz > 0 then AP:OpenEncounterJournal(tz, d.item.itemId, d.item.diffMask) end
            end
            return
        end
        TopTab.OpenRowItems(d)
    end)
    r.ejBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Вещи по инстам|r")
        GameTooltip:AddLine("ЛКМ: открыть список вещей инста (как в Талориане)", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("ПКМ: Путеводитель по приключениям", 0.65, 0.7, 0.78)
        GameTooltip:Show()
    end)
    r.ejBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    r:SetScript("OnClick", function(self, mouseBtn)
        local d = self._rowData
        if not d then return end
        if d.kind == "noreq" then
            local it = d.item
            if (IsShiftKeyDown() or IsControlKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK"))) and it.itemId then
                AP:InsertItemLink(it.itemId, it.link or it.sfx, it.name, it.quality)
                return
            end
        elseif d.kind == "zone" and mouseBtn == "RightButton" and AP:IsTalorianBridgeActive()
            and AP:HasTalorianDestination(d.zone.zoneId) then
            AP:SelectZoneInTalorian(d.zone.zoneId, d.zone.zoneName)
            return
        end
        TopTab.OpenRowItems(d)
    end)
    r:SetScript("OnEnter", TopTab.ShowRowTooltip)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

function TopTab.BuildFilterBar(box)
    local filterBar = CreateTabTopBar(box, 58)

    -- Строка 1: Режимы + Обхват + Обновить + Сброс
    local modeDefs = {
        { key = "new", label = "Новые", w = 70, tip = "Показывает подземелья и рейды, где осталось больше всего еще не изученных вами предметов." },
        { key = "forge", label = "Ковка -> 90%", w = 104, tip = "Показывает инсты, где выпадают вещи с незавершенной ковкой (Эпик / Легенд / Титан) для добивания бонусных статов." },
        { key = "wednesday", label = "Дар среды", w = 94, tip = "Выше в списке места с новыми вещами и незавершённой ковкой. Дар Среды удваивает шанс каждой проверки при получении вещи. Расход пыли прежний." },
        { key = "noreq", label = "С 1-го ур.", w = 82, tip = "Предметы без требования 80-го уровня: удобно для быстрой прокачки поглощения на альтах и в открытом мире." },
    }
    if AP.Run then modeDefs[#modeDefs+1] = { key = "run", label = "За проход", w = 88 } end
    local modeBtns = {}
    local mx = 8
    for _, md in ipairs(modeDefs) do
        local b = PS.MakeBtn(filterBar, md.w, 22, md.label, "dark")
        PS.StyleTab(b, "dark")
        b:SetPoint("TOPLEFT", filterBar, "TOPLEFT", mx, -6)
        mx = mx + md.w + 6
        if md.key == "run" then
            b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            box.runButton = b
        end
        b:SetScript("OnClick", function(_, button)
            if md.key == "run" then AP.Run.Click(button) end
            AP._runtimeTopMode = nil
            AP:SetSetting("topMode", md.key)
            if box.sf then box.sf.offset = 0 end
            box.RefreshData()
        end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText("|cffffd200Режим: " .. md.label .. "|r")
            if md.key == "run" then AP.Run.Help(GameTooltip)
            else GameTooltip:AddLine(md.tip, 0.9, 0.9, 0.9, true) end
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        modeBtns[md.key] = b
    end

    local resetBtn = PS.MakeBtn(filterBar, 64, 22, "Сброс", "dark")
    resetBtn:SetPoint("TOPRIGHT", filterBar, "TOPRIGHT", -6, -6)

    local syncBtn = PS.MakeBtn(filterBar, 82, 22, "Обновить", "green")
    syncBtn:SetPoint("RIGHT", resetBtn, "LEFT", -5, 0)
    syncBtn:SetScript("OnClick", function()
        AP:RequestServerSync(true, { tab = "top" })
        AP.After(0.5, function() box.RefreshData() end, "ap_ui_sync")
    end)

    local scopeBtn = PS.MakeBtn(filterBar, 96, 22, "Персонаж", "dark")
    scopeBtn._psIsPill = true
    PS.PaintBtn(scopeBtn, "dark")
    scopeBtn:SetPoint("RIGHT", syncBtn, "LEFT", -5, 0)
    scopeBtn:SetScript("OnClick", function()
        local cur = AP:GetSetting("scope")
        AP:SetSetting("scope", (cur == "account") and "hero" or "account")
        box.RefreshData()
    end)
    scopeBtn:SetScript("OnEnter", function(self)
        local isAcc = (AP:GetSetting("scope") == "account")
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cffffd200Учет прогресса: " .. (isAcc and "Весь аккаунт" or "Текущий персонаж") .. "|r")
        GameTooltip:AddLine("Персонаж: учитывает только те вещи, которые еще не поглощены текущим героем.", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("Аккаунт: учитывает только полностью новые вещи, которых еще нет ни на одном персонаже аккаунта.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    scopeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Строка 2: Категория + Эра + Сложность/Локация + КД + Квесты + Зелень + Сорт + Поиск
    local kindBtn = PS.MakeBtn(filterBar, 84, 20, "Тип: Все", "dark")
    box._kindBtn = kindBtn
    kindBtn:SetPoint("TOPLEFT", filterBar, "TOPLEFT", 8, -32)
    kindBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    kindBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            AP:SetSetting("kindFilter", "All")
            box.RefreshData()
            return
        end
        local c = AP:GetSetting("kindFilter")
        local tm = AP:GetSetting("topMode")
        local nxt
        if tm == "noreq" then
            nxt = (c == "All" and "Raid") or (c == "Raid" and "Dungeon") or (c == "Dungeon" and "World") or "All"
        else
            nxt = (c == "All" and "Raid") or (c == "Raid" and "Dungeon") or "All"
        end
        AP:SetSetting("kindFilter", nxt)
        if nxt == "Dungeon" and (tonumber(AP:GetSetting("diffFilter")) or 0) > 2 then
            AP:SetSetting("diffFilter", 0)
        end
        box.RefreshData()
    end)

    local eraBtn = PS.MakeBtn(filterBar, 80, 20, "Эра: Все", "dark")
    eraBtn:SetPoint("LEFT", kindBtn, "RIGHT", 3, 0)
    eraBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    eraBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            AP:SetSetting("eraFilter", "All")
            box.RefreshData()
            return
        end
        local c = AP:GetSetting("eraFilter")
        local nxt = (c == "All" and "WotLK") or (c == "WotLK" and "TBC") or (c == "TBC" and "Classic")
            or (AP.isHardmode and ((c == "Classic" and "Cata") or (c == "Cata" and "MoP") or (c == "MoP" and "WoD")))
            or "All"
        AP:SetSetting("eraFilter", nxt)
        box.RefreshData()
    end)

    local diffBtn = PS.MakeBtn(filterBar, 98, 20, "Слож.: Все", "dark")
    box._diffBtn = diffBtn
    diffBtn:SetPoint("LEFT", eraBtn, "RIGHT", 3, 0)
    diffBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    diffBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            AP:SetSetting("diffFilter", 0)
            box.RefreshData()
            return
        end
        local cur = tonumber(AP:GetSetting("diffFilter")) or 0
        local maxCycle = (AP:GetSetting("kindFilter") == "Dungeon") and 2 or 4
        AP:SetSetting("diffFilter", (cur >= maxCycle) and 0 or (cur + 1))
        box.RefreshData()
    end)

    local locBtn = PS.MakeBtn(filterBar, 98, 20, "Локация: Все", "dark")
    locBtn:SetPoint("LEFT", eraBtn, "RIGHT", 3, 0)
    locBtn.label:SetWidth(86)
    if locBtn.label.SetWordWrap then locBtn.label:SetWordWrap(false) end
    locBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    locBtn:Hide()

    local locMenu = CreateLocationDropdown(box, locBtn, function(ent)
        box.locMode = ent.mode or "ALL"
        box.locZoneId = ent.zoneId
        box.locLabel = ent.shortLabel or "Все"
        box.RefreshData()
    end)
    box._locMenu = locMenu

    locBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            locMenu:Hide()
            box.locMode = "ALL"
            box.locZoneId = nil
            box.locLabel = "Все"
            box.RefreshData()
            return
        end
        if locMenu:IsShown() then locMenu:Hide(); return end
        local items = {
            { label = "|cffffffffВсе локации|r", shortLabel = "Все", mode = "ALL" },
            { label = "|cff38bdf8Только инсты (Рейды и Данжи)|r", shortLabel = "Только инсты", mode = "INST" },
            { label = "|cff40ff40Открытый мир / квесты|r", shortLabel = "Открытый мир", mode = "WORLD" },
        }
        for _, zEntry in ipairs(box.lastZones or {}) do
            local col = zEntry.isInst and "|cffffd200" or "|cff98fb98"
            table.insert(items, {
                label = string.format("%s%s|r |cff94a3b8(%d)|r", col, zEntry.name, zEntry.count),
                shortLabel = zEntry.name,
                mode = "ZONE",
                zoneId = zEntry.zoneId,
            })
        end
        locMenu:OpenEntries(items)
    end)

    local cdBtn = PS.MakeBtn(filterBar, 56, 20, "Без КД", "dark")
    cdBtn:SetPoint("LEFT", diffBtn, "RIGHT", 3, 0)
    cdBtn:SetScript("OnClick", function()
        AP:SetSetting("onlyUnlocked", not AP:GetSetting("onlyUnlocked"))
        box.RefreshData()
    end)
    cdBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cffffd200Фильтр сохранений (КД)|r")
        GameTooltip:AddLine("Если включено, скрывает рейды и подземелья, на которые у персонажа уже есть сохранение (КД).", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    cdBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local hqBtn = PS.MakeBtn(filterBar, 58, 20, "Без кв.", "dark")
    hqBtn:SetPoint("LEFT", cdBtn, "RIGHT", 3, 0)
    hqBtn:SetScript("OnClick", function()
        AP:SetSetting("excludeHeavyQuests", not AP:GetSetting("excludeHeavyQuests"))
        box.RefreshData()
    end)
    hqBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cffffd200Без долгих квестов|r")
        GameTooltip:AddLine("Не учитывать предметы из очень долгих или редких цепочек заданий, чтобы рейтинг инстов был честнее.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    hqBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local grnBtn = PS.MakeBtn(filterBar, 66, 20, "Без зел.", "dark")
    grnBtn:SetPoint("LEFT", hqBtn, "RIGHT", 3, 0)
    grnBtn:SetScript("OnClick", function()
        AP:SetSetting("excludeGreen", not (AP:GetSetting("excludeGreen") == true))
        box.RefreshData()
    end)
    grnBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cffffd200Скрыть зелень (Необычные)|r")
        GameTooltip:AddLine("Исключает зеленые предметы необычного качества из списка и счетчиков добычи инстов (в т.ч. мировую зелень с треша рейдов).", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    grnBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local sortBtn = PS.MakeBtn(filterBar, 94, 20, "Сорт: Рейтинг", "dark")
    sortBtn:SetPoint("LEFT", grnBtn, "RIGHT", 3, 0)
    sortBtn:SetScript("OnClick", function()
        local c = AP:GetSetting("sortBy")
        AP:SetSetting("sortBy", (c == "default" and "count") or (c == "count" and "stats") or "default")
        box.RefreshData()
    end)
    sortBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cffffd200Порядок списка инстов|r")
        GameTooltip:AddLine("ЛКМ: переключает сортировку:\n- Рейтинг (оптимально по пользе)\n- Кол-во (где больше всего вещей)\n- Статы (где выше прибавка к характеристикам)", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    sortBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    for _, pb in ipairs({ kindBtn, eraBtn, diffBtn, locBtn, cdBtn, hqBtn, grnBtn, sortBtn }) do
        PS.StylePill(pb, "dark")
    end

    local searchWrap = CreateFrame("Frame", nil, filterBar)
    searchWrap:SetPoint("LEFT", sortBtn, "RIGHT", 4, 0)
    searchWrap:SetPoint("RIGHT", filterBar, "RIGHT", -6, 0)
    searchWrap:SetHeight(20)
    PS.StyleInput(searchWrap)
    if searchWrap._psInBg then
        searchWrap._psInBg:SetVertexColor(0.34, 0.38, 0.46)
        searchWrap._psInBg:SetAlpha(0.32)
    end
    if searchWrap.SetBackdrop then
        searchWrap:SetBackdrop(BD_SOLID_1)
        searchWrap:SetBackdropColor(0.025, 0.030, 0.042, 0.78)
        searchWrap:SetBackdropBorderColor(0.42, 0.46, 0.56, 0.20)
    end

    local searchEdit = CreateFrame("EditBox", "AttuneParserTopSearchBox", searchWrap)
    searchEdit:SetAllPoints(searchWrap)
    if searchEdit.SetTextInsets then searchEdit:SetTextInsets(8, 22, 0, 0) end
    PS.WireEditBox(searchEdit, searchWrap)
    PS.ApplyFont(searchEdit, "R", 12)
    searchEdit:SetMaxLetters(48)
    if searchEdit.SetFrameLevel and searchWrap.GetFrameLevel then
        searchEdit:SetFrameLevel((searchWrap:GetFrameLevel() or 1) + 2)
    end

    local searchPh = PS.MakeText(searchWrap, "R", 12, "GameFontDisableSmall")
    searchPh:SetPoint("LEFT", searchWrap, "LEFT", 8, 0)
    searchPh:SetText("Поиск инста или вещи...")

    local searchClr = PS.MakeBtn(searchWrap, 18, 18, "x", "dark")
    searchClr:SetPoint("RIGHT", searchWrap, "RIGHT", -1, 0)
    if searchClr.SetFrameLevel and searchEdit.GetFrameLevel then
        searchClr:SetFrameLevel((searchEdit:GetFrameLevel() or 1) + 2)
    end
    searchClr:Hide()
    searchClr:SetScript("OnClick", function()
        searchEdit:SetText("")
        if searchEdit.ClearFocus then searchEdit:ClearFocus() end
        if box.searchQuery ~= "" then
            box.searchQuery = ""
            searchPh:Show(); searchClr:Hide()
            if box:IsShown() then box.RefreshData() end
        end
    end)

    searchEdit:SetScript("OnTextChanged", function(self)
        local t = (self:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
        if t == "" then searchPh:Show(); searchClr:Hide() else searchPh:Hide(); searchClr:Show() end
        if box.searchQuery ~= t then
            box.searchQuery = t
            AP.After(0.08, function()
                if box:IsShown() then box.RefreshData() end
            end, "ap_ui_search_deb")
        end
    end)
    searchEdit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    searchEdit:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        if box:IsShown() then box.RefreshData() end
    end)

    resetBtn:SetScript("OnClick", function()
        AP:SetSetting("kindFilter", "All")
        AP:SetSetting("eraFilter", "All")
        AP:SetSetting("diffFilter", 0)
        AP:SetSetting("onlyUnlocked", false)
        box.locMode = "ALL"
        box.locZoneId = nil
        box.locLabel = "Все"
        box.searchQuery = ""
        searchEdit:SetText("")
        searchEdit:ClearFocus()
        locMenu:Hide()
        box.RefreshData()
    end)

    return {
        filterBar = filterBar,
        modeBtns = modeBtns,
        scopeBtn = scopeBtn,
        kindBtn = kindBtn,
        eraBtn = eraBtn,
        diffBtn = diffBtn,
        locBtn = locBtn,
        locMenu = locMenu,
        cdBtn = cdBtn,
        hqBtn = hqBtn,
        grnBtn = grnBtn,
        sortBtn = sortBtn,
        resetBtn = resetBtn,
    }
end

function TopTab.SyncFilterButtons(box, ctrls, st)
    for key, b in pairs(ctrls.modeBtns) do
        if key == "wednesday" and st.gift.isWednesday and st.topMode ~= "wednesday" then
            PS.PaintBtn(b, "green")
        else
            PS.PaintBtn(b, (st.topMode == key) and "gold" or "dark")
        end
    end
    ctrls.scopeBtn.label:SetText((st.scope == "account") and "Аккаунт" or "Персонаж")
    PS.PaintBtn(ctrls.scopeBtn, (st.scope == "account") and "gold" or "dark")

    ctrls.kindBtn.label:SetText("Тип: " .. (TOP_KIND_LABELS[st.kindF] or "Все"))
    PS.PaintBtn(ctrls.kindBtn, (st.kindF ~= "All") and "gold" or "dark")
    ctrls.eraBtn.label:SetText("Эра: " .. (ERA_LABELS[st.eraF] or "Все"))
    PS.PaintBtn(ctrls.eraBtn, (st.eraF ~= "All") and "gold" or "dark")
    PS.PaintBtn(ctrls.cdBtn, st.onlyUnl and "green" or "dark")
    PS.PaintBtn(ctrls.hqBtn, st.exclHeavy and "green" or "dark")
    if ctrls.grnBtn then PS.PaintBtn(ctrls.grnBtn, st.exclGreen and "green" or "dark") end
    ctrls.sortBtn.label:SetText("Сорт: " .. (st.sortBy == "count" and "Кол-во" or (st.sortBy == "stats" and "Статы" or "Рейтинг")))

    if st.topMode == "noreq" then
        ctrls.diffBtn:Hide()
        ctrls.locBtn:Show()
        ctrls.locBtn.label:SetText("Локация: " .. tostring(box.locLabel or "Все"))
        PS.PaintBtn(ctrls.locBtn, (box.locMode ~= "ALL") and "gold" or "dark")
    else
        ctrls.locBtn:Hide()
        if ctrls.locMenu then ctrls.locMenu:Hide() end
        ctrls.diffBtn:Show()
        ctrls.diffBtn.label:SetText("Слож.: " .. FormatTopDiffLabel(st.diffF, st.kindF))
        PS.PaintBtn(ctrls.diffBtn, (st.diffF > 0) and "gold" or "dark")
    end
end

function TopTab.BuildNoReqRows(box, st, rows, zoneCounts, statusFoot)
    local nr = AP:GetNoReqLevelItems({
        scope = st.scope, exp = st.expOpt, isRaid = st.isRaidOpt,
        onlyWorld = (st.kindF == "World"),
        lockedZones = st.lockedMap, unlockedOnly = st.onlyUnl,
        excludeHeavyQuests = st.exclHeavy, excludeGreen = st.exclGreen,
    }) or {}
    local allItems = {}
    for _, it in ipairs(nr.newItems or {}) do
        it.totalRemainStats = it.remainStats or AP:ProjectGain(it.itemId, it.sfx, it.maxPct or 90, it.curPct)
        table.insert(allItems, it)
    end
    for _, it in ipairs(nr.forgeItems or {}) do
        it.totalRemainStats = it.remainStats or AP:ProjectGain(it.itemId, it.sfx, it.maxPct or 90, it.curPct)
        table.insert(allItems, it)
    end
    for _, it in ipairs(allItems) do
        local tz = it.resolvedZone or it.primaryZone
        if tz and tz > 0 and it.zoneName then
            local zRec = zoneCounts[tz]
            if not zRec then
                zRec = { zoneId = tz, name = it.zoneName, isInst = it.isInstanceZone == true, count = 0 }
                zoneCounts[tz] = zRec
            end
            zRec.count = zRec.count + 1
        end
        local pass = true
        if box.locMode == "INST" and not it.isInstanceZone then
            pass = false
        elseif box.locMode == "WORLD" and it.isInstanceZone then
            pass = false
        elseif box.locMode == "ZONE" and box.locZoneId and tz ~= box.locZoneId then
            pass = false
        end
        if pass and st.searchQ and st.searchQ ~= "" then
            local ni = AP.Norm(it.name or "")
            local nz = AP.Norm(it.zoneName or "")
            if not (ni:find(st.searchQ, 1, true) or nz:find(st.searchQ, 1, true)) then
                pass = false
            end
        end
        if pass then
            table.insert(rows, { kind = "noreq", item = it })
        end
    end
    if st.sortBy == "count" then
        table.sort(rows, function(a, b)
            if (a.item.ilvl or 0) ~= (b.item.ilvl or 0) then return (a.item.ilvl or 0) > (b.item.ilvl or 0) end
            return (a.item.totalRemainStats or 0) > (b.item.totalRemainStats or 0)
        end)
    else
        table.sort(rows, function(a, b)
            if (a.item.totalRemainStats or 0) ~= (b.item.totalRemainStats or 0) then
                return (a.item.totalRemainStats or 0) > (b.item.totalRemainStats or 0)
            end
            return (a.item.ilvl or 0) > (b.item.ilvl or 0)
        end)
    end
    local fltNote = (st.eraF ~= "All" and (" | Эра: " .. st.eraF) or "")
        .. (st.kindF ~= "All" and (" | Тип: " .. (TOP_KIND_LABELS[st.kindF] or st.kindF)) or "")
        .. (box.locMode ~= "ALL" and (" | Лок: " .. tostring(box.locLabel or "")) or "")
    statusFoot:SetText(string.format("|cffb0a080Без треб. ур. (req<=1):|r Показано: |cffffffff%d|r (из %d) | Завершено: %d%s",
        #rows, #allItems, nr.completedCount or 0, fltNote))
end

function TopTab.BuildZoneRows(box, st, rows, zoneCounts, statusFoot)
    if not AP:IsAttuneReady() then
        statusFoot:SetText("Загружается прогресс поглощения...")
        return
    end
    local run = st.topMode == "run" and AP.Run.Context(st.gift)
    local list = AP:GetRecommendations({
        mode = st.topMode, scope = st.scope, onlyInstances = true, runContext = run,
        isRaid = st.isRaidOpt, exp = st.expOpt,
        diffId = (st.diffF > 0) and st.diffF or nil,
        lockedZones = st.lockedMap, unlockedOnly = st.onlyUnl,
        excludeHeavyQuests = st.exclHeavy, excludeGreen = st.exclGreen, limit = 0,
    })
    if st.sortBy == "count" then
        local function count(z)
            if z.run then return z.run.count end
            if st.topMode == "new" then return z.newCount or 0 end
            if st.topMode == "forge" then return z.forgeCount or 0 end
            return (z.newCount or 0) + (z.forgeCount or 0)
        end
        table.sort(list, function(a, b)
            local ca, cb = count(a), count(b)
            if ca ~= cb then return ca > cb end
            if run then return a.recScore > b.recScore end
            return (a.totalRemainStats or 0) > (b.totalRemainStats or 0)
        end)
    elseif not run and st.sortBy == "stats" then
        local function zoneStat(z)
            if st.topMode == "forge" then return z.forgeRemainStats or 0 end
            if st.topMode == "wednesday" then return z.totalRemainStats or 0 end
            return z.newMaxStats or 0
        end
        table.sort(list, function(a, b)
            local sa, sb = zoneStat(a), zoneStat(b)
            if sa ~= sb then return sa > sb end
            if a.newCount ~= b.newCount then return (a.newCount or 0) > (b.newCount or 0) end
            return a.zoneId < b.zoneId
        end)
    end
    local ownedByZone = {}
    for _, oit in ipairs(AP:GetOwnedUpgradeCandidates()) do
        if oit.primaryZone and oit.primaryZone > 0 then
            ownedByZone[oit.primaryZone] = ownedByZone[oit.primaryZone] or {}
            table.insert(ownedByZone[oit.primaryZone], oit)
        end
    end
    for _, z in ipairs(list) do
        if z.zoneId and z.zoneName then
            zoneCounts[z.zoneId] = {
                zoneId = z.zoneId, name = z.zoneName, isInst = true,
                count = (z.newCount or 0) + (z.forgeCount or 0),
            }
        end
        local pass = run or not (st.diffF > 0 and z.maxDiffs and st.diffF > z.maxDiffs)
        local matchedByItem, matchCount, matchItemName, matchItemId = false, 0, nil, nil
        if pass and st.searchQ and st.searchQ ~= "" then
            local zHit = AP.Norm(z.zoneName or ""):find(st.searchQ, 1, true) ~= nil
            local mInfo = FindZoneMatchingItems(z, st.searchQ)
            if mInfo and (mInfo.count or 0) > 0 then
                matchCount, matchItemName, matchItemId = mInfo.count, mInfo.firstName, mInfo.firstId
                if not zHit then matchedByItem = true end
            elseif not zHit then
                pass = false
            end
        end
        if pass then
            if #rows >= 80 then break end
            local ol = ownedByZone[z.zoneId]
            table.insert(rows, {
                status = (st.topMode == "new" or st.topMode == "forge") and st.topMode or "need",
                kind = "zone", zone = z, ownedList = ol, ownedCount = ol and #ol or 0,
                matchedByItem = matchedByItem, matchCount = matchCount,
                matchItemName = matchItemName, matchItemId = matchItemId,
                searchRaw = box.searchQuery,
            })
        end
    end
    if run then
        statusFoot:SetText("Соло  |  " .. AP.Run.Label(run) .. "  |  ПКМ по вкладке: сложность  |  Shift+ПКМ: авто")
        return
    end
    local lockedCnt = 0
    for _, r in ipairs(rows) do if r.zone.isLocked then lockedCnt = lockedCnt + 1 end end
    local diffNote = (st.diffF > 0) and ("  |cff475569-|r  Слож.: " .. FormatTopDiffLabel(st.diffF, st.kindF)) or ""
    statusFoot:SetText(string.format("|cff94a3b8Найдено инстов: %d|r (с КД: %d)%s  |cff475569-|r  ЛКМ: Вещи инста%s",
        #rows, lockedCnt, diffNote, AP:IsTalorianBridgeActive() and "  |  ПКМ / ТП: Талориан" or ""))
end

local function BuildTopTab(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetAllPoints(parent)
    box.rows = {}
    box.data = {}
    box.locMode = "ALL"
    box.locZoneId = nil
    box.locLabel = "Все"
    box.searchQuery = ""
    box.lastZones = {}

    local ctrls = TopTab.BuildFilterBar(box)

    local listBox = CreateFrame("Frame", nil, box)
    listBox:SetPoint("TOPLEFT", ctrls.filterBar, "BOTTOMLEFT", 0, -4)
    listBox:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 20)
    listBox:SetBackdrop(BD_SOLID_1)
    listBox:SetBackdropColor(0.022, 0.026, 0.036, 0.24)
    listBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local statusFoot = PS.MakeText(box, "R", 11)
    statusFoot:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 4, 3)
    statusFoot:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -4, 3)
    statusFoot:SetJustifyH("LEFT")

    do
        local eb = CreateFrame("Frame", nil, listBox)
        eb:SetSize(360, 78)
        eb:SetPoint("CENTER", listBox, "CENTER", 0, 8)
        eb:Hide()
        local et = PS.MakeText(eb, "R", 12, "GameFontHighlightSmall")
        et:SetPoint("TOP", eb, "TOP", 0, -4)
        et:SetWidth(350)
        et:SetJustifyH("CENTER")
        et:SetText("|cff94a3b8По выбранным фильтрам ничего не найдено.|r")
        local rb = PS.MakeBtn(eb, 148, 24, "Сбросить фильтры", "dark")
        rb:SetPoint("BOTTOM", eb, "BOTTOM", 0, 4)
        rb:SetScript("OnClick", function()
            local fn = ctrls.resetBtn and ctrls.resetBtn.GetScript and ctrls.resetBtn:GetScript("OnClick")
            if type(fn) == "function" then fn(ctrls.resetBtn) end
        end)
        box._emptyBox = eb
    end

    local VIS, ROW_H = 10, 38
    local sf = PS.AttachScroll(listBox, VIS * ROW_H, ROW_H, VIS, function() box.RenderRows() end)
    sf:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
    sf:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -4, 4)
    box.sf = sf

    for i = 1, VIS do
        local r = CreateTopRow(sf, i)
        TopTab.WireRow(r)
        box.rows[i] = r
    end

    function box.RenderRows()
        local off = sf.offset or 0
        local talActive = AP:IsTalorianBridgeActive()
        local topMode = box._activeTopMode or AP:GetSetting("topMode")
        local diffF = tonumber(AP:GetSetting("diffFilter")) or 0
        for i = 1, VIS do
            local row, data = box.rows[i], box.data[off + i]
            local before = row._rowData
            RenderTopRow(row, off + i, data, topMode, diffF, talActive)
            if AP.Run and AP.Run.RefreshTooltip then
                AP.Run.RefreshTooltip(row, before and before.zone, data and data.zone, TopTab.ShowRowTooltip)
            end
        end
    end

    function box.RefreshData()
        local topMode = AP:GetSetting("topMode")
        if topMode == "run" and not AP.Run then topMode = "new" end
        local kindF = AP:GetSetting("kindFilter")
        local diffF = tonumber(AP:GetSetting("diffFilter")) or 0
        if topMode ~= "noreq" and kindF == "World" then kindF = "All" end
        if kindF == "Dungeon" and diffF > 2 then
            diffF = 0
            AP:SetSetting("diffFilter", 0)
        end

        local gift = AP:GetActiveDailyGift(false)
        local wedAutoOn = (AP:GetSetting("wedAuto") ~= false)
        if not wedAutoOn or not gift.isWednesday then
            AP._runtimeTopMode = nil
        elseif not AP._wedAutoApplied and gift.isWednesday then
            AP._wedAutoApplied = true
            if topMode == "new" then
                topMode = "wednesday"
                AP._runtimeTopMode = "wednesday"
            end
        elseif AP._runtimeTopMode and gift.isWednesday and topMode == "new" then
            topMode = AP._runtimeTopMode
        end
        box._activeTopMode = topMode

        local isRaidOpt = nil
        if kindF == "Raid" then
            isRaidOpt = true
        elseif kindF == "Dungeon" then
            isRaidOpt = false
        end

        local eraF = AP:GetSetting("eraFilter")
        local st = {
            topMode = topMode,
            scope = AP:GetSetting("scope"),
            kindF = kindF,
            eraF = eraF,
            diffF = diffF,
            onlyUnl = AP:GetSetting("onlyUnlocked") == true,
            exclHeavy = AP:GetSetting("excludeHeavyQuests") ~= false,
            exclGreen = AP:GetSetting("excludeGreen") == true,
            sortBy = AP:GetSetting("sortBy"),
            gift = gift,
            lockedMap = topMode ~= "run" and AP:GetLockedZonesMap(diffF) or nil,
            isRaidOpt = isRaidOpt,
            expOpt = ERA_EXP[eraF],
            searchQ = (box.searchQuery and box.searchQuery ~= "") and AP.Norm(box.searchQuery) or nil,
        }
        TopTab.SyncFilterButtons(box, ctrls, st)

        local rows, zoneCounts = {}, {}
        if topMode == "noreq" then
            TopTab.BuildNoReqRows(box, st, rows, zoneCounts, statusFoot)
        else
            TopTab.BuildZoneRows(box, st, rows, zoneCounts, statusFoot)
        end

        local sortedZones = {}
        for _, ze in pairs(zoneCounts) do table.insert(sortedZones, ze) end
        table.sort(sortedZones, function(a, b)
            if a.count ~= b.count then return a.count > b.count end
            return (a.name or "") < (b.name or "")
        end)
        box.lastZones = sortedZones

        local filterKey = table.concat({
            tostring(topMode), tostring(st.scope), tostring(kindF), tostring(st.eraF),
            tostring(diffF), tostring(st.onlyUnl), tostring(st.exclHeavy), tostring(st.exclGreen), tostring(st.sortBy),
            tostring(box.locMode or ""), tostring(box.locZoneId or ""), tostring(st.searchQ or ""),
        }, "|")
        local keepOff = (box._lastFilterKey == filterKey)
        box._lastFilterKey = filterKey

        box.data = rows
        sf:SetTotal(#rows, keepOff)
        if box._emptyBox then
            if #rows == 0 then box._emptyBox:Show() else box._emptyBox:Hide() end
        end
    end

    box:SetScript("OnHide", function()
        if ctrls.locMenu then ctrls.locMenu:Hide() end
    end)

    return box
end

do
    AP.lootForgeEnabled = AP.isHardmode and type(AP.Rules.LootForgeChances) == "function"
        and type(AP.Rules.ForgeChanceBand) == "function"
        and type(AP.EnsureTitanCatalogue) == "function"
    if AP.isHardmode and not AP.lootForgeEnabled then
        print("|cffff8040[AttuneParser]|r Для расчёта ковки обновите все файлы аддона и перезапустите игру.")
    end

    -- A rank reply can arrive while a tooltip is open. Redraw only our
    -- current owner, without running the hook which requests the rank.
    local difficultyTips = setmetatable({}, { __mode = "k" })
    function AP:BindDifficultyTip(button, level)
        if not self.isHardmode or not self.lootForgeEnabled or level == 0 then return end
        difficultyTips[button] = button:GetScript("OnEnter")
        if level == 4 then
            button:HookScript("OnEnter", function() AP:EnsureInstanceRank(level, true) end)
        end
    end

    local function RefreshDifficultyTip()
        if not GameTooltip or not GameTooltip:IsShown() then return end
        local owner = GameTooltip:GetOwner()
        local draw = difficultyTips[owner]
        if draw then draw(owner) end
    end
    AP:RegisterCallback("XP_MODIFIERS_UPDATED", RefreshDifficultyTip)
    AP:RegisterCallback("DAILY_GIFT_UPDATED", RefreshDifficultyTip)

    -- Called by the difficulty tooltips in both addons, never by the ranking loop.
    function AP:GetLootForgeHint(level)
        if not self.isHardmode or not self.lootForgeEnabled or level == 0 then return end
        local rank = level == 4 and self.instanceRank or nil
        local wed = self:GetActiveDailyGift().isWednesday
        local chance = self.Rules.LootForgeChances(level, rank, wed)
        if not chance then return end
        local band = self.Rules.ForgeChanceBand
        local mode = wed and "с Даром Среды" or "без Дара Среды"
        if level == 4 then
            if rank then
                mode = mode .. ", ступень " .. rank.step
            elseif self.instanceRankKnown then
                mode = mode .. ", базовый Титан"
            else
                mode = mode .. ", без учёта ступени"
            end
        end
        local line = "Шанс ковки при подборе подходящей вещи " .. band(chance.any) .. " (" .. mode .. ").\n"
            .. "Титан " .. band(chance.titan) .. ", легендарная " .. band(chance.legendary) .. ", эпическая " .. band(chance.epic) .. "."
        if rank and rank.gold > 0 then
            line = line .. "\nЗолото с существ +" .. self.Rules.ForgePercent(rank.gold) .. "."
        end
        return line .. "\nПри выигрыше броска и выдаче мастером добычи этой проверки нет."
    end
end

local xpHelpTitle = AP.lootForgeEnabled and "Опыт и ковка" or "Как идёт опыт?"
local function SetupXPHelp(card)
    local function percent(value)
        return "+" .. AP.FormatMult(value):gsub("%.", ",") .. "%"
    end

    local function itemsPage(eq, px, bonuses)
        local rows = { { "Задание", "Без бонусов", "Каждой вещи" } }
        for _, quest in ipairs(AP.XPQuests) do
            rows[#rows + 1] = { quest.name, quest.base, eq.guildKnown and eq[quest.field] or "-" }
        end
        local intro = "|cff4ade80Опыт каждой вещи за одно задание|r\n" .. bonuses
        local body = {
            "|cffffd200Наденьте вещи до сдачи задания|r",
            "Опыт получит каждая подходящая вещь. Награда не делится. Если до конца осталось 20 опыта, вещь получит 20. В сумке опыт не идёт.",
            "",
            "|cffffd200Какая строка подходит|r",
            "У задания для подземелья или рейда всегда своя награда. Для остальных смотрите, сколько игроков рекомендуют. От двух человек награда групповая, даже если вы справились один.",
            "В одиночном задании нужно убить врага, собрать вещи или использовать объект? Награда обычная. Без таких целей смотрите первую строку.",
            "",
            "|cffffd200Как увеличить награду|r",
            "Сначала игра добавляет бонус гильдии (5%, 10% или 25%), затем «Чутьё эссенций» (от 1% до 6%). После каждого шага опыт округляется.",
            "Дар Субботы и эликсир поглощения по отдельности удваивают опыт, вместе утраивают.",
            "",
            "|cffffd200Когда за убийства дают опыт|r",
            "Вещи с требованием 80-го уровня и выше растут от убийств только в подземельях и рейдах. Враг может быть максимум на 10 уровней ниже, чем требует вещь. Стартовый комплект растёт и в открытом мире.",
        }
        return intro, { 224, 112, 126 }, rows, table.concat(body, "\n")
    end

    local function paragonPage(eq, px, _, paragon)
        if not AP.isHardmode then
            return "|cff38bdf8Парагон за убийства|r\n" .. paragon, {}, {},
                "Показаны известные бонусы персонажа. Пошаговый пример доступен на Hardmode."
        end
        local steps = AP.GetParagonMobExample(px)
        local intro, rows = "|cff38bdf8Парагон за убийства|r\n" .. paragon, {}
        if px.paragonMapXP == 0 then
            intro = "|cffff9f43Опыт не начисляется. Смените зону, чтобы получать опыт Парагона.|r\n" .. paragon
        elseif steps then
            intro = "|cff38bdf8Пример для ваших бонусов|r\nЕсли за врага полагается 100 опыта Парагона, вы получите |cff4ade80" .. steps[5] .. "|r."
            local source = px.paragonX2Source or "Нет"
            local difficulty = px.instanceRank and ("Титан " .. px.instanceRank.step) or px.paragonDlvlName
            local vow = px.paragonVowPct == 20 and "500 и 1000" or "500"
            rows = {
                { "Что учла игра", "Ваш бонус", "Стало опыта" },
                { "Удвоение", source, steps[1] },
                { "Сложность", difficulty and (difficulty .. " " .. percent(px.paragonDlvlBonus)) or "Без бонуса", steps[2] },
                { "Опыт Парагона", percent(px.paragonPerkPct), steps[3] },
                { "Место боя", px.paragonMapXP .. "% награды", steps[4] },
                { "Вехи", px.paragonVowPct > 0 and (vow .. " " .. percent(px.paragonVowPct)) or "Нет", steps[5] },
            }
        elseif px.paragonDlvl == 4 and not px.rankKnown then
            intro = intro .. "\nЖдём данные о ступени «Титана»."
        end
        local perk, hint = px.paragonPerkDef or AP.Rules.defaultXPPerk, "Перк опыта сейчас отключён."
        if perk.perPoint > 0 then
            hint = "Подтвердите выбор в «Опыте Парагона». За каждое очко вы получите " .. percent(perk.perPoint) .. " опыта."
            if perk.cap > 0 then
                hint = hint .. " За " .. perk.cap .. " очк. суммарно " .. percent(perk.cap * perk.perPoint) .. "."
            end
        end
        local body = {
            "|cffffd200Когда стоит пить эликсир|r",
            "Эликсир двойного опыта сработает для Парагона, только если опыт ещё не удвоен. Проверьте Дар Воскресенья, «Праздник опыта» и «Благословение новичка».",
            px.paragonX2Wasted and "|cffff9f43Сейчас активно несколько удвоений. Действует только одно.|r"
                or "Благословение новичка действует с 1-го по 100-й уровень Парагона.",
            "",
            "|cffffd200Как получить больше|r",
            hint,
            "На 500-м уровне награда вырастет на 10%. На 1000-м общий бонус за обе вехи составит 20%.",
            "",
            "|cffffd200Почему награды отличаются|r",
            "За каждого босса вне ключа первые 10 убийств в день дают полную базу опыта. С 11-го остаётся 40% до 04:00 МСК. В ключах лимита нет.",
            "Бонусы применяются к этой базе. Дробная часть отбрасывается на каждом шаге.",
            "Карта влияет и на задания. Жетоны дают ровно столько опыта, сколько на них указано.",
        }
        return intro, { 150, 202, 110 }, rows, table.concat(body, "\n")
    end

    local function dungeonPage(eq, px)
        if not AP.isHardmode then
            return "Подземелья и рейды", {}, {}, "Таблица дополнительных сложностей доступна на Hardmode."
        end
        local rows = { { "Сложность", "Вещи", "Парагон", "Герой", "Лимит вещей" } }
        for level, entry in ipairs(AP.XPDifficulties) do
            local base = AP:GetAttuneInstanceXP(level)
            local items = math.floor((base.difficulty - 1) * 100 + 0.5)
            rows[#rows + 1] = { entry.name, percent(items), percent(entry.paragon), percent(entry.character), AP.FormatStatValue(base.cap) }
        end
        local intro = "|cffffb65cБонусы за убийства без ступеней «Титана»|r\nВ чате показан бонус героя. Лимит указан за минуту до личных бонусов."
        local rank, level = px.instanceRank, px.paragonDlvl
        if rank then
            local limit = AP:GetAttuneInstanceXP(level, nil, nil, rank).cap
            local bonus = px.paragonDifficultyKnown and ("Парагон со сложностью " .. percent(px.paragonDlvlBonus))
                or "Ждём бонус Парагона за сложность"
            intro = intro .. string.format("\n|cff4ade80Сейчас Титан %d.|r Вещам ещё %s. %s. Лимит %s.",
                rank.step, percent((rank.absorb - 1) * 100), bonus, AP.FormatStatValue(limit))
        elseif level == 4 and px.rankKnown then
            intro = intro .. "\nСейчас базовый Титан без дополнительной ступени."
        elseif level == 4 then
            intro = intro .. "\nСтупень пока неизвестна. Лимит указан без учёта ступени."
        elseif px.paragonDlvlName then
            intro = intro .. "\nСейчас у вас сложность «" .. px.paragonDlvlName .. "»."
        end
        local body = {
            "|cffffd200Сколько опыта получает вещь за убийство|r",
            "Обычное подземелье. За врага дают 6, за элиту 20, за босса 120.",
            "Героическое подземелье. За врага дают 15, за элиту 45, за босса 280.",
            "Рейд. За врага дают 35, за элиту 90, за босса 600. В Могу'шан дают вдвое больше.",
            "",
            "|cffffd200Почему награда падает или пропадает|r",
            "Если с прошлого убийства с наградой на этой карте прошло меньше 15 минут, за следующее дадут половину опыта. Отсчёт начнётся заново.",
            "Если до лимита осталось 30 опыта, игра засчитает до 30 и добавит ваши бонусы. После исчерпания лимита дождитесь новой минуты. Задания можно сдавать сразу.",
            "",
            "|cffffd200Что дают ступени и ключи|r",
            "Каждая ступень «Титана» добавляет 1 200 к лимиту. На десятой он равен 20 000.",
            "Запустите ключ. Пока он в сумке, бонуса нет. В классике и Запределье база ключа всегда ×1,2. В остальных зонах действует множитель карты со ступенью, но не ниже ×1,2. С +2 по +21 каждый уровень ключа добавляет 2%, с +22 по 4%. Предел для ключа - тройная награда.",
        }
        return intro, { 132, 62, 79, 71, 118 }, rows, table.concat(body, "\n")
    end

    local function heroPage(eq, px)
        local perk = px.guildExpKnown == false and "Бонус «Опытности» пока неизвестен."
            or (px.guildExpPct > 0 and ("Сейчас «Опытность» " .. percent(px.guildExpPct) .. ".") or "Сейчас «Опытность» не даёт бонуса.")
        if not AP.isHardmode then
            return "Опыт героя", {}, {}, perk .. " Правила начисления опыта гильдии в этой справке проверены для Hardmode."
        end
        local intro = "|cffffd200Дар Воскресенья и эликсир двойного опыта|r\nПример для награды в 100 опыта без других бонусов."
        local rows = {
            { "Что действует", "Герой", "Гильдия", "Парагон" },
            { "Ни дар, ни эликсир", 100, 100, 100 },
            { "Только дар", 200, 200, 200 },
            { "Только эликсир", 200, 200, 200 },
            { "Дар и эликсир вместе", 300, 300, 200 },
        }
        local body = {
            "|cffffd200Прокачка героя до 80-го уровня|r",
            perk .. " Умение гильдии даёт 5%, 10%, 15% или 25% опыта. Работает лучший ранг. Парагон и вещи этот бонус не получают.",
            "В подземельях и рейдах Запределья герой получает 40% опыта за убийства. Бонусы сложности смотрите на вкладке «Подземелья».",
            "",
            "|cffffd200Как помочь гильдии|r",
            "За задание 70-го уровня гильдия получает 100 опыта. Каждый следующий уровень задания добавляет 10. За задание 80-го уровня дадут 200 опыта до бонусов.",
            "За обычного врага от 75-го уровня дают 40, за элиту 80, за босса 200. Слабые враги не засчитываются. Например, у врага 80-го уровня должно быть хотя бы 7 520 здоровья.",
            "Когда гильдия достигнет дневного лимита, до завтра она перестанет получать опыт.",
            "",
            "|cffffd200Какой эликсир выбрать для вещей|r",
            "Эликсир поглощения. В субботу вместе с даром он утроит опыт вещей.",
        }
        return intro, { 190, 88, 92, 92 }, rows, table.concat(body, "\n")
    end

    local hf
    local function forgePage(eq)
        local wed = hf.previewWednesday
        if wed == nil then wed = eq.gift.isWednesday == true end
        hf.forgeSwitch.label:SetText(wed and "Без дара" or "С Даром Среды")
        local intro = wed and "|cffc084fcС Даром Среды|r" or "|cffffd200Без Дара Среды|r"
        intro = intro .. ". Примерные шансы получить ковку при подборе вещи."
        local rows = { { "Сложность", "Титан", "Легенд.", "Эпик", "Любая" } }
        local function add(name, level, rank)
            local p = AP.Rules.LootForgeChances(level, rank, wed)
            local band = AP.Rules.ForgeChanceBand
            rows[#rows + 1] = { name, band(p.titan), band(p.legendary), band(p.epic), band(p.any) }
        end
        add("Без доп. / 1", 1)
        add("2. Эпическая", 2)
        add("3. Легендарная", 3)
        add("4. Титан", 4)
        local ranks = AP.titanRanks
        if ranks then
            for i = 1, ranks.maximum do
                local rank = ranks[i]
                if rank then add("Титан " .. i, 4, rank) end
            end
        else
            intro = intro .. "\nСтупени Титана появятся после ответа сервера."
        end
        if AP.instanceRank then
            intro = intro .. "\n|cff4ade80Сейчас в этом подземелье действует Титан " .. AP.instanceRank.step .. ".|r"
        end
        local body = {
            "|cffffd200Какие вещи подходят|r",
            "Зелёное, синее и фиолетовое оружие и броня, которые можно надеть. Учитывается и добыча в хранилище Кладбоши.",
            "При выигрыше броска и выдаче мастером добычи этой проверки нет. У сундука ключа свои награды.",
            "",
            "|cffffd200Как читать таблицу|r",
            "Сначала проверяется Титан. Если не вышло, проверяется легендарная ковка, затем эпическая. Столбец «Любая» уже учитывает этот порядок. Складывать столбцы не нужно.",
            "Дар Среды удваивает шанс каждой проверки. Цена ковки за пыль и шанс найти саму вещь остаются прежними.",
        }
        return intro, { 114, 68, 92, 94, 94 }, rows, table.concat(body, "\n")
    end

    local pages = {
        { id = "items", title = "Вещи", width = 60, build = itemsPage },
        { id = "paragon", title = "Парагон", width = 80, build = paragonPage },
        { id = "dungeons", title = "Подземелья", width = 104, build = dungeonPage },
        { id = "hero", title = "Герой и гильдия", width = 126, build = heroPage },
    }
    if AP.lootForgeEnabled then
        pages[#pages + 1] = { id = "forge", title = "Ковка", width = 68, build = forgePage }
    end
    local leaveTag = "ap_xp_help_leave"
    local function KeepOpen()
        AP.Cancel(leaveTag)
    end
    local function Leave()
        if not hf or hf.pinned or not hf:IsShown() then return end
        AP.After(0.35, function()
            if not hf.pinned then hf:Hide() end
        end, leaveTag)
    end
    local function WatchMouse(frame)
        frame:HookScript("OnEnter", KeepOpen)
        frame:HookScript("OnLeave", Leave)
    end

    local function PlaceText(fs, text, left, top, width)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", hf, "TOPLEFT", left, -top)
        fs:SetWidth(width)
        fs:SetText(text)
        return fs.GetStringHeight and math.ceil(fs:GetStringHeight()) or 15
    end

    local function RenderPage()
        local intro, widths, rows, body = hf.page.build(hf.eq, hf.px, hf.attune, hf.paragon)
        local top = 78
        top = top + PlaceText(hf.intro, intro, 12, top, 462) + 9
        -- Only allocate cells actually used. Other pages reuse them, including the header.
        for i = 1, math.max(#rows, #hf.rows) do
            local data = rows[i]
            local row = hf.rows[i]
            if not row then
                row = {}
                row.band = hf:CreateTexture(nil, "BACKGROUND")
                row.band:SetTexture("Interface\\Buttons\\WHITE8X8")
                if i == 1 then row.band:SetVertexColor(0.85, 0.64, 0.19, 0.19)
                else row.band:SetVertexColor(0.62, 0.72, 0.85, i % 2 == 0 and 0.09 or 0.03) end
                hf.rows[i] = row
            end
            local x, height = 12, 14
            for j = 1, math.max(data and #data or 0, #row) do
                local cell = row[j]
                if data and data[j] then
                    if not cell then
                        cell = PS.MakeText(hf, i == 1 and "B" or "R", 11.5)
                        cell:SetJustifyH(j == 1 and "LEFT" or "CENTER")
                        row[j] = cell
                    end
                    local color = i == 1 and "|cffffd200" or (j == #data and "|cff4ade80" or "|cffffffff")
                    cell:Show()
                    height = math.max(height, PlaceText(cell, color .. data[j] .. "|r", x + 5, top + 3, widths[j] - 10))
                    x = x + widths[j]
                else
                    cell:Hide()
                end
            end
            if data then
                row.band:ClearAllPoints()
                row.band:SetPoint("TOPLEFT", hf, "TOPLEFT", 12, -top)
                row.band:SetSize(462, height + 6)
                row.band:Show()
                top = top + height + 6
            else
                row.band:Hide()
            end
        end
        top = top + 11
        local height = PlaceText(hf.body, body, 12, top, 462)
        if hf.body.GetStringHeight then hf:SetHeight(top + height + 40) end
        local foot = hf.pinned and "Окно закреплено. Перетащите его за заголовок. Чтобы закрыть, нажмите крестик."
            or "Выберите вкладку или нажмите «" .. xpHelpTitle .. "», чтобы закрепить окно."
        hf.foot:SetText("|cff94a3b8" .. foot .. "|r")
    end

    local function UpdateXPHelp(eq, px, attune, paragon)
        local opening = not hf:IsShown()
        AP:EnsureInstanceRank(px.paragonDlvl, opening)
        if opening and hf.page.id == "forge" then AP:EnsureTitanCatalogue() end
        hf.eq, hf.px, hf.attune, hf.paragon = eq, px, attune, paragon
        RenderPage()
    end

    local function SelectPage(page)
        hf.page = page
        if page.id == "forge" then
            hf.forgeSwitch:Show()
            AP:EnsureTitanCatalogue()
        else
            hf.forgeSwitch:Hide()
            hf.previewWednesday = nil
        end
        for id, button in pairs(hf.tabs) do
            local active = id == page.id
            PS.PaintBtn(button, active and "gold" or "dark")
            if active then button.label:SetTextColor(1, 0.84, 0.18)
            else button.label:SetTextColor(0.9, 0.92, 0.96) end
        end
    end

    local xpHelpBtn = PS.MakeBtn(card, 118, 18, xpHelpTitle, "dark")
    PS.AttachBtnIcon(xpHelpBtn, "ii_faq", "Interface\\Icons\\INV_Misc_QuestionMark", 12)
    xpHelpBtn:SetPoint("TOPRIGHT", card, "TOPRIGHT", -8, -7)
    local function EnsureXPHelpFrame()
        if hf then return end
        hf = CreateFrame("Frame", "AP_XPHelpFrame", UIParent)
        hf:SetSize(486, 536)
        hf:SetFrameStrata("DIALOG")
        hf:SetToplevel(true)
        hf:SetClampedToScreen(true)
        hf:EnableMouse(true)
        hf:SetMovable(true)
        hf:RegisterForDrag("LeftButton")
        hf:SetScript("OnDragStart", function(self) self:StartMoving() end)
        hf:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
        PS.ApplyWindow(hf, 38)
        hf:Hide()
        if type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, "AP_XPHelpFrame")
        end

        hf.title = PS.MakeText(hf, "H", 14.5, "GameFontNormal")
        hf.title:SetPoint("TOPLEFT", hf, "TOPLEFT", 16, -12)
        hf.title:SetText(AP.lootForgeEnabled and "|cffffd200Опыт и ковка|r" or "|cffffd200Как получать больше опыта|r")

        local closeBtn = CreateFrame("Button", nil, hf)
        closeBtn:SetSize(20, 20)
        closeBtn:SetPoint("TOPRIGHT", hf, "TOPRIGHT", -6, -5)
        PS.StyleClose(closeBtn, 20)
        closeBtn:SetScript("OnClick", function()
            hf.pinned = false
            hf:Hide()
        end)
        hf.closeBtn = closeBtn

        hf.tabs, hf.rows = {}, {}
        WatchMouse(hf)
        WatchMouse(closeBtn)
        hf.forgeSwitch = PS.MakeBtn(hf, 126, 22, "", "dark")
        hf.forgeSwitch:SetPoint("TOPRIGHT", hf, "TOPRIGHT", -38, -7)
        WatchMouse(hf.forgeSwitch)
        hf.forgeSwitch:SetScript("OnClick", function()
            local current = hf.previewWednesday
            if current == nil then current = hf.eq.gift.isWednesday end
            hf.previewWednesday = not current
            RenderPage()
        end)
        local x = 12
        for _, page in ipairs(pages) do
            local tab = PS.MakeBtn(hf, page.width, 24, page.title, "dark")
            tab:SetPoint("TOPLEFT", hf, "TOPLEFT", x, -43)
            x = x + page.width + 6
            hf.tabs[page.id] = tab
            WatchMouse(tab)
            tab:SetScript("OnClick", function()
                KeepOpen()
                hf.pinned = true
                SelectPage(page)
                RenderPage()
            end)
        end
        SelectPage(pages[1])
        hf.intro = PS.MakeText(hf, "R", 12)
        hf.intro:SetJustifyH("LEFT")
        if hf.intro.SetSpacing then hf.intro:SetSpacing(2) end
        hf.body = PS.MakeText(hf, "R", 11.5)
        hf.body:SetJustifyH("LEFT")
        hf.body:SetJustifyV("TOP")
        if hf.body.SetSpacing then hf.body:SetSpacing(1) end

        hf.foot = PS.MakeText(hf, "R", 11)
        hf.foot:SetPoint("BOTTOMLEFT", hf, "BOTTOMLEFT", 12, 8)
        hf.foot:SetPoint("BOTTOMRIGHT", hf, "BOTTOMRIGHT", -12, 8)
        hf.foot:SetJustifyH("LEFT")

        local function HideXPHelpOnParentClose()
            hf:Hide()
        end
        if AttuneParserFrame and AttuneParserFrame.HookScript then
            AttuneParserFrame:HookScript("OnHide", HideXPHelpOnParentClose)
        end
        if card and card.HookScript then
            card:HookScript("OnHide", HideXPHelpOnParentClose)
        end
        hf:SetScript("OnHide", function(self)
            KeepOpen()
            self.pinned = false
            self.previewWednesday = nil
            self.eq, self.px, self.attune, self.paragon = nil, nil, nil, nil
        end)
    end

    local function ShowXPHelp(anchor, pinMode)
        EnsureXPHelpFrame()
        KeepOpen()
        if not pinMode and hf:IsShown() then return end
        if pinMode then
            if hf:IsShown() and hf.pinned then
                hf.pinned = false
                hf:Hide()
                return
            end
            hf.pinned = true
        end
        local eq = AP:GetAttuneXPBonuses()
        local px = AP:GetParagonXPBreakdown(eq)
        UpdateXPHelp(eq, px, AP.FormatXPBonuses(eq, px))
        if not hf:IsShown() then
            hf:ClearAllPoints()
            local mainFr = AttuneParserFrame
            local scrRight = (UIParent and UIParent.GetRight and UIParent:GetRight()) or 1024
            local mainRight = (mainFr and mainFr.GetRight and mainFr:GetRight()) or 800
            local mainLeft = (mainFr and mainFr.GetLeft and mainFr:GetLeft()) or 0
            if mainFr and (scrRight - mainRight) >= 496 then
                hf:SetPoint("TOPLEFT", mainFr, "TOPRIGHT", 8, -28)
            elseif mainFr and mainLeft >= 496 then
                hf:SetPoint("TOPRIGHT", mainFr, "TOPLEFT", -8, -28)
            elseif mainFr then
                hf:SetPoint("TOPLEFT", mainFr, "TOPLEFT", 14, -34)
            else
                hf:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -8, 0)
            end
        end
        hf:Show()
        if type(hf.Raise) == "function" then pcall(hf.Raise, hf) end
    end
    xpHelpBtn:SetScript("OnEnter", function(self)
        ShowXPHelp(self, false)
    end)
    xpHelpBtn:SetScript("OnLeave", Leave)
    xpHelpBtn:SetScript("OnClick", function(self)
        ShowXPHelp(self, true)
    end)
    card._xpHelpBtn = xpHelpBtn
    return function(eq, px, attune, paragon)
        if hf and hf:IsShown() then UpdateXPHelp(eq, px, attune, paragon) end
    end
end

-- Вкладка 2: Обзор и Дары
local function BuildSummaryTab(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetAllPoints(parent)

    local function MakeCard(x, y, w, h, title)
        local c = CreateFrame("Frame", nil, box)
        c:SetPoint("TOPLEFT", box, "TOPLEFT", x, y)
        c:SetSize(w, h)
        c:SetBackdrop(BD_SOLID_1)
        c:SetBackdropColor(0.025, 0.030, 0.042, 0.36)
        c:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)
        local hd = PS.MakeText(c, "H", 13.5, "GameFontNormal")
        hd:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -8)
        hd:SetText("|cffffd200" .. title .. "|r")
        local dv = c:CreateTexture(nil, "ARTWORK")
        dv:SetTexture("Interface\\Buttons\\WHITE8X8")
        dv:SetVertexColor(0.62, 0.52, 0.28, 0.16)
        dv:SetHeight(1)
        dv:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -25)
        dv:SetPoint("TOPRIGHT", c, "TOPRIGHT", -10, -25)
        c.body = PS.MakeText(c, "R", 11.5)
        c.body:SetPoint("TOPLEFT", c, "TOPLEFT", 10, -31)
        c.body:SetPoint("BOTTOMRIGHT", c, "BOTTOMRIGHT", -10, 34)
        c.body:SetJustifyH("LEFT")
        c.body:SetJustifyV("TOP")
        if c.body.SetSpacing then c.body:SetSpacing(3.5) end
        return c
    end

    local c1 = MakeCard(0, 0, 368, 224, "Прогресс, Вехи и Талориан")
    if c1.body and c1.body.SetSpacing then c1.body:SetSpacing(2.0) end
    local c2 = MakeCard(376, 0, 368, 224, "Бонус дня, Опыт и Пыль")
    if c2.body and c2.body.SetSpacing then c2.body:SetSpacing(2.0) end
    local c3 = MakeCard(0, -232, 368, 212, "Доп. уровень, Спек и Помощники")
    local c4 = MakeCard(376, -232, 368, 212, "Бонусы статов от поглощения")
    if c4.body then
        c4.body:ClearAllPoints()
        c4.body:SetPoint("TOPLEFT", c4, "TOPLEFT", 10, -31)
        c4.body:SetPoint("BOTTOMRIGHT", c4, "BOTTOMRIGHT", -10, 8)
    end
    local statsCalcBtn = PS.MakeBtn(c4, 96, 18, "Расчёт", "gold")
    PS.AttachBtnIcon(statsCalcBtn, "ii_perks", "Interface\\Icons\\INV_Misc_Book_09", 12)
    statsCalcBtn:SetPoint("TOPRIGHT", c4, "TOPRIGHT", -8, -7)
    statsCalcBtn:SetScript("OnClick", function()
        if type(AP.ToggleStatsCalc) == "function" then
            AP:ToggleStatsCalc("summary")
        end
    end)
    statsCalcBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Калькулятор статов и множителей|r")
        GameTooltip:AddLine("Открывает полный разбор: чары слотов, перки, гильдия, Paragon, баффы и прогноз статов к бою по сложностям 0-4.", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("Быстрая команда: /ap stats", 0.55, 0.85, 1.0)
        GameTooltip:Show()
    end)
    statsCalcBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    c4._statsCalcBtn = statsCalcBtn
    box._c1 = c1
    box._c3 = c3
    box._c4 = c4

    local cardDefs = {
        { key = "blkSumCatalog", card = c1 },
        { key = "blkSumGiftsDust", card = c2 },
        { key = "blkSumParagonAuto", card = c3 },
        { key = "blkSumStats", card = c4 },
    }
    local emptyTxt = PS.MakeText(box, "R", 12)
    if emptyTxt.SetSpacing then emptyTxt:SetSpacing(3) end
    emptyTxt:SetPoint("CENTER", box, "CENTER", 0, 10)
    emptyTxt:SetText("|cff94a3b8Все карточки раздела «Обзор и Дары» скрыты.\nВключите нужные в Настройках или командой /ap blocks.|r")
    emptyTxt:Hide()

    function box.RelayoutCards()
        local vis = {}
        for _, item in ipairs(cardDefs) do
            local on = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled(item.key)
            if on then
                vis[#vis + 1] = item.card
                item.card:Show()
            else
                item.card:Hide()
            end
        end
        if #vis == 0 then
            emptyTxt:Show()
            return
        end
        emptyTxt:Hide()
        if #vis == 1 then
            local c = vis[1]
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
            c:SetSize(744, 300)
        elseif #vis == 2 then
            for idx, c in ipairs(vis) do
                c:ClearAllPoints()
                c:SetPoint("TOPLEFT", box, "TOPLEFT", (idx - 1) * 376, 0)
                c:SetSize(368, 340)
            end
        else
            for idx, c in ipairs(vis) do
                local col = (idx - 1) % 2
                local row = math.floor((idx - 1) / 2)
                c:ClearAllPoints()
                c:SetPoint("TOPLEFT", box, "TOPLEFT", col * 376, row == 0 and 0 or -232)
                c:SetSize(368, row == 0 and 224 or 212)
            end
        end
    end

    local UpdateXPHelp = SetupXPHelp(c2)
    box._c2 = c2
    box._c3 = c3

    local claimBtn2 = PS.MakeBtn(c1, 134, 22, "Вехи и награды", "dark")
    PS.AttachBtnIcon(claimBtn2, "ii_perks", "Interface\\Icons\\Achievement_General_StayClassy", 13)
    claimBtn2:SetPoint("BOTTOMLEFT", c1, "BOTTOMLEFT", 10, 6)
    if claimBtn2.RegisterForClicks then claimBtn2:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    claimBtn2:SetScript("OnClick", function(_, mouseBtn)
        local ms = AP:GetMilestonesSummary()
        if mouseBtn == "RightButton" or (ms.batchCount or 0) <= 0 then
            if type(AP.OpenMilestonesFrame) == "function" then
                AP:OpenMilestonesFrame()
            end
            return
        end
        local n = AP:ClaimAllMilestones()
        if n > 0 then
            AP.Chat("|cff40ff40[AttuneParser]|r Отправлено запросов на награды вех и разделов: " .. n)
        end
        AP.After(0.6, function() box.RefreshData() end, "ap_ui_claim2")
    end)
    claimBtn2:SetScript("OnEnter", function(self)
        local ms = AP:GetMilestonesSummary()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Вехи и награды разделов|r")
        if (ms.batchCount or 0) > 0 then
            GameTooltip:AddLine("ЛКМ: забрать все доступные награды (с учетом недельного лимита Эмблем льда).", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("ПКМ: открыть подробный список вех и закрытых разделов.", 0.65, 0.85, 1.0, true)
        else
            GameTooltip:AddLine("ЛКМ/ПКМ: открыть список вех поглощения, вех в титане и наград за разделы.", 0.9, 0.9, 0.9, true)
        end
        GameTooltip:Show()
    end)
    claimBtn2:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local scanBtn = PS.MakeBtn(c1, 146, 22, "Проверить вещи", "dark")
    PS.AttachBtnIcon(scanBtn, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", 13)
    scanBtn:SetPoint("LEFT", claimBtn2, "RIGHT", 6, 0)
    scanBtn:SetScript("OnClick", function()
        AP:InvalidateCaches(false)
        AP:StartBackgroundScan()
        box.RefreshData()
    end)
    scanBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Фоновая проверка базы вещей|r")
        GameTooltip:AddLine("Перепроверяет оставшиеся предметы из каталога, если их свойства еще не успели загрузиться.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    scanBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local syncBtn2 = PS.MakeBtn(c2, 134, 22, "Обновить данные", "dark")
    syncBtn2:SetPoint("BOTTOMLEFT", c2, "BOTTOMLEFT", 10, 6)
    syncBtn2:SetScript("OnClick", function()
        AP:RequestServerSync(true)
        AP.After(0.5, function() box.RefreshData() end, "ap_ui_sync2")
    end)

    local bagumBtn = PS.MakeBtn(c2, 174, 22, "Обмен ресурсов", "green")
    PS.AttachBtnIcon(bagumBtn, "ii_forge", "Interface\\Icons\\Trade_BlackSmithing", 13)
    bagumBtn:SetPoint("LEFT", syncBtn2, "RIGHT", 6, 0)
    bagumBtn:Hide()
    local offers = {
        [0] = "Героизм - Лёд", [1] = "Доблесть - Лёд", [2] = "Завоевание - Лёд",
        [3] = "Триумф - Лёд", [5] = "+1 Пылающая", [6] = "+1 Астральная",
    }
    local function ShowExchange(st)
        local kind, rate, fee = AP.Rules.QuickExchange(st)
        bagumBtn.kind, bagumBtn.rate, bagumBtn.fee = kind, rate, fee
        if not kind then bagumBtn:Hide() return end
        bagumBtn.label:SetText(offers[kind])
        bagumBtn:Show()
    end
    bagumBtn:SetScript("OnClick", function(self)
        local st = AP:GetForgeMaterialStock()
        local kind, rate, fee = AP.Rules.QuickExchange(st)
        if not kind or self.kind ~= kind or self.rate ~= rate or self.fee ~= fee then
            ShowExchange(st)
            return
        end
        AP:ExchangeBagum(0, kind, 1)
    end)
    bagumBtn:SetScript("OnEnter", function(self)
        local st = AP:GetForgeMaterialStock()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Быстрый обмен ресурсов|r")
        GameTooltip:AddLine("Учитываются только сумки. Четыре эмблемы одного вида дают одну эмблему льда.", 0.9, 0.9, 0.9, true)
        if st.bagumDustEnabled then
            GameTooltip:AddLine(string.format("Пыль %d:1 и %d:1. За один обмен пыли %s", st.rate1, st.rate2, AP.FormatGold(st.bagumFeeCopper)), 0.85, 0.85, 0.85)
        end
        GameTooltip:Show()
    end)
    bagumBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local openTalBtn = PS.MakeBtn(c3, 146, 22, "Открыть Талориана", "green")
    PS.AttachBtnIcon(openTalBtn, "hi_qnav_s", "Interface\\Icons\\Spell_Arcane_TeleportMoonglade", 13)
    openTalBtn:SetPoint("BOTTOMLEFT", c3, "BOTTOMLEFT", 10, 6)
    openTalBtn:SetScript("OnClick", function()
        AP:OpenTalorianUI()
    end)

    local paragonBtn = PS.MakeBtn(c3, 86, 18, "Парагон", "dark")
    PS.AttachBtnIcon(paragonBtn, "ii_perks", "Interface\\Icons\\Achievement_General_StayClassy", 12)
    paragonBtn:SetPoint("TOPRIGHT", c3, "TOPRIGHT", -8, -5)
    paragonBtn:SetScript("OnClick", function()
        local pui = rawget(_G, "ParagonUI")
        if pui and type(pui.Toggle) == "function" then
            pcall(pui.Toggle)
        end
    end)
    paragonBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Перки и Парагон|r")
        GameTooltip:AddLine("ЛКМ: открыть встроенное окно перков и доп. уровня.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    paragonBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    paragonBtn:Hide()
    c3._paragonBtn = paragonBtn

    local autoSwapBtn = PS.MakeBtn(c3, 164, 22, "Автопоглощение: ?", "dark")
    autoSwapBtn:SetPoint("BOTTOMRIGHT", c3, "BOTTOMRIGHT", -10, 6)
    autoSwapBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    autoSwapBtn:SetScript("OnClick", function(_, mBtn)
        local as = AP:GetAutoSwapSummary()
        if mBtn == "RightButton" then
            AP:SetAutoAbsorbBoE(not (as.boeAllowed == true))
        else
            AP:SetAutoAbsorb(not (as.on == true))
        end
        AP.After(0.25, function() box.RefreshData() end, "ap_ui_as_c3")
    end)
    autoSwapBtn:SetScript("OnEnter", function(self)
        local as = AP:GetAutoSwapSummary()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Автоматическое поглощение|r")
        GameTooltip:AddLine("ЛКМ: включить или выключить автоэкипировку для поглощения", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("ПКМ: разрешить не персональные (BoE) вещи (" .. (as.boeAllowed and "|cff40ff40да|r" or "|cffff8080нет|r") .. ")", 0.9, 0.9, 0.9)
        GameTooltip:Show()
    end)
    autoSwapBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    function box.RefreshData()
        if box.RelayoutCards then box.RelayoutCards() end
        local cat = AP:GetAccountCatalogSummary()
        local ms = AP:GetMilestonesSummary()
        local active, done, tot = AP:GetScanProgress()
        local hasPet, isSum = AP:HasTalorianPet()
        local talLoaded, talTtpOn, talBridgeOn, talOff = false, true, AP:IsTalorianBridgeActive(), (AP:GetSetting("talorianMode") == "off")
        if type(AP.GetTalorianStatus) == "function" then
            talLoaded, talTtpOn, talBridgeOn, talOff = AP:GetTalorianStatus()
        else
            talLoaded = (AP._talorianBridge ~= nil) or (type(rawget(_G, "TalorianTP")) == "table")
            talTtpOn = not (type(_G.TalorianTP_DB) == "table" and _G.TalorianTP_DB.enabled == false)
        end
        local petNote = isSum and " (призван)" or (hasPet and " (в коллекции)" or "")
        local talTxt = talOff and "|cff94a3b8Отключен в настройках|r"
            or (talBridgeOn and ("|cff40ff40Подключен|r" .. petNote))
            or ((talLoaded and not talTtpOn) and ("|cffffd200Выключен в настройках спутника|r" .. petNote))
            or (hasPet and "|cffffd200Питомец есть, модуль телепорта не загружен|r" or "|cff94a3b8Спутник не найден - автономный режим|r")
        local catLbl = cat.v2 and "Коллекция класса" or "Коллекция"

        local atzLine = ""
        if ms.atzOn then
            local capTag = (ms.capBlockedZone or 0) > 0 and (" |cfffbbf24(лимит: " .. ms.capBlockedZone .. ")|r") or ""
            atzLine = string.format("\nТитан: |cff2dd4bf%d|r  |  Лед (нед.): |cff38bdf8%d/%d|r%s",
                ms.titanDone or 0, ms.atzWeek or 0, ms.atzCap or 0, capTag)
        end
        local nextLine = ""
        if ms.nextNeed then
            nextLine = string.format("\nСлед. веха: %d (ост. %d)", ms.nextNeed, ms.nextRemain or 0)
            if ms.atzOn and ms.nextTitNeed then
                nextLine = nextLine .. string.format(" | Титан: %d", ms.nextTitNeed)
            end
        elseif ms.atzOn and ms.nextTitNeed then
            nextLine = string.format("\nСлед. веха в титане: %d (ост. %d)", ms.nextTitNeed, ms.nextTitRemain or 0)
        end
        c1.body:SetText(string.format(
            "%s  |cffffffff%d / %d|r (%d%%)\nАккаунт: |cff4ade80%d|r  |  Герой: |cff38bdf8%d|r\nВехи: |cffffffff%d|r  |  Наград ждет: %s%d|r%s%s\nБаза: %s (%d/%d)\nТалориан: %s",
            catLbl, cat.doneBase or 0, cat.totalBase or 0, cat.pctBase or 0,
            cat.acc or 0, cat.hero or 0,
            ms.done or 0,
            (ms.claimable or 0) > 0 and "|cff4ade80" or "|cff94a3b8", ms.claimable or 0,
            atzLine, nextLine,
            active and "идет" or "готова", done or 0, tot or 0,
            talTxt
        ))
        if (ms.batchCount or 0) > 0 then
            if claimBtn2.label then claimBtn2.label:SetText("Забрать (+" .. ms.batchCount .. ")") end
            PS.PaintBtn(claimBtn2, "green")
        else
            if claimBtn2.label then claimBtn2.label:SetText("Вехи и награды") end
            PS.PaintBtn(claimBtn2, "dark")
        end

        local g = AP:GetActiveDailyGift(false)
        local st = AP:GetForgeMaterialStock()
        local eq = AP:GetEquippedAttuneProgress(g)
        local px = AP:GetParagonXPBreakdown(eq)
        local craftFee = AP.FormatGold(st.bagumTitCostCopper)
        local rbNote = st.rbActive and string.format(" (Банк ресурсов: %d/%d)", st.rbUsed or 0, st.rbMax or 0) or ""
        local attune, paragon = AP.FormatXPBonuses(eq, px)
        UpdateXPHelp(eq, px, attune, paragon)
        local wlNote = ""
        if eq.worldLocked80 then
            local wlN = tonumber(eq.worldLocked80Count) or 0
            wlNote = (wlN > 0)
                and string.format(" |cffff9f43Без опыта за убийства в мире (%d).|r", wlN)
                or " |cffff9f43Есть вещи без опыта за убийства в мире.|r"
        end
        local eqLine = "|cff94a3b8Нет данных для расчёта оставшихся заданий.|r"
        if (eq.count or 0) > 0 then
            eqLine = (eq.guildKnown and string.format("До поглощения при этих бонусах. Обычных заданий %d или в подземельях %d.",
                eq.questsToFinishAllNormal, eq.questsToFinishAllDungeon) or "Ждём данные о бонусе гильдии.") .. wlNote
        end
        local reward = eq.guildKnown and ("За обычное задание до |cff4ade80" .. eq.normalXP .. "|r опыта каждой вещи") or "Поглощение"
        local daily = g.active and ("|cffa855f7" .. (g.name or "Бонус") .. "|r (до смены дня " .. (g.remText or "?") .. ")") or "|cff94a3b8нет|r"
        local desc = (g.desc and g.desc ~= "") and ("\n|cffb0a080" .. g.desc .. "|r") or ""
        local resources = string.format(
            "Пыль в сумках%s%s\n  Мерц. |cffc084fc%d|r (+%d Пыл.) | Пыл. |cffff8000%d|r (+%d Астр.) | Астр. |cff38bdf8%d|r\n  На Титан: |cff4ade80%d|r (%s) | Сундуки: %d | Лед: %d (+%d)\n%s",
            st.bagumDustEnabled and string.format(" (%d:1, %d:1)", st.rate1, st.rate2) or "", rbNote,
            st.dustEpic or 0, st.epicToLeg or 0, st.dustLeg or 0, st.legToTit or 0,
            st.dustTit or 0, st.totalTitPotential or 0, craftFee,
            st.titanBoxes or 0, st.frostEmblem or 0, st.frostFromLowerEmblems or 0,
            eqLine
        )
        local dailyLine = "Бонус дня: " .. daily
        c2.body:SetText(table.concat({ dailyLine .. desc, reward .. " (" .. attune .. ")",
            "|cff38bdf8Парагон за убийства|r. " .. paragon, resources }, "\n"))
        -- Full bonus lists are also available in the help window if the card is too short.
        if c2.body.GetStringHeight and c2.body:GetStringHeight() > c2:GetHeight() - 65 then
            local short = px.paragonMapXP == 0 and "В этой зоне Парагон за убийства не идёт."
                or "Бонусы Парагона смотрите в окне «" .. xpHelpTitle .. "»."
            c2.body:SetText(table.concat({ dailyLine, eq.guildKnown and reward or "Поглощение. Ждём бонус гильдии.", short, resources }, "\n"))
        end
        ShowExchange(st)

        local par = AP:GetParagonInfo()
        local sp = AP:GetPlayerSpecInfo()
        local as = AP:GetAutoSwapSummary()
        local dsp = (type(AP.GetDisperseSummary) == "function") and AP:GetDisperseSummary() or {}
        local vt = (type(AP.GetMPlusVaultSummary) == "function") and AP:GetMPlusVaultSummary() or {}
        local mk = (type(AP.GetMKeySummary) == "function") and AP:GetMKeySummary() or { loaded = false }
        local vStr = (vt.quick == 1) and "|cff40ff40Награда!|r" or ((vt.quick == 2) and "получено" or "ожидание")
        if mk.loaded then
            local slot = AP.FormatKeySlot(mk, true)
            if slot then vStr = vStr .. " | " .. slot end
            if mk.chest then vStr = vStr .. " | |cff40ff40Сундук за забег!|r" end
        end
        c3.body:SetText(string.format(
            "Доп. уровень: |cfffbbf24ур. %d|r (%d / %d, %d%%)\nСпециализация: |cff38bdf8%s|r%s\nАвтопоглощение: %s  |  Вещи BoE: %s\nАвторазбор и продажа: %s  |  Черный список: |cfffbbf24%d|r\nРасщепление: навык %d  |  Осколки: %d  |  M+: %s",
            par.level or 0, par.curXP or 0, par.maxXP or 0, par.pct or 0,
            sp.specName or "?", sp.isCustomLegion and " [Legion]" or "",
            as.on == true and "|cff40ff40ВКЛ|r" or (as.on == false and "|cffff6060ВЫКЛ|r" or "|cff94a3b8?|r"),
            as.boeAllowed == true and "|cff40ff40Да|r" or "|cff94a3b8Нет|r",
            as.unlocked and (as.active and "|cff40ff40ВКЛ|r" or "|cffffd200Выкл|r") or "|cff94a3b8Замок|r",
            as.blacklistCount or 0,
            dsp.skill or 0, dsp.activeShards or 0, vStr
        ))
        local pui = rawget(_G, "ParagonUI")
        if pui and type(pui.Toggle) == "function" then
            paragonBtn:Show()
        else
            paragonBtn:Hide()
        end
        autoSwapBtn.label:SetText("Автопоглощение: " .. (as.on == true and "|cff40ff40ВКЛ|r" or "|cffff8080ВЫКЛ|r"))
        PS.PaintBtn(autoSwapBtn, as.on == true and "green" or "dark")
        if talBridgeOn or talLoaded then
            openTalBtn:Show()
        else
            openTalBtn:Hide()
        end

        local acct = AP:GetAbsorbedAccountStats()
        local lines = {}
        local stTbl = acct.statsTotal or {}
        for _, sid in ipairs(acct.statOrder or {}) do
            local val = stTbl[sid]
            if val and val > 0 then
                local sNm = (acct.statNameFn and acct.statNameFn(sid)) or STAT_NAMES[sid] or ("Стат #" .. sid)
                table.insert(lines, string.format("%s: |cff40ff40+%d|r", tostring(sNm), val))
            end
        end
        if #lines == 0 then
            c4.body:SetText("|cff94a3b8Статы еще загружаются с сервера.\nНажмите «Обновить данные» чуть ниже.|r")
        else
            local out = {}
            for i = 1, math.min(20, #lines), 2 do
                local l1 = lines[i]
                local l2 = lines[i + 1]
                if l2 then
                    table.insert(out, l1 .. "   |   " .. l2)
                else
                    table.insert(out, l1)
                end
            end
            c4.body:SetText(table.concat(out, "\n"))
        end
    end

    return box
end

-- Вкладка 3: Сумки и Ковка (сумки, банк, надетые, сборщик, гильдбанк + ЧС)
local function BuildBagsTab(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetAllPoints(parent)
    box.filterWhere = "all"
    box.hideBlacklist = false
    box.rows = {}
    box.data = {}

    local topBar = CreateTabTopBar(box, 32)

    local wBtns = {}
    local storage = rawget(_G, "PRIME_PetLoot")
    local canOpenStorage = storage and type(storage.Open) == "function"
    local filters = {
        { key = "all", label = "Все", w = 40, tip = "Все непоглощенные и недокованные вещи из всех источников." },
        { key = "bag", label = "Сумки", w = 54, tip = "Предметы, лежащие сейчас в ваших сумках." },
        { key = "petloot", label = "Сборщик", w = 66, tip = "Вещи Кладбоши, которые персонаж может поглотить или улучшить. В список попадают просмотренные стопки." },
        { key = "itembank", label = "Банк вещей", w = 84, tip = "Вещи в серверном Банке вещей (Дополнительный банк)." },
        { key = "equip", label = "Надетые", w = 64, tip = "Надетая сейчас экипировка, которая еще качается." },
        { key = "bank", label = "Банк", w = 48, tip = "Вещи из вашего личного банковского хранилища." },
        { key = "guild", label = "Гильдбанк", w = 74, tip = "Подходящие вещи, доступные в банке гильдии." },
    }
    local wx = 6
    for _, fl in ipairs(filters) do
        local bw = fl.w
        local b = PS.MakeBtn(topBar, bw, 22, fl.label, "dark")
        PS.StyleTab(b, "dark")
        b:SetPoint("LEFT", topBar, "LEFT", wx, 0)
        wx = wx + bw + 4
        local canOpen = fl.key == "petloot" and canOpenStorage
        if canOpen then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
        b:SetScript("OnClick", function(_, mouseButton)
            if canOpen and mouseButton == "RightButton" then
                AP:OpenPetLootStorage()
                return
            end
            box.filterWhere = fl.key
            if fl.key == "guild" then AP:SyncGuildBankForge()
            elseif fl.key == "petloot" then AP:RequestPetLootState()
            elseif fl.key == "itembank" and type(AP.RequestWhereItemsSync) == "function" then AP:RequestWhereItemsSync() end
            box.RefreshData()
        end)
        if fl.tip then
            b:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                GameTooltip:SetText("|cffffd200" .. fl.label .. "|r")
                GameTooltip:AddLine(fl.tip, 0.9, 0.9, 0.9, true)
                if canOpen then GameTooltip:AddLine("ПКМ открывает хранилище Кладбоши.", 0.4, 1, 0.55) end
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        wBtns[fl.key] = b
    end

    local blBtn = PS.MakeBtn(topBar, 86, 22, "Скрыть ЧС", "dark")
    PS.StylePill(blBtn, "dark")
    blBtn:SetPoint("LEFT", wx + 4, 0)
    blBtn:SetScript("OnClick", function()
        box.hideBlacklist = not box.hideBlacklist
        box.RefreshData()
    end)
    blBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("|cffffd200Фильтр черного списка (ЧС)|r")
        GameTooltip:AddLine("Вещи в черном списке не надеваются и не продаются автоматически.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    blBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local refBtn = PS.MakeBtn(topBar, 74, 22, "Обновить", "dark")
    refBtn:SetPoint("RIGHT", topBar, "RIGHT", -6, 0)
    refBtn:SetScript("OnClick", function()
        AP:RequestPetLootState()
        AP:SyncGuildBankForge()
        if type(AP.RequestWhereItemsSync) == "function" then AP:RequestWhereItemsSync() end
        box.RefreshData()
    end)

    local listBox = CreateFrame("Frame", nil, box)
    listBox:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, -4)
    listBox:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 74)
    listBox:SetBackdrop(BD_SOLID_1)
    listBox:SetBackdropColor(0.022, 0.026, 0.036, 0.24)
    listBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local sparseHint = PS.MakeText(listBox, "R", 11.5)
    sparseHint:SetPoint("BOTTOMLEFT", listBox, "BOTTOMLEFT", 16, 42)
    sparseHint:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -24, 42)
    sparseHint:SetJustifyH("CENTER")
    sparseHint:Hide()

    local bagsResetBtn = PS.MakeBtn(listBox, 136, 22, "Показать все", "dark")
    bagsResetBtn:SetPoint("TOP", sparseHint, "BOTTOM", 0, -6)
    bagsResetBtn:SetScript("OnClick", function()
        box.filterWhere = "all"
        box.hideBlacklist = false
        box.RefreshData()
    end)
    bagsResetBtn:Hide()

    local actBar = CreateFrame("Frame", nil, box)
    actBar:SetPoint("TOPLEFT", listBox, "BOTTOMLEFT", 0, -4)
    actBar:SetPoint("TOPRIGHT", listBox, "BOTTOMRIGHT", 0, -4)
    actBar:SetHeight(54)

    local sweepBtn = PS.MakeBtn(actBar, 174, 22, "Разобрать и продать", "dark")
    sweepBtn:SetPoint("TOPLEFT", actBar, "TOPLEFT", 0, 0)
    sweepBtn:SetScript("OnClick", function() AP:PromptSweepAbsorbed() end)
    sweepBtn:SetScript("OnEnter", function(self)
        local as = AP:GetAutoSwapSummary()
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Разбор вещей и продажа хлама|r")
        if as.unlocked then
            GameTooltip:AddLine("Проверьте фильтры. Защитите нужные вещи замком. Для разбора сервер проверяет поглощение именно этого суффикса.", 0.9, 0.9, 0.9, true)
        else
            GameTooltip:AddLine("Требует разблокировку авторазбора на аккаунте.", 1, 0.5, 0.5, true)
        end
        GameTooltip:Show()
    end)
    sweepBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local junkBtn = PS.MakeBtn(actBar, 182, 22, "Расщепить лишний лут", "dark")
    junkBtn:SetPoint("LEFT", sweepBtn, "RIGHT", 8, 0)
    junkBtn:SetScript("OnClick", function()
        if AP.petLootJunk and AP.petLootJunk.running then
            AP:StopPetLootJunk()
        else
            AP:ScanPetLootJunk()
        end
    end)
    junkBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Сборщик: расщепление лишнего|r")
        GameTooltip:AddLine("Сначала Кладбоша покажет, сколько вещей подходит. Учитываются раздел и фильтр в его окне, а также ваш навык расщепления. Проверьте выбор перед подтверждением.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    junkBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local rbIbBtn = PS.MakeBtn(actBar, 182, 22, "Банки ресурсов / вещей", "dark")
    rbIbBtn:SetPoint("LEFT", junkBtn, "RIGHT", 8, 0)
    rbIbBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    rbIbBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            if type(AP.OpenItemBank) == "function" then AP:OpenItemBank() end
        else
            if type(AP.DepositAllResources) == "function" then AP:DepositAllResources(0) end
        end
    end)

    do
        local ad = actBar:CreateTexture(nil, "ARTWORK")
        ad:SetTexture("Interface\\Buttons\\WHITE8X8")
        ad:SetVertexColor(0.55, 0.48, 0.30, 0.14)
        ad:SetHeight(1)
        ad:SetPoint("TOPLEFT", actBar, "TOPLEFT", 2, -25)
        ad:SetPoint("TOPRIGHT", actBar, "TOPRIGHT", -2, -25)
    end

    local autoTabBtn = PS.MakeBtn(actBar, 196, 21, "Автопоглощение: ?", "dark")
    PS.StylePill(autoTabBtn, "dark")
    autoTabBtn:SetPoint("TOPLEFT", actBar, "TOPLEFT", 0, -30)
    autoTabBtn:SetScript("OnClick", function()
        local as = AP:GetAutoSwapSummary()
        AP:SetAutoAbsorb(not (as.on == true))
        AP.After(0.25, function() box.RefreshData() end, "ap_ui_as_bags")
    end)

    local ibAutoBtn = PS.MakeBtn(actBar, 226, 21, "Автонадевание из банка: ?", "dark")
    PS.StylePill(ibAutoBtn, "dark")
    ibAutoBtn:SetPoint("LEFT", autoTabBtn, "RIGHT", 8, 0)
    ibAutoBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibAutoBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            if type(AP.RunItemBankAutoEquip) == "function" then
                AP:RunItemBankAutoEquip(true)
            end
        else
            if type(AP.SetItemBankAutoEquip) == "function" then
                AP:SetItemBankAutoEquip(not (AP:GetSetting("ibAutoEquip") == true))
            else
                AP:SetSetting("ibAutoEquip", not (AP:GetSetting("ibAutoEquip") == true))
            end
        end
        AP.After(0.2, function() box.RefreshData() end, "ap_ui_ib_auto")
    end)
    ibAutoBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Автонадевание из Банка вещей|r")
        GameTooltip:AddLine("ЛКМ: вкл/выкл автонадевание непоглощенных вещей из Банка вещей (работает и в бою, пауза 15с после ручного обмена).", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("ПКМ: надеть 1 подходящую вещь из Банка вещей прямо сейчас.", 0.4, 1.0, 0.4, true)
        if type(AP.GetItemBankEquipSummary) == "function" then
            local sum = AP:GetItemBankEquipSummary(true)
            GameTooltip:AddLine(string.format("В Банке вещей: %d шт. | Подходящих сейчас: %d", sum.itemCount or 0, sum.eligibleCount or 0), 0.7, 0.85, 1.0, true)
        end
        GameTooltip:Show()
    end)
    ibAutoBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local ibPutBtn = PS.MakeBtn(actBar, 206, 21, "Автосклад в банк: ?", "dark")
    PS.StylePill(ibPutBtn, "dark")
    ibPutBtn:SetPoint("LEFT", ibAutoBtn, "RIGHT", 8, 0)
    ibPutBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    ibPutBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            if type(AP.RunItemBankAutoPut) == "function" then
                AP:RunItemBankAutoPut(true)
            end
        elseif IsShiftKeyDown and IsShiftKeyDown() and type(AP.CycleItemBankPutMode) == "function" then
            AP:CycleItemBankPutMode()
        else
            if type(AP.SetItemBankAutoPut) == "function" then
                AP:SetItemBankAutoPut(not (AP:GetSetting("ibAutoPut") == true))
            else
                AP:SetSetting("ibAutoPut", not (AP:GetSetting("ibAutoPut") == true))
            end
        end
        AP.After(0.2, function() box.RefreshData() end, "ap_ui_ib_put")
    end)
    ibPutBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Автосклад в Банк вещей|r")
        GameTooltip:AddLine("ЛКМ: вкл/выкл автоперенос в Банк вещей (оставляет вещи до ковки и продажи).", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("Shift+ЛКМ: сменить режим | ПКМ: положить 1 вещь сейчас.", 0.4, 1.0, 0.4, true)
        if type(AP.GetItemBankPutSummary) == "function" then
            local ps = AP:GetItemBankPutSummary(true)
            GameTooltip:AddLine(string.format("Режим: %s | Готово к переносу: %d | Оставлено на улучшение: %d", tostring(ps.modeLabel or "?"), ps.eligibleCount or 0, ps.keptUpgrade or 0), 0.7, 0.85, 1.0, true)
        end
        GameTooltip:Show()
    end)
    ibPutBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rbIbBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Банк ресурсов и Банк вещей|r")
        GameTooltip:AddLine("ЛКМ: сдать все ресурсы из сумок в Банк ресурсов.", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine("ПКМ: открыть окно Банка вещей (/ibank).", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    rbIbBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local foot = PS.MakeText(box, "R", 11)
    foot:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 4, 2)
    foot:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -4, 2)
    foot:SetJustifyH("LEFT")

    local VIS = 10
    local ROW_H = 29
    local sf = PS.AttachScroll(listBox, VIS * ROW_H, ROW_H, VIS, function() box.RenderRows() end)
    sf:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
    sf:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -4, 4)
    box.sf = sf

    for i = 1, VIS do
        local r = CreateFrame("Button", nil, sf)
        r:SetHeight(ROW_H - 2)
        r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * ROW_H)
        r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", -16, -(i - 1) * ROW_H)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        PS.StyleScrollRow(r, (i % 2) == 1)

        r.icBox = CreateFrame("Frame", nil, r)
        r.icBox:SetSize(22, 22)
        r.icBox:SetPoint("LEFT", r, "LEFT", 6, 0)
        PS.StyleBox(r.icBox, 0.75, false)

        r.ic = r.icBox:CreateTexture(nil, "ARTWORK")
        r.ic:SetPoint("TOPLEFT", 2, -2)
        r.ic:SetPoint("BOTTOMRIGHT", -2, 2)
        r.ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.ic:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")

        r.nameTxt = PS.MakeText(r, "B", 12.5)
        r.nameTxt:SetPoint("LEFT", r.icBox, "RIGHT", 7, 0)
        r.nameTxt:SetSize(292, 16)
        r.nameTxt:SetJustifyH("LEFT")
        if r.nameTxt.SetWordWrap then r.nameTxt:SetWordWrap(false) end

        r.locTxt = PS.MakeText(r, "R", 11.5)
        r.locTxt:SetPoint("LEFT", r.nameTxt, "RIGHT", 6, 0)
        r.locTxt:SetSize(84, 16)
        r.locTxt:SetJustifyH("LEFT")
        if r.locTxt.SetWordWrap then r.locTxt:SetWordWrap(false) end

        r.tierTxt = PS.MakeText(r, "R", 11.5)
        r.tierTxt:SetPoint("LEFT", r.locTxt, "RIGHT", 6, 0)
        r.tierTxt:SetSize(166, 16)
        r.tierTxt:SetJustifyH("LEFT")
        if r.tierTxt.SetWordWrap then r.tierTxt:SetWordWrap(false) end

        r.statTxt = PS.MakeText(r, "B", 12)
        r.statTxt:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.statTxt:SetSize(88, 16)
        r.statTxt:SetJustifyH("RIGHT")
        if r.statTxt.SetWordWrap then r.statTxt:SetWordWrap(false) end

        r:SetScript("OnClick", function(self, mBtn)
            local it = self._item
            if not it then return end
            if mBtn == "RightButton" then
                if AP:ToggleItemBlacklist(it.itemId, it.instanceTier) then
                    AP.After(0.25, function() box.RefreshData() end, "ap_ui_bl_ref")
                end
                return
            end
            if IsAltKeyDown and IsAltKeyDown() and it.where == "petloot" and it.dbId then
                if AP:TakePetLootItem(it.dbId, it.count, it.itemId) then
                    AP.Chat("|cff40ff40[AttuneParser]|r Запрошено забрать из Сборщика: " .. tostring(it.name or it.itemId))
                end
                return
            elseif IsAltKeyDown and IsAltKeyDown() and it.where == "itembank" and it.guid then
                if type(AP.TakeItemBankItem) == "function" and AP:TakeItemBankItem(it.guid) then
                    AP.Chat("|cff40ff40[AttuneParser]|r Запрошено забрать из Банка вещей: " .. tostring(it.name or it.itemId))
                end
                return
            end
            if (IsControlKeyDown() or IsShiftKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK"))) and it.itemId then
                AP:InsertItemLink(it.itemId, it.link or it.sfx, it.name, it.quality)
                return
            elseif it.primaryZone and it.primaryZone > 0 and AP:IsZoneInstance(it.primaryZone) and type(AP.OpenInstanceItems) == "function" then
                AP:OpenInstanceItems(it.primaryZone, it.zoneName, {
                    itemId = it.itemId,
                    itemName = it.name,
                    status = "all",
                })
            end
        end)

        r:SetScript("OnEnter", function(self)
            local it = self._item
            if not it then return end
            local isInst = (it.primaryZone and it.primaryZone > 0 and AP:IsZoneInstance(it.primaryZone)) and true or false
            local petHint = (it.where == "petloot" and it.dbId) and " | Alt+ЛКМ: забрать в сумку" or ((it.where == "itembank" and it.guid) and " | Alt+ЛКМ: забрать из Банка вещей" or "")
            local blHint = " | ПКМ: скрыть в ЧС"
            local exLine = it.needsForgeUpgrade
                and string.format("В наличии (%s): тир %s | нужна ковка до 90%% (ост. +%d стат)",
                    FormatLocation(it.where), it.instanceTierName or "?", it.remainStats or 0)
                or string.format("В наличии (%s): тир %s -> +%d%% (+%d стат сейчас)",
                    FormatLocation(it.where), it.instanceTierName or "?", it.gainNowPct or 0, it.gainNowStats or 0)
            PS.AnchorSideTooltip(GameTooltip, self, mainFrame)
            AP:BuildItemTooltip(GameTooltip, it.itemId, {
                sfx = it.sfx,
                link = it.link,
                name = it.name,
                quality = it.quality,
                tier = it.instanceTier,
                zoneId = it.primaryZone,
                extraLine = exLine,
                hint = isInst
                    and ("|cff94a3b8ЛКМ: Вещи инста | Shift+ЛКМ: в чат | Ctrl+ЛКМ: примерить" .. petHint .. blHint .. "|r")
                    or ("|cff94a3b8Shift+ЛКМ: в чат | Ctrl+ЛКМ: примерить" .. petHint .. blHint .. "|r"),
            })
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)

        box.rows[i] = r
    end

    function box.RenderRows()
        local off = sf.offset or 0
        for i = 1, VIS do
            local r = box.rows[i]
            local it = box.data[off + i]
            if not it then
                r._item = nil
                r:Hide()
            else
                r._item = it
                r:Show()
                if r.ic then
                    local tex = (it.itemId and type(GetItemIcon) == "function" and GetItemIcon(it.itemId))
                        or (it.link and type(GetItemInfo) == "function" and select(10, GetItemInfo(it.link)))
                        or (it.itemId and type(GetItemInfo) == "function" and select(10, GetItemInfo(it.itemId)))
                        or "Interface\\Icons\\INV_Misc_QuestionMark"
                    r.ic:SetTexture(tex)
                end
                if r.icBox and ITEM_QUALITY_COLORS then
                    local qc = ITEM_QUALITY_COLORS[it.quality or 2]
                    if qc then
                        r.icBox:SetBackdropBorderColor(qc.r, qc.g, qc.b, 0.52)
                    else
                        r.icBox:SetBackdropBorderColor(0.45, 0.40, 0.30, 0.35)
                    end
                end
                r.locTxt:SetText(FormatLocation(it.where))
                local dTag = (AP.GetItemDiffTag and it.primaryZone) and AP:GetItemDiffTag(it.itemId, it.primaryZone, it.diffMask, false) or ""
                local dStr = (dTag ~= "") and ("|cff94a3b8[" .. dTag .. "]|r ") or ""
                local bl = it.isBlacklisted and " |cffff5050[ЧС]|r" or ""
                r.nameTxt:SetText(dStr .. ShortItemLink(it.itemId, it.name, it.quality) .. bl)
                if it.needsForgeUpgrade then
                    r.tierTxt:SetText(string.format("%s | %d%% -> |cffffd200ковка|r", it.instanceTierName or "?", it.curPct or 0))
                    r.statTxt:SetText("|cffffd200+" .. (it.remainStats or 0) .. " пот.|r")
                else
                    r.tierTxt:SetText(string.format("%s -> |cff40ff40+%d%%|r", it.instanceTierName or "?", it.gainNowPct or 0))
                    r.statTxt:SetText("|cff40ff40+" .. (it.gainNowStats or 0) .. " стат|r")
                end
            end
        end
    end

    function box.RefreshData()
        local actOn = (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled("blkBagsActions")
        listBox:ClearAllPoints()
        listBox:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, -6)
        if actOn then
            listBox:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 74)
            actBar:Show()
        else
            listBox:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 18)
            actBar:Hide()
        end

        for k, b in pairs(wBtns) do
            PS.PaintBtn(b, (box.filterWhere == k) and "gold" or "dark")
        end
        PS.PaintBtn(blBtn, box.hideBlacklist and "green" or "dark")

        local cands = AP:GetOwnedUpgradeCandidates(nil, true)
        local filtered = {}
        local readyCnt, forgeCnt, totGain, totForge, petCnt, blCnt = 0, 0, 0, 0, 0, 0
        for _, it in ipairs(cands) do
            local isMk = (AP.IsMorKelItem and AP:IsMorKelItem(it.itemId)) or (AP.MORKEL_ITEMS and AP.MORKEL_ITEMS[it.itemId])
            if not isMk then
                if it.where == "petloot" then petCnt = petCnt + 1 end
                if it.isBlacklisted then blCnt = blCnt + 1 end
                local wOk = (box.filterWhere == "all") or ((it.where or "bag") == box.filterWhere)
                local bOk = (not box.hideBlacklist) or (not it.isBlacklisted)
                if wOk and bOk then
                    table.insert(filtered, it)
                    if it.needsForgeUpgrade then
                        forgeCnt = forgeCnt + 1
                        totForge = totForge + (it.remainStats or 0)
                    else
                        readyCnt = readyCnt + 1
                        totGain = totGain + (it.gainNowStats or 0)
                    end
                end
            end
        end
        box.data = filtered
        sf:SetTotal(#filtered, true)
        local pet = AP.petLootState
        local petView = box.filterWhere == "petloot"
        local coverage
        if pet and pet.loaded and not pet.invalid then
            coverage = string.format("Проверено стопок %d из %d", pet.known or 0, pet.count)
        end
        local petHint
        if petView then
            if not coverage then
                petHint = "Пока нет данных о содержимом хранилища Кладбоши."
            elseif pet.count == 0 then
                petHint = "Хранилище Кладбоши пусто."
            elseif (pet.known or 0) < pet.count then
                petHint = canOpenStorage and "Нажмите ПКМ на «Сборщик» и пролистайте страницы без фильтров."
                    or "Откройте хранилище Кладбоши и пролистайте страницы без фильтров."
            elseif #filtered == 0 then
                petHint = box.hideBlacklist and "По выбранным фильтрам подходящих вещей нет."
                    or "У Кладбоши нет вещей, которые этот персонаж может поглотить или улучшить."
            end
        end
        if sparseHint then
            if petView and #filtered <= 4 then
                sparseHint:SetText(petHint or "")
                if petHint then sparseHint:Show() else sparseHint:Hide() end
                if box.hideBlacklist then bagsResetBtn:Show() else bagsResetBtn:Hide() end
            elseif #filtered == 0 then
                sparseHint:SetText("|cff94a3b8Подходящих вещей по выбранному фильтру сейчас нет.|r")
                sparseHint:Show()
                if bagsResetBtn then
                    if box.filterWhere ~= "all" or box.hideBlacklist then bagsResetBtn:Show() else bagsResetBtn:Hide() end
                end
            elseif #filtered <= 4 then
                sparseHint:SetText("|cff64748bПоказано " .. #filtered .. " шт. Откройте «Банк» или «Сборщик» для просмотра остальных запасов.|r")
                sparseHint:Show()
                if bagsResetBtn then bagsResetBtn:Hide() end
            else
                sparseHint:Hide()
                if bagsResetBtn then bagsResetBtn:Hide() end
            end
        end
        local as = AP:GetAutoSwapSummary()
        PS.PaintBtn(sweepBtn, as.unlocked and "dark" or "gray")
        sweepBtn.label:SetText(as.unlocked and "Разобрать и продать" or "Авторазбор закрыт")
        local junk = AP.petLootJunk
        local jRun = junk and junk.running
        if junk and junk.busy and (not jRun or junk.stopping) then
            PS.PaintBtn(junkBtn, "gray")
            junkBtn.label:SetText(junk.stopping and "Останавливаем..." or "Идёт расщепление...")
        elseif jRun then
            PS.PaintBtn(junkBtn, "red")
            junkBtn.label:SetText(string.format("Стоп %d/%d", jRun[1] or 0, jRun[2] or 0))
        elseif AP:CanPetLootJunk() then
            PS.PaintBtn(junkBtn, "green")
            junkBtn.label:SetText("Расщепить лишний лут")
        else
            PS.PaintBtn(junkBtn, "gray")
            junkBtn.label:SetText("Расщепить лишний лут")
        end
        PS.PaintBtn(autoTabBtn, as.on == true and "green" or "dark")
        autoTabBtn.label:SetText("Автопоглощение: " .. (as.on == true and "|cff4ade80ВКЛ|r" or "|cff94a3b8ВЫКЛ|r"))
        local ibOn = (AP:GetSetting("ibAutoEquip") == true)
        PS.PaintBtn(ibAutoBtn, ibOn and "green" or "dark")
        ibAutoBtn.label:SetText("Автонадевание из банка: " .. (ibOn and "|cff4ade80ВКЛ|r" or "|cff94a3b8ВЫКЛ|r"))
        local putOn = (AP:GetSetting("ibAutoPut") == true)
        PS.PaintBtn(ibPutBtn, putOn and "green" or "dark")
        ibPutBtn.label:SetText("Автосклад в банк: " .. (putOn and "|cff4ade80ВКЛ|r" or "|cff94a3b8ВЫКЛ|r"))
        local collector = "У Кладбоши подходит " .. petCnt
        if petView and coverage then collector = coverage .. "  |  Подходит " .. #filtered end
        foot:SetText(string.format("|cff94a3b8Надеть сейчас: |cff4ade80%d|r|cff94a3b8 (+%d стат)  |  Ковка: |cfffbbf24%d|r|cff94a3b8  |  %s  |  ЧС: %d|r  |cff64748b(ЛКМ: Вещи инста | ПКМ: в ЧС)|r",
            readyCnt, totGain, forgeCnt, collector, blCnt))
    end

    return box
end

-- Вкладка 4: Сеты T9 / T10 (отслеживание поглощения и ковки по ролям и уровням)
local function BuildSetsTab(parent)
    local box = CreateFrame("Frame", nil, parent)
    box:SetAllPoints(parent)
    box.tierFilter = "ALL"
    box.classFilter = "HERO"
    box.onlyIncomplete = false
    box.selectedKey = nil
    box.groups = {}
    box.slots = {}

    local topBar = CreateTabTopBar(box, 32)

    local tBtns = {}
    local tDefs = {
        { key = "ALL", label = "Все", w = 40 },
        { key = "T9", label = "T9", w = 40 },
        { key = "T10", label = "T10", w = 44 },
    }
    local tx = 6
    for _, td in ipairs(tDefs) do
        local b = PS.MakeBtn(topBar, td.w, 22, td.label, "dark")
        PS.StyleTab(b, "dark")
        b:SetPoint("LEFT", topBar, "LEFT", tx, 0)
        tx = tx + td.w + 4
        b:SetScript("OnClick", function()
            box.tierFilter = td.key
            box.RefreshData()
        end)
        tBtns[td.key] = b
    end

    local incBtn = PS.MakeBtn(topBar, 92, 22, "Скрыть 90%", "dark")
    incBtn:SetPoint("LEFT", topBar, "LEFT", tx + 4, 0)
    incBtn:SetScript("OnClick", function()
        box.onlyIncomplete = not box.onlyIncomplete
        box.RefreshData()
    end)

    local clsBtn = PS.MakeBtn(topBar, 102, 22, "Мой класс", "dark")
    clsBtn:SetPoint("LEFT", incBtn, "RIGHT", 6, 0)
    clsBtn:SetScript("OnClick", function()
        box.classFilter = (box.classFilter == "HERO") and "ALL" or "HERO"
        box.RefreshData()
    end)

    local refBtn = PS.MakeBtn(topBar, 74, 22, "Обновить", "dark")
    refBtn:SetPoint("RIGHT", topBar, "RIGHT", -6, 0)
    refBtn:SetScript("OnClick", function()
        if type(AP.RequestWhereItemsSync) == "function" then AP:RequestWhereItemsSync() end
        box.RefreshData()
    end)

    local warmBtn = PS.MakeBtn(topBar, 114, 22, "Прогреть кэш", "dark")
    warmBtn:SetPoint("RIGHT", refBtn, "LEFT", -6, 0)
    warmBtn:SetScript("OnClick", function()
        if type(AP.WarmMorKelSetsCache) == "function" then
            local n = AP:WarmMorKelSetsCache({
                tierFilter = box.tierFilter,
                classFilter = box.classFilter,
                onlyIncomplete = box.onlyIncomplete,
            })
            if n == 0 and DEFAULT_CHAT_FRAME then
                AP.Print("Все вещи выбранных комплектов уже в кэше.")
            end
            box.RefreshData()
        end
    end)

    local leftPane = CreateFrame("Frame", nil, box)
    leftPane:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, -4)
    leftPane:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 24)
    leftPane:SetWidth(272)
    leftPane:SetBackdrop(BD_SOLID_1)
    leftPane:SetBackdropColor(0.022, 0.026, 0.036, 0.28)
    leftPane:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local rightPane = CreateFrame("Frame", nil, box)
    rightPane:SetPoint("TOPLEFT", leftPane, "TOPRIGHT", 8, 0)
    rightPane:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 24)
    rightPane:SetBackdrop(BD_SOLID_1)
    rightPane:SetBackdropColor(0.022, 0.026, 0.036, 0.28)
    rightPane:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)

    local rHdr = CreateFrame("Frame", nil, rightPane)
    rHdr:SetPoint("TOPLEFT", rightPane, "TOPLEFT", 6, -4)
    rHdr:SetPoint("TOPRIGHT", rightPane, "TOPRIGHT", -6, -4)
    rHdr:SetHeight(64)
    rHdr:SetBackdrop(BD_FILL)
    rHdr:SetBackdropColor(0.035, 0.040, 0.055, 0.42)
    rHdr:EnableMouse(true)
    do
        local rLine = rHdr:CreateTexture(nil, "BORDER")
        rLine:SetHeight(1)
        rLine:SetPoint("BOTTOMLEFT", 4, 0)
        rLine:SetPoint("BOTTOMRIGHT", -4, 0)
        rLine:SetTexture("Interface\\Buttons\\WHITE8X8")
        rLine:SetVertexColor(0.62, 0.52, 0.28, 0.16)
    end

    local rTitle = PS.MakeText(rHdr, "H", 13.5, "GameFontNormal")
    rTitle:SetPoint("TOPLEFT", rHdr, "TOPLEFT", 8, -5)
    rTitle:SetPoint("TOPRIGHT", rHdr, "TOPRIGHT", -8, -5)
    rTitle:SetJustifyH("LEFT")
    if rTitle.SetWordWrap then rTitle:SetWordWrap(false) end

    local rSub = PS.MakeText(rHdr, "R", 11)
    rSub:SetPoint("TOPLEFT", rTitle, "BOTTOMLEFT", 0, -3)
    rSub:SetPoint("TOPRIGHT", rHdr, "TOPRIGHT", -8, -24)
    rSub:SetJustifyH("LEFT")
    if rSub.SetWordWrap then rSub:SetWordWrap(false) end

    local rCost = PS.MakeText(rHdr, "R", 11)
    rCost:SetPoint("TOPLEFT", rSub, "BOTTOMLEFT", 0, -3)
    rCost:SetPoint("TOPRIGHT", rHdr, "TOPRIGHT", -8, -42)
    rCost:SetJustifyH("LEFT")
    if rCost.SetWordWrap then rCost:SetWordWrap(false) end
    box.rCost = rCost

    local function ShowMorKelCostTooltip(owner, title, costObj)
        if not costObj then return end
        PS.AnchorSideTooltip(GameTooltip, owner, mainFrame)
        GameTooltip:ClearLines()
        GameTooltip:AddLine(title or "Стоимость улучшений у Мор'Кела", 1, 0.82, 0)
        if (costObj.totalSteps or 0) <= 0 then
            GameTooltip:AddLine("Все части уже улучшены до Титанического (90%).", 0.25, 1, 0.45, true)
            GameTooltip:Show()
            return
        end
        GameTooltip:AddLine("Для оплаты нужны вещи и валюта при себе. Заберите их из банка.", 0.65, 0.72, 0.82, true)
        local lines = (type(AP.GetMorKelCostBreakdownLines) == "function") and AP:GetMorKelCostBreakdownLines(costObj) or {}
        GameTooltip:AddDoubleLine("Осталось шагов ковки/покупки:", string.format("%d (цены известны: %d)", costObj.totalSteps or 0, costObj.knownSteps or 0), 0.78, 0.82, 0.88, 1, 1, 1)
        if #lines > 0 then
            GameTooltip:AddLine(" ")
            for _, ln in ipairs(lines) do
                local rVal = ln.enough
                    and string.format("|cff40ff40%d|r (есть %d)", ln.need, ln.have)
                    or string.format("|cffff9f43%d|r (есть %d, не хв. %d)", ln.need, ln.have, ln.deficit)
                GameTooltip:AddDoubleLine(ln.name, rVal, 0.92, 0.92, 0.95, 1, 1, 1)
            end
        end
        if (costObj.unknownSteps or 0) > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Часть цен неизвестна. Мор'Кел показывает цену следующего доступного шага.", 0.65, 0.72, 0.82, true)
        end
        GameTooltip:Show()
    end

    rHdr:SetScript("OnEnter", function(self)
        if box._selGrp then
            ShowMorKelCostTooltip(self, "Мор'Кел: " .. box._selGrp.name .. " [" .. box._selGrp.gradeLabel .. "]", box._selGrp.morkelCost)
        end
    end)
    rHdr:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local footBtn = CreateFrame("Frame", nil, box)
    footBtn:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 0, 0)
    footBtn:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 0)
    footBtn:SetHeight(20)
    footBtn:EnableMouse(true)
    footBtn:SetScript("OnEnter", function(self)
        if box._grandCost then
            ShowMorKelCostTooltip(self, "Итоговая стоимость у Мор'Кела (выбранные сеты)", box._grandCost)
        end
    end)
    footBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local foot = PS.MakeText(footBtn, "R", 11)
    foot:SetPoint("BOTTOMLEFT", footBtn, "BOTTOMLEFT", 4, 2)
    foot:SetPoint("BOTTOMRIGHT", footBtn, "BOTTOMRIGHT", -4, 2)
    foot:SetJustifyH("LEFT")
    if foot.SetWordWrap then foot:SetWordWrap(false) end
    box.foot = foot

    local SVIS, SROW_H = 11, 33
    local lRows = {}
    local sfLeft = PS.AttachScroll(leftPane, SVIS * SROW_H, SROW_H, SVIS, function() box.RenderLeft() end)
    sfLeft:SetPoint("TOPLEFT", leftPane, "TOPLEFT", 4, -4)
    sfLeft:SetPoint("BOTTOMRIGHT", leftPane, "BOTTOMRIGHT", -4, 4)
    box.sfLeft = sfLeft

    for i = 1, SVIS do
        local r = CreateFrame("Button", nil, sfLeft)
        r:SetHeight(SROW_H - 2)
        r:SetPoint("TOPLEFT", sfLeft, "TOPLEFT", 0, -(i - 1) * SROW_H)
        r:SetPoint("TOPRIGHT", sfLeft, "TOPRIGHT", -16, -(i - 1) * SROW_H)
        PS.StyleScrollRow(r, (i % 2) == 1)

        local selBg = r:CreateTexture(nil, "BORDER")
        selBg:SetPoint("TOPLEFT", 1, -1)
        selBg:SetPoint("BOTTOMRIGHT", -1, 1)
        selBg:SetTexture("Interface\\Buttons\\WHITE8X8")
        selBg:SetVertexColor(0.86, 0.68, 0.22, 0.14)
        selBg:Hide()
        r._selBg = selBg

        local selBar = r:CreateTexture(nil, "OVERLAY")
        selBar:SetWidth(2)
        selBar:SetPoint("TOPLEFT", r, "TOPLEFT", 1, -3)
        selBar:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 1, 3)
        selBar:SetTexture("Interface\\Buttons\\WHITE8X8")
        selBar:SetVertexColor(0.96, 0.78, 0.28, 0.90)
        selBar:Hide()
        r._selBar = selBar

        r.tTxt = PS.MakeText(r, "B", 11.5)
        r.tTxt:SetPoint("TOPLEFT", r, "TOPLEFT", 7, -3)
        r.tTxt:SetPoint("TOPRIGHT", r, "TOPRIGHT", -56, -3)
        r.tTxt:SetJustifyH("LEFT")
        if r.tTxt.SetWordWrap then r.tTxt:SetWordWrap(false) end

        r.bTxt = PS.MakeText(r, "R", 11)
        r.bTxt:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 7, 3)
        r.bTxt:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -56, 3)
        r.bTxt:SetJustifyH("LEFT")
        if r.bTxt.SetWordWrap then r.bTxt:SetWordWrap(false) end

        r.cntTxt = PS.MakeText(r, "B", 11.5)
        r.cntTxt:SetPoint("RIGHT", r, "RIGHT", -6, 0)
        r.cntTxt:SetSize(48, 18)
        r.cntTxt:SetJustifyH("RIGHT")

        r:SetScript("OnClick", function(self)
            if self._grp then
                box.selectedKey = self._grp.key
                box.RenderLeft()
                box.SelectRight(false)
            end
        end)
        lRows[i] = r
    end
    box.lRows = lRows

    local RVIS, RROW_H = 5, 54
    local slotBox = CreateFrame("Frame", nil, rightPane)
    slotBox:SetPoint("TOPLEFT", rHdr, "BOTTOMLEFT", 0, -6)
    slotBox:SetPoint("BOTTOMRIGHT", rightPane, "BOTTOMRIGHT", -6, 4)

    local rRows = {}
    local sfRight = PS.AttachScroll(slotBox, RVIS * RROW_H, RROW_H, RVIS, function() box.RenderRight() end)
    sfRight:SetPoint("TOPLEFT", slotBox, "TOPLEFT", 0, 0)
    sfRight:SetPoint("BOTTOMRIGHT", slotBox, "BOTTOMRIGHT", 0, 0)
    box.sfRight = sfRight

    for i = 1, RVIS do
        local r = CreateFrame("Button", nil, sfRight)
        r:SetHeight(RROW_H - 3)
        r:SetPoint("TOPLEFT", sfRight, "TOPLEFT", 0, -(i - 1) * RROW_H)
        r:SetPoint("TOPRIGHT", sfRight, "TOPRIGHT", -16, -(i - 1) * RROW_H)
        PS.StyleScrollRow(r, (i % 2) == 1)

        local icBox = CreateFrame("Frame", nil, r)
        icBox:SetSize(34, 34)
        icBox:SetPoint("LEFT", r, "LEFT", 6, 0)
        icBox:SetBackdrop(BD_SOLID_1)
        icBox:SetBackdropColor(0.02, 0.025, 0.035, 0.85)
        icBox:SetBackdropBorderColor(0.45, 0.48, 0.56, 0.22)
        local ic = icBox:CreateTexture(nil, "ARTWORK")
        ic:SetPoint("TOPLEFT", 2, -2)
        ic:SetPoint("BOTTOMRIGHT", -2, 2)
        ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.icBox = icBox
        r.ic = ic

        r.nameTxt = PS.MakeText(r, "B", 12)
        r.nameTxt:SetPoint("TOPLEFT", icBox, "TOPRIGHT", 8, 2)
        r.nameTxt:SetPoint("TOPRIGHT", r, "TOPRIGHT", -8, -5)
        r.nameTxt:SetJustifyH("LEFT")
        if r.nameTxt.SetWordWrap then r.nameTxt:SetWordWrap(false) end

        r.progTxt = PS.MakeText(r, "R", 11)
        r.progTxt:SetPoint("TOPLEFT", r.nameTxt, "BOTTOMLEFT", 0, -3)
        r.progTxt:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.progTxt:SetHeight(14)
        r.progTxt:SetJustifyH("LEFT")
        if r.progTxt.SetWordWrap then r.progTxt:SetWordWrap(false) end

        r.ownTxt = PS.MakeText(r, "R", 11)
        r.ownTxt:SetPoint("BOTTOMLEFT", icBox, "BOTTOMRIGHT", 8, -2)
        r.ownTxt:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.ownTxt:SetJustifyH("LEFT")
        if r.ownTxt.SetWordWrap then r.ownTxt:SetWordWrap(false) end

        r:SetScript("OnClick", function(self)
            local it = self._slot
            if not it then return end
            if IsControlKeyDown() or IsShiftKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK")) then
                AP:InsertItemLink(it.eid, nil, it.name, it.quality)
            end
        end)
        r:SetScript("OnEnter", function(self)
            local it = self._slot
            if not it then return end
            PS.AnchorSideTooltip(GameTooltip, self, mainFrame)
            local exLine = it.owned
                and string.format("У вас (%s): ковка %s", FormatLocation(it.owned.where), (AP.TIER_NAMES and AP.TIER_NAMES[it.ownedForge or 0]) or "Обычный")
                or "Предмета пока нет в сумках/банке"
            AP:BuildItemTooltip(GameTooltip, it.eid, {
                name = it.name,
                quality = it.quality,
                extraLine = exLine,
                hint = "|cff94a3b8Shift+ЛКМ: в чат | Ctrl+ЛКМ: примерить|r",
            })
            local mc = it.morkelCost
            if mc and not it.isCompleted and (mc.totalSteps or 0) > 0 then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Улучшение у Мор'Кела:", 1, 0.82, 0)
                if mc.knownSteps > 0 and type(AP.FormatMorKelCost) == "function" then
                    local totalStr = AP:FormatMorKelCost(mc.totals, { fullNames = true, sep = ", " })
                    local partNote = (mc.unknownSteps > 0) and string.format(" (%d/%d шагов)", mc.knownSteps, mc.totalSteps) or ""
                    GameTooltip:AddDoubleLine("До Титана" .. partNote .. ":", totalStr, 0.82, 0.86, 0.92, 1, 1, 1)
                else
                    GameTooltip:AddDoubleLine("Осталось шагов:", tostring(mc.totalSteps) .. " (откройте Мор'Кела для цен)", 0.82, 0.86, 0.92, 0.72, 0.76, 0.82)
                end
            end
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        rRows[i] = r
    end
    box.rRows = rRows

    function box.RenderLeft()
        local off = sfLeft.offset or 0
        for i = 1, SVIS do
            local r = lRows[i]
            local g = box.groups[off + i]
            if not g then
                r._grp = nil
                r:Hide()
            else
                r._grp = g
                r:Show()
                local sel = (g.key == box.selectedKey)
                if r._selBg then
                    if sel then r._selBg:Show() else r._selBg:Hide() end
                end
                if r._selBar then
                    if sel then r._selBar:Show() else r._selBar:Hide() end
                end
                local facTag = (g.fac == "A" and "|cff38bdf8[А]|r ") or (g.fac == "H" and "|cffff6060[О]|r ") or ""
                local ilv = (g.gradeIlvl and g.gradeIlvl > 0) and (" (" .. g.gradeIlvl .. ")") or ""
                r.tTxt:SetText(facTag .. "|cffffd200" .. g.gradeLabel .. "|r" .. ilv .. " - " .. g.role)
                local owTxt = (g.ownedCount > 0) and (" |cff60a5fa(в наличии: " .. g.ownedCount .. ")|r") or ""
                local remTxt = (g.remainStats > 0) and string.format("|cffffd200+%d стат|r", g.remainStats) or "|cff40ff40Закрыто|r"
                r.bTxt:SetText(((box.classFilter == "ALL") and (g.className .. ": ") or "") .. remTxt .. owTxt)
                local tot = #g.items
                local col = (g.doneTit >= tot and tot > 0) and "|cff40ff40" or (g.inProg > 0 and "|cffffd200" or "|cff94a3b8")
                r.cntTxt:SetText(string.format("%s%d/%d|r", col, g.doneTit, tot))
            end
        end
    end

    function box.RenderRight()
        local selGrp = nil
        for _, g in ipairs(box.groups) do
            if g.key == box.selectedKey then selGrp = g; break end
        end
        box._selGrp = selGrp
        if not selGrp then
            rTitle:SetText("|cff94a3b8Нет комплектов под выбранный фильтр|r")
            rSub:SetText("Попробуйте отключить «Скрыть 90%» или сменить фильтр тира.")
            rCost:SetText("")
            box.slots = {}
            for i = 1, RVIS do rRows[i]._slot = nil; rRows[i]:Hide() end
            return
        end
        local ilv = (selGrp.gradeIlvl and selGrp.gradeIlvl > 0) and (" (ilvl " .. selGrp.gradeIlvl .. ")") or ""
        rTitle:SetText(string.format("|cffffd200%s|r - %s [%s]%s", selGrp.name, selGrp.role, selGrp.gradeLabel, ilv))
        local stk = AP.GetForgeMaterialStock and AP:GetForgeMaterialStock() or {}
        rSub:SetText(string.format("Титан (90%%): |cff40ff40%d/%d|r | До 90%%: |cffffd200+%d стат|r | Триумф: %d | Лед: %d | Токены: %d",
            selGrp.doneTit, #selGrp.items, selGrp.remainStats, stk.triumphEmblem or 0, stk.frostEmblem or 0, stk.masteryToken or 0))
        local gmc = selGrp.morkelCost
        if selGrp.doneTit >= #selGrp.items or (gmc and (gmc.totalSteps or 0) <= 0) then
            rCost:SetText("Мор'Кел (сет): |cff40ff40все улучшения завершены (0)|r")
        elseif gmc and (gmc.knownSteps or 0) > 0 and type(AP.FormatMorKelCost) == "function" then
            local cStr = AP:FormatMorKelCost(gmc.totals, { withIcons = true, sep = "  " })
            local tail = ((gmc.unknownSteps or 0) > 0)
                and string.format("  |cff94a3b8(%d/%d шагов, откройте Мор'Кела)|r", gmc.knownSteps, gmc.totalSteps)
                or ""
            rCost:SetText("Мор'Кел (сет): " .. cStr .. tail)
        else
            local stp = (gmc and gmc.totalSteps) or selGrp.apsLeft or 0
            rCost:SetText(string.format("Мор'Кел (сет): |cff94a3b8осталось %d шагов (откройте Мор'Кела для точной цены)|r", stp))
        end
        box.slots = selGrp.items
        local off = sfRight.offset or 0
        for i = 1, RVIS do
            local r = rRows[i]
            local it = box.slots[off + i]
            if not it then
                r._slot = nil
                r:Hide()
            else
                r._slot = it
                r:Show()
                local tex = it.tex
                    or (it.eid and type(GetItemIcon) == "function" and GetItemIcon(it.eid))
                    or (it.eid and type(GetItemInfo) == "function" and select(10, GetItemInfo(it.eid)))
                    or "Interface\\Icons\\INV_Misc_QuestionMark"
                r.ic:SetTexture(tex)
                if r.icBox and ITEM_QUALITY_COLORS then
                    local qc = ITEM_QUALITY_COLORS[it.quality or 4]
                    if qc then r.icBox:SetBackdropBorderColor(qc.r, qc.g, qc.b, 0.50) end
                end
                r.nameTxt:SetText("|cff94a3b8[" .. it.slotLabel .. "]|r " .. ShortItemLink(it.eid, it.name, it.quality))
                if it.isCompleted then
                    r.progTxt:SetText("|cff40ff40Поглощение: Титанический (90%)|r")
                    r.icBox:SetBackdropBorderColor(0.0, 0.90, 0.78, 0.58)
                elseif it.doneTier >= 0 then
                    local tNm = it.doneTierName or (AP.TIER_NAMES and AP.TIER_NAMES[it.doneTier]) or "?"
                    r.progTxt:SetText(string.format("|cffffd200Поглощение: %s (%d%%)|r -> ост. +%d стат", tNm, it.curPct or 0, it.remainStats or 0))
                    r.icBox:SetBackdropBorderColor(0.98, 0.58, 0.16, 0.58)
                else
                    r.progTxt:SetText(string.format("|cff94a3b8Не поглощено (0%%)|r | До 90%%: +%d стат", it.remainStats or 0))
                    r.icBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.28)
                end
                local pmc = it.morkelCost
                local costTag = ""
                if pmc and not it.isCompleted and (pmc.knownSteps or 0) > 0 and type(AP.FormatMorKelCost) == "function" then
                    local pStr = AP:FormatMorKelCost(pmc.totals, { sep = ", " })
                    if pStr ~= "" then
                        local pPart = ((pmc.unknownSteps or 0) > 0) and (" (" .. pmc.knownSteps .. "/" .. pmc.totalSteps .. ")") or ""
                        costTag = " | Мор'Кел: " .. pStr .. pPart
                    end
                end
                if it.owned then
                    local fNm = (AP.TIER_NAMES and AP.TIER_NAMES[it.ownedForge or 0]) or "Обычный"
                    local aps = math.max(0, 3 - (it.ownedForge or 0))
                    local upgTxt = it.isCompleted and "" or (it.readyToAbsorb and " | |cff40ff40можно поглотить!|r" or (aps > 0 and (" -> еще " .. aps .. (aps == 1 and " шаг" or " шага")) or ""))
                    r.ownTxt:SetText("В наличии [" .. FormatLocation(it.owned.where) .. "] " .. fNm .. upgTxt .. costTag)
                else
                    r.ownTxt:SetText("|cff888888Нет в сумках/банке|r" .. costTag)
                end
            end
        end
    end

    function box.SelectRight(keepOffset)
        local selGrp = nil
        for _, g in ipairs(box.groups) do
            if g.key == box.selectedKey then selGrp = g; break end
        end
        box.slots = selGrp and selGrp.items or {}
        sfRight:SetTotal(#box.slots, keepOffset)
    end

    function box.RefreshData()
        for k, b in pairs(tBtns) do PS.PaintBtn(b, (box.tierFilter == k) and "gold" or "dark") end
        PS.PaintBtn(incBtn, box.onlyIncomplete and "green" or "dark")
        PS.PaintBtn(clsBtn, (box.classFilter == "ALL") and "gold" or "dark")
        clsBtn.label:SetText((box.classFilter == "ALL") and "Все классы" or "Мой класс")

        if type(AP.GetMorKelSetsProgress) ~= "function" then
            box.groups = {}
            box.slots = {}
            sfLeft:SetTotal(0, false)
            sfRight:SetTotal(0, false)
            foot:SetText("|cff94a3b8Данные сетов загружаются...|r")
            return
        end

        local res = AP:GetMorKelSetsProgress({
            tierFilter = box.tierFilter,
            classFilter = box.classFilter,
            onlyIncomplete = box.onlyIncomplete,
        })
        box.groups = res.groups or {}
        local keepSel = false
        for _, g in ipairs(box.groups) do
            if g.key == box.selectedKey then keepSel = true; break end
        end
        if not keepSel then
            box.selectedKey = box.groups[1] and box.groups[1].key or nil
        end
        sfLeft:SetTotal(#box.groups, keepSel)
        box.SelectRight(keepSel)

        if res.warming then
            warmBtn.label:SetText("Кэш: " .. (res.warmRemaining or 0) .. "...")
            PS.PaintBtn(warmBtn, "green")
        elseif (res.uncachedCount or 0) > 0 then
            warmBtn.label:SetText("Прогреть (" .. res.uncachedCount .. ")")
            PS.PaintBtn(warmBtn, "dark")
        else
            warmBtn.label:SetText("Кэш готов")
            PS.PaintBtn(warmBtn, "dark")
        end

        local grandCost = res.morkelCost
        box._grandCost = grandCost
        local mcFoot = ""
        if grandCost then
            if (grandCost.totalSteps or 0) <= 0 then
                mcFoot = " | Мор'Кел: |cff40ff40все закрыто|r"
            elseif (grandCost.knownSteps or 0) > 0 and type(AP.FormatMorKelCost) == "function" then
                local gStr = AP:FormatMorKelCost(grandCost.totals, { sep = ", " })
                local pTag = ((grandCost.unknownSteps or 0) > 0)
                    and string.format(" (%d/%d шагов)", grandCost.knownSteps, grandCost.totalSteps)
                    or ""
                mcFoot = " | Итого Мор'Кел: " .. gStr .. pTag
            else
                mcFoot = string.format(" | Мор'Кел: %d шагов (откройте НПЦ для цен)", grandCost.totalSteps or 0)
            end
        end
        foot:SetText(string.format("|cffb0a080Наборов: %d | 90%%: |cff40ff40%d/%d|r|cffb0a080 | До 90%%: |cffffd200+%d стат|r|cffb0a080%s|r",
            #box.groups, res.totalTit or 0, res.totalPieces or 0, res.totalRemainStats or 0, mcFoot))
    end

    return box
end

-- Вкладка 5: Настройки AttuneParser
local function BuildSettingsTab(parent)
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

    local function AddSetDiv(card, y)
        local d = card:CreateTexture(nil, "ARTWORK")
        d:SetTexture("Interface\\Buttons\\WHITE8X8")
        d:SetVertexColor(0.68, 0.56, 0.28, 0.14)
        d:SetHeight(1)
        d:SetPoint("TOPLEFT", card, "TOPLEFT", 12, y)
        d:SetPoint("TOPRIGHT", card, "TOPRIGHT", -12, y)
        return d
    end

    local lHdr = PS.MakeText(leftCard, "H", 13.5, "GameFontNormal")
    lHdr:SetPoint("TOPLEFT", 12, -10)
    lHdr:SetText("|cffffd200Интерфейс и блоки|r")

    box.subTab = "widgets"
    local tabBlkBtn = PS.MakeBtn(leftCard, 78, 20, "Блоки UI", "dark")
    tabBlkBtn:SetPoint("TOPRIGHT", leftCard, "TOPRIGHT", -10, -7)
    local tabWidBtn = PS.MakeBtn(leftCard, 78, 20, "Виджеты", "gold")
    tabWidBtn:SetPoint("RIGHT", tabBlkBtn, "LEFT", -4, 0)

    AddSetDiv(leftCard, -32)

    local widGroup = CreateFrame("Frame", nil, leftCard)
    widGroup:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 0, -34)
    widGroup:SetPoint("BOTTOMRIGHT", leftCard, "BOTTOMRIGHT", 0, 74)

    local blkGroup = CreateFrame("Frame", nil, leftCard)
    blkGroup:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 0, -34)
    blkGroup:SetPoint("BOTTOMRIGHT", leftCard, "BOTTOMRIGHT", 0, 74)
    blkGroup:Hide()

    local rHdr = PS.MakeText(rightCard, "H", 13.5, "GameFontNormal")
    rHdr:SetPoint("TOPLEFT", 12, -10)
    rHdr:SetText("|cffffd200Расчеты, Скан и Питомец Талориан|r")
    AddSetDiv(rightCard, -32)

    local updaters = {}
    local function AddToggle(card, xOff, yOff, w, h, settingKey, label, tip)
        local row = CreateFrame("Button", nil, card)
        row:SetPoint("TOPLEFT", card, "TOPLEFT", xOff, yOff)
        row:SetSize(w, h)
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints(row)
        hl:SetTexture("Interface\\Buttons\\WHITE8X8")
        hl:SetVertexColor(0.95, 0.78, 0.36, 0.08)
        row:SetHighlightTexture(hl)
        local chk = CreateFrame("Frame", nil, row)
        chk:SetPoint("LEFT", row, "LEFT", 2, 0)
        chk:SetSize(16, 16)
        PS.StyleBox(chk, 0.70, false)
        local mark = PS.MakeText(chk, "B", 11, "GameFontNormalSmall")
        mark:SetPoint("CENTER", 0, 0)
        local txt = PS.MakeText(row, "R", 12)
        txt:SetPoint("LEFT", chk, "RIGHT", 6, 0)
        txt:SetPoint("RIGHT", row, "RIGHT", -2, 0)
        txt:SetJustifyH("LEFT")
        if txt.SetWordWrap then txt:SetWordWrap(false) end
        txt:SetText(label)

        row:SetScript("OnClick", function()
            local cur = AP:GetSetting(settingKey) == true
            AP:SetSetting(settingKey, not cur)
            box.RefreshData()
        end)
        if tip then
            row:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(label, 1, 0.85, 0.25)
                GameTooltip:AddLine(tip, 0.9, 0.9, 0.9, true)
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        table.insert(updaters, function()
            local on = AP:GetSetting(settingKey) == true
            PS.StyleCheck(chk, mark, on)
            if on then
                txt:SetTextColor(0.95, 0.95, 0.95)
            else
                txt:SetTextColor(0.62, 0.66, 0.72)
            end
        end)
        return row
    end

    AddToggle(widGroup, 10, -4,  344, 22, "showMinimap", "Значок у миникарты", "Показывать или скрывать круглую иконку AttuneParser у миникарты (/ap minimap).")
    AddToggle(widGroup, 10, -28, 344, 22, "showPrimeHub", "Плитка в меню WoW Prime (/hub)", "Показывать плитку AttuneParser в общем центре управления аддонами.")
    AddToggle(widGroup, 10, -52, 344, 22, "showAuctionUI", "Подсказки ковки на аукционе", "Показывать кнопку и панель выгодных лотов рядом с окном аукциона.")
    AddToggle(widGroup, 10, -76, 344, 22, "showValdrisBar", "Панель помощника у Вальдриса", "Удобная панель сверху в окне улучшения вещей (список с иконками и автоулучшение).")
    AddToggle(widGroup, 10, -100, 344, 22, "showEJOverlay", "Панель в Путеводителе", "Показывает сводку подземелья, подходящие вещи из сумок и выбор цели Талориана.")
    AddToggle(widGroup, 10, -124, 344, 22, "showEJBadges", "Отметки добычи в Путеводителе", "Показывать цветные метки прогресса и процентов ковки прямо в добыче боссов.")
    AddToggle(widGroup, 10, -148, 344, 22, "tradeAlert", "Подсказки в чате при обмене", "Писать в чат при обмене, какие вещи из окна Trade можно поглотить.")

    AddSetDiv(widGroup, -176)

    local ejSideBtn = PS.MakeBtn(widGroup, 344, 24, "Сторона оверлея Путеводителя: Справа", "dark")
    ejSideBtn:SetPoint("TOPLEFT", widGroup, "TOPLEFT", 12, -184)
    ejSideBtn:SetScript("OnClick", function()
        local cur = AP:GetSetting("ejOverlaySide")
        AP:SetSetting("ejOverlaySide", (cur == "LEFT") and "RIGHT" or "LEFT")
        box.RefreshData()
    end)

    local resetMmBtn = PS.MakeBtn(widGroup, 169, 24, "Сброс миникарты", "dark")
    resetMmBtn:SetPoint("TOPLEFT", widGroup, "TOPLEFT", 12, -214)
    resetMmBtn:SetScript("OnClick", function()
        KeepAttuneMinimapInPrimeHub()
        AP:SetSetting("minimapAngle", 225)
        AP:SetSetting("showMinimap", true)
        box.RefreshData()
    end)

    local resetAucBtn = PS.MakeBtn(widGroup, 169, 24, "Сброс кнопки аука", "dark")
    resetAucBtn:SetPoint("LEFT", resetMmBtn, "RIGHT", 6, 0)
    resetAucBtn:SetScript("OnClick", function()
        AP:ResetAuctionPos()
        AP.Print("Позиция кнопки аукциона сброшена.")
    end)

    AddSetDiv(widGroup, -246)
    local preLbl = PS.MakeText(widGroup, "B", 11, "GameFontNormalSmall")
    preLbl:SetPoint("TOPLEFT", 12, -254)
    preLbl:SetText("|cffb0a080Быстрые наборы блоков:|r")

    local preFullBtn = PS.MakeBtn(widGroup, 110, 22, "Все вкл.", "dark")
    preFullBtn:SetPoint("TOPLEFT", widGroup, "TOPLEFT", 12, -274)
    preFullBtn:SetScript("OnClick", function() AP:ApplyUIBlockPreset("full") end)

    local preMinBtn = PS.MakeBtn(widGroup, 112, 22, "Минимум (Топ)", "dark")
    preMinBtn:SetPoint("LEFT", preFullBtn, "RIGHT", 5, 0)
    preMinBtn:SetScript("OnClick", function() AP:ApplyUIBlockPreset("minimal") end)

    local preFarmBtn = PS.MakeBtn(widGroup, 112, 22, "Фарм и Ковка", "dark")
    preFarmBtn:SetPoint("LEFT", preMinBtn, "RIGHT", 5, 0)
    preFarmBtn:SetScript("OnClick", function() AP:ApplyUIBlockPreset("farm") end)

    -- Sub-tab 2: UI Blocks toggles
    local defByKey = {}
    for _, d in ipairs(AP.UI_BLOCK_DEFS or {}) do defByKey[d.key] = d end
    local uiBlkList = {
        { "blkHeaderLinks",    "Кнопки в шапке окна (Талориан/Атлас/Гид/Вехи)" },
        { "blkTabSummary",     "Вкладка: Обзор и Дары" },
        { "blkTabBags",        "Вкладка: Сумки и Ковка" },
        { "blkTabSets",        "Вкладка: Сеты T9 / T10" },
        { "blkTabServer",      "Вкладка: События и Боссы" },
        { "blkSumCatalog",     "Обзор - Карточка: Каталог и Вехи" },
        { "blkSumGiftsDust",   "Обзор - Карточка: Бонус дня и Пыль" },
        { "blkSumParagonAuto", "Обзор - Карточка: Уровень и Спек" },
        { "blkSumStats",       "Обзор - Карточка: Суммарные статы" },
        { "blkBagsActions",    "Сумки - Нижняя панель действий" },
        { "blkSrvAuto",        "События - Блок Автопоглощения/Разбора" },
        { "blkSrvBanks",       "События - Хранилища и Ключи M+" },
        { "blkSrvBosses",      "События - Таймеры мировых боссов" },
    }
    for idx, bDef in ipairs(uiBlkList) do
        local d = defByKey[bDef[1]]
        AddToggle(blkGroup, 10, -2 - (idx - 1) * 23, 346, 21, bDef[1], bDef[2], d and d.desc or bDef[2])
    end

    AddSetDiv(leftCard, -356)
    local wizardBtn = PS.MakeBtn(leftCard, 344, 28, "|cffffd200Мастер настройки блоков интерфейса|r", "gold")
    PS.AttachBtnIcon(wizardBtn, "ii_faq", "Interface\\Icons\\INV_Misc_QuestionMark", 14)
    wizardBtn:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 12, -364)
    wizardBtn:SetScript("OnClick", function()
        if type(AP.ShowOnboardingWizard) == "function" then
            AP:ShowOnboardingWizard(true)
        end
    end)
    local wizardHint = PS.MakeText(leftCard, "R", 11, "GameFontDisableSmall")
    wizardHint:SetPoint("BOTTOMLEFT", 12, 10)
    wizardHint:SetText("|cff8896a8Также открывается из чата в любое время: /ap blocks|r")

    local function UpdateSubTabs()
        local isW = (box.subTab ~= "blocks")
        PS.PaintBtn(tabWidBtn, isW and "gold" or "dark")
        PS.PaintBtn(tabBlkBtn, isW and "dark" or "gold")
        if isW then
            widGroup:Show(); blkGroup:Hide()
        else
            widGroup:Hide(); blkGroup:Show()
        end
    end
    tabWidBtn:SetScript("OnClick", function() box.subTab = "widgets"; UpdateSubTabs() end)
    tabBlkBtn:SetScript("OnClick", function() box.subTab = "blocks"; UpdateSubTabs() end)

    AddToggle(rightCard, 10, -37, 344, 21, "wedAuto", "Приоритет ковки по средам", "Когда действует Дар Среды, отдавать приоритет местам с новыми вещами и незавершённой ковкой.")
    AddToggle(rightCard, 10,  -60, 174, 21, "excludeHeavyQuests", "Без долгих квестов", "Убирает из рейтинга подземелий предметы из слишком длинных квестовых цепочек.")
    AddToggle(rightCard, 188, -60, 166, 21, "excludeGreen", "Скрывать зелень", "Скрывает зеленые предметы (необычного качества) из списков добычи и счетчиков инстов.")
    AddToggle(rightCard, 10, -83, 344, 21, "autoWarmStats", "Тихая дозагрузка характеристик", "Плавно подгружает редкие вещи в фоне после входа в игру, чтобы интерфейс не тормозил.")

    local vdLbl = PS.MakeText(rightCard, "R", 11.5)
    vdLbl:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -110)
    vdLbl:SetText("Интервал автоковки:")
    vdLbl:SetTextColor(0.92, 0.90, 0.84)

    local function StepValdrisDelay(delta)
        if type(AP.SetValdrisDelaySec) ~= "function" then return end
        local cur = (type(AP.GetValdrisDelaySec) == "function" and AP:GetValdrisDelaySec()) or 0
        local base = cur
        if base <= 0 then
            local eff = (type(AP.GetValdrisEffectiveDelay) == "function" and AP:GetValdrisEffectiveDelay()) or 3.15
            base = math.floor(eff * 5 + 0.5) / 5
        end
        AP:SetValdrisDelaySec(base + delta)
        box.RefreshData()
    end

    local vdAutoBtn = PS.MakeBtn(rightCard, 44, 20, "Авто", "green")
    vdAutoBtn:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -12, -108)
    vdAutoBtn:SetScript("OnClick", function()
        if type(AP.SetValdrisDelaySec) == "function" then AP:SetValdrisDelaySec(0) end
        box.RefreshData()
    end)

    local vdPlusBtn = PS.MakeBtn(rightCard, 22, 20, "+", "dark")
    vdPlusBtn:SetPoint("RIGHT", vdAutoBtn, "LEFT", -4, 0)
    vdPlusBtn:SetScript("OnClick", function() StepValdrisDelay(0.2) end)

    local vdValBtn = PS.MakeBtn(rightCard, 106, 20, "Авто (3.2с)", "dark")
    vdValBtn:SetPoint("RIGHT", vdPlusBtn, "LEFT", -2, 0)
    vdValBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    vdValBtn:SetScript("OnClick", function(_, mBtn)
        if mBtn == "RightButton" then
            if type(AP.SetValdrisDelaySec) == "function" then AP:SetValdrisDelaySec(0) end
        elseif type(AP.CycleValdrisDelaySec) == "function" then
            AP:CycleValdrisDelaySec(1)
        end
        box.RefreshData()
    end)

    local vdMinusBtn = PS.MakeBtn(rightCard, 22, 20, "-", "dark")
    vdMinusBtn:SetPoint("RIGHT", vdValBtn, "LEFT", -2, 0)
    vdMinusBtn:SetScript("OnClick", function() StepValdrisDelay(-0.2) end)

    local function ShowValdrisDelayTip(self)
        local eff, isCust, srvBase = 3.15, false, 3.0
        if type(AP.GetValdrisEffectiveDelay) == "function" then
            eff, isCust, srvBase = AP:GetValdrisEffectiveDelay()
        end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("|cffffd200Интервал автоковки у Вальдриса|r")
        GameTooltip:AddLine("Пауза после ответа сервера перед следующей ковкой.", 0.9, 0.9, 0.9, true)
        GameTooltip:AddLine(string.format("Сейчас: %s (сервер %.1fс)",
            isCust and string.format("свой %.1fс", eff) or string.format("Авто %.2fс", eff), srvBase), 0.4, 1.0, 0.4, true)
        GameTooltip:AddLine("ЛКМ: пресеты | +/-: шаг 0.2с | ПКМ или Авто: авторежим.", 0.78, 0.85, 0.95, true)
        GameTooltip:AddLine("Чат: /ap vdelay 2.6 или /ap vdelay auto", 0.65, 0.75, 0.85, true)
        GameTooltip:Show()
    end
    for _, b in ipairs({ vdMinusBtn, vdValBtn, vdPlusBtn, vdAutoBtn }) do
        b:SetScript("OnEnter", ShowValdrisDelayTip)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end

    AddSetDiv(rightCard, -133)
    local talHdr = PS.MakeText(rightCard, "H", 13, "GameFontNormal")
    talHdr:SetPoint("TOPLEFT", 12, -138)
    talHdr:SetText("|cffffd200Взаимодействие с питомцем Талориан|r")

    local talModeBtn = PS.MakeBtn(rightCard, 174, 22, "Режим Талориана: Авто", "dark")
    talModeBtn:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -156)
    talModeBtn:SetScript("OnClick", function()
        local cur = AP:GetSetting("talorianMode")
        AP:SetSetting("talorianMode", (cur == "off") and "auto" or "off")
        box.RefreshData()
    end)

    local testTalBtn = PS.MakeBtn(rightCard, 164, 22, "Окно Талориана", "green")
    testTalBtn:SetPoint("LEFT", talModeBtn, "RIGHT", 6, 0)
    testTalBtn:SetScript("OnClick", function() AP:OpenTalorianUI() end)

    local talInfo = PS.MakeText(rightCard, "R", 11)
    if talInfo.SetSpacing then talInfo:SetSpacing(2) end
    talInfo:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -182)
    talInfo:SetPoint("RIGHT", rightCard, "RIGHT", -12, 0)
    talInfo:SetJustifyH("LEFT")

    AddSetDiv(rightCard, -214)
    local srvHdr = PS.MakeText(rightCard, "H", 13, "GameFontNormal")
    srvHdr:SetPoint("TOPLEFT", 12, -219)
    srvHdr:SetText("|cffffd200Автопоглощение и авторазбор|r")

    local srvAutoBtn = PS.MakeBtn(rightCard, 206, 22, "Автопоглощение: ?", "dark")
    srvAutoBtn:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -237)
    srvAutoBtn:SetScript("OnClick", function()
        local as = AP:GetAutoSwapSummary()
        AP:SetAutoAbsorb(not (as.on == true))
        AP.After(0.25, function() box.RefreshData() end, "ap_ui_srv_ref")
    end)

    local srvBoeBtn = PS.MakeBtn(rightCard, 132, 22, "BoE: ?", "dark")
    srvBoeBtn:SetPoint("LEFT", srvAutoBtn, "RIGHT", 6, 0)
    srvBoeBtn:SetScript("OnClick", function()
        local as = AP:GetAutoSwapSummary()
        AP:SetAutoAbsorbBoE(not (as.boeAllowed == true))
        AP.After(0.25, function() box.RefreshData() end, "ap_ui_srv_ref")
    end)

    local srvSellBtn = PS.MakeBtn(rightCard, 344, 22, "Авторазбор и продажа: ?", "dark")
    srvSellBtn:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 12, -263)
    srvSellBtn:SetScript("OnClick", function()
        local as = AP:GetAutoSwapSummary()
        if not as.unlocked then
            AP.Chat("|cffffd200[AttuneParser]|r Функция авторазбора не разблокирована на аккаунте.")
            return
        end
        AP:SetAutoSellActive(not (as.active == true))
        AP.After(0.25, function() box.RefreshData() end, "ap_ui_srv_ref")
    end)

    AddSetDiv(rightCard, -291)
    local infoHdr = PS.MakeText(rightCard, "H", 13, "GameFontNormal")
    infoHdr:SetPoint("TOPLEFT", 12, -296)
    infoHdr:SetText("|cffffd200О проекте AttuneParser|r |cff38bdf8v" .. tostring(AP.VERSION) .. "|r")

    local verStatusFs = PS.MakeText(rightCard, "B", 11)
    verStatusFs:SetPoint("TOPRIGHT", rightCard, "TOPRIGHT", -12, -298)
    verStatusFs:SetJustifyH("RIGHT")
    verStatusFs:SetText("|cff4ade80Актуально|r")

    local function MakeCopyEdit(card, globalName, yOff, urlVal)
        local eb = CreateFrame("EditBox", globalName, card)
        eb:SetSize(256, 22)
        eb:SetPoint("TOPLEFT", card, "TOPLEFT", 12, yOff)
        PS.StyleInput(eb)
        PS.WireEditBox(eb)
        PS.ApplyFont(eb, "R", 11)
        if eb.SetTextInsets then eb:SetTextInsets(6, 6, 0, 0) end
        eb:SetText(urlVal)
        eb:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
        if eb.HookScript then
            eb:HookScript("OnEditFocusGained", function(self) if self.HighlightText then self:HighlightText() end end)
        else
            eb:SetScript("OnEditFocusGained", function(self) if self.HighlightText then self:HighlightText() end end)
        end
        eb:SetScript("OnTextChanged", function(self)
            if self:GetText() ~= urlVal then
                self:SetText(urlVal)
                if self.HighlightText then self:HighlightText() end
            end
        end)
        eb:SetScript("OnChar", function(self)
            self:SetText(urlVal)
            if self.HighlightText then self:HighlightText() end
        end)
        return eb
    end

    local bugLbl = PS.MakeText(rightCard, "R", 11, "GameFontDisableSmall")
    bugLbl:SetPoint("TOPLEFT", 12, -313)
    bugLbl:SetText("По багам / Telegram (Ctrl+C):")

    local tgUrl = tostring(AP.TELEGRAM_URL or "https://t.me/sodooqie")
    local bugEdit = MakeCopyEdit(rightCard, "AttuneParserBugLinkEditBox", -327, tgUrl)

    local bugCopyBtn = PS.MakeBtn(rightCard, 82, 22, "Выделить", "dark")
    bugCopyBtn:SetPoint("LEFT", bugEdit, "RIGHT", 6, 0)
    bugCopyBtn:SetScript("OnClick", function()
        bugEdit:SetText(tgUrl)
        if bugEdit.SetFocus then bugEdit:SetFocus() end
        if bugEdit.HighlightText then bugEdit:HighlightText() end
    end)
    bugCopyBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Обратная связь (Telegram)|r")
        GameTooltip:AddLine("Пишите сюда по багам и предложениям (не нужно ждать в сети в игре). Нажмите и скопируйте через Ctrl+C.", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    bugCopyBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local ghLbl = PS.MakeText(rightCard, "R", 11, "GameFontDisableSmall")
    ghLbl:SetPoint("TOPLEFT", 12, -355)
    ghLbl:SetText("Последний релиз (GitHub, Ctrl+C):")

    local ghUrl = tostring(AP.RELEASES_URL or AP.GITHUB_URL or "https://github.com/Soodoqie/AttuneParser/releases/latest")
    local ghEdit = MakeCopyEdit(rightCard, "AttuneParserGithubLinkEditBox", -369, ghUrl)

    local ghOpenBtn = PS.MakeBtn(rightCard, 82, 22, "Ссылка", "dark")
    ghOpenBtn:SetPoint("LEFT", ghEdit, "RIGHT", 6, 0)
    ghOpenBtn:SetScript("OnClick", function()
        local rem = (type(AP.GetAvailableUpdateVersion) == "function") and AP:GetAvailableUpdateVersion() or nil
        if type(AP.ShowGithubLinkDialog) == "function" then
            AP:ShowGithubLinkDialog(rem)
        end
    end)
    ghOpenBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("|cffffd200Последний релиз (GitHub)|r")
        GameTooltip:AddLine("Открывает отдельное окно с выделенной ссылкой на последний билд аддона для удобного копирования (Ctrl+C).", 0.9, 0.9, 0.9, true)
        GameTooltip:Show()
    end)
    ghOpenBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local ghHint = PS.MakeText(rightCard, "R", 10.5, "GameFontDisableSmall")
    ghHint:SetPoint("BOTTOMLEFT", rightCard, "BOTTOMLEFT", 12, 8)
    ghHint:SetText("|cff8896a8Проверка версий идет в гильдии и группе (/ap ver).|r")

    function box.RefreshData()
        UpdateSubTabs()
        for _, fn in ipairs(updaters) do fn() end
        local side = AP:GetSetting("ejOverlaySide")
        ejSideBtn.label:SetText("Сторона оверлея Путеводителя: " .. (side == "LEFT" and "Слева" or "Справа"))

        local effVd, isCustVd = 3.15, false
        if type(AP.GetValdrisEffectiveDelay) == "function" then
            effVd, isCustVd = AP:GetValdrisEffectiveDelay()
        else
            local rawVd = tonumber(AP:GetSetting("valdrisDelaySec")) or 0
            if rawVd > 0 then effVd, isCustVd = rawVd, true end
        end
        if isCustVd then
            vdValBtn.label:SetText(string.format("|cff40ff40Свой: %.1fс|r", effVd))
            PS.PaintBtn(vdAutoBtn, "dark")
        else
            vdValBtn.label:SetText(string.format("Авто (%.1fс)", effVd))
            PS.PaintBtn(vdAutoBtn, "green")
        end

        local tm = AP:GetSetting("talorianMode")
        talModeBtn.label:SetText("Режим Талориана: " .. (tm == "off" and "|cffff8080Отключен|r" or "|cff40ff40Авто (при наличии питомца)|r"))

        local hasPet, isSum = AP:HasTalorianPet()
        local talLoaded, talTtpOn, bridgeOn, talOff = false, true, AP:IsTalorianBridgeActive(), (tm == "off")
        if type(AP.GetTalorianStatus) == "function" then
            talLoaded, talTtpOn, bridgeOn, talOff = AP:GetTalorianStatus()
        else
            talLoaded = (AP._talorianBridge ~= nil) or (type(rawget(_G, "TalorianTP")) == "table")
            talTtpOn = not (type(_G.TalorianTP_DB) == "table" and _G.TalorianTP_DB.enabled == false)
        end
        local petStr = hasPet and (isSum and "|cff40ff40Найден и призван|r" or "|cff40ff40Есть в коллекции|r") or "|cffff8080Отсутствует|r"
        local modStr = talLoaded and (talTtpOn and "|cff40ff40Подключен|r" or "|cffffd200Загружен (выкл в /ttp)|r") or "|cff94a3b8Не загружен|r"
        local linkStr = bridgeOn and "|cff40ff40Активна|r" or ((talLoaded and not talTtpOn) and "|cffffd200Выкл в TalorianTP|r" or (talOff and "|cff94a3b8Выкл в AttuneParser|r" or "|cff94a3b8Выкл|r"))
        local showTalBtn = (bridgeOn or talLoaded)
        if showTalBtn then
            talInfo:SetText(string.format(
                "Талориан: %s  |  TalorianTP: %s\nСвязка: %s",
                petStr, modStr, linkStr
            ))
            testTalBtn:Show()
        else
            talInfo:SetText(string.format(
                "Талориан: %s  |  TalorianTP: %s\nСвязка: %s (автономный режим)",
                petStr, modStr, linkStr
            ))
            testTalBtn:Hide()
        end

        local as = AP:GetAutoSwapSummary()
        PS.PaintBtn(srvAutoBtn, as.on == true and "green" or "dark")
        srvAutoBtn.label:SetText("Автопоглощение: " .. (as.on == true and "ВКЛ" or "ВЫКЛ"))
        PS.PaintBtn(srvBoeBtn, as.boeAllowed == true and "green" or "dark")
        srvBoeBtn.label:SetText("BoE: " .. (as.boeAllowed == true and "ДА" or "НЕТ"))
        if as.unlocked then
            PS.PaintBtn(srvSellBtn, as.active and "green" or "dark")
            srvSellBtn.label:SetText("Авторазбор и продажа: " .. (as.active and "ВКЛ" or "ВЫКЛ"))
        else
            PS.PaintBtn(srvSellBtn, "gray")
            srvSellBtn.label:SetText("Авторазбор недоступен")
        end

        local remVer = (type(AP.GetAvailableUpdateVersion) == "function") and AP:GetAvailableUpdateVersion() or nil
        if remVer then
            verStatusFs:SetText("|cfffbbf24Есть v" .. tostring(remVer) .. "!|r")
            PS.PaintBtn(ghOpenBtn, "green")
            ghOpenBtn.label:SetText("Обновить")
        else
            verStatusFs:SetText("|cff4ade80Актуально|r")
            PS.PaintBtn(ghOpenBtn, "dark")
            ghOpenBtn.label:SetText("Ссылка")
        end
    end

    return box
end

-- Autoloaded RaiseFrameFront lives in AttuneParser.lua (AP.RaiseFrameFront).

---------------------------------------------------------------------------
-- Автономное окно "Вещи по инстам" (если TalorianTP не загружен)
-- Если TalorianTP загружен, AP:OpenInstanceItems открывает TalorianAnalysisFrame.
---------------------------------------------------------------------------
do
    local instFrame = nil
    local st = {
        status = "need",
        query = "",
        selZoneId = nil,
        selZoneName = nil,
        targetItemId = nil,
        hlItemId = nil,
        scrollToSel = false,
        preserveSel = false,
        zones = {},
        items = {},
        selZoneRec = nil,
    }
    local INST_VIS_Z = 11
    local INST_ROW_Z = 34
    local INST_VIS_I = 10
    local INST_ROW_I = 34
    local INST_STATUS_BTNS = {
        { id = "need",  label = "Нужные",     w = 64 },
        { id = "new",   label = "Новые",      w = 60 },
        { id = "forge", label = "Ковка",      w = 58 },
        { id = "done",  label = "Готово 90%", w = 84 },
        { id = "all",   label = "Все",        w = 48 },
    }
    local QUAL_COL = {
        [0] = "|cff9d9d9d", [1] = "|cffffffff", [2] = "|cff1eff00",
        [3] = "|cff0070dd", [4] = "|cffa335ee", [5] = "|cffff8000", [6] = "|cffe6cc80",
    }

    local function CollectStandaloneZoneItems(zRec, firstMatch)
        local items = {}
        if not zRec or not zRec.zoneId then return items, nil, nil end
        local topId = (AP.Data and AP.Data.TopMap and AP.Data.TopMap[zRec.zoneId]) or zRec.zoneId
        local zMeta = (AP.Data and AP.Data.Zones and AP.Data.Zones[topId]) or {}
        local maxDiffs = (type(AP.GetZoneMaxDiffs) == "function") and AP:GetZoneMaxDiffs(topId, zMeta.isRaid, zMeta.exp) or 1
        local effDiffId = (maxDiffs > 1 and st.diffId and st.diffId > 0 and st.diffId <= maxDiffs) and st.diffId or nil
        local hideGreen = (AP:GetSetting("excludeGreen") == true)
        local za = AP:GetZoneAnalysis(topId, { scope = st.scope, diffId = effDiffId, runLoot = st.runZone == topId,
            excludeHeavyQuests = AP:GetSetting("excludeHeavyQuests") ~= false, excludeGreen = hideGreen })
        local zName = zRec.zoneName or (zMeta and zMeta.name) or ""
        local rawQ = (st.query ~= "") and AP.NormWords(st.query) or nil
        local zoneHit = rawQ and AP.NormWords(zName):find(rawQ, 1, true) ~= nil
        local qNorm = (rawQ and not zoneHit) and rawQ or nil
        for _, member in ipairs(za.members) do
            local doneTier = member.tier
            local cat = doneTier >= 3 and "done" or (doneTier < 0 and "new" or "forge")
            if st.status == "all" or (st.status == "need" and cat ~= "done") or cat == st.status then
                local tag = AP:GetItemDiffTag(member.id, topId, member.diffMask, false) or ""
                if not qNorm or AP.ZoneItemMatches(member, topId, tag, qNorm) then
                    if firstMatch then return true end
                    items[#items + 1] = AP.ZoneItemRow(member, topId, cat, tag)
                end
            end
        end

        if firstMatch then return false end
        table.sort(items, AP.CompareZoneItems)
        return items, za
    end

    local RenderStandaloneZoneRows, RenderStandaloneItemRows, RefreshStandaloneItems, RefreshStandaloneAll

    function RenderStandaloneZoneRows()
        if not instFrame or not instFrame:IsShown() then return end
        local zones = st.zones or {}
        local rows = instFrame.zoneRows or {}
        local sf = instFrame.zoneScroll
        local off = math.min((sf and sf.offset) or 0, math.max(0, #zones - #rows))
        for i = 1, #rows do
            local r = rows[i]
            local z = zones[i + off]
            if z then
                r.zoneRec = z
                local icPath = (type(AP.GetZoneIcon) == "function") and AP:GetZoneIcon(z.zoneId, z.isRaid, true) or "Interface\\Icons\\INV_Misc_Map_01"
                r.icon:SetTexture(icPath)
                local isSel = (z.zoneId == st.selZoneId)
                local cdTag = z.isLocked and " |cffff5050[КД]|r" or ""
                r.name:SetText((isSel and "|cffffd200" or "|cffe8dfc8") .. (z.zoneName or "?") .. "|r" .. cdTag)
                local done = z.completedCount or 0
                local tot = z.totalPool or 0
                local pct = AP.Rules.Progress(done, tot)
                r.pctTxt:SetText(pct .. "%")
                r.sub:SetText(string.format("%d/%d - |cff40ff40%dн|r |cffffd200%dк|r", done, tot, z.newCount or 0, z.forgeCount or 0))
                r._isSel = isSel
                if r._selBg then
                    if isSel then r._selBg:Show() else r._selBg:Hide() end
                end
                r:Show()
            else
                r.zoneRec = nil
                r:Hide()
            end
        end
    end

    function RenderStandaloneItemRows()
        if not instFrame or not instFrame:IsShown() then return end
        local items = st.items or {}
        local rows = instFrame.itemRows or {}
        local sf = instFrame.itemScroll
        local off = math.min((sf and sf.offset) or 0, math.max(0, #items - #rows))
        for i = 1, #rows do
            local r = rows[i]
            local it = items[i + off]
            if it then
                AP.FillZoneItemRow(it)
                r.itemData = it
                r.icon:SetTexture(it.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
                local dStr = (it.diffTag and it.diffTag ~= "") and ("|cff94a3b8[" .. it.diffTag .. "]|r ") or ""
                local ilStr = (it.ilvl and it.ilvl > 0) and (" |cff94a3b8[" .. it.ilvl .. "]|r") or ""
                local qCol = QUAL_COL[it.quality or 4] or "|cffffffff"
                r.name:SetText(dStr .. qCol .. (it.name or "?") .. "|r" .. ilStr)
                r.source:SetText(it.srcText and ("|cffc8bea8" .. it.srcText .. "|r") or "|cff78716cДобыча / сундуки инста|r")
                if it.variantText then
                    r.status:SetText("|cffffd200" .. it.variantText .. "|r")
                    r.gain:SetText("|cff38bdf8" .. AP.ItemGainText(it, FormatShortStat) .. "|r")
                elseif it.cat == "done" then
                    r.status:SetText("|cff00ffffТитанич. 90%|r")
                    r.gain:SetText("|cff40ff40Готово|r")
                elseif it.cat == "forge" then
                    r.status:SetText(string.format("|cffffd200Ковка %d%% -> 90%%|r", it.curPct or 20))
                    r.gain:SetText("|cffffd200" .. AP.ItemGainText(it, FormatShortStat) .. "|r")
                else
                    r.status:SetText("|cff40ff40Новый (0%)|r")
                    r.gain:SetText("|cff38bdf8" .. AP.ItemGainText(it, FormatShortStat) .. "|r")
                end
                local isHl = (st.hlItemId and it.id == st.hlItemId)
                if r.bar then
                    if isHl then
                        r.bar:SetVertexColor(0.96, 0.78, 0.28, 0.95)
                    elseif it.cat == "new" then
                        r.bar:SetVertexColor(0.28, 0.86, 0.48, 0.78)
                    elseif it.cat == "forge" then
                        r.bar:SetVertexColor(0.96, 0.72, 0.22, 0.72)
                    else
                        r.bar:SetVertexColor(0.24, 0.68, 0.90, 0.55)
                    end
                end
                if isHl then
                    r.bg:SetVertexColor(0.24, 0.18, 0.06, 0.72)
                else
                    r.bg:SetVertexColor(0.055, 0.062, 0.085, (i % 2 == 1) and 0.44 or 0.16)
                end
                r:Show()
            else
                r.itemData = nil
                r:Hide()
            end
        end
    end

    function RefreshStandaloneItems()
        if not instFrame or not instFrame:IsShown() then return end
        local sel = nil
        for _, z in ipairs(st.zones or {}) do
            if z.zoneId == st.selZoneId then sel = z; break end
        end
        if not sel and st.zones and st.zones[1] then
            sel = st.zones[1]
            st.selZoneId = sel.zoneId
            st.selZoneName = sel.zoneName
        end
        st.selZoneRec = sel
        local items, za = CollectStandaloneZoneItems(sel)
        st.items = items
        if sel and sel.zoneId and type(AP.WarmZoneUncachedStubs) == "function" then
            AP:WarmZoneUncachedStubs(sel.zoneId, function()
                if instFrame and instFrame:IsShown() then
                    RefreshStandaloneAll()
                end
            end)
        end

        if sel then
            local icPath = (type(AP.GetZoneIcon) == "function") and AP:GetZoneIcon(sel.zoneId, sel.isRaid, true) or "Interface\\Icons\\INV_Misc_Map_01"
            instFrame.selIcon:SetTexture(icPath)
            local diffBadge = ""
            if st.diffId and st.diffId > 0 and za and (za.maxDiffs or 1) > 1 and st.diffId <= (za.maxDiffs or 1) then
                local dLbl = FormatTopDiffLabel(st.diffId, sel.isRaid and "Raid" or "Dungeon")
                if dLbl and dLbl ~= "" then diffBadge = " |cff38bdf8[" .. dLbl .. "]|r" end
            end
            if za and za.runLoot then diffBadge = diffBadge .. "  |cff4ade80За проход|r" end
            instFrame.selTitle:SetText("|cfffce08c" .. (sel.zoneName or "?") .. "|r" .. diffBadge)
            local done = (za and za.completedCount) or sel.completedCount or 0
            local tot = (za and za.totalPool) or sel.totalPool or 0
            local pct = AP.Rules.Progress(done, tot)
            local atzTag = ""
            if type(AP.GetZoneAtzReward) == "function" then
                local zr = AP:GetZoneAtzReward(sel.zoneId)
                if zr then
                    if zr.claimableN or zr.claimableT then
                        if (zr.claimableN and not zr.overCapN) or (zr.claimableT and not zr.overCapT) then
                            atzTag = "  |cff475569-|r  |cff4ade80Награда раздела!|r"
                        else
                            atzTag = "  |cff475569-|r  |cfffbbf24Лимит льда|r"
                        end
                    elseif zr.closedT then
                        atzTag = "  |cff475569-|r  |cff2dd4bfВ титане|r"
                    elseif zr.closedN then
                        atzTag = "  |cff475569-|r  |cff4ade80Закрыт|r"
                    end
                end
            end
            local label = st.scope == "account" and "Аккаунт" or "Герой"
            instFrame.selSub:SetText(string.format("%s  |  Освоено %d/%d (%d%%)  |  Показано %d  |  По списку |cff38bdf8%s|r стат.%s",
                label, done, tot, pct, #items, AP.FilteredGainText(items, za and za.progressReady), atzTag))
        else
            instFrame.selIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
            instFrame.selTitle:SetText("|cff94a3b8Нет подходящих инстов|r")
            instFrame.selSub:SetText("Измените фильтр поиска или статуса.")
        end

        local sf = instFrame.itemScroll
        local rows = instFrame.itemRows or {}
        if st.targetItemId then
            local tIdx = nil
            for idx, it in ipairs(items) do
                if it.id == st.targetItemId then tIdx = idx; break end
            end
            st.hlItemId = st.targetItemId
            st.targetItemId = nil
            if sf and sf.SetTotal then
                sf:SetTotal(#items, false)
                if tIdx and sf._ScrollTo then
                    local iOff = math.max(0, math.min(math.max(0, #items - #rows), tIdx - 3))
                    if iOff > 0 then sf._ScrollTo(iOff) end
                end
            else
                RenderStandaloneItemRows()
            end
        elseif sf and sf.SetTotal then
            sf:SetTotal(#items, true)
        else
            RenderStandaloneItemRows()
        end
        if instFrame._emptyBox then
            if #items == 0 then instFrame._emptyBox:Show() else instFrame._emptyBox:Hide() end
        end
    end

    function RefreshStandaloneAll()
        if not instFrame or not instFrame:IsShown() then return end
        local lockedMap = AP:GetLockedZonesMap(st.diffId)
        local raw = {}
        local seenZ = {}
        local hideGreen = (AP:GetSetting("excludeGreen") == true)
        local function AddZoneCandidate(zid)
            if not zid or seenZ[zid] then return end
            if type(AP.IsZoneInstance) == "function" and not AP:IsZoneInstance(zid) then return end
            seenZ[zid] = true
            local za = AP:GetZoneAnalysis(zid, { scope = st.scope, diffId = st.diffId, runLoot = st.runZone == zid,
                excludeHeavyQuests = AP:GetSetting("excludeHeavyQuests") ~= false, excludeGreen = hideGreen })
            if za and (za.totalPool or 0) > 0 then
                local zone = {}
                for key, value in pairs(za) do zone[key] = value end
                zone.isLocked = lockedMap and lockedMap[zid] or false
                table.insert(raw, zone)
            end
        end
        if AP.Data and AP.Data.Zones then
            for zid in pairs(AP.Data.Zones) do
                if (AP.Data.ZoneItems and AP.Data.ZoneItems[zid]) or (AP.serverZoneItems and AP.serverZoneItems[zid]) then
                    AddZoneCandidate(zid)
                end
            end
        end
        if AP.serverZoneItems then
            for zid in pairs(AP.serverZoneItems) do
                AddZoneCandidate(zid)
            end
        end
        table.sort(raw, function(a, b)
            local aNeed = ((a.newCount or 0) + (a.forgeCount or 0)) > 0
            local bNeed = ((b.newCount or 0) + (b.forgeCount or 0)) > 0
            if aNeed ~= bNeed then return aNeed end
            local aStat = a.totalRemainStats or 0
            local bStat = b.totalRemainStats or 0
            if aStat ~= bStat then return aStat > bStat end
            local aRem = (a.newCount or 0) + (a.forgeCount or 0)
            local bRem = (b.newCount or 0) + (b.forgeCount or 0)
            if aRem ~= bRem then return aRem > bRem end
            return (a.zoneName or "") < (b.zoneName or "")
        end)
        local qNorm = (st.query ~= "") and AP.NormWords(st.query) or nil
        local zones = {}
        for _, z in ipairs(raw) do
            local ok = true
            if qNorm then
                local zHit = AP.NormWords(z.zoneName or ""):find(qNorm, 1, true) ~= nil
                if not zHit then
                    ok = CollectStandaloneZoneItems(z, true) == true
                end
            end
            if ok then table.insert(zones, z) end
        end
        local foundSel = false
        for _, z in ipairs(zones) do
            if z.zoneId == st.selZoneId then foundSel = true; break end
        end
        if qNorm and (not st.preserveSel) and (st._queryChanged or not foundSel) then
            for _, z in ipairs(zones) do
                if AP.Norm(z.zoneName or ""):find(qNorm, 1, true) then
                    st.selZoneId = z.zoneId
                    st.selZoneName = z.zoneName
                    foundSel = true
                    break
                end
            end
        end
        st.preserveSel = false
        st._queryChanged = false
        if not foundSel and zones[1] then
            st.selZoneId = zones[1].zoneId
            st.selZoneName = zones[1].zoneName
        end
        st.zones = zones
        for _, b in ipairs(instFrame.statusBtns or {}) do
            PS.PaintBtn(b, (b.id == st.status) and "gold" or "dark")
        end
        if instFrame.noGreenBtn then
            PS.PaintBtn(instFrame.noGreenBtn, hideGreen and "green" or "dark")
        end
        local zsf = instFrame.zoneScroll
        local zRows = instFrame.zoneRows or {}
        if st.scrollToSel and st.selZoneId then
            local selIdx = nil
            for idx, z in ipairs(zones) do
                if z.zoneId == st.selZoneId then selIdx = idx; break end
            end
            st.scrollToSel = false
            if zsf and zsf.SetTotal then
                zsf:SetTotal(#zones, false)
                if selIdx and zsf._ScrollTo then
                    local zOff = math.max(0, math.min(math.max(0, #zones - #zRows), selIdx - 4))
                    if zOff > 0 then zsf._ScrollTo(zOff) end
                end
            else
                RenderStandaloneZoneRows()
            end
        elseif zsf and zsf.SetTotal then
            zsf:SetTotal(#zones, true)
        else
            RenderStandaloneZoneRows()
        end
        RefreshStandaloneItems()
    end

    local function CreateStandaloneInstanceFrame()
        if instFrame then return instFrame end
        local f = CreateFrame("Frame", "AttuneParserInstanceFrame", UIParent)
        f:SetSize(780, 520)
        f:SetPoint("CENTER", 0, 0)
        f:SetFrameStrata("HIGH")
        f:SetToplevel(true)
        f:SetClampedToScreen(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        PS.ApplyWindow(f)
        table.insert(UISpecialFrames, "AttuneParserInstanceFrame")

        local emb = PS.MakeMedallion(f, 22, "ii_world", "Interface\\Icons\\INV_Misc_Map_01", false)
        emb:SetPoint("TOPLEFT", 14, -10)
        local title = PS.MakeText(f, "H", 15, "GameFontHighlight")
        title:SetPoint("TOPLEFT", 42, -12)
        title:SetText("|cfffce08cВещи по инстам (AttuneParser)|r")

        local closeBtn = CreateFrame("Button", nil, f)
        closeBtn:SetPoint("TOPRIGHT", -10, -10)
        PS.StyleClose(closeBtn, 24)
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        local stBtns = {}
        local sx = 16
        for _, fd in ipairs(INST_STATUS_BTNS) do
            local b = PS.MakeBtn(f, fd.w, 20, fd.label, "dark")
            PS.StylePill(b, "dark")
            b:SetPoint("TOPLEFT", sx, -52)
            b.id = fd.id
            b:SetScript("OnClick", function()
                st.status = fd.id
                if f.itemScroll then f.itemScroll.offset = 0 end
                RefreshStandaloneAll()
            end)
            table.insert(stBtns, b)
            sx = sx + fd.w + 4
        end
        f.statusBtns = stBtns

        local noGreenBtn = PS.MakeBtn(f, 78, 20, "Без зелени", "dark")
        PS.StylePill(noGreenBtn, "dark")
        noGreenBtn:SetPoint("TOPLEFT", sx + 4, -52)
        noGreenBtn:SetScript("OnClick", function()
            AP:SetSetting("excludeGreen", not (AP:GetSetting("excludeGreen") == true))
            if f.itemScroll then f.itemScroll.offset = 0 end
            RefreshStandaloneAll()
        end)
        noGreenBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
            GameTooltip:SetText("|cffffd200Фильтр зелени (Необычные)|r")
            GameTooltip:AddLine("Скрывает зеленые предметы необычного качества из списка добычи и счетчиков инстов (например, мировую зелень с треша в рейдах).", 0.9, 0.9, 0.9, true)
            GameTooltip:Show()
        end)
        noGreenBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        f.noGreenBtn = noGreenBtn
        sx = sx + 78 + 8

        local sWrap = CreateFrame("Frame", nil, f)
        sWrap:SetPoint("TOPLEFT", sx, -52)
        sWrap:SetPoint("RIGHT", f, "RIGHT", -16, 0)
        sWrap:SetHeight(20)
        PS.StyleInput(sWrap)
        local sEdit = CreateFrame("EditBox", "AttuneParserInstanceSearchBox", sWrap)
        sEdit:SetAllPoints(sWrap)
        if sEdit.SetTextInsets then sEdit:SetTextInsets(8, 22, 0, 0) end
        PS.WireEditBox(sEdit, sWrap)
        PS.ApplyFont(sEdit, "R", 12)
        if sEdit.SetFrameLevel and sWrap.GetFrameLevel then sEdit:SetFrameLevel((sWrap:GetFrameLevel() or 1) + 2) end
        local sPh = PS.MakeText(sWrap, "R", 11.5, "GameFontDisableSmall")
        sPh:SetPoint("LEFT", sWrap, "LEFT", 8, 0)
        sPh:SetText("Поиск вещи или инста...")
        local sClr = PS.MakeBtn(sWrap, 18, 18, "x", "dark")
        sClr:SetPoint("RIGHT", sWrap, "RIGHT", -1, 0)
        if sClr.SetFrameLevel and sEdit.GetFrameLevel then sClr:SetFrameLevel((sEdit:GetFrameLevel() or 1) + 2) end
        sClr:Hide()
        sClr:SetScript("OnClick", function()
            if AP.Cancel then AP.Cancel("ap_inst_search") end
            f._suppressSearch = true
            sEdit:SetText("")
            f._suppressSearch = false
            st.query = ""
            st._queryChanged = false
            sPh:Show(); sClr:Hide()
            if sEdit.ClearFocus then sEdit:ClearFocus() end
            RefreshStandaloneAll()
        end)
        sEdit:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
        sEdit:SetScript("OnEnterPressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
        sEdit:SetScript("OnTextChanged", function(self)
            local txt = self:GetText() or ""
            st.query = txt
            if txt ~= "" then sPh:Hide(); sClr:Show() else sPh:Show(); sClr:Hide() end
            if f._suppressSearch then return end
            st._queryChanged = true
            AP.After(0.10, function()
                if instFrame and instFrame:IsShown() then RefreshStandaloneAll() end
            end, "ap_inst_search")
        end)
        f.searchEdit = sEdit
        f.searchPh = sPh
        f.searchClr = sClr

        local leftBox = CreateFrame("Frame", nil, f)
        leftBox:SetPoint("TOPLEFT", 16, -78)
        leftBox:SetSize(252, 404)
        leftBox:SetBackdrop(BD_SOLID_1)
        leftBox:SetBackdropColor(0.022, 0.026, 0.036, 0.30)
        leftBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.10)
        local zsf = PS.AttachScroll(leftBox, INST_VIS_Z * INST_ROW_Z, INST_ROW_Z, INST_VIS_Z, function() RenderStandaloneZoneRows() end)
        zsf:SetPoint("TOPLEFT", leftBox, "TOPLEFT", 2, -3)
        zsf:SetPoint("BOTTOMRIGHT", leftBox, "BOTTOMRIGHT", -4, 3)
        f.zoneScroll = zsf
        leftBox:EnableMouseWheel(true)
        leftBox:SetScript("OnMouseWheel", function(_, d) if zsf._OnWheel then zsf:_OnWheel(d) end end)
        local zRows = {}
        for i = 1, INST_VIS_Z do
            local r = CreateFrame("Button", nil, leftBox)
            r:SetSize(222, INST_ROW_Z - 2)
            r:SetPoint("TOPLEFT", 4, -(i - 1) * INST_ROW_Z - 4)
            PS.StyleScrollRow(r, i % 2 == 1)
            local selBg = r:CreateTexture(nil, "BORDER")
            selBg:SetPoint("TOPLEFT", 1, -1)
            selBg:SetPoint("BOTTOMRIGHT", -1, 1)
            selBg:SetTexture(0.86, 0.68, 0.22, 0.16)
            selBg:Hide()
            r._selBg = selBg
            local ic = r:CreateTexture(nil, "ARTWORK")
            ic:SetSize(22, 22)
            ic:SetPoint("LEFT", 4, 1)
            ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r.icon = ic
            local nm = PS.MakeText(r, "B", 11.5)
            nm:SetPoint("TOPLEFT", ic, "TOPRIGHT", 5, 0)
            nm:SetPoint("RIGHT", r, "RIGHT", -38, 0)
            nm:SetJustifyH("LEFT")
            if nm.SetWordWrap then nm:SetWordWrap(false) end
            r.name = nm
            local pt = PS.MakeText(r, "B", 11)
            pt:SetPoint("TOPRIGHT", -4, -3)
            pt:SetJustifyH("RIGHT")
            r.pctTxt = pt
            local sub = PS.MakeText(r, "R", 10.5, "GameFontDisableSmall")
            sub:SetPoint("BOTTOMLEFT", ic, "BOTTOMRIGHT", 5, 2)
            sub:SetPoint("RIGHT", r, "RIGHT", -4, 0)
            sub:SetJustifyH("LEFT")
            if sub.SetWordWrap then sub:SetWordWrap(false) end
            r.sub = sub
            r:SetScript("OnClick", function(self)
                if not self.zoneRec then return end
                if st.selZoneId ~= self.zoneRec.zoneId then
                    st.diffId, st.runZone = nil, nil
                end
                st.selZoneId = self.zoneRec.zoneId
                st.selZoneName = self.zoneRec.zoneName
                st.hlItemId = nil
                if f.itemScroll then f.itemScroll.offset = 0 end
                RenderStandaloneZoneRows()
                RefreshStandaloneItems()
            end)
            zRows[i] = r
        end
        f.zoneRows = zRows

        local banner = CreateFrame("Frame", nil, f)
        banner:SetPoint("TOPLEFT", leftBox, "TOPRIGHT", 8, 0)
        banner:SetPoint("RIGHT", f, "RIGHT", -16, 0)
        banner:SetHeight(44)
        banner:SetBackdrop(BD_FILL)
        banner:SetBackdropColor(0.035, 0.040, 0.055, 0.44)
        do
            local bl = banner:CreateTexture(nil, "BORDER")
            bl:SetHeight(1)
            bl:SetPoint("BOTTOMLEFT", 6, 0)
            bl:SetPoint("BOTTOMRIGHT", -6, 0)
            bl:SetTexture("Interface\\Buttons\\WHITE8X8")
            bl:SetVertexColor(0.62, 0.52, 0.28, 0.16)
        end
        f.selIcon = banner:CreateTexture(nil, "ARTWORK")
        f.selIcon:SetSize(30, 30)
        f.selIcon:SetPoint("LEFT", 8, 0)
        f.selIcon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        f.selTitle = PS.MakeText(banner, "H", 14, "GameFontHighlight")
        f.selTitle:SetPoint("TOPLEFT", f.selIcon, "TOPRIGHT", 8, -2)
        f.selTitle:SetPoint("RIGHT", banner, "RIGHT", -8, 0)
        f.selTitle:SetJustifyH("LEFT")
        f.selSub = PS.MakeText(banner, "R", 11.5)
        f.selSub:SetPoint("BOTTOMLEFT", f.selIcon, "BOTTOMRIGHT", 8, 2)
        f.selSub:SetPoint("RIGHT", banner, "RIGHT", -8, 0)
        f.selSub:SetJustifyH("LEFT")

        local rightBox = CreateFrame("Frame", nil, f)
        rightBox:SetPoint("TOPLEFT", banner, "BOTTOMLEFT", 0, -6)
        rightBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 38)
        rightBox:SetBackdrop(BD_SOLID_1)
        rightBox:SetBackdropColor(0.022, 0.026, 0.036, 0.24)
        rightBox:SetBackdropBorderColor(0.45, 0.42, 0.34, 0.09)
        do
            local eb = CreateFrame("Frame", nil, rightBox)
            eb:SetSize(320, 74)
            eb:SetPoint("CENTER", rightBox, "CENTER", 0, 8)
            eb:Hide()
            local et = PS.MakeText(eb, "R", 11.5)
            et:SetPoint("TOP", eb, "TOP", 0, -4)
            et:SetWidth(310)
            et:SetJustifyH("CENTER")
            et:SetText("|cff94a3b8В выбранном фильтре предметов нет.|r")
            local rb = PS.MakeBtn(eb, 146, 22, "Сбросить фильтры", "dark")
            rb:SetPoint("BOTTOM", eb, "BOTTOM", 0, 4)
            rb:SetScript("OnClick", function()
                if AP.Cancel then AP.Cancel("ap_inst_search") end
                st.status = "need"
                st.diffId, st.runZone = nil, nil
                st.query = ""
                st._queryChanged = false
                f._suppressSearch = true
                if f.searchEdit then f.searchEdit:SetText("") end
                f._suppressSearch = false
                if f.searchPh then f.searchPh:Show() end
                if f.searchClr then f.searchClr:Hide() end
                RefreshStandaloneAll()
            end)
            f._emptyBox = eb
        end
        local isf = PS.AttachScroll(rightBox, INST_VIS_I * INST_ROW_I, INST_ROW_I, INST_VIS_I, function() RenderStandaloneItemRows() end)
        isf:SetPoint("TOPLEFT", rightBox, "TOPLEFT", 2, -3)
        isf:SetPoint("BOTTOMRIGHT", rightBox, "BOTTOMRIGHT", -4, 3)
        f.itemScroll = isf
        rightBox:EnableMouseWheel(true)
        rightBox:SetScript("OnMouseWheel", function(_, d) if isf._OnWheel then isf:_OnWheel(d) end end)
        local iRows = {}
        for i = 1, INST_VIS_I do
            local r = CreateFrame("Button", nil, rightBox)
            r:SetSize(468, INST_ROW_I - 2)
            r:SetPoint("TOPLEFT", 4, -(i - 1) * INST_ROW_I - 4)
            r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            r.bg = r:CreateTexture(nil, "BACKGROUND")
            r.bg:SetPoint("TOPLEFT", 1, -1)
            r.bg:SetPoint("BOTTOMRIGHT", -1, 1)
            r.bg:SetTexture("Interface\\Buttons\\WHITE8X8")
            r.bg:SetVertexColor(0.055, 0.062, 0.085, (i % 2 == 1) and 0.44 or 0.16)
            local sep = r:CreateTexture(nil, "BORDER")
            sep:SetHeight(1)
            sep:SetPoint("BOTTOMLEFT", 6, 0)
            sep:SetPoint("BOTTOMRIGHT", -6, 0)
            sep:SetTexture("Interface\\Buttons\\WHITE8X8")
            sep:SetVertexColor(0.42, 0.46, 0.56, 0.09)
            local bar = r:CreateTexture(nil, "OVERLAY")
            bar:SetWidth(2)
            bar:SetPoint("TOPLEFT", r, "TOPLEFT", 1, -4)
            bar:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 1, 4)
            bar:SetTexture("Interface\\Buttons\\WHITE8X8")
            bar:SetVertexColor(0.38, 0.72, 0.92, 0.65)
            r.bar = bar
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints(r)
            hl:SetTexture("Interface\\Buttons\\WHITE8X8")
            hl:SetVertexColor(0.95, 0.78, 0.36, 0.14)
            r:SetHighlightTexture(hl)
            r.icon = r:CreateTexture(nil, "ARTWORK")
            r.icon:SetSize(24, 24)
            r.icon:SetPoint("LEFT", 4, 0)
            r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r.name = PS.MakeText(r, "B", 11.5)
            r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, -1)
            r.name:SetPoint("RIGHT", r, "RIGHT", -122, 0)
            r.name:SetJustifyH("LEFT")
            if r.name.SetWordWrap then r.name:SetWordWrap(false) end
            r.source = PS.MakeText(r, "R", 10.5, "GameFontDisableSmall")
            r.source:SetPoint("BOTTOMLEFT", r.icon, "BOTTOMRIGHT", 6, 1)
            r.source:SetPoint("RIGHT", r, "RIGHT", -122, 0)
            r.source:SetJustifyH("LEFT")
            if r.source.SetWordWrap then r.source:SetWordWrap(false) end
            r.status = PS.MakeText(r, "B", 11)
            r.status:SetPoint("TOPRIGHT", -6, -3)
            r.status:SetJustifyH("RIGHT")
            r.gain = PS.MakeText(r, "B", 11)
            r.gain:SetPoint("BOTTOMRIGHT", -6, 3)
            r.gain:SetJustifyH("RIGHT")
            r:SetScript("OnEnter", function(self)
                local it = self.itemData
                if not it then return end
                PS.AnchorSideTooltip(GameTooltip, self, f)
                AP:BuildItemTooltip(GameTooltip, it.id, {
                    sfx = it.sfx, link = it.link, name = it.name, quality = it.quality,
                    zoneId = it.zoneId, maxSources = 6, variants = it.variants,
                    hint = "|cff94a3b8ЛКМ: осмотр | Shift+ЛКМ: в чат | Ctrl+ЛКМ: примерить|r",
                })
                GameTooltip:Show()
                if type(AP.CanHeroAbsorb) == "function" and not AP:CanHeroAbsorb(it.id, it.link) then
                    if type(AP.InvalidateZoneCache) == "function" then AP:InvalidateZoneCache(it.zoneId) end
                    if type(AP.After) == "function" then
                        AP.After(0.15, function()
                            if instFrame and instFrame:IsShown() then
                                RefreshStandaloneAll()
                            end
                        end, "ap_inst_prune")
                    end
                end
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            r:SetScript("OnClick", function(self)
                local it = self.itemData
                if not it then return end
                if IsControlKeyDown() then
                    AP:InsertItemLink(it.id, it.link, it.name, it.quality)
                    return
                end
                local activeChat = (type(ChatEdit_GetActiveWindow) == "function") and ChatEdit_GetActiveWindow()
                if IsShiftKeyDown() or (IsModifiedClick and IsModifiedClick("CHATLINK")) or activeChat then
                    AP:InsertItemLink(it.id, it.link, it.name, it.quality)
                    return
                end
                local fullLk, rawRef = AP:GetItemHyperlink(it.id, it.link, it.name, it.quality)
                if rawRef and type(SetItemRef) == "function" then
                    pcall(SetItemRef, rawRef, fullLk or rawRef, "LeftButton")
                    local ir = rawget(_G, "ItemRefTooltip")
                    if ir and ir:IsShown() then RaiseFrameFront(ir) end
                elseif fullLk and _G.ItemRefTooltip and type(_G.ItemRefTooltip.SetHyperlink) == "function" then
                    _G.ItemRefTooltip:SetOwner(UIParent, "ANCHOR_PRESERVE")
                    pcall(_G.ItemRefTooltip.SetHyperlink, _G.ItemRefTooltip, rawRef or fullLk)
                    if type(AP.AppendSourcesLines) == "function" then
                        AP:AppendSourcesLines(_G.ItemRefTooltip, it.id, 6)
                    end
                    _G.ItemRefTooltip:Show()
                else
                    AP:InsertItemLink(it.id, it.link, it.name, it.quality)
                end
            end)
            iRows[i] = r
        end
        f.itemRows = iRows

        local foot = PS.MakeText(f, "R", 11)
        foot:SetPoint("BOTTOMLEFT", 16, 14)
        foot:SetText("|cff64748bЛКМ: осмотр вещи  |  Shift+ЛКМ: в чат  |  Ctrl+ЛКМ: примерить|r")

        f:SetScript("OnShow", function(self) RaiseFrameFront(self) end)
        f:SetScript("OnHide", function()
            if AP.Cancel then AP.Cancel("ap_inst_search") end
            if sEdit.ClearFocus then sEdit:ClearFocus() end
        end)
        f:Hide()
        instFrame = f
        return f
    end

    function AP:OpenInstanceItems(zoneIdOrName, optsOrName, maybeOpts)
        local opts = (type(optsOrName) == "table") and optsOrName or maybeOpts or {}
        local hintName = (type(optsOrName) == "string") and optsOrName or opts.zoneName
        local zid, zName = self:ResolveZoneReference(zoneIdOrName, hintName)

        if zid and zid > 0 and type(AP.IsZoneInstance) == "function" and not AP:IsZoneInstance(zid) then
            AP.Print(tostring(zName or zid) .. " - открытая локация (вещи по инстам недоступны).")
            return false
        end

        local ttpOpen = rawget(_G, "TalorianTP_OpenAnalysisForZone")
        if type(ttpOpen) == "function" and ttpOpen(zid, zName, opts) then return true end

        local f = CreateStandaloneInstanceFrame()
        if AP.Cancel then AP.Cancel("ap_inst_search") end
        st.scope = opts.scope == "account" and "account" or "hero"
        st.selZoneId = zid
        st.runZone = opts.runLoot and zid or nil
        st.selZoneName = zName
        st.diffId = (tonumber(opts.diffId) and tonumber(opts.diffId) > 0) and tonumber(opts.diffId) or nil
        st.preserveSel = (zid ~= nil)
        st._queryChanged = false
        st.scrollToSel = true
        st.targetItemId = opts.itemId or nil
        st.hlItemId = opts.itemId or nil
        st.query = opts.query or ""
        if opts.status then
            st.status = opts.status
        elseif opts.itemId or (opts.query and opts.query ~= "") then
            st.status = "all"
        elseif zid then
            local za = AP:GetZoneAnalysis(zid, { scope = st.scope, diffId = st.diffId, excludeHeavyQuests = AP:GetSetting("excludeHeavyQuests") ~= false })
            st.status = (za and ((za.newCount or 0) + (za.forgeCount or 0) == 0)) and "all" or "need"
        else
            st.status = "need"
        end
        if f.searchEdit then
            f._suppressSearch = true
            f.searchEdit:SetText(st.query)
            if st.query ~= "" then
                if f.searchPh then f.searchPh:Hide() end
                if f.searchClr then f.searchClr:Show() end
            else
                if f.searchPh then f.searchPh:Show() end
                if f.searchClr then f.searchClr:Hide() end
            end
            f._suppressSearch = false
        end
        if f.zoneScroll then f.zoneScroll.offset = 0 end
        if f.itemScroll then f.itemScroll.offset = 0 end
        f:Show()
        RaiseFrameFront(f)
        RefreshStandaloneAll()
        return true
    end

    AP._RefreshStandaloneInstance = function()
        if instFrame and instFrame:IsShown() then
            RefreshStandaloneAll()
        end
    end

    function AP:ToggleInstanceItems()
        local taf = rawget(_G, "TalorianAnalysisFrame")
        if taf and taf:IsShown() then
            taf:Hide()
            return false
        end
        if instFrame and instFrame:IsShown() then
            instFrame:Hide()
            return false
        end
        return AP:OpenInstanceItems()
    end
end

local function CreateMainWindow()
    if mainFrame then return mainFrame end
    local f = CreateFrame("Frame", "AttuneParserFrame", UIParent)
    f:SetSize(780, 580)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:Hide()
    PS.ApplyWindow(f)
    table.insert(UISpecialFrames, "AttuneParserFrame")
    mainFrame = f

    local emblem = PS.MakeMedallion(f, 30, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", true)
    emblem:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -12)
    f.emblem = emblem

    local hdr = PS.MakeText(f, "H", 18, "GameFontNormalLarge")
    hdr:SetPoint("TOPLEFT", f, "TOPLEFT", 54, -10)
    hdr:SetText("|cffffd200AttuneParser|r  |cff64748bv" .. tostring(AP.VERSION) .. "|r")

    f.subText = PS.MakeText(f, "R", 11.5)
    f.subText:SetPoint("TOPLEFT", f, "TOPLEFT", 54, -32)
    f.subText:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -32)
    f.subText:SetHeight(16)
    f.subText:SetJustifyH("LEFT")
    if f.subText.SetWordWrap then f.subText:SetWordWrap(false) end

    local closeBtn = CreateFrame("Button", nil, f)
    closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -10)
    PS.StyleClose(closeBtn, 24)
    closeBtn:SetScript("OnClick", function() f:Hide() end)

    f.claimBtn = PS.MakeBtn(f, 80, 22, "Вехи", "dark")
    PS.AttachBtnIcon(f.claimBtn, "ii_perks", "Interface\\Icons\\Achievement_General_StayClassy", 13)
    f.claimBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
    f.claimBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f.claimBtn:SetScript("OnClick", function(_, mouseBtn)
        local ms = AP:GetMilestonesSummary()
        if mouseBtn == "RightButton" then
            local queued
            if type(AP.RequestMilestonesSync) == "function" then
                queued = AP:RequestMilestonesSync(true)
            else
                queued = AP:RequestServerSync(true)
            end
            if queued then AP.Print("Обновление вех и наград добавлено в очередь.") end
            AP.After(0.5, function()
                AP:RefreshUI()
                if AP._RefreshMilestonesFrame then AP._RefreshMilestonesFrame() end
            end, "ap_ui_claim_hdr")
            return
        end
        if IsShiftKeyDown and IsShiftKeyDown() and (ms.batchCount or 0) > 0 then
            local n = AP:ClaimAllMilestones()
            AP.Chat("|cff40ff40[AttuneParser]|r Отправлено запросов на награды вех и разделов: " .. n)
            AP.After(0.6, function() AP:RefreshUI() end, "ap_ui_claim_hdr")
            return
        end
        if type(AP.ToggleMilestonesFrame) == "function" then
            AP:ToggleMilestonesFrame()
        elseif (ms.batchCount or 0) > 0 then
            local n = AP:ClaimAllMilestones()
            AP.Chat("|cff40ff40[AttuneParser]|r Отправлено запросов на награды вех: " .. n)
        else
            AP:OpenUI("summary")
        end
    end)
    f.claimBtn:SetScript("OnEnter", function(self)
        local ms = AP:GetMilestonesSummary()
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("|cffffd200Вехи и награды разделов|r")
        if not ms.loaded then
            GameTooltip:AddLine("Данные вех еще не загружены с сервера.", 0.9, 0.9, 0.9)
        else
            GameTooltip:AddLine(string.format("Поглощено: |cffffffff%d|r%s | К сбору: %s%d|r",
                ms.done or 0,
                ms.atzOn and (" | В титане: |cff2dd4bf" .. tostring(ms.titanDone or 0) .. "|r") or "",
                (ms.claimable or 0) > 0 and "|cff40ff40" or "|cff94a3b8", ms.claimable or 0), 1, 1, 1)
            if ms.atzOn then
                GameTooltip:AddLine(string.format("Эмблемы льда за разделы (неделя): |cff38bdf8%d / %d|r (ост. %d)%s",
                    ms.atzWeek or 0, ms.atzCap or 0, ms.atzLeft or 0,
                    (ms.capBlockedZone or 0) > 0 and (" |cfffbbf24[лимит: " .. ms.capBlockedZone .. "]|r") or ""), 0.9, 0.92, 0.96)
            end
            local all = (type(AP.GetAllRewardsList) == "function") and AP:GetAllRewardsList() or {}
            local shown = 0
            for _, m in ipairs(all) do
                if m.state == 1 or m.state == 4 or (m.state == 0 and m.t == "atm" and (m.need or 0) > (ms.done or 0)) or (m.state == 0 and m.t == "tit" and (m.need or 0) > (ms.titanDone or 0)) then
                    local rStr = m.rewText or (AP.FormatRewardItemsSummary and AP.FormatRewardItemsSummary(m)) or "награда"
                    if m.state == 1 then
                        local lbl = (m.t == "zt" and ("Титан: " .. (m.zoneName or "?")))
                            or (m.t == "zn" and ("Раздел: " .. (m.zoneName or "?")))
                            or (m.t == "tit" and ("Веха титан " .. tostring(m.need or 0)))
                            or (tostring(m.need or 0) .. " предм.")
                        GameTooltip:AddLine(string.format("  |cff40ff40[Готово]|r %s -> %s", lbl, rStr), 1, 1, 1)
                    elseif m.state == 4 then
                        GameTooltip:AddLine(string.format("  |cfffbbf24[Лимит]|r %s -> %s", m.zoneName or "Раздел", rStr), 0.95, 0.85, 0.55)
                    elseif m.t == "tit" then
                        GameTooltip:AddLine(string.format("  |cff2dd4bf[Титан %d]|r ост. %d -> %s", m.need or 0, math.max(0, (m.need or 0) - (ms.titanDone or 0)), rStr), 0.82, 0.88, 0.92)
                    else
                        GameTooltip:AddLine(string.format("  |cffffd200[%d]|r ост. %d -> %s", m.need or 0, math.max(0, (m.need or 0) - (ms.done or 0)), rStr), 0.85, 0.85, 0.85)
                    end
                    shown = shown + 1
                    if shown >= 5 then break end
                end
            end
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("|cff94a3b8ЛКМ: открыть окно вех и наград\nShift+ЛКМ: забрать все доступные\nПКМ: обновить с сервера|r", 1, 1, 1)
        GameTooltip:Show()
    end)
    f.claimBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f.ejBtn = PS.MakeBtn(f, 104, 22, "Вещи инстов", "dark")
    PS.AttachBtnIcon(f.ejBtn, "ii_faq", "Interface\\Icons\\INV_Misc_Bag_08", 13)
    f.ejBtn:SetPoint("RIGHT", f.claimBtn, "LEFT", -4, 0)
    if f.ejBtn.RegisterForClicks then f.ejBtn:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    f.ejBtn:SetScript("OnClick", function(_, mouseBtn)
        if (mouseBtn == "RightButton" or IsShiftKeyDown()) and type(AP.ToggleEncounterJournal) == "function" then
            AP:ToggleEncounterJournal()
        elseif type(AP.ToggleInstanceItems) == "function" then
            AP:ToggleInstanceItems()
        elseif type(AP.OpenInstanceItems) == "function" then
            AP:OpenInstanceItems()
        end
    end)
    f.ejBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("|cffffd200Вещи по инстам|r")
        GameTooltip:AddLine("ЛКМ: открыть или закрыть список вещей по рейдам и подземельям.", 0.9, 0.9, 0.9)
        GameTooltip:AddLine("ПКМ: Путеводитель по приключениям.", 0.65, 0.7, 0.78)
        GameTooltip:Show()
    end)
    f.ejBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f.atlasBtn = PS.MakeBtn(f, 70, 22, "Атлас", "dark")
    PS.AttachBtnIcon(f.atlasBtn, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", 13)
    f.atlasBtn:SetPoint("RIGHT", f.ejBtn, "LEFT", -4, 0)
    f.atlasBtn:SetScript("OnClick", function() AP:OpenAtlas() end)
    f.atlasBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("|cffffd200Атлас Поглощения|r")
        GameTooltip:AddLine("ЛКМ: открыть встроенный серверный Атлас Поглощения.", 0.9, 0.9, 0.9)
        GameTooltip:Show()
    end)
    f.atlasBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f.talBtn = PS.MakeBtn(f, 88, 22, "Талориан", "green")
    PS.AttachBtnIcon(f.talBtn, "hi_qnav_s", "Interface\\Icons\\Spell_Arcane_TeleportMoonglade", 13)
    f.talBtn:SetPoint("RIGHT", f.atlasBtn, "LEFT", -4, 0)
    f.talBtn:SetScript("OnClick", function() AP:OpenTalorianUI() end)
    f.talBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        GameTooltip:SetText("|cffffd200Спутник Талориан|r")
        GameTooltip:AddLine("ЛКМ: открыть окно телепортов и настройки Талориана.", 0.9, 0.9, 0.9)
        GameTooltip:Show()
    end)
    f.talBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    local tabDefs = {
        { key = "top", label = "Топ инстов", w = 120, tip = "Показывает, в каком рейде или подземелье больше всего новых или недокованных вещей." },
        { key = "summary", label = "Обзор и Дары", w = 120, blockKey = "blkTabSummary", tip = "Общий прогресс коллекции, награды вех, формулы опыта и ваши запасы пыли." },
        { key = "bags", label = "Сумки и Ковка", w = 120, blockKey = "blkTabBags", tip = "Все еще не поглощенные и недокованные вещи из сумок, банка, Сборщика и гильдбанка." },
        { key = "sets", label = "Сеты T9 / T10", w = 120, blockKey = "blkTabSets", tip = "Наглядная таблица комплектов T9 и T10: сразу видно, каких кусков не хватает." },
        { key = "settings", label = "Настройки", w = 120, tip = "Включение/отключение лишних блоков интерфейса, виджетов и мастер настройки." },
        { key = "server", label = "События и Боссы", w = 120, blockKey = "blkTabServer", tip = "Настройки автопоглощения, авторазбора, Банка вещей и таймеры мировых боссов." },
    }
    f.tabDefs = tabDefs
    f.tabBtns = {}
    f.tabPanels = {}
    for _, td in ipairs(tabDefs) do
        local tb = PS.MakeBtn(f, td.w, 26, td.label, "dark")
        PS.StyleTab(tb, "dark")
        PS.ApplyFont(tb.label, "B", 13)
        tb:SetScript("OnClick", function() AP:OpenUI(td.key) end)
        if td.tip then
            tb:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
                GameTooltip:SetText("|cffffd200" .. td.label .. "|r")
                GameTooltip:AddLine(td.tip, 0.92, 0.94, 0.97, true)
                GameTooltip:Show()
            end)
            tb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        end
        f.tabBtns[td.key] = tb
    end

    local tabDiv = f:CreateTexture(nil, "ARTWORK")
    tabDiv:SetTexture("Interface\\Buttons\\WHITE8X8")
    tabDiv:SetVertexColor(0.95, 0.78, 0.28, 0.18)
    tabDiv:SetHeight(1)
    tabDiv:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -87)
    tabDiv:SetPoint("TOPRIGHT", f, "TOPRIGHT", -18, -87)

    function f.RelayoutTabs()
        local visTabs = {}
        local activeVis = false
        for _, td in ipairs(tabDefs) do
            local btn = f.tabBtns[td.key]
            local vis = (not td.blockKey) or (type(AP.IsBlockEnabled) ~= "function") or AP:IsBlockEnabled(td.blockKey)
            if vis then
                visTabs[#visTabs + 1] = btn
                if f.activeTab == td.key then activeVis = true end
            else
                btn:Hide()
            end
        end
        local nVis = math.max(1, #visTabs)
        local gap = 5
        local tw = math.floor((744 - (nVis - 1) * gap) / nVis)
        local xPos = 18
        for _, btn in ipairs(visTabs) do
            btn:SetSize(tw, 26)
            btn:ClearAllPoints()
            btn:SetPoint("TOPLEFT", f, "TOPLEFT", xPos, -58)
            btn:Show()
            xPos = xPos + tw + gap
        end
        if not activeVis then
            f.activeTab = "top"
        end
    end
    f.RelayoutTabs()

    local content = CreateFrame("Frame", nil, f)
    content:SetPoint("TOPLEFT", f, "TOPLEFT", 18, -92)
    content:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -18, 16)
    f.content = content

    -- Lazy-build tab panels on first visit (cuts first minimap click from ~519 C++ frames to ~125!)
    -- Metatable __index transparently constructs a tab if external code or tests access f.tabPanels[key].
    local tabBuilders = {
        top = BuildTopTab,
        summary = BuildSummaryTab,
        bags = BuildBagsTab,
        sets = BuildSetsTab,
        settings = BuildSettingsTab,
        server = function(parent)
            if type(AP.BuildServerSyncTab) == "function" then
                return AP.BuildServerSyncTab(parent)
            end
            return CreateFrame("Frame", nil, parent)
        end,
    }
    f._tabBuilders = tabBuilders
    local function EnsureTabPanel(key)
        local existing = rawget(f.tabPanels, key)
        if existing then return existing end
        local builder = tabBuilders[key]
        if type(builder) ~= "function" then return nil end
        local panel = builder(content)
        if panel and panel.Hide then panel:Hide() end
        rawset(f.tabPanels, key, panel)
        return panel
    end
    f.EnsureTabPanel = EnsureTabPanel
    setmetatable(f.tabPanels, {
        __index = function(_, key)
            return EnsureTabPanel(key)
        end,
    })

    f.activeTab = "top"
    f:SetScript("OnShow", function()
        PlaySound("igCharacterInfoOpen")
        AP:RefreshUI()
    end)
    f:SetScript("OnHide", function()
        local eb = rawget(_G, "AttuneParserGithubLinkEditBox")
        if eb and eb.ClearFocus then eb:ClearFocus() end
        local bb = rawget(_G, "AttuneParserBugLinkEditBox")
        if bb and bb.ClearFocus then bb:ClearFocus() end
        PlaySound("igCharacterInfoClose")
    end)
    return f
end

function AP:RefreshUI()
    if not mainFrame or not mainFrame:IsShown() then return end
    RefreshHeaderAndFooter()
    if mainFrame.activeTab ~= "settings" then
        local eb = rawget(_G, "AttuneParserGithubLinkEditBox")
        if eb and eb.ClearFocus then eb:ClearFocus() end
        local bb = rawget(_G, "AttuneParserBugLinkEditBox")
        if bb and bb.ClearFocus then bb:ClearFocus() end
    end
    local activeKey = mainFrame.activeTab or "top"
    if mainFrame.EnsureTabPanel then
        mainFrame.EnsureTabPanel(activeKey)
    end
    for k, panel in pairs(mainFrame.tabPanels) do
        if k == activeKey then
            panel:Show()
            if panel.RefreshData then panel.RefreshData() end
        else
            panel:Hide()
        end
    end
end

do
    local onboardingFrame = nil

    function AP:ShowOnboardingWizard(force)
        if not force and self:GetSetting("uiOnboardingDone") == true then
            return nil
        end
        if onboardingFrame then
            onboardingFrame:Show()
            if onboardingFrame.RefreshRows then onboardingFrame:RefreshRows() end
            RaiseFrameFront(onboardingFrame)
            return onboardingFrame
        end

        local wf = CreateFrame("Frame", "AP_OnboardingFrame", UIParent)
        wf:SetSize(610, 514)
        wf:SetPoint("CENTER", 20, -10)
        wf:SetFrameStrata("DIALOG")
        wf:SetToplevel(true)
        wf:EnableMouse(true)
        wf:SetMovable(true)
        wf:RegisterForDrag("LeftButton")
        wf:SetScript("OnDragStart", wf.StartMoving)
        wf:SetScript("OnDragStop", wf.StopMovingOrSizing)
        wf:SetClampedToScreen(true)
        PS.ApplyWindow(wf, 58)
        table.insert(UISpecialFrames, "AP_OnboardingFrame")
        wf:SetScript("OnHide", function()
            if type(AP.SetSetting) == "function" and AP:GetSetting("uiOnboardingDone") ~= true then
                AP:SetSetting("uiOnboardingDone", true)
            end
        end)

        local wEmblem = PS.MakeMedallion(wf, 28, "ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", true)
        wEmblem:SetPoint("TOPLEFT", wf, "TOPLEFT", 14, -12)

        local wTitle = PS.MakeText(wf, "H", 15, "GameFontHighlightLarge")
        wTitle:SetPoint("TOPLEFT", 50, -11)
        wTitle:SetText("|cffffd200Настройка интерфейса AttuneParser v" .. tostring(AP.VERSION) .. "|r")

        local wSub = PS.MakeText(wf, "R", 11.5)
        wSub:SetPoint("TOPLEFT", 50, -31)
        wSub:SetPoint("TOPRIGHT", -46, -31)
        wSub:SetJustifyH("LEFT")
        wSub:SetText("|cffc8bea8Отметьте нужные вкладки, карточки и подсказки (изменения применяются сразу). Открыть позже: Настройки или /ap blocks.|r")

        local wClose = CreateFrame("Button", nil, wf)
        wClose:SetPoint("TOPRIGHT", wf, "TOPRIGHT", -12, -12)
        PS.StyleClose(wClose, 24)
        wClose:SetScript("OnClick", function()
            AP:SetSetting("uiOnboardingDone", true)
            wf:Hide()
        end)

        local preLbl = PS.MakeText(wf, "B", 11.5, "GameFontNormalSmall")
        preLbl:SetPoint("TOPLEFT", 16, -66)
        preLbl:SetText("|cffffd200Готовые наборы:|r")

        wf.presetFullBtn = PS.MakeBtn(wf, 146, 22, "Все включено (Полный)", "green")
        wf.presetFullBtn:SetPoint("TOPLEFT", wf, "TOPLEFT", 128, -61)
        wf.presetFullBtn:SetScript("OnClick", function()
            AP:ApplyUIBlockPreset("full")
            wf:RefreshRows()
        end)

        wf.presetMinBtn = PS.MakeBtn(wf, 152, 22, "Минимум (Только Топ)", "dark")
        wf.presetMinBtn:SetPoint("TOPLEFT", wf, "TOPLEFT", 280, -61)
        wf.presetMinBtn:SetScript("OnClick", function()
            AP:ApplyUIBlockPreset("minimal")
            wf:RefreshRows()
        end)

        wf.presetFarmBtn = PS.MakeBtn(wf, 156, 22, "Фарм и Ковка", "dark")
        wf.presetFarmBtn:SetPoint("TOPLEFT", wf, "TOPLEFT", 438, -61)
        wf.presetFarmBtn:SetScript("OnClick", function()
            AP:ApplyUIBlockPreset("farm")
            wf:RefreshRows()
        end)

        local listBox = CreateFrame("Frame", nil, wf)
        listBox:SetPoint("TOPLEFT", 14, -90)
        listBox:SetPoint("BOTTOMRIGHT", -14, 48)
        PS.StyleBox(listBox, 0.44, false)
        listBox:SetBackdropBorderColor(0.48, 0.44, 0.34, 0.09)

        local VIS = 7
        local ROW_H = 51
        local rows = {}
        local defs = AP.UI_BLOCK_DEFS or {}
        local sf
        sf = PS.AttachScroll(listBox, VIS * ROW_H, ROW_H, VIS, function()
            if wf.RenderRows then wf:RenderRows() end
        end)
        sf:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
        sf:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -4, 4)
        wf.sf = sf

        for i = 1, VIS do
            local r = CreateFrame("Button", nil, sf)
            r:SetHeight(ROW_H - 2)
            r:SetPoint("TOPLEFT", sf, "TOPLEFT", 0, -(i - 1) * ROW_H)
            r:SetPoint("TOPRIGHT", sf, "TOPRIGHT", -16, -(i - 1) * ROW_H)
            PS.StyleScrollRow(r, (i % 2) == 1)

            local chk = CreateFrame("Frame", nil, r)
            chk:SetSize(18, 18)
            chk:SetPoint("TOPLEFT", r, "TOPLEFT", 8, -8)
            PS.StyleBox(chk, 0.72, false)
            r.chk = chk

            local mk = PS.MakeText(chk, "B", 11.5, "GameFontNormal")
            mk:SetPoint("CENTER", 0, 0)
            r.mk = mk

            local ttl = PS.MakeText(r, "B", 12, "GameFontNormalSmall")
            ttl:SetPoint("TOPLEFT", chk, "TOPRIGHT", 8, 1)
            ttl:SetPoint("RIGHT", r, "RIGHT", -8, 0)
            ttl:SetJustifyH("LEFT")
            r.ttl = ttl

            local dsc = PS.MakeText(r, "R", 11)
            dsc:SetPoint("TOPLEFT", ttl, "BOTTOMLEFT", 0, -2)
            dsc:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", -8, 4)
            dsc:SetJustifyH("LEFT")
            dsc:SetJustifyV("TOP")
            dsc:SetTextColor(0.68, 0.74, 0.82)
            r.dsc = dsc

            r:SetScript("OnClick", function(self)
                if not self._def then return end
                local cur = AP:GetSetting(self._def.key) == true
                AP:SetSetting(self._def.key, not cur)
                wf:RefreshRows()
            end)
            rows[i] = r
        end
        wf.rows = rows

        function wf:RenderRows()
            local curDefs = AP.UI_BLOCK_DEFS or {}
            local off = sf.offset or 0
            for i = 1, VIS do
                local r = rows[i]
                local def = curDefs[off + i]
                if def then
                    r._def = def
                    local on = AP:GetSetting(def.key) == true
                    r.ttl:SetText(on and ("|cffffd200" .. def.title .. "|r") or ("|cff7c8594" .. def.title .. " (скрыт)|r"))
                    r.dsc:SetText(def.desc or "")
                    PS.StyleCheck(r.chk, r.mk, on)
                    r:Show()
                else
                    r._def = nil
                    r:Hide()
                end
            end
        end

        function wf:RefreshRows()
            local curDefs = AP.UI_BLOCK_DEFS or {}
            sf:SetTotal(#curDefs, true)
        end

        local footNote = PS.MakeText(wf, "R", 11, "GameFontDisableSmall")
        footNote:SetPoint("BOTTOMLEFT", 16, 17)
        footNote:SetText("Изменить позже: Настройки.")

        wf.skipBtn = PS.MakeBtn(wf, 170, 26, "Оставить все и закрыть", "dark")
        wf.skipBtn:SetPoint("BOTTOMRIGHT", wf, "BOTTOMRIGHT", -196, 12)
        footNote:SetPoint("RIGHT", wf.skipBtn, "LEFT", -8, 0)
        footNote:SetJustifyH("LEFT")
        wf.skipBtn:SetScript("OnClick", function()
            if type(AP.ApplyUIBlockPreset) == "function" then AP:ApplyUIBlockPreset("full") end
            if type(AP.SetSetting) == "function" then AP:SetSetting("uiOnboardingDone", true) end
            wf:Hide()
        end)

        wf.applyBtn = PS.MakeBtn(wf, 176, 26, "|cff40ff40Применить и сохранить|r", "green")
        wf.applyBtn:SetPoint("BOTTOMRIGHT", wf, "BOTTOMRIGHT", -14, 12)
        wf.applyBtn:SetScript("OnClick", function()
            if type(AP.SetSetting) == "function" then AP:SetSetting("uiOnboardingDone", true) end
            wf:Hide()
        end)

        wf:RefreshRows()
        wf:Show()
        RaiseFrameFront(wf)
        onboardingFrame = wf
        return wf
    end

    AP._RefreshOnboardingWizard = function()
        if onboardingFrame and onboardingFrame:IsShown() and onboardingFrame.RenderRows then
            onboardingFrame:RenderRows()
        end
    end
end

function AP:OpenUI(tabKey)
    if not AP.TTP_API then return end
    local f = CreateMainWindow()
    if tabKey and ((f._tabBuilders and f._tabBuilders[tabKey]) or rawget(f.tabPanels, tabKey)) then
        local tdMatch = nil
        for _, td in ipairs(f.tabDefs or {}) do
            if td.key == tabKey then tdMatch = td; break end
        end
        local canEnable = (type(self.IsBlockEnabled) ~= "function") or self:IsBlockEnabled(tdMatch and tdMatch.blockKey)
        if not tdMatch or not tdMatch.blockKey or canEnable then
            f.activeTab = tabKey
        else
            f.activeTab = "top"
        end
    end
    local wasShown = f:IsShown()
    f:Show()
    RaiseFrameFront(f)
    local actTab = f.activeTab or "top"
    if actTab == "top" and AP.Run and AP:GetSetting("topMode") == "run" then AP.Run.Open() end
    local afterRead = AP.AfterServerRead or AP.After
    if not wasShown and (not AP.serverZonesLive or not AP.serverSummaryLive) and type(AP.RequestServerSync) == "function" then
        if type(AP.After) == "function" then
            afterRead(0.55, function()
                if f:IsShown() and (not AP.serverZonesLive or not AP.serverSummaryLive) then
                    AP:RequestServerSync(false, { uiOpen = true, tab = f.activeTab })
                end
            end, "ap_ui_lazy_sync")
        else
            AP:RequestServerSync(false, { uiOpen = true, tab = actTab })
        end
    end
    -- The general Atlas refresh may be on cooldown when a different tab reopens.
    if actTab == "bags" or actTab == "server" then
        -- Tab-scoped lazy sync for WhereItems / WorldBosses ONLY when the player actually visits those tabs
        local ss = AP.serverSync
        if ss and type(AP.After) == "function" then
            if not (ss.wh and ss.wh.loaded) and type(AP.RequestWhereItemsSync) == "function" then
                afterRead(0.45, function()
                    if f:IsShown() and (f.activeTab == "bags" or f.activeTab == "server")
                        and not (ss.wh and ss.wh.loaded) then
                        AP:RequestWhereItemsSync(false)
                    end
                end, "ap_tab_wh")
            end
            if actTab == "server" and type(AP.RequestWorldBossCD) == "function" then
                afterRead(0.95, function()
                    if f:IsShown() and f.activeTab == "server" then
                        AP:RequestWorldBossCD(false)
                    end
                end, "ap_tab_wb")
            end
        end
    elseif actTab == "summary" and type(AP.RequestMilestonesSync) == "function" then
        if type(AP.After) == "function" then
            local function requestMissing()
                if f:IsShown() and f.activeTab == "summary" then
                    AP:RequestMilestonesSync(false)
                end
            end
            afterRead(0.55, function()
                if not f:IsShown() or f.activeTab ~= "summary" then return end
                local atz = _G.AttuneAtz
                local native = _G.AttuneAtlasRealmOK == true or type(atz) == "table"
                if native and not ((type(atz) == "table" and atz.loaded)
                    or AP.serverAtz.loaded or AP.serverMilestones.loaded) then
                    -- Native Atlas schedules its first reward reads at login + 15s.
                    -- Give it priority and run one fallback if this tab stays open.
                    afterRead(16, requestMissing, "ap_ui_ms_sync_fallback")
                else
                    requestMissing()
                end
            end, "ap_ui_ms_sync")
        end
    end
    if wasShown then
        AP:RefreshUI()
    end
    if type(AP.UI_BLOCK_DEFS) == "table" and self:GetSetting("uiOnboardingDone") ~= true and not AP._onboardingAutoOpened then
        AP._onboardingAutoOpened = true
        AP:ShowOnboardingWizard(false)
    end
end

function AP:ToggleUI(tabKey)
    if mainFrame and mainFrame:IsShown() then
        if tabKey and mainFrame.activeTab ~= tabKey and ((mainFrame._tabBuilders and mainFrame._tabBuilders[tabKey]) or rawget(mainFrame.tabPanels, tabKey)) then
            AP:OpenUI(tabKey)
        else
            mainFrame:Hide()
        end
    else
        AP:OpenUI(tabKey or (mainFrame and mainFrame.activeTab) or "top")
    end
end

---------------------------------------------------------------------------
-- 4. Кнопка у миникарты (AttuneParserMinimapButton) и PrimeHub
---------------------------------------------------------------------------
do
    local mmBtn
    local MINIMAP_RADIUS = 80
    local isDragging = false

    local function UpdateMinimapPos()
        if not mmBtn or not Minimap then return end
        local deg = tonumber(AP:GetSetting("minimapAngle")) or 225
        local rad = math.rad(deg)
        local x = math.cos(rad) * MINIMAP_RADIUS
        local y = math.sin(rad) * MINIMAP_RADIUS
        mmBtn:ClearAllPoints()
        mmBtn:SetPoint("CENTER", Minimap, "CENTER", x, y)
    end

    local function UpdateMinimapVisibility()
        if not mmBtn then return end
        if AP:GetSetting("showMinimap") ~= false then
            mmBtn:Show()
            UpdateMinimapPos()
        else
            mmBtn:Hide()
        end
    end

    local function UpdateMinimapBadge()
        if not mmBtn then return end
        local ms = AP:GetMilestonesSummary()
        local cnt = (ms and ms.batchCount) or 0
        if cnt > 0 then
            if mmBtn.badgeWrap then
                mmBtn.badge:SetText(cnt > 9 and "9+" or ("+" .. cnt))
                mmBtn.badgeWrap:Show()
            else
                mmBtn.badge:SetText("|cff40ff40+" .. cnt .. "|r")
            end
            mmBtn.badge:Show()
        else
            if mmBtn.badgeWrap then mmBtn.badgeWrap:Hide() end
            mmBtn.badge:Hide()
        end
    end

    local function CreateMinimapButton()
        if mmBtn or not Minimap then return mmBtn end
        local b = CreateFrame("Button", "AttuneParserMinimapButton", Minimap)
        b:SetSize(31, 31)
        b:SetFrameStrata("MEDIUM")
        b:SetFrameLevel(8)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:RegisterForDrag("LeftButton")
        b:SetClampedToScreen(true)

        local bg = b:CreateTexture(nil, "BACKGROUND")
        bg:SetSize(20, 20)
        bg:SetPoint("TOPLEFT", b, "TOPLEFT", 6, -6)
        bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
        bg:SetVertexColor(0, 0, 0, 0.85)
        b._mmBg = bg

        local icon = b:CreateTexture(nil, "ARTWORK")
        icon:SetSize(20, 20)
        icon:SetPoint("TOPLEFT", b, "TOPLEFT", 6, -6)
        if PS.CheckPrimeTex("ii_attune") then
            icon:SetTexture("Interface\\AddOns\\PrimeHub\\tex\\ii_attune")
            icon:SetTexCoord(0.21, 0.79, 0.21, 0.79)
        else
            icon:SetTexture("Interface\\Icons\\INV_Enchant_EssenceCosmicGreater")
            icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        end
        b.icon = icon

        local border = b:CreateTexture(nil, "OVERLAY")
        border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
        border:SetSize(53, 53)
        border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
        b._mmBorder = border
        b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

        local badgeWrap = CreateFrame("Frame", nil, b)
        badgeWrap:SetSize(16, 16)
        badgeWrap:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 2, -2)
        badgeWrap:SetFrameLevel((b.GetFrameLevel and b:GetFrameLevel() or 8) + 4)
        if PS.CheckPrimeTex("badge") then
            local bt = badgeWrap:CreateTexture(nil, "BACKGROUND")
            bt:SetTexture("Interface\\AddOns\\PrimeHub\\tex\\badge")
            bt:SetAllPoints(badgeWrap)
        else
            PS.StyleBox(badgeWrap, 0.92, false)
            badgeWrap:SetBackdropColor(0.65, 0.10, 0.10, 0.96)
            badgeWrap:SetBackdropBorderColor(0.95, 0.78, 0.28, 1)
        end
        badgeWrap:Hide()
        b.badgeWrap = badgeWrap

        b.badge = PS.MakeText(badgeWrap, "B", 10)
        b.badge:SetPoint("CENTER", badgeWrap, "CENTER", 0, 0)
        b.badge:Hide()

        b:SetScript("OnDragStart", function(self)
            isDragging = true
            self:SetScript("OnUpdate", function()
                local mx, my = GetCursorPosition()
                local scale = (Minimap and Minimap.GetEffectiveScale and Minimap:GetEffectiveScale()) or 1
                if not scale or scale <= 0 then scale = 1 end
                if not mx or not my then return end
                mx, my = mx / scale, my / scale
                local cx, cy = Minimap and Minimap.GetCenter and Minimap:GetCenter()
                if cx and cy then
                    local deg = math.deg(math.atan2(my - cy, mx - cx))
                    AP:EnsureSettings().minimapAngle = deg
                    UpdateMinimapPos()
                end
            end)
        end)

        b:SetScript("OnDragStop", function(self)
            isDragging = false
            self:SetScript("OnUpdate", nil)
            AP:Fire("SETTINGS_UPDATED", "minimapAngle", AP:GetSetting("minimapAngle"))
        end)

        b:SetScript("OnHide", function(self)
            if isDragging then
                isDragging = false
                self:SetScript("OnUpdate", nil)
            end
        end)

        b:SetScript("OnClick", function(_, mouseBtn)
            if isDragging then return end
            if mouseBtn == "RightButton" then
                AP:OpenUI("settings")
            elseif IsShiftKeyDown() and type(AP.ToggleInstanceItems) == "function" then
                AP:ToggleInstanceItems()
            elseif IsShiftKeyDown() and type(AP.OpenInstanceItems) == "function" then
                AP:OpenInstanceItems()
            else
                AP:ToggleUI()
            end
        end)

        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText("|cffffd200AttuneParser|r |cff94a3b8v" .. tostring(AP.VERSION) .. "|r")
            local cat = AP:GetAccountCatalogSummary()
            local ms = AP:GetMilestonesSummary()
            local gift = AP:GetActiveDailyGift(false)
            GameTooltip:AddLine(string.format("Освоено в коллекции: |cffffffff%d / %d|r (%d%%) | Вехи: %d",
                cat.doneBase or 0, cat.totalBase or 0, cat.pctBase or 0, ms.done or 0), 0.92, 0.94, 0.97)
            if (ms.claimable or 0) > 0 then
                local bd = {}
                if (ms.claimableMs or 0) > 0 then table.insert(bd, "вехи: " .. ms.claimableMs) end
                if (ms.claimableTit or 0) > 0 then table.insert(bd, "титан: " .. ms.claimableTit) end
                if (ms.claimableZone or 0) > 0 then table.insert(bd, "разделы: " .. ms.claimableZone) end
                local bdTxt = (#bd > 0) and (" (" .. table.concat(bd, ", ") .. ")") or ""
                GameTooltip:AddLine("Ждут награды: |cff40ff40+" .. ms.claimable .. "|r" .. bdTxt, 1, 1, 1)
            elseif (ms.capBlockedZone or 0) > 0 then
                GameTooltip:AddLine(string.format("Закрытые разделы ждут понедельника: |cfffbbf24%d|r (лед %d/%d)",
                    ms.capBlockedZone, ms.atzWeek or 0, ms.atzCap or 0), 1, 1, 1)
            end
            if gift.active then
                GameTooltip:AddLine("Дар дня: |cffa855f7" .. (gift.name or "?") .. "|r (" .. (gift.remText or "?") .. ")", 1, 1, 1)
            end
            local bagsRaw = AP:GetOwnedUpgradeCandidates(nil, true)
            local bagsCount = 0
            local mkMap = AP.MORKEL_ITEMS
            for _, it in ipairs(bagsRaw) do
                local isMk = (AP.IsMorKelItem and AP:IsMorKelItem(it.itemId)) or (mkMap and mkMap[it.itemId])
                if not isMk then bagsCount = bagsCount + 1 end
            end
            if bagsCount > 0 then
                GameTooltip:AddLine("Вещей на поглощение или ковку: |cff40ff40" .. bagsCount .. "|r", 1, 1, 1)
            end
            local talLoaded, talTtpOn, talBridgeOn = false, true, AP:IsTalorianBridgeActive()
            if type(AP.GetTalorianStatus) == "function" then
                talLoaded, talTtpOn, talBridgeOn = AP:GetTalorianStatus()
            else
                talLoaded = (AP._talorianBridge ~= nil) or (type(rawget(_G, "TalorianTP")) == "table")
                talTtpOn = not (type(_G.TalorianTP_DB) == "table" and _G.TalorianTP_DB.enabled == false)
            end
            local mmTalStr = talBridgeOn and "|cff40ff40Подключен|r"
                or ((talLoaded and not talTtpOn) and "|cffffd200Выключен в /ttp|r" or "|cff94a3b8Автономный режим|r")
            GameTooltip:AddLine("Спутник Талориан: " .. mmTalStr, 0.85, 0.88, 0.92)
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("|cff94a3b8ЛКМ: открыть или закрыть окно\nПКМ: настройки аддона\nShift+ЛКМ: Вещи по инстам\nЗажать ЛКМ: перенести кнопку по кругу|r", 1, 1, 1)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)

        mmBtn = b
        UpdateMinimapVisibility()
        UpdateMinimapBadge()
        return mmBtn
    end

    local function RegisterPrimeHubTile()
        if AP._primeHubReg then return end
        local ph = rawget(_G, "PrimeHub")
        if not ph or type(ph.Register) ~= "function" then return end
        AP._primeHubReg = true
        pcall(ph.Register, ph, {
            id = "attune_parser",
            title = "AttuneParser",
            icon = PS.PrimeTex("ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater"),
            iconSmall = PS.PrimeTex("ii_attune", "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater"),
            order = 36,
            avail = function()
                return AP:GetSetting("showPrimeHub") ~= false
            end,
            status = function()
                if AP:GetSetting("showPrimeHub") == false then return nil end
                local cat = AP:GetAccountCatalogSummary()
                if (cat.totalBase or 0) > 0 then
                    return string.format("Освоено %d%%", cat.pctBase or 0)
                end
                return "Топ и прогресс"
            end,
            badge = function()
                if AP:GetSetting("showPrimeHub") == false then return nil end
                local total = 0
                local ms = AP:GetMilestonesSummary()
                if ms and (ms.batchCount or 0) > 0 then
                    total = total + ms.batchCount
                end
                local vt = (type(AP.GetMPlusVaultSummary) == "function") and AP:GetMPlusVaultSummary() or nil
                if vt and vt.quick == 1 then
                    total = total + 1
                end
                local mk = (type(AP.GetMKeySummary) == "function") and AP:GetMKeySummary() or nil
                if mk and mk.chest then
                    total = total + 1
                end
                return total > 0 and total or nil
            end,
            open = function() AP:ToggleUI("top") end,
        })
    end

    local function RefreshPrimeHubLive()
        local ph = rawget(_G, "PrimeHub")
        if ph and type(ph.Refresh) == "function" then
            pcall(ph.Refresh, ph)
        end
    end

-- ---------------------------------------------------------------------------
-- 9b. Окно «Вехи и награды разделов» (ATREW_1129: вехи, титан, закрытые разделы)
-- ---------------------------------------------------------------------------
do
    local msFrame = nil
    local msFilter = nil
    local msItems = {}
    local MS_VIS = 7
    local MS_ROWH = 46

    local function CollectFilteredRewards()
        local all = (type(AP.GetAllRewardsList) == "function") and AP:GetAllRewardsList() or {}
        local out = {}
        local cntReady, cntZones, cntAtm, cntTit = 0, 0, 0, 0
        for _, m in ipairs(all) do
            if m.state == 1 or m.state == 4 then cntReady = cntReady + 1 end
            if m.t == "zn" or m.t == "zt" then cntZones = cntZones + 1
            elseif m.t == "tit" then cntTit = cntTit + 1
            else cntAtm = cntAtm + 1 end
        end
        local flt = msFilter
        if not flt then
            flt = (cntReady > 0) and "ready" or "all"
            msFilter = flt
        end
        for _, m in ipairs(all) do
            local ok = false
            if flt == "all" then ok = true
            elseif flt == "ready" then ok = (m.state == 1 or m.state == 4)
            elseif flt == "zones" then ok = (m.t == "zn" or m.t == "zt")
            elseif flt == "atm" then ok = (m.t == "atm")
            elseif flt == "tit" then ok = (m.t == "tit") end
            if ok then table.insert(out, m) end
        end
        return out, { all = #all, ready = cntReady, zones = cntZones, atm = cntAtm, tit = cntTit }
    end

    local function RefreshMilestonesRows()
        if not msFrame or not msFrame:IsShown() then return end
        local ms = AP:GetMilestonesSummary()
        local n = #msItems
        FauxScrollFrame_Update(msFrame.scroll, n, MS_VIS, MS_ROWH)
        local off = FauxScrollFrame_GetOffset(msFrame.scroll) or 0
        local pending = (type(AP.GetPendingClaimCount) == "function") and AP:GetPendingClaimCount() or 0

        if msFrame.emptyTxt then
            if n == 0 then
                if not ms.loaded then
                    msFrame.emptyTxt:SetText("Загрузка вех и наград с сервера...")
                elseif msFilter == "ready" then
                    msFrame.emptyTxt:SetText("Нет наград, готовых к получению.\nПереключите фильтр на «Все» для просмотра прогресса.")
                elseif msFilter == "zones" then
                    msFrame.emptyTxt:SetText("Закрытых разделов с доступной наградой сейчас нет.")
                else
                    msFrame.emptyTxt:SetText("Список наград пуст.")
                end
                msFrame.emptyTxt:Show()
            else
                msFrame.emptyTxt:Hide()
            end
        end

        for i = 1, MS_VIS do
            local r = msFrame.rows[i]
            local m = msItems[i + off]
            if m then
                r._rec = m
                local cur = (m.t == "tit") and (ms.titanDone or 0) or (ms.done or 0)
                local target = (m.t == "zn" or m.t == "zt") and (m.total or 0) or (m.need or 0)
                r.numTxt:SetText(tostring(target))
                if m.t == "zt" then
                    r.numSub:SetText("титан")
                    r.titleTxt:SetText("|cff2dd4bfЗакрыт в титане:|r " .. (m.zoneName or "Раздел"))
                    r.subTxt:SetText("|cfffbbf24" .. (m.rewText or "награда") .. "|r  |cff64748b-|r  " .. (m.catName or "Раздел"))
                elseif m.t == "zn" then
                    r.numSub:SetText("раздел")
                    r.titleTxt:SetText("|cff4ade80Раздел закрыт:|r " .. (m.zoneName or "Раздел"))
                    r.subTxt:SetText("|cff38bdf8" .. (m.rewText or "награда") .. "|r  |cff64748b-|r  " .. (m.catName or "Раздел"))
                elseif m.t == "tit" then
                    r.numSub:SetText("в титане")
                    r.titleTxt:SetText("Веха в титане: |cff2dd4bf" .. tostring(target) .. " предм.|r")
                    local shownCur = math.min(cur, target)
                    r.subTxt:SetText("|cfffbbf24" .. (m.rewText or "награда") .. "|r  |cff64748b-|r  " .. shownCur .. " / " .. target)
                else
                    r.numSub:SetText("предм.")
                    r.titleTxt:SetText("Веха поглощения: |cffffffff" .. tostring(target) .. " предм.|r")
                    local shownCur = math.min(cur, target)
                    r.subTxt:SetText("|cfffbbf24" .. (m.rewText or "награда") .. "|r  |cff64748b-|r  " .. shownCur .. " / " .. target)
                end

                if m.state == 1 then
                    r.accent:SetVertexColor(0.28, 0.88, 0.48, 0.95)
                    r.bg:SetVertexColor(0.06, 0.16, 0.10, 0.68)
                    r.numTxt:SetTextColor(0.35, 1.0, 0.55)
                    if pending > 0 then
                        r.actBtn.label:SetText("В очереди...")
                        PS.PaintBtn(r.actBtn, "gray")
                    else
                        r.actBtn.label:SetText("Забрать")
                        PS.PaintBtn(r.actBtn, "green")
                    end
                elseif m.state == 4 then
                    r.accent:SetVertexColor(0.95, 0.72, 0.22, 0.95)
                    r.bg:SetVertexColor(0.16, 0.12, 0.05, 0.60)
                    r.numTxt:SetTextColor(0.98, 0.80, 0.32)
                    r.actBtn.label:SetText("Лимит недели")
                    PS.PaintBtn(r.actBtn, "gray")
                elseif m.state == 2 or m.state == 3 then
                    r.accent:SetVertexColor(0.36, 0.40, 0.48, 0.65)
                    r.bg:SetVertexColor(0.05, 0.06, 0.08, (i % 2 == 1) and 0.34 or 0.18)
                    r.numTxt:SetTextColor(0.55, 0.60, 0.68)
                    r.actBtn.label:SetText(m.state == 2 and "Получено" or "До запуска")
                    PS.PaintBtn(r.actBtn, "gray")
                else
                    r.accent:SetVertexColor(0.76, 0.62, 0.32, 0.75)
                    r.bg:SetVertexColor(0.055, 0.062, 0.085, (i % 2 == 1) and 0.46 or 0.20)
                    r.numTxt:SetTextColor(0.96, 0.88, 0.68)
                    local rem = math.max(0, target - cur)
                    r.actBtn.label:SetText("Еще " .. tostring(rem))
                    PS.PaintBtn(r.actBtn, "dark")
                end
                r:Show()
            else
                r._rec = nil
                r:Hide()
            end
        end
    end

    local function RefreshMilestonesFrame()
        if not msFrame or not msFrame:IsShown() then return end
        local ms = AP:GetMilestonesSummary()
        local list, counts = CollectFilteredRewards()
        msItems = list
        local pending = (type(AP.GetPendingClaimCount) == "function") and AP:GetPendingClaimCount() or 0

        local capTxt = (ms.capBlockedZone or 0) > 0
            and ("  |cff475569-|r  Лимит недели: |cfffbbf24" .. ms.capBlockedZone .. "|r") or ""
        msFrame.sum1:SetText(string.format(
            "Поглощено: |cffffffff%d|r  |cff475569-|r  В титане: |cff2dd4bf%d|r  |cff475569-|r  К сбору: %s%d|r%s",
            ms.done or 0, ms.titanDone or 0,
            (ms.claimable or 0) > 0 and "|cff4ade80" or "|cff94a3b8", ms.claimable or 0, capTxt
        ))
        local s2Parts = {}
        if ms.atzOn then
            table.insert(s2Parts, string.format("Эмблемы льда за разделы (неделя): |cff38bdf8%d / %d|r (ост. %d)",
                ms.atzWeek or 0, ms.atzCap or 0, ms.atzLeft or 0))
        end
        if ms.nextNeed then
            table.insert(s2Parts, string.format("След. веха: %d (ост. %d)", ms.nextNeed, ms.nextRemain or 0))
        elseif ms.loaded and (ms.totalMilestones or 0) > 0 and (ms.claimableMs or 0) == 0 then
            table.insert(s2Parts, "Все обычные вехи пройдены")
        end
        if ms.atzOn and ms.nextTitNeed then
            table.insert(s2Parts, string.format("Титан: %d (ост. %d)", ms.nextTitNeed, ms.nextTitRemain or 0))
        end
        msFrame.sum2:SetText(#s2Parts > 0 and table.concat(s2Parts, "  |cff475569-|r  ") or "Нажмите «Обновить» для синхронизации с сервером.")

        if pending > 0 then
            msFrame.claimAllBtn.label:SetText("Забираю (" .. pending .. ")...")
            PS.PaintBtn(msFrame.claimAllBtn, "gray")
        elseif (ms.batchCount or 0) > 0 then
            msFrame.claimAllBtn.label:SetText("Забрать все (" .. ms.batchCount .. ")")
            PS.PaintBtn(msFrame.claimAllBtn, "green")
        else
            msFrame.claimAllBtn.label:SetText("Забрать все")
            PS.PaintBtn(msFrame.claimAllBtn, "gray")
        end

        local pillLabels = {
            ready = "Готовые (" .. counts.ready .. ")",
            all = "Все (" .. counts.all .. ")",
            zones = "Разделы (" .. counts.zones .. ")",
            atm = "Вехи (" .. counts.atm .. ")",
            tit = "В титане (" .. counts.tit .. ")",
        }
        for key, btn in pairs(msFrame.filterBtns) do
            if btn.label then btn.label:SetText(pillLabels[key] or key) end
            PS.PaintBtn(btn, msFilter == key and "gold" or "dark")
        end
        RefreshMilestonesRows()
    end

    local function BuildMilestonesFrame()
        if msFrame then return msFrame end
        local f = CreateFrame("Frame", "AttuneParserMilestonesFrame", UIParent)
        f:SetSize(690, 476)
        f:SetPoint("CENTER", 0, 20)
        f:SetFrameStrata("DIALOG")
        f:SetToplevel(true)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:SetClampedToScreen(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        PS.ApplyWindow(f, 44)
        if type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, "AttuneParserMilestonesFrame")
        end

        local hdrEmblem = PS.MakeMedallion(f, 24, "ii_perks", "Interface\\Icons\\Achievement_General_StayClassy", false)
        hdrEmblem:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -12)

        local title = PS.MakeText(f, "H", 15)
        title:SetPoint("LEFT", hdrEmblem, "RIGHT", 8, 0)
        title:SetText("|cfffce08cВехи и награды разделов|r")

        local closeBtn = CreateFrame("Button", nil, f)
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, -10)
        PS.StyleClose(closeBtn, 24)
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        local syncBtn = PS.MakeBtn(f, 92, 22, "Обновить", "dark")
        syncBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
        syncBtn:SetScript("OnClick", function()
            if type(AP.RequestMilestonesSync) == "function" then
                AP:RequestMilestonesSync(true)
            end
            AP.After(0.5, RefreshMilestonesFrame, "ap_ms_ui_sync")
        end)

        -- KPI summary box
        local sumBox = CreateFrame("Frame", nil, f)
        sumBox:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -44)
        sumBox:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -44)
        sumBox:SetHeight(54)
        PS.StyleBox(sumBox, 0.50, false)

        f.sum1 = PS.MakeText(sumBox, "B", 12)
        f.sum1:SetPoint("TOPLEFT", sumBox, "TOPLEFT", 10, -8)
        f.sum1:SetPoint("TOPRIGHT", sumBox, "TOPRIGHT", -166, -8)
        f.sum1:SetJustifyH("LEFT")

        f.sum2 = PS.MakeText(sumBox, "R", 11)
        f.sum2:SetPoint("TOPLEFT", sumBox, "TOPLEFT", 10, -28)
        f.sum2:SetPoint("TOPRIGHT", sumBox, "TOPRIGHT", -166, -28)
        f.sum2:SetJustifyH("LEFT")
        f.sum2:SetTextColor(0.76, 0.80, 0.88)

        f.claimAllBtn = PS.MakeBtn(sumBox, 150, 26, "Забрать все", "green")
        f.claimAllBtn:SetPoint("RIGHT", sumBox, "RIGHT", -10, 0)
        f.claimAllBtn:SetScript("OnClick", function()
            local ms = AP:GetMilestonesSummary()
            if (ms.batchCount or 0) <= 0 then return end
            local n = AP:ClaimAllMilestones()
            if n > 0 then
                AP.Chat("|cff40ff40[AttuneParser]|r Отправлено запросов на награды вех и разделов: " .. n)
            end
            RefreshMilestonesFrame()
        end)
        f.claimAllBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Забрать все доступные награды|r")
            GameTooltip:AddLine("Поочередно забирает вехи поглощения, вехи в титане и награды за закрытые разделы (интервал 1.75с).", 0.9, 0.9, 0.9, true)
            GameTooltip:AddLine("Разделы, не влезающие в недельный лимит Эмблем льда, пропускаются автоматически.", 0.65, 0.85, 1.0, true)
            GameTooltip:Show()
        end)
        f.claimAllBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

        -- Filter pills
        f.filterBtns = {}
        local defs = {
            { k = "ready", lbl = "Готовые", w = 108 },
            { k = "all",   lbl = "Все",     w = 88 },
            { k = "zones", lbl = "Разделы", w = 108 },
            { k = "atm",   lbl = "Вехи",    w = 96 },
            { k = "tit",   lbl = "В титане", w = 112 },
        }
        local px = 14
        for _, d in ipairs(defs) do
            local pb = PS.MakeBtn(f, d.w, 22, d.lbl, "dark")
            PS.StylePill(pb, "dark")
            pb:SetPoint("TOPLEFT", f, "TOPLEFT", px, -104)
            pb:SetScript("OnClick", function()
                msFilter = d.k
                if FauxScrollFrame_SetOffset then FauxScrollFrame_SetOffset(f.scroll, 0) end
                RefreshMilestonesFrame()
            end)
            f.filterBtns[d.k] = pb
            px = px + d.w + 6
        end

        -- Scrollable list box
        local listBox = CreateFrame("Frame", nil, f)
        listBox:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -132)
        listBox:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 14)
        PS.StyleBox(listBox, 0.36, false)

        local sf = CreateFrame("ScrollFrame", "AttuneParserMilestonesScroll", listBox, "FauxScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", listBox, "TOPLEFT", 4, -4)
        sf:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -24, 4)
        sf:SetScript("OnVerticalScroll", function(self, off)
            FauxScrollFrame_OnVerticalScroll(self, off, MS_ROWH, RefreshMilestonesRows)
        end)
        sf:EnableMouseWheel(true)
        sf:SetScript("OnMouseWheel", function(_, d)
            local cur = (FauxScrollFrame_GetOffset(sf) or 0) - d
            local maxOff = math.max(0, #msItems - MS_VIS)
            if cur < 0 then cur = 0 elseif cur > maxOff then cur = maxOff end
            if FauxScrollFrame_SetOffset then FauxScrollFrame_SetOffset(sf, cur) end
            RefreshMilestonesRows()
        end)
        f.scroll = sf

        f.emptyTxt = PS.MakeText(listBox, "R", 12)
        f.emptyTxt:SetPoint("CENTER", listBox, "CENTER", 0, 0)
        f.emptyTxt:SetTextColor(0.60, 0.65, 0.72)
        f.emptyTxt:Hide()

        f.rows = {}
        for i = 1, MS_VIS do
            local r = CreateFrame("Frame", nil, listBox)
            r:SetHeight(MS_ROWH - 3)
            r:SetPoint("TOPLEFT", listBox, "TOPLEFT", 6, -5 - (i - 1) * MS_ROWH)
            r:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -26, -5 - (i - 1) * MS_ROWH)
            PS.StyleScrollRow(r, (i % 2) == 1)
            if r._psFlatBg then
                r.bg = r._psFlatBg
            else
                r.bg = r:CreateTexture(nil, "BACKGROUND")
                r.bg:SetAllPoints(r)
                r.bg:SetTexture("Interface\\Buttons\\WHITE8x8")
            end

            r.accent = r:CreateTexture(nil, "ARTWORK")
            r.accent:SetTexture("Interface\\Buttons\\WHITE8x8")
            r.accent:SetPoint("TOPLEFT", r, "TOPLEFT", 0, 0)
            r.accent:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 0, 0)
            r.accent:SetWidth(3)

            r.numTxt = PS.MakeText(r, "H", 15)
            r.numTxt:SetPoint("TOPLEFT", r, "TOPLEFT", 8, -5)
            r.numTxt:SetWidth(60)
            r.numTxt:SetJustifyH("CENTER")

            r.numSub = PS.MakeText(r, "R", 9.5)
            r.numSub:SetPoint("TOP", r.numTxt, "BOTTOM", 0, -1)
            r.numSub:SetWidth(60)
            r.numSub:SetJustifyH("CENTER")
            r.numSub:SetTextColor(0.62, 0.66, 0.74)

            r.titleTxt = PS.MakeText(r, "B", 12)
            r.titleTxt:SetPoint("TOPLEFT", r, "TOPLEFT", 76, -6)
            r.titleTxt:SetPoint("TOPRIGHT", r, "TOPRIGHT", -126, -6)
            r.titleTxt:SetJustifyH("LEFT")
            if r.titleTxt.SetWordWrap then r.titleTxt:SetWordWrap(false) end

            r.subTxt = PS.MakeText(r, "R", 11)
            r.subTxt:SetPoint("TOPLEFT", r, "TOPLEFT", 76, -24)
            r.subTxt:SetPoint("TOPRIGHT", r, "TOPRIGHT", -126, -24)
            r.subTxt:SetJustifyH("LEFT")
            r.subTxt:SetTextColor(0.74, 0.78, 0.85)
            if r.subTxt.SetWordWrap then r.subTxt:SetWordWrap(false) end

            r.actBtn = PS.MakeBtn(r, 114, 24, "Забрать", "green")
            r.actBtn:SetPoint("RIGHT", r, "RIGHT", -8, 0)
            r.actBtn:SetScript("OnClick", function(self)
                local rec = self:GetParent()._rec
                if not rec or rec.state ~= 1 then return end
                if AP:ClaimReward(rec) then
                    RefreshMilestonesFrame()
                end
            end)
            r.actBtn:SetScript("OnEnter", function(self)
                local rec = self:GetParent()._rec
                if not rec then return end
                local ms = AP:GetMilestonesSummary()
                GameTooltip:SetOwner(self, "ANCHOR_LEFT")
                if rec.state == 1 then
                    GameTooltip:SetText("|cff40ff40Забрать награду|r")
                    GameTooltip:AddLine("Получит текущий персонаж. Если не хватит места в сумках, остаток придет почтой.", 0.9, 0.9, 0.9, true)
                elseif rec.state == 4 then
                    GameTooltip:SetText("|cfffbbf24Недельный лимит Эмблем льда|r")
                    GameTooltip:AddLine(string.format("Получено %d из %d Эмблем льда за разделы на этой неделе. Награда откроется с понедельника.",
                        ms.atzWeek or 0, ms.atzCap or 0), 0.95, 0.85, 0.55, true)
                elseif rec.state == 2 then
                    GameTooltip:SetText("|cff94a3b8Награда уже получена|r")
                elseif rec.state == 3 then
                    GameTooltip:SetText("|cff94a3b8Веха пройдена до запуска наград|r")
                else
                    local cur = (rec.t == "tit") and (ms.titanDone or 0) or (ms.done or 0)
                    local rem = math.max(0, (rec.need or 0) - cur)
                    GameTooltip:SetText("|cffffd200Еще не достигнуто|r")
                    GameTooltip:AddLine(string.format("Осталось поглотить %s: %d предм.",
                        rec.t == "tit" and "в титане" or "на аккаунт", rem), 0.9, 0.9, 0.9)
                end
                GameTooltip:Show()
            end)
            r.actBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

            r:Hide()
            f.rows[i] = r
        end

        f:Hide()
        msFrame = f
        return f
    end

    function AP:OpenMilestonesFrame(filterKey)
        local f = BuildMilestonesFrame()
        if filterKey then msFilter = filterKey else msFilter = nil end
        if type(AP.RequestMilestonesSync) == "function" then
            AP:RequestMilestonesSync(false)
        end
        f:Show()
        if type(f.Raise) == "function" then pcall(f.Raise, f) end
        RefreshMilestonesFrame()
    end

    function AP:ToggleMilestonesFrame()
        if msFrame and msFrame:IsShown() then
            msFrame:Hide()
        else
            AP:OpenMilestonesFrame()
        end
    end

    AP._RefreshMilestonesFrame = RefreshMilestonesFrame
end

    local AfterOnce = AP.AfterOnce or AP.After
    local function RefreshMain()
        AP:RefreshUI()
    end
    local function QueueInstanceRefresh()
        local frame = rawget(_G, "AttuneParserInstanceFrame")
        if frame and frame:IsShown() then
            AfterOnce(0.12, AP._RefreshStandaloneInstance, "ap_inst_live_ref")
        end
    end

    local function OnLiveEvent(ev, a1)
        if ev == "SETTINGS_UPDATED" then
            if a1 == "showMinimap" or a1 == "minimapAngle" then
                if a1 == "showMinimap" and AP:GetSetting("showMinimap") ~= false then
                    KeepAttuneMinimapInPrimeHub()
                end
                UpdateMinimapVisibility()
            elseif a1 == "showPrimeHub" then
                RefreshPrimeHubLive()
            elseif type(a1) == "string" and (a1:sub(1, 3) == "blk" or a1 == "showValdrisBar") then
                if mainFrame and mainFrame:IsShown() then
                    AfterOnce(0.05, RefreshMain, "ap_ui_debounced_refresh")
                end
                if AP._RefreshOnboardingWizard then AP._RefreshOnboardingWizard() end
                return
            end
        end
        local isFrequentSync = (ev == "SERVER_SYNC_UPDATED") and (
            a1 == "IB_AUTO_EQUIP" or a1 == "IB_AUTO_PUT" or a1 == "ASMSG_IB_RES"
            or a1 == "ASMSG_IB_ADD" or a1 == "ASMSG_IB_DEL"
            or a1 == "ASMSG_WV2_WBOSS" or a1 == "ASMSG_MORKEL_SET"
            or a1 == "ASMSG_WH_SET" or a1 == "ASMSG_WH_IBG"
            or (type(a1) == "string" and a1:sub(1, 8) == "VALDRIS_")
        )
        if mmBtn and not isFrequentSync then
            AfterOnce(0, UpdateMinimapBadge, "ap_minimap_badge")
        end
        if ev == "MILESTONES_UPDATED" or ev == "ATTUNE_UPDATED"
           or (ev == "SERVER_SYNC_UPDATED" and (a1 == "ASMSG_MPLUS_VAULT_END" or a1 == "ASMSG_MPLUS_M_VAULT" or a1 == "ASMSG_MPLUS_M_END" or a1 == "ASMSG_MKEY_STATE")) then
            AfterOnce(0.30, RefreshPrimeHubLive, "ap_ph_refresh")
        end
        if AP._RefreshOnboardingWizard then AP._RefreshOnboardingWizard() end
        if mainFrame and mainFrame:IsShown() then
            local isSyncBurst = (ev == "ATTUNE_UPDATED" or ev == "ZONE_UPDATED" or ev == "FORGE_UPDATED" or ev == "MILESTONES_UPDATED" or ev == "SERVER_SYNC_UPDATED")
            local delay = isFrequentSync and 0.20 or (isSyncBurst and 0.16 or 0.08)
            AfterOnce(delay, RefreshMain, "ap_ui_debounced_refresh")
        end
        if AP._RefreshStandaloneInstance and (ev == "ATTUNE_UPDATED" or ev == "ZONE_UPDATED" or ev == "FORGE_UPDATED" or ev == "ITEM_SOURCES_UPDATED" or ev == "MILESTONES_UPDATED" or (ev == "SETTINGS_UPDATED" and (a1 == "excludeGreen" or a1 == "excludeHeavyQuests"))) then
            QueueInstanceRefresh()
        end
        local milestones = rawget(_G, "AttuneParserMilestonesFrame")
        if milestones and milestones:IsShown() and (ev == "MILESTONES_UPDATED" or ev == "ATTUNE_UPDATED") then
            AfterOnce(0.10, AP._RefreshMilestonesFrame, "ap_ms_live_ref")
        end
    end

    AP:RegisterCallback("ATTUNE_UPDATED", OnLiveEvent)
    AP:RegisterCallback("ZONE_UPDATED", OnLiveEvent)
    AP:RegisterCallback("FORGE_UPDATED", OnLiveEvent)
    AP:RegisterCallback("MILESTONES_UPDATED", OnLiveEvent)
    AP:RegisterCallback("DAILY_GIFT_UPDATED", OnLiveEvent)
    AP:RegisterCallback("PETLOOT_UPDATED", OnLiveEvent)
    AP:RegisterCallback("PETLOOT_JUNK_UPDATED", OnLiveEvent)
    AP:RegisterCallback("BAGUM_UPDATED", OnLiveEvent)
    AP:RegisterCallback("AUTOSWAP_UPDATED", OnLiveEvent)
    AP:RegisterCallback("PARAGON_UPDATED", OnLiveEvent)
    AP:RegisterCallback("XP_MODIFIERS_UPDATED", OnLiveEvent)
    AP:RegisterCallback("RUN_PREVIEW_UPDATED", OnLiveEvent)
    AP:RegisterCallback("TALORIAN_BRIDGE_UPDATED", OnLiveEvent)
    AP:RegisterCallback("SETTINGS_UPDATED", OnLiveEvent)
    AP:RegisterCallback("SERVER_SYNC_UPDATED", OnLiveEvent)
    AP:RegisterCallback("ITEM_SOURCES_UPDATED", QueueInstanceRefresh)

    local uiEv = CreateFrame("Frame")
    uiEv:RegisterEvent("PLAYER_LOGIN")
    uiEv:RegisterEvent("ADDON_LOADED")
    uiEv:SetScript("OnEvent", function(_, event, a1)
        if event == "PLAYER_LOGIN" then
            AP:EnsureSettings()
            CreateMinimapButton()
            RegisterPrimeHubTile()
        elseif event == "ADDON_LOADED" and a1 == "PrimeHub" then
            RegisterPrimeHubTile()
        end
    end)
end

---------------------------------------------------------------------------
-- 5. Общая фабрика P2P проверки версий с криптозащитой RSA-1024 + анти-спам
---------------------------------------------------------------------------
AP.VERSION_PUBKEY_HEX = "ae8f5f6c37c6dd83d93fdbc4e2bfa05c06a254f9e9372bf891620cff777c4e0f7dd1973137caab2364be371ab7cfb6cdfc85f2b919a22c0f9fdf1ca1ce9b060d3682f620fb6aa905ec156f668964d6f4dc45ed74dddced71a6e2785990b0f7b1f7e9a81fded6b9c07deba42acb24e6db7aa8514a0168363dc7ef77150750b5a1"

do
    local floor = math.floor
    local MOD32 = 4294967296
    -- Pure Lua 5.1 IEEE-754 bitwise ops via 16x16 nibble lookup tables.
    -- Deliberately ignores WoW 3.3.5a global `bit.*`, whose C signed-int32 cast
    -- overflows/clamps unsigned values >= 2^31 (0x80000000) used by SHA-256!
    local XOR4, AND4, POW2 = {}, {}, {}
    for i = 0, 32 do POW2[i] = 2 ^ i end
    for a = 0, 15 do
        for b = 0, 15 do
            local x, an, p, va, vb = 0, 0, 1, a, b
            for _ = 1, 4 do
                local da, db = va % 2, vb % 2
                if da ~= db then x = x + p end
                if da == 1 and db == 1 then an = an + p end
                va = (va - da) * 0.5
                vb = (vb - db) * 0.5
                p = p * 2
            end
            XOR4[a * 16 + b] = x
            AND4[a * 16 + b] = an
        end
    end

    local function b_bxor(a, b)
        a = a % MOD32
        b = b % MOD32
        local res, mult = 0, 1
        for _ = 1, 8 do
            local la = a % 16
            local lb = b % 16
            res = res + XOR4[la * 16 + lb] * mult
            a = (a - la) * 0.0625
            b = (b - lb) * 0.0625
            mult = mult * 16
        end
        return res
    end

    local function b_band(a, b)
        a = a % MOD32
        b = b % MOD32
        local res, mult = 0, 1
        for _ = 1, 8 do
            local la = a % 16
            local lb = b % 16
            res = res + AND4[la * 16 + lb] * mult
            a = (a - la) * 0.0625
            b = (b - lb) * 0.0625
            mult = mult * 16
        end
        return res
    end

    local function b_bnot(a)
        return 4294967295 - (a % MOD32)
    end

    local function b_rshift(a, n)
        return floor((a % MOD32) / POW2[n])
    end

    local function rrot32(x, n)
        x = x % MOD32
        local d = POW2[n]
        local hi = floor(x / d)
        local lo = x - hi * d
        return hi + lo * POW2[32 - n]
    end

    -- Decimal SHA-256 round constants (avoids any Lua 5.1 strtoul/hex edge cases)
    local K256 = {
        1116352408, 1899447441, 3049323471, 3921009573,  961987163, 1508970993, 2453635748, 2870763221,
        3624381080,  310598401,  607225278, 1426881987, 1925078388, 2162078206, 2614888103, 3248222580,
        3835390401, 4022224774,  264347078,  604807628,  770255983, 1249150122, 1555081692, 1996064986,
        2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711,  113926993,  338241895,
         666307205,  773529912, 1294757372, 1396182291, 1695183700, 1986661051, 2177026350, 2456956037,
        2730485921, 2820302411, 3259730800, 3345764771, 3516065817, 3600352804, 4094571909,  275423344,
         430227734,  506948616,  659060556,  883997877,  958139571, 1322822218, 1537002063, 1747873779,
        1955562222, 2024104815, 2227730452, 2361852424, 2428436474, 2756734187, 3204031479, 3329325298,
    }

    local function Sha256Bytes(msg)
        local len = #msg
        local bitlen = len * 8
        local pad = string.char(128) .. string.rep("\0", (55 - len) % 64)
        local hi = floor(bitlen / MOD32)
        local lo = bitlen % MOD32
        local m = msg .. pad .. string.char(
            floor(hi / 16777216) % 256, floor(hi / 65536) % 256, floor(hi / 256) % 256, hi % 256,
            floor(lo / 16777216) % 256, floor(lo / 65536) % 256, floor(lo / 256) % 256, lo % 256
        )
        local h0, h1, h2, h3 = 1779033703, 3144134277, 1013904242, 2773480762
        local h4, h5, h6, h7 = 1359893119, 2600822924,  528734635, 1541459225
        local w = {}
        for i = 1, #m, 64 do
            for j = 0, 15 do
                local b1, b2, b3, b4 = string.byte(m, i + j * 4, i + j * 4 + 3)
                w[j + 1] = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
            end
            for j = 17, 64 do
                local w15, w2 = w[j - 15], w[j - 2]
                local s0 = b_bxor(b_bxor(rrot32(w15, 7), rrot32(w15, 18)), b_rshift(w15, 3))
                local s1 = b_bxor(b_bxor(rrot32(w2, 17), rrot32(w2, 19)), b_rshift(w2, 10))
                w[j] = (w[j - 16] + s0 + w[j - 7] + s1) % MOD32
            end
            local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7
            for j = 1, 64 do
                local S1 = b_bxor(b_bxor(rrot32(e, 6), rrot32(e, 11)), rrot32(e, 25))
                local ch = b_bxor(b_band(e, f), b_band(b_bnot(e), g))
                local t1 = (h + S1 + ch + K256[j] + w[j]) % MOD32
                local S0 = b_bxor(b_bxor(rrot32(a, 2), rrot32(a, 13)), rrot32(a, 22))
                local maj = b_bxor(b_bxor(b_band(a, b), b_band(a, c)), b_band(b, c))
                local t2 = (S0 + maj) % MOD32
                h = g; g = f; f = e; e = (d + t1) % MOD32
                d = c; c = b; b = a; a = (t1 + t2) % MOD32
            end
            h0 = (h0 + a) % MOD32; h1 = (h1 + b) % MOD32; h2 = (h2 + c) % MOD32; h3 = (h3 + d) % MOD32
            h4 = (h4 + e) % MOD32; h5 = (h5 + f) % MOD32; h6 = (h6 + g) % MOD32; h7 = (h7 + h) % MOD32
        end
        local hs = { h0, h1, h2, h3, h4, h5, h6, h7 }
        local out = {}
        for i = 1, 8 do
            local v = hs[i]
            out[#out + 1] = string.char(floor(v / 16777216) % 256, floor(v / 65536) % 256, floor(v / 256) % 256, v % 256)
        end
        return table.concat(out)
    end

    local B64_MAP = {}
    local B64_ALPHA = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    for i = 1, 64 do
        B64_MAP[string.byte(B64_ALPHA, i)] = i - 1
    end

    local function B64UrlDecode128(s)
        if type(s) ~= "string" or #s ~= 171 then return nil end
        local out = {}
        local acc, bits = 0, 0
        for i = 1, 171 do
            local v = B64_MAP[string.byte(s, i)]
            if not v then return nil end
            acc = acc * 64 + v
            bits = bits + 6
            if bits >= 8 then
                bits = bits - 8
                local div = 2 ^ bits
                local byteVal = floor(acc / div)
                acc = acc - byteVal * div
                out[#out + 1] = string.char(byteVal)
            end
        end
        -- Reject non-canonical trailing padding bits to prevent cache-bypass malleability
        if #out ~= 128 or acc ~= 0 then return nil end
        return table.concat(out)
    end

    local function HexToBytes(hx)
        if type(hx) ~= "string" or (#hx % 2) ~= 0 then return nil end
        local out = {}
        for i = 1, #hx, 2 do
            local b = tonumber(hx:sub(i, i + 1), 16)
            if not b then return nil end
            out[#out + 1] = string.char(b)
        end
        return table.concat(out)
    end

    local BASE = 65536
    local NLIMBS = 64
    local EM_PREFIX = "\0\1" .. string.rep("\255", 74) .. "\0" .. HexToBytes("3031300d060960864801650304020105000420")

    local function BytesToLimbs(bs)
        local t = {}
        for i = 1, NLIMBS do
            local idx = (NLIMBS - i) * 2 + 1
            local b1, b2 = string.byte(bs, idx, idx + 1)
            t[i] = b1 * 256 + b2
        end
        return t
    end

    local function LimbsToBytes(t)
        local out = {}
        for i = NLIMBS, 1, -1 do
            local v = t[i] or 0
            out[#out + 1] = string.char(floor(v / 256), v % 256)
        end
        return table.concat(out)
    end

    local function CmpLimbs(a, b)
        for i = NLIMBS, 1, -1 do
            if a[i] ~= b[i] then return (a[i] > b[i]) and 1 or -1 end
        end
        return 0
    end

    local verifierPool = {}

    function AP.BuildVersionVerifier(pubHex)
        if type(pubHex) ~= "string" or #pubHex ~= 256 then return nil end
        if verifierPool[pubHex] then return verifierPool[pubHex] end

        local N, N_PRIME, R2, ONE
        local cache = {}
        local cacheOrder = {}

        local function InitModulus()
            if N then return true end
            local nBytes = HexToBytes(pubHex)
            if not nBytes or #nBytes ~= 128 then return false end
            N = BytesToLimbs(nBytes)
            if (N[1] % 2) == 0 then N = nil; return false end
            local n0 = N[1]
            local inv = 1
            for _ = 1, 4 do
                inv = (inv * (2 - n0 * inv)) % BASE
            end
            N_PRIME = (BASE - inv) % BASE
            R2 = {}
            ONE = {}
            for i = 1, NLIMBS do
                R2[i] = 0
                ONE[i] = 0
            end
            R2[1] = 1
            ONE[1] = 1
            for _ = 1, 2048 do
                local carry = 0
                for i = 1, NLIMBS do
                    local v = R2[i] * 2 + carry
                    if v >= BASE then v = v - BASE; carry = 1 else carry = 0 end
                    R2[i] = v
                end
                if carry > 0 or CmpLimbs(R2, N) >= 0 then
                    local borrow = 0
                    for i = 1, NLIMBS do
                        local d = R2[i] - N[i] - borrow
                        if d < 0 then d = d + BASE; borrow = 1 else borrow = 0 end
                        R2[i] = d
                    end
                end
            end
            return true
        end

        local function MontMul(a, b)
            local t = {}
            for i = 1, NLIMBS + 2 do t[i] = 0 end
            for i = 1, NLIMBS do
                local ai = a[i]
                local carry = 0
                for j = 1, NLIMBS do
                    local s = t[j] + ai * b[j] + carry
                    local lo = s % BASE
                    t[j] = lo
                    carry = (s - lo) / BASE
                end
                local s1 = t[NLIMBS + 1] + carry
                local lo1 = s1 % BASE
                t[NLIMBS + 1] = lo1
                t[NLIMBS + 2] = t[NLIMBS + 2] + (s1 - lo1) / BASE

                local m = (t[1] * N_PRIME) % BASE
                local s0 = t[1] + m * N[1]
                carry = s0 / BASE
                for j = 2, NLIMBS do
                    local s = t[j] + m * N[j] + carry
                    local lo = s % BASE
                    t[j - 1] = lo
                    carry = (s - lo) / BASE
                end
                local sn = t[NLIMBS + 1] + carry
                local lon = sn % BASE
                t[NLIMBS] = lon
                t[NLIMBS + 1] = t[NLIMBS + 2] + (sn - lon) / BASE
                t[NLIMBS + 2] = 0
            end
            local ge = (t[NLIMBS + 1] > 0)
            if not ge then ge = (CmpLimbs(t, N) >= 0) end
            if ge then
                local borrow = 0
                for i = 1, NLIMBS do
                    local d = t[i] - N[i] - borrow
                    if d < 0 then d = d + BASE; borrow = 1 else borrow = 0 end
                    t[i] = d
                end
            end
            t[NLIMBS + 1] = nil
            t[NLIMBS + 2] = nil
            return t
        end

        local function Verify(prefix, ver, sigB64, cacheOnly)
            if type(prefix) ~= "string" or type(ver) ~= "string" or type(sigB64) ~= "string" then
                return false, false
            end
            if #sigB64 ~= 171 then return false, false end
            local ck = prefix .. "|" .. ver .. "|" .. sigB64
            local cached = cache[ck]
            if cached ~= nil then
                return cached, true
            end
            if cacheOnly then
                return nil, false
            end
            local sigBytes = B64UrlDecode128(sigB64)
            if not sigBytes then return false, false end
            if not InitModulus() then return false, false end
            local s = BytesToLimbs(sigBytes)
            local ok = false
            if CmpLimbs(s, N) < 0 then
                local sR = MontMul(s, R2)
                local x = sR
                for _ = 1, 16 do
                    x = MontMul(x, x)
                end
                x = MontMul(x, sR)
                local res = MontMul(x, ONE)
                local expected = EM_PREFIX .. Sha256Bytes("WOWPRIME-VER-V1|" .. prefix .. "|" .. ver)
                ok = (LimbsToBytes(res) == expected)
            end
            if #cacheOrder >= 32 then
                local old = table.remove(cacheOrder, 1)
                if old then cache[old] = nil end
            end
            cache[ck] = ok
            cacheOrder[#cacheOrder + 1] = ck
            return ok, false
        end

        verifierPool[pubHex] = Verify
        return Verify
    end

    function AP.VerifyVersionSignature(prefix, ver, sigB64, overridePubHex)
        local fn = AP.BuildVersionVerifier(overridePubHex or AP.VERSION_PUBKEY_HEX)
        if not fn then return false end
        local ok = fn(prefix, ver, sigB64)
        return ok
    end
end

local function ParseSemVersion(v, strictWire)
    if type(v) ~= "string" then return nil end
    local sMaj, sMin, sPat
    if strictWire then
        if #v < 5 or #v > 11 then return nil end
        sMaj, sMin, sPat = v:match("^(%d+)%.(%d+)%.(%d+)$")
        if not sMaj or not sMin or not sPat then return nil end
        if (#sMaj > 1 and sMaj:sub(1, 1) == "0")
            or (#sMin > 1 and sMin:sub(1, 1) == "0")
            or (#sPat > 1 and sPat:sub(1, 1) == "0") then
            return nil
        end
    else
        sMaj, sMin, sPat = v:match("^%s*[vV]?(%d+)%.(%d+)%.?(%d*)%s*$")
        if not sMaj or not sMin then return nil end
        if sPat == "" then sPat = "0" end
    end
    local maj = tonumber(sMaj)
    local min = tonumber(sMin)
    local pat = tonumber(sPat)
    if not maj or not min or not pat then return nil end
    if maj > 20 or min > 50 or pat > 99 then return nil end
    return maj, min, pat
end

local function BaseCompareVersions(_, a, b)
    local a1, a2, a3 = ParseSemVersion(a, false)
    local b1, b2, b3 = ParseSemVersion(b, false)
    if not a1 or not b1 then return 0 end
    if a1 ~= b1 then return (a1 > b1) and 1 or -1 end
    if a2 ~= b2 then return (a2 > b2) and 1 or -1 end
    if a3 ~= b3 then return (a3 > b3) and 1 or -1 end
    return 0
end
AP.CompareVersions = BaseCompareVersions

local function IsPlausibleUpgrade(newVer, curVer)
    local a1, a2, a3 = ParseSemVersion(newVer, true)
    local b1, b2, b3 = ParseSemVersion(curVer, false)
    if not a1 or not b1 then return false end
    if a1 < b1 or (a1 == b1 and a2 < b2) or (a1 == b1 and a2 == b2 and a3 <= b3) then
        return false
    end
    local dMaj = a1 - b1
    if dMaj > 1 then return false end
    if dMaj == 0 then
        if (a2 - b2) > 8 then return false end
        if a2 == b2 and (a3 - b3) > 25 then return false end
    else
        if a2 > 5 or a3 > 25 then return false end
    end
    return true
end
AP.IsPlausibleUpgrade = IsPlausibleUpgrade

local function BaseGetUpdateTodayKey(self)
    if type(self) == "table" and type(self._GetTodayKey) == "function" then
        return tostring(self._GetTodayKey())
    end
    if type(date) == "function" then
        local ok, s = pcall(date, "%Y-%m-%d")
        if ok and type(s) == "string" and s ~= "" then return s end
    end
    if type(time) == "function" then
        return tostring(math.floor((tonumber(time()) or 0) / 86400))
    end
    return "day-0"
end
AP.GetUpdateTodayKey = BaseGetUpdateTodayKey

function AP:CreateVersionChecker(cfg)
    local target = cfg.addon or AP
    local VER_PREFIX = cfg.prefix
    local ADDON_NAME = cfg.addonName
    local ADDON_TITLE = cfg.title or "Addon"
    local FRAME_PFX = cfg.framePrefix or ADDON_TITLE
    local REQUIRE_SIG = (cfg.requireSignature ~= false)
    local CHANNEL_COOLDOWN = 60
    local REPLY_COOLDOWN = 20
    local SENDER_WINDOW = 30
    local SENDER_MAX_MSGS = 4
    local MAX_TRACKED_SENDERS = 128
    local RSA_WINDOW = 10
    local RSA_MAX_FRESH = 4
    local ALLOWED_DISTS = {
        GUILD = true,
        RAID = true,
        PARTY = true,
        BATTLEGROUND = true,
    }

    local remoteBestVer = nil
    local remoteBestSig = nil
    local remoteBestSender = nil
    local promptedDay = nil
    local pendingPrompt = false
    local lastSentAt = {}
    local lastReplyAt = {}
    local blockedSenders = {}
    local blockedCount = 0
    local senderState = {}
    local senderCount = 0
    local rsaWinStart = 0
    local rsaWinCount = 0
    local rejectedCount = 0
    local verifiedCount = 0
    local lastRejectReason = nil
    local localAuthKey = nil
    local localAuthResult = false
    local localAuthReason = "ok"
    local promptFrame, linkFrame

    local function GetNow()
        return (type(GetTime) == "function" and GetTime()) or 0
    end

    local function GetCurVer()
        return tostring(target.VERSION or cfg.version or "0.0.0")
    end

    local function GetCurSig()
        return type(target.VERSION_SIG) == "string" and target.VERSION_SIG or nil
    end

    local function GetVerifier()
        return AP.BuildVersionVerifier(cfg.pubKeyHex or AP.VERSION_PUBKEY_HEX)
    end

    local function EnsureUpdateDB()
        if type(cfg.getDB) == "function" then
            return cfg.getDB()
        end
        AttuneParserDB = AttuneParserDB or {}
        return AttuneParserDB
    end

    local function Reject(reason)
        rejectedCount = rejectedCount + 1
        lastRejectReason = reason
    end

    local function MuteSender(sender, reason)
        if sender and not blockedSenders[sender] then
            if blockedCount >= MAX_TRACKED_SENDERS then
                blockedSenders = {}
                blockedCount = 0
            end
            blockedSenders[sender] = reason or true
            blockedCount = blockedCount + 1
        end
        Reject(reason)
    end

    local function VerifySigned(ver, sig, cacheOnly)
        local fn = GetVerifier()
        if not fn then return false, false end
        return fn(VER_PREFIX, ver, sig, cacheOnly)
    end

    local function VerifySignedWithBudget(ver, sig, now)
        local sigOk, fromCache = VerifySigned(ver, sig, true)
        if fromCache then
            return sigOk, false
        end
        if (now - rsaWinStart) >= RSA_WINDOW then
            rsaWinStart = now
            rsaWinCount = 0
        end
        if rsaWinCount >= RSA_MAX_FRESH then
            return false, true
        end
        rsaWinCount = rsaWinCount + 1
        local fullOk = VerifySigned(ver, sig, false)
        return (fullOk == true), false
    end

    function target:IsLocalBuildAuthentic()
        local cur = GetCurVer()
        local sig = GetCurSig() or ""
        local tocVer = ""
        if ADDON_NAME and type(GetAddOnMetadata) == "function" then
            local okM, mv = pcall(GetAddOnMetadata, ADDON_NAME, "Version")
            if okM and type(mv) == "string" and mv ~= "" then
                tocVer = mv:match("^%s*(.-)%s*$") or mv
            end
        end
        local key = cur .. "|" .. tocVer .. "|" .. sig .. "|" .. tostring(cfg.pubKeyHex or AP.VERSION_PUBKEY_HEX)
        if localAuthKey == key then
            return localAuthResult
        end
        local auth = false
        local reason = "ok"
        if ParseSemVersion(cur, true) == nil then
            reason = "bad_ver"
        elseif tocVer ~= "" and tocVer ~= cur then
            reason = "toc_mismatch"
        elseif not REQUIRE_SIG then
            auth = true
        elseif #sig ~= 171 then
            reason = "bad_sig_len"
        else
            local ok = VerifySigned(cur, sig, false)
            if ok == true then
                auth = true
            else
                reason = "rsa_mismatch"
            end
        end
        localAuthKey = key
        localAuthResult = auth
        localAuthReason = reason
        return auth
    end

    function target:GetVersionSecurityStats()
        local isAuth = target:IsLocalBuildAuthentic()
        return {
            authentic = isAuth,
            authReason = localAuthReason,
            blockedCount = blockedCount,
            rejectedCount = rejectedCount,
            verifiedCount = verifiedCount,
            lastRejectReason = lastRejectReason,
        }
    end

    target.CompareVersions = BaseCompareVersions
    target.GetUpdateTodayKey = BaseGetUpdateTodayKey

    function target:GetAvailableUpdateVersion()
        local cur = GetCurVer()
        if remoteBestVer and target:CompareVersions(remoteBestVer, cur) > 0 then
            return remoteBestVer, remoteBestSender
        end
        return nil, nil
    end

    function target:IsUpdateDismissedToday()
        local db = EnsureUpdateDB()
        return db.updateDismissDay == target:GetUpdateTodayKey()
    end

    function target:IsUpdateIgnored(ver)
        local v = ver or target:GetAvailableUpdateVersion()
        if not v then return false end
        local db = EnsureUpdateDB()
        return db.ignoredRemoteVer == v
    end

    local function CreatePopupDialog(name, w, h, yOff, titleText)
        local f = CreateFrame("Frame", name, UIParent)
        f:SetSize(w, h)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, yOff or 40)
        f:SetFrameStrata("DIALOG")
        f:SetToplevel(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        f:SetClampedToScreen(true)
        PS.ApplyWindow(f, 38)
        if AP.RegisterSpecialFrame then
            AP.RegisterSpecialFrame(name)
        elseif type(UISpecialFrames) == "table" then
            table.insert(UISpecialFrames, name)
        end

        local cl = CreateFrame("Button", nil, f)
        cl:SetPoint("TOPRIGHT", f, "TOPRIGHT", -10, -9)
        PS.StyleClose(cl, 22)
        cl:SetScript("OnClick", function() f:Hide() end)

        if PS.MakeMedallion then
            local emb = PS.MakeMedallion(f, 24, cfg.medallionTex or "ii_attune", cfg.medallionFallback or "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater", false)
            emb:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -9)
        end

        local title = PS.MakeText(f, "H", 14, "GameFontNormal")
        title:SetPoint("TOPLEFT", f, "TOPLEFT", PS.MakeMedallion and 42 or 14, -13)
        title:SetText(titleText)
        return f
    end

    function target:ShowGithubLinkDialog(remoteVer)
        local url = tostring(target.RELEASES_URL or target.GITHUB_URL or cfg.urlFallback or "")
        if not linkFrame then
            local f = CreatePopupDialog(FRAME_PFX .. "LinkDialogFrame", 496, 166, cfg.linkY or 40, "|cffffd200Последний релиз " .. ADDON_TITLE .. " (GitHub)|r")

            f.sub = PS.MakeText(f, "R", 11.5)
            f.sub:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -52)
            f.sub:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -52)
            f.sub:SetJustifyH("LEFT")

            local eb = CreateFrame("EditBox", FRAME_PFX .. "LinkDialogEditBox", f)
            eb:SetSize(464, 26)
            eb:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -84)
            if PS.StyleInput then PS.StyleInput(eb) else PS.StyleBox(eb, 0.65) end
            PS.WireEditBox(eb)
            PS.ApplyFont(eb, "B", 11.5)
            if eb.SetTextInsets then eb:SetTextInsets(8, 8, 0, 0) end
            eb:SetText(url)
            eb:SetScript("OnEscapePressed", function(self)
                if self.ClearFocus then self:ClearFocus() end
                f:Hide()
            end)
            eb:SetScript("OnEnterPressed", function(self)
                if self.HighlightText then self:HighlightText() end
            end)
            if eb.HookScript then
                eb:HookScript("OnEditFocusGained", function(self)
                    if self.HighlightText then self:HighlightText() end
                end)
            else
                eb:SetScript("OnEditFocusGained", function(self)
                    if self.HighlightText then self:HighlightText() end
                end)
            end
            eb:SetScript("OnTextChanged", function(self)
                if self.GetText and self:GetText() ~= url then
                    self:SetText(url)
                    if self.HighlightText then self:HighlightText() end
                end
            end)
            eb:SetScript("OnChar", function(self)
                self:SetText(url)
                if self.HighlightText then self:HighlightText() end
            end)
            f.editBox = eb

            local selBtn = PS.MakeBtn(f, 152, 24, "Выделить ссылку", "gold")
            selBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 14)
            selBtn:SetScript("OnClick", function()
                eb:SetText(url)
                if eb.SetFocus then eb:SetFocus() end
                if eb.HighlightText then eb:HighlightText() end
            end)

            local closeBtn = PS.MakeBtn(f, 110, 24, "Закрыть", "dark")
            closeBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 14)
            closeBtn:SetScript("OnClick", function() f:Hide() end)

            f:SetScript("OnHide", function()
                if eb.ClearFocus then eb:ClearFocus() end
            end)
            linkFrame = f
        end

        local curVer = GetCurVer()
        local rVer = remoteVer or target:GetAvailableUpdateVersion()
        if rVer then
            linkFrame.sub:SetText(string.format(
                "Доступна подтвержденная версия |cff4ade80v%s|r (у вас v%s). Нажмите |cffffd200Ctrl+C|r, чтобы скопировать ссылку на релиз:",
                tostring(rVer), curVer
            ))
        else
            linkFrame.sub:SetText("Нажмите |cffffd200Ctrl+C|r, чтобы скопировать ссылку на последний релиз на GitHub:")
        end
        linkFrame.editBox:SetText(url)
        linkFrame:Show()
        RaiseFrameFront(linkFrame)
        if linkFrame.editBox.SetFocus then linkFrame.editBox:SetFocus() end
        if linkFrame.editBox.HighlightText then linkFrame.editBox:HighlightText() end
        return linkFrame
    end

    function target:ShowUpdatePrompt(remoteVer, force)
        local curVer = GetCurVer()
        local rVer = remoteVer or target:GetAvailableUpdateVersion()
        if not rVer or not IsPlausibleUpgrade(rVer, curVer) then return nil end
        local today = target:GetUpdateTodayKey()
        if not force then
            if promptedDay == today or target:IsUpdateDismissedToday() or target:IsUpdateIgnored(rVer) then
                return nil
            end
            if AP.IsCombatLocked() then
                pendingPrompt = true
                return nil
            end
        end
        promptedDay = today
        pendingPrompt = false

        if not promptFrame then
            local f = CreatePopupDialog(FRAME_PFX .. "UpdatePromptFrame", 416, 206, cfg.promptY or 70, "|cffffd200Доступно обновление " .. ADDON_TITLE .. "|r")

            f.body = PS.MakeText(f, "R", 12)
            if f.body.SetSpacing then f.body:SetSpacing(3) end
            f.body:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -52)
            f.body:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -52)
            f.body:SetJustifyH("LEFT")

            local yesBtn = PS.MakeBtn(f, 176, 26, "Да - открыть ссылку", "green")
            yesBtn:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 44)
            yesBtn:SetScript("OnClick", function()
                local v = f._remoteVer
                f:Hide()
                target:ShowGithubLinkDialog(v)
            end)
            f.yesBtn = yesBtn

            local noBtn = PS.MakeBtn(f, 176, 26, "Нет - не сегодня", "dark")
            noBtn:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -16, 44)
            noBtn:SetScript("OnClick", function()
                local db = EnsureUpdateDB()
                db.updateDismissDay = target:GetUpdateTodayKey()
                f:Hide()
            end)
            f.noBtn = noBtn

            local skipBtn = PS.MakeBtn(f, 224, 22, "Пропустить эту версию", "dark")
            skipBtn:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
            skipBtn:SetScript("OnClick", function()
                local db = EnsureUpdateDB()
                if f._remoteVer then
                    db.ignoredRemoteVer = f._remoteVer
                end
                f:Hide()
            end)
            f.skipBtn = skipBtn

            promptFrame = f
        end

        promptFrame._remoteVer = rVer
        promptFrame.body:SetText(string.format(
            "Обнаружена более новая версия аддона %s |cff4ade80[подпись OK]|r!\nТекущая: |cff94a3b8v%s|r   ->   Новая: |cff4ade80v%s|r\n\nОткрыть окно с копируемой ссылкой на последний релиз?",
            ADDON_TITLE, curVer, tostring(rVer)
        ))
        if promptFrame.skipBtn and promptFrame.skipBtn.label then
            promptFrame.skipBtn.label:SetText("Пропустить v" .. tostring(rVer))
        end
        promptFrame:Show()
        RaiseFrameFront(promptFrame)
        return promptFrame
    end

    local function SendVerOnChannel(ch, isReply, force, legacyPlain)
        if type(SendAddonMessage) ~= "function" then return false end
        if not ALLOWED_DISTS[ch] then return false end
        -- Self-integrity guard: never broadcast from a locally modified/unsigned build
        if not target:IsLocalBuildAuthentic() then return false end
        local now = GetNow()
        if not force and not isReply and lastSentAt[ch] and (now - lastSentAt[ch]) < CHANNEL_COOLDOWN then
            return false
        end
        if not isReply then
            lastSentAt[ch] = now
        end
        local cur = GetCurVer()
        local sig = GetCurSig()
        local payload
        if legacyPlain or not sig or #sig ~= 171 then
            payload = (isReply and "V:" or "Q:") .. cur
        else
            payload = (isReply and "S:" or "R:") .. cur .. ":" .. sig
        end
        return pcall(SendAddonMessage, VER_PREFIX, payload, ch)
    end

    function target:CheckForUpdates(forceBroadcast)
        if not target:IsLocalBuildAuthentic() then return false end
        local sentAny = false
        if type(IsInGuild) == "function" and IsInGuild() then
            if SendVerOnChannel("GUILD", false, forceBroadcast, false) then sentAny = true end
        end
        local inBG = (type(UnitInBattleground) == "function" and UnitInBattleground("player") ~= nil)
        local nRaid = (type(GetNumRaidMembers) == "function" and GetNumRaidMembers()) or 0
        local nParty = (type(GetNumPartyMembers) == "function" and GetNumPartyMembers()) or 0
        if inBG then
            if SendVerOnChannel("BATTLEGROUND", false, forceBroadcast, false) then sentAny = true end
        elseif nRaid > 0 then
            if SendVerOnChannel("RAID", false, forceBroadcast, false) then sentAny = true end
        elseif nParty > 0 then
            if SendVerOnChannel("PARTY", false, forceBroadcast, false) then sentAny = true end
        end
        return sentAny
    end

    local function OnVersionAddonMessage(prefix, msg, dist, sender)
        if prefix ~= VER_PREFIX or type(msg) ~= "string" then return end
        if #msg < 7 or #msg > 240 then
            Reject("bad_len")
            return
        end
        -- Layer 3: strict channel whitelist (blocks WHISPER / SAY / YELL / OFFICER spoofing)
        if not ALLOWED_DISTS[dist] then
            Reject("bad_channel")
            return
        end
        if type(sender) ~= "string" or sender == "" then
            Reject("no_sender")
            return
        end
        local baseSender = sender:match("^([^%-]+)") or sender
        if baseSender == "" then
            Reject("no_sender")
            return
        end
        local me = type(UnitName) == "function" and UnitName("player") or nil
        if me and baseSender == me then return end

        -- Layer 4a: O(1) drop for session-muted spoofers/spammers (zero crypto CPU)
        if blockedSenders[baseSender] then
            Reject("sender_muted")
            return
        end

        local now = GetNow()
        local st = senderState[baseSender]
        if not st then
            if senderCount >= MAX_TRACKED_SENDERS then
                senderState = {}
                senderCount = 0
            end
            st = { winStart = now, winCount = 0, strikes = 0, claimedVer = nil }
            senderState[baseSender] = st
            senderCount = senderCount + 1
        end
        if (now - st.winStart) >= SENDER_WINDOW then
            st.winStart = now
            st.winCount = 0
        end
        st.winCount = st.winCount + 1
        if st.winCount > SENDER_MAX_MSGS then
            MuteSender(baseSender, "flood")
            return
        end

        -- Parse signed (S/R) or legacy unsigned (V/Q) wire message
        local isSigned = false
        local kind, ver, sig = msg:match("^([SR]):([%d%.]+):([A-Za-z0-9_%-]+)$")
        if kind and ver and sig then
            isSigned = true
        else
            kind, ver = msg:match("^([VQ]):([%d%.]+)$")
            sig = nil
        end
        if not kind or not ver then
            MuteSender(baseSender, "malformed")
            return
        end

        -- Layer 2: strict semver syntax & absolute bounds (kills 1.6.999999 immediately)
        if ParseSemVersion(ver, true) == nil then
            MuteSender(baseSender, "invalid_ver")
            return
        end

        -- Layer 4b: version-hopping detection (same sender changing claimed version mid-session)
        if st.claimedVer and st.claimedVer ~= ver then
            MuteSender(baseSender, "version_hop")
            return
        end
        st.claimedVer = ver

        local curVer = GetCurVer()
        local cmp = target:CompareVersions(ver, curVer)
        if cmp > 0 then
            -- Layer 2b: realistic jump bound before spending any RSA CPU
            if not IsPlausibleUpgrade(ver, curVer) then
                MuteSender(baseSender, "implausible_jump")
                return
            end

            -- Layer 1: RSA-1024 + SHA-256 cryptographic authenticity check
            if REQUIRE_SIG then
                if not isSigned then
                    st.strikes = st.strikes + 1
                    if st.strikes >= 2 then
                        MuteSender(baseSender, "unsigned_spoof")
                    else
                        Reject("unsigned")
                    end
                    return
                end
                -- Layer 4c: check uncached RSA budget BEFORE executing big-int math (anti-CPU-DoS)
                local sigOk, rateLimited = VerifySignedWithBudget(ver, sig, now)
                if rateLimited then
                    Reject("rsa_rate_limit")
                    return
                end
                if not sigOk then
                    MuteSender(baseSender, "bad_signature")
                    return
                end
                verifiedCount = verifiedCount + 1
            end

            if not remoteBestVer or target:CompareVersions(ver, remoteBestVer) > 0 then
                remoteBestVer = ver
                remoteBestSig = sig
                remoteBestSender = baseSender
                local db = EnsureUpdateDB()
                db.lastSeenRemoteVer = ver
                db.lastSeenRemoteSig = sig
            end
            if type(cfg.onRemoteUpdate) == "function" then
                pcall(cfg.onRemoteUpdate, remoteBestVer)
            end
            if promptedDay ~= target:GetUpdateTodayKey()
                and not target:IsUpdateDismissedToday()
                and not target:IsUpdateIgnored(remoteBestVer) then
                if AP.IsCombatLocked() then
                    pendingPrompt = true
                else
                    target:ShowUpdatePrompt(remoteBestVer, false)
                end
            end
        elseif kind == "S" and cmp == 0 and isSigned then
            -- Peer already broadcast our same version on this channel -> suppress duplicate reply
            local sigOk, rateLimited = VerifySignedWithBudget(ver, sig, now)
            if not rateLimited and sigOk then
                lastReplyAt[dist] = now
            end
        elseif (kind == "R" or kind == "Q") and cmp < 0 then
            -- Anti-amplification reply cooldown + only reply from authentic local build
            if not target:IsLocalBuildAuthentic() then return end
            if not lastReplyAt[dist] or (now - lastReplyAt[dist]) >= REPLY_COOLDOWN then
                lastReplyAt[dist] = now
                -- Reply signed S: to hardened R: peers, legacy V: to older Q: peers for smooth upgrade
                SendVerOnChannel(dist, true, true, (kind == "Q"))
            end
        end
    end

    local verEv = CreateFrame("Frame")
    verEv:RegisterEvent("PLAYER_LOGIN")
    verEv:RegisterEvent("CHAT_MSG_ADDON")
    verEv:RegisterEvent("PLAYER_ENTERING_WORLD")
    verEv:RegisterEvent("PARTY_MEMBERS_CHANGED")
    verEv:RegisterEvent("RAID_ROSTER_UPDATE")
    verEv:RegisterEvent("PLAYER_REGEN_ENABLED")
    verEv:SetScript("OnEvent", function(_, event, a1, a2, a3, a4)
        if event == "PLAYER_LOGIN" then
            local db = EnsureUpdateDB()
            local savedVer = db.lastSeenRemoteVer
            local savedSig = db.lastSeenRemoteSig
            local cur = GetCurVer()
            local validSaved = false
            if type(savedVer) == "string" and IsPlausibleUpgrade(savedVer, cur) then
                if not REQUIRE_SIG then
                    validSaved = true
                elseif type(savedSig) == "string" and #savedSig == 171 then
                    local ok = VerifySigned(savedVer, savedSig)
                    validSaved = (ok == true)
                end
            end
            if validSaved then
                remoteBestVer = savedVer
                remoteBestSig = savedSig
            else
                -- Auto-heal any stale, unverified or poisoned SavedVariables entry
                db.lastSeenRemoteVer = nil
                db.lastSeenRemoteSig = nil
            end
        elseif event == "CHAT_MSG_ADDON" then
            OnVersionAddonMessage(a1, a2, a3, a4)
        elseif event == "PLAYER_ENTERING_WORLD" then
            AP.After(cfg.enterDelay or 4.0, function() target:CheckForUpdates(false) end, cfg.enterTag or (VER_PREFIX .. "_enter"))
        elseif event == "PARTY_MEMBERS_CHANGED" or event == "RAID_ROSTER_UPDATE" then
            AP.After(2.0, function() target:CheckForUpdates(false) end, cfg.groupTag or (VER_PREFIX .. "_group"))
        elseif event == "PLAYER_REGEN_ENABLED" then
            if pendingPrompt and remoteBestVer
                and promptedDay ~= target:GetUpdateTodayKey()
                and not target:IsUpdateDismissedToday()
                and not target:IsUpdateIgnored(remoteBestVer) then
                target:ShowUpdatePrompt(remoteBestVer, false)
            end
        end
    end)
end

AP:CreateVersionChecker({
    addon = AP,
    addonName = "AttuneParser",
    prefix = "AP_VER",
    title = "AttuneParser",
    framePrefix = "AttuneParser",
    urlFallback = "https://github.com/Soodoqie/AttuneParser/releases/latest",
    medallionTex = "ii_attune",
    medallionFallback = "Interface\\Icons\\INV_Enchant_EssenceCosmicGreater",
    linkY = 40,
    promptY = 70,
    enterDelay = 4.0,
    enterTag = "ap_ver_enter",
    groupTag = "ap_ver_group",
    getDB = function()
        AttuneParserDB = AttuneParserDB or {}
        return AttuneParserDB
    end,
    onRemoteUpdate = function()
        if mainFrame and mainFrame:IsShown() then
            AP.After(0.05, function() AP:RefreshUI() end, "ap_ver_ui_ref")
        end
    end,
})

AP.ModuleLoaded("UI", 2)
