-- Pure calculations shared by the standalone journal and TalorianTP.
local AP = _G.AttuneParser
local R = {}
AP.Rules = R
local floor, min, max = math.floor, math.min, math.max

-- Hardmode custom_autosell.cpp. Only gray items can be sold while worn.
-- White and legendary quality flags are legacy bits. Preserve them on edits.
R.RecycleBits = { [1]=true, [4]=true, [8]=true, [16]=true, [64]=true, [128]=true, [256]=true }
function R.RecycleActions(mask, sources, includeWorn)
    local has = AP.HasBitMask
    local bags = has(sources, 2)
    local gray = has(mask, 1)
    local sellWorn = includeWorn and gray and has(sources, 1)
    local plain = bags and (has(mask, 4) or has(mask, 8) or has(mask, 16))
    local forged = bags and (has(mask, 64) or has(mask, 128) or has(mask, 256))
    return gray and bags, sellWorn, plain, forged
end

-- Hardmode custom_morkel.cpp + MAX(npc_vendor.ExtendedCost), ItemExtendedCost.dbc.
local tokenGroup = {
    MAGE=0, ROGUE=0, DEATHKNIGHT=0, DRUID=0,
    WARRIOR=1, HUNTER=1, SHAMAN=1, WARLOCK=2, PRIEST=2, PALADIN=2,
}
local forgeCost = {
    [232]={25,40,75}, [245]={50,75,150}, [258]={200,225,275},
    [251]={275,300,50}, [264]={75,100,125}, [277]={150,200,250},
}

function R.MorKelPrice(level, slot, class, previous, step)
    local group, prices = tokenGroup[class], forgeCost[level]
    if not group or not prices then return end
    local id, amount, extra, count
    if step == 0 then
        local small = slot == 3 or slot == 10
        if level == 232 then id, amount = 47241, small and 30 or 50
        elseif level == 245 then id, amount, extra = 47241, small and 45 or 75, 47242
        elseif level == 258 then id, amount = 47559 - group, 1
        elseif level == 251 then id, amount = 49426, small and 60 or 95
        elseif previous then id, amount, extra = (level == 264 and 52025 or 52028) + group, 1, previous
        else return end
    else
        amount = prices[step]
        if not amount then return end
        id = 49426
        if level == 258 and step == 3 then extra = 47242
        elseif level == 251 and step < 3 then extra, count = 70000, step == 1 and 25 or 35
        elseif level == 251 or level == 264 or level == 277 then
            id, extra = 70000, (level == 277 and 52028 or 52025) + group
        end
    end
    local cost = {{item=id, count=amount}}
    if extra then cost[2] = {item=extra, count=count or 1} end
    return cost
end

function R.MorKelSteps(absorbed, owned)
    -- Base is tier zero. Absorbed progress survives the loss of the physical item.
    local steps = {}
    for step = max(absorbed or -1, owned or -1) + 1, 3 do steps[#steps+1] = step end
    return steps
end

function R.Progress(done, total)
    if not total or total <= 0 or not done or done <= 0 then return 0 end
    if done >= total then return 100 end
    return min(99, floor(done * 100 / total + 0.5))
end

function R.IsOlder(level, xp, lastLevel, lastXP)
    return level < lastLevel or (level == lastLevel and xp < lastXP)
end

function R.RefreshPace(n, now)
    local elapsed = max(1, now - n.sessionStart)
    n.ratePerHr = n.gainedXP * 3600 / elapsed
    n.etaSec = n.ratePerHr > 0 and max(0, n.nextXP - n.xp) * 3600 / n.ratePerHr or 0
end

-- Hardmode BuildXPTable (the server sends the current bar, never the skipped bars).
function R.RequiredXP(level)
    if level <= 1 then return 50000 end
    local extra = max(0, level - 100)
    local mod = level % 3
    return min(4294967295, 50000 + (level - 1) * 1000 + extra * (extra + 1) * 5
        + (floor(level / 3) * 3 + mod * (mod + 1) / 2 - 1) * 50)
end

-- Hardmode defaults apply only until the live stat definitions arrive.
R.defaultXPPerk = { perPoint = 0.5, cap = 50 }
local inactive = { perPoint = 0, cap = 0 }
function R.ParagonStat(data, id, defs, fallback)
    local def = defs and (defs[id] or inactive) or fallback
    local points = tonumber(data["stat" .. id]) or (type(data.stats) == "table" and tonumber(data.stats[id]) or nil)
    if points then
        points = max(0, points - (tonumber(data["stat" .. id .. "Pending"]) or 0))
        if def and def.cap > 0 then points = min(points, def.cap) end
        if def == inactive then points = 0 end
    end
    return points, def and (points or 0) * def.perPoint, def
end

-- The server counts kills per character and boss. Never infer that counter from local saves.
function R.ParagonKill(px, base, ordinal, inKey)
    if ordinal and ordinal > 10 and not inKey then base = floor(base * 40 / 100) end
    local doubled = base * px.paragonX2Mult
    local difficulty = floor(doubled * (100 + px.paragonDlvlBonus) / 100)
    local perk = difficulty + floor(difficulty * px.paragonPerkPct / 100)
    local zone = floor(perk * px.paragonMapXP / 100)
    local total = floor(zone * (100 + px.paragonVowPct) / 100)
    return { doubled, difficulty, perk, zone, total }
end

function R.TrackXP(n, level, xp, target, now)
    if level < 0 or xp < 0 or target < 0 then return false end
    if n.prevAbs == nil or (n.sessionStart == 0 and n.nextXP == 0) then
        n.sessionStart, n.gainedXP = now, 0
    elseif R.IsOlder(level, xp, n.level, n.prevAbs) then
        return false
    elseif level == n.level then
        n.gainedXP = n.gainedXP + xp - n.prevAbs
    elseif n.nextXP > 0 and (level == n.level + 1 or
        (AP.isHardmode and level <= 20000 and n.nextXP == R.RequiredXP(n.level) and target == R.RequiredXP(level))) then
        n.gainedXP = n.gainedXP + max(0, n.nextXP - n.prevAbs) + xp
        for i = n.level + 1, level - 1 do n.gainedXP = n.gainedXP + R.RequiredXP(i) end
    else
        -- An unknown intervening level cost cannot be inferred from the last bar.
        n.sessionStart, n.gainedXP = now, 0
    end
    n.level, n.xp, n.nextXP, n.prevAbs = level, xp, target, xp
    R.RefreshPace(n, now)
    return true
end

-- Names differ across the raid journal, the gossip menus and saved instances.
-- Only explicit aliases are safe here: "Око" and "Око Вечности" are different raids.
local lockAlias = {
    ["око"] = "крепость бурь", ["око крепость бурь"] = "крепость бурь",
    ["храм ан киража"] = "ан кираж", ["ан кираж 40"] = "ан кираж",
    ["драк тарон"] = "крепость драк тарон", ["залы молний"] = "чертоги молний",
    ["нижняя часть пика черной горы"] = "пик черной горы",
    ["верхняя часть пика черной горы"] = "пик черной горы",
}
local function lockName(name)
    local key = AP.NormWords(name)
    return lockAlias[key] or key
end

-- Snapshot of the client's active saves. No RequestRaidInfo call on a filter change.
function R.ReadLocks()
    local byName = {}
    if not GetNumSavedInstances or not GetSavedInstanceInfo then return byName end
    for i = 1, (GetNumSavedInstances() or 0) do
        local name, _, reset, difficulty, locked, extended, _, raid, size = GetSavedInstanceInfo(i)
        if name and (locked or extended) and (not reset or reset > 0) then
            local key = lockName(name)
            local modes = byName[key] or {}
            byName[key] = modes
            local d, n = tonumber(difficulty) or 0, tonumber(size) or 0
            -- Player::GetBoundInstance indexes exact modes present in MapDifficulty.
            -- Size is only a fallback for older clients with no mode in the save.
            if d >= 1 and d <= 4 then
                modes[d] = true
            elseif raid and (n == 10 or n == 25) then
                local normal = n == 10 and 1 or 2
                modes[normal], modes[normal + 2] = true, true
            else
                modes.any = true
            end
        end
    end
    return byName
end

-- Catalogue groups shared by both explorers. These are not Map.dbc IDs.
R.Eras = {"Classic", "TBC", "WotLK", "MoP", "Cata", "WoD"}
R.EraID = {Vanilla = 1}
for id, era in ipairs(R.Eras) do R.EraID[era] = id end

-- Lockouts depend on the map, not the number of loot tables (e.g. Mogu'shan).
function R.LockMode(diff, raid, era)
    if era == 1 or era == "Classic" then return nil end
    if raid and (era == 2 or era == "TBC") then return nil end
    return tonumber(diff)
end

function R.Locked(locks, name, diff, aliases)
    if not name then return false end
    local function matches(key)
        local m = locks[key]
        return m and (not diff or diff == 0 or m.any or m[diff]) or false
    end
    if matches(lockName(name)) then return true end
    for _, alias in ipairs(aliases or {}) do
        if matches(lockName(alias)) then return true end
    end
    return false
end

-- custom_tortollan: count the inventory only, charge once per batch of up to 100000.
function R.Materials(ids, bg, count)
    local function held(id)
        return count and tonumber((count(id, false))) or 0
    end
    local boxes = 0
    for _, id in ipairs(ids.titanBoxes) do boxes = boxes + held(id) end
    local ep, leg, tit = held(ids.dustEpic), held(ids.dustLeg), held(ids.dustTit)
    local r1 = (bg.r1 or 0) > 0 and bg.r1 or 3
    local r2 = (bg.r2 or 0) > 0 and bg.r2 or 3
    local enabled = bg.dustEn == true
    local first = enabled and floor(ep / r1) or 0
    local second = enabled and floor((leg + first) / r2) or 0
    local fee = max(0, bg.fee or 1000000)
    local frost, triumph = held(ids.frostEmblem), held(ids.triumphEmblem)
    local fromTriumph = floor(triumph / 4)
    local conquest, valor, heroism = floor(held(45624) / 4), floor(held(40753) / 4), floor(held(40752) / 4)
    local extra = fromTriumph + conquest + valor + heroism
    return {
        dustEpic = ep, dustLeg = leg, dustTit = tit, titanBoxes = boxes,
        totalTitanInstant = tit + boxes, totalTitPotential = tit + boxes + second,
        epicToLeg = first, epicRem = ep - first * r1, legAfterCraft = leg + first,
        legToTit = second, legDirectToTit = enabled and floor(leg / r2) or 0,
        legRem = leg + first - second * r2, craftableTit = second,
        rate1 = r1, rate2 = r2, bagumFeeCopper = fee,
        bagumTitCostCopper = (math.ceil(first / 100000) + math.ceil(second / 100000)) * fee,
        bagumOpen = bg.open == true, bagumDustEnabled = enabled,
        frostEmblem = frost, triumphEmblem = triumph, masteryToken = held(ids.masteryToken or 70000),
        conquestToFrost = conquest, valorToFrost = valor, heroismToFrost = heroism,
        triToFrost = fromTriumph, frostFromLowerEmblems = extra, totalFrostPotential = frost + extra,
    }
end

-- Keep the offered source, rate and fee stable between rendering and clicking.
function R.QuickExchange(st)
    if not st.bagumOpen then return end
    if (st.legDirectToTit or 0) > 0 then return 6, st.rate2, st.bagumFeeCopper end
    if (st.epicToLeg or 0) > 0 then return 5, st.rate1, st.bagumFeeCopper end
    if (st.triToFrost or 0) > 0 then return 3, 4, 0 end
    if (st.conquestToFrost or 0) > 0 then return 2, 4, 0 end
    if (st.valorToFrost or 0) > 0 then return 1, 4, 0 end
    if (st.heroismToFrost or 0) > 0 then return 0, 4, 0 end
end

-- custom_dungeon_level.cpp, spell_dbc 91100..91105,
-- Paragon.DungeonLevelXPBonus and AttuneCfg::DiffMult. Server packets win for the run.
R.Difficulties = {
    [0] = { id = 0, short = "Обычн.", name = "Обычный (без штрафов)", dmg = 0,   heal = 0,   armor = 0,   avoid = 0,  mobHp = 1.00, color = "|cffcbd5e1" },
    [1] = { id = 1, character = 30, paragon = 0, absorb = 1, short = "1 Необ.", name = "Необычная",          dmg = -20, heal = -15, armor = 0,   avoid = 0,  mobHp = 1.48, color = "|cff1eff00" },
    [2] = { id = 2, character = 60, paragon = 25, absorb = 1.25, short = "2 Эпик",  name = "Эпическая",          dmg = -40, heal = -30, armor = -15, avoid = -15, mobHp = 2.184, color = "|cffbb79e8" },
    [3] = { id = 3, character = 120, paragon = 50, absorb = 1.5, short = "3 Лег.",  name = "Легендарная",        dmg = -60, heal = -50, armor = -45, avoid = -40, mobHp = 2.96, color = "|cffff8000" },
    [4] = { id = 4, character = 200, paragon = 100, absorb = 2, short = "4 Титан", name = "Титаническая",       dmg = -75, heal = -80, armor = -65, avoid = -75, mobHp = 3.80, color = "|cff00ffcc" },
}

-- custom_dungeon_level and custom_dungeon_class_dr. The melee threshold is
-- applied before mitigation. A key, map 650 and scaled base HP have separate rules.
local classDR = { HUNTER=20, ROGUE=25, SHAMAN=25, DRUID=35, PRIEST=45, MAGE=45, WARLOCK=45 }
local melee = { 18, 60, 90, 118 }
local bossMelee = { 36, 120, 180, 236 }
local crit = { 20, 33, 42, 48 }
local bossCrit = { 24, 40, 50, 57.6 }

function R.Difficulty(level, rank, class)
    local base = R.Difficulties[level] or R.Difficulties[0]
    local d = {}
    for key, value in pairs(base) do d[key] = value end
    if d.id == 0 then return d end
    d.classDR = classDR[class] or 0
    d.melee, d.bossMelee = melee[level], bossMelee[level]
    d.crit, d.bossCrit = crit[level], bossCrit[level]
    if level == 4 and rank then
        d.name = d.name .. " " .. rank.step
        d.mobHp = d.mobHp * rank.life
        d.heal = (100 + d.heal) * (1 - rank.heal / 100) - 100
        d.crit, d.bossCrit = d.crit + rank.crit, d.bossCrit + rank.crit
        d.npcDamage = rank.damage
        d.paragon = d.paragon + rank.paragon
    end
    return d
end

-- Hardmode custom_forge.cpp, source 0. Level 0 means an instance without
-- a chosen level. Never apply this table to open-world, craft or group awards.
local lootRolls = {
    [0] = { 1, 2, 4 }, [1] = { 1, 2, 4 }, [2] = { 2, 3, 10 },
    [3] = { 2, 6, 10 }, [4] = { 3, 6, 10 },
}

function R.LootForgeChances(level, rank, wednesday)
    local base = lootRolls[level]
    if not base then return end
    local factor = wednesday and 2 or 1
    local tit, leg, ep = base[1], base[2], base[3]
    if level == 4 and rank then
        tit, leg = tit + rank.forgeTitan, leg + rank.forgeLegendary
    end
    -- Each lower tier is checked only after all higher tiers fail.
    local titan = min(100, tit * factor)
    local legendary = (100 - titan) * min(100, leg * factor) / 100
    local epic = max(0, 100 - titan - legendary) * ep * factor / 100
    return { titan = titan, legendary = legendary, epic = epic, any = titan + legendary + epic }
end

-- Exact non-random bonuses (e.g. rank gold) and older UI clients.
function R.ForgePercent(value)
    return string.format("%.7f", value):gsub("0+$", ""):gsub("[.,]$", ""):gsub("%.", ",") .. "%"
end

-- Round only the display, never the rolls used to rank runs. The last
-- failed roll can leave a tiny floating-point residue at zero.
function R.ForgeChanceBand(value)
    if value < 1e-8 then return "нет" end
    if value < 5 then return "до 5%" end
    local low = min(95, floor(value / 5) * 5)
    return low .. "-" .. (low + 5) .. "%"
end

-- custom_titan_rank.cpp sends the choice for future runs and the actual
-- instance rank separately. Keep the table for previews even with no active run.
function R.ReadTitanRank(msg)
    local unlocked, selected, maximum, full, active, rows =
        msg:match("^(%d+)\t(%d+)\t(%d+)\t([01])\t(%d+)\t(.*)$")
    if not unlocked then return end
    maximum, active = tonumber(maximum), tonumber(active)
    if maximum > 255 or tonumber(selected) > maximum or tonumber(unlocked) > 255 or active > maximum then return end
    if maximum > 0 and not rows:find("[^;]") then return end
    local ranks = { maximum = maximum, rows = rows, selected = tonumber(selected) }
    for row in rows:gmatch("[^;]+") do
        local fields = {}
        for value in (row .. ":"):gmatch("([^:]*):") do
            local number = tonumber(value)
            if not number or number < 0 or number >= math.huge then return end
            fields[#fields+1] = number
        end
        local step = fields[1]
        if #fields ~= 15 or step < 1 or step > maximum or step ~= floor(step) or ranks[step] then return end
        if fields[2] < 1 or fields[3] < 1 or fields[4] > 100 or fields[6] <= 0 then return end
        ranks[step] = { step = step, life = fields[2], damage = fields[3], heal = fields[4], crit = fields[5],
            absorb = fields[6], forgeTitan = fields[7], forgeLegendary = fields[8],
            gold = fields[9], paragon = floor(fields[10] + 0.5) }
    end
    if active == 0 or ranks[active] then return true, ranks[active], ranks end
end

-- Expansion field in Hardmode Map.dbc, restricted to the absorption map catalogue.
local early = {}
for _, id in ipairs({33,34,36,43,44,47,48,70,90,109,129,169,189,209,229,230,249,269,289,309,329,349,389,
    409,429,469,509,531,532,534,540,542,543,544,545,546,547,548,550,552,553,554,555,556,557,558,560,
    564,565,568,580,585,598}) do early[id] = true end

function R.InstanceXP(level, mapId, keyLevel, rank)
    local def = R.Difficulties[tonumber(level)] or R.Difficulties[0]
    local difficulty = def.absorb or 1
    if def.id ~= 4 then rank = nil end
    local step = rank and rank.step or 0
    local map = AP.Data.attuneMapMult and AP.Data.attuneMapMult[mapId]
    local mult = map and map * (rank and rank.absorb or 1)
    local key = tonumber(keyLevel) or 0
    if mult and key > 0 then
        local extra = key - 1
        local bonus = 1 + 0.02 * min(extra, 20) + 0.04 * max(0, extra - 20)
        mult = (early[mapId] and 1.2 or max(mult, 1.2)) * min(3, bonus)
    end
    return {
        difficulty = difficulty, rank = step, mobMult = mult and mult * difficulty,
        cap = floor(4000 * difficulty * (1 + 0.15 * step) + 0.5),
    }
end

-- StatSystem.cpp: agility contributes before TOTAL_PCT. WPSafeArmor truncates.
function R.ProjectArmor(live, added, current, target)
    if current == target and added == 0 then return live end
    local value = (live * 100 / (100 + current) + added) * (100 + target) / 100
    return min(2147483520, max(0, floor(value)))
end

-- StatSystem.cpp. The AP delta depends on class and form, irrespective of gear.
function R.MeleeAP(class, str, agi, cat)
    if class == "WARRIOR" or class == "PALADIN" or class == "DEATHKNIGHT" then return str * 2 end
    if class == "DRUID" then return str * 2 + (cat and agi or 0) end
    if class == "HUNTER" or class == "ROGUE" or class == "SHAMAN" then return str + agi end
    return str
end

function R.StaminaHP(stamina)
    return min(20, stamina) + 10 * max(0, stamina - 20)
end

-- gtCombatRatings.dbc rows 8/10, 17/19 and 24, levels 1..80.
local ratings = {
    crit = {
        0.538461983, 0.538461983, 0.538461983, 0.538461983, 0.538461983, 0.538461983, 0.538461983, 0.538461983,
        0.538461983, 0.538461983, 0.807691991, 1.07692301, 1.34615397, 1.61538506, 1.88461494, 2.15384603,
        2.42307711, 2.69230795, 2.96153808, 3.23076892, 3.5, 3.76923108, 4.03846216, 4.30769205,
        4.57692289, 4.84615421, 5.11538506, 5.38461494, 5.65384579, 5.92307711, 6.192307, 6.46153784,
        6.73076916, 7, 7.26923084, 7.53846216, 7.807693, 8.07692337, 8.34615421, 8.6153841,
        8.88461494, 9.15384579, 9.42307663, 9.69230747, 9.96153831, 10.2307701, 10.5, 10.7692318,
        11.0384617, 11.3076925, 11.5769234, 11.8461552, 12.1153851, 12.3846169, 12.6538467, 12.9230785,
        13.1923084, 13.4615393, 13.7307701, 14, 14.5316467, 15.1052647, 15.7260294, 16.3999996,
        17.1343288, 17.9375, 18.8196735, 19.7931042, 20.8727283, 22.0769234, 23.7537212, 25.5578747,
        27.4990559, 29.587677, 31.8349342, 34.2528725, 36.8544655, 39.6536484, 42.6654396, 45.9059868,
    },
    haste = {
        0.384615004, 0.384615004, 0.384615004, 0.384615004, 0.384615004, 0.384615004, 0.384615004, 0.384615004,
        0.384615004, 0.384615004, 0.576923013, 0.769231021, 0.961538017, 1.15384603, 1.34615397, 1.53846204,
        1.73076904, 1.92307699, 2.11538506, 2.30769205, 2.5, 2.69230795, 2.88461494, 3.07692289,
        3.26923108, 3.46153808, 3.65384603, 3.84615397, 4.03846216, 4.23076916, 4.42307711, 4.61538506,
        4.807693, 5, 5.19230795, 5.38461494, 5.57692289, 5.76923084, 5.96153784, 6.15384579,
        6.34615421, 6.53846216, 6.73076916, 6.92307711, 7.11538506, 7.307693, 7.5, 7.692307,
        7.88461494, 8.07692337, 8.26923084, 8.46153831, 8.65384579, 8.84615421, 9.03846169, 9.23076916,
        9.42307663, 9.61538506, 9.80769253, 10, 10.3797474, 10.7894735, 11.2328768, 11.7142868,
        12.2388067, 12.8125, 13.4426241, 14.1379309, 14.909091, 15.7692327, 16.9669418, 18.2556248,
        19.6421833, 21.1340542, 22.7392368, 24.4663391, 26.3246174, 28.3240356, 30.4753151, 32.7899895,
    },
    arp = {
        0.180582002, 0.180582002, 0.180582002, 0.180582002, 0.180582002, 0.180582002, 0.180582002, 0.180582002,
        0.180582002, 0.180582002, 0.270871997, 0.36116299, 0.451454014, 0.541745007, 0.632035971, 0.722325981,
        0.812617004, 0.902908027, 0.993198991, 1.08349001, 1.17378104, 1.26407099, 1.35436201, 1.44465303,
        1.53494406, 1.62523401, 1.71552503, 1.80581605, 1.89610696, 1.98639798, 2.076689, 2.16697907,
        2.2572701, 2.34756088, 2.43785191, 2.52814293, 2.618433, 2.70872402, 2.79901505, 2.88930607,
        2.97959709, 3.06988692, 3.16017795, 3.25046897, 3.34075999, 3.43105102, 3.52134204, 3.61163211,
        3.70192289, 3.79221392, 3.88250494, 3.97279501, 4.06308603, 4.15337706, 4.24366808, 4.3339591,
        4.42424917, 4.5145402, 4.60483122, 4.69512177, 4.87341785, 5.06579018, 5.27397299, 5.5,
        5.7462678, 6.015625, 6.3114748, 6.63793087, 7, 7.40384579, 7.966187, 8.57123756,
        9.22224426, 9.92269611, 10.6763496, 11.4872446, 12.3597288, 13.298481, 14.3085327, 15.3952999,
    },
}
local fastMelee = { PALADIN = true, DEATHKNIGHT = true, SHAMAN = true, DRUID = true }
function R.RatingBonus(kind, points, level, class, melee)
    local scale = kind == "arp" and 1.1 or (kind == "haste" and melee and fastMelee[class] and 1.3 or 1)
    return points * scale / ratings[kind][min(80, max(1, level or 80))]
end
