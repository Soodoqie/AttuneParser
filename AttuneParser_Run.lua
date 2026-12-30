-- Expected absorption from one solo clear, with ordinary personal pickup.
-- The forecast is read-only. Only a deliberate opening can request rank metadata.
local AP = _G.AttuneParser
if not (AP and AP.isHardmode and AP.Data and AP.Data.runLoot) then return end
local Run, R = {}, AP.Rules
AP.Run = Run
local min, max = math.min, math.max
local preview, selectedLevel
local counts

-- ATTUNE_STATS is one best tier per (entry, suffix), split into packets.
-- The native loaded flag flips on the first packet. Keep the de-duplication
-- index only while receiving the snapshot. For a burst of repeated replies
-- keep the original packet strings briefly, never a second item catalogue.
local pending, recent
local function ForgetPackets() recent = nil end

function Run.DiscardStats()
    pending, recent, counts = nil, nil, nil
end

local function ValidTotals(text)
    if text == "" then return true end
    local seen = {}
    for pair in (text .. ","):gmatch("([^,]*),") do
        local id, amount = pair:match("^(%d+)=(%-?%d+)$")
        id, amount = tonumber(id), tonumber(amount)
        if not id or id > 2147483647 or seen[id] or amount < -2147483648 or amount > 2147483647 then
            return false
        end
        seen[id] = true
    end
    return true
end

local function BadSnapshot()
    Run.DiscardStats()
    return "incomplete"
end

function Run.ObserveStats(msg)
    local first, total, stats, chunk = msg:match("^([01])\t(%d*)|([^|]*)|([^|]*)$")
    if first == "1" then
        local n = tonumber(total)
        if not n or n > 4294967295 or not ValidTotals(stats) then return BadSnapshot() end
        pending = {total=n, seen=0, upper=0, tiers={}, packets={}}
        counts = nil
    elseif first ~= "0" or total ~= "" or stats ~= "" then
        return BadSnapshot()
    elseif not pending then
        if AP.serverAttuneLoaded then return "duplicate" end
        return BadSnapshot()
    end
    local batch, before = pending, pending.seen
    if chunk == "" and batch.total ~= 0 then return BadSnapshot() end
    if chunk ~= "" then
        for part in (chunk .. ","):gmatch("([^,]*),") do
            local item, tier, suffix = part:match("^(%d+):([0-3]):(%-?%d+)$")
            item, tier, suffix = tonumber(item), tonumber(tier), tonumber(suffix)
            if not item or item < 1 or item > 4294967295 or suffix < -2147483648 or suffix > 2147483647 then
                return BadSnapshot()
            end
            local key = item .. ":" .. (suffix == 0 and 0 or suffix)
            local old = batch.tiers[key]
            if old == nil then
                batch.seen = batch.seen + 1
                batch.upper = batch.upper + tier + 1
                batch.tiers[key] = tier
            elseif old ~= tier then
                return BadSnapshot()
            end
        end
    end
    if first == "1" or before < batch.seen then
        batch.packets[#batch.packets+1] = msg
    end
    if batch.seen < batch.total then return "incomplete" end
    if batch.seen > batch.total then return BadSnapshot() end
    pending = nil
    counts = {total=batch.total, upper=batch.upper}
    local packets = batch.packets
    local same = recent and #recent == #packets
    if same then
        for i, part in ipairs(packets) do
            if part ~= recent[i] then same = false; break end
        end
    end
    if same then return "unchanged" end
    recent = packets
    AP.After(3, ForgetPackets, "ap_stats_packets")
    return "complete"
end

function Run.SelectLevel(msg)
    local level = tonumber(msg:match("^[1-4]$"))
    if level and selectedLevel ~= level then
        selectedLevel = level
        AP:Fire("RUN_PREVIEW_UPDATED")
    end
end

local function bonus(n)
    return 0.30 * (1 - math.exp(-n / 60))
end

function Run.Context(gift)
    gift = gift or AP:GetActiveDailyGift()
    local mods = AP.paragonMods or _G.serverData
    local current = type(mods) == "table" and tonumber(mods.dlvl)
    if current == 0 and IsInInstance then
        local inside, kind = IsInInstance()
        if inside and (kind == "raid" or kind == "party") then current = 1 end
    end
    if not current and AP.instanceRank then current = 4 end
    local live = current and current > 0 and current or selectedLevel
    local level = preview and preview.level or live or 1
    local defaultLevel = not live and not preview
    local ranks = AP.titanRanks
    local rank, pending
    if not R.Difficulties[level] then level = 1 end
    if level == 4 then
        if preview then
            rank = ranks and ranks[preview.step]
            pending = preview.step > 0 and not rank
        elseif current == 4 then
            rank, pending = AP.instanceRank, not AP.instanceRankKnown
        else
            rank = ranks and ranks[ranks.selected]
            pending = not ranks or (ranks.selected or 0) > 0 and not rank
        end
    end
    local vip, wed = gift.hasVip == true, gift.isWednesday == true
    local lo, hi = 0, 0.30
    if counts then
        lo = bonus(counts.total)
        hi = bonus(counts.upper)
    end
    local odds = R.LootForgeChances(level, rank, wed)
    local key = table.concat({level, rank and rank.step or 0, odds.titan, odds.legendary,
        vip and 1 or 0, wed and 1 or 0, lo, hi, pending and 1 or 0, preview and 1 or 0,
        counts and 1 or 0, defaultLevel and 1 or 0}, "/")
    return { level=level, defaultLevel=defaultLevel, rank=rank, pending=pending, manual=preview ~= nil, vip=vip,
        wed=wed, bonusLo=lo, bonusHi=hi, haveCount=counts ~= nil, key=key, odds=odds,
        threshold={ [0]=1, odds.any/100, (odds.legendary+odds.titan)/100, odds.titan/100 } }
end

local tierRequest = "ACMSG_DUNGEON_LEVEL_INFO_REQUEST"
function Run.Open()
    local ctx = Run.Context()
    if ctx.defaultLevel then
        local serial = AP:GetReadSerial(tierRequest)
        AP:QueueServerRequest(tierRequest, nil, 10, function()
            return not selectedLevel and AP:GetReadSerial(tierRequest) == serial
        end)
    end
    AP:EnsureTitanCatalogue()
    if not preview then AP:EnsureInstanceRank(ctx.level, true) end
end

function Run.Click(button)
    if button == "RightButton" then
        local before = Run.Context()
        if IsShiftKeyDown and IsShiftKeyDown() then
            preview = nil
        else
            local level, step = before.level, before.rank and before.rank.step or 0
            local ranks = AP.titanRanks
            if level == 4 and ranks then
                repeat step = step + 1 until step > ranks.maximum or ranks[step]
            end
            if level < 4 or not ranks or step > ranks.maximum then
                level, step = level % 4 + 1, 0
            end
            preview = {level=level, step=step}
        end
        AP:Fire("RUN_PREVIEW_UPDATED")
    end
    Run.Open()
end

-- Different bosses may grant the same item. An additional copy only helps
-- if it clears a higher tier, or rolls a different suffix.
local function atLeastOnce(chances, factor)
    if #chances == 1 then return chances[1] * factor end
    local miss = 1
    for i=1,#chances do miss = miss * (1 - chances[i] * factor) end
    return 1 - miss
end

-- Precompute tier increments only while the zone analysis is valid. For a
-- single roll, all suffixes reduce to four weighted gains. With several rolls
-- keep different weights separate because a repeated drop is non-linear.
local function addVariant(projection, id, suffix, weight, done, single)
    local key = single and 1 or weight
    local gains = projection[key]
    if not gains then
        gains = {[0]=0,0,0,0}
        projection[key] = gains
    end
    local from = AP.TIER_PCT[done] or 0
    for tier=done+1,3 do
        local to = AP.TIER_PCT[tier]
        local gain, _, reason = AP:ProjectGain(id, suffix, to, from, nil, true)
        if reason == "missing" or reason == "legacy" then projection.partial = true end
        gains[tier] = gains[tier] + gain * (single and weight or 1)
        from = to
    end
end

local function project(item, single)
    local id = item.id
    local group = AP.Data.hardmode.group[id]
    local variants = group and AP.Data.runWeights[group]
    local projection = {}
    if variants then
        for i=1,#variants,2 do
            local suffix = variants[i]
            -- Some groups also have a no-suffix outcome, independent of all marks.
            local summary = suffix ~= 0 and item.variants
            local tier = summary and (summary.tiers and summary.tiers[suffix] or summary.status.doneTier)
            if not tier then tier = AP:GetItemServerStatus(id, suffix).doneTier end
            addVariant(projection, id, suffix, variants[i+1], tier, single)
        end
    elseif group then
        projection.partial = true
    else
        addVariant(projection, id, item.sfx, 1, item.tier, single)
    end
    return projection
end

local function apply(out, drops, projection)
    if projection.partial then out.partial = true end
    for weight, gains in pairs(projection) do
        if type(weight) == "number" then
            for tier=0,3 do
                local factor = weight * out.context.threshold[tier]
                local a = gains[tier] * atLeastOnce(drops.lo, factor)
                local b = gains[tier] * atLeastOnce(drops.hi, factor)
                out.low, out.high = out.low + min(a,b), out.high + max(a,b)
            end
        end
    end
end

-- The Atlas can omit a shared reference or assign the wrong difficulty.
-- Use one indexed roster for forecasting, searching and opening the details.
-- Mogu'shan changes roll count with DungeonLevel but keeps the same items.
local rosters = {}
function Run.Pool(zoneId)
    if rosters[zoneId] then return rosters[zoneId] end
    local modes = AP.Data.runLoot[zoneId]
    if not modes then return end
    local masks = {}
    for mode, batches in pairs(modes) do
        local bit = zoneId == 6125 and 1 or 2^(mode-1)
        for _, batch in ipairs(batches) do
            for i=4,#batch do
                local id = batch[i]
                local mask = masks[id] or 0
                if AP.Data.Items[id] and not AP.HasBitMask(mask, bit) then
                    masks[id] = mask + bit
                end
            end
        end
    end
    rosters[zoneId] = masks
    return masks
end

local function calculate(zone, mode, pool, ctx, saved)
    local out = { context=ctx, mode=mode, sources=pool.sources, members={}, low=0, high=0, count=0, countHigh=0 }
    local drops = {}
    for _, batch in ipairs(pool) do
        local p = batch[ctx.vip and 2 or 1]
        local a, b = p, p
        if batch[3] == 1 then
            a, b = min(1,p*(1+ctx.bonusLo)), min(1,p*(1+ctx.bonusHi))
            out.scaled = true
        end
        out.count = out.count + (#batch-3) * a
        out.countHigh = out.countHigh + (#batch-3) * b
        for i=4,#batch do
            local id = batch[i]
            local d = drops[id]
            if not d then d = {lo={}, hi={}}; drops[id] = d end
            d.lo[#d.lo+1], d.hi[#d.hi+1] = a, b
        end
    end
    for id, d in pairs(drops) do
        local item = saved.items[id]
        if not AP.Data.Items[id] then out.partial = true end
        if item then
            out.members[#out.members+1] = item
            local single = #d.lo == 1
            local projections = single and saved.single or saved.multiple
            if not projections[id] then projections[id] = project(item, single) end
            apply(out, d, projections[id])
        end
    end
    return out
end

-- One cache entry per zone analysis, independent of temporary lockouts.
-- A lockout refresh reselects the mode without projecting every item again.
local cache = setmetatable({}, {__mode="k"})
function Run.Best(zone, ctx, diff, locks, unlockedOnly)
    local modes = AP.Data.runLoot[zone.zoneId]
    if not modes or not zone.progressReady then return end
    local saved = cache[zone]
    if not saved then
        saved = {items={}, single={}, multiple={}}
        for _, item in ipairs(zone.members) do saved.items[item.id] = item end
        cache[zone] = saved
    end
    if saved.key ~= ctx.key then
        saved.key, saved.results = ctx.key, {}
    end
    local best, locked
    for mode=1,zone.maxDiffs do
        local pool = modes[zone.zoneId == 6125 and ctx.level or mode]
        local lockMode = R.LockMode(not zone.isSingleDiff and mode or diff, zone.isRaid, zone.exp)
        local busy = R.Locked(locks, zone.zoneName, lockMode)
        if pool and (not diff or diff == mode) and not (unlockedOnly and busy) then
            local results = saved.results
            if not results[mode] then results[mode] = calculate(zone, mode, pool, ctx, saved) end
            local value = results[mode]
            if not best or value.low > best.low or (value.low == best.low and locked and not busy) then
                best, locked = value, busy
            end
        end
    end
    return best, locked
end

local function number(n)
    if n > 0 and n < .005 then return "<0,01" end
    return (string.format("%.2f", n):gsub("0+$",""):gsub("[.,]$",""):gsub("%.",","))
end
local function range(a, b)
    local lo, hi = number(a), number(b)
    if lo == hi then return lo end
    return lo .. "-" .. hi
end

function Run.Label(ctx)
    local level = R.Difficulties[ctx.level].name
    if ctx.level == 4 then
        level = "Титан " .. (ctx.rank and ctx.rank.step or (ctx.pending and "(база, ждём ранг)" or "базовый"))
    end
    return (ctx.manual and "Пример: " or ctx.defaultLevel and "База: " or "") .. level .. (ctx.vip and "  |  VIP" or "  |  без VIP")
        .. (ctx.wed and "  |  Дар Среды" or "  |  без Дара Среды")
end

local raidModes = {"10 об.", "25 об.", "10 гер.", "25 гер."}
function Run.Mode(zone)
    if zone.isSingleDiff then return "Один режим" end
    if zone.isRaid then return raidModes[zone.run.mode] end
    return zone.run.mode == 1 and "Обычный" or "Героический"
end
function Run.Drops(value) return range(value.count, value.countHigh) end
function Run.Gain(value, multiline)
    local text = range(value.low, value.high)
    if multiline then text = text:gsub("-", " -\n", 1) end
    return "+" .. text
end

function Run.Help(tip)
    tip:AddLine("За проход в одиночку. Рейтинг по среднему приросту характеристик после поглощения добычи.", 1, .9, .5, true)
    tip:AddLine("ПКМ по вкладке меняет сложность и ступень для сравнения. Shift+ПКМ возвращает авто. Выбор в игре не меняется.", .5, .82, 1, true)
end

-- Scrolling and server replies can replace the data under a stationary
-- cursor. Reuse the run renderer only: item tooltips may request sources.
function Run.RefreshTooltip(row, before, after, draw)
    local old, new = before and before.run, after and after.run
    if old == new and (not old or before.isLocked == after.isLocked) then return end
    if not GameTooltip:IsShown() or GameTooltip:GetOwner() ~= row then return end
    if new then
        draw(row)
    else
        GameTooltip:Hide()
    end
end

function Run.Tooltip(tip, zone)
    local v = zone.run
    local c = v.context
    tip:AddLine(Run.Label(c), .45, .85, 1)
    if c.defaultLevel then tip:AddLine("Пока сложность неизвестна, считаем по первой.", 1,.75,.3,true) end
    tip:AddDoubleLine("Режим прохода", Run.Mode(zone))
    tip:AddDoubleLine("Учтено боссов и сундуков", tostring(v.sources))
    tip:AddDoubleLine("Вещей в среднем до фильтров", Run.Drops(v))
    if R.ForgeChanceBand then
        tip:AddDoubleLine("Шанс ковки при подборе вещи", R.ForgeChanceBand(c.odds.any))
    end
    tip:AddDoubleLine("Прирост для", zone.scope == "account" and "аккаунта" or "персонажа")
    tip:AddDoubleLine("Прирост после поглощения", Run.Gain(v), 1, .85, .3, .45, 1, .5)
    tip:AddLine("Учитываем лучший выпавший уровень ковки каждой вещи и её варианта. Уже полученные характеристики вычтены.", .9,.9,.9,true)
    tip:AddLine("VIP повышает отдельные шансы и шанс дополнительного списка на 5 процентных пунктов. На выбор внутри списка и ковку VIP не влияет.", .8,.8,.8,true)
    if c.wed then tip:AddLine("Дар Среды удваивает каждую проверку ковки.", .8,.8,.8,true) end
    if v.scaled then
        tip:AddLine("Бонус добычи от поглощения: +" .. range(c.bonusLo*100,c.bonusHi*100) .. "% к отдельным шансам.", .8,.8,.8,true)
        tip:AddLine(c.haveCount and "Сервер сообщает лучшую ступень. Бонус рассчитан после обновления, которое может занять до двух минут."
            or "Сводка ещё не получена. Показан диапазон от нуля до предела бонуса.", .8,.8,.8,true)
    else
        tip:AddLine("В этой таблице бонус поглощения не меняет добычу.", .8,.8,.8,true)
    end
    if v.high - v.low > .00001 then
        tip:AddLine("Диапазон зависит от числа поглощённых ступеней. Сортируем по нижней границе.", 1,.8,.4,true)
    end
    if v.partial then tip:AddLine("У некоторых вариантов неполные данные о характеристиках.", 1,.65,.3,true) end
    tip:AddLine("Обычный подбор в одиночку. Без ключей, рядовых врагов, заданий и особых наград. Отдельные встречи могут отсутствовать.", .8,.8,.8,true)
end
