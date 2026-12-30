-- AttuneParser_Stats.lua - Калькулятор характеристик, корзин перемножения WoW Prime и прогноз статов в бою
local AP = rawget(_G, "AttuneParser")
if not AP then return end
local AfterOnce = AP.AfterOnce or AP.After
local calcFrame

local math_floor, math_max, math_min = math.floor, math.max, math.min
local tonumber, tostring, pairs, ipairs = tonumber, tostring, pairs, ipairs
local tinsert, tconcat, tsort = table.insert, table.concat, table.sort

---------------------------------------------------------------------------
-- 1. Constants, Difficulty Table & Tooltip Scan Helpers
---------------------------------------------------------------------------
local STATS = {}
AP.statsCalc = STATS

local DIFF_MODS = AP.Rules.Difficulties

-- 0-indexed equipment slots used by Custom_SlotEnchant (15 enchantable slots)
local SLOT_ENCH_ORDER = { 0, 1, 2, 14, 4, 8, 9, 5, 6, 7, 10, 11, 15, 16, 17 }
-- 0-indexed equipment slots used by Custom_SlotSockets (17 socketable slots, excl. shirt 3)
local SLOT_SOCKETS_ORDER = { 0, 1, 2, 14, 4, 8, 9, 5, 6, 7, 10, 11, 12, 13, 15, 16, 17 }
local SLOT_FALLBACK_RU = {
    [0] = "Голова", [1] = "Шея", [2] = "Плечи", [4] = "Грудь",
    [5] = "Пояс", [6] = "Ноги", [7] = "Ступни", [8] = "Запястья",
    [9] = "Кисти рук", [10] = "Кольцо 1", [11] = "Кольцо 2",
    [12] = "Аксессуар 1", [13] = "Аксессуар 2",
    [14] = "Спина", [15] = "Правая рука", [16] = "Левая рука", [17] = "Дальний бой",
}

local KINGS_SPELLS = { [20217] = true, [25898] = true, [72586] = true, [69378] = true }
local MOTW_SPELLS = { [1126] = true, [21849] = true, [48469] = true, [48470] = true, [69381] = true, [72588] = true }
local MIGHT_SPELLS = { [19740] = true, [25782] = true, [48932] = true, [48934] = true, [47436] = true }
local INT_SPELLS = { [1459] = true, [23028] = true, [42995] = true, [43002] = true, [61024] = true, [61316] = true }

local scanTip
local scanCache = {
    spells = {},
    gearSig = nil,
    gear = nil,
    slotSocketSig = nil,
    slotSockets = nil,
    talentSig = nil,
    talents = nil,
}

local slotSocketsState = {
    loaded = false,
    map = {},
    rawMap = "",
    meta = { has = false, r = 0, y = 0, b = 0, met = false },
    rawMeta = "",
}
STATS.slotSockets = slotSocketsState

local function EnsureStatsScanTip()
    if not scanTip and type(CreateFrame) == "function" then
        scanTip = CreateFrame("GameTooltip", "AP_StatsCalcScanTip", UIParent, "GameTooltipTemplate")
        if scanTip and scanTip.SetOwner then
            scanTip:SetOwner(UIParent, "ANCHOR_NONE")
        end
    end
    return scanTip
end

-- Keep punctuation, decimal separators and ё when parsing stat lines.
local NormLow = AP.LowerText

local function IsLineGreen(r, g, b, hasColor)
    if not hasColor then return nil end
    return (g or 0) >= 0.65 and (r or 1) <= 0.45
end

local function IsLineGrey(r, g, b, hasColor)
    if not hasColor then return false end
    r, g, b = r or 1, g or 1, b or 1
    return r <= 0.65 and g <= 0.65 and b <= 0.65 and math.abs(r - g) < 0.12 and math.abs(g - b) < 0.12
end

local function ReadTipLinesColored(tip)
    local lines = {}
    local n = (tip and tip.NumLines and tip:NumLines()) or 0
    for i = 1, n do
        local fl = rawget(_G, "AP_StatsCalcScanTipTextLeft" .. i)
        local fr = rawget(_G, "AP_StatsCalcScanTipTextRight" .. i)
        local tl = fl and fl.GetText and fl:GetText()
        if tl and tl ~= "" then
            local r, g, b, hc = 1, 1, 1, false
            if fl.GetTextColor then
                local cr, cg, cb = fl:GetTextColor()
                if cr and cg and cb then r, g, b, hc = cr, cg, cb, true end
            end
            lines[#lines + 1] = { text = tl, r = r, g = g, b = b, hasColor = hc }
        end
        local tr = fr and fr.GetText and fr:GetText()
        if tr and tr ~= "" then
            local r, g, b, hc = 1, 1, 1, false
            if fr.GetTextColor then
                local cr, cg, cb = fr:GetTextColor()
                if cr and cg and cb then r, g, b, hc = cr, cg, cb, true end
            end
            lines[#lines + 1] = { text = tr, r = r, g = g, b = b, hasColor = hc }
        end
    end
    return lines
end

local function ReadTipLines(tip)
    local colored = ReadTipLinesColored(tip)
    local lines = {}
    for i = 1, #colored do lines[i] = colored[i].text end
    return lines
end

local function ReadSpellTooltipText(spellId)
    spellId = tonumber(spellId)
    if not spellId or spellId <= 0 then return "", nil end
    if scanCache.spells[spellId] ~= nil then
        local c = scanCache.spells[spellId]
        return c.desc or "", c.name
    end
    local sName = (type(GetSpellInfo) == "function") and (GetSpellInfo(spellId)) or nil
    local desc = ""
    local t = EnsureStatsScanTip()
    if t and type(t.SetHyperlink) == "function" then
        t:SetOwner(UIParent, "ANCHOR_NONE")
        if t.ClearLines then t:ClearLines() end
        local spLink = (type(GetSpellLink) == "function" and GetSpellLink(spellId)) or ("spell:" .. spellId)
        local ok = pcall(t.SetHyperlink, t, spLink)
        if not ok and spLink ~= ("spell:" .. spellId) then
            ok = pcall(t.SetHyperlink, t, "spell:" .. spellId)
        end
        if ok then
            local lines = ReadTipLines(t)
            local body = {}
            for i = 2, #lines do
                local ln = lines[i]
                local low = NormLow(ln)
                if not low:find("^мгновенн") and not low:find("^пассивн") and not low:find("^время восст") and not low:find("^дальность") then
                    body[#body + 1] = ln
                end
            end
            desc = tconcat(body, " ")
            if (not sName or sName == "") and lines[1] then
                sName = lines[1]
            end
        end
        if t.Hide then t:Hide() end
    end
    if desc ~= "" or sName then
        scanCache.spells[spellId] = { name = sName, desc = desc }
    end
    return desc, sName
end

local function ReadBuffTooltipText(auraIndex)
    local t = EnsureStatsScanTip()
    if not t or type(t.SetUnitBuff) ~= "function" then return "" end
    t:SetOwner(UIParent, "ANCHOR_NONE")
    if t.ClearLines then t:ClearLines() end
    local ok = pcall(t.SetUnitBuff, t, "player", auraIndex)
    local out = ""
    if ok then
        local lines = ReadTipLines(t)
        local body = {}
        for i = 2, #lines do
            local ln = lines[i]
            if not ln:find("^Осталось") and not ln:find("^%d+ мин") and not ln:find("^%d+ ч") and not ln:find("^%d+ сек") then
                body[#body + 1] = ln
            end
        end
        out = tconcat(body, " ")
    end
    if t.Hide then t:Hide() end
    return out
end

local function FmtNum(n)
    n = math_floor((tonumber(n) or 0) + 0.5)
    local neg = (n < 0)
    if neg then n = -n end
    local s = tostring(n)
    local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
    return neg and ("-" .. out) or out
end

local function FmtDeltaNum(delta)
    delta = math_floor((tonumber(delta) or 0) + 0.5)
    local sign = (delta > 0) and "+" or ""
    local av = math.abs(delta)
    if av >= 100000 then
        return sign .. string.format("%.0fk", delta / 1000)
    elseif av >= 10000 then
        return sign .. string.format("%.1fk", delta / 1000)
    end
    return sign .. FmtNum(delta)
end

local function FmtPct(v, showPlus)
    v = tonumber(v) or 0
    local av = math.abs(v)
    local fmt = (math.abs(av - math_floor(av + 0.0001)) < 0.01) and "%.0f%%" or (math.abs(av * 10 - math_floor(av * 10 + 0.001)) < 0.05 and "%.1f%%" or "%.2f%%")
    local s = string.format(fmt, v)
    if showPlus and v > 0 then return "+" .. s end
    return s
end

local function FmtMult(m)
    m = tonumber(m) or 1
    return string.format("x%.3f", m):gsub("0+$", ""):gsub("%.$", ".0")
end

---------------------------------------------------------------------------
-- 2. Russian Modifier Parser (Perks, Guild Perks, Buffs, Gear Tooltips)
---------------------------------------------------------------------------
local function NewModBucket()
    return {
        -- Percentage modifiers (summed within bucket, e.g. 3.44 means +3.44%)
        allStatsPct = 0,
        strPct = 0, agiPct = 0, staPct = 0, intPct = 0, spiPct = 0,
        apPct = 0, spPct = 0, hpPct = 0, armorPct = 0,
        dmgPct = 0, critDmgPct = 0, healPct = 0,
        critPct = 0, hastePct = 0, leechPct = 0, runPct = 0,
        -- Flat modifiers
        str = 0, agi = 0, sta = 0, int = 0, spi = 0,
        ap = 0, sp = 0, crit = 0, haste = 0, hit = 0, exp = 0, arp = 0,
        armor = 0, def = 0, dodge = 0, parry = 0, block = 0, resil = 0, mp5 = 0,
    }
end

local function AddModBucket(dst, src)
    for k, v in pairs(src) do
        if type(v) == "number" and v ~= 0 then
            dst[k] = (dst[k] or 0) + v
        end
    end
end

local function IsProcDescription(desc)
    if type(desc) ~= "string" or desc == "" then return false end
    local low = NormLow(desc)
    local triggers = {
        "с вероятностью", "при попадании", "при критическом", "при применении",
        "при получении", "при нанесении", "при исцелении", "при убийстве",
        "при атаке", "суммируется до", "накладывает", "в течение",
        "шанс ", "прок", "когда здоровье", "если здоровье", "после убийства",
        "при входе в бой", "раз в ", "chance on", "on hit", "when you",
    }
    for _, pat in ipairs(triggers) do
        if low:find(pat, 1, true) then return true end
    end
    return false
end

local function ExtractPctValue(raw)
    if not raw then return nil end
    local clean = raw:gsub(",", ".")
    return tonumber(clean)
end

local function ApplyRussianPctPhrase(mods, val, clauseLow)
    if not val or val == 0 or val > 500 then return false end
    local matched = false
    if clauseLow:find("все характеристики", 1, true) or clauseLow:find("всем характеристикам", 1, true)
       or clauseLow:find("всех характеристик", 1, true) or clauseLow:find("все основные характеристики", 1, true) then
        mods.allStatsPct = mods.allStatsPct + val
        matched = true
    else
        if clauseLow:find("силе атаки", 1, true) or clauseLow:find("силу атаки", 1, true) or clauseLow:find("силы атаки", 1, true) or clauseLow:find("сила атаки", 1, true) then
            mods.apPct = mods.apPct + val
            matched = true
        elseif clauseLow:find("силе заклинаний", 1, true) or clauseLow:find("силу заклинаний", 1, true) or clauseLow:find("силы заклинаний", 1, true) or clauseLow:find("сила заклинаний", 1, true) then
            mods.spPct = mods.spPct + val
            matched = true
        elseif clauseLow:find("силу", 1, true) or clauseLow:find("силе", 1, true) or clauseLow:find("силы", 1, true) or clauseLow:find("сила", 1, true) then
            mods.strPct = mods.strPct + val
            matched = true
        end
        if clauseLow:find("ловкост", 1, true) then mods.agiPct = mods.agiPct + val; matched = true end
        if clauseLow:find("выносливост", 1, true) then mods.staPct = mods.staPct + val; matched = true end
        if clauseLow:find("интеллект", 1, true) then mods.intPct = mods.intPct + val; matched = true end
        if clauseLow:find("духу", 1, true) or clauseLow:find("духа", 1, true) or clauseLow:find("дух ", 1, true) or clauseLow:find("дух$", 1, false) then
            mods.spiPct = mods.spiPct + val
            matched = true
        end
    end
    local isCritDmg = clauseLow:find("крит урон", 1, true)
        or clauseLow:find("критический урон", 1, true) or clauseLow:find("критического урона", 1, true) or clauseLow:find("критическому урону", 1, true)
        or clauseLow:find("урон от критическ", 1, true) or clauseLow:find("урон критическ", 1, true)
        or clauseLow:find("критический эффект", 1, true) or clauseLow:find("критического эффекта", 1, true) or clauseLow:find("критическому эффекту", 1, true)
    if isCritDmg then
        mods.critDmgPct = mods.critDmgPct + val
        matched = true
    elseif clauseLow:find("крит", 1, true) and (clauseLow:find("вероятн", 1, true) or clauseLow:find("шанс", 1, true) or clauseLow:find("удар", 1, true)) then
        mods.critPct = mods.critPct + val
        matched = true
    elseif clauseLow:find("наносим", 1, true) and clauseLow:find("урон", 1, true)
           or clauseLow:find("урон ", 1, true) or clauseLow:find("урона", 1, true) or clauseLow:find("урону", 1, true) then
        if not clauseLow:find("получаем", 1, true) and not clauseLow:find("снижает урон", 1, true) then
            mods.dmgPct = mods.dmgPct + val
            matched = true
        end
    end
    if clauseLow:find("исцелен", 1, true) or clauseLow:find("лечен", 1, true) then
        if not clauseLow:find("получаем", 1, true) then
            mods.healPct = mods.healPct + val
            matched = true
        end
    end
    if clauseLow:find("скорость бега", 1, true) or clauseLow:find("скорость передвиж", 1, true) or clauseLow:find("скорости передвиж", 1, true) then
        mods.runPct = mods.runPct + val
        matched = true
    elseif clauseLow:find("скорост", 1, true) and (clauseLow:find("атак", 1, true) or clauseLow:find("заклинан", 1, true) or clauseLow:find("применен", 1, true) or clauseLow:find("боя", 1, true)) then
        mods.hastePct = mods.hastePct + val
        matched = true
    end
    if clauseLow:find("вампиризм", 1, true) or clauseLow:find("похищен", 1, true) then
        mods.leechPct = mods.leechPct + val
        matched = true
    end
    if clauseLow:find("запас здоров", 1, true) or clauseLow:find("максимальному здоров", 1, true) or clauseLow:find("здоровь", 1, true) then
        if not clauseLow:find("ниже", 1, true) and not clauseLow:find("выше", 1, true) and not clauseLow:find("восстан", 1, true) then
            mods.hpPct = mods.hpPct + val
            matched = true
        end
    end
    if clauseLow:find("брон", 1, true) and not clauseLow:find("пробиван", 1, true) and not clauseLow:find("игнорир", 1, true) then
        mods.armorPct = mods.armorPct + val
        matched = true
    end
    return matched
end

local function ScaleModBucket(bucket, factor)
    for k, v in pairs(bucket) do
        if type(v) == "number" and v ~= 0 then
            bucket[k] = v * factor
        end
    end
end

local function IsSingleSpellClause(low)
    if type(low) ~= "string" or low == "" then return false end
    if low:find("«", 1, true) or low:find("от способности", 1, true) or low:find("способностей ", 1, true)
       or low:find("заклинания ", 1, true) or low:find("заклинаний школы", 1, true) or low:find("умения ", 1, true)
       or low:find("от автоатак", 1, true) or low:find("питомц", 1, true) or low:find("прислужник", 1, true) then
        return true
    end
    return false
end

local STAT_RU_SHORT = {
    str = "Сила", agi = "Ловк.", sta = "Вынос.", int = "Инт.", spi = "Дух",
    ap = "АП", sp = "СПД", armor = "Броня",
}

local function IdentifyConvStat(txt)
    if not txt or txt == "" then return nil end
    if txt:find("сила атаки", 1, true) or txt:find("силу атаки", 1, true) or txt:find("силы атаки", 1, true) or txt:find("силе атаки", 1, true) then return "ap" end
    if txt:find("силу заклинан", 1, true) or txt:find("силы заклинан", 1, true) or txt:find("силе заклинан", 1, true) or txt:find("сила заклинан", 1, true) then return "sp" end
    if txt:find("интеллект", 1, true) then return "int" end
    if txt:find("выносливост", 1, true) then return "sta" end
    if txt:find("ловкост", 1, true) then return "agi" end
    if txt:find("брон", 1, true) and not txt:find("пробиван", 1, true) then return "armor" end
    if txt:find("дух", 1, true) then return "spi" end
    if txt:find("силу", 1, true) or txt:find("силы", 1, true) or txt:find("силе", 1, true) or txt:find("сила", 1, true) then return "str" end
    return nil
end

-- Detects stat-to-stat conversions like "Увеличивает силу заклинаний на 10% от интеллекта"
-- or "Увеличивает силу атаки на 3 ед. за каждые 180 ед. показателя брони"
local function ParseClauseConversion(clLow)
    if type(clLow) ~= "string" or clLow == "" then return nil end
    local before, pctStr, after = clLow:match("^(.-)%s+([%+%-]?%d+[%.,]?%d*)%%%s+от%s+(.+)$")
    if before and pctStr and after then
        local dst = IdentifyConvStat(before)
        local src = IdentifyConvStat(after)
        local pct = ExtractPctValue(pctStr)
        if dst and src and dst ~= src and pct and pct > 0 and pct <= 500 then
            return { src = src, dst = dst, pct = pct }
        end
    end
    local b2, n1, n2, a2 = clLow:match("^(.-)%s+на%s+(%d+[%.,]?%d*)%s*ед%.?%s+за%s+каждые%s+(%d+[%.,]?%d*)%s*(.*)$")
    if not b2 then
        b2, n1, n2, a2 = clLow:match("^(.-)%s+на%s+(%d+[%.,]?%d*)%s+за%s+каждые%s+(%d+[%.,]?%d*)%s*(.*)$")
    end
    if b2 and n1 and n2 and a2 then
        local dst = IdentifyConvStat(b2)
        local src = IdentifyConvStat(a2)
        local v1, v2 = ExtractPctValue(n1), ExtractPctValue(n2)
        if dst and src and dst ~= src and v1 and v2 and v2 > 0 then
            return { src = src, dst = dst, pct = (v1 / v2) * 100 }
        end
    end
    return nil
end

local function FormatConversionShort(cv)
    if not cv then return "" end
    local dLbl = STAT_RU_SHORT[cv.dst] or cv.dst
    local sLbl = STAT_RU_SHORT[cv.src] or cv.src
    return dLbl .. " +" .. FmtPct(cv.pct, false) .. " от " .. sLbl
end

local function ApplyRussianFlatPhrase(flat, val, phraseLow)
    if not val or val == 0 or math.abs(val) > 500000 then return false end
    local matched = false
    if phraseLow:find("всем характеристикам", 1, true) or phraseLow:find("все характеристики", 1, true) or phraseLow:find("всех характеристик", 1, true) then
        flat.str = flat.str + val
        flat.agi = flat.agi + val
        flat.sta = flat.sta + val
        flat.int = flat.int + val
        flat.spi = flat.spi + val
        return true
    end
    if phraseLow:find("силе атаки", 1, true) or phraseLow:find("силу атаки", 1, true) or phraseLow:find("силы атаки", 1, true) or phraseLow:find("сила атаки", 1, true) then
        flat.ap = flat.ap + val; matched = true
    elseif phraseLow:find("силе заклинан", 1, true) or phraseLow:find("силу заклинан", 1, true) or phraseLow:find("силы заклинан", 1, true) or phraseLow:find("сила заклинан", 1, true) then
        flat.sp = flat.sp + val; matched = true
    elseif phraseLow:find("силе", 1, true) or phraseLow:find("силу", 1, true) or phraseLow:find("силы", 1, true) or phraseLow:find("сила", 1, true) then
        flat.str = flat.str + val; matched = true
    end
    if phraseLow:find("ловкост", 1, true) then flat.agi = flat.agi + val; matched = true end
    if phraseLow:find("выносливост", 1, true) then flat.sta = flat.sta + val; matched = true end
    if phraseLow:find("интеллект", 1, true) then flat.int = flat.int + val; matched = true end
    if phraseLow:find("духу", 1, true) or phraseLow:find("духа", 1, true) or phraseLow:find("дух ", 1, true) or phraseLow:find("дух$", 1, false) then
        flat.spi = flat.spi + val; matched = true
    end
    if phraseLow:find("крит", 1, true) and not phraseLow:find("урон", 1, true) and not phraseLow:find("эффект", 1, true) then
        flat.crit = flat.crit + val; matched = true
    end
    if phraseLow:find("скорост", 1, true) and not phraseLow:find("бега", 1, true) and not phraseLow:find("передвиж", 1, true) then
        flat.haste = flat.haste + val; matched = true
    end
    if phraseLow:find("меткост", 1, true) then flat.hit = flat.hit + val; matched = true end
    if phraseLow:find("мастерств", 1, true) then flat.exp = flat.exp + val; matched = true end
    if phraseLow:find("пробивани", 1, true) and phraseLow:find("брон", 1, true) then
        flat.arp = flat.arp + val; matched = true
    elseif phraseLow:find("брон", 1, true) and not phraseLow:find("пробиван", 1, true) then
        flat.armor = flat.armor + val; matched = true
    end
    if phraseLow:find("защит", 1, true) then flat.def = flat.def + val; matched = true end
    if phraseLow:find("уклонен", 1, true) then flat.dodge = flat.dodge + val; matched = true end
    if phraseLow:find("парирован", 1, true) then flat.parry = flat.parry + val; matched = true end
    if phraseLow:find("устойчив", 1, true) then flat.resil = flat.resil + val; matched = true end
    if phraseLow:find("маны раз в 5", 1, true) or phraseLow:find("маны каждые 5", 1, true) then
        flat.mp5 = flat.mp5 + val; matched = true
    end
    return matched
end

local function PrepRussianClauses(desc)
    local low = NormLow(desc)
    return low:gsub("(%d)%.(%d)", "%1,%2")
              :gsub("крит%.%s*", "крит ")
              :gsub("ед%.%s*", "ед ")
              :gsub("сек%.%s*", "сек ")
              :gsub("мин%.%s*", "мин ")
              :gsub("ур%.%s*", "ур ")
end

local function ParseRussianFlatStats(desc)
    local flat = NewModBucket()
    if type(desc) ~= "string" or desc == "" then return flat, false end
    local any = false
    for clLow in PrepRussianClauses(desc):gmatch("[^%.%;\n]+") do
        if not clLow:find("требуется", 1, true) and not clLow:find("подходит только", 1, true)
           and not clLow:find("цена продажи", 1, true) and not ParseClauseConversion(clLow) then
            local tmp = clLow:gsub("%s+и%s+", "\001"):gsub(",%s+", "\001")
            for seg in tmp:gmatch("[^\001]+") do
                -- Format 1: "+42 к силе атаки" / "+10 ко всем характеристикам"
                local matchedSeg = false
                for signNum, prep, tail in seg:gmatch("([%+%-]%d+)%s+(%S+)%s+(.+)") do
                    if prep == "к" or prep == "ко" then
                        local afterNum = seg:match(signNum:gsub("([%+%-])", "%%%1") .. "(.)")
                        if afterNum ~= "%" then
                            local v = tonumber(signNum)
                            if v and ApplyRussianFlatPhrase(flat, v, tail) then
                                matchedSeg = true; any = true
                            end
                        end
                    end
                end
                -- Format 2: "повышает силу на 450 на 15 сек" / "увеличивает силу атаки на 1000"
                if not matchedSeg then
                    local target, numStr, afterCh = seg:match("(.-)%s+на%s+(%d+)([^%d]?)")
                    if target and numStr and afterCh ~= "%" and not seg:find("на%s+" .. numStr .. "%s*сек") and not seg:find("на%s+" .. numStr .. "%s*мин") then
                        local v = tonumber(numStr)
                        if v and v > 0 and ApplyRussianFlatPhrase(flat, v, target) then
                            any = true
                        end
                    end
                end
            end
        end
    end
    return flat, any
end

local function ParseRussianEffectModifiers(desc, opts)
    local mods = NewModBucket()
    local convs = {}
    if type(desc) ~= "string" or desc == "" then return mods, false, convs end
    local skipSingleSpell = opts and opts.skipSingleSpell
    local any = false
    local prevClauseMods = nil
    -- Split by sentence / clause separators while protecting decimal numbers & abbreviations
    for clLow in PrepRussianClauses(desc):gmatch("[^%.%;\n]+") do
        -- 1. Check stat-to-stat conversions FIRST ("на 10% от интеллекта") so they are never misread as % stat!
        -- Note: meta-gem "небольшое увеличение скорости бега" is NOT applied by WoW Prime server, so intentionally do not add fake +8% run speed!
        local cv = ParseClauseConversion(clLow)
        if cv then
            convs[#convs + 1] = cv
            any = true
            prevClauseMods = nil
        else
            local singleSp = skipSingleSpell and IsSingleSpellClause(clLow)
            -- Avoid parsing trigger chances/events ("с вероятностью 15%", "при критическом ударе", "при нанесении урона") as stat bonuses
            local cleaned = clLow:gsub("с%s+вероятностью%s+%d+[%.,]?%d*%%", "")
                                 :gsub("вероятность%s+%d+[%.,]?%d*%%", "")
                                 :gsub("шансом%s+%d+[%.,]?%d*%%", "")
                                 :gsub("при%s+нанесении%s+критического%s+удара", "")
                                 :gsub("при%s+критическом%s+ударе", "")
                                 :gsub("при%s+нанесении%s+урона", "")
                                 :gsub("при%s+получении%s+урона", "")
                                 :gsub("при%s+исцелении%s+цели", "")
            local pctCount = 0
            for _ in cleaned:gmatch("[%+%-%d][%d%.,]*%%") do pctCount = pctCount + 1 end

            local subClauses = {}
            if pctCount > 1 then
                local tmp = cleaned:gsub("%s+и%s+", "\001"):gsub(",%s+", "\001")
                for seg in tmp:gmatch("[^\001]+") do
                    subClauses[#subClauses + 1] = seg
                end
            else
                subClauses[1] = cleaned
            end

            local cMods = NewModBucket()
            local clauseMatched = false
            for _, seg in ipairs(subClauses) do
                local segLow = seg
                local isNeg = segLow:find("уменьша", 1, true) or segLow:find("снижа", 1, true)
                for numStr in seg:gmatch("([%+%-]?%d+[%.,]?%d*)%%") do
                    local v = ExtractPctValue(numStr)
                    if v and v ~= 0 then
                        if isNeg and v > 0 and not numStr:find("^%+") then v = -v end
                        if singleSp then
                            -- For single-ability talents, still allow primary stats / run speed / armor / HP, skip global dmg/crit/heal/haste
                            local tmpM = NewModBucket()
                            if ApplyRussianPctPhrase(tmpM, v, segLow) then
                                tmpM.dmgPct, tmpM.critPct, tmpM.critDmgPct, tmpM.healPct, tmpM.hastePct = 0, 0, 0, 0, 0
                                for _, nv in pairs(tmpM) do
                                    if type(nv) == "number" and nv ~= 0 then
                                        AddModBucket(cMods, tmpM)
                                        clauseMatched = true
                                        any = true
                                        break
                                    end
                                end
                            end
                        else
                            if ApplyRussianPctPhrase(cMods, v, segLow) then
                                clauseMatched = true
                                any = true
                            end
                        end
                    end
                end
            end

            local stacks = tonumber(clLow:match("суммируется%s+до%s+(%d+)")) or tonumber(clLow:match("до%s+(%d+)%s+раз"))
            if stacks and stacks > 1 and stacks <= 20 then
                if clauseMatched then
                    ScaleModBucket(cMods, stacks)
                elseif prevClauseMods then
                    local extra = NewModBucket()
                    AddModBucket(extra, prevClauseMods)
                    ScaleModBucket(extra, stacks - 1)
                    AddModBucket(mods, extra)
                end
            end
            if clauseMatched then
                AddModBucket(mods, cMods)
                prevClauseMods = cMods
            end
        end
    end
    return mods, any, convs
end

local function SummarizeModBucket(mods, convs)
    local parts = {}
    if mods then
        local function addP(lbl, v)
            if v and math.abs(v) >= 0.01 then parts[#parts + 1] = lbl .. " " .. FmtPct(v, true) end
        end
        local function addF(lbl, v)
            if v and math.abs(v) >= 1 then parts[#parts + 1] = (v > 0 and "+" or "") .. FmtNum(v) .. " " .. lbl end
        end
        addP("Все статы", mods.allStatsPct)
        addP("Сила", mods.strPct)
        addP("Ловк.", mods.agiPct)
        addP("Вынос.", mods.staPct)
        addP("Инт.", mods.intPct)
        addP("Дух", mods.spiPct)
        addP("АП", mods.apPct)
        addP("СПД", mods.spPct)
        addP("Урон", mods.dmgPct)
        addP("Крит.урон", mods.critDmgPct)
        addP("Крит", mods.critPct)
        addP("Скорость", mods.hastePct)
        addP("Леч.", mods.healPct)
        addP("ХП", mods.hpPct)
        addP("Броня", mods.armorPct)
        addP("Вампиризм", mods.leechPct)
        addP("Бег", mods.runPct)
        addF("Сила", mods.str)
        addF("Ловк.", mods.agi)
        addF("Вынос.", mods.sta)
        addF("Инт.", mods.int)
        addF("Дух", mods.spi)
        addF("АП", mods.ap)
        addF("СПД", mods.sp)
        addF("Крит", mods.crit)
        addF("Скор.", mods.haste)
        addF("АРП", mods.arp)
        addF("Метк.", mods.hit)
        addF("Маст.", mods.exp)
        addF("Броня", mods.armor)
    end
    if type(convs) == "table" then
        for _, cv in ipairs(convs) do
            parts[#parts + 1] = FormatConversionShort(cv)
        end
    end
    return tconcat(parts, ", ")
end

---------------------------------------------------------------------------
-- 3. Live Data Collectors (SlotEnchant, Perks, Guild, Paragon, Gear, Buffs)
---------------------------------------------------------------------------
local function MapSlotEnchantSummaryToBucket(key, label, val, bucket)
    val = tonumber(val) or 0
    if val == 0 then return end
    -- Exact Custom_SlotEnchant SE.SUM_ORDER keys (12.12.2026 client):
    -- S1..S5 primary, S7 AP, S8 SP, S9 HP, S10 Mana, S11 Armor,
    -- H1 AllDmg, H2 CritDmg, H3 DmgTaken (defensive, NEVER outgoing dmgPct!),
    -- H4 Leech, H5 Threat, H6 Block, H7 AttackSpeed, H8 SpellSpeed, RUN RunSpeed
    if key == "S1" then bucket.strPct = bucket.strPct + val; return
    elseif key == "S2" then bucket.agiPct = bucket.agiPct + val; return
    elseif key == "S3" then bucket.staPct = bucket.staPct + val; return
    elseif key == "S4" then bucket.intPct = bucket.intPct + val; return
    elseif key == "S5" then bucket.spiPct = bucket.spiPct + val; return
    elseif key == "S6" then bucket.allStatsPct = bucket.allStatsPct + val; return
    elseif key == "S7" then bucket.apPct = bucket.apPct + val; return
    elseif key == "S8" then bucket.spPct = bucket.spPct + val; return
    elseif key == "S9" then bucket.hpPct = bucket.hpPct + val; return
    elseif key == "S11" then bucket.armorPct = bucket.armorPct + val; return
    elseif key == "H1" then bucket.dmgPct = bucket.dmgPct + val; return
    elseif key == "H2" then bucket.critDmgPct = bucket.critDmgPct + val; return
    elseif key == "H4" then bucket.leechPct = bucket.leechPct + val; return
    elseif key == "H7" or key == "H8" then bucket.hastePct = bucket.hastePct + val; return
    elseif key == "RUN" then bucket.runPct = bucket.runPct + val; return
    elseif key == "S10" or key == "H3" or key == "H5" or key == "H6" then return
    end
    local low = NormLow(tostring(label or ""))
    if low == "сила" then bucket.strPct = bucket.strPct + val
    elseif low == "ловкость" then bucket.agiPct = bucket.agiPct + val
    elseif low == "выносливость" then bucket.staPct = bucket.staPct + val
    elseif low == "интеллект" then bucket.intPct = bucket.intPct + val
    elseif low == "дух" then bucket.spiPct = bucket.spiPct + val
    elseif low:find("сила атаки", 1, true) then bucket.apPct = bucket.apPct + val
    elseif low:find("сила заклинан", 1, true) then bucket.spPct = bucket.spPct + val
    elseif low:find("крит", 1, true) and low:find("урон", 1, true) then bucket.critDmgPct = bucket.critDmgPct + val
    elseif low:find("вампир", 1, true) then bucket.leechPct = bucket.leechPct + val
    elseif low:find("бег", 1, true) then bucket.runPct = bucket.runPct + val
    elseif low:find("крит", 1, true) then bucket.critPct = bucket.critPct + val
    elseif low:find("скорост", 1, true) then bucket.hastePct = bucket.hastePct + val
    elseif low:find("брон", 1, true) then bucket.armorPct = bucket.armorPct + val
    elseif low:find("здоров", 1, true) then bucket.hpPct = bucket.hpPct + val
    elseif low:find("урон", 1, true) and not low:find("получаем", 1, true) and not low:find("taken", 1, true) then bucket.dmgPct = bucket.dmgPct + val
    elseif low:find("лечен", 1, true) or low:find("исцел", 1, true) then bucket.healPct = bucket.healPct + val
    elseif low:find("все харак", 1, true) then bucket.allStatsPct = bucket.allStatsPct + val
    end
end

local function CollectSlotEnchants()
    local res = {
        available = false,
        totals = {},
        orderedTotals = {},
        mods = NewModBucket(),
        slots = {},
        enchantedCount = 0,
        maxedCount = 0,
        upgradableCount = 0,
    }
    local se = rawget(_G, "Custom_SlotEnchant")
    if type(se) ~= "table" then return res end
    res.available = true

    local rawTotals
    if type(se.SummaryTotals) == "function" then
        local ok, t = pcall(se.SummaryTotals, se.MyMap, se.MyLevel)
        if not ok or type(t) ~= "table" then
            ok, t = pcall(se.SummaryTotals)
        end
        if ok and type(t) == "table" then rawTotals = t end
    end
    local sumLabels = (type(se.SUM_LABEL) == "table") and se.SUM_LABEL or {}
    if type(rawTotals) == "table" then
        local seen = {}
        if type(se.SUM_ORDER) == "table" then
            for _, k in ipairs(se.SUM_ORDER) do
                local v = tonumber(rawTotals[k])
                if v and v ~= 0 then
                    seen[k] = true
                    local lbl = tostring(sumLabels[k] or k)
                    res.totals[k] = v
                    res.orderedTotals[#res.orderedTotals + 1] = { key = k, label = lbl, val = v }
                    MapSlotEnchantSummaryToBucket(k, lbl, v, res.mods)
                end
            end
        end
        for k, v in pairs(rawTotals) do
            local nv = tonumber(v)
            if not seen[k] and nv and nv ~= 0 then
                local lbl = tostring(sumLabels[k] or k)
                res.totals[k] = nv
                res.orderedTotals[#res.orderedTotals + 1] = { key = k, label = lbl, val = nv }
                MapSlotEnchantSummaryToBucket(k, lbl, nv, res.mods)
            end
        end
    end

    local myMap = (type(se.MyMap) == "table") and se.MyMap or {}
    local myLvl = (type(se.MyLevel) == "table") and se.MyLevel or {}
    local infoTbl = (type(se.Info) == "table") and se.Info or {}
    local slotNames = (type(se.SLOT_NAME) == "table") and se.SLOT_NAME or {}
    for _, sl0 in ipairs(SLOT_ENCH_ORDER) do
        local enchId = tonumber(myMap[sl0])
        local lvl = tonumber(myLvl[sl0]) or 0
        local inf = enchId and infoTbl[enchId] or nil
        local effStr = ""
        if inf then
            if type(se.EffectsLine) == "function" then
                local okE, sE = pcall(se.EffectsLine, inf, lvl > 0 and lvl or 1)
                if okE and type(sE) == "string" then effStr = sE end
            end
            if effStr == "" and type(inf.desc) == "string" then
                effStr = inf.desc
            end
        end
        if enchId and enchId > 0 then
            res.enchantedCount = res.enchantedCount + 1
            if lvl >= 5 then
                res.maxedCount = res.maxedCount + 1
            else
                res.upgradableCount = res.upgradableCount + 1
            end
        end
        local invId = sl0 + 1
        local eqLink = (type(GetInventoryItemLink) == "function") and GetInventoryItemLink("player", invId) or nil
        local eqName = eqLink and (eqLink:match("%[(.-)%]") or eqLink) or nil
        res.slots[#res.slots + 1] = {
            slot0 = sl0,
            invId = invId,
            slotName = tostring(slotNames[sl0] or SLOT_FALLBACK_RU[sl0] or ("Слот #" .. sl0)),
            enchId = enchId,
            enchName = (inf and inf.name) or (enchId and ("Чара #" .. enchId)) or nil,
            enchIcon = inf and inf.icon or nil,
            level = lvl,
            effText = effStr,
            eqLink = eqLink,
            eqName = eqName,
        }
    end
    return res
end

local PARAGON_FALLBACK_DEF = {
    [1]  = { name = "Сила",             kind = "unit", flatKey = "str", per = 1000, lim = 0 },
    [2]  = { name = "Ловкость",         kind = "unit", flatKey = "agi", per = 1000, lim = 0 },
    [3]  = { name = "Выносливость",     kind = "unit", flatKey = "sta", per = 1000, lim = 5000 },
    [4]  = { name = "Интеллект",        kind = "unit", flatKey = "int", per = 1000, lim = 0 },
    [5]  = { name = "Сила заклинаний",  kind = "unit", flatKey = "sp",  per = 1000, lim = 0 },
    [18] = { name = "Дух",              kind = "unit", flatKey = "spi", per = 1000, lim = 0 },
    [21] = { name = "Критический урон", kind = "crit", per = 20,  lim = 150 },
    [19] = { name = "Опыт Paragon",     kind = "xp",   per = 50,  lim = 50 },
    [20] = { name = "Добыча золота",    kind = "gold", per = 100, lim = 50 },
    [22] = { name = "Тайная магия",     kind = "res",  per = 500, lim = 50 },
    [23] = { name = "Огонь",            kind = "res",  per = 500, lim = 50 },
    [24] = { name = "Природа",          kind = "res",  per = 500, lim = 50 },
    [25] = { name = "Лёд",              kind = "res",  per = 500, lim = 50 },
    [26] = { name = "Тьма",             kind = "res",  per = 500, lim = 50 },
}
local PARAGON_SCAN_IDS = { 1, 2, 3, 4, 18, 5, 21, 19, 20, 22, 23, 24, 25, 26 }

local function ResolveParagonStatName(idx)
    local pst = rawget(_G, "ParagonStats")
    if type(pst) == "table" and type(pst.DEF) == "table" and type(pst.DEF[idx]) == "table" and pst.DEF[idx].name then
        return pst.DEF[idx].name
    end
    local tables = {
        pst,
        rawget(_G, "StrengthenStats"),
        rawget(_G, "StrengthenStats2"),
        rawget(_G, "StrengthenStats3"),
        rawget(_G, "StrengthenStats4"),
    }
    for _, tbl in ipairs(tables) do
        if type(tbl) == "table" then
            local rec = tbl[idx] or tbl["stat" .. idx]
            if type(rec) == "string" and rec ~= "" then return rec end
            if type(rec) == "table" then
                local nm = rec.name or rec.title or rec.label or rec.ru or rec[1]
                if type(nm) == "string" and nm ~= "" then return nm end
            end
        end
    end
    local fb = PARAGON_FALLBACK_DEF[idx]
    if fb and fb.name then return fb.name end
    return "Параметр #" .. tostring(idx)
end

local function CollectParagonData()
    local sd = AP.paragonMods or rawget(_G, "serverData")
    local pst = rawget(_G, "ParagonStats")
    local sdHasData = (type(sd) == "table") and (
        (tonumber(sd.level) or 0) > 0
        or (tonumber(sd.availablePoints) or 0) > 0
        or (tonumber(sd.dlvl) or 0) > 0
        or sd.lvlBonus ~= nil
        or sd.resBonus ~= nil
    )
    local res = {
        available = sdHasData,
        level = 0,
        lvlBonusPct = 0,
        lvlPctStep = 2.5,
        lvlStep = 100,
        lvlNext = 100,
        lvlBonusMaxPct = 25.0,
        resBonusPct = 0,
        resSchools = 0,
        xpBonusPct = 0,
        goldBonusSilver = 0,
        dlvl = 0,
        dlvlBonus = 0,
        spentPoints = 0,
        availablePoints = 0,
        allocs = {},
        flat = { str = 0, agi = 0, sta = 0, int = 0, spi = 0, sp = 0 },
        resists = {},
        mods = NewModBucket(),
    }
    if not sdHasData then
        local pi = (type(AP.GetParagonInfo) == "function") and AP:GetParagonInfo() or nil
        if pi and pi.loaded and (tonumber(pi.level) or 0) > 0 then
            res.available = true
            res.level = tonumber(pi.level) or 0
            res.lvlBonusPct = math_min(25.0, math_floor(res.level / 100) * 2.5)
            res.lvlNext = (math_floor(res.level / 100) + 1) * 100
            res.mods.allStatsPct = res.lvlBonusPct
            res.mods.spPct = res.lvlBonusPct
            res.mods.healPct = res.lvlBonusPct
            return res
        end
        if type(sd) ~= "table" then
            return res
        end
    end
    local progress = AP:GetParagonInfo()
    res.level = progress.isParagonHT and progress.level or tonumber(sd.level) or 0
    res.lvlStep = math_max(1, tonumber(sd.lvlStep) or 100)
    res.lvlNext = tonumber(sd.lvlNext) or (math_floor(res.level / res.lvlStep) + 1) * res.lvlStep
    res.lvlPctStep = (tonumber(sd.lvlPct) or 250) / 100
    res.lvlBonusMaxPct = (tonumber(sd.lvlBonusMax) or 2500) / 100
    if res.level ~= tonumber(sd.level) then
        res.lvlBonusPct = math_min(res.lvlBonusMaxPct, math_floor(res.level / res.lvlStep) * res.lvlPctStep)
        res.lvlNext = (math_floor(res.level / res.lvlStep) + 1) * res.lvlStep
    elseif sd.lvlBonus ~= nil then
        res.lvlBonusPct = (tonumber(sd.lvlBonus) or 0) / 100
    elseif type(pst) == "table" and type(pst.LevelBonus) == "function" then
        local okB, lb = pcall(pst.LevelBonus)
        if okB and type(lb) == "table" then
            res.lvlBonusPct = (tonumber(lb.pct) or 0) / 100
            if (tonumber(lb.next) or 0) > 0 then res.lvlNext = tonumber(lb.next) end
        end
    else
        res.lvlBonusPct = math_min(res.lvlBonusMaxPct, math_floor(res.level / res.lvlStep) * res.lvlPctStep)
    end
    res.resBonusPct = (tonumber(sd.resBonus) or 0) / 100
    res.resSchools = tonumber(sd.resSchools) or 0
    if sd.resBonus == nil and type(pst) == "table" and type(pst.ResBonus) == "function" then
        local okR, rb = pcall(pst.ResBonus)
        if okR and type(rb) == "table" then
            res.resBonusPct = (tonumber(rb.curPct) or 0) / 100
            res.resSchools = tonumber(rb.cur) or 0
        end
    end
    res.dlvl = tonumber(sd.dlvl) or 0
    res.dlvlBonus = tonumber(sd.dlvlBonus) or 0
    res.availablePoints = tonumber(sd.availablePoints) or 0
    -- Red.8 level bonus applies to 5 primary stats (final values), Spell Power, and Healing Power
    res.mods.allStatsPct = res.lvlBonusPct
    res.mods.spPct = res.lvlBonusPct
    res.mods.healPct = res.lvlBonusPct

    local seenIds = {}
    local function processStat(i)
        if seenIds[i] then return end
        seenIds[i] = true
        local pts, val, def = AP.Rules.ParagonStat(sd, i, AP.paragonDefinitions, i == 19 and AP.Rules.defaultXPPerk or nil)
        if pts == nil and not AP.paragonDefinitions and type(pst) == "table" and type(pst.Spent) == "function" then
            local ok, spent = pcall(pst.Spent, i)
            if ok then pts = tonumber(spent) end
            val = nil
        end
        if not pts or pts <= 0 then return end
        res.spentPoints = res.spentPoints + pts
        res.available = true
        local fb = PARAGON_FALLBACK_DEF[i]
        local lim = def and def.cap or (fb and fb.lim) or 0
        if not val then
            local per100 = (fb and fb.per) or 0
            if type(pst) == "table" and type(pst.Per) == "function" then
                local ok, per = pcall(pst.Per, i)
                if ok and tonumber(per) then per100 = tonumber(per) end
            end
            if type(pst) == "table" and type(pst.Limit) == "function" then
                local ok, limit = pcall(pst.Limit, i)
                if ok and tonumber(limit) then lim = tonumber(limit) end
            end
            val = pts * per100 / 100
        end
        local kind = (fb and fb.kind) or "other"
        local valStr = ""
        if kind == "unit" and fb and fb.flatKey then
            local fVal = math_floor(val)
            res.flat[fb.flatKey] = (res.flat[fb.flatKey] or 0) + fVal
            valStr = "+" .. FmtNum(fVal)
        elseif kind == "crit" then
            res.mods.critDmgPct = (res.mods.critDmgPct or 0) + val
            valStr = FmtPct(val, true) .. " крит.урон"
        elseif kind == "xp" then
            res.xpBonusPct = (res.xpBonusPct or 0) + val
            valStr = FmtPct(val, true) .. " опыт"
        elseif kind == "gold" then
            res.goldBonusSilver = (res.goldBonusSilver or 0) + val
            valStr = string.format("+%.0f сер.", val)
        elseif kind == "res" then
            local rVal = math_floor(val)
            res.resists[i] = rVal
            valStr = "+" .. FmtNum(rVal) .. " сопр."
        else
            valStr = tostring(pts) .. " очк."
        end
        res.allocs[#res.allocs + 1] = {
            idx = i,
            name = ResolveParagonStatName(i),
            kind = kind,
            pts = pts,
            limit = lim,
            val = val,
            valStr = valStr,
        }
    end
    for _, id in ipairs(PARAGON_SCAN_IDS) do processStat(id) end
    for i = 1, 26 do processStat(i) end

    -- Fallback resistance school bonus if server didn't send resBonus directly
    if sd.resBonus == nil and sd.resSchools == nil and res.resBonusPct <= 0 and res.resSchools <= 0 then
        local maxedRes = 0
        for _, rid in ipairs({ 22, 23, 24, 25, 26 }) do
            local pts = AP.Rules.ParagonStat(sd, rid, AP.paragonDefinitions)
            if (pts or 0) >= (tonumber(sd.resThr) or 50) then maxedRes = maxedRes + 1 end
        end
        if maxedRes > 0 then
            res.resSchools = maxedRes
            res.resBonusPct = maxedRes * (tonumber(sd.resPer) or 200) / 100
        end
    end
    return res
end

local function CollectGuildBonuses()
    local gLvl = (type(GetGuildXP) == "function" and tonumber((GetGuildXP())))
        or (type(GetGuildLevel) == "function" and tonumber((GetGuildLevel())))
        or 0
    local res = {
        inGuild = (type(IsInGuild) == "function" and IsInGuild()) and true or false,
        guildLevel = gLvl,
        perks = {},
        mods = NewModBucket(),
    }
    if not res.inGuild then return res end
    local nPerks = (type(GetGuildNumPerks) == "function") and (tonumber((GetGuildNumPerks())) or 0) or 0
    if nPerks <= 0 or type(GetGuildPerks) ~= "function" then return res end

    -- Keep highest unlocked rank per guild perk family (e.g. "Кровь и отвага Уровень 1..5", "Скорость бега I..III")
    local bestByFamily = {}
    local familyOrder = {}
    for i = 1, nPerks do
        local sid, reqLvl = GetGuildPerks(i)
        sid = tonumber(sid)
        reqLvl = tonumber(reqLvl) or 0
        if sid and (res.guildLevel == 0 or res.guildLevel >= reqLvl) then
            local desc, sName = ReadSpellTooltipText(sid)
            sName = sName or ("Перк #" .. sid)
            local low = NormLow(sName)
            -- Skip non-combat utility perks (mount speed, reputation, gold, mass res, attune, exp)
            local isUtility = low:find("верхом", 1, true) or low:find("репутац", 1, true)
                or low:find("золот", 1, true) or low:find("воскреш", 1, true)
                or low:find("поглощен", 1, true) or low:find("опытност", 1, true)
                or low:find("исследоват", 1, true)
            if not isUtility then
                local fam = low:gsub("гильдейский бонус", ""):gsub("уровень%s*%d+", ""):gsub("%s+[ivx]+$", ""):gsub("^%s+", ""):gsub("%s+$", "")
                if fam == "" then fam = tostring(sid) end
                local cur = bestByFamily[fam]
                if not cur or reqLvl >= cur.reqLvl then
                    local mods, hasMod = ParseRussianEffectModifiers(desc)
                    if not cur then familyOrder[#familyOrder + 1] = fam end
                    bestByFamily[fam] = {
                        spellId = sid,
                        reqLvl = reqLvl,
                        name = sName:gsub("^Гильдейский бонус:%s*", ""),
                        desc = desc,
                        mods = mods,
                        hasMod = hasMod,
                    }
                end
            end
        end
    end
    for _, fam in ipairs(familyOrder) do
        local p = bestByFamily[fam]
        if p then
            res.perks[#res.perks + 1] = p
            AddModBucket(res.mods, p.mods)
        end
    end
    return res
end

local function BuildPearkSpellIndex()
    local idx = {}
    local ps = rawget(_G, "PearkSpells")
    if type(ps) ~= "table" then return idx end
    for _, rec in pairs(ps) do
        if type(rec) == "table" then
            local sid = tonumber(rec.setID)
            local rk = tonumber(rec.rank)
            local sp = tonumber(rec.spellID)
            if sid and rk and sp then
                idx[sid] = idx[sid] or {}
                idx[sid][rk] = sp
            end
        end
    end
    return idx
end

local function CollectPerksAndSetForge()
    local res = {
        available = false,
        activeCount = 0,
        perks = {},
        subBonuses = {},
        passiveMods = NewModBucket(),
        procMods = NewModBucket(),
        setForge = nil,
    }
    local pp = rawget(_G, "PearkProgress")
    if type(pp) == "table" then
        res.available = true
        local spellIdx = BuildPearkSpellIndex()
        local activeIds = {}
        for setID, info in pairs(pp) do
            if type(info) == "table" and info.active then
                local sid = tonumber(setID)
                if sid then activeIds[#activeIds + 1] = sid end
            end
        end
        tsort(activeIds)
        res.activeCount = #activeIds

        for _, setID in ipairs(activeIds) do
            local info = pp[setID]
            local rk = tonumber(info.currentRank) or 1
            local maxRk = tonumber(info.maxRank) or 10
            local spId = spellIdx[setID] and spellIdx[setID][rk]
            if not spId and spellIdx[setID] then
                -- Fallback to highest available rank <= rk
                local bestR = -1
                for rKey, sVal in pairs(spellIdx[setID]) do
                    if rKey <= rk and rKey > bestR then bestR, spId = rKey, sVal end
                end
            end
            local desc, sName = "", nil
            if spId then
                desc, sName = ReadSpellTooltipText(spId)
            end
            local isProc = IsProcDescription(desc)
            local mods, hasMod = ParseRussianEffectModifiers(desc)
            if isProc then
                AddModBucket(res.procMods, mods)
            else
                AddModBucket(res.passiveMods, mods)
            end
            res.perks[#res.perks + 1] = {
                setID = setID,
                rank = rk,
                maxRank = maxRk,
                spellId = spId,
                name = sName or ("Перк #" .. setID),
                desc = desc,
                isProc = isProc,
                mods = mods,
                hasMod = hasMod,
            }
        end
    end

    local sbTbl = rawget(_G, "PearkSubcategoryBonuses")
    local scCnt = rawget(_G, "PearkSubcategoryActiveCounts")
    if type(sbTbl) == "table" and type(scCnt) == "table" then
        local seenSubSp = {}
        local function HandleSubEntry(entry, fallbackSubId)
            if type(entry) ~= "table" then return end
            local subId = entry.subcategoryID or fallbackSubId
            local have = (subId ~= nil) and (tonumber(scCnt[subId]) or tonumber(scCnt[tostring(subId)]) or 0) or 0
            local req = tonumber(entry.requiredActiveCount) or 99
            local spId = tonumber(entry.spellID)
            if spId and have >= req and not seenSubSp[spId] then
                seenSubSp[spId] = true
                local desc, sName = ReadSpellTooltipText(spId)
                local isProc = IsProcDescription(desc)
                local mods, hasMod = ParseRussianEffectModifiers(desc)
                if isProc then
                    AddModBucket(res.procMods, mods)
                else
                    AddModBucket(res.passiveMods, mods)
                end
                res.subBonuses[#res.subBonuses + 1] = {
                    subId = subId,
                    req = req,
                    have = have,
                    spellId = spId,
                    name = sName or ("Сет подкат. #" .. tostring(subId)),
                    desc = desc,
                    isProc = isProc,
                    mods = mods,
                    hasMod = hasMod,
                }
            end
        end
        for k, v in pairs(sbTbl) do
            if type(v) == "table" then
                if v.spellID then
                    HandleSubEntry(v, v.subcategoryID or k)
                else
                    for _, entry in ipairs(v) do
                        HandleSubEntry(entry, k)
                    end
                end
            end
        end
    end

    local sf = rawget(_G, "PRIME_SetForge")
    if type(sf) == "table" and type(sf.branches) == "table" and sf.activeTree ~= nil then
        local b = sf.branches[sf.activeTree]
        if type(b) == "table" and ((tonumber(b.v2) or 0) > 0 or (tonumber(b.v4) or 0) > 0) then
            res.setForge = {
                tree = sf.activeTree,
                v2 = tonumber(b.v2) or 0,
                v4 = tonumber(b.v4) or 0,
            }
        end
    end
    return res
end

local function ParseSlotSocketsMap(body)
    local dst = {}
    body = tostring(body or "")
    for rec in body:gmatch("[^;]+") do
        local s, i, g = rec:match("^(%-?%d+):(%-?%d+):(%d+)$")
        s, i, g = tonumber(s), tonumber(i), tonumber(g)
        -- custom_slot_sockets::SlotHasSocket allows one socket except shirt and tabard.
        if not s or s < 0 or s == 3 or s > 17 or i ~= 0 or not g or g <= 0 or dst[s] then return false end
        local row = dst[s]
        if not row then
            row = {}
            dst[s] = row
        end
        row[i] = g
    end
    slotSocketsState.map = dst
    slotSocketsState.rawMap = body
    slotSocketsState.loaded = true
    return true
end

local function ParseSlotSocketsMeta(body)
    body = tostring(body or "")
    local r, y, b, m = body:match("^(%d+):(%d+):(%d+):([01])$")
    if r then
        slotSocketsState.meta.r = tonumber(r) or 0
        slotSocketsState.meta.y = tonumber(y) or 0
        slotSocketsState.meta.b = tonumber(b) or 0
        slotSocketsState.meta.met = (tonumber(m) == 1)
        slotSocketsState.meta.has = true
        slotSocketsState.rawMeta = body
        return true
    end
end

local function HandleSlotSocketMsg(prefix, message)
    if prefix == "ASMSG_SSOCK_MAP" then
        local same = slotSocketsState.loaded and message == slotSocketsState.rawMap
        if not same and not ParseSlotSocketsMap(message) then return false end
        if AP._observeSync then AP._observeSync("ACMSG_SSOCK_SYNC", GetTime()) end
        if same then return true end
    elseif prefix == "ASMSG_SSOCK_META" then
        if message == slotSocketsState.rawMeta then return true end
        if not ParseSlotSocketsMeta(message) then return false end
    else
        return false
    end
    scanCache.slotSocketSig = nil
    scanCache.gearSig = nil
    if calcFrame and calcFrame:IsShown() and type(STATS.Refresh) == "function" then
        if AfterOnce then
            AfterOnce(0.12, STATS.Refresh, "ap_stats_calc_ref")
        else
            STATS.Refresh()
        end
    end
    return true
end
STATS.OnSlotSocketMsg = HandleSlotSocketMsg

local function RequestSlotSocketsSync(force)
    if not force and slotSocketsState.loaded then return false end
    -- The core starts the shared cooldown only after successful dispatch.
    return AP:QueueServerRequest("ACMSG_SSOCK_SYNC", "")
end
STATS.RequestSlotSocketsSync = RequestSlotSocketsSync

if type(CreateFrame) == "function" then
    local ssEv = CreateFrame("Frame")
    ssEv:RegisterEvent("CHAT_MSG_ADDON")
    ssEv:SetScript("OnEvent", function(_, _, prefix, message, dist, sender)
        if prefix ~= "ASMSG_SSOCK_MAP" and prefix ~= "ASMSG_SSOCK_META" then return end
        if type(AP.IsServerAddonMsg) == "function" and not AP.IsServerAddonMsg(dist, sender) then return end
        HandleSlotSocketMsg(prefix, message)
    end)
end

local function CollectSlotSockets()
    local sig = (slotSocketsState.rawMap or "") .. "|" .. (slotSocketsState.rawMeta or "")
    if slotSocketsState.loaded and scanCache.slotSocketSig == sig and scanCache.slotSockets then
        return scanCache.slotSockets
    end

    local res = {
        loaded = slotSocketsState.loaded and true or false,
        flat = NewModBucket(),
        mods = NewModBucket(),
        gems = {},
        bySlot = {},
        gemCount = 0,
        metaGem = nil,
        metaState = {
            has = slotSocketsState.meta.has and true or false,
            r = slotSocketsState.meta.r or 0,
            y = slotSocketsState.meta.y or 0,
            b = slotSocketsState.meta.b or 0,
            met = slotSocketsState.meta.met and true or false,
        },
    }
    if not slotSocketsState.loaded then
        return res
    end

    local tip = EnsureStatsScanTip()
    local hasUncached = false

    for _, sid in ipairs(SLOT_SOCKETS_ORDER) do
        local row = slotSocketsState.map[sid]
        if type(row) == "table" then
            local idxs = {}
            for idx in pairs(row) do idxs[#idxs + 1] = idx end
            tsort(idxs)
            for _, idx in ipairs(idxs) do
                local gemId = tonumber(row[idx])
                if gemId and gemId > 0 then
                    res.gemCount = res.gemCount + 1
                    local gName, gLink
                    if type(GetItemInfo) == "function" then
                        local okInfo, nm, lk = pcall(GetItemInfo, gemId)
                        if okInfo then gName, gLink = nm, lk end
                    end
                    local link = (type(gLink) == "string" and gLink ~= "") and gLink or ("item:" .. tostring(gemId))
                    local gDescLines = {}
                    local isMeta = (sid == 0)
                    if tip and type(tip.SetHyperlink) == "function" then
                        tip:SetOwner(UIParent, "ANCHOR_NONE")
                        if tip.ClearLines then tip:ClearLines() end
                        local okG = pcall(tip.SetHyperlink, tip, link)
                        if okG then
                            local rawG = ReadTipLines(tip)
                            if #rawG == 0 then hasUncached = true end
                            if (not gName or gName == "") and rawG[1] and rawG[1] ~= "" then
                                gName = rawG[1]
                            end
                            for gi = 2, #rawG do
                                local gl = rawG[gi]
                                local glLow = NormLow(gl)
                                if glLow:find("особого самоцвета", 1, true) or glLow:find("особое гнездо", 1, true) then
                                    isMeta = true
                                elseif not glLow:find("^требуется", 1, false) and not glLow:find("^цена продажи", 1, false)
                                       and not glLow:find("^уровень предмета", 1, false) and not glLow:find("^становится", 1, false)
                                       and not glLow:find("гнездо", 1, true) then
                                    gDescLines[#gDescLines + 1] = gl
                                end
                            end
                        else
                            hasUncached = true
                        end
                        if tip.Hide then tip:Hide() end
                    end

                    local gDesc = tconcat(gDescLines, ". ")
                    local gm, hasGm = ParseRussianEffectModifiers(gDesc)
                    local gf, hasGf = ParseRussianFlatStats(gDesc)
                    local gLow = NormLow(gDesc)
                    local hasMetaRunNote = isMeta and (gLow:find("небольшое увеличение скорости бега", 1, true) or gLow:find("небольшое повышение скорости бега", 1, true)) and true or false
                    local active = (not isMeta) or (not slotSocketsState.meta.has) or (slotSocketsState.meta.met == true)
                    if active then
                        if hasGf then AddModBucket(res.flat, gf) end
                        if hasGm then AddModBucket(res.mods, gm) end
                    end
                    local combG = NewModBucket()
                    AddModBucket(combG, gm)
                    AddModBucket(combG, gf)
                    local slotLabel = SLOT_FALLBACK_RU[sid] or ("Слот #" .. tostring(sid))
                    local gemRec = {
                        slot0 = sid,
                        idx = idx,
                        gemId = gemId,
                        name = gName or ("Самоцвет #" .. tostring(gemId)),
                        slotName = slotLabel,
                        isMeta = isMeta,
                        active = active,
                        metaRunNotApplied = hasMetaRunNote,
                        desc = gDesc,
                        mods = combG,
                    }
                    res.gems[#res.gems + 1] = gemRec
                    local slotBucket = res.bySlot[sid]
                    if not slotBucket then
                        slotBucket = {}
                        res.bySlot[sid] = slotBucket
                    end
                    slotBucket[#slotBucket + 1] = gemRec
                    if isMeta then res.metaGem = gemRec end
                end
            end
        end
    end

    if not hasUncached then
        scanCache.slotSocketSig, scanCache.slotSockets = sig, res
    end
    return res
end

local function CollectEquippedGearStats()
    local sigParts = {}
    if type(GetInventoryItemLink) == "function" then
        for sl = 1, 18 do
            sigParts[sl] = GetInventoryItemLink("player", sl) or ""
        end
    end
    sigParts[19] = slotSocketsState.rawMeta or ""
    local sig = tconcat(sigParts, "|")
    if scanCache.gearSig == sig and scanCache.gear then
        return scanCache.gear
    end

    local res = {
        flat = NewModBucket(),
        gemFlat = NewModBucket(),
        gemMods = NewModBucket(),
        setFlat = NewModBucket(),
        setPassiveMods = NewModBucket(),
        setProcMods = NewModBucket(),
        setProcFlat = NewModBucket(),
        procMods = NewModBucket(),
        procFlat = NewModBucket(),
        count = 0,
        gems = {},
        gemCount = 0,
        metaGem = nil,
        socketBonuses = {},
        sets = {},
        setConvs = {},
        procs = {},
    }
    if type(GetInventoryItemLink) ~= "function" then
        scanCache.gearSig, scanCache.gear = sig, res
        return res
    end

    local tip = EnsureStatsScanTip()
    local seenSetBonus = {}

    for sl = 1, 18 do
        local lk = sigParts[sl]
        if lk ~= "" then
            res.count = res.count + 1
            local st = (type(AP.GetItemStats) == "function") and (AP:GetItemStats(lk, lk)) or nil
            if type(st) == "table" then
                res.flat.str = res.flat.str + (tonumber(st[4]) or 0)
                res.flat.agi = res.flat.agi + (tonumber(st[3]) or 0)
                res.flat.sta = res.flat.sta + (tonumber(st[7]) or 0)
                res.flat.int = res.flat.int + (tonumber(st[5]) or 0)
                res.flat.spi = res.flat.spi + (tonumber(st[6]) or 0)
                res.flat.ap = res.flat.ap + (tonumber(st[38]) or 0)
                res.flat.sp = res.flat.sp + (tonumber(st[45]) or 0)
                res.flat.crit = res.flat.crit + (tonumber(st[32]) or 0)
                res.flat.haste = res.flat.haste + (tonumber(st[36]) or 0)
                res.flat.hit = res.flat.hit + (tonumber(st[31]) or 0)
                res.flat.exp = res.flat.exp + (tonumber(st[37]) or 0)
                res.flat.arp = res.flat.arp + (tonumber(st[44]) or 0)
                res.flat.armor = res.flat.armor + (tonumber(st[0]) or 0)
                res.flat.def = res.flat.def + (tonumber(st[12]) or 0)
                res.flat.dodge = res.flat.dodge + (tonumber(st[13]) or 0)
                res.flat.parry = res.flat.parry + (tonumber(st[14]) or 0)
                res.flat.block = res.flat.block + (tonumber(st[15]) or 0)
                res.flat.resil = res.flat.resil + (tonumber(st[35]) or 0)
                res.flat.mp5 = res.flat.mp5 + (tonumber(st[43]) or 0)
            end

            -- 1. Scan live equipped item tooltip (meta active check, socket bonuses, active set bonuses, trinket/weapon procs)
            local itemLines = {}
            local metaInactiveOnSlot = false
            local itemName = lk:match("%[(.-)%]") or ("Слот #" .. sl)
            if tip and type(tip.SetInventoryItem) == "function" then
                tip:SetOwner(UIParent, "ANCHOR_NONE")
                if tip.ClearLines then tip:ClearLines() end
                local okI = pcall(tip.SetInventoryItem, tip, "player", sl)
                if okI then
                    itemLines = ReadTipLinesColored(tip)
                end
                if tip.Hide then tip:Hide() end
            end

            local curSetName, curSetHave, curSetMax = nil, 0, 0
            for _, lnRec in ipairs(itemLines) do
                local txt = lnRec.text or ""
                local low = NormLow(txt)
                local isGr = IsLineGreen(lnRec.r, lnRec.g, lnRec.b, lnRec.hasColor)
                local isGy = IsLineGrey(lnRec.r, lnRec.g, lnRec.b, lnRec.hasColor)

                -- Meta-gem unmet requirement line is grey in equipped head tooltip
                -- On WoW Prime, server ASMSG_SSOCK_META carries combined R/Y/B counts (gear + slot sockets)
                if (low:find("требуется хотя бы", 1, true) or low:find("требуется не менее", 1, true)) and low:find("камн", 1, true) then
                    if slotSocketsState.meta.has then
                        local have
                        if low:find("син", 1, true) then have = slotSocketsState.meta.b
                        elseif low:find("крас", 1, true) then have = slotSocketsState.meta.r
                        elseif low:find("жел", 1, true) or low:find("жёл", 1, true) then have = slotSocketsState.meta.y
                        end
                        local req = have and tonumber(low:match("(%d+)"))
                        if have and req then
                            if have < req then metaInactiveOnSlot = true end
                        elseif isGy then
                            metaInactiveOnSlot = true
                        end
                    elseif isGy then
                        metaInactiveOnSlot = true
                    end
                end

                -- Socket color bonus ("При соответствии цвета: +8 к силе")
                if low:find("при соответствии цвета", 1, true) then
                    local bonusActive = (isGr == true) or (isGr == nil and not isGy)
                    if bonusActive then
                        local bBody = txt:gsub("^.-:%s*", "")
                        local bf, hasBf = ParseRussianFlatStats(bBody)
                        if hasBf then
                            AddModBucket(res.gemFlat, bf)
                            res.socketBonuses[#res.socketBonuses + 1] = { itemName = itemName, text = bBody, flat = bf }
                        end
                    end
                end

                -- Equipped Set header ("Мудрость Белого целителя (2/2)")
                local sNm, sHv, sMx = txt:match("^(.-)%s*%((%d+)%s*/%s*(%d+)%)%s*$")
                if sNm and sHv and sMx and not low:find("^комплект", 1, false) and not low:find("прочность", 1, true) then
                    curSetName = sNm:gsub("^%s+", ""):gsub("%s+$", "")
                    curSetHave = tonumber(sHv) or 0
                    curSetMax = tonumber(sMx) or 0
                end

                -- Equipped Set bonus line ("Комплект (2 предмета): Увеличивает силу заклинаний на 10% от интеллекта.")
                local reqN, sBody = low:match("^комплект%s*%((%d+)[^%)]*%)%s*:%s*(.+)$")
                if reqN and sBody then
                    local reqNum = tonumber(reqN) or 99
                    local setActive = (isGr == true) or (isGr == nil and not isGy and curSetHave >= reqNum)
                    if setActive then
                        local origBody = txt:gsub("^.-:%s*", "")
                        local setLbl = (curSetName and curSetName ~= "") and curSetName or itemName
                        local dedupKey = NormLow(setLbl .. "|" .. reqN .. "|" .. origBody)
                        if not seenSetBonus[dedupKey] then
                            seenSetBonus[dedupKey] = true
                            local sm, hasSm, scv = ParseRussianEffectModifiers(origBody)
                            local sf, hasSf = ParseRussianFlatStats(origBody)
                            local isPr = IsProcDescription(origBody)
                            if isPr then
                                AddModBucket(res.setProcMods, sm)
                                AddModBucket(res.setProcFlat, sf)
                            else
                                AddModBucket(res.setPassiveMods, sm)
                                AddModBucket(res.setFlat, sf)
                                for _, cv in ipairs(scv) do
                                    res.setConvs[#res.setConvs + 1] = {
                                        source = setLbl .. " (" .. reqN .. "Т)",
                                        src = cv.src, dst = cv.dst, pct = cv.pct,
                                    }
                                end
                            end
                            local combM = NewModBucket()
                            AddModBucket(combM, sm)
                            AddModBucket(combM, sf)
                            res.sets[#res.sets + 1] = {
                                name = setLbl,
                                req = reqNum,
                                have = curSetHave > 0 and curSetHave or reqNum,
                                max = curSetMax > 0 and curSetMax or reqNum,
                                desc = origBody,
                                isProc = isPr,
                                mods = combM,
                                convs = scv,
                                hasEffect = hasSm or hasSf or (#scv > 0),
                            }
                        end
                    end
                end

                -- Trinket / Ring / Weapon Procs & On-Use buffs
                local isUse = low:find("^использование%s*:") ~= nil
                local isEquipProc = (low:find("^если на персонаже%s*:") or low:find("^надето%s*:") or low:find("^попадание%s*:")) and IsProcDescription(txt)
                if (isUse or isEquipProc) and not low:find("обучает", 1, true) and not low:find("телепорт", 1, true) and not low:find("призыв", 1, true) then
                    local pBody = txt:gsub("^.-:%s*", "")
                    local pm, hasPm = ParseRussianEffectModifiers(pBody)
                    local pf, hasPf = ParseRussianFlatStats(pBody)
                    if hasPm or hasPf then
                        AddModBucket(res.procMods, pm)
                        AddModBucket(res.procFlat, pf)
                        local comb = NewModBucket()
                        AddModBucket(comb, pm)
                        AddModBucket(comb, pf)
                        res.procs[#res.procs + 1] = {
                            itemName = itemName,
                            kind = isUse and "use" or "proc",
                            desc = pBody,
                            mods = comb,
                        }
                    end
                end
            end

            -- 2. Scan socketed gems (including Meta-Gems like "Стремительный алмаз небесного сияния")
            if type(GetItemGem) == "function" then
                for g = 1, 4 do
                    local gName, gLink = GetItemGem(lk, g)
                    if gLink and gLink ~= "" then
                        res.gemCount = res.gemCount + 1
                        local gDescLines = {}
                        local isMeta = false
                        if tip and type(tip.SetHyperlink) == "function" then
                            tip:SetOwner(UIParent, "ANCHOR_NONE")
                            if tip.ClearLines then tip:ClearLines() end
                            local okG = pcall(tip.SetHyperlink, tip, gLink)
                            if okG then
                                local rawG = ReadTipLines(tip)
                                for gi = 2, #rawG do
                                    local gl = rawG[gi]
                                    local glLow = NormLow(gl)
                                    if glLow:find("особого самоцвета", 1, true) or glLow:find("особое гнездо", 1, true) then
                                        isMeta = true
                                    elseif not glLow:find("^требуется", 1, false) and not glLow:find("^цена продажи", 1, false)
                                           and not glLow:find("^уровень предмета", 1, false) and not glLow:find("^становится", 1, false)
                                           and not glLow:find("гнездо", 1, true) then
                                        gDescLines[#gDescLines + 1] = gl
                                    end
                                end
                            end
                            if tip.Hide then tip:Hide() end
                        end
                        local gDesc = tconcat(gDescLines, ". ")
                        local gm, hasGm = ParseRussianEffectModifiers(gDesc)
                        local gf, hasGf = ParseRussianFlatStats(gDesc)
                        local gLow = NormLow(gDesc)
                        local hasMetaRunNote = isMeta and (gLow:find("небольшое увеличение скорости бега", 1, true) or gLow:find("небольшое повышение скорости бега", 1, true)) and true or false
                        local active = (not isMeta) or (not metaInactiveOnSlot)
                        if active then
                            if hasGf then AddModBucket(res.gemFlat, gf) end
                            if hasGm then AddModBucket(res.gemMods, gm) end
                        end
                        local combG = NewModBucket()
                        AddModBucket(combG, gm)
                        AddModBucket(combG, gf)
                        local gemRec = {
                            name = gName or (gLink:match("%[(.-)%]") or "Самоцвет"),
                            itemName = itemName,
                            isMeta = isMeta,
                            active = active,
                            metaRunNotApplied = hasMetaRunNote,
                            desc = gDesc,
                            mods = combG,
                        }
                        res.gems[#res.gems + 1] = gemRec
                        if isMeta then res.metaGem = gemRec end
                    end
                end
            end
        end
    end

    scanCache.gearSig, scanCache.gear = sig, res
    return res
end

local function CollectTalents()
    local res = {
        available = false,
        spentCount = 0,
        list = {},
        passiveMods = NewModBucket(),
        procMods = NewModBucket(),
        procFlat = NewModBucket(),
        convs = {},
    }
    if type(GetNumTalentTabs) ~= "function" or type(GetNumTalents) ~= "function" or type(GetTalentInfo) ~= "function" then
        return res
    end
    local nTabs = tonumber((GetNumTalentTabs())) or 0
    if nTabs <= 0 then return res end
    res.available = true

    local grp = (type(GetActiveTalentGroup) == "function" and (tonumber((GetActiveTalentGroup())) or 1)) or 1
    local sigParts = { tostring(grp) }
    local spent = {}
    for tab = 1, nTabs do
        local nTal = tonumber((GetNumTalents(tab))) or 0
        for idx = 1, nTal do
            local tName, _, _, _, curRank, maxRank = GetTalentInfo(tab, idx)
            local rk = tonumber(curRank) or 0
            if rk > 0 then
                sigParts[#sigParts + 1] = tab .. ":" .. idx .. "=" .. rk
                spent[#spent + 1] = {
                    tab = tab, idx = idx,
                    name = tName or ("Талант " .. tab .. "." .. idx),
                    rank = rk, maxRank = tonumber(maxRank) or rk,
                }
            end
        end
    end
    local sig = tconcat(sigParts, ";")
    if scanCache.talentSig == sig and scanCache.talents then
        return scanCache.talents
    end

    res.spentCount = #spent
    local tip = EnsureStatsScanTip()
    for _, tRec in ipairs(spent) do
        local desc = ""
        if tip and type(tip.SetTalent) == "function" then
            tip:SetOwner(UIParent, "ANCHOR_NONE")
            if tip.ClearLines then tip:ClearLines() end
            local okT = pcall(tip.SetTalent, tip, tRec.tab, tRec.idx)
            if okT then
                local lines = ReadTipLines(tip)
                local body = {}
                for li = 2, #lines do
                    local ln = lines[li]
                    local low = NormLow(ln)
                    -- Stop strictly before "Следующий ранг:" so we NEVER double-count next rank!
                    if low:find("следующий ранг", 1, true) or low:find("next rank", 1, true)
                       or low:find("щелкните", 1, true) or low:find("нажмите", 1, true) then
                        break
                    end
                    if not low:find("^ранг%s+%d", 1, false) and not low:find("^требуется", 1, false)
                       and not low:find("^мгновенн", 1, false) and not low:find("^пассивн", 1, false)
                       and not low:find("^время восст", 1, false) and not low:find("^дальность", 1, false)
                       and not low:find("^%d+%s+ед%.?%s+ман", 1, false) and not low:find("^%d+%%%s+от базовой ман", 1, false) then
                        body[#body + 1] = ln
                    end
                end
                desc = tconcat(body, " ")
            end
            if tip.Hide then tip:Hide() end
        end

        if desc ~= "" then
            local tm, hasTm, tcv = ParseRussianEffectModifiers(desc, { skipSingleSpell = true })
            local tf, hasTf = ParseRussianFlatStats(desc)
            local isPr = IsProcDescription(desc)
            if hasTm or hasTf or (#tcv > 0) then
                if isPr then
                    AddModBucket(res.procMods, tm)
                    AddModBucket(res.procFlat, tf)
                else
                    AddModBucket(res.passiveMods, tm)
                    for _, cv in ipairs(tcv) do
                        res.convs[#res.convs + 1] = {
                            source = tRec.name,
                            src = cv.src, dst = cv.dst, pct = cv.pct,
                        }
                    end
                end
                local combT = NewModBucket()
                AddModBucket(combT, tm)
                if isPr then AddModBucket(combT, tf) end
                res.list[#res.list + 1] = {
                    name = tRec.name,
                    rank = tRec.rank,
                    maxRank = tRec.maxRank,
                    desc = desc,
                    isProc = isPr,
                    mods = combT,
                    convs = tcv,
                }
            end
        end
    end

    scanCache.talentSig, scanCache.talents = sig, res
    return res
end

local function CollectActiveBuffs()
    local res = {
        list = {},
        mods = NewModBucket(),
        hasKings = false,
        hasMotW = false,
        hasMight = false,
        hasInt = false,
    }
    if type(UnitBuff) ~= "function" then return res end
    for i = 1, 40 do
        local bName, _, _, bCount, _, _, _, _, _, _, bSpellId = UnitBuff("player", i)
        if not bName then break end
        bSpellId = tonumber(bSpellId) or 0
        local low = NormLow(bName)
        if KINGS_SPELLS[bSpellId] or low:find("благословение королей", 1, true) or low:find("барабаны забытых королей", 1, true) then
            res.hasKings = true
        end
        if MOTW_SPELLS[bSpellId] or low:find("знак дикой природы", 1, true) or low:find("дар дикой природы", 1, true) then
            res.hasMotW = true
        end
        if MIGHT_SPELLS[bSpellId] or low:find("благословение могущества", 1, true) or low:find("боевой крик", 1, true) then
            res.hasMight = true
        end
        if INT_SPELLS[bSpellId] or low:find("чародейский интеллект", 1, true) or low:find("чародейская гениальность", 1, true) then
            res.hasInt = true
        end
        local desc = ReadBuffTooltipText(i)
        local mods, hasMod = ParseRussianEffectModifiers(desc)
        if hasMod or KINGS_SPELLS[bSpellId] or MOTW_SPELLS[bSpellId] or MIGHT_SPELLS[bSpellId] or INT_SPELLS[bSpellId] then
            AddModBucket(res.mods, mods)
            res.list[#res.list + 1] = {
                name = bName,
                spellId = bSpellId,
                stacks = tonumber(bCount) or 0,
                desc = desc,
                mods = mods,
                hasMod = hasMod,
            }
        end
    end
    return res
end

local function CollectLiveHeroStats()
    local live = {
        primary = {},
        hp = (type(UnitHealthMax) == "function" and tonumber((UnitHealthMax("player")))) or 0,
        power = (type(UnitPowerMax) == "function" and tonumber((UnitPowerMax("player")))) or 0,
        ap = 0, rap = 0, sp = 0, healSp = 0,
        critMelee = 0, critSpell = 0,
        hasteMelee = 0, hasteSpell = 0,
        hitMelee = 0, hitSpell = 0,
        arpPct = 0, exp = 0,
        armor = 0, dodge = 0, parry = 0, block = 0,
    }
    if type(UnitStat) == "function" then
        for i = 1, 5 do
            local b, e, p, n = UnitStat("player", i)
            b, e, p, n = tonumber(b) or 0, tonumber(e) or 0, tonumber(p) or 0, tonumber(n) or 0
            -- WoW Prime client quirk (PaperDollFrame.lua): 2nd return `e` double-counts posBuff+negBuff;
            -- 1st return `b` (UNIT_FIELD_STAT) is the true server effective stat, and `b - p - n` is class base.
            local trueEff = (b > 0) and b or e
            live.primary[i] = {
                base = b,
                eff = trueEff,
                pos = p,
                neg = n,
                naked = math_max(0, trueEff - p - n),
            }
        end
    else
        for i = 1, 5 do live.primary[i] = { base = 0, eff = 0, pos = 0, neg = 0, naked = 0 } end
    end
    if type(UnitAttackPower) == "function" then
        local b, p, n = UnitAttackPower("player")
        live.ap = (tonumber(b) or 0) + (tonumber(p) or 0) + (tonumber(n) or 0)
    end
    if type(UnitRangedAttackPower) == "function" then
        local b, p, n = UnitRangedAttackPower("player")
        live.rap = (tonumber(b) or 0) + (tonumber(p) or 0) + (tonumber(n) or 0)
    end
    if type(GetSpellBonusDamage) == "function" then
        local bestSp = 0
        for sc = 2, 7 do
            local v = tonumber((GetSpellBonusDamage(sc))) or 0
            if v > bestSp then bestSp = v end
        end
        live.sp = bestSp
    end
    if type(GetSpellBonusHealing) == "function" then
        live.healSp = tonumber((GetSpellBonusHealing())) or 0
    end
    if type(GetCritChance) == "function" then live.critMelee = tonumber((GetCritChance())) or 0 end
    if type(GetSpellCritChance) == "function" then
        local bestC = 0
        for sc = 2, 7 do
            local v = tonumber((GetSpellCritChance(sc))) or 0
            if v > bestC then bestC = v end
        end
        live.critSpell = bestC
    end
    if type(GetCombatRatingBonus) == "function" then
        live.hitMelee = tonumber((GetCombatRatingBonus(6))) or 0
        live.hitSpell = tonumber((GetCombatRatingBonus(8))) or 0
        live.hasteMelee = tonumber((GetCombatRatingBonus(18))) or 0
        live.hasteSpell = tonumber((GetCombatRatingBonus(20))) or 0
    end
    if type(GetArmorPenetration) == "function" then
        live.arpPct = tonumber((GetArmorPenetration())) or 0
    elseif type(GetCombatRatingBonus) == "function" then
        live.arpPct = tonumber((GetCombatRatingBonus(25))) or 0
    end
    if type(GetExpertise) == "function" then
        local mhExp = GetExpertise()
        live.exp = tonumber(mhExp) or 0
    end
    if type(UnitArmor) == "function" then
        local _, effA = UnitArmor("player")
        live.armor = tonumber(effA) or 0
    end
    if type(GetDodgeChance) == "function" then live.dodge = tonumber((GetDodgeChance())) or 0 end
    if type(GetParryChance) == "function" then live.parry = tonumber((GetParryChance())) or 0 end
    if type(GetBlockChance) == "function" then live.block = tonumber((GetBlockChance())) or 0 end
    return live
end

---------------------------------------------------------------------------
-- 4. Core Multiplicative Calculator & Combat Projection
---------------------------------------------------------------------------
local function ComputeBucketMult(pctA, pctB)
    return 1 + ((tonumber(pctA) or 0) + (tonumber(pctB) or 0)) / 100
end

function AP:CollectHeroStatsBreakdown(simOpts)
    simOpts = simOpts or {}
    local live = CollectLiveHeroStats()
    local slotE = CollectSlotEnchants()
    local slotS = CollectSlotSockets()
    local para = CollectParagonData()
    local guild = CollectGuildBonuses()
    local perks = CollectPerksAndSetForge()
    local gear = CollectEquippedGearStats()
    local talents = CollectTalents()
    local buffs = CollectActiveBuffs()
    local attRaw = (type(AP.GetAbsorbedAccountStats) == "function") and AP:GetAbsorbedAccountStats() or {}
    local attTbl = attRaw.statsTotal or {}

    -- Live armor and avoidance already include the current pair of debuffs.
    -- The selected level for the next run is not evidence that a debuff is active.
    local current = DIFF_MODS[0]
    if type(UnitDebuff) == "function" then
        for i = 1, 40 do
            local name, _, _, _, _, _, _, _, _, _, spell = UnitDebuff("player", i)
            if not name then break end
            if spell and spell >= 91100 and spell <= 91102 then current = DIFF_MODS[spell - 91098]; break end
        end
    end

    local diffIdx = tonumber(simOpts.diff)
    if diffIdx == nil then diffIdx = current.id > 0 and current.id or para.dlvl or 0 end
    if diffIdx < 0 then diffIdx = 0 elseif diffIdx > 4 then diffIdx = 4 end
    local classFile = type(UnitClass) == "function" and select(2, UnitClass("player")) or ""
    local diffDef = AP.Rules.Difficulty(diffIdx, AP.instanceRank, classFile)
    local pStr = live.primary[1] and live.primary[1].eff or 0
    local pAgi = live.primary[2] and live.primary[2].eff or 0
    local pInt = live.primary[4] and live.primary[4].eff or 0
    local isPureCaster = (classFile == "MAGE" or classFile == "WARLOCK" or classFile == "PRIEST")
    local isHybridCaster = (classFile == "PALADIN" or classFile == "DRUID" or classFile == "SHAMAN")
        and (pInt > pStr and pInt > pAgi) and (live.sp > live.ap * 0.6)
    local isCaster = isPureCaster or isHybridCaster
    local cat = false
    if classFile == "DRUID" and type(GetShapeshiftFormInfo) == "function" and type(GetShapeshiftForm) == "function" then
        local form = GetShapeshiftForm() or 0
        if form > 0 then
            local _, name, _, _, id = GetShapeshiftFormInfo(form)
            cat = id == 768 or (name and type(GetSpellInfo) == "function" and name == GetSpellInfo(768))
        end
    end

    local addKings = (simOpts.kings == true) and (not buffs.hasKings)
    local addMotW = (simOpts.motw == true) and (not buffs.hasMotW)
    local addMightInt = (simOpts.mightInt == true) and ((isCaster and not buffs.hasInt) or (not isCaster and not buffs.hasMight))
    local addProcs = (simOpts.procs == true)

    -- Combine all proc modifiers (Perks + Talents + Equipped Sets + Trinkets/Weapons)
    local allProcPct = NewModBucket()
    local allProcFlat = NewModBucket()
    AddModBucket(allProcPct, perks.procMods)
    AddModBucket(allProcPct, talents.procMods)
    AddModBucket(allProcPct, gear.setProcMods)
    AddModBucket(allProcPct, gear.procMods)
    AddModBucket(allProcFlat, talents.procFlat)
    AddModBucket(allProcFlat, gear.setProcFlat)
    AddModBucket(allProcFlat, gear.procFlat)

    -- Build WoW-Prime independent multiplicative buckets + Talents + Gems/Sets
    local function CalcChain(pctKey, flatAttId, flatGearKey, liveIdx)
        local sePct = (slotE.mods[pctKey] or 0) + (slotE.mods.allStatsPct or 0)
        local pkPct = (perks.passiveMods[pctKey] or 0) + (perks.passiveMods.allStatsPct or 0)
        local gdPct = (guild.mods[pctKey] or 0) + (guild.mods.allStatsPct or 0)
        local pgPct = (para.mods[pctKey] or 0) + (para.mods.allStatsPct or 0)
        local tlPct = (talents.passiveMods[pctKey] or 0) + (talents.passiveMods.allStatsPct or 0)
        local grPct = (gear.gemMods[pctKey] or 0) + (gear.gemMods.allStatsPct or 0)
            + (slotS.mods[pctKey] or 0) + (slotS.mods.allStatsPct or 0)
            + (gear.setPassiveMods[pctKey] or 0) + (gear.setPassiveMods.allStatsPct or 0)
        local prPct = (allProcPct[pctKey] or 0) + (allProcPct.allStatsPct or 0)
        local prFlat = flatGearKey and (tonumber(allProcFlat[flatGearKey]) or 0) or 0

        local mSlot = ComputeBucketMult(sePct)
        local mPerk = ComputeBucketMult(pkPct)
        local mGuild = ComputeBucketMult(gdPct)
        local mPara = ComputeBucketMult(pgPct)
        local mTalent = ComputeBucketMult(tlPct)
        local mGear = ComputeBucketMult(grPct)
        local mServerKnown = mSlot * mPerk * mGuild * mPara * mTalent * mGear

        local pr = live.primary[liveIdx]
        local liveVal = pr and pr.eff or 0
        local naked = pr and pr.naked or 0
        local attFlat = flatAttId and (tonumber(attTbl[flatAttId]) or 0) or 0
        local gearFlat = flatGearKey and (tonumber(gear.flat[flatGearKey]) or 0) or 0
        local gemFlat = flatGearKey and (tonumber(gear.gemFlat[flatGearKey]) or 0) or 0
        local slotGemFlat = flatGearKey and (tonumber(slotS.flat[flatGearKey]) or 0) or 0
        local setFlat = flatGearKey and (tonumber(gear.setFlat[flatGearKey]) or 0) or 0
        local paraFlat = (flatGearKey and para.flat and tonumber(para.flat[flatGearKey])) or 0
        local knownFlat = naked + gearFlat + gemFlat + slotGemFlat + setFlat + attFlat + paraFlat
        local expected = math_floor(knownFlat * mServerKnown + 0.5)
        local residualMult = (knownFlat > 0 and liveVal > 0) and (liveVal / (knownFlat * mServerKnown)) or 1.0

        -- Combat projection from live value (exact delta for buffs + all procs)
        local simVal = liveVal
        if addMotW then
            simVal = simVal + math_floor(51 * mServerKnown + 0.5)
        end
        if addMightInt and isCaster and liveIdx == 4 then
            simVal = simVal + math_floor(60 * mServerKnown + 0.5)
        end
        if addProcs and prFlat ~= 0 then
            simVal = simVal + math_floor(prFlat * mServerKnown + 0.5)
        end
        if addKings then
            simVal = math_floor(simVal * 1.10 + 0.5)
        end
        if addProcs and prPct ~= 0 then
            simVal = math_floor(simVal * (1 + prPct / 100) + 0.5)
        end

        return {
            live = liveVal,
            sim = simVal,
            naked = naked,
            gearFlat = gearFlat,
            gemFlat = gemFlat,
            slotGemFlat = slotGemFlat,
            setFlat = setFlat,
            attFlat = attFlat,
            paraFlat = paraFlat,
            knownFlat = knownFlat,
            sePct = sePct,
            pkPct = pkPct,
            prPct = prPct,
            prFlat = prFlat,
            gdPct = gdPct,
            pgPct = pgPct,
            tlPct = tlPct,
            grPct = grPct,
            mSlot = mSlot,
            mPerk = mPerk,
            mGuild = mGuild,
            mPara = mPara,
            mTalent = mTalent,
            mGear = mGear,
            mKnown = mServerKnown,
            expected = expected,
            residualMult = residualMult,
        }
    end

    local primary = {
        str = CalcChain("strPct", 4, "str", 1),
        agi = CalcChain("agiPct", 3, "agi", 2),
        sta = CalcChain("staPct", 7, "sta", 3),
        int = CalcChain("intPct", 5, "int", 4),
        spi = CalcChain("spiPct", 6, "spi", 5),
    }

    -- Aggregate active stat-to-stat conversions (Equipped Sets like "Мудрость Белого целителя" + Talents)
    local conversions = {}
    local convSum = {}
    local liveByStat = {
        str = primary.str.live, agi = primary.agi.live, sta = primary.sta.live,
        int = primary.int.live, spi = primary.spi.live,
        ap = live.ap, sp = live.sp, armor = live.armor,
    }
    local function addConvList(list)
        for _, cv in ipairs(list or {}) do
            local key = cv.src .. "_" .. cv.dst
            convSum[key] = (convSum[key] or 0) + (tonumber(cv.pct) or 0)
            local curVal = math_floor((liveByStat[cv.src] or 0) * ((tonumber(cv.pct) or 0) / 100) + 0.5)
            conversions[#conversions + 1] = {
                source = cv.source,
                src = cv.src,
                dst = cv.dst,
                pct = cv.pct,
                curVal = curVal,
            }
        end
    end
    addConvList(gear.setConvs)
    addConvList(talents.convs)

    -- Combat secondary & derived projection
    local dStr = primary.str.sim - primary.str.live
    local dAgi = primary.agi.sim - primary.agi.live
    local dSta = primary.sta.sim - primary.sta.live
    local dInt = primary.int.sim - primary.int.live
    local dSpi = primary.spi.sim - primary.spi.live

    local function avoidance(chance)
        -- The client clamps negative chances. A zero cannot be inverted.
        if chance <= 0 and diffDef.avoid > current.avoid then return nil end
        return math_max(0, chance + diffDef.avoid - current.avoid)
    end
    local dArmorPre = (addMotW and 1012 or 0) + dAgi * 2 + (addProcs and (allProcFlat.armor or 0) or 0)
    local simArmor = AP.Rules.ProjectArmor(live.armor, dArmorPre, current.armor, diffDef.armor)

    local apMultExtra = 1.0
    if addProcs and (allProcPct.apPct or 0) ~= 0 then
        apMultExtra = apMultExtra * (1 + (allProcPct.apPct or 0) / 100)
    end
    local apFromPrimary = AP.Rules.MeleeAP(classFile, dStr, dAgi, cat)
    local apFromConv = math_floor(
        dInt * ((convSum.int_ap or 0) / 100)
        + dSta * ((convSum.sta_ap or 0) / 100)
        + (simArmor - live.armor) * ((convSum.armor_ap or 0) / 100) + 0.5)
    local apAddFlat = ((addMightInt and (not isCaster)) and 687 or 0) + (addProcs and (allProcFlat.ap or 0) or 0)
    local simAP = math_floor((live.ap + apFromPrimary + apFromConv + apAddFlat) * apMultExtra + 0.5)

    local spMultExtra = 1.0
    if addProcs and (allProcPct.spPct or 0) ~= 0 then
        spMultExtra = spMultExtra * (1 + (allProcPct.spPct or 0) / 100)
    end
    local dAP = simAP - live.ap
    local hasExplicitSpConv = ((convSum.int_sp or 0) + (convSum.spi_sp or 0) + (convSum.ap_sp or 0) + (convSum.str_sp or 0) + (convSum.sta_sp or 0)) > 0
    local spFromConv = 0
    if hasExplicitSpConv then
        spFromConv = math_floor(
            dInt * ((convSum.int_sp or 0) / 100)
            + dSpi * ((convSum.spi_sp or 0) / 100)
            + dAP * ((convSum.ap_sp or 0) / 100)
            + dStr * ((convSum.str_sp or 0) / 100)
            + dSta * ((convSum.sta_sp or 0) / 100) + 0.5)
    end
    local spAddFlat = addProcs and (allProcFlat.sp or 0) or 0
    local simSP = math_floor((live.sp + spFromConv + spAddFlat) * spMultExtra + 0.5)

    local hpMultExtra = (addProcs and (allProcPct.hpPct or 0) ~= 0) and (1 + (allProcPct.hpPct or 0) / 100) or 1.0
    local simHP = math_floor((live.hp + AP.Rules.StaminaHP(primary.sta.sim) - AP.Rules.StaminaHP(primary.sta.live)) * hpMultExtra + 0.5)

    local level = type(UnitLevel) == "function" and UnitLevel("player") or 80
    local function procRating(kind, melee)
        if not addProcs then return 0 end
        return AP.Rules.RatingBonus(kind, allProcFlat[kind] or 0, level, classFile, melee)
            + (allProcPct[kind .. "Pct"] or 0)
    end
    local procCritBonus, procArpBonus = procRating("crit"), procRating("arp")
    local simCritM = live.critMelee + procCritBonus
    local simCritS = live.critSpell + procCritBonus
    local simHasteM = live.hasteMelee + procRating("haste", true)
    local simHasteS = live.hasteSpell + procRating("haste")
    local simArpPct = math_min(100, live.arpPct + procArpBonus)

    -- Multiplicative Damage / Crit Damage / Healing buckets (now including Talents + Gems/Sets!)
    local dmgMultSlot = ComputeBucketMult(slotE.mods.dmgPct)
    local dmgMultPerk = ComputeBucketMult(perks.passiveMods.dmgPct)
    local dmgMultTalent = ComputeBucketMult(talents.passiveMods.dmgPct)
    local dmgMultGear = ComputeBucketMult(gear.setPassiveMods.dmgPct, (gear.gemMods.dmgPct or 0) + (slotS.mods.dmgPct or 0))
    local dmgMultProc = addProcs and ComputeBucketMult(allProcPct.dmgPct) or 1.0
    local dmgMultGuild = ComputeBucketMult(guild.mods.dmgPct)
    local dmgMultDiff = 1 + diffDef.dmg / 100
    local dmgMultTotal = dmgMultSlot * dmgMultPerk * dmgMultTalent * dmgMultGear * dmgMultProc * dmgMultGuild * dmgMultDiff

    local critDmgSlot = slotE.mods.critDmgPct or 0
    local critDmgPerk = perks.passiveMods.critDmgPct or 0
    local critDmgPara = para.mods.critDmgPct or 0
    local critDmgTalent = talents.passiveMods.critDmgPct or 0
    local critDmgGear = (gear.gemMods.critDmgPct or 0) + (slotS.mods.critDmgPct or 0) + (gear.setPassiveMods.critDmgPct or 0)
    local critDmgProc = addProcs and (allProcPct.critDmgPct or 0) or 0
    local critDmgGuild = guild.mods.critDmgPct or 0
    local critDmgMult = 2.0 * (1 + critDmgSlot / 100) * (1 + (critDmgPerk + critDmgProc) / 100)
        * (1 + critDmgPara / 100) * (1 + critDmgTalent / 100) * (1 + critDmgGear / 100) * (1 + critDmgGuild / 100)

    local healMultTotal = ComputeBucketMult(slotE.mods.healPct) * ComputeBucketMult(perks.passiveMods.healPct)
        * ComputeBucketMult(para.mods.healPct)
        * ComputeBucketMult(talents.passiveMods.healPct) * ComputeBucketMult(gear.setPassiveMods.healPct, (gear.gemMods.healPct or 0) + (slotS.mods.healPct or 0))
        * (addProcs and ComputeBucketMult(allProcPct.healPct) or 1.0)
        * ComputeBucketMult(guild.mods.healPct)

    local leechTotal = (slotE.mods.leechPct or 0) + (perks.passiveMods.leechPct or 0)
        + (talents.passiveMods.leechPct or 0) + (addProcs and (allProcPct.leechPct or 0) or 0) + (guild.mods.leechPct or 0)
    -- Run speed: WoW Prime server does not add meta-gem minor run speed, so sum only active slot/perk/guild/talent run speed
    local runTotal = (slotE.mods.runPct or 0) + (perks.passiveMods.runPct or 0) + (guild.mods.runPct or 0) + (talents.passiveMods.runPct or 0)

    return {
        classFile = classFile or "",
        isCaster = isCaster,
        live = live,
        primary = primary,
        slotEnchants = slotE,
        slotSockets = slotS,
        paragon = para,
        guild = guild,
        perks = perks,
        talents = talents,
        gear = gear,
        buffs = buffs,
        attune = attTbl,
        conversions = conversions,
        allProcPct = allProcPct,
        allProcFlat = allProcFlat,
        diff = diffDef,
        sim = {
            hp = simHP,
            ap = simAP,
            sp = simSP,
            armor = simArmor,
            critMelee = simCritM,
            critSpell = simCritS,
            hasteMelee = simHasteM,
            hasteSpell = simHasteS,
            hitMelee = live.hitMelee,
            hitSpell = live.hitSpell,
            arpPct = simArpPct,
            exp = live.exp,
            dodge = avoidance(live.dodge),
            parry = avoidance(live.parry),
            block = avoidance(live.block),
            dmgMultTotal = dmgMultTotal,
            dmgMultSlot = dmgMultSlot,
            dmgMultPerk = dmgMultPerk,
            dmgMultTalent = dmgMultTalent,
            dmgMultGear = dmgMultGear,
            dmgMultProc = dmgMultProc,
            dmgMultGuild = dmgMultGuild,
            dmgMultDiff = dmgMultDiff,
            critDmgMult = critDmgMult,
            critDmgSlot = critDmgSlot,
            critDmgPerk = critDmgPerk + critDmgProc,
            critDmgPara = critDmgPara,
            critDmgTalent = critDmgTalent,
            critDmgGear = critDmgGear,
            paraAvoidPct = para.resBonusPct or 0,
            paraSpPct = para.mods.spPct or 0,
            paraHealPct = para.mods.healPct or 0,
            healMultTotal = healMultTotal, receivedHeal = 1 + diffDef.heal / 100,
            leechTotal = leechTotal,
            runTotal = runTotal,
            addKings = addKings,
            addMotW = addMotW,
            addMightInt = addMightInt,
            addProcs = addProcs,
        },
    }
end

---------------------------------------------------------------------------
-- 5. Floating Window UI: "Разбор статов и расчёт в бой" (3 Tabs)
---------------------------------------------------------------------------
STATS.DIFF_MODS = DIFF_MODS
STATS.ParseRussianEffectModifiers = ParseRussianEffectModifiers
STATS.ParseRussianFlatStats = ParseRussianFlatStats
STATS.ParseClauseConversion = ParseClauseConversion
STATS.IsProcDescription = IsProcDescription
STATS.SummarizeModBucket = SummarizeModBucket

do
    local PS = AP.Skin
    if not PS then return end
    local simState = {
        tab = "summary",
        diff = nil,
        kings = false,
        motw = false,
        mightInt = false,
        procs = false,
        perkFilter = "all",
    }

    local function MakeDivider(parent, y)
        local d = parent:CreateTexture(nil, "ARTWORK")
        d:SetTexture("Interface\\Buttons\\WHITE8X8")
        d:SetVertexColor(0.75, 0.60, 0.25, 0.20)
        d:SetHeight(1)
        d:SetPoint("TOPLEFT", parent, "TOPLEFT", 10, y)
        d:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -10, y)
        return d
    end

    local function ShowStatRowTooltip(self)
        local r = self._rowData
        if not r then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("|cffffd200" .. tostring(r.title) .. "|r")
        for _, ln in ipairs(r.tipLines or {}) do
            if type(ln) == "table" then
                GameTooltip:AddDoubleLine(ln[1], ln[2], ln[3] or 0.85, ln[4] or 0.88, ln[5] or 0.94, ln[6] or 1, ln[7] or 1, ln[8] or 1)
            else
                GameTooltip:AddLine(tostring(ln), 0.88, 0.90, 0.94, true)
            end
        end
        GameTooltip:Show()
    end

    local function BuildPrimaryTipLines(title, ch, liveStr)
        local lines = {}
        lines[#lines + 1] = { "Сейчас на персонаже (сервер):", "|cffffffff" .. liveStr .. "|r" }
        lines[#lines + 1] = { "Прогноз в бою:", "|cff40ff40" .. FmtNum(ch.sim) .. "|r" }
        lines[#lines + 1] = " "
        lines[#lines + 1] = "|cffffd200Плоская база (до % множителей):|r"
        lines[#lines + 1] = { "  База класса:", FmtNum(ch.naked) }
        lines[#lines + 1] = { "  Надетая экипировка:", "+" .. FmtNum(ch.gearFlat) }
        if (ch.gemFlat or 0) ~= 0 then
            lines[#lines + 1] = { "  Самоцветы и сокеты:", "+" .. FmtNum(ch.gemFlat) }
        end
        if (ch.slotGemFlat or 0) ~= 0 then
            lines[#lines + 1] = { "  Самоцветы слотов (кукла):", "+" .. FmtNum(ch.slotGemFlat) }
        end
        if (ch.setFlat or 0) ~= 0 then
            lines[#lines + 1] = { "  Комплекты экипировки:", "+" .. FmtNum(ch.setFlat) }
        end
        lines[#lines + 1] = { "  Поглощение (аккаунт):", "+" .. FmtNum(ch.attFlat) }
        if (ch.paraFlat or 0) ~= 0 then
            lines[#lines + 1] = { "  Очки Paragon (плоск.):", "+" .. FmtNum(ch.paraFlat) }
        end
        lines[#lines + 1] = " "
        lines[#lines + 1] = "|cffffd200Корзины перемножения (WoW Prime):|r"
        lines[#lines + 1] = { "  x Чары слотов:", FmtMult(ch.mSlot) .. " (" .. FmtPct(ch.sePct, true) .. ")" }
        lines[#lines + 1] = { "  x Перки (пассив):", FmtMult(ch.mPerk) .. " (" .. FmtPct(ch.pkPct, true) .. ")" }
        lines[#lines + 1] = { "  x Гильдия:", FmtMult(ch.mGuild) .. " (" .. FmtPct(ch.gdPct, true) .. ")" }
        lines[#lines + 1] = { "  x Доп. уровни (Paragon):", FmtMult(ch.mPara) .. " (" .. FmtPct(ch.pgPct, true) .. ")" }
        if (ch.tlPct or 0) ~= 0 then
            lines[#lines + 1] = { "  x Таланты (пассив):", FmtMult(ch.mTalent) .. " (" .. FmtPct(ch.tlPct, true) .. ")" }
        end
        if (ch.grPct or 0) ~= 0 then
            lines[#lines + 1] = { "  x Сеты/Мета-сокет:", FmtMult(ch.mGear) .. " (" .. FmtPct(ch.grPct, true) .. ")" }
        end
        if (ch.prPct or 0) ~= 0 or (ch.prFlat or 0) ~= 0 then
            local pStr = ((ch.prPct or 0) ~= 0 and FmtPct(ch.prPct, true) or "")
                .. (((ch.prPct or 0) ~= 0 and (ch.prFlat or 0) ~= 0) and ", " or "")
                .. ((ch.prFlat or 0) ~= 0 and ("+" .. FmtNum(ch.prFlat) .. " плоск.") or "")
            lines[#lines + 1] = { "  + Пик проков (в бою):", pStr }
        end
        lines[#lines + 1] = " "
        lines[#lines + 1] = { "Известный множитель:", "|cff38bdf8" .. FmtMult(ch.mKnown) .. "|r" }
        if ch.knownFlat > 0 and math.abs(ch.residualMult - 1.0) >= 0.015 then
            lines[#lines + 1] = { "Прочее (ауры/чары вещей/расовые):", "|cfffbbf24" .. FmtMult(ch.residualMult) .. "|r" }
        end
        return lines
    end

    local function BuildSummaryRows(d)
        local p = d.primary
        local s = d.sim
        local lv = d.live
        local rows = {}

        local function addP(key, title, ch)
            local delta = ch.sim - ch.live
            local simTxt = FmtNum(ch.sim)
            if delta > 0 then simTxt = "|cff40ff40" .. simTxt .. " (" .. FmtDeltaNum(delta) .. ")|r"
            elseif delta < 0 then simTxt = "|cffff8040" .. simTxt .. " (" .. FmtDeltaNum(delta) .. ")|r"
            else simTxt = "|cff94a3b8" .. simTxt .. "|r" end
            rows[#rows + 1] = {
                title = title,
                nowTxt = FmtNum(ch.live),
                simTxt = simTxt,
                tipLines = BuildPrimaryTipLines(title, ch, FmtNum(ch.live)),
            }
        end
        addP("str", "Сила", p.str)
        addP("agi", "Ловкость", p.agi)
        addP("sta", "Выносливость", p.sta)
        addP("int", "Интеллект", p.int)
        addP("spi", "Дух", p.spi)

        local function addNumRow(title, nowV, simV, tipLines)
            local delta = simV - nowV
            local simTxt = FmtNum(simV)
            if delta > 0 then simTxt = "|cff40ff40" .. simTxt .. " (" .. FmtDeltaNum(delta) .. ")|r"
            elseif delta < 0 then simTxt = "|cffff6060" .. simTxt .. " (" .. FmtDeltaNum(delta) .. ")|r"
            else simTxt = "|cff94a3b8" .. simTxt .. "|r" end
            rows[#rows + 1] = { title = title, nowTxt = FmtNum(nowV), simTxt = simTxt, tipLines = tipLines }
        end
        local function addPctRow(title, nowV, simV, tipLines)
            local delta = simV - nowV
            local simTxt = string.format("%.2f%%", simV)
            if delta > 0.01 then simTxt = string.format("|cff40ff40%.2f%% (+%.1f%%)|r", simV, delta)
            elseif delta < -0.01 then simTxt = string.format("|cffff6060%.2f%% (%.1f%%)|r", simV, delta)
            else simTxt = "|cff94a3b8" .. simTxt .. "|r" end
            rows[#rows + 1] = { title = title, nowTxt = string.format("%.2f%%", nowV), simTxt = simTxt, tipLines = tipLines }
        end

        addNumRow("Здоровье (ХП)", lv.hp, s.hp, {
            { "Сейчас:", FmtNum(lv.hp) },
            { "В бою:", FmtNum(s.hp) },
            "Растет от Выносливости (+10 ХП за 1 ед.) и % бонусов к здоровью.",
        })
        local apTip = {
            { "Сейчас (факт сервера):", FmtNum(lv.ap) },
            { "Прогноз в бою:", FmtNum(s.ap) },
            { "Чары слотов (АП):", FmtPct(d.slotEnchants.mods.apPct or 0, true) },
            { "Перки пассив (АП):", FmtPct(d.perks.passiveMods.apPct or 0, true) },
            { "Самоцветы и сокеты (АП):", "+" .. FmtNum(d.gear.gemFlat.ap or 0) },
            { "Поглощение (плоск. АП):", "+" .. FmtNum(d.attune[38] or 0) },
        }
        if d.slotSockets and (d.slotSockets.flat.ap or 0) ~= 0 then
            apTip[#apTip + 1] = { "Самоцветы слотов (АП):", "+" .. FmtNum(d.slotSockets.flat.ap) }
        end
        for _, cv in ipairs(d.conversions or {}) do
            if cv.dst == "ap" then
                apTip[#apTip + 1] = { "Конвертация (" .. cv.source .. "):", "|cff38bdf8" .. FormatConversionShort(cv) .. " (+" .. FmtNum(cv.curVal) .. ")|r" }
            end
        end
        addNumRow("Сила атаки (АП)", lv.ap, s.ap, apTip)

        local spTip = {
            { "Сейчас (факт сервера):", FmtNum(lv.sp) },
            { "Прогноз в бою:", FmtNum(s.sp) },
            { "Чары слотов (СПД):", FmtPct(d.slotEnchants.mods.spPct or 0, true) },
            { "Перки пассив (СПД):", FmtPct(d.perks.passiveMods.spPct or 0, true) },
            { "Бонус ур. Paragon (СПД/Хил):", FmtPct(d.paragon.lvlBonusPct or 0, true) },
            { "Самоцветы и сокеты (СПД):", "+" .. FmtNum(d.gear.gemFlat.sp or 0) },
            { "Поглощение (плоск. СПД):", "+" .. FmtNum(d.attune[45] or 0) },
        }
        if d.slotSockets and (d.slotSockets.flat.sp or 0) ~= 0 then
            spTip[#spTip + 1] = { "Самоцветы слотов (СПД):", "+" .. FmtNum(d.slotSockets.flat.sp) }
        end
        if (d.paragon.flat and d.paragon.flat.sp or 0) > 0 then
            spTip[#spTip + 1] = { "Очки Paragon (СПД):", "+" .. FmtNum(d.paragon.flat.sp) }
        end
        for _, cv in ipairs(d.conversions or {}) do
            if cv.dst == "sp" then
                spTip[#spTip + 1] = { "Конвертация (" .. cv.source .. "):", "|cff38bdf8" .. FormatConversionShort(cv) .. " (+" .. FmtNum(cv.curVal) .. ")|r" }
            end
        end
        addNumRow("Сила закл. (СПД)", lv.sp, s.sp, spTip)
        addPctRow("Крит (физ.)", lv.critMelee, s.critMelee, {
            { "Физ. крит:", string.format("%.2f%%", lv.critMelee) },
            { "Маг. крит:", string.format("%.2f%%", lv.critSpell) },
            { "Множитель крит. урона:", "|cff40ff40" .. FmtMult(s.critDmgMult) .. "|r" },
            { "  Чары / Перки / Paragon:", string.format("%s / %s / |cff40ff40%s|r", FmtPct(s.critDmgSlot, true), FmtPct(s.critDmgPerk, true), FmtPct(s.critDmgPara or 0, true)) },
        })
        addPctRow("Крит (маг.)", lv.critSpell, s.critSpell, {
            { "Маг. крит:", string.format("%.2f%%", lv.critSpell) },
            { "Множитель крит. урона:", "|cff40ff40" .. FmtMult(s.critDmgMult) .. "|r" },
            { "  Чары / Перки / Paragon:", string.format("%s / %s / |cff40ff40%s|r", FmtPct(s.critDmgSlot, true), FmtPct(s.critDmgPerk, true), FmtPct(s.critDmgPara or 0, true)) },
        })
        addPctRow("Скорость", math_max(lv.hasteMelee, lv.hasteSpell), math_max(s.hasteMelee, s.hasteSpell), {
            { "Скорость ближнего боя:", string.format("%.2f%%", lv.hasteMelee) },
            { "Скорость заклинаний:", string.format("%.2f%%", lv.hasteSpell) },
            { "Поглощение (рейтинг скорости):", "+" .. FmtNum(d.attune[36] or 0) },
        })
        addPctRow("Меткость", math_max(lv.hitMelee, lv.hitSpell), math_max(s.hitMelee, s.hitSpell), {
            { "Физ. меткость (кап 8%):", string.format("%.2f%%", lv.hitMelee) },
            { "Маг. меткость (кап 17%):", string.format("%.2f%%", lv.hitSpell) },
            { "Мастерство (кап 26):", string.format("%.0f", lv.exp) },
        })
        addPctRow("Пробив. брони", lv.arpPct, s.arpPct, {
            { "АРП (кап 100%):", string.format("%.2f%%", lv.arpPct) },
            { "Мастерство:", string.format("%.0f", lv.exp) },
            { "Поглощение (рейтинг АРП):", "+" .. FmtNum(d.attune[44] or 0) },
        })
        local armTip = {
            { "Сейчас:", FmtNum(lv.armor) },
            { "В бою (" .. d.diff.short .. "):", FmtNum(s.armor) },
            { "Штраф сложности к броне:", string.format("%d%%", d.diff.armor) },
            { "Уклонение / Парир. / Блок:", string.format("%.2f%% / %.2f%% / %.2f%%", lv.dodge, lv.parry, lv.block) },
        }
        if (d.paragon.resBonusPct or 0) > 0 then
            armTip[#armTip + 1] = { "Бонус сопр. Paragon:", "|cff40ff40" .. FmtPct(d.paragon.resBonusPct, true) .. "|r к укл./пар./блоку (шансы, не рейтинг; " .. tostring(d.paragon.resSchools or 0) .. "/5 шк.)" }
        end
        addNumRow("Броня", lv.armor, s.armor, armTip)
        return rows
    end

    local function BuildBucketsSummaryText(d)
        local lines = {}
        local se = d.slotEnchants
        local pg = d.paragon
        local gd = d.guild
        local pk = d.perks
        local s = d.sim

        lines[#lines + 1] = "|cffffd200Формула WoW Prime:|r |cff94a3b8База+Шмот+Камни+Погл. x Чары x Перки x Гильдия x Доп.ур. x Тал.|r"

        -- 1. Slot Enchants
        if se.available then
            local seParts = {}
            for _, it in ipairs(se.orderedTotals) do
                seParts[#seParts + 1] = it.label .. " |cff40ff40" .. FmtPct(it.val, true) .. "|r"
            end
            lines[#lines + 1] = string.format("|cffffd2001. Чары слотов (%d/15, 5/5: %d%s):|r",
                se.enchantedCount, se.maxedCount,
                se.upgradableCount > 0 and (", |cfffbbf24докачать " .. se.upgradableCount .. "|r") or "")
            lines[#lines + 1] = "  " .. (#seParts > 0 and tconcat(seParts, " | ") or "|cff94a3b8нет наложенных чар|r")
        else
            lines[#lines + 1] = "|cffffd2001. Чары слотов:|r |cff94a3b8модуль Custom_SlotEnchant не загружен|r"
        end

        -- 2. Paragon
        lines[#lines + 1] = string.format("|cffffd2002. Доп. уровни (Paragon %d):|r |cff40ff40%s|r (%s статы/СПД/хил, след. %d ур.)",
            pg.level or 0, FmtMult(1 + (pg.lvlBonusPct or 0) / 100), FmtPct(pg.lvlBonusPct or 0, true), pg.lvlNext or 100)
        local pgParts = {}
        if (pg.mods.critDmgPct or 0) > 0 then
            pgParts[#pgParts + 1] = "Крит.урон |cff40ff40" .. FmtPct(pg.mods.critDmgPct, true) .. "|r"
        end
        if (pg.resBonusPct or 0) > 0 then
            pgParts[#pgParts + 1] = string.format("Укл/Пар/Блок |cff38bdf8%s|r (шансы, %d/5 шк.)", FmtPct(pg.resBonusPct, true), pg.resSchools or 0)
        end
        if (pg.spentPoints or 0) > 0 then
            pgParts[#pgParts + 1] = string.format("Очки: %d (своб. %d)", pg.spentPoints or 0, pg.availablePoints or 0)
        end
        if #pgParts > 0 then
            lines[#lines + 1] = "  " .. tconcat(pgParts, " | ")
        end

        -- 3. Guild
        local gdSum = SummarizeModBucket(gd.mods)
        lines[#lines + 1] = string.format("|cffffd2003. Гильдия (ур. %d, перков: %d):|r %s",
            gd.guildLevel or 0, #gd.perks,
            gdSum ~= "" and ("|cff40ff40" .. gdSum .. "|r") or (gd.inGuild and "|cff94a3b8см. вкладку 3|r" or "|cff94a3b8нет гильдии|r"))

        -- 4. Perks & SetForge
        local pkPas = SummarizeModBucket(pk.passiveMods)
        local pkPr = SummarizeModBucket(pk.procMods)
        lines[#lines + 1] = string.format("|cffffd2004. Перки (%d акт., сетов: %d):|r %s",
            pk.activeCount or 0, #pk.subBonuses,
            pkPas ~= "" and ("|cff40ff40" .. pkPas .. "|r") or "|cff94a3b8механики/нечисловые|r")
        if pkPr ~= "" then
            lines[#lines + 1] = "  Проки перков: |cfffbbf24" .. pkPr .. "|r"
        end
        if pk.setForge then
            lines[#lines + 1] = string.format("  Сет-ковка T11: ветка %d (2Т=%d, 4Т=%d)", pk.setForge.tree, pk.setForge.v2, pk.setForge.v4)
        end

        -- 5. Talents, Equipped Sets, Sockets & Procs
        local tl = d.talents
        local gr = d.gear
        local ss = d.slotSockets
        local tlSum = SummarizeModBucket(tl.passiveMods, tl.convs)
        local setCnt = #(gr.sets or {})
        local procCnt = #(gr.procs or {})
        local ssGemCnt = (ss and ss.gemCount) or 0
        local gemCntTxt = ssGemCnt > 0 and string.format("%d+%d сл.", gr.gemCount or 0, ssGemCnt) or tostring(gr.gemCount or 0)
        lines[#lines + 1] = string.format("|cffffd2005. Таланты (%d), Сеты (%d), Камни (%s), Проки (%d):|r",
            #(tl.list or {}), setCnt, gemCntTxt, procCnt)
        if tlSum ~= "" then
            lines[#lines + 1] = "  Таланты: |cff40ff40" .. tlSum .. "|r"
        end
        if gr.metaGem then
            local mTag = gr.metaGem.active and "|cff40ff40[Акт.]|r" or "|cffff6060[НЕ АКТ.!]|r"
            local mSum = SummarizeModBucket(gr.metaGem.mods)
            if gr.metaGem.metaRunNotApplied then
                mSum = (mSum ~= "" and (mSum .. ", ") or "") .. "|cff94a3b8бег не дается сервером|r"
            end
            lines[#lines + 1] = "  Мета: " .. mTag .. " " .. gr.metaGem.name .. (mSum ~= "" and (" (" .. mSum .. ")") or "")
        end
        if ss and ss.metaGem then
            local smTag = ss.metaGem.active and "|cff40ff40[Акт.]|r" or "|cffff6060[НЕ АКТ.!]|r"
            local smSum = SummarizeModBucket(ss.metaGem.mods)
            if ss.metaGem.metaRunNotApplied then
                smSum = (smSum ~= "" and (smSum .. ", ") or "") .. "|cff94a3b8бег не дается сервером|r"
            end
            local ryb = (ss.metaState and ss.metaState.has) and string.format(" [К%d/Ж%d/С%d]", ss.metaState.r or 0, ss.metaState.y or 0, ss.metaState.b or 0) or ""
            lines[#lines + 1] = "  Мета слота: " .. smTag .. " " .. ss.metaGem.name .. (smSum ~= "" and (" (" .. smSum .. ")") or "") .. ryb
        end
        if #(d.conversions or {}) > 0 then
            local cvParts = {}
            for _, cv in ipairs(d.conversions) do
                cvParts[#cvParts + 1] = FormatConversionShort(cv) .. " (+" .. FmtNum(cv.curVal) .. ")"
            end
            lines[#lines + 1] = "  Конвертации: |cff38bdf8" .. tconcat(cvParts, "; ") .. "|r"
        end

        lines[#lines + 1] = ""
        -- 6. Final Combat Summary
        lines[#lines + 1] = "|cff38bdf8=== Прогноз к бою (" .. d.diff.color .. d.diff.name .. "|r|cff38bdf8) ===|r"
        lines[#lines + 1] = string.format("  Множитель урона: |cffffffff%s|r (сложн. %d%%, ХП от сложности x%g)",
            FmtMult(s.dmgMultTotal), d.diff.dmg, d.diff.mobHp)
        lines[#lines + 1] = string.format("  Крит. урон: |cff40ff40%s|r (чары %s, Paragon %s, перки %s, мета/тал. %s)",
            FmtMult(s.critDmgMult), FmtPct(s.critDmgSlot, true), FmtPct(s.critDmgPara or 0, true), FmtPct(s.critDmgPerk, true), FmtPct((s.critDmgGear or 0) + (s.critDmgTalent or 0), true))
        lines[#lines + 1] = string.format("  Лечение %s, получаемое %s | Вампиризм: |cffc084fc%s|r | Бег: |cff40ff40%s|r",
            FmtMult(s.healMultTotal), FmtMult(s.receivedHeal), FmtPct(s.leechTotal, false), FmtPct(s.runTotal, true))
        local pMain, pMainLbl = d.primary.str, "Сила"
        if d.isCaster or (d.primary.int.live > d.primary.str.live and d.primary.int.live > d.primary.agi.live) then
            pMain, pMainLbl = d.primary.int, "Интеллект"
        elseif (d.primary.agi.live > d.primary.str.live)
            or (d.primary.agi.live == d.primary.str.live and (d.classFile == "ROGUE" or d.classFile == "HUNTER" or d.classFile == "DRUID")) then
            pMain, pMainLbl = d.primary.agi, "Ловкость"
        end
        lines[#lines + 1] = string.format("  Множ. %s (все корзины): |cff40ff40%s|r (остаток сервера: %s)",
            pMainLbl, FmtMult(pMain.mKnown), FmtMult(pMain.residualMult))
        return tconcat(lines, "\n")
    end

    local function BuildPerkTabEntries(d, filter)
        local out = {}
        if filter == "all" or filter == "perks" then
            for _, pk in ipairs(d.perks.perks or {}) do
                local sum = SummarizeModBucket(pk.mods)
                out[#out + 1] = {
                    tag = pk.isProc and "|cfffbbf24[Прок]|r" or "|cff40ff40[Пассив]|r",
                    title = string.format("%s (%d/%d)", pk.name, pk.rank, pk.maxRank),
                    right = sum ~= "" and sum or (pk.isProc and "боевой эффект" or "пассивный эффект"),
                    desc = pk.desc,
                }
            end
        end
        if filter == "all" or filter == "talents" then
            for _, tl in ipairs(d.talents.list or {}) do
                local sum = SummarizeModBucket(tl.mods, tl.convs)
                out[#out + 1] = {
                    tag = tl.isProc and "|cfffbbf24[Прок тал.]|r" or "|cff60a5fa[Талант]|r",
                    title = string.format("%s (%d/%d)", tl.name, tl.rank, tl.maxRank),
                    right = sum ~= "" and sum or "талант",
                    desc = tl.desc,
                }
            end
        end
        if filter == "all" or filter == "subs" then
            if (d.paragon.lvlBonusPct or 0) > 0 then
                out[#out + 1] = {
                    tag = "|cff00ffcc[Paragon]|r",
                    title = string.format("Бонус уровня Paragon (ур. %d)", d.paragon.level or 0),
                    right = FmtPct(d.paragon.lvlBonusPct, true) .. " статы/СПД/хил",
                    desc = string.format("Каждые %d ур.: +%s (макс. +%s). Применяется к итоговым значениям Силы, Ловкости, Выносливости, Интеллекта, Духа, СПД и исцеления.",
                        d.paragon.lvlStep or 100, FmtPct(d.paragon.lvlPctStep or 2.5, false), FmtPct(d.paragon.lvlBonusMaxPct or 25, false)),
                }
            end
            if (d.paragon.resBonusPct or 0) > 0 then
                out[#out + 1] = {
                    tag = "|cff00ffcc[Paragon]|r",
                    title = string.format("Бонус сопротивлений (%d/5 школ)", d.paragon.resSchools or 0),
                    right = FmtPct(d.paragon.resBonusPct, true) .. " укл/пар/блок",
                    desc = "Бонус за прокачку школ сопротивлений до 50/50: +2% за каждую школу к уклонению, парированию и блоку (плоские шансы, не рейтинг).",
                }
            end
            for _, pa in ipairs(d.paragon.allocs or {}) do
                local limStr = (pa.limit and pa.limit > 0) and string.format(" (%d/%d)", pa.pts, pa.limit) or string.format(" (%d)", pa.pts)
                out[#out + 1] = {
                    tag = "|cff00ffcc[Paragon]|r",
                    title = tostring(pa.name) .. limStr,
                    right = pa.valStr or (tostring(pa.pts) .. " очк."),
                    desc = "Вложенные очки таланта Paragon (serverData.stat" .. tostring(pa.idx) .. ").",
                }
            end
            if d.gear.metaGem then
                local mg = d.gear.metaGem
                local sum = SummarizeModBucket(mg.mods)
                out[#out + 1] = {
                    tag = mg.active and "|cff00ffcc[Мета]|r" or "|cffff6060[Мета ВЫКЛ]|r",
                    title = mg.name,
                    right = mg.active and (sum ~= "" and sum or "активен") or "не выполнены условия камней!",
                    desc = mg.desc .. " (" .. tostring(mg.itemName) .. ")",
                }
            end
            if d.slotSockets and d.slotSockets.metaGem then
                local smg = d.slotSockets.metaGem
                local smSum = SummarizeModBucket(smg.mods)
                local ms = d.slotSockets.metaState
                local rybStr = (ms and ms.has) and string.format(" | Сервер: К=%d, Ж=%d, С=%d", ms.r or 0, ms.y or 0, ms.b or 0) or ""
                out[#out + 1] = {
                    tag = smg.active and "|cff00ffcc[Мета сл.]|r" or "|cffff6060[Мета ВЫКЛ]|r",
                    title = smg.name .. " (слот головы)",
                    right = smg.active and (smSum ~= "" and smSum or "активен") or "не выполнены условия камней!",
                    desc = smg.desc .. " (Слот-сокет: " .. tostring(smg.slotName) .. rybStr .. ")",
                }
            end
            if d.slotSockets and (d.slotSockets.gemCount or 0) > 0 then
                local ssSum = SummarizeModBucket(d.slotSockets.flat)
                local detLines = {}
                for _, sg in ipairs(d.slotSockets.gems or {}) do
                    local stTag = (sg.isMeta and not sg.active) and " [ВЫКЛ]" or ""
                    detLines[#detLines + 1] = tostring(sg.slotName) .. ": " .. tostring(sg.name) .. stTag .. (sg.desc ~= "" and (" - " .. sg.desc) or "")
                end
                out[#out + 1] = {
                    tag = "|cff38bdf8[Слот-сок.]|r",
                    title = string.format("Самоцветы слотов куклы (%d камн.)", d.slotSockets.gemCount),
                    right = ssSum ~= "" and ssSum or "серверные сокеты",
                    desc = (#detLines > 0) and tconcat(detLines, "\n") or "Серверные самоцветы, вставленные в слоты экипировки (ASMSG_SSOCK_MAP).",
                }
            end
            if (d.gear.gemCount or 0) > 0 then
                local gSum = SummarizeModBucket(d.gear.gemFlat)
                if gSum ~= "" then
                    out[#out + 1] = {
                        tag = "|cff38bdf8[Сокеты]|r",
                        title = string.format("Все самоцветы и бонусы цвета (%d камн.)", d.gear.gemCount),
                        right = gSum,
                        desc = "Суммарные плоские характеристики от всех вставленных самоцветов и активных бонусов за цвет гнезд.",
                    }
                end
            end
            for _, st in ipairs(d.gear.sets or {}) do
                local sum = SummarizeModBucket(st.mods, st.convs)
                out[#out + 1] = {
                    tag = st.isProc and "|cfffbbf24[Прок сета]|r" or "|cffa855f7[Комплект]|r",
                    title = string.format("%s (%dТ)", st.name, st.req),
                    right = sum ~= "" and sum or "эффект комплекта",
                    desc = st.desc,
                }
            end
            for _, gp in ipairs(d.gear.procs or {}) do
                local sum = SummarizeModBucket(gp.mods)
                out[#out + 1] = {
                    tag = (gp.kind == "use") and "|cfffb923c[Прожимка]|r" or "|cfffbbf24[Прок шм.]|r",
                    title = gp.itemName,
                    right = sum ~= "" and sum or "боевой эффект",
                    desc = gp.desc,
                }
            end
            for _, sb in ipairs(d.perks.subBonuses or {}) do
                local sum = SummarizeModBucket(sb.mods)
                out[#out + 1] = {
                    tag = "|cff38bdf8[Сет перк.]|r",
                    title = string.format("%s (%d/%d)", sb.name, sb.have, sb.req),
                    right = sum ~= "" and sum or "бонус подкатегории",
                    desc = sb.desc,
                }
            end
            if d.perks.setForge then
                out[#out + 1] = {
                    tag = "|cffa855f7[T11]|r",
                    title = string.format("Сет-ковка ветка #%d (2Т=%d, 4Т=%d)", d.perks.setForge.tree, d.perks.setForge.v2, d.perks.setForge.v4),
                    right = "активный рецепт",
                    desc = "Активная комбинация сет-бонусов Сет-ковки (PRIME_SetForge).",
                }
            end
        end
        if filter == "all" or filter == "guild" then
            for _, gp in ipairs(d.guild.perks or {}) do
                local sum = SummarizeModBucket(gp.mods)
                out[#out + 1] = {
                    tag = "|cffffd200[Гильдия]|r",
                    title = gp.name,
                    right = sum ~= "" and sum or ("ур. гильдии " .. tostring(gp.reqLvl)),
                    desc = gp.desc,
                }
            end
        end
        if filter == "all" or filter == "buffs" then
            for _, bf in ipairs(d.buffs.list or {}) do
                local sum = SummarizeModBucket(bf.mods)
                out[#out + 1] = {
                    tag = "|cff4ade80[Бафф]|r",
                    title = bf.stacks > 1 and (bf.name .. " x" .. bf.stacks) or bf.name,
                    right = sum ~= "" and sum or "активный бафф",
                    desc = bf.desc,
                }
            end
        end
        return out
    end

    local function RefreshStatsWindow(opened)
        if not calcFrame or not calcFrame:IsShown() then return end
        local okC, d = pcall(AP.CollectHeroStatsBreakdown, AP, simState)
        if not okC or type(d) ~= "table" then
            calcFrame.subTitle:SetText("|cffff6060Ошибка расчёта|r")
            calcFrame.bucketsBody:SetText("|cffff6060Ошибка сбора данных:|r\n" .. tostring(d))
            return
        end
        calcFrame._lastData = d
        if simState.diff == nil then AP:EnsureInstanceRank(d.diff.id, opened == true) end

        local pLvl = (type(UnitLevel) == "function" and UnitLevel("player")) or 80
        calcFrame.subTitle:SetText(string.format("|cff94a3b8Ур. %d | Paragon %d | Сложность: %s%s|r",
            pLvl, d.paragon.level or 0, d.diff.color, d.diff.short))

        -- Tab buttons
        local tabMap = {
            { btn = calcFrame.tabSumBtn, key = "summary", panel = calcFrame.pSummary },
            { btn = calcFrame.tabSlotBtn, key = "slots", panel = calcFrame.pSlots },
            { btn = calcFrame.tabPerkBtn, key = "perks", panel = calcFrame.pPerks },
        }
        local totalSources = (d.perks.activeCount or 0) + #(d.talents.list or {}) + #(d.gear.sets or {}) + #(d.gear.procs or {}) + #(d.guild.perks or {}) + #(d.buffs.list or {})
            + ((d.slotSockets and (d.slotSockets.gemCount or 0) > 0) and 1 or 0)
        calcFrame.tabSlotBtn.label:SetText(string.format("Чары слотов (%d/15)", d.slotEnchants.enchantedCount or 0))
        calcFrame.tabPerkBtn.label:SetText(string.format("Перки, Тал., Сеты (%d)", totalSources))
        for _, tm in ipairs(tabMap) do
            local active = (simState.tab == tm.key)
            PS.PaintBtn(tm.btn, active and "gold" or "dark")
            if active then tm.panel:Show() else tm.panel:Hide() end
        end

        -- Tab 1: Summary rows + multiplicative buckets + combat sim controls
        local sumRows = BuildSummaryRows(d)
        for i, row in ipairs(calcFrame.sumRows) do
            local rd = sumRows[i]
            if rd then
                row._rowData = rd
                row.lbl:SetText(rd.title)
                row.nowFs:SetText(rd.nowTxt)
                row.simFs:SetText(rd.simTxt)
                row:Show()
            else
                row._rowData = nil
                row:Hide()
            end
        end
        calcFrame.bucketsBody:SetText(BuildBucketsSummaryText(d))

        -- Difficulty selector buttons
        for idx = 0, 4 do
            local db = calcFrame.diffBtns[idx]
            if db then
                local sel = (d.diff.id == idx)
                PS.PaintBtn(db, sel and "gold" or "dark")
            end
        end
        -- Sim buff checkboxes
        local chkDefs = {
            { chk = calcFrame.chkKings, on = simState.kings, has = d.buffs.hasKings, lbl = "Короли (+10%)" },
            { chk = calcFrame.chkMotW,  on = simState.motw,  has = d.buffs.hasMotW,  lbl = "Лапа (+стат/броня)" },
            { chk = calcFrame.chkMight, on = simState.mightInt, has = (d.isCaster and d.buffs.hasInt or d.buffs.hasMight), lbl = d.isCaster and "Инт (+60)" or "Кулак (+687 АП)" },
            { chk = calcFrame.chkProcs, on = simState.procs, has = false, lbl = "Пик проков (все)" },
        }
        for _, cd in ipairs(chkDefs) do
            PS.StyleCheck(cd.chk._box, cd.chk._mk, cd.on or cd.has)
            if cd.has then
                cd.chk._lbl:SetText("|cff40ff40" .. cd.lbl .. " (есть)|r")
            elseif cd.on then
                cd.chk._lbl:SetText("|cffffffff" .. cd.lbl .. "|r")
            else
                cd.chk._lbl:SetText("|cff94a3b8" .. cd.lbl .. "|r")
            end
        end

        -- Tab 2: Slot Enchants (15 slots)
        local se = d.slotEnchants
        local seParts = {}
        for _, it in ipairs(se.orderedTotals or {}) do
            seParts[#seParts + 1] = it.label .. ": |cff40ff40" .. FmtPct(it.val, true) .. "|r"
        end
        calcFrame.slotHeader:SetText(string.format(
            "Зачаровано: |cffffffff%d / 15|r  |  Макс. 5/5: |cff00ffcc%d|r  |  К прокачке: |cfffbbf24%d|r\nОбщий бонус чар: %s",
            se.enchantedCount or 0, se.maxedCount or 0, se.upgradableCount or 0,
            #seParts > 0 and tconcat(seParts, "  |  ") or "|cff94a3b8нет|r"
        ))
        calcFrame.slotData = se.slots or {}
        if calcFrame.slotSf then calcFrame.slotSf:SetTotal(#calcFrame.slotData, true) end

        -- Tab 3: Perks, Subcategory bonuses, Guild, Buffs
        for _, fb in ipairs(calcFrame.perkFilterBtns) do
            PS.PaintBtn(fb, (simState.perkFilter == fb._fKey) and "green" or "dark")
        end
        calcFrame.perkData = BuildPerkTabEntries(d, simState.perkFilter)
        if calcFrame.perkSf then calcFrame.perkSf:SetTotal(#calcFrame.perkData, true) end
    end

    local function EnsureStatsCalcFrame()
        if calcFrame then return calcFrame end
        local f = CreateFrame("Frame", "AP_StatsCalcFrame", UIParent)
        f:SetSize(792, 526)
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
        f:SetFrameStrata("DIALOG")
        f:SetToplevel(true)
        f:SetFrameLevel(30)
        f:SetMovable(true)
        f:EnableMouse(true)
        f:SetClampedToScreen(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        PS.ApplyWindow(f, 38)
        f:Hide()
        if type(UISpecialFrames) == "table" then
            tinsert(UISpecialFrames, "AP_StatsCalcFrame")
        end

        local title = PS.MakeText(f, "H", 15, "GameFontNormal")
        title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -12)
        title:SetText("|cffffd200Калькулятор статов и множителей|r")

        local subTitle = PS.MakeText(f, "R", 11)
        subTitle:SetPoint("LEFT", title, "RIGHT", 10, 0)
        f.subTitle = subTitle

        local closeBtn = CreateFrame("Button", nil, f)
        closeBtn:SetSize(22, 22)
        closeBtn:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -8)
        PS.StyleClose(closeBtn, 22)
        closeBtn:SetScript("OnClick", function() f:Hide() end)

        local refBtn = PS.MakeBtn(f, 82, 20, "Обновить", "dark")
        refBtn:SetPoint("RIGHT", closeBtn, "LEFT", -6, 0)
        refBtn:SetScript("OnClick", function()
            scanCache.spells = {}
            scanCache.gearSig = nil
            scanCache.slotSocketSig = nil
            scanCache.talentSig = nil
            RequestSlotSocketsSync(true)
            RefreshStatsWindow()
        end)

        -- 3 Tabs
        local t1 = PS.MakeBtn(f, 184, 22, "Сводка и расчёт", "gold")
        PS.StyleTab(t1, "gold")
        t1:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -44)
        local t2 = PS.MakeBtn(f, 184, 22, "Чары слотов (0/15)", "dark")
        PS.StyleTab(t2, "dark")
        t2:SetPoint("LEFT", t1, "RIGHT", 6, 0)
        local t3 = PS.MakeBtn(f, 204, 22, "Перки и Баффы (0)", "dark")
        PS.StyleTab(t3, "dark")
        t3:SetPoint("LEFT", t2, "RIGHT", 6, 0)
        t1:SetScript("OnClick", function() simState.tab = "summary"; RefreshStatsWindow() end)
        t2:SetScript("OnClick", function() simState.tab = "slots"; RefreshStatsWindow() end)
        t3:SetScript("OnClick", function() simState.tab = "perks"; RefreshStatsWindow() end)
        f.tabSumBtn, f.tabSlotBtn, f.tabPerkBtn = t1, t2, t3

        -- Panel 1: Summary & Combat Simulator (772 x 444)
        local p1 = CreateFrame("Frame", nil, f)
        p1:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -72)
        p1:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 10)
        f.pSummary = p1

        local leftCard = CreateFrame("Frame", nil, p1)
        leftCard:SetSize(388, 346)
        leftCard:SetPoint("TOPLEFT", p1, "TOPLEFT", 0, 0)
        PS.StyleBox(leftCard, 0.50, false)
        local lHdr = PS.MakeText(leftCard, "H", 12.5, "GameFontNormal")
        lHdr:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 10, -8)
        lHdr:SetText("|cffffd200Характеристики|r |cff64748b(навести)|r")
        local lColNow = PS.MakeText(leftCard, "B", 10.5)
        lColNow:SetPoint("TOPRIGHT", leftCard, "TOPRIGHT", -148, -9)
        lColNow:SetText("|cff94a3b8Сейчас|r")
        local lColSim = PS.MakeText(leftCard, "B", 10.5)
        lColSim:SetPoint("TOPRIGHT", leftCard, "TOPRIGHT", -10, -9)
        lColSim:SetText("|cff40ff40В бою|r")
        MakeDivider(leftCard, -26)

        f.sumRows = {}
        for i = 1, 14 do
            local r = CreateFrame("Button", nil, leftCard)
            r:SetSize(372, 21)
            r:SetPoint("TOPLEFT", leftCard, "TOPLEFT", 8, -28 - (i - 1) * 22)
            local bg = r:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetTexture("Interface\\Buttons\\WHITE8X8")
            bg:SetVertexColor(0.06, 0.07, 0.10, (i % 2 == 1) and 0.34 or 0.12)
            local hl = r:CreateTexture(nil, "HIGHLIGHT")
            hl:SetAllPoints()
            hl:SetTexture("Interface\\Buttons\\WHITE8X8")
            hl:SetVertexColor(0.88, 0.74, 0.36, 0.14)
            local lbl = PS.MakeText(r, "R", 11)
            lbl:SetPoint("LEFT", r, "LEFT", 6, 0)
            lbl:SetWidth(134)
            lbl:SetJustifyH("LEFT")
            lbl:SetTextColor(0.90, 0.92, 0.96)
            local nowFs = PS.MakeText(r, "B", 11)
            nowFs:SetPoint("RIGHT", r, "RIGHT", -140, 0)
            nowFs:SetWidth(84)
            nowFs:SetJustifyH("RIGHT")
            nowFs:SetTextColor(1, 1, 1)
            local simFs = PS.MakeText(r, "B", 11)
            simFs:SetPoint("RIGHT", r, "RIGHT", -6, 0)
            simFs:SetWidth(132)
            simFs:SetJustifyH("RIGHT")
            r.lbl, r.nowFs, r.simFs = lbl, nowFs, simFs
            r:SetScript("OnEnter", function(self) ShowStatRowTooltip(self) end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            f.sumRows[i] = r
        end

        local rightCard = CreateFrame("Frame", nil, p1)
        rightCard:SetSize(376, 346)
        rightCard:SetPoint("TOPLEFT", leftCard, "TOPRIGHT", 8, 0)
        PS.StyleBox(rightCard, 0.50, false)
        local rHdr = PS.MakeText(rightCard, "H", 12.5, "GameFontNormal")
        rHdr:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 10, -8)
        rHdr:SetText("|cffffd200Корзины перемножения и бой|r")
        MakeDivider(rightCard, -26)
        local bBody = PS.MakeText(rightCard, "R", 10.5)
        if bBody.SetSpacing then bBody:SetSpacing(1.5) end
        bBody:SetPoint("TOPLEFT", rightCard, "TOPLEFT", 10, -32)
        bBody:SetPoint("BOTTOMRIGHT", rightCard, "BOTTOMRIGHT", -10, 8)
        bBody:SetJustifyH("LEFT")
        bBody:SetJustifyV("TOP")
        f.bucketsBody = bBody

        -- Bottom Combat Simulator Card (772 x 90)
        local simCard = CreateFrame("Frame", nil, p1)
        simCard:SetSize(772, 90)
        simCard:SetPoint("TOPLEFT", leftCard, "BOTTOMLEFT", 0, -8)
        PS.StyleBox(simCard, 0.54, false)

        local sHdr = PS.MakeText(simCard, "H", 12, "GameFontNormal")
        sHdr:SetPoint("TOPLEFT", simCard, "TOPLEFT", 10, -8)
        sHdr:SetText("|cffffd200Симулятор боя - сложность инста и баффы:|r")

        f.diffBtns = {}
        local dx = 10
        for idx = 0, 4 do
            local def = DIFF_MODS[idx]
            local b = PS.MakeBtn(simCard, 96, 20, def.short, "dark")
            b:SetPoint("TOPLEFT", simCard, "TOPLEFT", dx, -29)
            b:SetScript("OnClick", function() simState.diff = idx; RefreshStatsWindow() end)
            b:SetScript("OnEnter", function(self)
                local def = AP.Rules.Difficulty(idx, AP.instanceRank, select(2, UnitClass("player")))
                GameTooltip:SetOwner(self, "ANCHOR_TOP")
                GameTooltip:SetText(def.color .. def.name .. "|r")
                GameTooltip:AddLine(string.format("Ваш урон %g%% | Получаемое лечение %g%% | Броня %g%% | Укл/пар/бл %g п. п.",
                    def.dmg, def.heal, def.armor, def.avoid), 0.9, 0.9, 0.9, true)
                GameTooltip:AddLine(string.format("Бонус сложности к здоровью врагов x%g", def.mobHp), 0.78, 0.85, 0.95, true)
                if def.id > 0 then
                    local forge = AP.lootForgeEnabled and AP:GetLootForgeHint(idx)
                    if forge then GameTooltip:AddLine(forge, 1, 0.83, 0.45, true) end
                    GameTooltip:AddLine("Карта и сила группы могут отдельно менять здоровье. У волн и ключей свои правила.", 0.78, 0.85, 0.95, true)
                    if def.classDR > 0 then
                        GameTooltip:AddLine("Ваш класс получает на " .. def.classDR .. "% меньше урона от существ.", 0.78, 0.85, 0.95, true)
                    end
                end
                GameTooltip:Show()
            end)
            b:SetScript("OnLeave", function() GameTooltip:Hide() end)
            if AP.lootForgeEnabled then AP:BindDifficultyTip(b, idx) end
            f.diffBtns[idx] = b
            dx = dx + 102
        end

        local resetSimBtn = PS.MakeBtn(simCard, 96, 20, "Сбросить", "dark")
        resetSimBtn:SetPoint("TOPRIGHT", simCard, "TOPRIGHT", -10, -29)
        resetSimBtn:SetScript("OnClick", function()
            simState.diff = nil
            simState.kings = false
            simState.motw = false
            simState.mightInt = false
            simState.procs = false
            RefreshStatsWindow()
        end)

        local function MakeSimCheck(x, w, key, label)
            local btn = CreateFrame("Button", nil, simCard)
            btn:SetSize(w, 22)
            btn:SetPoint("TOPLEFT", simCard, "TOPLEFT", x, -59)
            local bx = CreateFrame("Frame", nil, btn)
            bx:SetSize(15, 15)
            bx:SetPoint("LEFT", btn, "LEFT", 0, 0)
            PS.StyleBox(bx, 0.6, false)
            local mk = PS.MakeText(bx, "B", 10.5, "GameFontNormalSmall")
            mk:SetPoint("CENTER", 0, 0)
            local lb = PS.MakeText(btn, "R", 11)
            lb:SetPoint("LEFT", bx, "RIGHT", 5, 0)
            lb:SetText(label)
            btn._box, btn._mk, btn._lbl = bx, mk, lb
            btn:SetScript("OnClick", function()
                simState[key] = not simState[key]
                RefreshStatsWindow()
            end)
            return btn
        end
        f.chkKings = MakeSimCheck(10, 180, "kings", "Короли (+10%)")
        f.chkMotW  = MakeSimCheck(196, 186, "motw", "Лапа (+стат/броня)")
        f.chkMight = MakeSimCheck(388, 180, "mightInt", "Кулак/Инт")
        f.chkProcs = MakeSimCheck(576, 186, "procs", "Пик проков (все)")
        f.chkProcs:SetScript("OnEnter", function(self)
            local d = calcFrame and calcFrame._lastData
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText("|cffffd200Пик проков и прожимок в бою|r")
            GameTooltip:AddLine("Включает одновременно все боевые проки от Перков, Талантов, Комплектов, Тринек и Прожимок.", 0.9, 0.9, 0.9, true)
            if d then
                local pSum = SummarizeModBucket(d.allProcPct)
                local fSum = SummarizeModBucket(d.allProcFlat)
                if pSum ~= "" then GameTooltip:AddLine("Процентные проки: |cff40ff40" .. pSum .. "|r", 0.85, 0.9, 0.95, true) end
                if fSum ~= "" then GameTooltip:AddLine("Плоские проки (шмот/тал.): |cff38bdf8" .. fSum .. "|r", 0.85, 0.9, 0.95, true) end
            end
            GameTooltip:Show()
        end)
        f.chkProcs:SetScript("OnLeave", function() GameTooltip:Hide() end)

        -- Panel 2: Slot Enchants (15 slots)
        local p2 = CreateFrame("Frame", nil, f)
        p2:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -72)
        p2:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 10)
        p2:Hide()
        f.pSlots = p2

        local sTop = CreateFrame("Frame", nil, p2)
        sTop:SetSize(772, 46)
        sTop:SetPoint("TOPLEFT", p2, "TOPLEFT", 0, 0)
        PS.StyleBox(sTop, 0.50, false)
        local sTopFs = PS.MakeText(sTop, "R", 11)
        if sTopFs.SetSpacing then sTopFs:SetSpacing(3) end
        sTopFs:SetPoint("TOPLEFT", sTop, "TOPLEFT", 10, -7)
        sTopFs:SetPoint("RIGHT", sTop, "RIGHT", -10, 0)
        sTopFs:SetJustifyH("LEFT")
        f.slotHeader = sTopFs

        local sList = CreateFrame("Frame", nil, p2)
        sList:SetPoint("TOPLEFT", sTop, "BOTTOMLEFT", 0, -6)
        sList:SetPoint("BOTTOMRIGHT", p2, "BOTTOMRIGHT", 0, 0)
        PS.StyleBox(sList, 0.45, false)
        local slotRows = {}
        local slotVis = 15
        local slotRowH = 25
        local slotSf = PS.AttachScroll(sList, slotVis * slotRowH, slotRowH, slotVis, function(ofs)
            local data = f.slotData or {}
            for i = 1, slotVis do
                local it = data[ofs + i]
                local r = slotRows[i]
                if it then
                    r._it = it
                    if it.enchIcon and it.enchIcon ~= "" then
                        r.ic:SetTexture(it.enchIcon)
                        r.ic:Show()
                    else
                        r.ic:Hide()
                    end
                    r.slFs:SetText("|cffffd200" .. it.slotName .. "|r")
                    if it.enchName then
                        local lc = (it.level >= 5) and "|cff00ffcc" or "|cfffbbf24"
                        r.enFs:SetText(it.enchName .. " " .. lc .. "[" .. it.level .. "/5]|r")
                    else
                        r.enFs:SetText("|cff64748bнет чары|r")
                    end
                    r.efFs:SetText(it.effText ~= "" and ("|cff40ff40" .. it.effText .. "|r") or "")
                    r.eqFs:SetText(it.eqName and ("|cffcbd5e1" .. it.eqName .. "|r") or "|cff64748b(пусто)|r")
                    r:Show()
                else
                    r._it = nil
                    r:Hide()
                end
            end
        end)
        slotSf:SetPoint("TOPLEFT", sList, "TOPLEFT", 4, -4)
        slotSf:SetPoint("BOTTOMRIGHT", sList, "BOTTOMRIGHT", -4, 4)
        f.slotSf = slotSf

        for i = 1, slotVis do
            local r = CreateFrame("Button", nil, slotSf)
            r:SetHeight(slotRowH - 2)
            r:SetPoint("TOPLEFT", slotSf, "TOPLEFT", 0, -(i - 1) * slotRowH)
            r:SetPoint("TOPRIGHT", slotSf, "TOPRIGHT", -16, -(i - 1) * slotRowH)
            PS.StyleScrollRow(r, (i % 2) == 1)
            local ic = r:CreateTexture(nil, "ARTWORK")
            ic:SetSize(16, 16)
            ic:SetPoint("LEFT", r, "LEFT", 5, 0)
            ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            ic:Hide()
            local slFs = PS.MakeText(r, "B", 11)
            slFs:SetPoint("LEFT", ic, "RIGHT", 6, 0)
            slFs:SetWidth(94)
            slFs:SetJustifyH("LEFT")
            local enFs = PS.MakeText(r, "R", 11)
            enFs:SetPoint("LEFT", slFs, "RIGHT", 6, 0)
            enFs:SetWidth(232)
            enFs:SetJustifyH("LEFT")
            local efFs = PS.MakeText(r, "R", 10.5)
            efFs:SetPoint("LEFT", enFs, "RIGHT", 6, 0)
            efFs:SetWidth(196)
            efFs:SetJustifyH("LEFT")
            local eqFs = PS.MakeText(r, "R", 10.5)
            eqFs:SetPoint("LEFT", efFs, "RIGHT", 6, 0)
            eqFs:SetPoint("RIGHT", r, "RIGHT", -6, 0)
            eqFs:SetJustifyH("RIGHT")
            r.ic, r.slFs, r.enFs, r.efFs, r.eqFs = ic, slFs, enFs, efFs, eqFs
            r:SetScript("OnEnter", function(self)
                local it = self._it
                if not it then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("|cffffd200" .. it.slotName .. "|r")
                if it.enchName then
                    GameTooltip:AddDoubleLine("Чара слота: " .. it.enchName, "Ур. " .. tostring(it.level) .. "/5", 0.4, 1, 0.4, 0.25, 0.9, 1)
                    if it.effText ~= "" then GameTooltip:AddLine(it.effText, 0.9, 0.9, 0.9, true) end
                else
                    GameTooltip:AddLine("На слоте нет серверного зачарования.", 0.6, 0.65, 0.72)
                end
                GameTooltip:AddLine("Вещь: " .. (it.eqName or "слот пуст (чара слота работает и без вещи!)"), 0.85, 0.88, 0.94, true)
                local lastD = calcFrame and calcFrame._lastData
                local sGems = lastD and lastD.slotSockets and lastD.slotSockets.bySlot and lastD.slotSockets.bySlot[it.slot0]
                if type(sGems) == "table" and #sGems > 0 then
                    for _, sg in ipairs(sGems) do
                        local stLbl = (sg.isMeta and not sg.active) and " |cffff6060(ВЫКЛ)|r" or ""
                        local gLine = "Самоцвет слота: |cff38bdf8" .. tostring(sg.name) .. "|r" .. stLbl
                        if sg.desc and sg.desc ~= "" then gLine = gLine .. " (" .. sg.desc .. ")" end
                        GameTooltip:AddLine(gLine, 0.80, 0.92, 1.0, true)
                    end
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            slotRows[i] = r
        end

        -- Panel 3: Perks, Subcategory bonuses, Guild, Buffs
        local p3 = CreateFrame("Frame", nil, f)
        p3:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -72)
        p3:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -10, 10)
        p3:Hide()
        f.pPerks = p3

        local flDefs = {
            { key = "all",     lbl = "Все",         w = 62 },
            { key = "perks",   lbl = "Перки",       w = 82 },
            { key = "talents", lbl = "Таланты",     w = 92 },
            { key = "subs",    lbl = "Сеты/Сокеты", w = 114 },
            { key = "guild",   lbl = "Гильдия",     w = 86 },
            { key = "buffs",   lbl = "Баффы",       w = 82 },
        }
        f.perkFilterBtns = {}
        local fx = 0
        for _, fd in ipairs(flDefs) do
            local fb = PS.MakeBtn(p3, fd.w, 22, fd.lbl, "dark")
            fb:SetPoint("TOPLEFT", p3, "TOPLEFT", fx, 0)
            fb._fKey = fd.key
            fb:SetScript("OnClick", function() simState.perkFilter = fd.key; RefreshStatsWindow() end)
            f.perkFilterBtns[#f.perkFilterBtns + 1] = fb
            fx = fx + fd.w + 6
        end

        local pkList = CreateFrame("Frame", nil, p3)
        pkList:SetPoint("TOPLEFT", p3, "TOPLEFT", 0, -28)
        pkList:SetPoint("BOTTOMRIGHT", p3, "BOTTOMRIGHT", 0, 0)
        PS.StyleBox(pkList, 0.45, false)
        local perkRows = {}
        local perkVis = 16
        local perkRowH = 25
        local perkSf = PS.AttachScroll(pkList, perkVis * perkRowH, perkRowH, perkVis, function(ofs)
            local data = f.perkData or {}
            for i = 1, perkVis do
                local it = data[ofs + i]
                local r = perkRows[i]
                if it then
                    r._it = it
                    r.tagFs:SetText(it.tag)
                    r.nmFs:SetText("|cffffffff" .. tostring(it.title) .. "|r")
                    r.rtFs:SetText("|cff94a3b8" .. tostring(it.right) .. "|r")
                    r:Show()
                else
                    r._it = nil
                    r:Hide()
                end
            end
        end)
        perkSf:SetPoint("TOPLEFT", pkList, "TOPLEFT", 4, -4)
        perkSf:SetPoint("BOTTOMRIGHT", pkList, "BOTTOMRIGHT", -4, 4)
        f.perkSf = perkSf

        for i = 1, perkVis do
            local r = CreateFrame("Button", nil, perkSf)
            r:SetHeight(perkRowH - 2)
            r:SetPoint("TOPLEFT", perkSf, "TOPLEFT", 0, -(i - 1) * perkRowH)
            r:SetPoint("TOPRIGHT", perkSf, "TOPRIGHT", -16, -(i - 1) * perkRowH)
            PS.StyleScrollRow(r, (i % 2) == 1)
            local tagFs = PS.MakeText(r, "B", 10.5)
            tagFs:SetPoint("LEFT", r, "LEFT", 6, 0)
            tagFs:SetWidth(76)
            tagFs:SetJustifyH("LEFT")
            local nmFs = PS.MakeText(r, "R", 11)
            nmFs:SetPoint("LEFT", tagFs, "RIGHT", 4, 0)
            nmFs:SetWidth(280)
            nmFs:SetJustifyH("LEFT")
            local rtFs = PS.MakeText(r, "R", 10.5)
            rtFs:SetPoint("LEFT", nmFs, "RIGHT", 8, 0)
            rtFs:SetPoint("RIGHT", r, "RIGHT", -6, 0)
            rtFs:SetJustifyH("RIGHT")
            r.tagFs, r.nmFs, r.rtFs = tagFs, nmFs, rtFs
            r:SetScript("OnEnter", function(self)
                local it = self._it
                if not it then return end
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText("|cffffd200" .. tostring(it.title) .. "|r")
                if it.desc and it.desc ~= "" then
                    GameTooltip:AddLine(it.desc, 0.9, 0.9, 0.9, true)
                end
                GameTooltip:Show()
            end)
            r:SetScript("OnLeave", function() GameTooltip:Hide() end)
            perkRows[i] = r
        end

        calcFrame = f
        return f
    end

    function AP:OpenStatsCalc(tabKey)
        local f = EnsureStatsCalcFrame()
        if tabKey == "summary" or tabKey == "slots" or tabKey == "perks" then
            simState.tab = tabKey
        end
        if not slotSocketsState.loaded then
            RequestSlotSocketsSync(false)
        end
        f:Show()
        if type(f.Raise) == "function" then pcall(f.Raise, f) end
        RefreshStatsWindow(true)
        return f
    end

    function AP:ToggleStatsCalc(tabKey)
        if calcFrame and calcFrame:IsShown() and (not tabKey or simState.tab == tabKey) then
            calcFrame:Hide()
            return false
        end
        AP:OpenStatsCalc(tabKey)
        return true
    end

    -- Refresh live if open when stats, equipment, talents, sockets, or buffs change
    local stEv = CreateFrame("Frame")
    stEv:RegisterEvent("UNIT_AURA")
    stEv:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    stEv:RegisterEvent("UNIT_STATS")
    stEv:RegisterEvent("PLAYER_TALENT_UPDATE")
    stEv:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
    stEv:RegisterEvent("SOCKET_INFO_SUCCESS")
    stEv:SetScript("OnEvent", function(_, ev, unit)
        if (ev == "UNIT_AURA" or ev == "UNIT_STATS") and unit ~= "player" then return end
        if ev == "UNIT_AURA" and not (calcFrame and calcFrame:IsShown()) then return end
        if ev == "PLAYER_EQUIPMENT_CHANGED" or ev == "SOCKET_INFO_SUCCESS" then
            scanCache.gearSig = nil
        elseif ev == "PLAYER_TALENT_UPDATE" or ev == "ACTIVE_TALENT_GROUP_CHANGED" then
            scanCache.talentSig = nil
        end
        if calcFrame and calcFrame:IsShown() then
            AfterOnce(0.18, RefreshStatsWindow, "ap_stats_calc_ref")
        end
    end)

    AP:RegisterCallback("XP_MODIFIERS_UPDATED", function()
        if calcFrame and calcFrame:IsShown() then
            AfterOnce(0.18, RefreshStatsWindow, "ap_stats_calc_ref")
        end
    end)
    STATS.Refresh = RefreshStatsWindow
end
