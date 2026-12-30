-- Shared projection API. Percentages describe complete tiers, never XP progress.
local AP = _G.AttuneParser or {}
_G.AttuneParser = AP
AP.GAINS_API = 2
local H = AP.Data and AP.Data.hardmode
local floor, max = math.floor, math.max
local caster = {5, 6, 32, 36, 43}
local physical = {38, 4, 3, 32, 36, 37, 44}
local fallback = {7, 32, 36, 31}
-- Hardmode ATTIER_1223. Only melee weapons have a minimum by quality.
local meleeBasePct = { [3]=90, [4]=100, [5]=110, [6]=110 }
local function choose(id, pool)
    -- Multiply the halves separately. Lua 5.1 doubles lose low bits for large IDs.
    local mul = 2246822519
    local h = ((id % 65536) * mul + floor(id / 65536) * (mul % 65536) * 65536 + 3266489917) % 4294967296
    return pool[floor(h / 8192) % #pool + 1]
end

local function supported(t)
    return t == 0 or t == 1 or (t >= 3 and t <= 7) or (t >= 12 and t <= 39 and t ~= 35)
        or (t >= 43 and t <= 48) or t == 1000
end

local function delta(v, to, from)
    if v < 0 then return -floor((-v * to + 50) / 100) + floor((-v * from + 50) / 100) end
    return floor((v * to + 50) / 100) - floor((v * from + 50) / 100)
end

local function add(out, t, n)
    if out and n ~= 0 then out[t] = (out[t] or 0) + n end
    return (t == 1 or t == 1000) and 0 or n
end

local function effects(id, s, to, from, out)
    local list = H and H.effects[s]
    if not list then return nil end
    local factor = s < 0 and H.factor[id]
    if s < 0 and not factor then return nil end
    local total = 0
    for i = 1, #list, 2 do
        local v = list[i + 1]
        if factor then v = floor(v * factor / 10000) end
        total = total + add(out, list[i], delta(v, to, from))
    end
    return total
end

-- Returns lower bound, upper bound and uncertainty for ONE drop. The breakdown
-- contains only known lines (including armor and direct HP in their own fields).
function AP:ProjectGain(id, suffix, to, from, out, knownSuffix)
    from = from or 0
    if not to or to <= from then return 0, 0 end
    local r = AP.ParseItemRecord(id)
    if not r or not r.stats then return 0, 0, "missing" end
    local hm = H and AP.Data.Items[id]
    if hm and H.blocked[id] then return 0, 0 end
    local melee = r.cls == 2 and (r.inv == 13 or r.inv == 17 or r.inv == 21 or r.inv == 22)
    if hm and (melee or H.fallback[id]) then
        local pool = fallback
        local base = delta(max(1, r.ilvl), (melee and meleeBasePct[r.quality]) or 80, 0)
        if melee then
            pool = (r.stats[5] or r.stats[45]) and caster or physical
            for t, v in pairs(r.stats) do
                if t ~= 35 and t ~= 45 then base = max(base, v) end
            end
        end
        local n = max(1, delta(base, to, 0)) - (from > 0 and max(1, delta(base, from, 0)) or 0)
        add(out, choose(id, pool), n)
        return n, n
    end

    -- A live drop outside the shipped roll tables can still have an observed
    -- tooltip. Its lines already include the roll. Never apply the effect twice.
    local observed
    if suffix and suffix ~= 0 and not (hm and H.group[id]) and AP.GetSeenSuffix then
        observed = AP.GetSeenSuffix(id, suffix)
    end
    local total = 0
    for t, v in pairs(observed and observed.stats or r.stats) do
        if supported(t) then total = total + add(out, t, delta(v, to, from)) end
    end
    add(out, 1000, delta(r.armor or 0, to, from))
    if hm and H.block[id] then total = total + add(out, 48, delta(H.block[id], to, from)) end
    if observed then return total, total, "observed" end
    if not hm and not r.statsKnown then return total, total, "missing" end
    if suffix and suffix ~= 0 then
        local extra = effects(id, suffix, to, from, out)
        if not extra then return total, total, "missing" end
        local legacy = from > 0 and AP.Data.suffixRevision and AP.Data.suffixRevision[id]
        return total + extra, total + extra, legacy and "legacy" or nil
    end
    if knownSuffix or not r.hasRandomSuffix then return total, total end
    local rolls = hm and H.rolls[H.group[id]]
    if not rolls then return total, total, "missing" end
    local lo, hi
    for i = 1, #rolls do
        local extra = effects(id, rolls[i], to, from)
        if not extra then return total, total, "missing" end
        if not lo or extra < lo then lo = extra end
        if not hi or extra > hi then hi = extra end
    end
    return total + lo, total + hi, "roll"
end

-- For a mixed catalogue row the cheapest roll may already be finished.
-- Fixed lines are guaranteed only up to the most advanced variant.
function AP:ZoneItemGains(id, suffix, cap, from, step, variants, breakdown)
    local tiers = variants and variants.tiers
    if not tiers then
        local low, high, why = self:ProjectGain(id, suffix, cap, from, breakdown)
        local nextLow, nextHigh = self:ProjectGain(id, suffix, from + step, from)
        return low, high, why, nextLow, nextHigh
    end
    if breakdown then
        self:ProjectGain(id, 0, cap, self.TIER_PCT[variants.highest] or 0, breakdown, true)
    end
    local low, high, nextLow, nextHigh, reason = nil, nil, nil, nil, "roll"
    for s, tier in pairs(tiers) do
        local already = self.TIER_PCT[tier] or 0
        local gain, _, why = self:ProjectGain(id, s, cap, already, nil, true)
        local immediate = self:ProjectGain(id, s, self.TIER_PCT[tier+1] or cap, already, nil, true)
        if why == "missing" or (why == "legacy" and reason ~= "missing") then reason = why end
        low, high = math.min(low or gain, gain), max(high or gain, gain)
        nextLow, nextHigh = math.min(nextLow or immediate, immediate), max(nextHigh or immediate, immediate)
    end
    return low, high, reason, nextLow, nextHigh
end

function AP:GainNow(info)
    local from = info.curPct or 0
    return self:ProjectGain(info.itemId, info.sfx or info.randProp, from + (info.gainNowPct or 0), from)
end

function AP.GainText(lo, hi, formatValue)
    if lo == nil then return "..." end
    local fmt = formatValue or tostring
    if hi and hi ~= lo then return fmt(lo) .. "-" .. fmt(hi) end
    return fmt(lo)
end

-- These restrictions are not in the 3.3.5 item link. Only exclude on positive
-- evidence. The client can expose incomplete skill / reputation data at login.
local races = { Human=1, Orc=2, Dwarf=4, NightElf=8, Scourge=16, Tauren=32,
    Gnome=64, Troll=128, BloodElf=512, Draenei=1024 }
local professions = { [202]=4036, [755]=25229, [356]=7620, [171]=2259, [165]=2108,
    [197]=3908, [164]=2018, [182]=2366, [186]=2575 }
local function hasSkill(id, rank)
    if not GetNumSkillLines or not GetSkillLineInfo or not GetSpellInfo then return end
    local name = GetSpellInfo(professions[id])
    local count = GetNumSkillLines()
    if not name or not count or count == 0 then return end
    local complete = true
    for i = 1, count do
        local skill, header, expanded, value = GetSkillLineInfo(i)
        if header and not expanded then complete = false end
        if not header and skill == name and value then return value >= rank end
    end
    if complete then return false end
end

function AP.HeroRestriction(r)
    if not H then return end
    if UnitLevel and r.req > 0 then
        local level = UnitLevel("player")
        if level and level > 0 and level < r.req then return "level" end
    end
    local req = H.requires[r.id]
    if not req then return end
    if UnitRace then
        local _, race = UnitRace("player")
        local bit = races[race]
        if bit and floor(req[1] / bit) % 2 == 0 then return "race" end
    end
    if req[2] > 0 and hasSkill(req[2], req[3]) == false then return "skill" end
    if req[4] > 0 and IsSpellKnown and not IsSpellKnown(req[4]) then return "spell" end
    if req[5] > 0 and GetFactionInfoByID then
        local _, _, standing = GetFactionInfoByID(req[5])
        if standing and standing <= req[6] then return "reputation" end
    end
end


-- Merge eligible drops by identity, not by entrance or source.
function AP.NewDropSummary()
    return { seen={}, total=0, new=0, done=0, forge=0, low=0, high=0 }
end

function AP.AddUniqueDrops(summary, zone)
    if not zone.members or zone.progressReady == false then summary.pending = true end
    for _, m in ipairs(zone.members or {}) do
        local key = m.sfx == 0 and m.id or (m.id .. ":" .. m.sfx)
        if not summary.seen[key] then
            summary.seen[key] = true
            summary.total = summary.total + 1
            if m.tier >= 3 then summary.done = summary.done + 1
            elseif m.tier < 0 then summary.new = summary.new + 1
            else summary.forge = summary.forge + 1 end
            summary.low = summary.low + m.remStats
            summary.high = summary.high + m.high
        end
    end
end

function AP.ItemGainText(item, fmt)
    if item.uncertainty == "missing" then return "Нет данных" end
    if item.uncertainty == "legacy" then return "Старая метка?" end
    local low = item.remainStats
    return (low > 0 and "+" or "") .. AP.GainText(low, item.high, fmt)
end

function AP.FilteredGainText(items, ready)
    if ready == false then return "Загрузка..." end
    local low, high = 0, 0
    for _, item in ipairs(items) do
        low = low + item.remainStats
        high = high + item.high
    end
    return (low < 0 and "" or "+") .. AP.GainText(low, high, AP.FormatStatValue)
end

local function ZoneSourceLabel(src)
    local name = src.name ~= "" and src.name
    if src.st == 4 then return "Задание: " .. (name or ("#" .. src.smp)) end
    if not name then return nil end
    local chance = src.chance and src.chance > 0 and (" (" .. AP.FormatChance(src.chance) .. ")") or ""
    return name .. chance
end

function AP:ZoneSourceText(eid, topId)
    for _, src in ipairs(self:GetItemSources(eid).list) do
        if src.zoneId == topId then
            local label = ZoneSourceLabel(src)
            if label then return label end
        end
    end
    return "В Атласе без указания источника в этой зоне"
end

-- Keep only client aliases of known base items. New server-only items live on their zone member.
local aliases = {}
function AP.RememberZoneItemName(eid, name)
    if not name or name == "" or name:find("^Item_%d+$") or not AP.Data.Items[eid] then return end
    local alias = (name ~= AP.ParseItemRecord(eid).name) and name or nil
    if aliases[eid] == alias then return end
    aliases[eid] = alias
    AP._aliasEpoch = (AP._aliasEpoch or 0) + 1
end

function AP.ZoneItemName(member, fallback)
    local eid, sfx = member.id, member.sfx
    local seen = sfx and sfx ~= 0 and AP.GetSeenSuffix(eid, sfx)
    if seen and seen.name then return seen.name end
    if not AP.Data.Items[eid] and not member.clientName and GetItemInfo then
        member.clientName = GetItemInfo(eid)
    end
    return aliases[eid] or member.clientName or fallback
end

-- One record per catalogue entry, independent of the number of queries or suffixes.
-- Index labels by zone without retaining the detailed tooltip records for the whole atlas.
local searchIndex = {}
function AP.ResetZoneSearch(eid)
    if eid then searchIndex[eid] = nil else searchIndex = {} end
end

function AP.ZoneItemMatches(member, topId, tag, query)
    local eid = member.id
    local index = searchIndex[eid]
    if not index then
        index = { name = AP.NormWords(AP.ParseItemRecord(eid).name or "") }
        for _, src in ipairs(AP:GetItemSources(eid, true).list) do
            local zoneId = src.zoneId
            if zoneId and zoneId > 0 and not index[zoneId] then
                local label = ZoneSourceLabel(src)
                if label then index[zoneId] = AP.NormWords(label) end
            end
        end
        if AP.Data.Items[eid] or AP.serverItemSources[eid] then searchIndex[eid] = index end
    end
    if index.name:find(query, 1, true) or (index[topId] and index[topId]:find(query, 1, true)) then return true end
    local alias = AP.ZoneItemName(member)
    if alias and AP.NormWords(alias):find(query, 1, true) then return true end
    return tag and tag ~= "" and AP.NormWords(tag):find(query, 1, true) ~= nil
end

-- Client lookups can start item queries. Resolve links and icons only for visible rows.
function AP.FillZoneItemRow(row)
    row.srcText = row.srcText or AP:ZoneSourceText(row.id, row.zoneId)
    local ref = row.sfx ~= 0 and row.link or row.id
    local name, link, quality, ilvl, _, _, _, _, _, icon = GetItemInfo(ref)
    local known = name and name ~= "" and not name:find("^Item_%d+$")
    if known then
        row.name = name
        if row.sfx == 0 then AP.RememberZoneItemName(row.id, name) end
    end
    row.link = link or row.link
    row.icon = icon or row.icon
    row.quality = quality or row.quality
    if row.ilvl == 0 then row.ilvl = ilvl or 0 end
end

function AP.ZoneItemRow(member, topId, cat, diffTag)
    local eid, sfx, tier = member.id, member.sfx, member.tier
    local rec = AP.ParseItemRecord(eid)
    local pct = AP.TIER_PCT[tier] or 0
    local variants, variantText = member.variants
    if variants and variants.tiers then
        variantText = tier < 0 and ("Метки " .. variants.learned .. "/" .. variants.total)
            or ("Титан " .. variants.complete .. "/" .. variants.total)
    end
    return {
        variants = variants, variantText = variantText,
        id = eid, sfx = sfx, zoneId = topId, diffMask = member.diffMask, diffTag = diffTag,
        name = AP.ZoneItemName(member, rec.name ~= "" and rec.name) or ("Предмет #" .. eid),
        link = sfx ~= 0 and ("item:" .. eid .. ":0:0:0:0:0:" .. sfx .. ":0:80") or ("item:" .. eid),
        quality = rec.quality or 4, ilvl = rec.ilvl or 0, isRand = rec.hasRandomSuffix == true,
        cat = cat, doneTier = tier, curPct = pct, remainPct = (AP.TIER_PCT[3] or 90) - pct,
        coreStats = rec.coreSum, remainStats = member.remStats, high = member.high, uncertainty = member.uncertainty,
    }
end
